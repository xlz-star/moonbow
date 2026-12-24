// Linux 宿主：把 D-Bus（通知、托盘、AT-SPI）、窗口外壳、系统设置接到 MoonBit 的 `gpui_host_*` 接口。
// 整体说明见 docs/host-windows-linux.md。

#include "linux_dbus.h.inc"
#include "linux_tray.h.inc"
#include "linux_atspi.h.inc"

// ---- 窗口外壳：拖动 ----

// X11：给根窗口发 `_NET_WM_MOVERESIZE`，让窗口管理器开始拖动（和 GTK、Qt 一样）。Xlib 在运行时加载。
typedef unsigned long XAtom;
typedef struct {
  int type;
  unsigned long serial;
  int send_event;
  void *display;
  unsigned long window;
  XAtom message_type;
  int format;
  union { char b[20]; short s[10]; long l[5]; } data;
} XClientMessage;
typedef union { int type; XClientMessage client; long pad[24]; } XAnyEvent;

static void os_start_move(SDL_Window *target) {
  const char *driver = SDL_GetCurrentVideoDriver();
  // Wayland 的拖动在按下时由 SDL 的命中测试发起，见 sdl_windows.h.inc 的 `drag_area_hit`
  if (!driver || strcmp(driver, "x11")) return;
  SDL_PropertiesID props = SDL_GetWindowProperties(target);
  void *display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
  unsigned long xwindow = (unsigned long)SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
  if (!display || !xwindow) return;
  static void *xlib;
  if (!xlib) xlib = dlopen("libX11.so.6", RTLD_LAZY | RTLD_LOCAL);
  if (!xlib) return;
  XAtom (*intern)(void *, const char *, int) = dlsym(xlib, "XInternAtom");
  int (*ungrab)(void *, unsigned long) = dlsym(xlib, "XUngrabPointer");
  int (*query)(void *, unsigned long, unsigned long *, unsigned long *, int *, int *, int *, int *, unsigned *) =
      dlsym(xlib, "XQueryPointer");
  int (*send)(void *, unsigned long, int, long, void *) = dlsym(xlib, "XSendEvent");
  int (*flush)(void *) = dlsym(xlib, "XFlush");
  unsigned long (*default_root)(void *, int) = dlsym(xlib, "XRootWindow");
  if (!intern || !ungrab || !query || !send || !flush || !default_root) return;
  int screen = (int)SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_SCREEN_NUMBER, 0);
  unsigned long root = default_root(display, screen);
  unsigned long root_return = 0, child = 0;
  int rx = 0, ry = 0, wx = 0, wy = 0;
  unsigned mask = 0;
  if (!query(display, xwindow, &root_return, &child, &rx, &ry, &wx, &wy, &mask)) return;
  // 左键已经松开：不要开始拖动（否则窗口会跟着鼠标直到下一次点击）
  if (!(mask & (1u << 8))) return;
  // SDL 在按下按键时抓取了鼠标，先放开，窗口管理器才能接手
  ungrab(display, 0);
  XAnyEvent event;
  memset(&event, 0, sizeof(event));
  event.client.type = 33;   // ClientMessage
  event.client.display = display;
  event.client.window = xwindow;
  event.client.message_type = intern(display, "_NET_WM_MOVERESIZE", 0);
  event.client.format = 32;
  // 起点用按下处而不是现在的指针位置：开始拖动推迟到本轮事件结束，指针已经走开了，用现在的位置窗口会一直落后这一段
  event.client.data.l[0] = rx - wx + (long)left_press.x;
  event.client.data.l[1] = ry - wy + (long)left_press.y;
  event.client.data.l[2] = 8;   // _NET_WM_MOVERESIZE_MOVE
  event.client.data.l[3] = 1;   // 左键
  event.client.data.l[4] = 1;   // 来源：应用
  send(display, root, 0, (1L << 19) | (1L << 20), &event);   // SubstructureNotify | SubstructureRedirect
  flush(display);
}

// ---- 显示器和透明窗口 ----

// SDL 从 EDID、合成器取的显示器名字就是稳定标识。
static void os_display_id(const SDL_Rect *bounds, char *out, size_t size) {
  (void)bounds;
  (void)size;
  out[0] = 0;
}

// Wayland 的合成器总能混合透明窗口；X11 要有合成器在运行，它占着 `_NET_WM_CM_S<屏幕号>` 选区。
static int os_transparent(void) {
  const char *driver = SDL_GetCurrentVideoDriver();
  if (!driver || strcmp(driver, "x11")) return driver && !strcmp(driver, "wayland");
  void *xlib = dlopen("libX11.so.6", RTLD_LAZY | RTLD_LOCAL);
  if (!xlib) return 0;
  void *(*open_display)(const char *) = dlsym(xlib, "XOpenDisplay");
  int (*close_display)(void *) = dlsym(xlib, "XCloseDisplay");
  int (*default_screen)(void *) = dlsym(xlib, "XDefaultScreen");
  XAtom (*intern)(void *, const char *, int) = dlsym(xlib, "XInternAtom");
  unsigned long (*selection_owner)(void *, XAtom) = dlsym(xlib, "XGetSelectionOwner");
  void *display = open_display && close_display && default_screen && intern && selection_owner ? open_display(NULL) : NULL;
  if (!display) return 0;
  char name[32];
  SDL_snprintf(name, sizeof(name), "_NET_WM_CM_S%d", default_screen(display));
  int composited = selection_owner(display, intern(display, name, 0)) != 0;
  close_display(display);
  return composited;
}

// 桌面环境没有通用的窗口模糊接口。
static int os_backdrop(SDL_Window *target, int kind) {
  (void)target;
  (void)kind;
  return 0;
}

// AT-SPI 只看得到窗口的语义树，弹层窗口不在里面，不用转发。
static void os_surface_added(SDL_Window *surface, int owner_id) {
  (void)surface;
  (void)owner_id;
}

static void os_surface_removed(SDL_Window *surface) { (void)surface; }

// ---- 窗口 ----

static void os_client_origin(SDL_Window *target, int *x, int *y) { SDL_GetWindowPosition(target, x, y); }

static void os_window_focus(int id, int gained) {
  if (lx_atspi) lx_window_focus(id, gained);
}

// 剪贴板、拖放在这个会话里要的东西（linux_io.h.inc）
static void io_session_start(void);
static void io_session_stop(void);

// 新窗口（`window` 已选中）：建读屏节点表，第一个窗口时启动 D-Bus 线程
void gpui_host_window_added(void) {
  ax_init();
  SDL_LockMutex(ax_lock);
  AxWindow *w = SDL_calloc(1, sizeof(AxWindow));
  if (w) {
    w->id = (int)SDL_GetWindowID(window);
    w->unit = 1;
    w->next = ax_windows;
    ax_windows = w;
  }
  SDL_UnlockMutex(ax_lock);
  ax_cache_geometry(window);
  if (live_windows == 1) io_session_start();
  if (!lx_thread) {
    // 应用名：可执行文件名（通知、托盘的标题）
    char path[512];
    ssize_t n = readlink("/proc/self/exe", path, sizeof(path) - 1);
    if (n > 0) {
      path[n] = 0;
      const char *base = strrchr(path, '/');
      SDL_strlcpy(lx_app_name, base ? base + 1 : path, sizeof(lx_app_name));
      // MoonBit 的原生可执行文件在 Linux 上也叫 `*.exe`，应用名不带后缀
      size_t length = SDL_strlen(lx_app_name);
      if (length > 4 && !SDL_strcmp(lx_app_name + length - 4, ".exe")) lx_app_name[length - 4] = 0;
    }
    lx_dbus_start();
  }
}

void gpui_host_window_removed(void) {
  int id = (int)SDL_GetWindowID(window);
  if (ax_lock) {
    SDL_LockMutex(ax_lock);
    AxWindow **link = &ax_windows;
    while (*link) {
      if ((*link)->id == id) {
        AxWindow *gone = *link;
        *link = gone->next;
        ax_clear_nodes(gone);
        SDL_free(gone->title);
        SDL_free(gone->changes);
        SDL_free(gone);
        break;
      }
      link = &(*link)->next;
    }
    SDL_UnlockMutex(ax_lock);
  }
  // 最后一个窗口：停 D-Bus 线程（退出前释放托盘的总线名）
  if (live_windows == 1) {
    io_session_stop();
    lx_dbus_stop();
  }
}

moonbit_bytes_t gpui_host_app_name(void) { return copy_text(lx_app_name); }

// ---- 菜单栏 ----
// Linux 没有系统级的窗口菜单栏标准（GNOME 没有，KDE 的全局菜单、Unity 的 appmenu 各有一套协议）。菜单栏由
// 框架自绘（`kit` 的 `AppMenuBar`，读 `App::menu_bar`），原生层什么也不做。

void gpui_host_menu_set_bar(moonbit_bytes_t json) { (void)json; }
void gpui_host_menu_clear_bar(void) {}

// ---- 原生视图 ----
// Linux 不支持：SDL 在 X11、Wayland 上都不公开子窗口、子表面的创建接口，要自己向 X 服务器或 Wayland
// 合成器创建，且两者的“盖住 Moonbow 画面”（X11 的 XShape、Wayland 的子表面混合）都不能和 wgpu 的
// 交换链可靠合成。视图创建一律失败，应用收到 `Failed`。

void gpui_host_views_install_hit(void *caller, void *closure) { (void)caller; (void)closure; }
void gpui_host_views_hit_result(moonbit_bytes_t id) { (void)id; }

void gpui_host_views_sync(int32_t window_id, moonbit_bytes_t json) {
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  JNode *create = jget(root, "create");
  if (create) {
    for (JNode *c = create->child; c; c = c->next) {
      host_post_fmt("view_event", "%d\t%s\t1\t%s", window_id, jstr(c, "id", ""),
          "Linux 宿主不支持原生视图（X11、Wayland 没有可以和 wgpu 交换链合成的子窗口）");
    }
  }
  json_free(&doc);
}
