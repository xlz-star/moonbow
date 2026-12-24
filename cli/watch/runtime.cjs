const { win32 } = require("node:path");

// 按 UTF-8 字节切分。每块独立初始化一行，避免 MSVC 的合并字符串长度限制。
const blockSize = 2048;
function cString(bytes) {
  const body = bytes.toString("latin1").replace(/[^\x20-\x7e]|["\\?]/g, c =>
    "\\" + c.charCodeAt(0).toString(8).padStart(3, "0"));
  return `"${body}"`;
}

function runtime({ path, session, values, platform, assets }) {
  if (!/^[a-zA-Z0-9]+$/.test(session)) throw new Error("无效的热重载会话");
  const seed = Buffer.from(JSON.stringify(values));
  const live = !!values[":program"];
  const rows = [];
  for (let i = 0; i < seed.length; i += blockSize) {
    rows.push(cString(seed.subarray(i, i + blockSize)));
  }
  const prefix = `moonbow_mbwatch_${session}`;
  return {
    "moon.pkg": `import {${live ? '\n  "justjavac/quickjs",' : ''}
${assets ? '  "xlz-star/moonbow/assets",\n' : ''}  "xlz-star/moonbow/background",
  "xlz-star/moonbow/scene",
  "xlz-star/moonbow/ui",
  "moonbitlang/core/encoding/base64",
  "moonbitlang/core/encoding/utf8",
  "moonbitlang/core/json",
}

supported_targets = "native"

options(
  "native-stub": [ "runtime.c" ],
)
`,
    "runtime.mbt": moonbit(prefix, session, live, assets),
    "diagnostic.mbt": diagnosticView(platform),
    "runtime.c": native(prefix, path, seed.length, rows.join(",\n  ")) + (live ? interrupt(prefix) : ""),
    ...(live ? { "live.mbt": bridge(prefix) } : {}),
  };
}

// Replacing the whole root during a failed update also drops stale input targets.
function diagnosticView(platform) {
  return String.raw`///|
#derive(FromJson)
priv struct Diagnostic {
  title : String
  location : String
  message : String
  context : String
}

///|
struct WatchRoot {
  content : () -> @ui.AnyElement
  scroll : @ui.ScrollHandle
  mut version : Int64
}

///|
pub fn[V : @ui.Render] root(entity : @ui.Entity[V]) -> @ui.Entity[WatchRoot] {
  watch.app.unwrap().new_entity(_ => WatchRoot::{
    content: () => @ui.view(entity),
    scroll: @ui.ScrollHandle::new(),
    version: 0L,
  })
}

///|
pub fn[V : @ui.Render] set_root(window : @ui.Window, entity : @ui.Entity[V]) -> Unit {
  window.set_root(root(entity))
}

///|
fn show_error(problem : Diagnostic) -> Unit {
  watch.problem = Some(problem)
  if watch.app is Some(app) { app.refresh_windows() }
}

///|
pub impl @ui.Render for WatchRoot with fn render(self, window, _) {
  guard watch.problem is Some(error) else { return (self.content)() }
  if self.version != watch.version {
    self.scroll.scroll_to(0.0)
    self.version = watch.version
  }
  let (width, height) = window.viewport_size()
  let pad : Float = if width < 360.0 || height < 300.0 { 14.0 } else { 22.0 }
  let accent = @scene.rgb(0xFF8881U)
  let content = @ui.div().flex_col().flex_none().w_full().max_w(860.0)
    .pt(${platform === 'ios' ? '60.0' : 'pad'}).pb(pad).px(pad).gap(12.0)
    .child(@ui.div().flex_row().items_center().gap(10.0)
      .child(@ui.div().size(24.0).rounded(12.0).bg(accent).flex_none()
        .flex_row().items_center().justify_center().text_color(@scene.rgb(0x271417U))
        .font_weight(800).text_size(17.0).child("!"))
      .child(@ui.div().flex_1().font_weight(700).text_size(19.0).line_height(26.0).child(error.title)))
  if !error.location.is_empty() {
    content.child(@ui.div().text_color(accent).font_weight(600).child(error.location)) |> ignore
  }
  content.child(@ui.div().text_size(16.0).line_height(23.0).child(error.message)) |> ignore
  if !error.context.is_empty() {
    content.child(@ui.div().w_full().rounded(8.0).p(12.0).bg(@scene.rgb(0x262831U))
      .text_color(@scene.rgb(0xE2E5EFU)).text_size(13.0).line_height(20.0).child(error.context)) |> ignore
  }
  content.child(@ui.div().mt(4.0).text_color(@scene.rgb(0xB6BBC9U))
    .child("修复并保存文件后自动恢复，也可在终端按 r 重试。")) |> ignore
  @ui.div().size_full().flex_col().items_center().bg(@scene.rgb(0x15161CU))
    .text_color(@scene.rgb(0xF5F5F7U)).text_size(14.0).line_height(20.0)
    .overflow_y_scroll(self.scroll).child(content).into_any()
}
`;
}

function moonbit(prefix, session, live, assets) {
  return String.raw`///|
extern "C" fn initial() -> Bytes = "${prefix}_initial"

///|
extern "C" fn read_job() -> @background.Job = "${prefix}_read"

///|
#borrow(job)
extern "C" fn contents(job : @background.Job) -> Bytes = "${prefix}_contents"

///|
#borrow(ack, state)
extern "C" fn write_job(ack : Bytes, state : Bytes, reset : Bool) -> @background.Job = "${prefix}_write"

///|
#borrow(job)
extern "C" fn written(job : @background.Job) -> Int32 = "${prefix}_written"

///|
extern "C" fn read_state() -> Bytes = "${prefix}_state"

///|
extern "C" fn consume_state() -> Bool = "${prefix}_consume"

///|
#borrow(key)
extern "C" fn load_render(key : Bytes) -> Bytes = "${prefix}_load"

///|
fn bind_render(values : Map[String, Json]) -> String? {
  guard values.get(":render") is Some(String(key)) else { return None }
  values.remove(":render")
  let error = load_render(@utf8.encode(key))
  if error.is_empty() { return None }
  Some(@utf8.decode(error) catch { _ => "Render 加载失败" })
}

///|
const SESSION : String = "${session}"

///|
priv struct Pending {
  ack : Bytes
  state : Bytes
  reset : Bool
}

///|
priv struct Watch {
  mut values : Map[String, Json]
  assets : Map[String, Bytes]
  mut save : () -> Json
  mut version : Int64
  mut timer : @ui.Timer?
  mut busy : Bool
  mut pending : Pending?
  mut app : @ui.App?
  mut problem : Diagnostic?${assets ? `
  mut bundle : Json` : ''}
}

///|
fn parse(data : Bytes) -> Json {
  let source = @utf8.decode(data) catch { _ => return @json.null }
  @json.parse(source, reject_duplicate_keys=true) catch { _ => @json.null }
}

///|
let watch : Watch = {
  values: match parse(initial()) {
    Object(values) => values
    _ => abort("Invalid initial watch values")
  },
  assets: {},
  save: () => @json.null,
  version: 0L,
  timer: None,
  busy: false,
  pending: None,
  app: None,
  problem: None,${assets ? `
  bundle: @json.null,` : ''}
}

///|
pub fn value(key : String) -> Json {
  watch.values.get_or_default(key, @json.null)
}

///|
pub fn text(key : String) -> String {
  guard value(key) is String(s) else { return "" }
  s
}

///|
fn number(key : String) -> Double {
  guard value(key) is Number(n, ..) else { return 0.0 }
  n
}

///|
pub fn float(key : String) -> Float {
  Float::from_double(number(key))
}

///|
pub fn int(key : String) -> Int32 {
  number(key).to_int()
}

///|
pub fn uint(key : String) -> UInt32 {
  number(key).to_uint()
}

///|
pub fn resource(key : String) -> Json {
  match watch.values.get("asset:" + key) {
    Some(value) => value
    None => value("raw:" + key)
  }
}

///|
pub fn asset_bytes(key : String) -> Bytes {
  if watch.assets.get(key) is Some(bytes) {
    return bytes
  }
  let bytes = if value("raw:" + key) is String(text) {
    @utf8.encode(text)
  } else {
    guard value("asset:" + key) is String(encoded) else { return b"" }
    @base64.decode(encoded, ignore_whitespace=false) catch { _ => b"" }
  }
  watch.assets[key] = bytes
  bytes
}

${assets ? `///|
/// 声明的应用资源改由本轮数据提供。内容没变时不重新安装，按 @assets.revision 缓存的图片继续有效。
fn install_assets() -> Unit {
  let bundle = value(":assets")
  if bundle != watch.bundle {
    watch.bundle = bundle
    @assets.install(bundle, name => Some(asset_bytes(name)))
  }
}

` : ''}///|
pub fn checkpoint(save : () -> Json) -> Unit {
  watch.save = save
}

///|
pub fn restore() -> Json {
  guard parse(read_state()) is Object(snapshot) &&
    snapshot.get("session") is Some(String(session)) && session == SESSION &&
    snapshot.get("state") is Some(state) && consume_state() else { return @json.null }
  if snapshot.get("version") is Some(Number(v, ..)) {
    watch.version = watch.version.max(v.to_int64())
  }
  state
}

///|
fn accept(data : Bytes, app : @ui.App) -> Unit {
  guard parse(data) is Object(cmd) &&
    cmd.get("session") is Some(String(session)) && session == SESSION &&
    cmd.get("version") is Some(Number(n, ..)) &&
    n > 0.0 && n <= 9007199254740991.0 && n.to_int64().to_double() == n &&
    n.to_int64() > watch.version else { return }
  let save = cmd.get("save")
  let reset = cmd.get("reset")
  guard save is (None | Some(True | False)) &&
    reset is (None | Some(True | False)) &&
    !(save is Some(True) && reset is Some(True)) else { return }
  let version = n.to_int64()
  let state = if save is Some(True) {
    let snapshot : Json = {
      "session": Json::string(SESSION),
      "version": Json::number(n),
      "state": (watch.save)(),
    }
    @utf8.encode(snapshot.stringify())
  } else {
    if cmd.get("diagnostic") is Some(data) {
      let problem : Diagnostic = @json.from_json(data) catch { _ => return }
      show_error(problem)
    } else if !(reset is Some(True)) {
      guard cmd.get("values") is Some(Object(values)) else { return }
      if ${live ? 'install' : 'bind_render'}(values) is Some(error) {
        show_error({ title: "热重载失败", location: "", message: error, context: "" })
        watch.version = version
        watch.pending = Some({
          ack: @utf8.encode("\{SESSION}:\{version}:\{error}"),
          state: b"",
          reset: false,
        })
        return
      }
      watch.problem = None
      watch.values = values
      watch.assets.clear()${assets ? '\n      install_assets()' : ''}
      app.refresh_windows()
    }
    b""
  }
  watch.version = version
  watch.pending = Some({
    ack: @utf8.encode("\{SESSION}:\{version}"),
    state,
    reset: reset is Some(True),
  })
}

///|
fn on_read(job : @background.Job, app : @ui.App) -> Unit {
  let data = contents(job)
  if !data.is_empty() {
    accept(data, app)
  }
  guard watch.pending is Some(pending) else {
    watch.busy = false
    return
  }
  let write = write_job(pending.ack, pending.state, pending.reset)
  app.spawn_background(write, (job, _) => {
    // 写入快照后若仅确认文件被占用，下次只重写确认，不能重放保存回调。
    watch.pending = match written(job) {
      2 => None
      1 => Some({ ack: pending.ack, state: b"", reset: false })
      _ => Some(pending)
    }
    watch.busy = false
  }) |> ignore
}

///|
fn tick(app : @ui.App) -> Unit {
  watch.timer = Some(app.after(120.0, tick))
  if !watch.busy {
    watch.busy = true
    app.spawn_background(read_job(), on_read) |> ignore
  }
}

///|
pub fn attach(app : @ui.App) -> @ui.App {
  watch.app = Some(app)${assets ? '\n  install_assets()' : ''}
${live ? String.raw`  if install(watch.values) is Some(error) {
    show_error({ title: "组件初始化失败", location: "", message: error, context: "" })
  }` : ""}
  if watch.timer is Some(timer) {
    timer.cancel()
  }
  watch.timer = Some(app.after(120.0, tick))
  app
}
`;
}

// JS 只能看到序列化参数，实体、回调、窗口和平台对象一直由原生端持有。
function bridge(prefix) {
  return String.raw`///|
#borrow(runtime)
extern "C" fn limit(runtime : @quickjs.Runtime, milliseconds : Int32) -> Unit = "${prefix}_limit"

///|
priv struct Program {
  runtime : @quickjs.Runtime
  context : @quickjs.Context
  values : Map[String, Json]
}

///|
let active : Ref[Program?] = Ref(None)

///|
fn evaluate(context : @quickjs.Context, code : String) -> Result[Json, String] {
  let result = match context.eval_checked(code) {
    Err(error) => return Err(error.message())
    Ok(value) => value
  }
  defer result.destroy()
  let text = match context.try_to_string(result) {
    Err(error) => return Err(error.message())
    Ok(text) => text
  }
  let data = @json.parse(text) catch { _ => return Err("组件没有返回合法 JSON") }
  Ok(data)
}

///|
fn install(values : Map[String, Json]) -> String? {
  if values.get(":program") is Some(String(source)) {
    values.remove(":program")
    // 在独立上下文里完成注册和首轮计算，失败时保留当前所有函数和数据。
    let runtime = @quickjs.Runtime::new()
    runtime.set_memory_limit(33554432UL)
    runtime.set_max_stack_size(262144UL)
    runtime.set_can_block(false)
    let context = runtime.new_context()
    limit(runtime, 500)
    match evaluate(context, source) {
      Ok(Object(data)) => {
        if bind_render(values) is Some(err) {
          context.destroy()
          runtime.destroy()
          return Some(err)
        }
        if active.val is Some(old) {
          old.context.destroy()
          old.runtime.destroy()
        }
        active.val = Some({ runtime, context, values: data })
      }
      failure => {
        context.destroy()
        runtime.destroy()
        let detail = match failure { Err(msg) => msg; _ => "返回值必须为对象" }
        return Some("组件安装失败：\{detail}")
      }
    }
  }
  guard active.val is Some(program) else { return Some("组件初始化失败，请检查应用日志") }
  if bind_render(values) is Some(err) { return Some(err) }
  for key, value in program.values { values[key] = value }
  None
}

///|
fn execution_failed(key : String, message : String) -> Unit {
  let location = text(":source:" + key)
  println("[mb] \{location} 执行失败，\{message}")
  show_error({ title: "执行错误", location, message, context: "" })
}

///|
pub fn[T : @json.FromJson] invoke(key : String, args : Array[Json], state : T) -> T {
  guard active.val is Some(program) else { return state }
  let input = Json::string(Json::array(args).stringify()).stringify()
  let code = "globalThis.__moonbow[\{Json::string(key).stringify()}](\{input})"
  limit(program.runtime, 100)
  let result = match evaluate(program.context, code) {
    Ok(value) => value
    Err(err) => {
      execution_failed(key, err)
      return state
    }
  }
  @json.from_json(result) catch {
    _ => {
      execution_failed(key, "组件返回值与声明类型不匹配")
      state
    }
  }
}
`;
}

// 绑定包提供手动中断标志。主线程同步调用时由 QuickJS 的中断回调检查时限。
function interrupt(prefix) {
  return String.raw`
#include <time.h>
typedef struct JSRuntime JSRuntime;
typedef struct moonbit_quickjs_runtime WrappedRuntime;
extern JSRuntime *moonbit_quickjs_require_runtime(WrappedRuntime *);
extern void JS_SetInterruptHandler(JSRuntime *, int (*)(JSRuntime *, void *), void *);

static uint64_t now_ms(void) {
#ifdef _WIN32
  return GetTickCount64();
#else
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
#endif
}

static int expired(JSRuntime *runtime, void *deadline) {
  (void)runtime;
  return now_ms() >= *(uint64_t *)deadline;
}

MOONBIT_FFI_EXPORT void ${prefix}_limit(WrappedRuntime *runtime, int32_t ms) {
  // 同一应用只在 UI 线程串行执行组件，不向 JS 暴露可重入的宿主回调。
  static uint64_t deadline;
  deadline = now_ms() + ms;
  JS_SetInterruptHandler(moonbit_quickjs_require_runtime(runtime), expired, &deadline);
}
`;
}

function native(prefix, path, length, rows) {
  return String.raw`#ifndef _WIN32
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#else
#define _POSIX_C_SOURCE 200809L
#endif
#else
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <wchar.h>
#endif
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include "moonbit.h"

// Moonbow background/background.h. The app stub has no dependency include path.
extern void *gpui_bg_job_new(void (*run)(void *), void (*destroy)(void *), void *data);
extern void *gpui_bg_job_data(void *job);

static const unsigned char seed[][${blockSize + 1}] = {
  ${rows}
};

#ifdef _WIN32
typedef wchar_t PathChar;
#define remove_path _wremove
#else
typedef char PathChar;
#define remove_path remove
#endif

// Resolve HOME on the device, before any worker starts. The paths never change.
static PathChar *patch, *state, *ack, *temp;
static PathChar *device_path(const char *suffix) {
  const char *name = ${cString(Buffer.from(path))};
  const char *home = ${win32.isAbsolute(path) ? '""' : 'getenv("HOME")'};
  if (!home) return NULL;
  size_t size = strlen(home) + strlen(name) + strlen(suffix) + 2;
  char *full = malloc(size);
  if (!full) abort();
  snprintf(full, size, "%s%s%s%s", home, *home ? "/" : "", name, suffix);
#ifdef _WIN32
  int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, full, -1, NULL, 0);
  PathChar *wide = count ? malloc((size_t)count * sizeof(PathChar)) : NULL;
  if (wide) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, full, -1, wide, count);
  free(full);
  return wide;
#else
  return full;
#endif
}

MOONBIT_FFI_EXPORT moonbit_bytes_t ${prefix}_initial(void) {
  patch = device_path("");
  state = device_path(".state");
  ack = device_path(".ack");
  temp = device_path(".reply.tmp");
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(${length});
  for (size_t pos = 0; pos < ${length}; pos += ${blockSize}) {
    size_t left = ${length} - pos;
    memcpy(bytes + pos, seed[pos / ${blockSize}], left < ${blockSize} ? left : ${blockSize});
  }
  return bytes;
}

typedef struct {
  uint64_t device, file, seconds, nanos, size;
} Stamp;

typedef struct {
  uint8_t *data;
  int32_t len;
} Buffer;

// Inspect the open file, so an atomic rename between ticks cannot associate
// the old contents with the new file's timestamp or miss equal-sized updates.
#ifdef _WIN32
typedef HANDLE File;
#define close_file CloseHandle
static int open_file(const PathChar *name, File *file, Stamp *stamp) {
  *file = CreateFileW(name, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE |
      FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  if (*file == INVALID_HANDLE_VALUE) return 0;
  BY_HANDLE_FILE_INFORMATION info;
  if (!GetFileInformationByHandle(*file, &info)) {
    CloseHandle(*file);
    return 0;
  }
  stamp->device = info.dwVolumeSerialNumber;
  stamp->file = ((uint64_t)info.nFileIndexHigh << 32) | info.nFileIndexLow;
  stamp->seconds = info.ftLastWriteTime.dwHighDateTime;
  stamp->nanos = info.ftLastWriteTime.dwLowDateTime;
  stamp->size = ((uint64_t)info.nFileSizeHigh << 32) | info.nFileSizeLow;
  return 1;
}
#else
typedef int File;
#define close_file close
static int open_file(const PathChar *name, File *file, Stamp *stamp) {
  *file = open(name, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (*file < 0) return 0;
  struct stat info;
  if (fstat(*file, &info) != 0 || !S_ISREG(info.st_mode)) {
    close(*file);
    return 0;
  }
  stamp->device = info.st_dev;
  stamp->file = info.st_ino;
  stamp->seconds = info.st_mtime;
#ifdef __APPLE__
  stamp->nanos = info.st_mtimespec.tv_nsec;
#else
  stamp->nanos = info.st_mtim.tv_nsec;
#endif
  stamp->size = info.st_size;
  return 1;
}
#endif

static Buffer read_file(const PathChar *name, Stamp *previous) {
  Buffer result = {0};
  File file;
  Stamp stamp;
  if (!name || !open_file(name, &file, &stamp)) return result;
  if (stamp.size > 0 && stamp.size <= INT32_MAX &&
      (!previous || memcmp(previous, &stamp, sizeof(stamp)) != 0)) {
    uint8_t *data = malloc((size_t)stamp.size);
    size_t pos = 0;
    while (data && pos < stamp.size) {
#ifdef _WIN32
      DWORD n;
      if (!ReadFile(file, data + pos, (DWORD)(stamp.size - pos), &n, NULL) || !n) break;
#else
      ssize_t n = read(file, data + pos, (size_t)stamp.size - pos);
      if (n < 0 && errno == EINTR) continue;
      if (n <= 0) break;
#endif
      pos += n;
    }
    if (pos == stamp.size) {
      result.data = data;
      result.len = (int32_t)pos;
      if (previous) *previous = stamp;
    } else {
      free(data);
    }
  }
  close_file(file);
  return result;
}

static int replace_file(const PathChar *name, Buffer data) {
  if (!name || !temp) return 0;
#ifdef _WIN32
  FILE *file = _wfopen(temp, L"wb");
#else
  int fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (fd < 0) return 0;
  FILE *file = fdopen(fd, "wb");
  if (!file) close(fd);
#endif
  if (!file) return 0;
  int ok = fwrite(data.data, 1, data.len, file) == (size_t)data.len;
  if (fclose(file) != 0) ok = 0;
#ifdef _WIN32
  if (ok) ok = MoveFileExW(temp, name, MOVEFILE_REPLACE_EXISTING);
#else
  if (ok) ok = rename(temp, name) == 0;
#endif
  if (!ok) remove_path(temp);
  return ok;
}

// Only one job may be in flight. Workers never touch MoonBit objects.
typedef struct {
  Buffer data, receipt;
  int reset, written;
} WatchJob;

static void destroy_job(void *ptr) {
  WatchJob *job = ptr;
  free(job->data.data);
  free(job->receipt.data);
  free(job);
}

static void run_read(void *ptr) {
  static Stamp last;
  WatchJob *job = ptr;
  job->data = read_file(patch, &last);
}

static void run_write(void *ptr) {
  WatchJob *job = ptr;
  if (job->reset && (!state || (remove_path(state) != 0 && errno != ENOENT))) return;
  if (job->data.len && !replace_file(state, job->data)) return;
  job->written = replace_file(ack, job->receipt) ? 2 : 1;
}

static Buffer copy_bytes(moonbit_bytes_t bytes) {
  Buffer copy = { NULL, Moonbit_array_length(bytes) };
  if (copy.len) {
    copy.data = malloc(copy.len);
    if (!copy.data) abort();
    memcpy(copy.data, bytes, copy.len);
  }
  return copy;
}

static moonbit_bytes_t to_bytes(Buffer data) {
  if (!data.len) return moonbit_empty_int8_array;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(data.len);
  memcpy(bytes, data.data, data.len);
  return bytes;
}

extern int moonbow_bind_render(void *entry);

MOONBIT_FFI_EXPORT moonbit_bytes_t ${prefix}_load(moonbit_bytes_t key) {
  char suffix[37] = ".";
  const char *error = "Render 模块标识无效";
  if (Moonbit_array_length(key) != 32) goto failed;
  for (int i = 0; i < 32; ++i) {
    if (!key[i] || !strchr("0123456789abcdef", key[i])) goto failed;
    suffix[i + 1] = (char)key[i];
  }
  memcpy(suffix + 33, ".so", 4);
  PathChar *file = device_path(suffix);
  if (!file) goto failed;
#ifdef _WIN32
  HMODULE handle = LoadLibraryW(file);
  void *entry = handle ? (void *)GetProcAddress(handle, "moonbow_render") : NULL;
#else
  void *handle = dlopen(file, RTLD_NOW | RTLD_LOCAL);
  void *entry = handle ? dlsym(handle, "moonbow_render") : NULL;
  remove_path(file);
#endif
  free(file);
  if (entry && moonbow_bind_render(entry)) return moonbit_empty_int8_array;
  error = "Render 模块与当前进程不兼容";
#ifdef _WIN32
  if (handle) FreeLibrary(handle);
#else
  if (!handle) error = dlerror();
  else dlclose(handle);
#endif
failed:
  return to_bytes((Buffer){(uint8_t *)error, (int32_t)strlen(error)});
}

MOONBIT_FFI_EXPORT void *${prefix}_read(void) {
  WatchJob *job = calloc(1, sizeof(WatchJob));
  if (!job) abort();
  return gpui_bg_job_new(run_read, destroy_job, job);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t ${prefix}_contents(void *box) {
  WatchJob *job = gpui_bg_job_data(box);
  return to_bytes(job->data);
}

MOONBIT_FFI_EXPORT void *${prefix}_write(moonbit_bytes_t receipt,
    moonbit_bytes_t snapshot, int32_t reset) {
  WatchJob *job = calloc(1, sizeof(WatchJob));
  if (!job) abort();
  job->data = copy_bytes(snapshot);
  job->receipt = copy_bytes(receipt);
  job->reset = reset;
  return gpui_bg_job_new(run_write, destroy_job, job);
}

MOONBIT_FFI_EXPORT int32_t ${prefix}_written(void *box) {
  WatchJob *job = gpui_bg_job_data(box);
  return job->written;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t ${prefix}_state(void) {
  Buffer snapshot = read_file(state, NULL);
  moonbit_bytes_t bytes = to_bytes(snapshot);
  free(snapshot.data);
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t ${prefix}_consume(void) {
  return state && remove_path(state) == 0;
}
`;
}

module.exports = { runtime };
