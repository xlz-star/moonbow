// Linux：多格式剪贴板、文件对话框、拖到别的应用、键盘布局。约定见 `desktop_io.mbt`。
//
// 剪贴板和文件对话框用 SDL 的接口。拖放 SDL 不提供：X11 上自己实现 XDND 的来源一方，Wayland 上
// 在 SDL 的连接里另建一套 `wl_data_device` 对象。Xlib 和 libwayland-client 都在运行时加载。
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static bool io_driver_is(const char *name) {
  const char *driver = SDL_GetCurrentVideoDriver();
  return driver && !strcmp(driver, name);
}

// ---- 各种格式的内容 ----

typedef struct {
  IoEntry *list;
  bool clipboard;            // 剪贴板；为假时是拖放，可以有承诺的文件
  bool dropped;              // 已经放下，可以生成承诺的文件
  bool asked;                // 接收方在放下之前就来取过文件列表
  char directory[64];        // 承诺的文件放在这个临时目录里，第一次用到时建立
  char *cache;               // 拼出来的文件列表，下一次拼之前有效
} IoSource;

static char *io_old_directories[64];   // 用过的临时目录，退出时清理

static const char *const io_text_types[] = { "text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "TEXT", "STRING" };

static bool io_is_text_type(const char *type) {
  for (size_t i = 0; i < SDL_arraysize(io_text_types); ++i) if (!strcmp(type, io_text_types[i])) return true;
  return false;
}

// 能提供的 MIME 类型。返回个数
static int io_source_types(const IoSource *source, const char **out, int cap) {
  int n = 0;
  #define IO_ADD(type) do { if (n < cap) out[n++] = (type); } while (0)
  for (IoEntry *e = source->list; e; e = e->next) if (e->kind == IO_CUSTOM) IO_ADD(e->name);
  if (io_find(source->list, IO_FILE) || io_find(source->list, IO_PROMISE)) {
    // GNOME、Xfce 的文件管理器粘贴文件时认这一种
    if (source->clipboard) IO_ADD("x-special/gnome-copied-files");
    IO_ADD("text/uri-list");
  }
  if (io_find(source->list, IO_PNG)) IO_ADD("image/png");
  if (io_find(source->list, IO_HTML)) IO_ADD("text/html");
  if (io_find(source->list, IO_TEXT)) for (size_t i = 0; i < SDL_arraysize(io_text_types); ++i) IO_ADD(io_text_types[i]);
  #undef IO_ADD
  return n;
}

static void io_append_uri(IoBuffer *out, const char *directory, const char *path, const char *end) {
  static const char hex[] = "0123456789ABCDEF";
  io_append(out, "file://", 7);
  for (int part = 0; part < 2; ++part) {
    const char *text = part ? path : directory;
    if (!part && !*directory) continue;
    for (const char *c = text; *c; ++c) {
      unsigned char byte = (unsigned char)*c;
      if (SDL_isalnum(byte) || strchr("/-_.~", byte)) {
        io_append(out, c, 1);
      } else {
        char escaped[3] = { '%', hex[byte >> 4], hex[byte & 15] };
        io_append(out, escaped, 3);
      }
    }
    if (!part) io_append(out, "/", 1);
  }
  io_append(out, end, strlen(end));
}

// 承诺的文件名里的目录分隔符换掉，免得写到临时目录外面
static void io_safe_name(const char *name, char *out, size_t size) {
  SDL_strlcpy(out, name, size);
  for (char *c = out; *c; ++c) if (*c == '/') *c = '_';
  if (!out[0] || !strcmp(out, ".") || !strcmp(out, "..")) SDL_strlcpy(out, "_", size);
}

static bool io_source_directory(IoSource *source) {
  if (source->directory[0]) return true;
  SDL_strlcpy(source->directory, "/tmp/moonbow-drag-XXXXXX", sizeof(source->directory));
  if (!mkdtemp(source->directory)) { source->directory[0] = 0; return false; }
  for (size_t i = 0; i < SDL_arraysize(io_old_directories); ++i) {
    if (!io_old_directories[i]) { io_old_directories[i] = SDL_strdup(source->directory); break; }
  }
  return true;
}

// 生成承诺的文件，写进临时目录。写不进去时报告给应用
static bool io_write_promise(IoSource *source, IoEntry *promise) {
  if (promise->state) return promise->state > 0;
  if (!io_source_directory(source) || !io_fulfil(promise)) { promise->state = -1; return false; }
  char name[256], path[384];
  io_safe_name(promise->name, name, sizeof(name));
  SDL_snprintf(path, sizeof(path), "%s/%s", source->directory, name);
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
  size_t written = 0;
  while (fd >= 0 && written < promise->size) {
    ssize_t n = write(fd, (char *)promise->data + written, promise->size - written);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) break;
    written += (size_t)n;
  }
  int error = errno;
  if (fd >= 0) close(fd);
  if (fd < 0 || written < promise->size) {
    unlink(path);
    promise->state = -1;
    host_post_fmt("drag_file_failed", "%d\t%s: %s", promise->index, path, strerror(error));
    return false;
  }
  return true;
}

// 文件列表。放下之前只报告承诺的文件将来的位置，不生成内容：有的文件管理器在经过时就来取
static const char *io_source_uris(IoSource *source, const char *head, const char *separator, size_t *size) {
  IoBuffer out = {0};
  io_append(&out, head, strlen(head));
  size_t empty = out.size;
  for (IoEntry *e = source->list; e; e = e->next) {
    if (e->kind == IO_FILE) {
      io_append_uri(&out, "", e->name, separator);
    } else if (e->kind == IO_PROMISE) {
      char name[256];
      if (source->dropped ? !io_write_promise(source, e) : !io_source_directory(source)) continue;
      io_safe_name(e->name, name, sizeof(name));
      io_append_uri(&out, source->directory, name, separator);
    }
  }
  if (!source->dropped) source->asked = true;
  SDL_free(source->cache);
  source->cache = out.data;
  *size = out.size;
  return out.size > empty ? out.data : NULL;
}

// `type` 格式的内容，没有时返回 NULL。返回的内存在下一次调用前有效
static const void *io_source_data(IoSource *source, const char *type, size_t *size) {
  IoEntry *entry = NULL;
  *size = 0;
  if (io_is_text_type(type)) entry = io_find(source->list, IO_TEXT);
  else if (!strcmp(type, "text/html")) entry = io_find(source->list, IO_HTML);
  else if (!strcmp(type, "image/png")) entry = io_find(source->list, IO_PNG);
  else if (!strcmp(type, "text/uri-list")) return io_source_uris(source, "", "\r\n", size);
  else if (!strcmp(type, "x-special/gnome-copied-files")) {
    const char *uris = io_source_uris(source, "copy\n", "\n", size);
    // 最后一行不带换行
    if (uris) --*size;
    return uris;
  } else for (entry = source->list; entry; entry = entry->next) {
    if (entry->kind == IO_CUSTOM && !strcmp(entry->name, type)) break;
  }
  if (!entry) return NULL;
  *size = entry->size;
  return entry->data;
}

// 接收方要放下了：之前已经取过文件列表的，内容现在就要在那里
static void io_source_dropped(IoSource *source) {
  source->dropped = true;
  if (source->asked) for (IoEntry *e = source->list; e; e = e->next) if (e->kind == IO_PROMISE) io_write_promise(source, e);
}

static void io_source_free(IoSource *source) {
  if (!source) return;
  io_free(source->list);
  SDL_free(source->cache);
  SDL_free(source);
}

static IoSource *io_source_take(bool clipboard) {
  IoSource *source = SDL_calloc(1, sizeof(IoSource));
  if (!source) { gpui_io_item_reset(); return NULL; }
  source->list = io_take();
  source->clipboard = clipboard;
  source->dropped = clipboard;
  return source;
}

static SDL_EnumerationResult SDLCALL io_remove_file(void *data, const char *directory, const char *name) {
  (void)data;
  char path[512];
  SDL_snprintf(path, sizeof(path), "%s%s", directory, name);
  unlink(path);
  return SDL_ENUM_CONTINUE;
}

static void io_remove_directories(void) {
  for (size_t i = 0; i < SDL_arraysize(io_old_directories); ++i) {
    if (!io_old_directories[i]) continue;
    SDL_EnumerateDirectory(io_old_directories[i], io_remove_file, NULL);
    rmdir(io_old_directories[i]);
    SDL_free(io_old_directories[i]);
    io_old_directories[i] = NULL;
  }
}

// ---- 剪贴板 ----

static const void *SDLCALL io_clipboard_data(void *source, const char *type, size_t *size) { return io_source_data(source, type, size); }
static void SDLCALL io_clipboard_cleanup(void *source) { io_source_free(source); }

moonbit_bytes_t gpui_io_clipboard_write(void) {
  IoSource *source = io_source_take(true);
  if (!source) return copy_text("内存不足");
  const char *types[64];
  int count = io_source_types(source, types, 64);
  // 成功后由 SDL 在内容被换掉时释放
  if (SDL_SetClipboardData(io_clipboard_data, io_clipboard_cleanup, source, types, (size_t)count)) return moonbit_empty_int8_array;
  return copy_text(SDL_GetError());
}

moonbit_bytes_t gpui_io_clipboard_formats(void) {
  size_t count = 0;
  char **types = SDL_GetClipboardMimeTypes(&count);
  IoBuffer out = {0};
  bool text = false;
  for (size_t i = 0; types && i < count; ++i) {
    const char *type = types[i];
    if (io_is_text_type(type)) {
      if (!text) io_append(&out, "text\n", 5);
      text = true;
    } else if (!strcmp(type, "text/html")) io_append(&out, "html\n", 5);
    else if (!strcmp(type, "image/png")) io_append(&out, "image\n", 6);
    else if (!strcmp(type, "text/uri-list")) io_append(&out, "files\n", 6);
    else if (!strcmp(type, "x-special/gnome-copied-files") || !strncmp(type, "image/", 6) || !strncmp(type, "text/plain", 10) ||
             !strcmp(type, "TARGETS") || !strcmp(type, "TIMESTAMP") || !strcmp(type, "MULTIPLE") ||
             !strcmp(type, "SAVE_TARGETS") || !strcmp(type, "COMPOUND_TEXT")) continue;
    else {
      io_append(&out, "custom:", 7);
      io_append(&out, type, strlen(type));
      io_append(&out, "\n", 1);
    }
  }
  SDL_free(types);
  moonbit_bytes_t result = copy_bytes(out.data, out.size);
  SDL_free(out.data);
  return result;
}

static moonbit_bytes_t io_read(const char *type) {
  size_t size = 0;
  void *data = SDL_GetClipboardData(type, &size);
  moonbit_bytes_t result = data ? io_present(data, size) : moonbit_empty_int8_array;
  SDL_free(data);
  return result;
}

moonbit_bytes_t gpui_io_clipboard_html(void) { return io_read("text/html"); }
moonbit_bytes_t gpui_io_clipboard_custom(moonbit_bytes_t name) { return io_read((const char *)name); }

// ---- 文件对话框 ----
// SDL 依次用桌面门户（org.freedesktop.portal.FileChooser）和 zenity

typedef struct {
  int id;
  JDoc doc;                       // 类型名和扩展名在里面，打开期间要一直有效
  SDL_DialogFileFilter filters[32];
  char *patterns[32];
  int filter_count;
} IoDialogTask;

static void io_dialog_task_free(IoDialogTask *task) {
  for (int i = 0; i < task->filter_count; ++i) SDL_free(task->patterns[i]);
  json_free(&task->doc);
  SDL_free(task);
}

// 门户的回调在主线程，zenity 的在 SDL 的线程
static void SDLCALL io_dialog_done(void *data, const char *const *files, int filter) {
  (void)filter;
  IoDialogTask *task = data;
  IoBuffer out = {0};
  if (!files) io_append_status(&out, 2);
  else if (!*files) io_append_status(&out, 0);
  else {
    io_append_status(&out, 1);
    for (; *files; ++files) io_append(&out, *files, strlen(*files) + 1);
  }
  io_dialog_finish(task->id, out.data, out.size);
  io_dialog_task_free(task);
}

static bool io_show_dialog(int id, SDL_Window *owner, const char *request) {
  IoDialogTask *task = SDL_calloc(1, sizeof(IoDialogTask));
  if (!task) return false;
  task->id = id;
  JNode *root = json_parse(&task->doc, request);
  SDL_PropertiesID props = root ? SDL_CreateProperties() : 0;
  if (!props || !io_dialog_add(id, NULL)) {
    if (props) SDL_DestroyProperties(props);
    io_dialog_task_free(task);
    return false;
  }
  const char *kind = jstr(root, "kind", "open"), *directory = jstr(root, "directory", ""), *name = jstr(root, "name", "");
  bool save = !strcmp(kind, "save"), folder = !strncmp(kind, "folder", 6);
  JNode *filters = folder ? NULL : jget(root, "filters");
  if (filters) for (JNode *f = filters->child; f && task->filter_count < 32; f = f->next) {
    IoBuffer pattern = {0};
    JNode *extensions = jget(f, "extensions");
    if (extensions) for (JNode *e = extensions->child; e; e = e->next) {
      if (e->type != J_STR) continue;
      if (pattern.size) io_append(&pattern, ";", 1);
      io_append(&pattern, e->str, strlen(e->str));
    }
    if (!pattern.size) io_append(&pattern, "*", 1);
    io_append(&pattern, "", 1);
    if (!pattern.data) continue;
    int i = task->filter_count++;
    task->patterns[i] = pattern.data;
    task->filters[i].name = jstr(f, "name", "");
    task->filters[i].pattern = pattern.data;
  }
  if (task->filter_count) {
    SDL_SetPointerProperty(props, SDL_PROP_FILE_DIALOG_FILTERS_POINTER, task->filters);
    SDL_SetNumberProperty(props, SDL_PROP_FILE_DIALOG_NFILTERS_NUMBER, task->filter_count);
  }
  if (owner) SDL_SetPointerProperty(props, SDL_PROP_FILE_DIALOG_WINDOW_POINTER, owner);
  // 目录后面带分隔符，后面没有名字时才当作目录
  char *location = NULL;
  bool slash = *directory && directory[strlen(directory) - 1] != '/';
  if ((*directory || *name) && SDL_asprintf(&location, "%s%s%s", directory, slash ? "/" : "", name) >= 0)
    SDL_SetStringProperty(props, SDL_PROP_FILE_DIALOG_LOCATION_STRING, location);
  SDL_free(location);
  const char *title = jstr(root, "title", "");
  if (*title) SDL_SetStringProperty(props, SDL_PROP_FILE_DIALOG_TITLE_STRING, title);
  SDL_SetBooleanProperty(props, SDL_PROP_FILE_DIALOG_MANY_BOOLEAN, !strcmp(kind, "open_many") || !strcmp(kind, "folders"));
  SDL_ShowFileDialogWithProperties(save ? SDL_FILEDIALOG_SAVEFILE : folder ? SDL_FILEDIALOG_OPENFOLDER : SDL_FILEDIALOG_OPENFILE,
      io_dialog_done, task, props);
  SDL_DestroyProperties(props);
  return true;
}

// 编号 0 留给阻塞的对话框，不投递事件
moonbit_bytes_t gpui_io_dialog_run(moonbit_bytes_t request) {
  if (!io_show_dialog(0, window, (const char *)request)) return io_dialog_bytes(NULL);
  for (;;) {
    SDL_LockMutex(host_lock);
    bool done = false;
    for (IoDialog *d = io_dialogs; d; d = d->next) if (d->id == 0) done = d->done;
    SDL_UnlockMutex(host_lock);
    if (done) break;
    // 门户的回答由 SDL 在处理事件时收取
    SDL_PumpEvents();
    SDL_Delay(10);
  }
  return io_dialog_bytes(io_dialog_remove(0));
}

int32_t gpui_io_dialog_open(int32_t id, uint64_t target, moonbit_bytes_t request) {
  return io_show_dialog(id, SDL_GetWindowFromID((SDL_WindowID)target), (const char *)request);
}

// SDL 不能关掉打开的对话框：它留在屏幕上，由用户关掉，结果丢弃
void gpui_io_dialog_close(int32_t id) { io_dialog_free(io_dialog_remove(id)); }

#include "linux_x11_drag.h.inc"
#include "linux_wayland_io.h.inc"

// ---- 拖放：按会话类型分派 ----

int32_t gpui_io_drag_start(uint64_t target, int32_t allow_move, double width, double height, double hot_x, double hot_y) {
  SDL_Window *from = SDL_GetWindowFromID((SDL_WindowID)target);
  IoSource *source = io_source_take(false);
  const char *types[1];
  bool started = false;
  io_dragging = true;
  if (from && source && io_source_types(source, types, 1)) {
    if (io_driver_is("x11")) started = x11_drag_start(from, source, allow_move != 0, width, height, hot_x, hot_y);
    else if (io_driver_is("wayland")) started = wl_drag_start(from, source, allow_move != 0, width, height, hot_x, hot_y);
  }
  if (!started) {
    io_dragging = false;
    io_source_free(source);
  }
  return started;
}

// 拖放不阻塞事件循环，用不着在里面继续跑
void gpui_io_install_turn(void *caller, void *closure) { (void)caller; (void)closure; }

void gpui_io_drag_cancel(uint64_t target) {
  if (!io_dragging) return;
  if (io_driver_is("x11")) x11_drag_abandon((SDL_WindowID)target);
  else if (io_driver_is("wayland")) wl_drag_abandon((SDL_WindowID)target);
}

static void io_drag_input(const SDL_Event *e) { if (io_driver_is("x11")) x11_drag_input(e); }
static void io_drag_tick(void) { if (io_driver_is("x11")) x11_drag_tick(); }

// 自己的拖放：X11 上不给自己的窗口发 XDND 消息；Wayland 上 SDL 也会收到，这里另外处理
static bool io_ignores_system_drops(void) { return io_dragging; }

// 第一个窗口建好之后、最后一个窗口关闭之前
static void io_session_start(void) { if (io_driver_is("wayland")) wl_io_start(); }
static void io_session_stop(void) {
  if (io_driver_is("x11")) x11_save_clipboard();
  else if (io_driver_is("wayland")) wl_io_stop();
  io_remove_directories();
}

// ---- 键盘布局 ----

moonbit_bytes_t gpui_io_keyboard_layout(void) {
  char text[256] = "";
  if (io_driver_is("x11")) x11_layout(text, sizeof(text));
  else if (io_driver_is("wayland")) wl_layout(text, sizeof(text));
  return copy_text(text);
}

// X11 的变化由 SDL_EVENT_KEYMAP_CHANGED 报告；Wayland 由 `wl_keyboard` 的事件报告
void gpui_io_observe_keyboard_layout(void) {}
