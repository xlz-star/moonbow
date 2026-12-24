///|
/// 取完一个流：所有行，以及结束码。
fn drain(stream : @background.Stream) -> (Array[String], Int32) {
  let lines = []
  while true {
    match stream.wait_recv() {
      Message(bytes) => lines.push(@utf8.decode_lossy(bytes))
      Finished(code) => return (lines, code)
    }
  }
  abort("unreachable")
}

///|
#cfg(platform="windows")
fn is_windows() -> Bool {
  true
}

///|
#cfg(not(platform="windows"))
fn is_windows() -> Bool {
  false
}

///|
/// Windows 上没有 sh、cat、mktemp 这些，用系统自带的 PowerShell 跑一段脚本。
/// 关掉进度输出，免得它混进标准错误。
fn powershell(script : String) -> @process.Child raise @process.ProcessError {
  @process.spawn("powershell.exe", [
    "-NoProfile",
    "-NonInteractive",
    "-Command",
    "$ProgressPreference = 'SilentlyContinue'; \{script}",
  ])
}

///|
/// 不读标准输入的 PowerShell 脚本：先把标准输入关掉。
fn powershell_no_input(
  script : String,
) -> @process.Child raise @process.ProcessError {
  let child = powershell(script)
  child.close_stdin()
  child
}

///|
/// 加上单引号，作为 PowerShell 里的字符串字面量。
fn ps_quote(s : String) -> String {
  let escaped = s.replace_all(old="'", new="''")
  "'\{escaped}'"
}

///|
/// 把标准输入原样复制到标准输出，读到结尾后结束。
fn spawn_cat() -> @process.Child raise @process.ProcessError {
  if is_windows() {
    powershell(
      "[Console]::OpenStandardInput().CopyTo([Console]::OpenStandardOutput())",
    )
  } else {
    @process.spawn("cat", [])
  }
}

///|
/// 把标准输入原样复制到标准输出，读到结尾后再输出一行 done。
fn spawn_cat_then_done() -> @process.Child raise @process.ProcessError {
  if is_windows() {
    powershell(
      "[Console]::OpenStandardInput().CopyTo([Console]::OpenStandardOutput()); [Console]::Out.WriteLine('done')",
    )
  } else {
    @process.spawn("/bin/sh", ["-c", "cat; echo done"])
  }
}

///|
test "子进程：按行读标准输出和标准错误，最后一行没有换行也送出，结束码是退出码" {
  let child = if is_windows() {
    powershell_no_input(
      "[Console]::Out.Write('a' + [char]10 + 'b' + [char]13 + [char]10 + 'c'); [Console]::Error.Write('oops' + [char]10); exit 3",
    )
  } else {
    @process.spawn("/bin/sh", [
      "-c", "printf 'a\\nb\\r\\nc'; printf 'oops\\n' >&2; exit 3",
    ])
  }
  assert_eq(drain(child.stdout()), (["a", "b", "c"], 3))
  assert_eq(drain(child.stderr()), (["oops"], 3))
}

///|
test "子进程：写标准输入（UTF-8），关闭后子进程读到结尾正常退出" {
  let child = spawn_cat()
  child.write_line("你好 hello")
  match child.stdout().wait_recv() {
    Message(bytes) => assert_eq(@utf8.decode_lossy(bytes), "你好 hello")
    _ => fail("应该先收到一行")
  }
  child.close_stdin()
  assert_eq(drain(child.stdout()), ([], 0))
}

///|
test "子进程：在指定目录下运行" {
  if is_windows() {
    let dir = @env.get_env_var("SystemRoot").unwrap_or("C:\\Windows")
    let child = @process.spawn("cmd.exe", ["/c", "cd"], cwd=dir)
    let (lines, code) = drain(child.stdout())
    assert_eq(code, 0)
    // 盘符、目录名的大小写不一定和环境变量里的一致
    assert_eq(lines.map(line => line.to_lower()), [dir.to_lower()])
  } else {
    let child = @process.spawn("/bin/pwd", [], cwd="/usr")
    assert_eq(drain(child.stdout()), (["/usr"], 0))
  }
}

///|
/// 调用 `f`，它报 `ProcessError` 时返回 true。
fn raises_process_error(f : () -> Unit raise @process.ProcessError) -> Bool {
  try {
    f()
    false
  } catch {
    @process.ProcessError(_) => true
  }
}

///|
test "程序探测和启动使用同一个 PATH，拒绝无效名称和目录" {
  let shell = if is_windows() { "cmd" } else { "sh" }
  assert_true(@process.program_available(shell))
  assert_false(@process.program_available(shell + "\u{0}bad"))
  assert_false(@process.program_available("Moonbow-no-such-program"))
  assert_false(@process.program_available(@env.current_dir().unwrap()))
}

///|
test "Windows：无后缀启动含空格的 cmd，保留多个参数并拒绝百分号展开" {
  guard is_windows() else { return }
  let program = "\{@env.current_dir().unwrap()}\\gpui run \{@env.now()}"
  let script = program + ".cmd"
  @fs.write_string_to_file(script, "@echo off\r\necho %~1\r\necho %~2\r\n")
  defer (@fs.remove_file(script) catch { _ => () })
  assert_true(@process.program_available(program))
  let child = @process.spawn(program, ["one two", "three!"])
  child.close_stdin()
  assert_eq(drain(child.stdout()), (["one two", "three!"], 0))
  assert_true(
    raises_process_error(() => @process.spawn(program, ["%PATH%"]) |> ignore),
  )
}

///|
test "子进程：程序不存在、参数里有 NUL 时报错" {
  assert_true(
    raises_process_error(() => {
      @process.spawn("Moonbow-no-such-program", []) |> ignore
    }),
  )
  assert_true(
    raises_process_error(() => @process.spawn("echo", ["a\u{0}b"]) |> ignore),
  )
}

///|
test "子进程：kill 结束整个进程组，结束码是 128 + SIGTERM；之后写入报错" {
  // 外层再启动一个子进程：只结束外层的话里面那个还拿着输出管道，读不到结尾
  let child = if is_windows() {
    powershell(
      "& powershell.exe -NoProfile -NonInteractive -Command Start-Sleep -Seconds 30; 'late'",
    )
  } else {
    @process.spawn("/bin/sh", ["-c", "sleep 30; echo late"])
  }
  child.kill()
  assert_eq(drain(child.stdout()), ([], 143))
  assert_true(raises_process_error(() => child.write_line("x")))
}

///|
test "子进程：超长的一行完整送出" {
  let child = if is_windows() {
    powershell_no_input(
      "[Console]::Out.Write('x' * 200000); [Console]::Out.WriteLine()",
    )
  } else {
    @process.spawn("/bin/sh", [
      "-c", "head -c 200000 /dev/zero | tr '\\000' x; echo",
    ])
  }
  let (lines, code) = drain(child.stdout())
  assert_eq(code, 0)
  assert_eq(lines.length(), 1)
  assert_eq(lines[0].length(), 200000)
}

///|
test "子进程：对象被释放后关闭标准输入，排队的数据照样写完，子进程读到结尾退出，输出流照常读完" {
  let stdout = {
    let child = spawn_cat_then_done()
    child.stdout()
  }
  assert_eq(drain(stdout), (["done"], 0))
  let stdout = {
    let child = spawn_cat_then_done()
    child.write_line("最后一行")
    child.stdout()
  }
  assert_eq(drain(stdout), (["最后一行", "done"], 0))
}

///|
/// 子进程跑完要求退出码是 0。
fn expect_success(child : @process.Child) -> Unit raise {
  assert_eq(drain(child.stdout()).1, 0)
}

///|
test "子进程：写入不等子进程读，超过管道缓冲区也立即返回；按顺序写完后才关闭标准输入" {
  let dir = if is_windows() {
    let temp = @env.get_env_var("TEMP").unwrap_or("C:\\Windows\\Temp")
    let dir = "\{temp}\\Moonbow-process-test-\{@env.now()}"
    expect_success(
      powershell_no_input(
        "New-Item -ItemType Directory -Force -Path \{ps_quote(dir)} | Out-Null",
      ),
    )
    dir
  } else {
    drain(@process.spawn("mktemp", ["-d"]).stdout()).0[0]
  }
  let flag = if is_windows() { "\{dir}\\go" } else { "\{dir}/go" }
  // 子进程等标记文件出现后才开始读标准输入
  let child = if is_windows() {
    powershell(
      "while (-not (Test-Path -LiteralPath \{ps_quote(flag)})) { Start-Sleep -Milliseconds 10 }; $reader = [Console]::In; while ($null -ne ($line = $reader.ReadLine())) { [Console]::Out.WriteLine($line.Substring(0, 1)) }",
    )
  } else {
    @process.spawn("/bin/sh", [
      "-c", "while [ ! -e \"$1\" ]; do sleep 0.01; done; cut -c1", "sh", flag,
    ])
  }
  // 每行 40 万字节，远超 64 KB 的管道缓冲区；同步写的话这里会一直卡住
  for c in ["a", "b", "c"] {
    child.write_line(c.repeat(400000))
  }
  child.close_stdin()
  assert_true(raises_process_error(() => child.write_line("x")))
  if is_windows() {
    expect_success(
      powershell_no_input(
        "New-Item -ItemType File -Force -Path \{ps_quote(flag)} | Out-Null",
      ),
    )
  } else {
    expect_success(@process.spawn("touch", [flag]))
  }
  assert_eq(drain(child.stdout()), (["a", "b", "c"], 0))
  if is_windows() {
    expect_success(
      powershell_no_input(
        "Remove-Item -LiteralPath \{ps_quote(dir)} -Recurse -Force",
      ),
    )
  } else {
    expect_success(@process.spawn("rm", ["-r", dir]))
  }
}

///|
test "子进程：按帧读标准输出，帧里可以有换行，空帧也送出，不完整的帧丢掉" {
  // Windows 上没有能方便写任意字节的命令，分帧和平台无关，只在 POSIX 上跑
  guard !is_windows() else { return }
  let child = @process.spawn(
    "/bin/sh",
    [
      "-c", "printf '\\003\\000\\000\\000a\\nb\\000\\000\\000\\000\\001'; sleep 0.05; printf '\\000\\000\\000z\\011\\000\\000\\000half'",
    ],
    frames=true,
  )
  assert_eq(drain(child.stdout()), (["a\nb", "", "z"], 0))
}
