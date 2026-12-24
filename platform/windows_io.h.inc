// Windows：多格式剪贴板、文件对话框、拖到别的应用、键盘布局。约定见 `desktop_io.mbt`。
#include <ole2.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shlwapi.h>

// ---- 各种格式的内容 ----

// 自定义格式前面放长度：`GlobalSize` 报告的大小可能比申请的大，后面多出来的字节没有意义
static const char io_magic[4] = { 'M', 'B', 'O', 'W' };

typedef struct {
  UINT html, png, effect, descriptor, contents;
} IoFormats;

// 名字用宽字符写：SDK 的 `CFSTR_*` 宏在没有定义 UNICODE 时是窄字符
static const IoFormats *io_formats(void) {
  static IoFormats f;
  if (!f.html) {
    f.png = RegisterClipboardFormatW(L"PNG");
    f.effect = RegisterClipboardFormatW(L"Preferred DropEffect");
    f.descriptor = RegisterClipboardFormatW(L"FileGroupDescriptorW");
    f.contents = RegisterClipboardFormatW(L"FileContents");
    f.html = RegisterClipboardFormatW(L"HTML Format");
  }
  return &f;
}

// 返回的字符串调用者 `SDL_free`
static WCHAR *io_wide(const char *text) {
  return (WCHAR *)SDL_iconv_string("UTF-16LE", "UTF-8", text, SDL_strlen(text) + 1);
}

static char *io_narrow(const WCHAR *text) {
  return SDL_iconv_string("UTF-8", "UTF-16LE", (const char *)text, (wcslen(text) + 1) * sizeof(WCHAR));
}

static UINT io_custom_format(const char *name) {
  WCHAR *wide = io_wide(name);
  UINT format = wide ? RegisterClipboardFormatW(wide) : 0;
  SDL_free(wide);
  return format;
}

static HGLOBAL io_global(const void *head, size_t head_size, const void *data, size_t size) {
  HGLOBAL handle = GlobalAlloc(GMEM_MOVEABLE, head_size + size);
  char *out = handle ? GlobalLock(handle) : NULL;
  if (!out) { if (handle) GlobalFree(handle); return NULL; }
  if (head_size) memcpy(out, head, head_size);
  if (size) memcpy(out + head_size, data, size);
  GlobalUnlock(handle);
  return handle;
}

// 换行按 Windows 的习惯写成 CRLF
static HGLOBAL io_text_global(const IoEntry *text) {
  const char *in = text->data;
  char *lines = SDL_malloc(text->size * 2 + 1);
  if (!lines) return NULL;
  size_t n = 0;
  for (size_t i = 0; i < text->size; ++i) {
    if (in[i] == '\n' && (i == 0 || in[i - 1] != '\r')) lines[n++] = '\r';
    lines[n++] = in[i];
  }
  lines[n] = 0;
  WCHAR *wide = io_wide(lines);
  SDL_free(lines);
  HGLOBAL handle = wide ? io_global(NULL, 0, wide, (wcslen(wide) + 1) * sizeof(WCHAR)) : NULL;
  SDL_free(wide);
  return handle;
}

// 带透明度的位图；系统由它合成 CF_DIB、CF_BITMAP
static HGLOBAL io_dib_global(const IoEntry *png) {
  SDL_Surface *surface = io_decode_png(png, 0, 0, SDL_PIXELFORMAT_BGRA32, false);
  if (!surface) return NULL;
  size_t row = (size_t)surface->w * 4, pixels = row * (size_t)surface->h;
  BITMAPV5HEADER header = {0};
  header.bV5Size = sizeof(header);
  header.bV5Width = surface->w;
  header.bV5Height = surface->h;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5SizeImage = (DWORD)pixels;
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;
  header.bV5CSType = LCS_sRGB;
  header.bV5Intent = LCS_GM_IMAGES;
  HGLOBAL handle = GlobalAlloc(GMEM_MOVEABLE, sizeof(header) + pixels);
  char *out = handle ? GlobalLock(handle) : NULL;
  if (out) {
    memcpy(out, &header, sizeof(header));
    // 位图自下而上
    for (int y = 0; y < surface->h; ++y)
      memcpy(out + sizeof(header) + row * (size_t)(surface->h - 1 - y), (char *)surface->pixels + (size_t)y * surface->pitch, row);
    GlobalUnlock(handle);
  } else if (handle) {
    GlobalFree(handle);
    handle = NULL;
  }
  SDL_DestroySurface(surface);
  return handle;
}

static HGLOBAL io_files_global(IoEntry *list) {
  IoBuffer paths = {0};
  for (IoEntry *e = list; e; e = e->next) {
    if (e->kind != IO_FILE) continue;
    WCHAR *wide = io_wide(e->name);
    if (!wide) continue;
    for (WCHAR *c = wide; *c; ++c) if (*c == L'/') *c = L'\\';
    io_append(&paths, wide, (wcslen(wide) + 1) * sizeof(WCHAR));
    SDL_free(wide);
  }
  HGLOBAL handle = NULL;
  if (paths.size && io_append(&paths, L"", sizeof(WCHAR))) {
    DROPFILES head = { sizeof(DROPFILES), { 0, 0 }, FALSE, TRUE };
    handle = io_global(&head, sizeof(head), paths.data, paths.size);
  }
  SDL_free(paths.data);
  return handle;
}

static HGLOBAL io_descriptor_global(IoEntry *list) {
  UINT count = 0;
  for (IoEntry *e = list; e; e = e->next) count += e->kind == IO_PROMISE;
  if (!count) return NULL;
  HGLOBAL handle = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(FILEGROUPDESCRIPTORW) + (count - 1) * sizeof(FILEDESCRIPTORW));
  FILEGROUPDESCRIPTORW *group = handle ? GlobalLock(handle) : NULL;
  if (!group) { if (handle) GlobalFree(handle); return NULL; }
  group->cItems = count;
  for (IoEntry *e = list; e; e = e->next) {
    if (e->kind != IO_PROMISE) continue;
    FILEDESCRIPTORW *file = &group->fgd[e->index];
    file->dwFlags = FD_UNICODE | FD_PROGRESSUI;
    WCHAR *wide = io_wide(e->name);
    if (wide) {
      // 名字里不能有目录和 Windows 不允许的字符
      for (WCHAR *c = wide; *c; ++c) if (*c < 32 || wcschr(L"\\/:*?\"<>|", *c)) *c = L'_';
      SDL_wcslcpy(file->cFileName, wide, MAX_PATH);
    }
    SDL_free(wide);
  }
  GlobalUnlock(handle);
  return handle;
}

// `list` 的 `format` 格式；没有时返回 NULL。返回的内存归调用者
static HGLOBAL io_render(IoEntry *list, UINT format) {
  const IoFormats *f = io_formats();
  IoEntry *e;
  if (format == CF_UNICODETEXT) return (e = io_find(list, IO_TEXT)) ? io_text_global(e) : NULL;
  if (format == f->html) return (e = io_find(list, IO_HTML)) ? io_global(NULL, 0, e->data, e->size + 1) : NULL;
  if (format == f->png) return (e = io_find(list, IO_PNG)) ? io_global(NULL, 0, e->data, e->size) : NULL;
  if (format == CF_DIBV5) return (e = io_find(list, IO_PNG)) ? io_dib_global(e) : NULL;
  if (format == CF_HDROP) return io_files_global(list);
  if (format == f->descriptor) return io_descriptor_global(list);
  if (format == f->effect) {
    DWORD effect = DROPEFFECT_COPY;
    return io_find(list, IO_FILE) ? io_global(NULL, 0, &effect, sizeof(effect)) : NULL;
  }
  for (e = list; e; e = e->next) {
    if (e->kind == IO_CUSTOM && io_custom_format(e->name) == format) {
      char head[8];
      uint32_t size = (uint32_t)e->size;
      memcpy(head, io_magic, 4);
      memcpy(head + 4, &size, 4);
      return io_global(head, sizeof(head), e->data, e->size);
    }
  }
  return NULL;
}

// `list` 有哪些格式，最具体的在前。返回个数
static int io_list_formats(IoEntry *list, UINT *out, int cap) {
  const IoFormats *f = io_formats();
  int n = 0;
  #define IO_ADD(format) do { if (n < cap) out[n++] = (format); } while (0)
  for (IoEntry *e = list; e; e = e->next) if (e->kind == IO_CUSTOM) IO_ADD(io_custom_format(e->name));
  if (io_find(list, IO_FILE)) { IO_ADD(CF_HDROP); IO_ADD(f->effect); }
  if (io_find(list, IO_PROMISE)) { IO_ADD(f->descriptor); IO_ADD(f->contents); }
  if (io_find(list, IO_PNG)) { IO_ADD(f->png); IO_ADD(CF_DIBV5); }
  if (io_find(list, IO_HTML)) IO_ADD(f->html);
  if (io_find(list, IO_TEXT)) IO_ADD(CF_UNICODETEXT);
  #undef IO_ADD
  return n;
}

// ---- 剪贴板 ----

// 剪贴板同一时刻只能由一个进程打开，剪贴板工具常会占用几毫秒
static bool io_open_clipboard(void) {
  for (int i = 0; i < 10; ++i) {
    if (OpenClipboard(native_hwnd())) return true;
    SDL_Delay(10);
  }
  return false;
}

// 内容当场交给系统，应用退出后仍在
moonbit_bytes_t gpui_io_clipboard_write(void) {
  IoEntry *list = io_take();
  UINT formats[64];
  int count = io_list_formats(list, formats, 64), written = 0;
  if (!io_open_clipboard()) {
    io_free(list);
    return copy_text("剪贴板正被别的程序占用");
  }
  EmptyClipboard();
  for (int i = 0; i < count; ++i) {
    HGLOBAL data = io_render(list, formats[i]);
    if (!data) continue;
    if (SetClipboardData(formats[i], data)) ++written;
    else GlobalFree(data);
  }
  CloseClipboard();
  io_free(list);
  return written ? moonbit_empty_int8_array : copy_text("系统没有接受剪贴板的内容");
}

moonbit_bytes_t gpui_io_clipboard_formats(void) {
  const IoFormats *f = io_formats();
  IoBuffer out = {0};
  if (IsClipboardFormatAvailable(CF_UNICODETEXT)) io_append(&out, "text\n", 5);
  if (IsClipboardFormatAvailable(f->html)) io_append(&out, "html\n", 5);
  if (IsClipboardFormatAvailable(f->png) || IsClipboardFormatAvailable(CF_BITMAP)) io_append(&out, "image\n", 6);
  if (IsClipboardFormatAvailable(CF_HDROP)) io_append(&out, "files\n", 6);
  if (io_open_clipboard()) {
    for (UINT format = EnumClipboardFormats(0); format; format = EnumClipboardFormats(format)) {
      WCHAR name[256];
      // 登记过名字的格式；OLE 自己用的不算
      if (format < 0xC000 || format == f->html || format == f->png || format == f->effect ||
          !GetClipboardFormatNameW(format, name, 256) || !wcscmp(name, L"DataObject") ||
          !wcscmp(name, L"Ole Private Data")) continue;
      char *utf8 = io_narrow(name);
      if (utf8) {
        io_append(&out, "custom:", 7);
        io_append(&out, utf8, strlen(utf8));
        io_append(&out, "\n", 1);
      }
      SDL_free(utf8);
    }
    CloseClipboard();
  }
  moonbit_bytes_t result = copy_bytes(out.data, out.size);
  SDL_free(out.data);
  return result;
}

static moonbit_bytes_t io_read(UINT format) {
  if (!format || !io_open_clipboard()) return moonbit_empty_int8_array;
  moonbit_bytes_t result = moonbit_empty_int8_array;
  HANDLE handle = GetClipboardData(format);
  const char *data = handle ? GlobalLock(handle) : NULL;
  if (data) {
    size_t size = GlobalSize(handle);
    uint32_t stored = 0;
    if (size >= 8 && !memcmp(data, io_magic, 4)) memcpy(&stored, data + 4, 4);
    if (size >= 8 && !memcmp(data, io_magic, 4) && stored <= size - 8) result = io_present(data + 8, stored);
    else result = io_present(data, size);
    GlobalUnlock(handle);
  }
  CloseClipboard();
  return result;
}

moonbit_bytes_t gpui_io_clipboard_html(void) { return io_read(io_formats()->html); }
moonbit_bytes_t gpui_io_clipboard_custom(moonbit_bytes_t name) { return io_read(io_custom_format((const char *)name)); }

// ---- 文件对话框 ----

typedef struct {
  int id;
  HWND owner;
  char *request;
} IoDialogTask;

static void io_set_folder(IFileDialog *dialog, const char *path) {
  WCHAR *wide = io_wide(path);
  IShellItem *item = NULL;
  if (wide) {
    for (WCHAR *c = wide; *c; ++c) if (*c == L'/') *c = L'\\';
    if (SUCCEEDED(SHCreateItemFromParsingName(wide, NULL, &IID_IShellItem, (void **)&item))) {
      IFileDialog_SetFolder(dialog, item);
      IShellItem_Release(item);
    }
  }
  SDL_free(wide);
}

// 文件类型：扩展名拼成 `*.png;*.jpg`，没有扩展名的一种是所有文件
static void io_set_filters(IFileDialog *dialog, JNode *filters) {
  COMDLG_FILTERSPEC specs[32];
  UINT count = 0;
  char *first = NULL;
  if (filters) for (JNode *f = filters->child; f && count < 32; f = f->next) {
    IoBuffer pattern = {0};
    JNode *extensions = jget(f, "extensions");
    if (extensions) for (JNode *e = extensions->child; e; e = e->next) {
      if (e->type != J_STR) continue;
      if (!count && !first) first = SDL_strdup(e->str);
      if (pattern.size) io_append(&pattern, ";", 1);
      io_append(&pattern, "*.", 2);
      io_append(&pattern, e->str, strlen(e->str));
    }
    if (!pattern.size) io_append(&pattern, "*.*", 3);
    io_append(&pattern, "", 1);
    WCHAR *name = io_wide(jstr(f, "name", "")), *spec = pattern.data ? io_wide(pattern.data) : NULL;
    SDL_free(pattern.data);
    if (!name || !spec) { SDL_free(name); SDL_free(spec); continue; }
    specs[count].pszName = name;
    specs[count].pszSpec = spec;
    ++count;
  }
  if (count) IFileDialog_SetFileTypes(dialog, count, specs);
  // 保存时用户没写扩展名就补上；换了文件类型，系统跟着换
  WCHAR *extension = first ? io_wide(first) : NULL;
  if (extension) IFileDialog_SetDefaultExtension(dialog, extension);
  SDL_free(extension);
  SDL_free(first);
  for (UINT i = 0; i < count; ++i) { SDL_free((void *)specs[i].pszName); SDL_free((void *)specs[i].pszSpec); }
}

static void io_append_item(IoBuffer *out, IShellItem *item) {
  PWSTR path = NULL;
  if (SUCCEEDED(IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path)) && path) {
    char *utf8 = io_narrow(path);
    if (utf8) io_append(out, utf8, strlen(utf8) + 1);
    SDL_free(utf8);
    CoTaskMemFree(path);
  }
}

// 打开对话框，阻塞到选完。调用线程要是 COM 的单线程套间
static void io_show_dialog(const char *request, HWND owner, IoBuffer *out) {
  JDoc doc;
  JNode *root = json_parse(&doc, request);
  const char *kind = root ? jstr(root, "kind", "open") : "open";
  bool save = !strcmp(kind, "save"), folder = !strncmp(kind, "folder", 6);
  IFileDialog *dialog = NULL;
  HRESULT hr = CoCreateInstance(save ? &CLSID_FileSaveDialog : &CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER,
      save ? &IID_IFileSaveDialog : &IID_IFileOpenDialog, (void **)&dialog);
  if (!root || FAILED(hr)) {
    json_free(&doc);
    io_append_status(out, 2);
    return;
  }
  FILEOPENDIALOGOPTIONS options = 0;
  IFileDialog_GetOptions(dialog, &options);
  options |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR;
  if (folder) options |= FOS_PICKFOLDERS;
  if (!strcmp(kind, "open_many") || !strcmp(kind, "folders")) options |= FOS_ALLOWMULTISELECT;
  IFileDialog_SetOptions(dialog, options);
  const char *title = jstr(root, "title", ""), *directory = jstr(root, "directory", ""), *name = jstr(root, "name", "");
  if (*title) {
    WCHAR *wide = io_wide(title);
    if (wide) IFileDialog_SetTitle(dialog, wide);
    SDL_free(wide);
  }
  if (*directory) io_set_folder(dialog, directory);
  if (*name) {
    WCHAR *wide = io_wide(name);
    if (wide) IFileDialog_SetFileName(dialog, wide);
    SDL_free(wide);
  }
  if (!folder) io_set_filters(dialog, jget(root, "filters"));
  json_free(&doc);
  hr = IFileDialog_Show(dialog, owner);
  if (FAILED(hr)) {
    // 窗口在打开前关掉了也算取消
    io_append_status(out, hr == HRESULT_FROM_WIN32(ERROR_CANCELLED) || !IsWindow(owner) ? 0 : 2);
  } else if (save) {
    IShellItem *item = NULL;
    io_append_status(out, 1);
    if (SUCCEEDED(IFileDialog_GetResult(dialog, &item))) {
      io_append_item(out, item);
      IShellItem_Release(item);
    }
  } else {
    IShellItemArray *items = NULL;
    DWORD count = 0;
    io_append_status(out, 1);
    if (SUCCEEDED(IFileOpenDialog_GetResults((IFileOpenDialog *)dialog, &items))) {
      IShellItemArray_GetCount(items, &count);
      for (DWORD i = 0; i < count; ++i) {
        IShellItem *item = NULL;
        if (SUCCEEDED(IShellItemArray_GetItemAt(items, i, &item))) {
          io_append_item(out, item);
          IShellItem_Release(item);
        }
      }
      IShellItemArray_Release(items);
    }
  }
  IFileDialog_Release(dialog);
}

moonbit_bytes_t gpui_io_dialog_run(moonbit_bytes_t request) {
  IoBuffer out = {0};
  io_show_dialog((const char *)request, native_hwnd(), &out);
  moonbit_bytes_t result = copy_bytes(out.data, out.size);
  SDL_free(out.data);
  return result;
}

static DWORD WINAPI io_dialog_thread(void *data) {
  IoDialogTask *task = data;
  IoBuffer out = {0};
  HRESULT init = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  io_show_dialog(task->request, task->owner, &out);
  if (SUCCEEDED(init)) CoUninitialize();
  io_dialog_finish(task->id, out.data, out.size);
  SDL_free(task->request);
  SDL_free(task);
  return 0;
}

// 对话框在自己的线程里开着，拥有者是窗口：系统会让窗口不能操作，但窗口照常重画
int32_t gpui_io_dialog_open(int32_t id, uint64_t target, moonbit_bytes_t request) {
  gpui_sdl_select((int32_t)target);
  IoDialogTask *task = SDL_calloc(1, sizeof(IoDialogTask));
  if (!task) return 0;
  task->id = id;
  task->owner = native_hwnd();
  task->request = SDL_strdup((const char *)request);
  DWORD thread_id = 0;
  // 先登记再启动线程，结果才有地方放
  IoDialog *dialog = io_dialog_add(id, NULL);
  HANDLE thread = dialog && task->request ? CreateThread(NULL, 0, io_dialog_thread, task, CREATE_SUSPENDED, &thread_id) : NULL;
  if (!thread) {
    io_dialog_free(io_dialog_remove(id));
    SDL_free(task->request);
    SDL_free(task);
    return 0;
  }
  dialog->system = (void *)(uintptr_t)thread_id;
  ResumeThread(thread);
  CloseHandle(thread);
  return 1;
}

static BOOL CALLBACK io_cancel_window(HWND hwnd, LPARAM data) {
  (void)data;
  WCHAR class_name[16];
  if (GetClassNameW(hwnd, class_name, 16) && !wcscmp(class_name, L"#32770")) PostMessageW(hwnd, WM_COMMAND, IDCANCEL, 0);
  return TRUE;
}

void gpui_io_dialog_close(int32_t id) {
  IoDialog *dialog = io_dialog_remove(id);
  if (!dialog) return;
  if (!dialog->done) EnumThreadWindows((DWORD)(uintptr_t)dialog->system, io_cancel_window, 0);
  io_dialog_free(dialog);
}

// ---- 拖到别的应用 ----

// 系统的拖放循环 `DoDragDrop` 阻塞主线程，由定时器在里面继续跑框架的事件和重画（`io_turn`）

typedef void (*IoTurnCaller)(void *closure);
static IoTurnCaller io_turn_call;
static void *io_turn_closure;

void gpui_io_install_turn(IoTurnCaller caller, void *closure) {
  io_turn_call = caller;
  io_turn_closure = closure;
}

typedef struct {
  FORMATETC format;
  STGMEDIUM medium;
} IoStored;

typedef struct {
  IDataObjectVtbl *vtable;
  LONG refs;
  IoEntry *list;
  UINT formats[64];
  int count;
  IoStored *stored;      // 系统放进来的数据（拖动图），由 `SetData` 添加
  int stored_count;
} IoDataObject;

static HRESULT STDMETHODCALLTYPE io_data_query(IDataObject *self, REFIID id, void **out) {
  if (!IsEqualIID(id, &IID_IUnknown) && !IsEqualIID(id, &IID_IDataObject)) { *out = NULL; return E_NOINTERFACE; }
  *out = self;
  IDataObject_AddRef(self);
  return S_OK;
}
static ULONG STDMETHODCALLTYPE io_data_addref(IDataObject *self) { return (ULONG)InterlockedIncrement(&((IoDataObject *)self)->refs); }
static ULONG STDMETHODCALLTYPE io_data_release(IDataObject *self) {
  IoDataObject *object = (IoDataObject *)self;
  LONG refs = InterlockedDecrement(&object->refs);
  if (!refs) {
    for (int i = 0; i < object->stored_count; ++i) ReleaseStgMedium(&object->stored[i].medium);
    SDL_free(object->stored);
    io_free(object->list);
    SDL_free(object);
  }
  return (ULONG)refs;
}

static IoStored *io_data_stored(IoDataObject *object, const FORMATETC *format) {
  for (int i = 0; i < object->stored_count; ++i) {
    if (object->stored[i].format.cfFormat == format->cfFormat) return &object->stored[i];
  }
  return NULL;
}

static bool io_data_has(IoDataObject *object, const FORMATETC *format) {
  for (int i = 0; i < object->count; ++i) if (object->formats[i] == format->cfFormat) return true;
  return false;
}

// 承诺的文件的内容，`lindex` 是序号
static HRESULT io_data_contents(IoDataObject *object, const FORMATETC *format, STGMEDIUM *out) {
  IoEntry *promise = object->list;
  while (promise && !(promise->kind == IO_PROMISE && (promise->index == format->lindex || format->lindex == -1))) promise = promise->next;
  if (!promise) return DV_E_LINDEX;
  if (!io_fulfil(promise)) return STG_E_READFAULT;
  if (format->tymed & TYMED_ISTREAM) {
    IStream *stream = SHCreateMemStream(promise->data, (UINT)promise->size);
    if (!stream) return E_OUTOFMEMORY;
    out->tymed = TYMED_ISTREAM;
    out->pstm = stream;
    return S_OK;
  }
  if (!(format->tymed & TYMED_HGLOBAL)) return DV_E_TYMED;
  out->hGlobal = io_global(NULL, 0, promise->data, promise->size);
  out->tymed = TYMED_HGLOBAL;
  return out->hGlobal ? S_OK : E_OUTOFMEMORY;
}

static HRESULT STDMETHODCALLTYPE io_data_get(IDataObject *self, FORMATETC *format, STGMEDIUM *out) {
  IoDataObject *object = (IoDataObject *)self;
  memset(out, 0, sizeof(*out));
  IoStored *stored = io_data_stored(object, format);
  if (stored) {
    if (stored->medium.tymed != TYMED_HGLOBAL || !(format->tymed & TYMED_HGLOBAL)) return DV_E_TYMED;
    const void *data = GlobalLock(stored->medium.hGlobal);
    out->hGlobal = data ? io_global(NULL, 0, data, GlobalSize(stored->medium.hGlobal)) : NULL;
    if (data) GlobalUnlock(stored->medium.hGlobal);
    out->tymed = TYMED_HGLOBAL;
    return out->hGlobal ? S_OK : E_OUTOFMEMORY;
  }
  if (!io_data_has(object, format)) return DV_E_FORMATETC;
  if (format->cfFormat == io_formats()->contents) return io_data_contents(object, format, out);
  if (!(format->tymed & TYMED_HGLOBAL)) return DV_E_TYMED;
  out->hGlobal = io_render(object->list, format->cfFormat);
  out->tymed = TYMED_HGLOBAL;
  return out->hGlobal ? S_OK : DV_E_FORMATETC;
}

static HRESULT STDMETHODCALLTYPE io_data_get_here(IDataObject *self, FORMATETC *format, STGMEDIUM *out) {
  (void)self; (void)format; (void)out;
  return DATA_E_FORMATETC;
}

static HRESULT STDMETHODCALLTYPE io_data_query_get(IDataObject *self, FORMATETC *format) {
  IoDataObject *object = (IoDataObject *)self;
  if (!io_data_has(object, format) && !io_data_stored(object, format)) return DV_E_FORMATETC;
  DWORD kinds = TYMED_HGLOBAL | (format->cfFormat == io_formats()->contents ? TYMED_ISTREAM : 0);
  return format->tymed & kinds ? S_OK : DV_E_TYMED;
}

static HRESULT STDMETHODCALLTYPE io_data_canonical(IDataObject *self, FORMATETC *in, FORMATETC *out) {
  (void)self; (void)in;
  out->ptd = NULL;
  return DATA_S_SAMEFORMATETC;
}

static HRESULT STDMETHODCALLTYPE io_data_set(IDataObject *self, FORMATETC *format, STGMEDIUM *medium, BOOL release) {
  IoDataObject *object = (IoDataObject *)self;
  // 往里放数据的是系统的拖动图和写回结果的接收方，都把所有权交过来
  if (!release) return E_NOTIMPL;
  IoStored *slot = io_data_stored(object, format);
  if (slot) {
    ReleaseStgMedium(&slot->medium);
  } else {
    IoStored *grown = SDL_realloc(object->stored, (size_t)(object->stored_count + 1) * sizeof(IoStored));
    if (!grown) return E_OUTOFMEMORY;
    object->stored = grown;
    slot = &grown[object->stored_count++];
  }
  slot->format = *format;
  slot->medium = *medium;
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE io_data_enum(IDataObject *self, DWORD direction, IEnumFORMATETC **out) {
  IoDataObject *object = (IoDataObject *)self;
  *out = NULL;
  if (direction != DATADIR_GET) return E_NOTIMPL;
  FORMATETC formats[64];
  for (int i = 0; i < object->count; ++i) {
    FORMATETC f = { (CLIPFORMAT)object->formats[i], NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    if (object->formats[i] == io_formats()->contents) f.tymed |= TYMED_ISTREAM;
    formats[i] = f;
  }
  return SHCreateStdEnumFmtEtc((UINT)object->count, formats, out);
}

static HRESULT STDMETHODCALLTYPE io_data_advise(IDataObject *self, FORMATETC *format, DWORD flags, IAdviseSink *sink, DWORD *out) {
  (void)self; (void)format; (void)flags; (void)sink; (void)out;
  return OLE_E_ADVISENOTSUPPORTED;
}
static HRESULT STDMETHODCALLTYPE io_data_unadvise(IDataObject *self, DWORD id) { (void)self; (void)id; return OLE_E_ADVISENOTSUPPORTED; }
static HRESULT STDMETHODCALLTYPE io_data_enum_advise(IDataObject *self, IEnumSTATDATA **out) { (void)self; *out = NULL; return OLE_E_ADVISENOTSUPPORTED; }

static IDataObjectVtbl io_data_vtable = {
  io_data_query, io_data_addref, io_data_release, io_data_get, io_data_get_here, io_data_query_get, io_data_canonical,
  io_data_set, io_data_enum, io_data_advise, io_data_unadvise, io_data_enum_advise,
};

static HRESULT STDMETHODCALLTYPE io_source_query(IDropSource *self, REFIID id, void **out) {
  if (!IsEqualIID(id, &IID_IUnknown) && !IsEqualIID(id, &IID_IDropSource)) { *out = NULL; return E_NOINTERFACE; }
  *out = self;
  return S_OK;
}
// 静态对象，不计数
static ULONG STDMETHODCALLTYPE io_source_ref(IDropSource *self) { (void)self; return 1; }

static HRESULT STDMETHODCALLTYPE io_source_continue(IDropSource *self, BOOL escape, DWORD keys) {
  (void)self;
  if (escape) return DRAGDROP_S_CANCEL;
  if (keys & MK_LBUTTON) return S_OK;
  POINT at;
  DWORD process = 0;
  GetCursorPos(&at);
  GetWindowThreadProcessId(WindowFromPoint(at), &process);
  io_dropped_inside = process == GetCurrentProcessId();
  return DRAGDROP_S_DROP;
}
static HRESULT STDMETHODCALLTYPE io_source_feedback(IDropSource *self, DWORD effect) { (void)self; (void)effect; return DRAGDROP_S_USEDEFAULTCURSORS; }

static IDropSourceVtbl io_source_vtable = { io_source_query, io_source_ref, io_source_ref, io_source_continue, io_source_feedback };

static void CALLBACK io_turn(HWND hwnd, UINT message, UINT_PTR id, DWORD time) {
  (void)hwnd; (void)message; (void)id; (void)time;
  static bool running;
  if (running || !io_turn_call) return;
  running = true;
  io_turn_call(io_turn_closure);
  running = false;
}

// 预览图交给系统画，目标窗口和资源管理器会显示它
static void io_set_drag_image(IDataObject *object, const IoEntry *png, int w, int h, int x, int y) {
  SDL_Surface *surface = io_decode_png(png, w, h, SDL_PIXELFORMAT_BGRA32, true);
  if (!surface) return;
  BITMAPINFO info = {0};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = surface->w;
  info.bmiHeader.biHeight = -surface->h;   // 自上而下
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void *pixels = NULL;
  SHDRAGIMAGE image = { { surface->w, surface->h }, { x, y }, CreateDIBSection(NULL, &info, DIB_RGB_COLORS, &pixels, NULL, 0), CLR_NONE };
  IDragSourceHelper *helper = NULL;
  if (image.hbmpDragImage && pixels) {
    for (int row = 0; row < surface->h; ++row)
      memcpy((char *)pixels + (size_t)row * surface->w * 4, (char *)surface->pixels + (size_t)row * surface->pitch, (size_t)surface->w * 4);
    if (SUCCEEDED(CoCreateInstance(&CLSID_DragDropHelper, NULL, CLSCTX_INPROC_SERVER, &IID_IDragSourceHelper, (void **)&helper))) {
      // 成功时系统接管位图
      if (SUCCEEDED(IDragSourceHelper_InitializeFromBitmap(helper, &image, object))) image.hbmpDragImage = NULL;
      IDragSourceHelper_Release(helper);
    }
  }
  if (image.hbmpDragImage) DeleteObject(image.hbmpDragImage);
  SDL_DestroySurface(surface);
}

// 接收方写回的实际效果，没有写时是 NONE
static DWORD io_performed_effect(IoDataObject *object) {
  FORMATETC format = { (CLIPFORMAT)RegisterClipboardFormatW(L"Logical Performed DropEffect"), NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
  IoStored *stored = io_data_stored(object, &format);
  DWORD effect = DROPEFFECT_NONE;
  const DWORD *value = stored && stored->medium.tymed == TYMED_HGLOBAL ? GlobalLock(stored->medium.hGlobal) : NULL;
  if (value) {
    effect = *value;
    GlobalUnlock(stored->medium.hGlobal);
  }
  return effect;
}

int32_t gpui_io_drag_start(uint64_t target, int32_t allow_move, double width, double height, double hot_x, double hot_y) {
  gpui_sdl_select((int32_t)target);
  int button = GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  IoEntry *list = io_take();
  IoDataObject *object = window && (GetAsyncKeyState(button) & 0x8000) ? SDL_calloc(1, sizeof(IoDataObject)) : NULL;
  if (!object) { io_free(list); return 0; }
  object->vtable = &io_data_vtable;
  object->refs = 1;
  object->list = list;
  object->count = io_list_formats(list, object->formats, 64);
  IDataObject *data = (IDataObject *)object;
  if (!object->count) { IDataObject_Release(data); return 0; }
  // SDL 已经初始化过 OLE，这里只加计数
  HRESULT init = OleInitialize(NULL);
  float scale = display_scale();
  io_set_drag_image(data, io_find(list, IO_PREVIEW), (int)(width * scale + 0.5), (int)(height * scale + 0.5),
      (int)(hot_x * scale + 0.5), (int)(hot_y * scale + 0.5));
  static struct { IDropSourceVtbl *vtable; } source = { &io_source_vtable };
  DWORD allowed = DROPEFFECT_COPY | (allow_move ? DROPEFFECT_MOVE : 0), effect = DROPEFFECT_NONE;
  io_dragging = true;
  io_dropped_inside = false;
  ReleaseCapture();
  UINT_PTR timer = SetTimer(NULL, 0, 10, io_turn);
  HRESULT hr = DoDragDrop(data, (IDropSource *)&source, allowed, &effect);
  if (timer) KillTimer(NULL, timer);
  // 资源管理器自己移走文件后报告 NONE，免得来源再删一次，实际的结果写回数据对象里
  if (hr == DRAGDROP_S_DROP && effect == DROPEFFECT_NONE) effect = io_performed_effect(object);
  IDataObject_Release(data);
  if (SUCCEEDED(init)) OleUninitialize();
  io_drag_finish(hr != DRAGDROP_S_DROP || effect == DROPEFFECT_NONE ? "cancelled" : effect & DROPEFFECT_MOVE ? "moved" : "copied");
  return 1;
}

void gpui_io_drag_cancel(uint64_t target) { (void)target; }

static void io_drag_input(const SDL_Event *e) { (void)e; }
static bool io_ignores_system_drops(void) { return false; }
static void io_drag_tick(void) {}

// ---- 键盘布局 ----

// `布局编号\n显示名`。显示名在注册表里，是指向资源的间接字符串
moonbit_bytes_t gpui_io_keyboard_layout(void) {
  WCHAR id[KL_NAMELENGTH], key[128], indirect[256], name[256] = L"";
  if (!GetKeyboardLayoutNameW(id)) return moonbit_empty_int8_array;
  swprintf(key, 128, L"SYSTEM\\CurrentControlSet\\Control\\Keyboard Layouts\\%ls", id);
  DWORD size = sizeof(indirect);
  if (RegGetValueW(HKEY_LOCAL_MACHINE, key, L"Layout Display Name", RRF_RT_REG_SZ, NULL, indirect, &size) ||
      FAILED(SHLoadIndirectString(indirect, name, 256, NULL))) {
    size = sizeof(name);
    if (RegGetValueW(HKEY_LOCAL_MACHINE, key, L"Layout Text", RRF_RT_REG_SZ, NULL, name, &size)) wcscpy(name, id);
  }
  char *utf8_id = io_narrow(id), *utf8_name = io_narrow(name);
  char *text = NULL;
  moonbit_bytes_t result = moonbit_empty_int8_array;
  if (utf8_id && utf8_name && SDL_asprintf(&text, "%s\n%s", utf8_id, utf8_name) >= 0) result = copy_text(text);
  SDL_free(text);
  SDL_free(utf8_id);
  SDL_free(utf8_name);
  return result;
}

// 变化由 SDL_EVENT_KEYMAP_CHANGED 报告，见 `gpui_sdl_event`
void gpui_io_observe_keyboard_layout(void) {}
