// Windows、Linux 共用：要写进剪贴板或拖出去的内容、文件对话框的结果、拖放事件的转发。和 MoonBit 的
// 接口见 `desktop_io.mbt`，系统相关的部分在 `windows_io.h.inc`、`linux_io.h.inc`。包含在 native.c 里，
// 在 sdl_host.h.inc 之后。除文件对话框的回调外都在主线程。

// ---- 内容 ----

// 种类和 `desktop_io.mbt` 的 `put_item` 一致
enum { IO_TEXT, IO_HTML, IO_PNG, IO_FILE, IO_CUSTOM, IO_PROMISE, IO_PREVIEW };

typedef struct IoEntry {
  struct IoEntry *next;
  int kind;
  char *name;      // 路径、文件名或格式名
  void *data;      // 内容后面另有一个 NUL，不算在 `size` 里
  size_t size;
  int index;       // 承诺的文件的序号
  int state;       // 承诺的文件：0 还没生成，1 已生成在 `data` 里，-1 失败
} IoEntry;

static IoEntry *io_item;

static void io_free(IoEntry *list) {
  while (list) {
    IoEntry *next = list->next;
    SDL_free(list->name);
    SDL_free(list->data);
    SDL_free(list);
    list = next;
  }
}

void gpui_io_item_reset(void) {
  io_free(io_item);
  io_item = NULL;
}

static void *io_copy(const void *data, size_t size) {
  char *copy = SDL_malloc(size + 1);
  if (copy) {
    if (size) memcpy(copy, data, size);
    copy[size] = 0;
  }
  return copy;
}

void gpui_io_item_put(int32_t kind, moonbit_bytes_t name, moonbit_bytes_t data) {
  IoEntry *entry = SDL_calloc(1, sizeof(IoEntry));
  if (!entry) return;
  entry->kind = kind;
  entry->name = SDL_strdup((const char *)name);
  entry->size = (size_t)Moonbit_array_length(data);
  entry->data = io_copy(data, entry->size);
  if (!entry->name || !entry->data) { io_free(entry); return; }
  IoEntry **link = &io_item;
  for (; *link; link = &(*link)->next) if ((*link)->kind == kind) entry->index++;
  *link = entry;
}

// 取走内容，之后由调用者 `io_free`
static IoEntry *io_take(void) {
  IoEntry *list = io_item;
  io_item = NULL;
  return list;
}

static IoEntry *io_find(IoEntry *list, int kind) {
  while (list && list->kind != kind) list = list->next;
  return list;
}

static moonbit_bytes_t io_present(const void *data, size_t size) {
  moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)size + 1);
  out[0] = 1;
  if (size) memcpy(out + 1, data, size);
  return out;
}

// ---- 承诺的文件 ----

typedef int32_t (*IoPromiseCaller)(void *closure, int32_t index);
static IoPromiseCaller io_promise_call;
static void *io_promise_closure;
static void *io_promise_bytes;
static size_t io_promise_size;

void gpui_io_install_promise(IoPromiseCaller caller, void *closure) {
  io_promise_call = caller;
  io_promise_closure = closure;
}

void gpui_io_promise_data(moonbit_bytes_t data) {
  SDL_free(io_promise_bytes);
  io_promise_size = (size_t)Moonbit_array_length(data);
  io_promise_bytes = io_copy(data, io_promise_size);
}

// 生成内容，只生成一次；接收方可能来取几次
static bool io_fulfil(IoEntry *promise) {
  if (promise->state) return promise->state > 0;
  promise->state = -1;
  if (io_promise_call && io_promise_call(io_promise_closure, promise->index) && io_promise_bytes) {
    SDL_free(promise->data);
    promise->data = io_promise_bytes;
    promise->size = io_promise_size;
    io_promise_bytes = NULL;
    promise->state = 1;
  }
  return promise->state > 0;
}

// ---- 图片 ----

// PNG 解成 `format` 的像素，`w`、`h` 不为 0 时缩放到这个尺寸。需要 SDL 3.4；解不出来返回 NULL
static SDL_Surface *io_decode_png(const IoEntry *png, int w, int h, SDL_PixelFormat format, bool premultiply) {
#if SDL_VERSION_ATLEAST(3, 4, 0)
  SDL_IOStream *stream = png ? SDL_IOFromConstMem(png->data, png->size) : NULL;
  SDL_Surface *loaded = stream ? SDL_LoadSurface_IO(stream, true) : NULL;
  if (!loaded) return NULL;
  SDL_Surface *surface = SDL_ConvertSurface(loaded, format);
  SDL_DestroySurface(loaded);
  if (surface && premultiply) SDL_PremultiplySurfaceAlpha(surface, false);
  if (surface && w > 0 && h > 0 && (surface->w != w || surface->h != h)) {
    SDL_Surface *scaled = SDL_ScaleSurface(surface, w, h, SDL_SCALEMODE_LINEAR);
    SDL_DestroySurface(surface);
    surface = scaled;
  }
  return surface;
#else
  (void)png; (void)w; (void)h; (void)format; (void)premultiply;
  return NULL;
#endif
}

// ---- 文件对话框 ----

typedef struct IoDialog {
  struct IoDialog *next;
  int id;
  bool done;
  char *result;      // 格式见 `decode_dialog_result`
  size_t size;
  void *system;      // 系统相关的数据，对话框线程持有
} IoDialog;

static IoDialog *io_dialogs;   // 由 host_lock 保护

// 登记一个打开的对话框；结果来的时候已经不在表里（窗口关了）就丢弃
static IoDialog *io_dialog_add(int id, void *system) {
  IoDialog *dialog = SDL_calloc(1, sizeof(IoDialog));
  if (!dialog) return NULL;
  dialog->id = id;
  dialog->system = system;
  SDL_LockMutex(host_lock);
  dialog->next = io_dialogs;
  io_dialogs = dialog;
  SDL_UnlockMutex(host_lock);
  return dialog;
}

// 从表里摘下，调用者释放。调用时没有持有锁
static IoDialog *io_dialog_remove(int id) {
  SDL_LockMutex(host_lock);
  IoDialog **link = &io_dialogs;
  while (*link && (*link)->id != id) link = &(*link)->next;
  IoDialog *dialog = *link;
  if (dialog) *link = dialog->next;
  SDL_UnlockMutex(host_lock);
  return dialog;
}

static void io_dialog_free(IoDialog *dialog) {
  if (dialog) SDL_free(dialog->result);
  SDL_free(dialog);
}

// 对话框有结果了，任意线程。接管 `result`
static void io_dialog_finish(int id, char *result, size_t size) {
  bool found = false;
  SDL_LockMutex(host_lock);
  for (IoDialog *d = io_dialogs; d; d = d->next) {
    if (d->id == id && !d->done) {
      d->done = found = true;
      d->result = result;
      d->size = size;
      break;
    }
  }
  SDL_UnlockMutex(host_lock);
  if (!found) SDL_free(result);
  else if (id) host_post_fmt("file_dialog", "%d", id);
}

static moonbit_bytes_t io_dialog_bytes(IoDialog *dialog) {
  static const char unavailable = 2;
  moonbit_bytes_t out = dialog && dialog->result ? copy_bytes(dialog->result, dialog->size) : copy_bytes(&unavailable, 1);
  io_dialog_free(dialog);
  return out;
}

moonbit_bytes_t gpui_io_dialog_result(int32_t id) { return io_dialog_bytes(io_dialog_remove(id)); }

// 结果的拼装：状态字节，后面是以 NUL 结尾的路径
typedef struct { char *data; size_t size, cap; } IoBuffer;

static bool io_append(IoBuffer *buffer, const void *data, size_t size) {
  if (buffer->size + size > buffer->cap) {
    size_t cap = (buffer->cap ? buffer->cap * 2 : 256) + size;
    char *grown = SDL_realloc(buffer->data, cap);
    if (!grown) return false;
    buffer->data = grown;
    buffer->cap = cap;
  }
  if (size) memcpy(buffer->data + buffer->size, data, size);
  buffer->size += size;
  return true;
}

static void io_append_status(IoBuffer *buffer, char status) { io_append(buffer, &status, 1); }

// ---- 拖放 ----

static bool io_dragging;           // 从自己的窗口拖出去的系统拖放正在进行
static bool io_dropped_inside;     // 下一个 SDL 拖放结束事件是放在自己的窗口里，不是离开（Windows）
static Uint32 io_drop_event;       // 自己合成的拖放事件，见 `io_push_drop`

// 系统相关的部分：拖动期间的鼠标、键盘事件，和 SDL 自己报告的系统拖放要不要忽略
static void io_drag_input(const SDL_Event *e);
static bool io_ignores_system_drops(void);
static void io_drag_tick(void);

static void io_drag_finish(const char *result) {
  if (!io_dragging) return;
  io_dragging = false;
  host_post("drag_out", result);
}

// 自己拖出去的东西到了自己的窗口里，和 `gpui_sdl_event` 的拖放返回值相同；19 时另外区分离开和放下
enum { IO_DROP_ENTER = 16, IO_DROP_MOVE = 17, IO_DROP_LEAVE = 19, IO_DROP_DONE = 0x100 | 19 };

// 合成一个拖放事件，坐标是窗口坐标；放下时用上一次移动的位置
MB_MAYBE_UNUSED static void io_push_drop(int kind, SDL_WindowID id, float x, float y) {
  if (!io_drop_event) io_drop_event = SDL_RegisterEvents(1);
  SDL_Event e = {0};
  e.type = io_drop_event;
  e.user.windowID = id;
  e.user.code = kind;
  e.user.data1 = (void *)(intptr_t)SDL_roundf(x * 64);
  e.user.data2 = (void *)(intptr_t)SDL_roundf(y * 64);
  SDL_PushEvent(&e);
}

static bool io_is_pointer_event(const SDL_Event *e) {
  return e->type == SDL_EVENT_MOUSE_MOTION || e->type == SDL_EVENT_MOUSE_BUTTON_DOWN ||
      e->type == SDL_EVENT_MOUSE_BUTTON_UP || e->type == SDL_EVENT_WINDOW_MOUSE_LEAVE ||
      e->type == SDL_EVENT_WINDOW_MOUSE_ENTER;
}

// 拖动期间的事件先经过这里。返回 0 时照常处理，否则就是 `gpui_sdl_event` 的返回值
static int io_filter_event(const SDL_Event *e, int32_t *i, float *p) {
  if (io_drop_event && e->type == io_drop_event) {
    p[0] = (float)(intptr_t)e->user.data1 / 64 * logical_units();
    p[1] = (float)(intptr_t)e->user.data2 / 64 * logical_units();
    i[1] = e->user.code == IO_DROP_DONE;
    return e->user.code & 0xff;
  }
  if (e->type == SDL_EVENT_DROP_COMPLETE && io_dropped_inside) {
    io_dropped_inside = false;
    i[1] = 1;
    return 19;
  }
  if (!io_dragging) return 0;
  if (e->type >= SDL_EVENT_DROP_FILE && e->type <= SDL_EVENT_DROP_POSITION) return io_ignores_system_drops();
  bool escape = e->type == SDL_EVENT_KEY_DOWN && e->key.scancode == SDL_SCANCODE_ESCAPE;
  if (!escape && !io_is_pointer_event(e)) return 0;
  io_drag_input(e);
  return 1;
}
