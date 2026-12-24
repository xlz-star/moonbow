// X11：XDND 协议（第 5 版）的来源一方、退出时把剪贴板交给剪贴板管理器、键盘布局。由 linux_io.h.inc 包含。
//
// 拖动期间 SDL 抓着鼠标，移动和松开照常从它的事件里来（`x11_drag_input`），不另外抓取。发给来源窗口的
// 协议消息和取数据的请求在 SDL 的 X11 事件钩子里截下。指针在自己的窗口上时不走协议，直接合成拖放事件。

typedef unsigned long XId;
typedef struct { int type; unsigned long serial; int send_event; void *display; XId owner, requestor; XAtom selection, target, property; unsigned long time; } XRequest;
typedef struct { int type; unsigned long serial; int send_event; void *display; XId requestor; XAtom selection, target, property; unsigned long time; } XNotify;
typedef union { int type; XClientMessage client; XRequest request; XNotify notify; long pad[24]; } XIoEvent;
typedef struct { void *visual; XId visualid; int screen, depth, c_class; unsigned long red, green, blue; int colormap_size, bits_per_rgb; } XVisual;
typedef struct {
  XId background_pixmap; unsigned long background_pixel; XId border_pixmap; unsigned long border_pixel;
  int bit_gravity, win_gravity, backing_store; unsigned long backing_planes, backing_pixel; int save_under;
  long event_mask, do_not_propagate_mask; int override_redirect; XId colormap, cursor;
} XWindowAttributes_;

static struct {
  void *lib, *fixes;
  XAtom (*InternAtom)(void *, const char *, int);
  char *(*GetAtomName)(void *, XAtom);
  int (*Free)(void *);
  int (*Flush)(void *);
  int (*Sync)(void *, int);
  XId (*RootWindow)(void *, int);
  XId (*CreateSimpleWindow)(void *, XId, int, int, unsigned, unsigned, unsigned, unsigned long, unsigned long);
  XId (*CreateWindow)(void *, XId, int, int, unsigned, unsigned, unsigned, int, unsigned, void *, unsigned long, XWindowAttributes_ *);
  int (*DestroyWindow)(void *, XId);
  int (*MapRaised)(void *, XId);
  int (*MoveWindow)(void *, XId, int, int);
  XId (*CreateColormap)(void *, XId, void *, int);
  int (*FreeColormap)(void *, XId);
  int (*MatchVisualInfo)(void *, int, int, int, XVisual *);
  void *(*CreateGC)(void *, XId, unsigned long, void *);
  int (*FreeGC)(void *, void *);
  void *(*CreateImage)(void *, void *, unsigned, int, int, char *, unsigned, unsigned, int, int);
  int (*PutImage)(void *, XId, void *, void *, int, int, int, int, unsigned, unsigned);
  int (*SetSelectionOwner)(void *, XAtom, XId, unsigned long);
  XId (*GetSelectionOwner)(void *, XAtom);
  int (*ConvertSelection)(void *, XAtom, XAtom, XAtom, XId, unsigned long);
  int (*SendEvent)(void *, XId, int, long, void *);
  int (*QueryPointer)(void *, XId, XId *, XId *, int *, int *, int *, int *, unsigned *);
  int (*TranslateCoordinates)(void *, XId, XId, int, int, int *, int *, XId *);
  int (*GetWindowProperty)(void *, XId, XAtom, long, long, int, XAtom, XAtom *, int *, unsigned long *, unsigned long *, unsigned char **);
  int (*ChangeProperty)(void *, XId, XAtom, XAtom, int, int, const unsigned char *, int);
  long (*MaxRequestSize)(void *);
  long (*ExtendedMaxRequestSize)(void *);
  void *(*SetErrorHandler)(int (*)(void *, void *));
  int (*XkbGetState)(void *, unsigned, void *);
  XId (*FixesCreateRegion)(void *, void *, int);
  void (*FixesDestroyRegion)(void *, XId);
  void (*FixesSetWindowShapeRegion)(void *, XId, int, int, int, XId);
} xl;

static bool x11_load(void) {
  static int state;
  if (state) return state > 0;
  state = -1;
  void *lib = dlopen("libX11.so.6", RTLD_LAZY | RTLD_LOCAL);
  if (!lib) return false;
  #define X_SYM(field, name) do { *(void **)&xl.field = dlsym(lib, name); if (!xl.field) { dlclose(lib); return false; } } while (0)
  X_SYM(InternAtom, "XInternAtom");
  X_SYM(GetAtomName, "XGetAtomName");
  X_SYM(Free, "XFree");
  X_SYM(Flush, "XFlush");
  X_SYM(Sync, "XSync");
  X_SYM(RootWindow, "XRootWindow");
  X_SYM(CreateSimpleWindow, "XCreateSimpleWindow");
  X_SYM(CreateWindow, "XCreateWindow");
  X_SYM(DestroyWindow, "XDestroyWindow");
  X_SYM(MapRaised, "XMapRaised");
  X_SYM(MoveWindow, "XMoveWindow");
  X_SYM(CreateColormap, "XCreateColormap");
  X_SYM(FreeColormap, "XFreeColormap");
  X_SYM(MatchVisualInfo, "XMatchVisualInfo");
  X_SYM(CreateGC, "XCreateGC");
  X_SYM(FreeGC, "XFreeGC");
  X_SYM(CreateImage, "XCreateImage");
  X_SYM(PutImage, "XPutImage");
  X_SYM(SetSelectionOwner, "XSetSelectionOwner");
  X_SYM(GetSelectionOwner, "XGetSelectionOwner");
  X_SYM(ConvertSelection, "XConvertSelection");
  X_SYM(SendEvent, "XSendEvent");
  X_SYM(QueryPointer, "XQueryPointer");
  X_SYM(TranslateCoordinates, "XTranslateCoordinates");
  X_SYM(GetWindowProperty, "XGetWindowProperty");
  X_SYM(ChangeProperty, "XChangeProperty");
  X_SYM(MaxRequestSize, "XMaxRequestSize");
  X_SYM(ExtendedMaxRequestSize, "XExtendedMaxRequestSize");
  X_SYM(SetErrorHandler, "XSetErrorHandler");
  X_SYM(XkbGetState, "XkbGetState");
  #undef X_SYM
  xl.lib = lib;
  // 预览图的窗口要让鼠标穿过去，没有 XFixes 就不画预览
  xl.fixes = dlopen("libXfixes.so.3", RTLD_LAZY | RTLD_LOCAL);
  if (xl.fixes) {
    *(void **)&xl.FixesCreateRegion = dlsym(xl.fixes, "XFixesCreateRegion");
    *(void **)&xl.FixesDestroyRegion = dlsym(xl.fixes, "XFixesDestroyRegion");
    *(void **)&xl.FixesSetWindowShapeRegion = dlsym(xl.fixes, "XFixesSetWindowShapeRegion");
    if (!xl.FixesCreateRegion || !xl.FixesDestroyRegion || !xl.FixesSetWindowShapeRegion) xl.fixes = NULL;
  }
  state = 1;
  return true;
}

// 别的应用的窗口随时可能消失，对它们的请求出错时不能让进程退出（Xlib 默认的处理）
static int x11_ignore_error(void *display, void *error) { (void)display; (void)error; return 0; }

#define X_NONE_TIME 0UL
#define X_ATOM 4UL
#define X_ATOMS_MAX 64

static struct {
  void *display;
  XId root, source, preview, colormap;
  int hot_x, hot_y;
  SDL_WindowID from;
  IoSource *data;
  bool allow_move;
  XAtom aware, proxy, selection, enter, position, status, leave, drop, finished, type_list, copy, move, targets;
  XAtom types[X_ATOMS_MAX];
  int type_count;
  // 现在的目标：自己的窗口（`inside`），或别的应用的窗口
  SDL_WindowID inside;
  XId target, receiver;          // `receiver` 是收消息的窗口，有代理时和 `target` 不同
  int version;
  bool waiting;                  // 发了位置，还没收到 XdndStatus
  bool moved;                    // 等回答期间指针又动了
  bool accepted;
  bool releasing;                // 已经松手，等最后一次 XdndStatus
  bool dropped;                  // 已经发了 XdndDrop，等 XdndFinished
  int x, y;
  Uint64 deadline;               // 目标没有回应时放弃的时间
  SDL_TimerID timer;
} xd;

static void *x11_property(XId target, XAtom name, XAtom type, unsigned long *count) {
  XAtom actual = 0;
  int format = 0;
  unsigned long after = 0;
  unsigned char *data = NULL;
  *count = 0;
  xl.GetWindowProperty(xd.display, target, name, 0, 1024, 0, type, &actual, &format, count, &after, &data);
  if (data && !*count) { xl.Free(data); data = NULL; }
  return data;
}

static void x11_send(XAtom message, long l1, long l2, long l3, long l4) {
  XIoEvent e;
  memset(&e, 0, sizeof(e));
  e.client.type = 33;   // ClientMessage
  e.client.display = xd.display;
  e.client.window = xd.target;
  e.client.message_type = message;
  e.client.format = 32;
  e.client.data.l[0] = (long)xd.source;
  e.client.data.l[1] = l1;
  e.client.data.l[2] = l2;
  e.client.data.l[3] = l3;
  e.client.data.l[4] = l4;
  xl.SendEvent(xd.display, xd.receiver, 0, 0, &e);
}

static Uint32 SDLCALL x11_timer(void *data, SDL_TimerID id, Uint32 interval) {
  (void)data; (void)id;
  wake_main();
  return interval;
}

static bool SDLCALL x11_hook(void *data, XEvent *event);

static void x11_drag_end(const char *result) {
  if (xd.timer) SDL_RemoveTimer(xd.timer);
  SDL_SetX11EventHook(NULL, NULL);
  if (xd.preview) { xl.DestroyWindow(xd.display, xd.preview); xl.FreeColormap(xd.display, xd.colormap); }
  xl.DestroyWindow(xd.display, xd.source);
  xl.Flush(xd.display);
  io_source_free(xd.data);
  memset(&xd, 0, sizeof(xd));
  io_drag_finish(result);
}

static void x11_leave_target(void) {
  if (xd.target) x11_send(xd.leave, 0, 0, 0, 0);
  xd.target = xd.receiver = 0;
  xd.waiting = xd.moved = xd.accepted = false;
}

// 指针下面自己的窗口，坐标换成窗口坐标
static SDL_WindowID x11_own_window(XId target, int *x, int *y) {
  int count = 0;
  SDL_WindowID found = 0;
  SDL_Window **windows = SDL_GetWindows(&count);
  for (int i = 0; windows && i < count && !found; ++i) {
    XId id = (XId)SDL_GetNumberProperty(SDL_GetWindowProperties(windows[i]), SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
    XId child = 0;
    if (id == target && xl.TranslateCoordinates(xd.display, xd.root, id, xd.x, xd.y, x, y, &child)) found = SDL_GetWindowID(windows[i]);
  }
  SDL_free(windows);
  return found;
}

// 指针下面接受拖放的窗口：从根窗口往里找第一个带 XdndAware 的
static XId x11_find_target(XId *receiver, int *version) {
  XId at = xd.root, child = 0;
  int x, y;
  while (xl.TranslateCoordinates(xd.display, xd.root, at, xd.x, xd.y, &x, &y, &child) && child) {
    at = child;
    unsigned long count = 0;
    XId *proxy = x11_property(at, xd.proxy, 33, &count);   // XA_WINDOW
    *receiver = proxy ? *proxy : at;
    if (proxy) xl.Free(proxy);
    long *aware = x11_property(*receiver, xd.aware, X_ATOM, &count);
    if (aware) {
      *version = SDL_min((int)*aware, 5);
      xl.Free(aware);
      return at;
    }
  }
  return 0;
}

static void x11_send_position(void) {
  xd.waiting = true;
  xd.moved = false;
  xd.deadline = SDL_GetTicks() + 3000;
  x11_send(xd.position, 0, ((long)xd.x << 16) | (xd.y & 0xffff), (long)X_NONE_TIME, (long)(xd.allow_move ? xd.move : xd.copy));
}

static void x11_drag_moved(void) {
  XId root = 0, child = 0, receiver = 0;
  int wx, wy, version = 0, x = 0, y = 0;
  unsigned mask = 0;
  xl.QueryPointer(xd.display, xd.root, &root, &child, &xd.x, &xd.y, &wx, &wy, &mask);
  if (xd.preview) xl.MoveWindow(xd.display, xd.preview, xd.x - xd.hot_x, xd.y - xd.hot_y);
  XId target = x11_find_target(&receiver, &version);
  SDL_WindowID inside = target ? x11_own_window(target, &x, &y) : 0;
  if (inside != xd.inside && xd.inside) io_push_drop(IO_DROP_LEAVE, xd.inside, 0, 0);
  if (inside) {
    x11_leave_target();
    io_push_drop(inside == xd.inside ? IO_DROP_MOVE : IO_DROP_ENTER, inside, (float)x, (float)y);
    xd.inside = inside;
    xl.Flush(xd.display);
    return;
  }
  xd.inside = 0;
  if (target != xd.target) {
    x11_leave_target();
    // 版本太老的不支持
    if (target && version >= 3) {
      xd.target = target;
      xd.receiver = receiver;
      xd.version = version;
      x11_send(xd.enter, ((long)version << 24) | (xd.type_count > 3), xd.type_count > 0 ? (long)xd.types[0] : 0,
          xd.type_count > 1 ? (long)xd.types[1] : 0, xd.type_count > 2 ? (long)xd.types[2] : 0);
    }
  }
  if (xd.target) {
    if (xd.waiting) xd.moved = true;
    else x11_send_position();
  }
  xl.Flush(xd.display);
}

static void x11_drop(void) {
  if (!xd.target || !xd.accepted) {
    x11_leave_target();
    x11_drag_end("cancelled");
    return;
  }
  io_source_dropped(xd.data);
  xd.dropped = true;
  xd.deadline = SDL_GetTicks() + 10000;
  x11_send(xd.drop, 0, (long)X_NONE_TIME, 0, 0);
  xl.Flush(xd.display);
}

// 拖动期间 SDL 的鼠标事件和 Escape
static void x11_drag_input(const SDL_Event *e) {
  if (!xd.source || xd.dropped || xd.releasing) return;
  // 拖动可能在下面结束，连接要先记下
  void *display = xd.display;
  int (*handler)(void *, void *) = (int (*)(void *, void *))xl.SetErrorHandler(x11_ignore_error);
  if (e->type == SDL_EVENT_MOUSE_MOTION) {
    x11_drag_moved();
  } else if (e->type == SDL_EVENT_MOUSE_BUTTON_UP && e->button.button == SDL_BUTTON_LEFT) {
    x11_drag_moved();
    if (xd.inside) {
      io_push_drop(IO_DROP_DONE, xd.inside, 0, 0);
      x11_drag_end("cancelled");
    } else if (xd.target && xd.waiting) {
      // 等目标对最后的位置表态
      xd.releasing = true;
    } else {
      x11_drop();
    }
  } else if (e->type == SDL_EVENT_KEY_DOWN && e->key.scancode == SDL_SCANCODE_ESCAPE) {
    if (xd.inside) io_push_drop(IO_DROP_LEAVE, xd.inside, 0, 0);
    x11_leave_target();
    x11_drag_end("cancelled");
  }
  xl.Sync(display, 0);
  xl.SetErrorHandler(handler);
}

// 目标一直不回应：没松手时当它不接受，松手之后算取消
static void x11_drag_tick(void) {
  if (!xd.source || !xd.deadline || SDL_GetTicks() < xd.deadline) return;
  xd.deadline = 0;
  if (xd.dropped || xd.releasing) {
    x11_drag_end("cancelled");
  } else {
    xd.waiting = xd.accepted = false;
  }
}

static void x11_drag_abandon(SDL_WindowID from) {
  if (xd.source && xd.from == from) {
    x11_leave_target();
    x11_drag_end("cancelled");
  }
}

// 接收方来取数据：按目标格式写到它给的属性里
static void x11_answer(const XRequest *request) {
  XIoEvent reply;
  memset(&reply, 0, sizeof(reply));
  reply.notify.type = 31;   // SelectionNotify
  reply.notify.display = xd.display;
  reply.notify.requestor = request->requestor;
  reply.notify.selection = request->selection;
  reply.notify.target = request->target;
  reply.notify.time = request->time;
  // 老的接收方不给属性，用目标格式当属性名
  XAtom property = request->property ? request->property : request->target;
  if (request->target == xd.targets) {
    XAtom all[X_ATOMS_MAX + 1];
    all[0] = xd.targets;
    memcpy(all + 1, xd.types, (size_t)xd.type_count * sizeof(XAtom));
    xl.ChangeProperty(xd.display, request->requestor, property, X_ATOM, 32, 0, (unsigned char *)all, xd.type_count + 1);
    reply.notify.property = property;
  } else {
    char *type = NULL;
    for (int i = 0; i < xd.type_count && !type; ++i) if (xd.types[i] == request->target) type = xl.GetAtomName(xd.display, request->target);
    size_t size = 0;
    const void *data = type ? io_source_data(xd.data, type, &size) : NULL;
    if (type) xl.Free(type);
    // 一个请求装不下的内容不给（不支持分段的 INCR）
    long limit = xl.ExtendedMaxRequestSize(xd.display);
    if (!limit) limit = xl.MaxRequestSize(xd.display);
    if (data && size < (size_t)limit * 4 - 64) {
      xl.ChangeProperty(xd.display, request->requestor, property, request->target, 8, 0, data, (int)size);
      reply.notify.property = property;
    }
  }
  xl.SendEvent(xd.display, request->requestor, 0, 0, &reply);
  xl.Flush(xd.display);
  // 接收方还在取，重新计时
  if (xd.dropped) xd.deadline = SDL_GetTicks() + 10000;
}

// 返回 false 时 SDL 不再处理这个事件
static bool SDLCALL x11_hook(void *data, XEvent *event) {
  (void)data;
  const XIoEvent *e = (const XIoEvent *)event;
  if (!xd.source) return true;
  if (e->type == 30 && e->request.owner == xd.source) {   // SelectionRequest
    int (*handler)(void *, void *) = (int (*)(void *, void *))xl.SetErrorHandler(x11_ignore_error);
    x11_answer(&e->request);
    xl.Sync(xd.display, 0);
    xl.SetErrorHandler(handler);
    return false;
  }
  if (e->type == 29 && xd.source && ((const XRequest *)e)->owner == xd.source) return false;   // SelectionClear
  if (e->type != 33 || e->client.window != xd.source) return true;
  if ((XId)e->client.data.l[0] != xd.target) return false;
  if (e->client.message_type == xd.status && !xd.dropped) {
    xd.waiting = false;
    xd.deadline = 0;
    xd.accepted = e->client.data.l[1] & 1;
    if (xd.releasing) x11_drop();
    else if (xd.moved) { x11_send_position(); xl.Flush(xd.display); }
  } else if (e->client.message_type == xd.finished && xd.dropped) {
    // 第 5 版起报告有没有成功和实际的操作
    bool done = xd.version < 5 || (e->client.data.l[1] & 1);
    x11_drag_end(!done ? "cancelled" : xd.version >= 5 && (XAtom)e->client.data.l[2] == xd.move ? "moved" : "copied");
  }
  return false;
}

// 跟着指针的预览图：带透明度、不经窗口管理器、鼠标穿过去的窗口
static void x11_make_preview(int screen, const IoEntry *png, int w, int h) {
  XVisual visual;
  if (!png || !xl.fixes || !xl.MatchVisualInfo(xd.display, screen, 32, 4, &visual)) return;   // TrueColor
  SDL_Surface *surface = io_decode_png(png, w, h, SDL_PIXELFORMAT_ARGB8888, true);
  if (!surface) return;
  xd.colormap = xl.CreateColormap(xd.display, xd.root, visual.visual, 0);
  XWindowAttributes_ attributes;
  memset(&attributes, 0, sizeof(attributes));
  attributes.override_redirect = 1;
  attributes.colormap = xd.colormap;
  // CWBackPixel | CWBorderPixel | CWOverrideRedirect | CWColormap
  xd.preview = xl.CreateWindow(xd.display, xd.root, xd.x - xd.hot_x, xd.y - xd.hot_y, (unsigned)surface->w, (unsigned)surface->h, 0, 32, 1,
      visual.visual, (1UL << 1) | (1UL << 3) | (1UL << 9) | (1UL << 13), &attributes);
  XId region = xl.FixesCreateRegion(xd.display, NULL, 0);
  xl.FixesSetWindowShapeRegion(xd.display, xd.preview, 2, 0, 0, region);   // ShapeInput
  xl.FixesDestroyRegion(xd.display, region);
  XAtom type = xl.InternAtom(xd.display, "_NET_WM_WINDOW_TYPE", 0), dnd = xl.InternAtom(xd.display, "_NET_WM_WINDOW_TYPE_DND", 0);
  xl.ChangeProperty(xd.display, xd.preview, type, X_ATOM, 32, 0, (unsigned char *)&dnd, 1);
  void *image = xl.CreateImage(xd.display, visual.visual, 32, 2, 0, surface->pixels, (unsigned)surface->w, (unsigned)surface->h, 32, surface->pitch);
  void *gc = xl.CreateGC(xd.display, xd.preview, 0, NULL);
  xl.MapRaised(xd.display, xd.preview);
  // 映射完成前画的内容会丢，没有保存内容的窗口要等服务器处理完映射
  xl.Sync(xd.display, 0);
  if (image && gc) xl.PutImage(xd.display, xd.preview, gc, image, 0, 0, 0, 0, (unsigned)surface->w, (unsigned)surface->h);
  if (gc) xl.FreeGC(xd.display, gc);
  // 像素归 surface，只释放图像结构
  if (image) xl.Free(image);
  SDL_DestroySurface(surface);
}

static bool x11_drag_start(SDL_Window *from, IoSource *source, bool allow_move, double width, double height, double hot_x, double hot_y) {
  if (!x11_load()) return false;
  // 上一次拖动还在等接收方取完
  if (xd.source) x11_drag_end("cancelled");
  SDL_PropertiesID props = SDL_GetWindowProperties(from);
  xd.display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
  int screen = (int)SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_SCREEN_NUMBER, 0);
  if (!xd.display) return false;
  xd.root = xl.RootWindow(xd.display, screen);
  XId root = 0, child = 0;
  int wx, wy;
  unsigned mask = 0;
  // 左键已经松开就不开始
  if (!xl.QueryPointer(xd.display, xd.root, &root, &child, &xd.x, &xd.y, &wx, &wy, &mask) || !(mask & (1u << 8))) return false;
  xd.source = xl.CreateSimpleWindow(xd.display, xd.root, -10, -10, 1, 1, 0, 0, 0);
  xd.from = SDL_GetWindowID(from);
  xd.data = source;
  xd.allow_move = allow_move;
  struct { XAtom *atom; const char *name; } atoms[] = {
    { &xd.aware, "XdndAware" }, { &xd.proxy, "XdndProxy" }, { &xd.selection, "XdndSelection" }, { &xd.enter, "XdndEnter" },
    { &xd.position, "XdndPosition" }, { &xd.status, "XdndStatus" }, { &xd.leave, "XdndLeave" }, { &xd.drop, "XdndDrop" },
    { &xd.finished, "XdndFinished" }, { &xd.type_list, "XdndTypeList" }, { &xd.copy, "XdndActionCopy" },
    { &xd.move, "XdndActionMove" }, { &xd.targets, "TARGETS" },
  };
  for (size_t i = 0; i < SDL_arraysize(atoms); ++i) *atoms[i].atom = xl.InternAtom(xd.display, atoms[i].name, 0);
  const char *types[X_ATOMS_MAX];
  xd.type_count = io_source_types(source, types, X_ATOMS_MAX);
  for (int i = 0; i < xd.type_count; ++i) xd.types[i] = xl.InternAtom(xd.display, types[i], 0);
  xl.ChangeProperty(xd.display, xd.source, xd.type_list, X_ATOM, 32, 0, (unsigned char *)xd.types, xd.type_count);
  xl.SetSelectionOwner(xd.display, xd.selection, xd.source, X_NONE_TIME);
  float scale = SDL_GetWindowDisplayScale(from);
  xd.hot_x = (int)(hot_x * scale + 0.5);
  xd.hot_y = (int)(hot_y * scale + 0.5);
  x11_make_preview(screen, io_find(source->list, IO_PREVIEW), (int)(width * scale + 0.5), (int)(height * scale + 0.5));
  SDL_SetX11EventHook(x11_hook, NULL);
  xd.timer = SDL_AddTimer(1000, x11_timer, NULL);
  xl.Flush(xd.display);
  return true;
}

// ---- 退出时保留剪贴板 ----

static bool x11_saved;
static bool SDLCALL x11_save_hook(void *manager, XEvent *event) {
  const XIoEvent *e = (const XIoEvent *)event;
  if (e->type != 31 || e->notify.selection != (XAtom)(uintptr_t)manager) return true;
  x11_saved = true;
  return false;
}

// X11 的剪贴板内容留在复制它的进程里，进程退出就没了。有剪贴板管理器时请它取走一份
// （freedesktop 的 ClipboardManager 约定，GTK 也这样做），最多等一秒
static void x11_save_clipboard(void) {
  if (!x11_load() || !window) return;
  SDL_PropertiesID props = SDL_GetWindowProperties(window);
  void *display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
  XId self = (XId)SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
  if (!display || !self) return;
  XAtom manager = xl.InternAtom(display, "CLIPBOARD_MANAGER", 0);
  XId owner = xl.GetSelectionOwner(display, xl.InternAtom(display, "CLIPBOARD", 0));
  // 同一个连接建的窗口编号高位相同；剪贴板不是自己的就不用管
  if (!owner || (owner & ~0x1fffffUL) != (self & ~0x1fffffUL) || !xl.GetSelectionOwner(display, manager)) return;
  x11_saved = false;
  SDL_SetX11EventHook(x11_save_hook, (void *)(uintptr_t)manager);
  xl.ConvertSelection(display, manager, xl.InternAtom(display, "SAVE_TARGETS", 0), 0, self, X_NONE_TIME);
  xl.Flush(display);
  // 管理器来取内容的请求由 SDL 回答
  for (Uint64 end = SDL_GetTicks() + 1000; !x11_saved && SDL_GetTicks() < end; SDL_Delay(5)) SDL_PumpEvents();
  SDL_SetX11EventHook(NULL, NULL);
}

// ---- 键盘布局 ----

// 根窗口的 `_XKB_RULES_NAMES` 是用 NUL 隔开的规则、型号、布局、变体、选项，布局和变体各组之间用逗号
static void x11_layout(char *out, size_t size) {
  SDL_PropertiesID props = window ? SDL_GetWindowProperties(window) : 0;
  void *display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, NULL);
  if (!display || !x11_load()) return;
  XAtom actual = 0;
  int format = 0;
  unsigned long count = 0, after = 0;
  unsigned char *data = NULL;
  XId root = xl.RootWindow(display, (int)SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_SCREEN_NUMBER, 0));
  xl.GetWindowProperty(display, root, xl.InternAtom(display, "_XKB_RULES_NAMES", 0), 0, 1024, 0, 31, &actual, &format, &count, &after, &data);
  if (!data) return;
  unsigned char state[32] = {0};   // XkbStateRec，第一个字节是当前的组
  xl.XkbGetState(display, 0x100, state);
  char layout[64] = "", variant[64] = "";
  const char *field = (const char *)data, *end = field + count;
  for (int i = 0; i < 4 && field < end; ++i, field += strlen(field) + 1) {
    if (i < 2) continue;
    const char *part = field;
    for (int group = state[0]; group > 0 && part; --group) { part = strchr(part, ','); if (part) ++part; }
    if (!part) continue;
    char *to = i == 2 ? layout : variant;
    size_t length = strcspn(part, ",");
    SDL_strlcpy(to, part, SDL_min(length + 1, sizeof(layout)));
  }
  xl.Free(data);
  if (*layout) SDL_snprintf(out, size, *variant ? "%s(%s)\n%s (%s)" : "%s%s\n%s%s", layout, variant, layout, variant);
}
