// Windows 宿主：窗口消息、菜单栏（HMENU）、托盘和通知（Shell_NotifyIcon）、系统设置、窗口外壳、原生视图
// （子 HWND）。读屏（UI Automation）在 windows_uia.h.inc。整体说明见 docs/host-windows-linux.md。
//
// 和 macOS 一样，系统回调里不执行 MoonBit：菜单选中、托盘点击、通知点击、系统设置变化都往宿主事件队列
// 里投递（`host_post`），事件循环每轮取走。原生视图的命中测试（子窗口的 `WM_NCHITTEST`）是唯一同步调回
// MoonBit 的地方。

#include <windowsx.h>

typedef struct WinHost {
  struct WinHost *next;
  HWND hwnd;
  WNDPROC prev;
  int id;
  int custom;    // 自绘标题栏（无边框）：没有系统菜单栏
  HMENU menu;
} WinHost;

static WinHost *win_hosts;   // 主线程增删，读屏线程在 ax_lock 下读 hwnd

// 调用者持有 ax_lock
static HWND win_hwnd_for(int window_id) {
  for (WinHost *h = win_hosts; h; h = h->next) {
    if (h->id == window_id) return h->hwnd;
  }
  return NULL;
}

static WinHost *win_host_of(HWND hwnd) {
  for (WinHost *h = win_hosts; h; h = h->next) {
    if (h->hwnd == hwnd) return h;
  }
  return NULL;
}

// 窗口客户区左上角在屏幕上的位置（读屏的坐标换算用）
static void os_client_origin(SDL_Window *target, int *x, int *y) {
  HWND hwnd = (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(target), SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
  POINT origin = {0, 0};
  if (hwnd && ClientToScreen(hwnd, &origin)) { *x = origin.x; *y = origin.y; }
  else SDL_GetWindowPosition(target, x, y);
}

#include "windows_uia.h.inc"

// ---- 系统设置 ----

// 读 HKCU 的 DWORD；读不到返回 0
static int win_registry_dword(const WCHAR *key, const WCHAR *name, DWORD *value) {
  DWORD size = sizeof(DWORD), type = 0;
  return RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_DWORD, &type, value, &size) == ERROR_SUCCESS;
}

// “透明效果”：设置 > 辅助功能 > 视觉效果（或 个性化 > 颜色），关掉就是降低透明度。
int32_t gpui_sdl_reduce_transparency(void) {
  DWORD enabled = 1;
  return win_registry_dword(L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
             L"EnableTransparency", &enabled) && enabled == 0;
}

// “显示滚动条”：设置 > 辅助功能 > 视觉效果 > 始终显示滚动条，存在 Accessibility\DynamicScrollbars
// （0 = 始终显示，默认 1 = 自动隐藏）
int32_t gpui_host_scrollbar_always(void) {
  DWORD dynamic = 1;
  return win_registry_dword(L"Control Panel\\Accessibility", L"DynamicScrollbars", &dynamic) && dynamic == 0;
}

// 文字大小：设置 > 辅助功能 > 文本大小，存在 HKCU 的 Accessibility\TextScaleFactor（百分比，100 到 225，
// 没改过时没有这一项）。Win32 没有对应的接口，改动时也不一定广播 WM_SETTINGCHANGE，所以监视注册表。
static HKEY win_text_key;
static HANDLE win_text_event;
static SDL_AtomicInt win_text_changed;

static void CALLBACK win_text_scale_changed(void *data, BOOLEAN timed_out) {
  (void)data;
  (void)timed_out;
  SDL_SetAtomicInt(&win_text_changed, 1);
  host_post("text_scale", "");
}

// 登记一次改动通知，触发之后要重新登记。还没有 Accessibility 这个键时等它在上一级里出现。
static void win_watch_text_scale(void) {
  if (win_text_key) RegCloseKey(win_text_key);
  win_text_key = NULL;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Accessibility", 0, KEY_NOTIFY, &win_text_key) == ERROR_SUCCESS) {
    RegNotifyChangeKeyValue(win_text_key, FALSE, REG_NOTIFY_CHANGE_LAST_SET, win_text_event, TRUE);
  } else if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft", 0, KEY_NOTIFY, &win_text_key) == ERROR_SUCCESS) {
    RegNotifyChangeKeyValue(win_text_key, FALSE, REG_NOTIFY_CHANGE_NAME, win_text_event, TRUE);
  }
}

// 主线程调用。先登记再读，两步之间的改动会再触发一次。
float gpui_host_text_scale(void) {
  if (!win_text_event) {
    HANDLE wait;
    win_text_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (win_text_event && RegisterWaitForSingleObject(&wait, win_text_event, win_text_scale_changed, NULL, INFINITE, WT_EXECUTEDEFAULT))
      SDL_SetAtomicInt(&win_text_changed, 1);
  }
  if (SDL_SetAtomicInt(&win_text_changed, 0)) win_watch_text_scale();
  DWORD percent = 100;
  win_registry_dword(L"Software\\Microsoft\\Accessibility", L"TextScaleFactor", &percent);
  return percent / 100.0f;
}

// ---- 菜单栏（HMENU） ----

#define WIN_MENU_BASE 0x4000
#define WIN_TRAY_BASE 0x6000

static char **win_menu_ids;        // 命令编号 - WIN_MENU_BASE -> 菜单项编号
static int win_menu_count;
static char *win_menu_json;        // 最近一次的菜单栏 JSON，新窗口用
static char *win_menu_sig;         // 菜单结构（种类、编号）的签名：不变时原地更新

static void win_free_ids(char ***ids, int *count) {
  for (int i = 0; i < *count; ++i) SDL_free((*ids)[i]);
  SDL_free(*ids);
  *ids = NULL;
  *count = 0;
}

// 标签：`&` 是助记符前缀，要写成 `&&`；快捷键文字放在制表符后（菜单自己右对齐）
static WCHAR *win_menu_text(const JNode *item) {
  const char *label = jstr(item, "label", "");
  SDL_IOStream *out = SDL_IOFromDynamicMem();
  if (!out) return NULL;
  for (const char *p = label; *p; ++p) {
    SDL_WriteIO(out, p, 1);
    if (*p == '&') SDL_WriteIO(out, "&", 1);
  }
  JNode *tokens = jget(item, "shortcut");
  if (tokens && tokens->child) {
    SDL_WriteIO(out, "\t", 1);
    for (JNode *t = tokens->child; t; t = t->next) {
      if (t != tokens->child) SDL_WriteIO(out, "+", 1);
      if (t->type == J_STR) SDL_WriteIO(out, t->str, strlen(t->str));
    }
  }
  SDL_WriteIO(out, "", 1);
  const char *data = (const char *)SDL_GetPointerProperty(SDL_GetIOProperties(out), SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL);
  WCHAR *wide = data ? win_widen(data) : NULL;
  SDL_CloseIO(out);
  return wide;
}

static UINT win_menu_state(const JNode *item) {
  return (jbool(item, "enabled", 1) ? MF_ENABLED : MF_GRAYED) | (jbool(item, "checked", 0) ? MF_CHECKED : MF_UNCHECKED);
}

// 记录菜单项编号（深度优先；只有普通项占命令编号），同时生成结构签名
static void win_menu_index(const JNode *items, char ***ids, int *count, SDL_IOStream *sig) {
  for (JNode *item = items ? items->child : NULL; item; item = item->next) {
    const char *kind = jstr(item, "kind", "normal");
    if (!strcmp(kind, "separator")) { SDL_WriteIO(sig, "-;", 2); continue; }
    if (!strcmp(kind, "submenu")) {
      SDL_WriteIO(sig, "(", 1);
      win_menu_index(jget(item, "children"), ids, count, sig);
      SDL_WriteIO(sig, ")", 1);
      continue;
    }
    char **grown = SDL_realloc(*ids, (size_t)(*count + 1) * sizeof(char *));
    if (!grown) return;
    *ids = grown;
    (*ids)[(*count)++] = SDL_strdup(jstr(item, "id", ""));
    const char *id = jstr(item, "id", "");
    SDL_WriteIO(sig, id, strlen(id));
    SDL_WriteIO(sig, ";", 1);
  }
}

// 建菜单（顶层和子菜单共用）。`next` 是下一个命令编号（和 `win_menu_index` 的顺序一致）。
static void win_menu_build(HMENU menu, const JNode *items, int base, int *next) {
  for (JNode *item = items ? items->child : NULL; item; item = item->next) {
    const char *kind = jstr(item, "kind", "normal");
    if (!strcmp(kind, "separator")) { AppendMenuW(menu, MF_SEPARATOR, 0, NULL); continue; }
    WCHAR *text = win_menu_text(item);
    if (!strcmp(kind, "submenu")) {
      HMENU sub = CreatePopupMenu();
      win_menu_build(sub, jget(item, "children"), base, next);
      AppendMenuW(menu, MF_POPUP | MF_STRING | win_menu_state(item), (UINT_PTR)sub, text ? text : L"");
    } else {
      AppendMenuW(menu, MF_STRING | win_menu_state(item), (UINT_PTR)(base + (*next)++), text ? text : L"");
    }
    SDL_free(text);
  }
}

// 结构没变：原地更新标题、可用、勾选（菜单打开着也不会被换掉）
static void win_menu_update(HMENU menu, const JNode *items) {
  int pos = 0;
  for (JNode *item = items ? items->child : NULL; item; item = item->next, ++pos) {
    const char *kind = jstr(item, "kind", "normal");
    if (!strcmp(kind, "separator")) continue;
    WCHAR *text = win_menu_text(item);
    MENUITEMINFOW info;
    memset(&info, 0, sizeof(info));
    info.cbSize = sizeof(info);
    info.fMask = MIIM_STRING | MIIM_STATE;
    info.fState = win_menu_state(item);
    info.dwTypeData = text ? text : (WCHAR *)L"";
    SetMenuItemInfoW(menu, (UINT)pos, TRUE, &info);
    SDL_free(text);
    if (!strcmp(kind, "submenu")) {
      HMENU sub = GetSubMenu(menu, pos);
      if (sub) win_menu_update(sub, jget(item, "children"));
    }
  }
}

static void win_menu_apply_to(WinHost *h, const JNode *bar, int rebuild) {
  if (h->custom) return;
  if (!rebuild && h->menu) {
    win_menu_update(h->menu, bar);
  } else {
    HMENU fresh = CreateMenu();
    int next = 0;
    win_menu_build(fresh, bar, WIN_MENU_BASE, &next);
    SetMenu(h->hwnd, fresh);
    if (h->menu) DestroyMenu(h->menu);
    h->menu = fresh;
  }
  DrawMenuBar(h->hwnd);
}

void gpui_host_menu_set_bar(moonbit_bytes_t json) {
  JDoc doc;
  JNode *bar = json_parse(&doc, (const char *)json);
  if (!bar) { json_free(&doc); return; }
  SDL_IOStream *sig = SDL_IOFromDynamicMem();
  char **ids = NULL;
  int count = 0;
  if (sig) win_menu_index(bar, &ids, &count, sig);
  char *signature = NULL;
  if (sig) {
    SDL_WriteIO(sig, "", 1);
    const char *data = (const char *)SDL_GetPointerProperty(SDL_GetIOProperties(sig), SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL);
    signature = data ? SDL_strdup(data) : NULL;
    SDL_CloseIO(sig);
  }
  int rebuild = !signature || !win_menu_sig || strcmp(signature, win_menu_sig);
  win_free_ids(&win_menu_ids, &win_menu_count);
  win_menu_ids = ids;
  win_menu_count = count;
  SDL_free(win_menu_sig);
  win_menu_sig = signature;
  SDL_free(win_menu_json);
  win_menu_json = SDL_strdup((const char *)json);
  for (WinHost *h = win_hosts; h; h = h->next) win_menu_apply_to(h, bar, rebuild);
  json_free(&doc);
}

void gpui_host_menu_clear_bar(void) {
  SDL_free(win_menu_json);
  win_menu_json = NULL;
  SDL_free(win_menu_sig);
  win_menu_sig = NULL;
  win_free_ids(&win_menu_ids, &win_menu_count);
  for (WinHost *h = win_hosts; h; h = h->next) {
    if (!h->menu) continue;
    SetMenu(h->hwnd, NULL);
    DestroyMenu(h->menu);
    h->menu = NULL;
    DrawMenuBar(h->hwnd);
  }
}

// ---- 托盘和通知（Shell_NotifyIcon） ----
// 一个隐藏的顶层窗口接托盘消息（不是 message-only 窗口：要收 TaskbarCreated 广播，资源管理器重启后
// 重新放回图标）。应用的托盘图标和通知共用一个图标；应用没有托盘时，第一条通知会放一个默认图标，
// 窗口全关时拿掉。

#define WIN_WM_TRAY (WM_APP + 1)

static HWND win_msg;
static UINT win_taskbar_created;
static NOTIFYICONDATAW win_nid;
static int win_nid_added, win_tray_user;
static int win_tray_clickable;
static HMENU win_tray_menu;
static char **win_tray_ids;
static int win_tray_count;
static char *win_last_note;           // 最近一条通知的编号：气泡被点击时用
static uint8_t *win_png;              // 托盘图像的 PNG 数据
static size_t win_png_size;
static HICON win_user_icon;

static LRESULT CALLBACK win_msg_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

static int win_msg_window(void) {
  if (win_msg) return 1;
  HINSTANCE inst = GetModuleHandleW(NULL);
  WNDCLASSEXW cls;
  memset(&cls, 0, sizeof(cls));
  cls.cbSize = sizeof(cls);
  cls.lpfnWndProc = win_msg_proc;
  cls.hInstance = inst;
  cls.lpszClassName = L"MoonbowHost";
  RegisterClassExW(&cls);   // 已经注册过会失败，无妨
  win_msg = CreateWindowExW(WS_EX_TOOLWINDOW, L"MoonbowHost", L"", WS_POPUP, 0, 0, 0, 0, NULL, NULL, inst, NULL);
  win_taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
  return win_msg != NULL;
}

static HICON win_default_icon(void) {
  HICON icon = (HICON)LoadImageW(GetModuleHandleW(NULL), MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
      GetSystemMetrics(SM_CYSMICON), LR_SHARED);
  return icon ? icon : LoadIconW(NULL, MAKEINTRESOURCEW(32512) /* IDI_APPLICATION */);
}

// 位图 -> 图标（`color` 是 32 位带透明度的位图，`mask` 全不透明时可以是 NULL）
static HICON win_make_icon(HBITMAP color, HBITMAP mask, int size) {
  HBITMAP own_mask = NULL;
  if (!mask) {
    own_mask = CreateBitmap(size, size, 1, 1, NULL);
    HDC dc = CreateCompatibleDC(NULL);
    HGDIOBJ old = SelectObject(dc, own_mask);
    PatBlt(dc, 0, 0, size, size, BLACKNESS);
    SelectObject(dc, old);
    DeleteDC(dc);
    mask = own_mask;
  }
  ICONINFO info = { TRUE, 0, 0, mask, color };
  HICON icon = CreateIconIndirect(&info);
  if (own_mask) DeleteObject(own_mask);
  return icon;
}

// 文字图标：圆角的蓝底、白色文字（GDI 画，所以中文也行）。形状由单色的掩码位图给出。
static HICON win_text_icon(const char *text) {
  int size = GetSystemMetrics(SM_CXSMICON);
  if (size < 16) size = 16;
  HDC screen = GetDC(NULL);
  HDC dc = CreateCompatibleDC(screen);
  HBITMAP color = CreateCompatibleBitmap(screen, size, size);
  HBITMAP mask = CreateBitmap(size, size, 1, 1, NULL);
  ReleaseDC(NULL, screen);
  HGDIOBJ old = SelectObject(dc, color);
  HBRUSH blue = CreateSolidBrush(RGB(0x2B, 0x6C, 0xD9));
  RECT all = {0, 0, size, size};
  FillRect(dc, &all, (HBRUSH)GetStockObject(BLACK_BRUSH));
  HGDIOBJ old_brush = SelectObject(dc, blue);
  SelectObject(dc, GetStockObject(NULL_PEN));
  RoundRect(dc, 0, 0, size + 1, size + 1, size / 3, size / 3);
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, RGB(255, 255, 255));
  HFONT font = CreateFontW(-(size * 11 / 16), 0, 0, 0, FW_BOLD, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
  HGDIOBJ old_font = SelectObject(dc, font);
  WCHAR *wide = win_widen(text && *text ? text : "M");
  DrawTextW(dc, wide ? wide : L"M", -1, &all, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  SDL_free(wide);
  SelectObject(dc, old_font);
  DeleteObject(font);
  SelectObject(dc, old_brush);
  DeleteObject(blue);
  SelectObject(dc, old);
  // 掩码：圆角矩形内部为 0（不透明），外面为 1（透明）
  HGDIOBJ old_mask = SelectObject(dc, mask);
  PatBlt(dc, 0, 0, size, size, WHITENESS);
  SelectObject(dc, GetStockObject(BLACK_BRUSH));
  SelectObject(dc, GetStockObject(NULL_PEN));
  RoundRect(dc, 0, 0, size + 1, size + 1, size / 3, size / 3);
  SelectObject(dc, old_mask);
  DeleteDC(dc);
  ICONINFO info = { TRUE, 0, 0, mask, color };
  HICON icon = CreateIconIndirect(&info);
  DeleteObject(color);
  DeleteObject(mask);
  return icon;
}

#if SDL_VERSION_ATLEAST(3, 4, 0)
// PNG -> 图标：SDL 解码，缩到托盘图标的尺寸，带透明度的 32 位位图
static HICON win_png_icon(const uint8_t *png, size_t size) {
  SDL_IOStream *io = SDL_IOFromConstMem(png, size);
  SDL_Surface *loaded = io ? SDL_LoadSurface_IO(io, true) : NULL;
  if (!loaded) return NULL;
  int target = GetSystemMetrics(SM_CXSMICON);
  SDL_Surface *scaled = loaded->w == target && loaded->h == target ? loaded : SDL_ScaleSurface(loaded, target, target, SDL_SCALEMODE_LINEAR);
  SDL_Surface *bgra = scaled ? SDL_ConvertSurface(scaled, SDL_PIXELFORMAT_BGRA32) : NULL;
  if (scaled && scaled != loaded) SDL_DestroySurface(scaled);
  SDL_DestroySurface(loaded);
  if (!bgra) return NULL;
  BITMAPINFO bmi;
  memset(&bmi, 0, sizeof(bmi));
  bmi.bmiHeader.biSize = sizeof(bmi.bmiHeader);
  bmi.bmiHeader.biWidth = bgra->w;
  bmi.bmiHeader.biHeight = -bgra->h;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void *bits = NULL;
  HBITMAP color = CreateDIBSection(NULL, &bmi, DIB_RGB_COLORS, &bits, NULL, 0);
  HICON icon = NULL;
  if (color && bits) {
    for (int y = 0; y < bgra->h; ++y) memcpy((uint8_t *)bits + (size_t)y * bgra->w * 4, (uint8_t *)bgra->pixels + (size_t)y * bgra->pitch, (size_t)bgra->w * 4);
    icon = win_make_icon(color, NULL, bgra->w);
  }
  if (color) DeleteObject(color);
  SDL_DestroySurface(bgra);
  return icon;
}
#else
static HICON win_png_icon(const uint8_t *png, size_t size) { (void)png; (void)size; return NULL; }
#endif

static void win_copy_wide(WCHAR *dest, size_t cap, const char *utf8) {
  WCHAR *w = win_widen(utf8);
  if (w) { SDL_wcslcpy(dest, w, cap); SDL_free(w); } else dest[0] = 0;
}

static void win_nid_prepare(void) {
  memset(&win_nid, 0, sizeof(win_nid));
  win_nid.cbSize = sizeof(win_nid);
  win_nid.hWnd = win_msg;
  win_nid.uID = 1;
  win_nid.uCallbackMessage = WIN_WM_TRAY;
}

// 确保托盘图标在任务栏上；`icon` 为空用应用默认图标
static int win_nid_ensure(HICON icon, const char *tooltip) {
  if (!win_msg_window()) return 0;
  if (!win_nid_added) win_nid_prepare();
  win_nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  win_nid.hIcon = icon ? icon : win_default_icon();
  win_copy_wide(win_nid.szTip, SDL_arraysize(win_nid.szTip), tooltip ? tooltip : "");
  if (!win_nid_added) {
    if (!Shell_NotifyIconW(NIM_ADD, &win_nid)) return 0;
    win_nid.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &win_nid);
    win_nid_added = 1;
  } else {
    Shell_NotifyIconW(NIM_MODIFY, &win_nid);
  }
  return 1;
}

static void win_nid_delete(void) {
  if (win_nid_added) Shell_NotifyIconW(NIM_DELETE, &win_nid);
  win_nid_added = 0;
}

void gpui_host_tray_set_image(moonbit_bytes_t png) {
  SDL_free(win_png);
  size_t size = Moonbit_array_length(png);
  win_png = SDL_malloc(size ? size : 1);
  if (win_png) { memcpy(win_png, png, size); win_png_size = size; } else win_png_size = 0;
}

void gpui_host_tray_set(moonbit_bytes_t json) {
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (!root) { json_free(&doc); return; }
  JNode *icon_node = jget(root, "icon");
  HICON icon = NULL;
  if (!strcmp(jstr(icon_node, "kind", "text"), "image") && win_png) icon = win_png_icon(win_png, win_png_size);
  if (!icon) icon = win_text_icon(jstr(icon_node, "text", "M"));
  if (win_user_icon) DestroyIcon(win_user_icon);
  win_user_icon = icon;
  win_tray_clickable = jbool(root, "clickable", 0);
  if (win_tray_menu) { DestroyMenu(win_tray_menu); win_tray_menu = NULL; }
  win_free_ids(&win_tray_ids, &win_tray_count);
  JNode *items = jget(root, "menu");
  if (items && items->child) {
    SDL_IOStream *sig = SDL_IOFromDynamicMem();
    if (sig) { win_menu_index(items, &win_tray_ids, &win_tray_count, sig); SDL_CloseIO(sig); }
    win_tray_menu = CreatePopupMenu();
    int next = 0;
    win_menu_build(win_tray_menu, items, WIN_TRAY_BASE, &next);
  }
  win_tray_user = 1;
  win_nid_ensure(win_user_icon, jstr(root, "tooltip", ""));
  json_free(&doc);
}

void gpui_host_tray_remove(void) {
  win_tray_user = 0;
  if (win_tray_menu) { DestroyMenu(win_tray_menu); win_tray_menu = NULL; }
  win_free_ids(&win_tray_ids, &win_tray_count);
  win_nid_delete();
  if (win_user_icon) { DestroyIcon(win_user_icon); win_user_icon = NULL; }
}

static void win_show_tray_menu(int x, int y) {
  if (!win_tray_menu) return;
  SetForegroundWindow(win_msg);
  UINT cmd = (UINT)TrackPopupMenuEx(win_tray_menu, TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY | TPM_BOTTOMALIGN, x, y, win_msg, NULL);
  PostMessageW(win_msg, WM_NULL, 0, 0);   // 菜单在没有前台窗口时才会正确收起
  if (cmd >= WIN_TRAY_BASE && (int)(cmd - WIN_TRAY_BASE) < win_tray_count) host_post("tray_menu", win_tray_ids[cmd - WIN_TRAY_BASE]);
}

static LRESULT CALLBACK win_msg_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WIN_WM_TRAY) {
    int x = GET_X_LPARAM(wp), y = GET_Y_LPARAM(wp);
    switch (LOWORD(lp)) {
      case NIN_SELECT: case NIN_KEYSELECT:
        // 有 `on_click`：左键回调；只有菜单：点击弹出菜单
        if (win_tray_user && win_tray_clickable) host_post("tray_click", "left");
        else if (win_tray_user) win_show_tray_menu(x, y);
        return 0;
      case WM_CONTEXTMENU:
        if (win_tray_user && win_tray_menu) win_show_tray_menu(x, y);
        else if (win_tray_user && win_tray_clickable) host_post("tray_click", "right");
        return 0;
      case NIN_BALLOONUSERCLICK:
        if (win_last_note) { host_post("notification", win_last_note); SDL_free(win_last_note); win_last_note = NULL; }
        return 0;
      case NIN_BALLOONTIMEOUT: case NIN_BALLOONHIDE:
        return 0;
      default: return 0;
    }
  }
  if (win_taskbar_created && msg == win_taskbar_created) {
    // 资源管理器重启：图标没了，重新放回
    if (win_nid_added) { win_nid_added = 0; win_nid_ensure(win_user_icon, NULL); }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

// 通知：托盘气泡（Windows 10 起显示成 toast）。点击气泡 -> `NIN_BALLOONUSERCLICK` -> 通知点击。
// 没有用 WinRT 的 ToastNotification：未打包的应用要有开始菜单快捷方式和 COM 激活器才收得到点击。
int32_t gpui_host_notify_init(void) { return 1; }

static void win_notify(const char *id, const char *title, const char *body, int silent) {
  if (!win_nid_added && !win_nid_ensure(NULL, "")) return;
  win_nid.uFlags = NIF_INFO;
  win_nid.dwInfoFlags = NIIF_INFO | (silent ? NIIF_NOSOUND : 0);
  win_copy_wide(win_nid.szInfoTitle, SDL_arraysize(win_nid.szInfoTitle), title);
  win_copy_wide(win_nid.szInfo, SDL_arraysize(win_nid.szInfo), body);
  if (Shell_NotifyIconW(NIM_MODIFY, &win_nid)) {
    SDL_free(win_last_note);
    win_last_note = id && *id ? SDL_strdup(id) : NULL;
  } else {
    SDL_Log("Moonbow: notification failed");
  }
}

void gpui_host_notify_post(moonbit_bytes_t json) {
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (root) {
    const char *subtitle = jstr(root, "subtitle", "");
    const char *body = jstr(root, "body", "");
    char *text = NULL;
    if (*subtitle) SDL_asprintf(&text, "%s\n%s", subtitle, body);
    win_notify(jstr(root, "id", ""), jstr(root, "title", ""), text ? text : body, jbool(root, "silent", 0));
    SDL_free(text);
  }
  json_free(&doc);
}

// 不带点击的简单通知（`App::show_notification`）
void gpui_mbt_notify(moonbit_bytes_t title, moonbit_bytes_t body) {
  win_notify("", (const char *)title, (const char *)body, 0);
}

static void remove_icon(void) {
  // 每个窗口关闭都会调用；最后一个窗口关闭时才拿掉任务栏图标
  if (live_windows > 1) return;
  win_nid_delete();
  if (win_user_icon) { DestroyIcon(win_user_icon); win_user_icon = NULL; }
  if (win_tray_menu) { DestroyMenu(win_tray_menu); win_tray_menu = NULL; }
  if (win_msg) { DestroyWindow(win_msg); win_msg = NULL; }
}

// ---- 窗口外壳 ----

// 标题栏拖动：交给系统的移动循环（和点住系统标题栏一样，有贴边、分屏）。鼠标左键已经松开时
// 什么也不做，否则窗口会跟着鼠标直到下一次点击。
static void os_start_move(SDL_Window *target) {
  HWND hwnd = (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(target), SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
  if (!hwnd) return;
  int vk = GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  if (!(GetAsyncKeyState(vk) & 0x8000)) return;
  POINT cursor;
  if (!GetCursorPos(&cursor)) return;
  ReleaseCapture();   // SDL 在按下时抓取了鼠标
  SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(cursor.x, cursor.y));
}

static void os_window_focus(int id, int gained) { win_ax_window_focus(id, gained); }

// ---- 原生视图（子 HWND） ----
// 协议见 docs/touch-and-platform-views.md 第 3 节。每个视图是窗口的一个子 HWND，叠在 D3D 画面上方：
// 位置、可见区域（`SetWindowRgn` 求圆角矩形和各块 `covers` 的差集）、不透明度（分层窗口）、层叠顺序
// 按每帧的同步消息更新；子窗口的 `WM_NCHITTEST` 同步问 MoonBit 点是否在视图上，不在返回
// `HTTRANSPARENT`，点击落到下面的 Moonbow 画面。
//
// 应用的原生代码在启动时用 `gpui_host_view_register_factory` 登记 `kind` 对应的创建函数；内置一个
// `edit`（原生 EDIT 文本框，示例用）。

typedef HWND (*gpui_view_create_fn)(HWND parent, const char *id, const char *params_json, const char *channel);
typedef void (*gpui_view_update_fn)(HWND view, const char *params_json);

typedef struct WinFactory {
  struct WinFactory *next;
  char *kind;
  gpui_view_create_fn create;
  gpui_view_update_fn update;
} WinFactory;

typedef struct WinView {
  struct WinView *next;
  struct WinFactory *factory;
  int window_id;
  char *id;
  HWND hwnd;
  WNDPROC prev;
  int interactive;
  int z;
} WinView;

static WinFactory *win_factories;
static WinView *win_views;
static int32_t (*win_hit_caller)(void *closure, int32_t window, double x, double y);
static void *win_hit_closure;
static char *win_hit_result;

void gpui_host_view_register_factory(const char *kind, gpui_view_create_fn create, gpui_view_update_fn update) {
  for (WinFactory *f = win_factories; f; f = f->next) {
    if (!strcmp(f->kind, kind)) { f->create = create; f->update = update; return; }
  }
  WinFactory *f = SDL_calloc(1, sizeof(WinFactory));
  if (!f) return;
  f->kind = SDL_strdup(kind);
  f->create = create;
  f->update = update;
  f->next = win_factories;
  win_factories = f;
}

void gpui_host_views_install_hit(int32_t (*caller)(void *, int32_t, double, double), void *closure) {
  win_hit_caller = caller;
  win_hit_closure = closure;
}

void gpui_host_views_hit_result(moonbit_bytes_t id) {
  SDL_free(win_hit_result);
  win_hit_result = SDL_strdup((const char *)id);
}

static WinView *win_view_find(int window_id, const char *id) {
  for (WinView *v = win_views; v; v = v->next) {
    if (v->window_id == window_id && !strcmp(v->id, id)) return v;
  }
  return NULL;
}

// 视图窗口的消息：命中测试问 MoonBit，点不在视图上（被 Moonbow 的内容盖住、视图不接收触摸）就透明
static LRESULT CALLBACK win_view_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  WinView *view = NULL;
  for (WinView *v = win_views; v; v = v->next) if (v->hwnd == hwnd) { view = v; break; }
  if (!view) return DefWindowProcW(hwnd, msg, wp, lp);
  if (msg == WM_NCHITTEST) {
    LRESULT inner = CallWindowProcW(view->prev, hwnd, msg, wp, lp);
    if (inner == HTTRANSPARENT) return inner;
    if (!view->interactive) return HTTRANSPARENT;
    if (win_hit_caller) {
      HWND parent = GetParent(hwnd);
      POINT p = { GET_X_LPARAM(lp), GET_Y_LPARAM(lp) };
      ScreenToClient(parent, &p);
      SDL_Window *sdl = SDL_GetWindowFromID((SDL_WindowID)view->window_id);
      float unit = sdl ? SDL_GetWindowPixelDensity(sdl) / SDL_GetWindowDisplayScale(sdl) : 1.0f;
      SDL_free(win_hit_result);
      win_hit_result = NULL;
      moonbit_incref(win_hit_closure);
      int32_t hit = win_hit_caller(win_hit_closure, view->window_id, p.x * (double)unit, p.y * (double)unit);
      moonbit_decref(win_hit_closure);
      if (hit && win_hit_result && !strcmp(win_hit_result, view->id)) return inner;
      return HTTRANSPARENT;
    }
    return inner;
  }
  if (msg == WM_NCDESTROY) {
    WNDPROC prev = view->prev;
    SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)prev);
    return CallWindowProcW(prev, hwnd, msg, wp, lp);
  }
  return CallWindowProcW(view->prev, hwnd, msg, wp, lp);
}

static void win_view_destroy(WinView *view) {
  WinView **link = &win_views;
  while (*link && *link != view) link = &(*link)->next;
  if (*link) *link = view->next;
  if (view->hwnd) {
    // 已经从列表里摘掉，win_view_proc 找不到它，会把 WM_DESTROY 交给系统默认处理。还回视图自己的
    // 窗口过程，它才收得到，能在这里释放资源
    SetWindowLongPtrW(view->hwnd, GWLP_WNDPROC, (LONG_PTR)view->prev);
    DestroyWindow(view->hwnd);
  }
  SDL_free(view->id);
  SDL_free(view);
}

// 内置的 `edit` 视图：原生 EDIT 文本框。参数：`text`、`multiline`、`readonly`。
static HWND edit_create(HWND parent, const char *id, const char *params_json, const char *channel) {
  (void)id; (void)channel;
  JDoc doc;
  JNode *params = json_parse(&doc, params_json ? params_json : "{}");
  DWORD style = WS_CHILD | WS_CLIPSIBLINGS | ES_AUTOHSCROLL;
  if (jbool(params, "multiline", 0)) style |= ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN | WS_VSCROLL;
  if (jbool(params, "readonly", 0)) style |= ES_READONLY;
  WCHAR *text = win_widen(jstr(params, "text", ""));
  HWND edit = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", text ? text : L"", style, 0, 0, 10, 10, parent, NULL,
      GetModuleHandleW(NULL), NULL);
  SDL_free(text);
  json_free(&doc);
  if (edit) SendMessageW(edit, WM_SETFONT, (WPARAM)GetStockObject(DEFAULT_GUI_FONT), TRUE);
  return edit;
}

static void edit_update(HWND edit, const char *params_json) {
  JDoc doc;
  JNode *params = json_parse(&doc, params_json ? params_json : "{}");
  JNode *text = jget(params, "text");
  if (text && text->type == J_STR && GetFocus() != edit) {
    WCHAR *wide = win_widen(text->str);
    if (wide) SetWindowTextW(edit, wide);
    SDL_free(wide);
  }
  SendMessageW(edit, EM_SETREADONLY, jbool(params, "readonly", 0), 0);
  json_free(&doc);
}

static void win_views_init(void) {
  static int done;
  if (done) return;
  done = 1;
  gpui_host_view_register_factory("edit", edit_create, edit_update);
}

static void win_rect_values(const JNode *rect, double out[4]) {
  out[0] = out[1] = out[2] = out[3] = 0;
  if (!rect || rect->type != J_ARR) return;
  int i = 0;
  for (JNode *c = rect->child; c && i < 4; c = c->next, ++i) out[i] = c->num;
}

static int win_view_cmp(const void *a, const void *b) {
  const WinView *x = *(const WinView *const *)a, *y = *(const WinView *const *)b;
  return x->z - y->z;
}

// 把同步消息里的参数（JSON 对象）原样写成 JSON 文本，交给原生视图的工厂
static void win_json_string(SDL_IOStream *out, const char *s) {
  SDL_WriteIO(out, "\"", 1);
  for (; *s; ++s) {
    unsigned char c = (unsigned char)*s;
    if (c == '"' || c == '\\') { SDL_WriteIO(out, "\\", 1); SDL_WriteIO(out, s, 1); }
    else if (c == '\n') SDL_WriteIO(out, "\\n", 2);
    else if (c == '\t') SDL_WriteIO(out, "\\t", 2);
    else if (c == '\r') SDL_WriteIO(out, "\\r", 2);
    else if (c < 0x20) { char esc[8]; SDL_snprintf(esc, sizeof(esc), "\\u%04x", c); SDL_WriteIO(out, esc, 6); }
    else SDL_WriteIO(out, s, 1);
  }
  SDL_WriteIO(out, "\"", 1);
}

static void win_json_write(SDL_IOStream *out, const JNode *n) {
  switch (n->type) {
    case J_STR: win_json_string(out, n->str); break;
    case J_NUM: { char num[40]; SDL_snprintf(num, sizeof(num), "%.17g", n->num); SDL_WriteIO(out, num, strlen(num)); break; }
    case J_BOOL: SDL_WriteIO(out, n->num ? "true" : "false", n->num ? 4 : 5); break;
    case J_ARR:
      SDL_WriteIO(out, "[", 1);
      for (JNode *c = n->child; c; c = c->next) { if (c != n->child) SDL_WriteIO(out, ",", 1); win_json_write(out, c); }
      SDL_WriteIO(out, "]", 1);
      break;
    case J_OBJ:
      SDL_WriteIO(out, "{", 1);
      for (JNode *c = n->child; c; c = c->next) {
        if (c != n->child) SDL_WriteIO(out, ",", 1);
        win_json_string(out, c->key ? c->key : "");
        SDL_WriteIO(out, ":", 1);
        win_json_write(out, c);
      }
      SDL_WriteIO(out, "}", 1);
      break;
    default: SDL_WriteIO(out, "null", 4); break;
  }
}

static char *win_params_json(const JNode *params) {
  SDL_IOStream *out = SDL_IOFromDynamicMem();
  if (!out) return NULL;
  if (params) win_json_write(out, params); else SDL_WriteIO(out, "{}", 2);
  SDL_WriteIO(out, "", 1);
  const char *data = (const char *)SDL_GetPointerProperty(SDL_GetIOProperties(out), SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL);
  char *copy = data ? SDL_strdup(data) : NULL;
  SDL_CloseIO(out);
  return copy;
}

// 一帧的同步：销毁、创建、更新参数、更新布局（同一次里一气呵成）
void gpui_host_views_sync(int32_t window_id, moonbit_bytes_t json) {
  win_views_init();
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (!root) { json_free(&doc); return; }
  HWND parent = NULL;
  float unit = 1;
  SDL_Window *sdl = SDL_GetWindowFromID((SDL_WindowID)window_id);
  if (sdl) {
    parent = (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(sdl), SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
    unit = SDL_GetWindowPixelDensity(sdl) / SDL_GetWindowDisplayScale(sdl);
    if (unit <= 0) unit = 1;
  }
  JNode *list = jget(root, "destroy");
  for (JNode *c = list ? list->child : NULL; c; c = c->next) {
    WinView *v = c->type == J_STR ? win_view_find(window_id, c->str) : NULL;
    if (v) win_view_destroy(v);
  }
  list = jget(root, "create");
  for (JNode *c = list ? list->child : NULL; c; c = c->next) {
    const char *id = jstr(c, "id", ""), *kind = jstr(c, "kind", "");
    if (win_view_find(window_id, id)) continue;
    WinFactory *factory = NULL;
    for (WinFactory *f = win_factories; f; f = f->next) if (!strcmp(f->kind, kind)) { factory = f; break; }
    if (!factory || !parent) {
      host_post_fmt("view_event", "%d\t%s\t1\t没有注册原生视图“%s”", window_id, id, kind);
      continue;
    }
    char *params_text = win_params_json(jget(c, "params"));
    HWND hwnd = factory->create(parent, id, params_text ? params_text : "{}", jstr(c, "channel", ""));
    SDL_free(params_text);
    if (!hwnd) {
      host_post_fmt("view_event", "%d\t%s\t1\t创建“%s”失败", window_id, id, kind);
      continue;
    }
    WinView *view = SDL_calloc(1, sizeof(WinView));
    if (!view) { DestroyWindow(hwnd); continue; }
    view->window_id = window_id;
    view->id = SDL_strdup(id);
    view->hwnd = hwnd;
    view->interactive = 1;
    view->factory = factory;
    view->prev = (WNDPROC)SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)win_view_proc);
    view->next = win_views;
    win_views = view;
    host_post_fmt("view_event", "%d\t%s\t0\t", window_id, id);
  }
  list = jget(root, "params");
  for (JNode *c = list ? list->child : NULL; c; c = c->next) {
    WinView *v = win_view_find(window_id, jstr(c, "id", ""));
    if (!v || !v->factory || !v->factory->update) continue;
    char *params_text = win_params_json(jget(c, "params"));
    if (params_text) v->factory->update(v->hwnd, params_text);
    SDL_free(params_text);
  }
  // 布局
  list = jget(root, "layout");
  int n = jcount(list);
  WinView **ordered = n ? SDL_calloc((size_t)n, sizeof(WinView *)) : NULL;
  int count = 0;
  for (JNode *c = list ? list->child : NULL; c; c = c->next) {
    WinView *v = win_view_find(window_id, jstr(c, "id", ""));
    if (!v) continue;
    v->z = (int)jnum(c, "z", 0);
    v->interactive = jbool(c, "interactive", 1);
    double frame[4], clip[4];
    win_rect_values(jget(c, "frame"), frame);
    win_rect_values(jget(c, "clip"), clip);
    int visible = jbool(c, "visible", 1) && clip[2] > 0 && clip[3] > 0;
    int x = (int)SDL_roundf((float)(frame[0] / unit)), y = (int)SDL_roundf((float)(frame[1] / unit));
    int w = (int)SDL_roundf((float)(frame[2] / unit)), h = (int)SDL_roundf((float)(frame[3] / unit));
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    SetWindowPos(v->hwnd, NULL, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    if (visible) {
      // 可见区域：clip（带圆角时用圆角矩形）减去各块 covers，坐标换到视图自己的原点
      int cx = (int)SDL_roundf((float)(clip[0] / unit)) - x, cy = (int)SDL_roundf((float)(clip[1] / unit)) - y;
      int cw = (int)SDL_roundf((float)(clip[2] / unit)), ch = (int)SDL_roundf((float)(clip[3] / unit));
      HRGN region;
      JNode *radii = jget(c, "clip_radii");
      double r[4];
      win_rect_values(radii, r);
      if (jbool(c, "clip_rounded", 0) && r[0] > 0) {
        int d = (int)SDL_roundf((float)(r[0] / unit * 2));
        region = CreateRoundRectRgn(cx, cy, cx + cw + 1, cy + ch + 1, d, d);
      } else {
        region = CreateRectRgn(cx, cy, cx + cw, cy + ch);
      }
      JNode *covers = jget(c, "covers");
      for (JNode *cover = covers ? covers->child : NULL; cover; cover = cover->next) {
        double q[4];
        win_rect_values(cover, q);
        int qx = (int)SDL_floorf((float)(q[0] / unit)) - x, qy = (int)SDL_floorf((float)(q[1] / unit)) - y;
        int qw = (int)SDL_ceilf((float)(q[2] / unit)), qh = (int)SDL_ceilf((float)(q[3] / unit));
        HRGN hole = CreateRectRgn(qx, qy, qx + qw, qy + qh);
        CombineRgn(region, region, hole, RGN_DIFF);
        DeleteObject(hole);
      }
      SetWindowRgn(v->hwnd, region, TRUE);   // 系统接管区域对象
    }
    // 不透明度：分层窗口（Windows 8 起支持子窗口分层）
    double opacity = jnum(c, "opacity", 1);
    LONG_PTR ex = GetWindowLongPtrW(v->hwnd, GWL_EXSTYLE);
    if (opacity < 0.999) {
      if (!(ex & WS_EX_LAYERED)) SetWindowLongPtrW(v->hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
      SetLayeredWindowAttributes(v->hwnd, 0, (BYTE)SDL_clamp((int)SDL_roundf((float)(opacity * 255)), 0, 255), LWA_ALPHA);
    } else if (ex & WS_EX_LAYERED) {
      SetWindowLongPtrW(v->hwnd, GWL_EXSTYLE, ex & ~(LONG_PTR)WS_EX_LAYERED);
    }
    ShowWindow(v->hwnd, visible ? SW_SHOWNA : SW_HIDE);
    if (ordered) ordered[count++] = v;
  }
  // 层叠：z 小的在下。按顺序逐个放到上一个的上面
  if (ordered && count > 1) {
    qsort(ordered, (size_t)count, sizeof(WinView *), win_view_cmp);
    for (int i = 1; i < count; ++i) {
      SetWindowPos(ordered[i]->hwnd, ordered[i - 1]->hwnd, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
  }
  SDL_free(ordered);
  json_free(&doc);
}

// ---- 窗口消息 ----

// 键盘焦点在原生视图（或它的子控件）上时收回主窗口。Win32 点父窗口的客户区不会自动收回，不做的话点过原生
// 文本框之后，再点 Moonbow 的输入框打字仍进原生文本框。
static void win_reclaim_focus(HWND hwnd) {
  HWND focus = GetFocus();
  if (focus && focus != hwnd && IsChild(hwnd, focus)) SetFocus(hwnd);
}

static LRESULT CALLBACK host_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  WinHost *h = win_host_of(hwnd);
  if (!h) return DefWindowProcW(hwnd, msg, wp, lp);
  if (msg == win_reclaim_focus_message()) {
    win_reclaim_focus(hwnd);
    return 0;
  }
  switch (msg) {
    // 按在 Moonbow 画面上（原生视图之外，或视图被挖空的地方，这些点击落到主窗口）
    case WM_LBUTTONDOWN: case WM_RBUTTONDOWN: case WM_MBUTTONDOWN: case WM_XBUTTONDOWN:
      win_reclaim_focus(hwnd);
      break;
    case WM_GETOBJECT:
      if ((LONG)lp == UiaRootObjectId) {
        win_note_query();
        IRawElementProviderSimple *provider = uia_provider(h->id, 0);
        if (provider) {
          LRESULT result = UiaReturnRawElementProvider(hwnd, wp, lp, provider);
          IRawElementProviderSimple_Release(provider);
          return result;
        }
      }
      break;
    case WM_COMMAND:
      // 菜单栏选中（不是控件通知：lParam 为 0，HIWORD(wParam) 为 0）
      if (HIWORD(wp) == 0 && lp == 0 && LOWORD(wp) >= WIN_MENU_BASE && (int)(LOWORD(wp) - WIN_MENU_BASE) < win_menu_count) {
        host_post("menu", win_menu_ids[LOWORD(wp) - WIN_MENU_BASE]);
        return 0;
      }
      break;
    case WM_SETTINGCHANGE:
      // 系统设置变了：语言（"intl"）、透明效果（和主题颜色一起通知）、减少动态效果、滚动条样式，
      // 值都在 MoonBit 一侧重新读
      if (lp && !wcscmp((const WCHAR *)lp, L"intl")) host_post("locale", "");
      else if (lp && !wcscmp((const WCHAR *)lp, L"ImmersiveColorSet")) host_post("reduce_transparency", "");
      else if (wp == SPI_SETCLIENTAREAANIMATION) host_post("reduce_motion", "");
      else if (wp == SPI_SETWORKAREA) host_post("displays", "");
      else if (!lp || (lp && !wcscmp((const WCHAR *)lp, L"Accessibility"))) host_post("scrollers", "");
      break;
    case WM_NCDESTROY: {
      WNDPROC prev = h->prev;
      SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)prev);
      return CallWindowProcW(prev, hwnd, msg, wp, lp);
    }
    default: break;
  }
  return CallWindowProcW(h->prev, hwnd, msg, wp, lp);
}

// ---- 显示器、透明窗口和弹层窗口 ----

// 显示器的设备接口路径（含型号和连接的端口），重启后不变。
static void os_display_id(const SDL_Rect *bounds, char *out, size_t size) {
  RECT area = { bounds->x, bounds->y, bounds->x + bounds->w, bounds->y + bounds->h };
  MONITORINFOEXW info;
  info.cbSize = sizeof(info);
  DISPLAY_DEVICEW device = { .cb = sizeof(device) };
  out[0] = 0;
  if (!GetMonitorInfoW(MonitorFromRect(&area, MONITOR_DEFAULTTONEAREST), (MONITORINFO *)&info)) return;
  if (!EnumDisplayDevicesW(info.szDevice, 0, &device, EDD_GET_DEVICE_INTERFACE_NAME)) return;
  if (!WideCharToMultiByte(CP_UTF8, 0, device.DeviceID, -1, out, (int)size, NULL, NULL)) out[0] = 0;
}

static int os_transparent(void) { return 1; }

// 系统背景材质要 Windows 11 22H2（内部版本 22621）。
static int os_backdrop(SDL_Window *target, int kind) {
  typedef struct { int left, right, top, bottom; } Margins;
  typedef HRESULT(WINAPI * SetAttribute)(HWND, DWORD, LPCVOID, DWORD);
  typedef HRESULT(WINAPI * ExtendFrame)(HWND, const Margins *);
  typedef LONG(WINAPI * GetVersionFn)(OSVERSIONINFOW *);
  static int ready;
  static SetAttribute set_attribute;
  static ExtendFrame extend_frame;
  if (!ready) {
    ready = 1;
    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    GetVersionFn version = ntdll ? (GetVersionFn)(void *)GetProcAddress(ntdll, "RtlGetVersion") : NULL;
    OSVERSIONINFOW info = { .dwOSVersionInfoSize = sizeof(info) };
    HMODULE dwm = version && version(&info) == 0 && info.dwBuildNumber >= 22621 ? LoadLibraryW(L"dwmapi.dll") : NULL;
    if (dwm) {
      set_attribute = (SetAttribute)(void *)GetProcAddress(dwm, "DwmSetWindowAttribute");
      extend_frame = (ExtendFrame)(void *)GetProcAddress(dwm, "DwmExtendFrameIntoClientArea");
    }
  }
  if (!set_attribute || !extend_frame) return 0;
  if (!kind) return 1;
  HWND hwnd = (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(target), SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
  // 材质只画在窗口边框里，把边框扩到整个客户区
  const Margins all = { -1, -1, -1, -1 };
  const int material = kind == 2 ? 2 /* DWMSBT_MAINWINDOW */ : 3 /* DWMSBT_TRANSIENTWINDOW */;
  return SUCCEEDED(extend_frame(hwnd, &all)) &&
      SUCCEEDED(set_attribute(hwnd, 38 /* DWMWA_SYSTEMBACKDROP_TYPE */, &material, sizeof(material)));
}

static const WCHAR surface_proc_prop[] = L"MoonbowSurfaceProc";
static const WCHAR surface_owner_prop[] = L"MoonbowSurfaceOwner";

// 弹层窗口的内容在父窗口的语义树里：读屏按鼠标位置找到弹层窗口时，交出父窗口的根，由它按屏幕坐标继续找。
static LRESULT CALLBACK surface_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  WNDPROC prev = (WNDPROC)GetPropW(hwnd, surface_proc_prop);
  if (msg == WM_GETOBJECT && (LONG)lp == UiaRootObjectId) {
    win_note_query();
    IRawElementProviderSimple *provider = uia_provider((int)(INT_PTR)GetPropW(hwnd, surface_owner_prop), 0);
    if (provider) {
      LRESULT result = UiaReturnRawElementProvider(hwnd, wp, lp, provider);
      IRawElementProviderSimple_Release(provider);
      return result;
    }
  }
  return prev ? CallWindowProcW(prev, hwnd, msg, wp, lp) : DefWindowProcW(hwnd, msg, wp, lp);
}

static HWND surface_hwnd(SDL_Window *surface) {
  return (HWND)SDL_GetPointerProperty(SDL_GetWindowProperties(surface), SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
}

static void os_surface_added(SDL_Window *surface, int owner_id) {
  HWND hwnd = surface_hwnd(surface);
  SetPropW(hwnd, surface_owner_prop, (HANDLE)(INT_PTR)owner_id);
  SetPropW(hwnd, surface_proc_prop, (HANDLE)GetWindowLongPtrW(hwnd, GWLP_WNDPROC));
  SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)surface_proc);
}

static void os_surface_removed(SDL_Window *surface) {
  HWND hwnd = surface_hwnd(surface);
  LONG_PTR prev = (LONG_PTR)GetPropW(hwnd, surface_proc_prop);
  if (prev) SetWindowLongPtrW(hwnd, GWLP_WNDPROC, prev);
  UiaReturnRawElementProvider(hwnd, 0, 0, NULL);
  RemovePropW(hwnd, surface_proc_prop);
  RemovePropW(hwnd, surface_owner_prop);
}

// 新窗口（`window` 已选中）：接管消息、挂菜单、建读屏节点表
void gpui_host_window_added(void) {
  ax_init();
  HWND hwnd = native_hwnd();
  if (!hwnd) return;
  WinHost *h = SDL_calloc(1, sizeof(WinHost));
  if (!h) return;
  h->hwnd = hwnd;
  h->id = (int)SDL_GetWindowID(window);
  h->custom = (SDL_GetWindowFlags(window) & SDL_WINDOW_BORDERLESS) != 0;
  SDL_LockMutex(ax_lock);
  h->next = win_hosts;
  win_hosts = h;
  AxWindow *w = SDL_calloc(1, sizeof(AxWindow));
  if (w) {
    w->id = h->id;
    w->unit = 1;
    w->next = ax_windows;
    ax_windows = w;
  }
  SDL_UnlockMutex(ax_lock);
  h->prev = (WNDPROC)SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)host_proc);
  ax_cache_geometry(window);
  if (win_menu_json) {
    JDoc doc;
    JNode *bar = json_parse(&doc, win_menu_json);
    if (bar) win_menu_apply_to(h, bar, 1);
    json_free(&doc);
  }
}

void gpui_host_window_removed(void) {
  int id = (int)SDL_GetWindowID(window);
  WinHost *host = NULL;
  SDL_LockMutex(ax_lock);
  for (WinHost **link = &win_hosts; *link; link = &(*link)->next) {
    if ((*link)->id == id) { host = *link; *link = host->next; break; }
  }
  AxWindow **alink = &ax_windows;
  while (*alink) {
    if ((*alink)->id == id) {
      AxWindow *gone = *alink;
      *alink = gone->next;
      ax_clear_nodes(gone);
      SDL_free(gone->title);
      SDL_free(gone->changes);
      SDL_free(gone);
      break;
    }
    alink = &(*alink)->next;
  }
  SDL_UnlockMutex(ax_lock);
  // 这个窗口的原生视图随窗口一起销毁
  for (WinView *v = win_views, *next; v; v = next) {
    next = v->next;
    if (v->window_id == id) win_view_destroy(v);
  }
  if (host) {
    UiaReturnRawElementProvider(host->hwnd, 0, 0, NULL);   // 断开读屏提供者
    if (host->menu) { SetMenu(host->hwnd, NULL); DestroyMenu(host->menu); }
    SetWindowLongPtrW(host->hwnd, GWLP_WNDPROC, (LONG_PTR)host->prev);
    SDL_free(host);
  }
}

moonbit_bytes_t gpui_host_app_name(void) {
  WCHAR path[MAX_PATH];
  DWORD n = GetModuleFileNameW(NULL, path, MAX_PATH);
  if (!n) return copy_text("Moonbow");
  WCHAR *base = wcsrchr(path, L'\\');
  base = base ? base + 1 : path;
  WCHAR *dot = wcsrchr(base, L'.');
  if (dot) *dot = 0;
  char *utf8 = win_narrow(base);
  moonbit_bytes_t result = copy_text(utf8);
  SDL_free(utf8);
  return result;
}
