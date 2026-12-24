// Windows、Linux 的显示器、窗口位置和状态、窗口种类、弹层窗口（SDL3），由 native.c 包含。坐标约定见
// docs/windows.md：桌面坐标用 SDL 的窗口坐标，Windows、X11 是物理像素，Wayland 是逻辑像素；窗口坐标
// 是逻辑像素。规则（恢复、定位、父子关系）都在 MoonBit 一侧。

// 各平台的实现在 windows_host.h.inc、linux_host.h.inc。
// 显示器跨重启不变的标识；没有时写成空串，改用名字。
static void os_display_id(const SDL_Rect *bounds, char *out, size_t size);
// 系统能不能按画面的透明度混合窗口。
static int os_transparent(void);
// 窗口后面的模糊：0 能不能用，1 亚克力，2 云母。
static int os_backdrop(SDL_Window *target, int kind);
// 弹层窗口创建后、销毁前：读屏问到它时转给父窗口。
static void os_surface_added(SDL_Window *surface, int owner_id);
static void os_surface_removed(SDL_Window *surface);

static int on_wayland(void) {
  const char *driver = SDL_GetCurrentVideoDriver();
  return driver && !strcmp(driver, "wayland");
}

// 一个逻辑像素占多少桌面坐标。
static float window_unit(SDL_Window *target) {
  float unit = SDL_GetWindowDisplayScale(target) / SDL_GetWindowPixelDensity(target);
  return unit > 0 ? unit : 1;
}

// ---- 启动和能力 ----

// 事件循环开始前调用：显示器和能力要在第一个窗口创建之前知道。和 `gpui_sdl_stop` 成对。
int32_t gpui_sdl_start(void) {
  SDL_SetHint(SDL_HINT_IME_IMPLEMENTED_UI, "composition");
  return SDL_Init(SDL_INIT_VIDEO);
}

void gpui_sdl_stop(void) { SDL_QuitSubSystem(SDL_INIT_VIDEO); }

enum { FEATURE_POSITION = 1, FEATURE_ON_TOP = 2, FEATURE_TRANSPARENT = 4, FEATURE_BLUR = 8, FEATURE_POPUPS = 16 };

int32_t gpui_sdl_features(void) {
  int features = 0;
  // Wayland 不让应用知道和设置窗口位置，也没有置顶
  if (!on_wayland()) features |= FEATURE_POSITION | FEATURE_ON_TOP;
  if (os_transparent()) {
    features |= FEATURE_TRANSPARENT;
    if (os_backdrop(NULL, 0)) features |= FEATURE_BLUR;
    // 3.4 之前弹层窗口会抢走键盘焦点，也不能关掉系统的位置修正
    if (SDL_GetVersion() >= SDL_VERSIONNUM(3, 4, 0)) features |= FEATURE_POPUPS;
  }
  return features;
}

// ---- 显示器 ----

static void put_json_string(SDL_IOStream *out, const char *text) {
  SDL_WriteIO(out, "\"", 1);
  for (const char *c = text; *c; ++c) {
    if (*c == '"' || *c == '\\') SDL_WriteIO(out, "\\", 1);
    if ((unsigned char)*c >= 0x20) SDL_WriteIO(out, c, 1);
  }
  SDL_WriteIO(out, "\"", 1);
}

static void put_rect(SDL_IOStream *out, const char *key, const SDL_Rect *r) {
  SDL_IOprintf(out, ",\"%s\":[%d,%d,%d,%d]", key, r->x, r->y, r->w, r->h);
}

// 显示器列表，格式见 windows.mbt 的 `parse_displays`。SDL 把主显示器放在最前。
moonbit_bytes_t gpui_sdl_displays(void) {
  int count = 0;
  SDL_DisplayID *displays = SDL_GetDisplays(&count);
  SDL_IOStream *out = SDL_IOFromDynamicMem();
  if (!displays || !out) {
    SDL_free(displays);
    if (out) SDL_CloseIO(out);
    return copy_text("[]");
  }
  SDL_WriteIO(out, "[", 1);
  for (int i = 0; i < count; ++i) {
    SDL_Rect bounds = {0}, work = {0};
    SDL_GetDisplayBounds(displays[i], &bounds);
    if (!SDL_GetDisplayUsableBounds(displays[i], &work)) work = bounds;
    const char *name = SDL_GetDisplayName(displays[i]);
    if (!name) name = "";
    char id[512] = {0};
    os_display_id(&bounds, id, sizeof(id));
    if (!id[0]) {
      // 几台同名的显示器按顺序编号
      int same = 0;
      for (int j = 0; j < i; ++j) {
        const char *other = SDL_GetDisplayName(displays[j]);
        if (other && !strcmp(other, name)) ++same;
      }
      if (same) SDL_snprintf(id, sizeof(id), "%s#%d", name, same + 1);
      else SDL_strlcpy(id, name, sizeof(id));
    }
    float unit = SDL_GetDisplayContentScale(displays[i]);
    if (unit <= 0) unit = 1;
    const SDL_DisplayMode *mode = SDL_GetCurrentDisplayMode(displays[i]);
    float density = mode && mode->pixel_density > 0 ? mode->pixel_density : 1;
    SDL_IOprintf(out, "%s{\"id\":", i ? "," : "");
    put_json_string(out, id);
    SDL_IOprintf(out, ",\"name\":");
    put_json_string(out, name);
    put_rect(out, "bounds", &bounds);
    put_rect(out, "work", &work);
    SDL_IOprintf(out, ",\"scale\":%g,\"unit\":%g}", density * unit, unit);
  }
  SDL_WriteIO(out, "]", 1);
  moonbit_bytes_t json = copy_bytes(SDL_GetPointerProperty(SDL_GetIOProperties(out),
      SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL), (size_t)SDL_GetIOSize(out));
  SDL_CloseIO(out);
  SDL_free(displays);
  return json;
}

// ---- 位置和状态 ----

#define POPUP_FLAGS (SDL_WINDOW_TOOLTIP | SDL_WINDOW_POPUP_MENU)

// 选中窗口现在的样子。out：外框左上角 x、y，边框左、上、右、下（桌面坐标），内容区宽、高（逻辑像素），
// 所在显示器在 `gpui_sdl_displays` 里的下标（没有时 -1），一个逻辑像素占多少桌面坐标。返回状态：0 普通，
// 1 最小化，2 最大化，3 全屏。
int32_t gpui_sdl_geometry(double *out) {
  int x = 0, y = 0, w = 0, h = 0, top = 0, left = 0, bottom = 0, right = 0;
  SDL_GetWindowPosition(window, &x, &y);
  // 弹层窗口的位置是相对父窗口的
  for (SDL_Window *at = window; at && (SDL_GetWindowFlags(at) & POPUP_FLAGS);) {
    int px = 0, py = 0;
    at = SDL_GetWindowParent(at);
    SDL_GetWindowPosition(at, &px, &py);
    x += px;
    y += py;
  }
  SDL_GetWindowSize(window, &w, &h);
  SDL_GetWindowBordersSize(window, &top, &left, &bottom, &right);
  float unit = window_unit(window);
  out[0] = x - left;
  out[1] = y - top;
  out[2] = left;
  out[3] = top;
  out[4] = right;
  out[5] = bottom;
  out[6] = w / unit;
  out[7] = h / unit;
  out[8] = -1;
  out[9] = unit;
  SDL_DisplayID current = SDL_GetDisplayForWindow(window);
  int count = 0;
  SDL_DisplayID *displays = SDL_GetDisplays(&count);
  for (int i = 0; displays && i < count; ++i) {
    if (displays[i] == current) out[8] = i;
  }
  SDL_free(displays);
  SDL_WindowFlags flags = SDL_GetWindowFlags(window);
  if (flags & SDL_WINDOW_MINIMIZED) return 1;
  if (flags & SDL_WINDOW_FULLSCREEN) return 3;
  return flags & SDL_WINDOW_MAXIMIZED ? 2 : 0;
}

enum {
  COMMAND_MOVE = 0, COMMAND_RESIZE = 1, COMMAND_MIN_SIZE = 2, COMMAND_MAX_SIZE = 3, COMMAND_ON_TOP = 4,
  COMMAND_MINIMIZE = 5, COMMAND_MAXIMIZE = 6, COMMAND_FULLSCREEN = 7, COMMAND_RESTORE = 8, COMMAND_RESIZABLE = 9
};

// 对选中的窗口做一个操作。位置是外框左上角的桌面坐标，尺寸是内容区的逻辑像素。
void gpui_sdl_command(int32_t op, double a, double b) {
  float unit = window_unit(window);
  int w = (int)SDL_round(a * unit), h = (int)SDL_round(b * unit);
  SDL_WindowFlags flags = SDL_GetWindowFlags(window);
  switch (op) {
    case COMMAND_MOVE: {
      int top = 0, left = 0;
      SDL_GetWindowBordersSize(window, &top, &left, NULL, NULL);
      SDL_SetWindowPosition(window, (int)SDL_round(a) + left, (int)SDL_round(b) + top);
      break;
    }
    case COMMAND_RESIZE: SDL_SetWindowSize(window, SDL_max(1, w), SDL_max(1, h)); break;
    // 0 表示没有限制
    case COMMAND_MIN_SIZE: SDL_SetWindowMinimumSize(window, w, h); break;
    case COMMAND_MAX_SIZE: SDL_SetWindowMaximumSize(window, w, h); break;
    case COMMAND_ON_TOP: SDL_SetWindowAlwaysOnTop(window, a != 0); break;
    case COMMAND_MINIMIZE: SDL_MinimizeWindow(window); break;
    case COMMAND_MAXIMIZE:
      if (!(flags & SDL_WINDOW_FULLSCREEN)) SDL_MaximizeWindow(window);
      break;
    case COMMAND_FULLSCREEN:
      if (flags & SDL_WINDOW_MINIMIZED) SDL_RestoreWindow(window);
      SDL_SetWindowFullscreen(window, a != 0);
      break;
    case COMMAND_RESTORE:
      if ((flags & SDL_WINDOW_FULLSCREEN) && !(flags & SDL_WINDOW_MINIMIZED)) SDL_SetWindowFullscreen(window, false);
      else SDL_RestoreWindow(window);
      break;
    case COMMAND_RESIZABLE: SDL_SetWindowResizable(window, a != 0); break;
    default: break;
  }
}

// ---- 打开窗口 ----

// `gpui_sdl_open` 的 `options` 的各位，和 sdl_windows.mbt 的 `sdl_open_options` 一致。
enum {
  OPEN_CUSTOM = 1, OPEN_RESIZABLE = 2, OPEN_ON_TOP = 4, OPEN_TRANSPARENT = 8, OPEN_UTILITY = 16,
  OPEN_PASSIVE = 32, OPEN_MODAL = 64, OPEN_POPUP = 128, OPEN_TOOLTIP = 256
};

enum { OPEN_CHILD = OPEN_MODAL | OPEN_POPUP | OPEN_TOOLTIP };

// 建一个还没显示的窗口，尺寸是逻辑像素。摆好位置后用 `gpui_sdl_show` 显示。
static SDL_Window *create_window(const char *title, float width, float height, int options, SDL_Window *parent) {
  // 窗口还没有所在的显示器，先按父窗口或主显示器的缩放；`gpui_sdl_command` 摆放之后会重新算
  float unit = parent ? window_unit(parent) : SDL_GetDisplayContentScale(SDL_GetPrimaryDisplay());
  if (unit <= 0) unit = 1;
  SDL_WindowFlags flags = SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_HIDDEN;
  if (options & OPEN_CUSTOM) flags |= SDL_WINDOW_BORDERLESS;
  if (options & OPEN_RESIZABLE) flags |= SDL_WINDOW_RESIZABLE;
  if (options & OPEN_ON_TOP) flags |= SDL_WINDOW_ALWAYS_ON_TOP;
  if (options & OPEN_TRANSPARENT) flags |= SDL_WINDOW_TRANSPARENT;
  if (options & OPEN_UTILITY) flags |= SDL_WINDOW_UTILITY;
  if (options & OPEN_PASSIVE) flags |= SDL_WINDOW_NOT_FOCUSABLE;
  if (options & OPEN_MODAL) flags |= SDL_WINDOW_MODAL;
  if (options & OPEN_POPUP) flags |= SDL_WINDOW_POPUP_MENU | SDL_WINDOW_NOT_FOCUSABLE;
  // 鼠标落到它下面的窗口上
  if (options & OPEN_TOOLTIP) flags |= SDL_WINDOW_TOOLTIP;
  SDL_PropertiesID props = SDL_CreateProperties();
  SDL_SetStringProperty(props, SDL_PROP_WINDOW_CREATE_TITLE_STRING, title);
  SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, SDL_max(1, (int)SDL_roundf(width * unit)));
  SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, SDL_max(1, (int)SDL_roundf(height * unit)));
  SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_FLAGS_NUMBER, (Sint64)flags);
  if (options & OPEN_CHILD) {
    SDL_SetPointerProperty(props, SDL_PROP_WINDOW_CREATE_PARENT_POINTER, parent);
  }
  if (flags & POPUP_FLAGS) {
    SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_X_NUMBER, 0);
    SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_Y_NUMBER, 0);
#if SDL_VERSION_ATLEAST(3, 4, 0)
    // 位置已经按可用区域算好；Wayland 不告诉应用窗口在哪，由合成器把弹层推回屏幕里
    SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_CONSTRAIN_POPUP_BOOLEAN, on_wayland());
#endif
  }
  SDL_Window *created = SDL_CreateWindowWithProperties(props);
  SDL_DestroyProperties(props);
  return created;
}

void gpui_sdl_show(void) { SDL_ShowWindow(window); }
int32_t gpui_sdl_wayland(void) { return on_wayland(); }
int32_t gpui_sdl_backdrop(int32_t kind) { return os_backdrop(window, kind); }

// 弹层窗口（窗口种类里的 `Popup`）相对父窗口的位置，逻辑像素。
void gpui_sdl_place_popup(float x, float y) {
  float unit = window_unit(SDL_GetWindowParent(window));
  SDL_SetWindowPosition(window, (int)SDL_roundf(x * unit), (int)SDL_roundf(y * unit));
}

// ---- 超出窗口的弹层 ----
// 每一层（ui/popup_surface.mbt）是一个透明的 SDL 弹层窗口，菜单打开的子菜单以菜单的窗口为父窗口，
// Wayland 把菜单推回屏幕里时子菜单跟着走。

// 弹层窗口的属性里记着它属于哪个窗口。`Popup` 种类的窗口有自己的宿主，不带这个属性。
static const char surface_key[] = "moonbow.surface.owner";

static SDL_Window *surface_owner(SDL_Window *target) {
  Sint64 id = target ? SDL_GetNumberProperty(SDL_GetWindowProperties(target), surface_key, 0) : 0;
  return id ? SDL_GetWindowFromID((SDL_WindowID)id) : target;
}

// `parent` 是父窗口或上一层弹层，`owner` 是弹层所属的窗口。成功时选中新窗口，返回空；失败返回原因。
moonbit_bytes_t gpui_sdl_surface_open(int32_t parent, int32_t owner, int32_t interactive) {
  SDL_Window *above = SDL_GetWindowFromID((SDL_WindowID)parent);
  if (!above) return copy_text("父窗口已经关闭");
  SDL_Window *created = create_window("", 1, 1, OPEN_TRANSPARENT | (interactive ? OPEN_POPUP : OPEN_TOOLTIP), above);
  if (!created) return copy_text(SDL_GetError());
  window = created;
  SDL_SetNumberProperty(SDL_GetWindowProperties(created), surface_key, owner);
  os_surface_added(created, owner);
  return moonbit_empty_int8_array;
}

void gpui_sdl_surface_close(void) {
  os_surface_removed(window);
  SDL_DestroyWindow(window);
  window = NULL;
}

// 摆放弹层窗口，单位是逻辑像素，位置相对它的父窗口。`size` 写入绘制区的物理像素。
void gpui_sdl_surface_place(float x, float y, float width, float height, float scale, int32_t *size) {
  float unit = window_unit(surface_owner(window));
  // 内容按父窗口的缩放画，弹层落在缩放不同的显示器上时也用它
  int w = SDL_max(1, (int)SDL_ceilf(width * unit - 0.01f)), h = SDL_max(1, (int)SDL_ceilf(height * unit - 0.01f));
  int left = (int)SDL_roundf(x * unit), top = (int)SDL_roundf(y * unit);
  int old_x = 0, old_y = 0, old_w = 0, old_h = 0;
  SDL_GetWindowPosition(window, &old_x, &old_y);
  SDL_GetWindowSize(window, &old_w, &old_h);
  if (old_w != w || old_h != h) SDL_SetWindowSize(window, w, h);
  if (old_x != left || old_y != top) SDL_SetWindowPosition(window, left, top);
  if (on_wayland()) {
    // 缓冲的尺寸必须和合成器的缩放对得上；还没生效时先按现在的画，尺寸变化的事件到了再画一次
    SDL_GetWindowSizeInPixels(window, &size[0], &size[1]);
  } else {
    size[0] = SDL_max(1, (int)SDL_roundf(width * scale));
    size[1] = SDL_max(1, (int)SDL_roundf(height * scale));
  }
}

void gpui_sdl_hide(void) { SDL_HideWindow(window); }

// 鼠标指针在哪个窗口上，不在本应用的窗口上时是 0。
int32_t gpui_sdl_mouse_window(void) {
  SDL_Window *under = SDL_GetMouseFocus();
  return under ? (int32_t)SDL_GetWindowID(under) : 0;
}

// ---- Wayland 的标题栏拖动 ----
// `xdg_toplevel.move` 要用按下时的 seat 和 serial，只有 SDL 的命中测试返回“可拖动”时它才会替应用发起。所以
// 命中测试同步问 MoonBit 这一点是不是 `Div::window_drag_area`。拖动区里的按下因此不会交给应用，双击由这里
// 认出来：合成器接手拖动时指针离开窗口，很快又在原处回来就是点了一下，这时让第二次按下照常交给应用。

typedef int32_t (*drag_area_caller)(void *closure, int32_t id, double x, double y);
static drag_area_caller drag_area_call;
static void *drag_area_closure;

void gpui_sdl_install_drag_area(drag_area_caller caller, void *closure) {
  drag_area_call = caller;
  drag_area_closure = closure;
}

static struct {
  SDL_WindowID id;     // 指针最近一次落在哪个窗口的拖动区
  SDL_Point at;
  bool inside;
  Uint64 pressed_at;   // 从拖动区离开的时间，0 是没有
} title_drag;

enum { DOUBLE_CLICK_MS = 500, DOUBLE_CLICK_SLOP = 4 };

static bool title_clicked_once(SDL_WindowID id, float x, float y) {
  return title_drag.pressed_at && title_drag.id == id &&
      SDL_GetTicksNS() - title_drag.pressed_at < SDL_MS_TO_NS(DOUBLE_CLICK_MS) &&
      SDL_fabsf(x - title_drag.at.x) <= DOUBLE_CLICK_SLOP && SDL_fabsf(y - title_drag.at.y) <= DOUBLE_CLICK_SLOP;
}

static SDL_HitTestResult drag_area_hit(SDL_Window *target, const SDL_Point *at) {
  if (!drag_area_call || !on_wayland()) return SDL_HITTEST_NORMAL;
  SDL_WindowID id = SDL_GetWindowID(target);
  float unit = window_unit(target);
  if (!drag_area_call(drag_area_closure, (int32_t)id, at->x / unit, at->y / unit)) {
    title_drag.inside = false;
    return SDL_HITTEST_NORMAL;
  }
  if (title_clicked_once(id, (float)at->x, (float)at->y)) return SDL_HITTEST_NORMAL;
  title_drag.id = id;
  title_drag.at = *at;
  title_drag.inside = true;
  title_drag.pressed_at = 0;
  return SDL_HITTEST_DRAGGABLE;
}

// 事件循环取到事件时调用，认出标题栏的双击。
static void drag_area_event(const SDL_Event *e) {
  if (e->type == SDL_EVENT_WINDOW_MOUSE_LEAVE && title_drag.inside && e->window.windowID == title_drag.id) {
    title_drag.inside = false;
    title_drag.pressed_at = e->common.timestamp;
  } else if (e->type == SDL_EVENT_MOUSE_BUTTON_DOWN && e->button.button == SDL_BUTTON_LEFT &&
             title_clicked_once(e->button.windowID, e->button.x, e->button.y)) {
    title_drag.pressed_at = 0;
    char id[16];
    SDL_snprintf(id, sizeof(id), "%u", (unsigned)e->button.windowID);
    host_post("title_double_click", id);
  }
}
