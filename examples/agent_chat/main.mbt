///|
/// 和 agent 对话的聊天窗口：agent 以 ACP 模式作为子进程运行，每个线程可以挑一个
/// （omp、Claude Code、Codex、OpenCode，见 `chat/agents.mbt`）。
///
/// 用法：`moon run examples/agent_chat --target native -- [项目目录...] [--prompt 文字] [--agent 编号]`
/// 每个目录是侧栏里的一个项目，默认是当前目录（从访达打开时是主目录）；第一个
/// 项目里开第一个线程，给了 `--prompt` 时，会话建立后自动发出这条消息，给了
/// `--agent`（`omp`、`claude`、`codex`、`opencode`）时第一个线程用它，不给时用
/// 上次选的。
fn main {
  if @host.MACOS {
    import_login_path()
  }
  let app = @ui.App::new()
  if app.text_system().load_system_fonts() == 0 {
    println("Moonbow: 没有找到系统字体，文字不会显示")
  }
  @chat.bind_keys(app)
  let here = match @env.current_dir() {
    // 从访达、Dock 打开时工作目录是根目录
    Some("/") | None => @env.get_env_var("HOME").unwrap_or("/")
    Some(dir) => dir
  }
  let dirs = []
  let mut prompt : String? = None
  let mut agent : String? = None
  let args = @env.args()
  let mut i = 1
  while i < args.length() {
    if args[i] == "--prompt" && i + 1 < args.length() {
      prompt = Some(args[i + 1])
      i += 2
      continue
    }
    if args[i] == "--agent" && i + 1 < args.length() {
      agent = Some(args[i + 1])
      i += 2
      continue
    }
    // ACP 要求工作目录是绝对路径
    dirs.push(@host.absolute_path(here, args[i]))
    i += 1
  }
  if dirs.is_empty() {
    dirs.push(here)
  }
  let options = @platform.WindowOptions::new(
    title="Agent Chat",
    width=1200.0,
    height=780.0,
    background=@chat.background,
  )
  @platform.run(app, options, (window, app) => {
    window.set_root(
      app.new_entity(cx => {
        @chat.Workspace::new(
          cx,
          ["omp", "--mode", "acp"],
          dirs,
          prompt?,
          agent?,
        )
      }),
    )
  })
}

///|
/// 取登录 shell 的 PATH 的脚本：交互式登录 shell（`-il`，读 `.zprofile` 和
/// `.zshrc`，bun 之类的安装器把 PATH 写在后者）打印 PATH，用标记夹住，免得
/// shell 的启动输出混进来；5 秒还没结束就结束它。
let login_path_script : String =
  #|"$SHELL" -ilc 'printf "\n__AGENT_CHAT_PATH__%s__END__\n" "$PATH"' < /dev/null 2>/dev/null & pid=$!
  #|( sleep 5; kill $pid ) >/dev/null 2>&1 & timer=$!
  #|wait $pid
  #|kill $timer 2>/dev/null

///|
/// 从访达或 Dock 打开时（没有 `TERM`），进程拿到的 PATH 只有系统目录，找不到
/// 装在 `~/.bun/bin`、Homebrew 里的 agent：换成登录 shell 的 PATH。取不到时保持
/// 原样。
fn import_login_path() -> Unit {
  guard @env.get_env_var("TERM") is None else { return }
  if @env.get_env_var("SHELL") is None {
    @env.set_env_var("SHELL", "/bin/zsh")
  }
  let child = @process.spawn("/bin/sh", ["-c", login_path_script]) catch {
    _ => return
  }
  child.close_stdin()
  let stream = child.stdout()
  while true {
    match stream.wait_recv() {
      Message(bytes) => {
        let line = @utf8.decode_lossy(bytes)
        if line.has_prefix("__AGENT_CHAT_PATH__") && line.has_suffix("__END__") {
          let path = line
            .clamped_view(
              start="__AGENT_CHAT_PATH__".length(),
              end=line.length() - "__END__".length(),
            )
            .to_owned()
          if !path.is_empty() {
            @env.set_env_var("PATH", path)
          }
        }
      }
      Finished(_) => return
    }
  }
}
