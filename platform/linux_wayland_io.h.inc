// Wayland：拖放的来源一方和键盘布局。由 linux_io.h.inc 包含。
//
// 开始拖放要有按下鼠标那次事件的编号（serial），SDL 不公开它，所以在 SDL 的连接里自己再绑定一次
// `wl_seat`，拿到鼠标按下的编号和键盘布局。对象都在默认队列里，由 SDL 处理事件时分发。接口描述
// （`wl_seat_interface` 等）是 libwayland-client 导出的符号，不需要头文件。

typedef struct { const char *name; int version; } WlInterface;   // 后面的成员用不到
typedef void WlProxy;
typedef int32_t WlFixed;

static struct {
  void *lib;
  WlProxy *(*construct)(WlProxy *, uint32_t, const WlInterface *, ...);
  WlProxy *(*construct_versioned)(WlProxy *, uint32_t, const WlInterface *, uint32_t, ...);
  void (*marshal)(WlProxy *, uint32_t, ...);
  int (*listen)(WlProxy *, void (**)(void), void *);
  void (*destroy)(WlProxy *);
  uint32_t (*version)(WlProxy *);
  int (*flush)(void *);
  const WlInterface *registry, *seat, *pointer, *keyboard, *compositor, *surface, *shm, *shm_pool, *buffer, *manager, *source, *device, *offer;
} wl;

static struct {
  void *display;
  WlProxy *registry, *seat, *pointer, *keyboard, *compositor, *shm, *manager;
  uint32_t seat_name;
  uint32_t press_serial;     // 左键按下的编号，松开后为 0
  char groups[8][64];        // 键盘布局各组的名字
  int group;
} ws;

static struct {
  IoSource *data;
  SDL_WindowID from, inside;
  WlProxy *source, *device, *offer, *icon, *buffer;
  bool dropped;              // 已经放在自己的窗口里
  uint32_t action;           // 合成器选定的操作：1 复制，2 移动
} wd;

static bool wl_load(void) {
  static int state;
  if (state) return state > 0;
  state = -1;
  void *lib = dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_LOCAL);
  if (!lib) return false;
  #define W_SYM(field, name) do { *(void **)&wl.field = dlsym(lib, name); if (!wl.field) { dlclose(lib); return false; } } while (0)
  W_SYM(construct, "wl_proxy_marshal_constructor");
  W_SYM(construct_versioned, "wl_proxy_marshal_constructor_versioned");
  W_SYM(marshal, "wl_proxy_marshal");
  W_SYM(listen, "wl_proxy_add_listener");
  W_SYM(destroy, "wl_proxy_destroy");
  W_SYM(version, "wl_proxy_get_version");
  W_SYM(flush, "wl_display_flush");
  W_SYM(registry, "wl_registry_interface");
  W_SYM(seat, "wl_seat_interface");
  W_SYM(pointer, "wl_pointer_interface");
  W_SYM(keyboard, "wl_keyboard_interface");
  W_SYM(compositor, "wl_compositor_interface");
  W_SYM(surface, "wl_surface_interface");
  W_SYM(shm, "wl_shm_interface");
  W_SYM(shm_pool, "wl_shm_pool_interface");
  W_SYM(buffer, "wl_buffer_interface");
  W_SYM(manager, "wl_data_device_manager_interface");
  W_SYM(source, "wl_data_source_interface");
  W_SYM(device, "wl_data_device_interface");
  W_SYM(offer, "wl_data_offer_interface");
  #undef W_SYM
  wl.lib = lib;
  state = 1;
  return true;
}

#define WL_FN(f) ((void (*)(void))(f))

// 发一个析构请求并释放代理对象
static void wl_drop(WlProxy **proxy, uint32_t opcode) {
  if (!*proxy) return;
  wl.marshal(*proxy, opcode);
  wl.destroy(*proxy);
  *proxy = NULL;
}

// ---- 键盘布局 ----

// 键位表是 xkb 的文本，各组的名字写成 `name[Group1]="German";` 或 `name[1]="German";`
static void wl_parse_groups(const char *text) {
  memset(ws.groups, 0, sizeof(ws.groups));
  for (const char *at = text; (at = strstr(at, "name[")); ) {
    at += 5;
    if (!strncmp(at, "Group", 5) || !strncmp(at, "group", 5)) at += 5;
    int group = SDL_atoi(at) - 1;
    const char *open = strchr(at, ']');
    if (!open) break;
    open += strspn(open, "] =");
    if (group < 0 || group >= 8 || *open != '"') continue;
    size_t length = strcspn(open + 1, "\"\n");
    SDL_strlcpy(ws.groups[group], open + 1, SDL_min(length + 1, sizeof(ws.groups[group])));
  }
}

static void wl_keymap(void *data, WlProxy *keyboard, uint32_t format, int32_t fd, uint32_t size) {
  (void)data; (void)keyboard;
  void *text = format == 1 && size ? mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0) : MAP_FAILED;
  if (text != MAP_FAILED) {
    // 内容以 NUL 结尾，不放心时按长度截断
    char *copy = SDL_strndup(text, size);
    if (copy) wl_parse_groups(copy);
    SDL_free(copy);
    munmap(text, size);
    host_post("keyboard_layout", "");
  }
  close(fd);
}
static void wl_key_enter(void *d, WlProxy *k, uint32_t serial, WlProxy *surface, void *keys) { (void)d; (void)k; (void)serial; (void)surface; (void)keys; }
static void wl_key_leave(void *d, WlProxy *k, uint32_t serial, WlProxy *surface) { (void)d; (void)k; (void)serial; (void)surface; }
static void wl_key(void *d, WlProxy *k, uint32_t serial, uint32_t time, uint32_t key, uint32_t state) { (void)d; (void)k; (void)serial; (void)time; (void)key; (void)state; }
static void wl_modifiers(void *d, WlProxy *k, uint32_t serial, uint32_t depressed, uint32_t latched, uint32_t locked, uint32_t group) {
  (void)d; (void)k; (void)serial; (void)depressed; (void)latched; (void)locked;
  if ((int)group != ws.group) {
    ws.group = (int)group;
    host_post("keyboard_layout", "");
  }
}

static void wl_layout(char *out, size_t size) {
  const char *name = ws.group >= 0 && ws.group < 8 ? ws.groups[ws.group] : "";
  if (*name) SDL_snprintf(out, size, "%s\n%s", name, name);
}

// ---- 鼠标按下的编号 ----

static void wl_pointer_enter(void *d, WlProxy *p, uint32_t serial, WlProxy *surface, WlFixed x, WlFixed y) { (void)d; (void)p; (void)serial; (void)surface; (void)x; (void)y; }
static void wl_pointer_leave(void *d, WlProxy *p, uint32_t serial, WlProxy *surface) { (void)d; (void)p; (void)serial; (void)surface; ws.press_serial = 0; }
static void wl_pointer_motion(void *d, WlProxy *p, uint32_t time, WlFixed x, WlFixed y) { (void)d; (void)p; (void)time; (void)x; (void)y; }
static void wl_pointer_button(void *d, WlProxy *p, uint32_t serial, uint32_t time, uint32_t button, uint32_t state) {
  (void)d; (void)p; (void)time;
  if (button == 0x110) ws.press_serial = state ? serial : 0;   // BTN_LEFT
}
static void wl_pointer_axis(void *d, WlProxy *p, uint32_t time, uint32_t axis, WlFixed value) { (void)d; (void)p; (void)time; (void)axis; (void)value; }

// ---- 全局对象 ----

static void (*wl_pointer_listener[])(void) = {
  WL_FN(wl_pointer_enter), WL_FN(wl_pointer_leave), WL_FN(wl_pointer_motion), WL_FN(wl_pointer_button), WL_FN(wl_pointer_axis),
};
static void (*wl_keyboard_listener[])(void) = { WL_FN(wl_keymap), WL_FN(wl_key_enter), WL_FN(wl_key_leave), WL_FN(wl_key), WL_FN(wl_modifiers) };

static void wl_capabilities(void *data, WlProxy *seat, uint32_t capabilities) {
  (void)data;
  if ((capabilities & 1) && !ws.pointer) {
    ws.pointer = wl.construct(seat, 0, wl.pointer, NULL);
    if (ws.pointer) wl.listen(ws.pointer, wl_pointer_listener, NULL);
  }
  if ((capabilities & 2) && !ws.keyboard) {
    ws.keyboard = wl.construct(seat, 1, wl.keyboard, NULL);
    if (ws.keyboard) wl.listen(ws.keyboard, wl_keyboard_listener, NULL);
  }
  // 第 1 版的 seat 没有释放鼠标、键盘的请求，只释放本地对象
  if (!(capabilities & 1) && ws.pointer) { wl.destroy(ws.pointer); ws.pointer = NULL; ws.press_serial = 0; }
  if (!(capabilities & 2) && ws.keyboard) { wl.destroy(ws.keyboard); ws.keyboard = NULL; }
}
static void (*wl_seat_listener[])(void) = { WL_FN(wl_capabilities) };

static WlProxy *wl_bind(uint32_t name, const WlInterface *interface, uint32_t version) {
  return wl.construct_versioned(ws.registry, 0, interface, version, name, interface->name, version, NULL);
}

static void wl_global(void *data, WlProxy *registry, uint32_t name, const char *interface, uint32_t version) {
  (void)data; (void)registry;
  if (!strcmp(interface, "wl_seat") && !ws.seat) {
    // 有几个 seat 时用第一个。按第 1 版绑定，只会收到上面几种事件
    ws.seat = wl_bind(name, wl.seat, 1);
    ws.seat_name = name;
    if (ws.seat) wl.listen(ws.seat, wl_seat_listener, NULL);
  } else if (!strcmp(interface, "wl_data_device_manager") && !ws.manager) {
    ws.manager = wl_bind(name, wl.manager, SDL_min(version, 3));
  } else if (!strcmp(interface, "wl_compositor") && !ws.compositor) {
    ws.compositor = wl_bind(name, wl.compositor, SDL_min(version, 4));
  } else if (!strcmp(interface, "wl_shm") && !ws.shm) {
    ws.shm = wl_bind(name, wl.shm, 1);
  }
}
static void wl_global_remove(void *data, WlProxy *registry, uint32_t name) {
  (void)data; (void)registry;
  if (ws.seat && name == ws.seat_name) wl_capabilities(NULL, ws.seat, 0);
}

static void wl_io_start(void) {
  if (ws.registry || !wl_load()) return;
  ws.display = SDL_GetPointerProperty(SDL_GetWindowProperties(window), SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, NULL);
  if (!ws.display) return;
  static void (*listener[])(void) = { WL_FN(wl_global), WL_FN(wl_global_remove) };
  ws.registry = wl.construct(ws.display, 1, wl.registry, NULL);
  if (ws.registry) wl.listen(ws.registry, listener, NULL);
  wl.flush(ws.display);
}

static void wl_drag_end(const char *result);

// SDL 退出时断开连接，之前释放自己的对象
static void wl_io_stop(void) {
  if (!ws.registry) return;
  if (wd.source) wl_drag_end("cancelled");
  WlProxy **proxies[] = { &ws.pointer, &ws.keyboard, &ws.seat, &ws.compositor, &ws.shm, &ws.manager, &ws.registry };
  for (size_t i = 0; i < SDL_arraysize(proxies); ++i) {
    if (*proxies[i]) wl.destroy(*proxies[i]);
  }
  memset(&ws, 0, sizeof(ws));
}

// ---- 拖放 ----

static void wl_drag_end(const char *result) {
  wl_drop(&wd.offer, 2);
  wl_drop(&wd.source, 1);
  wl_drop(&wd.device, 2);
  wl_drop(&wd.icon, 0);
  wl_drop(&wd.buffer, 0);
  wl.flush(ws.display);
  io_source_free(wd.data);
  memset(&wd, 0, sizeof(wd));
  io_drag_finish(result);
}

static void wl_source_target(void *d, WlProxy *s, const char *type) { (void)d; (void)s; (void)type; }

// 接收方来取内容：写进它给的管道。写的时候不能一直等，接收方可能不读
static void wl_source_send(void *data, WlProxy *source, const char *type, int32_t fd) {
  (void)data; (void)source;
  size_t size = 0, written = 0;
  const char *bytes = wd.data ? io_source_data(wd.data, type, &size) : NULL;
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  void (*previous)(int) = signal(SIGPIPE, SIG_IGN);
  while (bytes && written < size) {
    ssize_t n = write(fd, bytes + written, size - written);
    if (n > 0) { written += (size_t)n; continue; }
    if (n < 0 && errno == EINTR) continue;
    struct pollfd wait = { fd, POLLOUT, 0 };
    if (n < 0 && errno == EAGAIN && poll(&wait, 1, 2000) > 0 && (wait.revents & POLLOUT)) continue;
    break;
  }
  signal(SIGPIPE, previous);
  close(fd);
}

static void wl_source_cancelled(void *d, WlProxy *s) { (void)d; (void)s; wl_drag_end("cancelled"); }
static void wl_source_performed(void *d, WlProxy *s) {
  (void)d; (void)s;
  // 放在自己的窗口里时不会有人来取文件
  if (wd.data && !wd.dropped && !wd.inside) io_source_dropped(wd.data);
}
static void wl_source_finished(void *d, WlProxy *s) { (void)d; (void)s; wl_drag_end(wd.action == 2 ? "moved" : "copied"); }
static void wl_source_action(void *d, WlProxy *s, uint32_t action) { (void)d; (void)s; wd.action = action; }

static SDL_WindowID wl_own_window(WlProxy *surface) {
  int count = 0;
  SDL_WindowID found = 0;
  SDL_Window **windows = SDL_GetWindows(&count);
  for (int i = 0; windows && i < count && !found; ++i) {
    if (SDL_GetPointerProperty(SDL_GetWindowProperties(windows[i]), SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, NULL) == surface)
      found = SDL_GetWindowID(windows[i]);
  }
  SDL_free(windows);
  return found;
}

static void wl_offer_type(void *d, WlProxy *offer, const char *type) { (void)d; (void)offer; (void)type; }
static void wl_offer_actions(void *d, WlProxy *offer, uint32_t actions) { (void)d; (void)offer; (void)actions; }
static void (*wl_offer_listener[])(void) = { WL_FN(wl_offer_type), WL_FN(wl_offer_actions), WL_FN(wl_offer_actions) };

// 拖动期间剪贴板变化也会送来内容，和自己拖放回来的一样先收着，不用的释放
static void wl_device_offer(void *d, WlProxy *device, WlProxy *offer) {
  (void)d; (void)device;
  wl_drop(&wd.offer, 2);
  wd.offer = offer;
  wl.listen(offer, wl_offer_listener, NULL);
}
static void wl_device_enter(void *d, WlProxy *device, uint32_t serial, WlProxy *surface, WlFixed x, WlFixed y, WlProxy *offer) {
  (void)d; (void)device;
  wd.inside = surface ? wl_own_window(surface) : 0;
  const char *type = NULL;
  if (!wd.inside || !offer || !io_source_types(wd.data, &type, 1)) return;
  // 接受自己的内容，合成器才会在松手时算放下
  wl.marshal(offer, 0, serial, type);
  wl.marshal(offer, 4, 1u, 1u);
  io_push_drop(IO_DROP_ENTER, wd.inside, (float)x / 256, (float)y / 256);
}
static void wl_device_leave(void *d, WlProxy *device) {
  (void)d; (void)device;
  if (wd.inside && !wd.dropped) io_push_drop(IO_DROP_LEAVE, wd.inside, 0, 0);
  wd.inside = 0;
  if (!wd.dropped) wl_drop(&wd.offer, 2);
}
static void wl_device_motion(void *d, WlProxy *device, uint32_t time, WlFixed x, WlFixed y) {
  (void)d; (void)device; (void)time;
  if (wd.inside) io_push_drop(IO_DROP_MOVE, wd.inside, (float)x / 256, (float)y / 256);
}
static void wl_device_drop(void *d, WlProxy *device) {
  (void)d; (void)device;
  if (!wd.inside) return;
  wd.dropped = true;
  io_push_drop(IO_DROP_DONE, wd.inside, 0, 0);
  // 合成器随后报告完成（`wl_source_finished`）
  if (wd.offer) wl.marshal(wd.offer, 3);
}
static void wl_device_selection(void *d, WlProxy *device, WlProxy *offer) {
  (void)d; (void)device;
  if (offer && offer == wd.offer) wl_drop(&wd.offer, 2);
}

// 跟着指针的预览图：共享内存里的像素贴在一个表面上
static void wl_make_icon(SDL_Window *from, const IoEntry *png, double width, double height, double hot_x, double hot_y) {
  if (!png || !ws.shm || !ws.compositor) return;
  // 逻辑像素换成表面坐标，像素按窗口的缩放取整
  float unit = SDL_GetWindowDisplayScale(from) / SDL_GetWindowPixelDensity(from);
  int scale = SDL_max(1, (int)SDL_ceilf(SDL_GetWindowPixelDensity(from)));
  if (wl.version(ws.compositor) < 3) scale = 1;
  int w = SDL_max(1, (int)SDL_roundf((float)width * unit)), h = SDL_max(1, (int)SDL_roundf((float)height * unit));
  SDL_Surface *surface = io_decode_png(png, w * scale, h * scale, SDL_PIXELFORMAT_ARGB8888, true);
  if (!surface) return;
  int stride = surface->w * 4, size = stride * surface->h;
  char path[] = "/tmp/moonbow-icon-XXXXXX";
  int fd = mkstemp(path);
  if (fd >= 0) { unlink(path); fcntl(fd, F_SETFD, FD_CLOEXEC); }
  void *pixels = fd >= 0 && !ftruncate(fd, size) ? mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED;
  if (pixels != MAP_FAILED) {
    for (int y = 0; y < surface->h; ++y) memcpy((char *)pixels + (size_t)y * stride, (char *)surface->pixels + (size_t)y * surface->pitch, (size_t)stride);
    munmap(pixels, (size_t)size);
    WlProxy *pool = wl.construct(ws.shm, 0, wl.shm_pool, NULL, fd, size);
    if (pool) {
      wd.buffer = wl.construct(pool, 0, wl.buffer, NULL, 0, surface->w, surface->h, stride, 0u);   // ARGB8888
      wl_drop(&pool, 1);
    }
    if (wd.buffer) wd.icon = wl.construct(ws.compositor, 0, wl.surface, NULL);
  }
  if (fd >= 0) close(fd);
  SDL_DestroySurface(surface);
  if (wd.icon && scale > 1) wl.marshal(wd.icon, 8, scale);
  // 图的左上角在热点处，向左上挪过去
  if (wd.icon) wl.marshal(wd.icon, 1, wd.buffer, -(int)SDL_roundf((float)hot_x * unit), -(int)SDL_roundf((float)hot_y * unit));
}

static bool wl_drag_start(SDL_Window *from, IoSource *source, bool allow_move, double width, double height, double hot_x, double hot_y) {
  static void (*source_listener[])(void) = {
    WL_FN(wl_source_target), WL_FN(wl_source_send), WL_FN(wl_source_cancelled), WL_FN(wl_source_performed),
    WL_FN(wl_source_finished), WL_FN(wl_source_action),
  };
  static void (*device_listener[])(void) = {
    WL_FN(wl_device_offer), WL_FN(wl_device_enter), WL_FN(wl_device_leave), WL_FN(wl_device_motion),
    WL_FN(wl_device_drop), WL_FN(wl_device_selection),
  };
  WlProxy *origin = SDL_GetPointerProperty(SDL_GetWindowProperties(from), SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, NULL);
  // 左键已经松开；第 3 版之前的合成器不报告拖放有没有完成，不支持
  if (!origin || !ws.press_serial || !ws.manager || wl.version(ws.manager) < 3 || !ws.seat || wd.source) return false;
  const char *types[64];
  int count = io_source_types(source, types, 64);
  wd.source = wl.construct(ws.manager, 0, wl.source, NULL);
  wd.device = wl.construct(ws.manager, 1, wl.device, NULL, ws.seat);
  if (!wd.source || !wd.device) {
    wl_drop(&wd.source, 1);
    wl_drop(&wd.device, 2);
    return false;
  }
  wd.data = source;
  wd.from = SDL_GetWindowID(from);
  wl.listen(wd.source, source_listener, NULL);
  wl.listen(wd.device, device_listener, NULL);
  for (int i = 0; i < count; ++i) wl.marshal(wd.source, 0, types[i]);
  wl.marshal(wd.source, 2, allow_move ? 3u : 1u);
  wl_make_icon(from, io_find(source->list, IO_PREVIEW), width, height, hot_x, hot_y);
  wl.marshal(wd.device, 0, wd.source, origin, wd.icon, ws.press_serial);
  if (wd.icon) {
    // 成为拖动图之后再提交内容
    wl.marshal(wd.icon, 2, 0, 0, INT32_MAX, INT32_MAX);
    wl.marshal(wd.icon, 6);
  }
  wl.flush(ws.display);
  return true;
}

static void wl_drag_abandon(SDL_WindowID from) { if (wd.source && wd.from == from) wl_drag_end("cancelled"); }
