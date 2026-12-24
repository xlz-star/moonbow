// 子进程：启动外部程序，写它的标准输入，按行读它的标准输出和标准错误。
//
// 输出由 C 线程读取，标准输入由另一个 C 线程写（`process.c`），通过
// `@background.Stream` 和写队列与主线程交接，主线程不会因为等输出或者子进程
// 不读输入而卡住。mooncakes 上的子进程包要么同步阻塞读写，要么依赖
// `moonbitlang/async` 自己的事件循环，和窗口程序主线程上的 AppKit 事件循环没法
// 共存，所以自己写。macOS、Linux 用 `posix_spawnp`，Windows 用 `CreateProcessW`，
// 三个平台行为一致，差异写在各个函数的说明里。

///|
/// 子进程在 C 端的句柄。被释放时关闭子进程的标准输入（排队的数据照样写完），
/// 不结束子进程。
priv type RawChild

///|
#borrow(argv, cwd)
extern "C" fn proc_spawn(
  argv : Bytes,
  argc : Int32,
  cwd : Bytes,
  frames : Bool,
) -> RawChild = "gpui_proc_spawn"

///|
#borrow(child)
extern "C" fn proc_errno(child : RawChild) -> Int32 = "gpui_proc_errno"

///|
extern "C" fn proc_strerror(error : Int32) -> Bytes = "gpui_proc_strerror"

///|
#borrow(child)
extern "C" fn proc_stdout(child : RawChild) -> @background.Stream = "gpui_proc_stdout"

///|
#borrow(child)
extern "C" fn proc_stderr(child : RawChild) -> @background.Stream = "gpui_proc_stderr"

///|
#borrow(child)
extern "C" fn proc_start(child : RawChild) = "gpui_proc_start"

///|
#borrow(child)
extern "C" fn proc_pid(child : RawChild) -> Int32 = "gpui_proc_pid"

///|
#borrow(child, data)
extern "C" fn proc_write(child : RawChild, data : Bytes) -> Int32 = "gpui_proc_write"

///|
#borrow(child)
extern "C" fn proc_close_stdin(child : RawChild) = "gpui_proc_close_stdin"

///|
#borrow(child)
extern "C" fn proc_kill(child : RawChild, signal : Int32) = "gpui_proc_kill"

///|
/// 启动或写入子进程失败，带上说明。
#derive(Debug)
pub(all) suberror ProcessError {
  ProcessError(String)
}

///|
/// 正在运行（或已经退出）的子进程。
struct Child {
  raw : RawChild
  stdout : @background.Stream
  stderr : @background.Stream
}

///|
/// 把 `s` 编码成以 0 结尾的 UTF-8 写进 `out`。
fn write_c_string(out : Buffer, s : String) -> Unit raise ProcessError {
  if s.contains("\u{0}") {
    raise ProcessError("参数里不能有 NUL 字符：\{s}")
  }
  out.write_bytesview(@utf8.encode(s)[:])
  out.write_byte(0)
}

///|
/// 在 `path`（冒号分隔的目录）里找程序 `name`，返回完整路径；`name` 带斜杠时
/// 直接看它在不在。`exists` 判断一个路径在不在。
fn find_program(
  name : String,
  path : String,
  exists : (String) -> Bool,
) -> String? {
  if name.contains("/") {
    return if exists(name) { Some(name) } else { None }
  }
  for dir in path.split(":") {
    guard dir.length() > 0 else { continue }
    let candidate = "\{dir}/\{name}"
    if exists(candidate) {
      return Some(candidate)
    }
  }
  None
}

///|
#borrow(name)
extern "C" fn proc_candidate(name : Bytes) -> Int32 = "gpui_proc_candidate"

///|
/// 按当前进程的 PATH 查找程序，不启动进程。Windows 与 `spawn` 使用同一个解析器。
pub fn program_available(name : String) -> Bool {
  guard !name.is_empty() && !name.contains("\u{0}") else { return false }
  let probe = (path : String) => {
    proc_candidate(@utf8.encode("\{path}\u{0}")) != 0
  }
  if @host.WINDOWS {
    probe(name)
  } else {
    find_program(name, @env.get_env_var("PATH").unwrap_or(""), probe) is Some(_)
  }
}

///|
/// 启动 `program`，参数为 `args`，在 `cwd` 目录下运行（默认是当前目录），继承当前的
/// 环境变量。子进程自成一个进程组（Windows 上是作业对象）。
///
/// 程序名里不含路径分隔符时按 `PATH` 查找（不查当前目录）。Windows 上分隔符是 `\`
/// 和 `/`，盘符也算路径；名字没有扩展名时依次补 `.com`、`.exe`、`.bat`、`.cmd`。
/// Windows 上启动 `.bat`、`.cmd` 要经过 `cmd.exe`，参数里有 `"`、`%` 或换行时报错。
///
/// `frames` 为真时标准输出不按行切，而是按帧：每一帧前面是四个字节的小端长度，流里的一条
/// 消息就是一帧的内容，可以是任意字节。长度到 2 GiB 的帧无效，它和之后的输出都丢弃。标准错误
/// 始终按行。
pub fn spawn(
  program : String,
  args : Array[String],
  cwd? : String,
  frames~ : Bool = false,
) -> Child raise ProcessError {
  let argv = Buffer()
  write_c_string(argv, program)
  for arg in args {
    write_c_string(argv, arg)
  }
  let dir = Buffer()
  if cwd is Some(cwd) {
    write_c_string(dir, cwd)
  }
  let raw = proc_spawn(
    argv.to_bytes(),
    args.length() + 1,
    dir.to_bytes(),
    frames,
  )
  let error = proc_errno(raw)
  if error != 0 {
    raise ProcessError(
      "启动 \{program} 失败：\{@utf8.decode_lossy(proc_strerror(error))}",
    )
  }
  let child = { raw, stdout: proc_stdout(raw), stderr: proc_stderr(raw), }
  proc_start(raw)
  child
}

///|
/// 标准输出：每条消息是一行（不含行尾的 `\n`，`\r\n` 换行时也去掉 `\r`），最后
/// 一行没有换行符也会送出。子进程退出、两个输出都读完后结束，结束码是退出
/// 状态：正常退出时为退出码，被信号终止时为 128 + 信号编号。Windows 没有信号，
/// 结束码是进程的退出码，被 `kill` 结束时是 143（128 + SIGTERM）。
pub fn Child::stdout(self : Child) -> @background.Stream {
  self.stdout
}

///|
/// 标准错误，按行送出，结束方式同 `stdout`。
pub fn Child::stderr(self : Child) -> @background.Stream {
  self.stderr
}

///|
pub fn Child::pid(self : Child) -> Int32 {
  proc_pid(self.raw)
}

///|
/// 把 `data` 交给写线程写进标准输入，不等待写完；多次写入按调用顺序写。标准
/// 输入已经关闭、子进程已经退出，或者之前的写入失败了（比如子进程退出后管道
/// 断开，下一次写入时才知道）时报错。
pub fn Child::write(self : Child, data : Bytes) -> Unit raise ProcessError {
  let error = proc_write(self.raw, data)
  if error != 0 {
    raise ProcessError(
      "写入子进程失败：\{@utf8.decode_lossy(proc_strerror(error))}",
    )
  }
}

///|
/// 把 `line` 编码成 UTF-8、加上换行符写进标准输入。
pub fn Child::write_line(
  self : Child,
  line : String,
) -> Unit raise ProcessError {
  let out = Buffer()
  out.write_bytesview(@utf8.encode(line)[:])
  out.write_byte(b'\n')
  self.write(out.to_bytes())
}

///|
/// 关闭标准输入：已经交给 `write` 的数据写完后关闭，子进程读到结尾。
pub fn Child::close_stdin(self : Child) -> Unit {
  proc_close_stdin(self.raw)
}

///|
/// 向子进程所在的进程组发送 SIGTERM（连同它启动的子进程）。已经退出时什么
/// 也不做。Windows 上结束子进程所在的整个作业对象，退出码是 143。
pub fn Child::kill(self : Child) -> Unit {
  proc_kill(self.raw, sigterm)
}

///|
let sigterm : Int32 = 15
