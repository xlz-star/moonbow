// 和一个 ACP（Agent Client Protocol）agent 对话：agent 作为子进程运行，双方通过
// 它的标准输入输出收发 JSON-RPC 2.0，一行一条消息。
//
// 这一版只用到协议的一小部分：initialize、session/new、session/fork、
// session/prompt、session/cancel，agent 发来的 session/update 和
// session/request_permission。
// 不提供读写文件和终端的能力（initialize 里声明为 false），agent 用自己的工具。

///|
pub let send_action : @ui.Action = @ui.action("chat::send")

///|
/// 回复中把输入框里的文字作为插话发出，不在回复时同发送。
let steer_action : @ui.Action = @ui.action("chat::steer")

///|
/// 编辑旧消息时按 Esc 取消编辑。
let edit_cancel : @ui.Action = @ui.action("chat::edit_cancel")

///|
/// 聊天窗口的按键：输入框里按回车发送（Shift+回车换行由输入框处理），回复中
/// 按回车排队、Cmd+回车插话；菜单打开时上下键、回车、Tab、Esc 给菜单；改动页
/// 里批注框和提交信息框的按键见 `git_bindings`。
pub fn bind_keys(app : @ui.App) -> Unit {
  app.bind_keys(
    [
      @ui.KeyBinding::new("enter", send_action, context="Chat"),
      @ui.KeyBinding::new(
        "\{command_modifier}-enter",
        steer_action,
        context="Chat",
      ),
      @ui.KeyBinding::new("escape", edit_cancel, context="ChatEdit"),
      ..menu_bindings(),
      ..git_bindings(),
    ],
  )
}

///|
/// 输入框卡片里的输入框：没有自己的边框和底色。
fn bare_input_style() -> @ui.TextInputStyle {
  {
    padding_x: 2.0,
    padding_y: 4.0,
    corner_radius: 0.0,
    border_width: 0.0,
    border_color: @scene.transparent,
    focus_border_color: @scene.transparent,
    background: @scene.transparent,
    text_color: Some(text_primary),
    placeholder_color: text_subtle,
    selection_color: selection,
    caret_color: accent,
  }
}

///|
priv enum Phase {
  /// 正在建 worktree，建好后再启动 agent
  Preparing
  /// 子进程已启动，正在初始化、建立会话
  Starting
  /// 会话已建立，可以发消息
  Ready
  /// 正在等 agent 回复
  Prompting
  /// 子进程退出，带上退出状态
  Exited(Int32)
  /// agent 没在运行（恢复的线程还没用到，或者空闲退出了），会话还在：用的时候
  /// 再启动并恢复
  Idle
  /// 启动或通信失败（原因记在聊天记录里）
  Failed
}

///|
/// 发出去、还没收到回复的请求。
priv enum Pending {
  Initialize
  NewSession
  LoadSession
  ResumeSession
  /// 从另一个会话分叉出新会话（`session/fork`，分叉的线程和旁聊用）
  ForkSession
  /// 第几轮的提示（插话后，被顶掉的那一轮的回复要忽略）
  Prompt(Int32)
  /// 改设置项：编号、改之前的值、失败时是否不提示（沿用上次的选择时）
  SetConfig(String, String, Bool)
}

///|
/// `session/load` 回放来的消息怎么处理。
priv enum Replay {
  /// 没在回放
  Live
  /// 并进聊天记录（恢复的线程，聊天记录是空的）
  Apply
  /// 丢掉（agent 空闲退出过，聊天记录还在）
  Skip
}

///|
priv struct PermissionOption {
  id : String
  name : String
  /// `allow_once`、`allow_always`、`reject_once`、`reject_always`
  kind : String
}

///|
/// agent 发来、等用户选择的权限请求。
priv struct Permission {
  /// 请求的编号，回复时原样带回
  id : Json
  title : String
  options : Array[PermissionOption]
  /// 工具调用的类别和涉及的文件，切换权限档位后据此重新判断
  meta : ToolMeta
}

///|
/// 线程发给工作区的事件。
priv enum ChatEvent {
  /// 要在右面板看改动（点了改动卡）
  OpenChanges
  /// 要在右面板的“文件”页看这个文件（绝对路径），带行号时跳到那一行（点了
  /// 回答里的文件名）
  OpenFile(String, Int32?)
  /// 要存盘的状态变了（会话、轮次、快照），见 `persist.mbt`
  Changed
  /// 要从最新的回复分叉出新线程（点了“分叉”或输入了 `/fork`）
  Fork
  /// 要开旁聊（`/side`、`/btw`），带着第一个问题；问题为空时开一个空的
  Side(String)
}

///|
/// 聊天视图：和一个 agent 子进程的会话、聊天记录和输入框。
struct Chat {
  /// 线程编号，分支名、临时 index 的文件名里用
  thread_id : String
  /// 用的 agent：存盘和恢复时按它的编号找回，没登录时按它给出提示
  agent_spec : AgentSpec
  /// agent 的程序和参数（`agent_spec.command`），不认识的 agent 时为空
  command : Array[String]
  mut child : @process.Child?
  /// 会话的工作目录；开在 worktree 里时建好后才定
  mut cwd : String
  /// agent 的名字（加上 initialize 的回复里带的版本）
  mut agent : String
  mut phase : Phase
  mut session : String?
  mut next_id : Int32
  pending : Map[Int32, Pending]
  mut transcript : Transcript
  mut permission : Permission?
  /// 会话建立后自动发出的第一条消息
  mut queued : Outgoing?
  /// agent 在重试连接模型时的说明（Codex 的“Reconnecting... 2/5”），回复里有
  /// 新内容或者这一轮结束时清掉
  mut retrying : String?
  /// agent 报告了系统错误（Codex），这一轮结束时提示
  mut system_error : Bool
  /// 启动慢了：状态里提示可能在下载适配器
  mut slow_start : Bool
  /// agent 标准错误的最后几行，退出时显示
  stderr_tail : Array[String]
  input : @ui.Entity[@ui.TextInput]
  /// 对话区的虚拟列表：第 0 项是第一轮之前的记录，之后每轮一项；滚到最后时
  /// 跟着新内容走
  list : @ui.ListState
  /// agent 回复解析成的 Markdown，按聊天记录里的下标；回复只会在末尾追加
  markdowns : Map[Int32, @markdown.Markdown]
  /// 回答里的行内代码是不是工作目录里的文件：按绝对路径记下查过的结果，每轮
  /// 结束时清掉（agent 可能新建、删除了文件），见 `Chat::file_ref`
  file_refs : Map[String, Bool]
  /// agent 给的设置项（模式、模型、思考强度等）
  mut config : Array[ConfigOption]
  /// agent 的斜杠命令
  mut commands : Array[AgentCommand]
  /// 新线程沿用的选择，窗口里的线程共用
  prefs : Preferences
  mut permission_mode : PermissionMode
  /// 工具调用的类别和涉及的文件，按工具调用编号
  tools : Map[String, ToolMeta]
  // ---- 输入框 ----
  /// 打开的胶囊菜单
  mut popover : Popover?
  /// 打开的补全菜单（`/`、`$`、`@`）
  mut completion : Completion?
  /// Esc 关掉补全菜单时输入框里的文字，文字不变就不再自动打开
  mut dismissed : String?
  /// 菜单里高亮的一项
  mut menu_index : Int32
  menu_scroll : @ui.ScrollHandle
  /// 模型菜单的搜索框
  model_search : @ui.Entity[@ui.TextInput]
  mut model_query : String
  /// 工作区的文件列表，`@` 引用用
  files : FileIndex
  /// 回复中再发的消息，这一轮结束后依次发出
  queue : Array[Outgoing]
  /// 输入框上面的附件，随下一条消息发出
  attachments : Array[Attachment]
  /// agent 收图片（`promptCapabilities.image`）
  mut can_image : Bool
  /// 停止回复后排队的消息暂停，等用户手动发或者再发一条新消息
  mut queue_paused : Bool
  // ---- 聊天记录 ----
  /// 当前时间（毫秒），记下每轮的开始和结束
  clock : () -> Double
  /// 展开了工作过程的轮次
  expanded : Map[Int32, Bool]
  /// 展开了详情的工具调用，和输出显示全部的工具调用（按工具调用编号）
  tool_open : Map[String, Bool]
  tool_full_output : Map[String, Bool]
  /// 刚复制的回复（下标）和复制的时间
  mut copied : (Int32, Double)?
  /// 最后一轮怎么结束的（`stopReason`：`end_turn`、`cancelled` 等），还在回复
  /// 或者没有回复时是 `None`
  mut last_stop : String?
  // ---- 编辑旧消息、回退 ----
  /// 正在编辑的轮次（输入框里是它的消息）
  mut editing : Int32?
  /// 回退掉的轮次，见 `apply_rewinds`
  hidden_turns : Map[Int32, Bool]
  /// 回退后重发的轮次撤销了哪些文件（`git diff --name-status` 的行）；没撤销
  /// 文件时是 `None`。只在这次运行里有，重启后不显示文件数
  rewound_files : Map[Int32, Array[String]?]
  // ---- git ----
  mut repo : Repo
  /// 排队的 git 任务，一次执行一个
  git_jobs : Array[(Chat, @ui.Context[Chat]) -> Unit]
  mut git_busy : Bool
  /// 每轮的快照和改动，和 `transcript.turns()` 一一对应
  turn_git : Array[TurnGit]
  /// 等发出前快照的那条提示（`session/prompt` 的参数）
  mut sending : Json?
  /// 右面板“改动”页的状态
  diff : DiffView
  events : @ui.EventEmitter[ChatEvent]
  // ---- 会话的生命周期 ----
  /// 显示在窗口里（工作区的当前线程）；不显示的线程空闲久了 agent 退出
  mut foreground : Bool
  /// 不显示的线程空闲多久（毫秒）后 agent 退出
  idle_timeout : Double
  mut idle_timer : @ui.Timer?
  /// agent 支持 `session/load`、`session/resume`（initialize 的回复里带）
  mut can_load : Bool
  mut can_resume : Bool
  mut replay : Replay
  /// 从 state.json 恢复、还没回放的线程：标题和每轮的用时、快照
  mut saved_title : String?
  mut saved_turns : Array[SavedTurn]
  /// agent 支持 `session/fork`（initialize 的回复里带）
  mut can_fork : Bool
  /// 分叉出来的线程第一次启动时要分叉的父会话编号；分叉成功后清掉
  mut fork_from : String?
  /// 分叉出来的线程沿用父线程当时的设置项（编号 → 值），不用窗口共用的选择
  mut inherited : Map[String, String]?
  /// 是旁聊时：从哪个线程分出来的，见 `fork.mbt`
  mut side : SideInfo?
}

///|
/// 启动 agent（`spec` 是要用的 agent），在 `cwd`（项目目录，绝对路径）下建立
/// 会话；`worktree` 为真时先在新 worktree 里建好工作目录。给了 `prompt` 时，
/// 会话建立后自动发出它。设置项和权限档位沿用 `prefs` 里的选择。不显示的线程
/// 空闲 `idle_timeout` 毫秒后 agent 退出。
fn Chat::new(
  cx : @ui.Context[Chat],
  spec : AgentSpec,
  cwd : String,
  prefs : Preferences,
  prompt? : String,
  worktree~ : Bool = false,
  idle_timeout~ : Double,
) -> Chat {
  let chat = Chat::create(
    cx,
    spec,
    cwd,
    prefs,
    thread_id=new_thread_id(),
    phase=if worktree { Preparing } else { Starting },
    prompt~,
    idle_timeout~,
  )
  if worktree {
    chat.create_worktree(cwd, cx)
  } else {
    chat.start_agent(cx)
    chat.detect_repo(cx)
  }
  chat
}

///|
/// 恢复存下的线程：先不启动 agent，第一次显示或者发消息时再启动并回放会话。
fn Chat::restore(
  cx : @ui.Context[Chat],
  spec : AgentSpec,
  saved : SavedThread,
  prefs : Preferences,
  idle_timeout~ : Double,
) -> Chat {
  let chat = Chat::create(
    cx,
    spec,
    saved.cwd,
    prefs,
    thread_id=saved.id,
    phase=Idle,
    prompt=None,
    idle_timeout~,
  )
  chat.foreground = false
  chat.session = Some(saved.session)
  chat.saved_title = Some(saved.title)
  chat.saved_turns = saved.turns
  // 旁聊的主线程标题回放前还不知道，由工作区补上（见 `Workspace::new`）
  chat.side = saved.side.map(side => {
    parent: side.0,
    skip: side.1,
    parent_title: "",
  })
  if saved.worktree is Some((root, branch, base)) {
    chat.repo = Repo({
      root,
      index: "\{data_dir()}/indexes/\{saved.id}",
      worktree: Some({ branch, base, }),
    })
  }
  chat
}

///|
/// 线程的初始状态，不启动 agent。
fn Chat::create(
  cx : @ui.Context[Chat],
  spec : AgentSpec,
  cwd : String,
  prefs : Preferences,
  thread_id~ : String,
  phase~ : Phase,
  prompt~ : String?,
  idle_timeout~ : Double,
) -> Chat {
  let chat = {
    thread_id,
    agent_spec: spec,
    command: spec.command,
    child: None,
    cwd,
    agent: spec.name,
    phase,
    session: None,
    next_id: 0,
    pending: Map([]),
    transcript: Transcript::new(),
    permission: None,
    queued: prompt.map(text => { text, attachments: [], }),
    retrying: None,
    system_error: false,
    slow_start: false,
    stderr_tail: [],
    input: cx.new_entity(cx => {
      @ui.TextInput::new(
        cx,
        placeholder="给 agent 发消息：/ 命令，@ 引用文件，Shift+回车换行",
        style=bare_input_style(),
        multiline=true,
        max_lines=10,
      )
    }),
    list: @ui.ListState::new(1, alignment=Bottom),
    markdowns: Map([]),
    file_refs: Map([]),
    config: [],
    commands: [],
    prefs,
    permission_mode: prefs.permission,
    tools: Map([]),
    popover: None,
    completion: None,
    dismissed: None,
    menu_index: 0,
    menu_scroll: @ui.ScrollHandle::new(),
    model_search: cx.new_entity(cx => {
      @ui.TextInput::new(
        cx,
        placeholder="搜索模型",
        style=bare_input_style(),
      )
    }),
    model_query: "",
    files: FileIndex::new(),
    queue: [],
    attachments: [],
    can_image: false,
    queue_paused: false,
    clock: {
      let app = cx.app()
      () => app.now()
    },
    expanded: Map([]),
    tool_open: Map([]),
    tool_full_output: Map([]),
    copied: None,
    last_stop: None,
    editing: None,
    hidden_turns: Map([]),
    rewound_files: Map([]),
    repo: Checking,
    git_jobs: [],
    git_busy: false,
    turn_git: [],
    sending: None,
    diff: DiffView::new(),
    events: @ui.EventEmitter::new(),
    foreground: true,
    idle_timeout,
    idle_timer: None,
    can_load: false,
    can_resume: false,
    replay: Live,
    saved_title: None,
    saved_turns: [],
    can_fork: false,
    fork_from: None,
    inherited: None,
    side: None,
  }
  // 输入框的文字和光标变了就看要不要补全；模型搜索框变了就重新筛
  cx.observe(chat.input, (this, _, cx) => this.update_completion(cx)) |> ignore
  cx.observe(chat.model_search, (this, _, cx) => this.update_model_query(cx))
  |> ignore
  chat.model_search.update(cx.app(), (search, cx) => {
    search.set_key_context("ChatMenu", cx)
  })
  chat
}

///|
/// 在 `cwd` 里启动 agent 子进程，开始初始化。
fn Chat::start_agent(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.agent_spec.available() else {
    self.fail(self.agent_spec.unavailable())
    return
  }
  let command = self.command
  let child = @process.spawn(command[0], command[1:].to_owned(), cwd=self.cwd) catch {
    @process.ProcessError(message) => {
      self.fail(message)
      return
    }
  }
  self.child = Some(child)
  // 空闲退出后旧进程的输出和退出不再处理（线程这时可能已经另起了 agent）
  let current = (this : Chat) => {
    this.child is Some(c) && physical_equal(c, child)
  }
  cx.listen(
    child.stdout(),
    (this, bytes, cx) => {
      if current(this) {
        this.on_line(@utf8.decode_lossy(bytes), cx)
      }
    },
    on_finished=(this, code, cx) => if current(this) { this.on_exit(code, cx) },
  )
  cx.listen(child.stderr(), (this, bytes, _) => {
    guard current(this) else { return }
    this.stderr_tail.push(@utf8.decode_lossy(bytes))
    if this.stderr_tail.length() > 20 {
      this.stderr_tail.remove(0) |> ignore
    }
  })
  self.request(Initialize, "initialize", {
    "protocolVersion": 1,
    "clientCapabilities": {
      "fs": { "readTextFile": false, "writeTextFile": false },
      "terminal": false,
    },
    "clientInfo": { "name": "Moonbow agent_chat", "version": "0.1.0" },
  })
  // 经 npx 启动的适配器第一次要下载；一直没有结果时说明一下，免得像卡死了
  self.slow_start = false
  cx.after(startup_hint_delay, (this, cx) => {
    if current(this) && this.phase is Starting {
      this.slow_start = true
      cx.notify()
    }
  })
  |> ignore
  cx.after(startup_timeout, (this, cx) => {
    if current(this) && this.phase is Starting {
      this.transcript.push(
        Notice,
        this.agent_spec.startup_stalled(startup_timeout),
      )
      cx.notify()
    }
  })
  |> ignore
}

// ---- 会话的生命周期 ----

///|
/// 工作区换了当前线程：显示的线程要用 agent（`Idle` 时启动并恢复会话），不显示
/// 的空闲久了让 agent 退出。
fn Chat::set_foreground(
  self : Chat,
  foreground : Bool,
  cx : @ui.Context[Chat],
) -> Unit {
  self.foreground = foreground
  if foreground {
    self.wake(cx)
  }
  self.schedule_idle(cx)
}

///|
/// `Idle` 时启动 agent，连上后恢复会话（见 `open_session`）。
fn Chat::wake(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.phase is Idle else { return }
  if !@fs.path_exists(self.cwd) {
    self.fail("工作目录不存在：\{self.cwd}")
    cx.notify()
    return
  }
  self.phase = Starting
  self.start_agent(cx)
  if self.repo is Checking {
    self.detect_repo(cx)
  }
  cx.notify()
}

///|
/// 初始化完成后建立会话。有会话编号时恢复它：恢复的线程聊天记录还是空的，用
/// `session/load` 回放；聊天记录还在（agent 空闲退出过）时用不回放的
/// `session/resume`，不支持时用 `session/load` 但丢掉回放的消息。都不支持时
/// 开新会话。
fn Chat::open_session(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let cwd = Json::string(self.cwd)
  guard self.session is Some(session) else {
    // 分叉出来的线程第一次启动：从父会话分叉，不开新会话；失败时说明原因，
    // 不退回新会话（那样 agent 不带父线程的上下文，用户却不知道）
    if self.fork_from is Some(parent) {
      if self.can_fork {
        self.request(ForkSession, "session/fork", {
          "sessionId": Json::string(parent),
          "cwd": cwd,
          "mcpServers": [],
        })
      } else {
        self.fail("分叉失败：agent 不支持 session/fork")
      }
      return
    }
    self.request(NewSession, "session/new", { "cwd": cwd, "mcpServers": [] })
    return
  }
  let params : Json = {
    "sessionId": Json::string(session),
    "cwd": cwd,
    "mcpServers": [],
  }
  let restoring = self.transcript.turns().is_empty() &&
    !self.saved_turns.is_empty()
  if restoring && self.can_load {
    self.replay = Apply
    self.request(LoadSession, "session/load", params)
  } else if self.can_resume {
    self.request(ResumeSession, "session/resume", params)
  } else if self.can_load {
    self.replay = Skip
    self.request(LoadSession, "session/load", params)
  } else {
    self.forget_session("agent 不支持恢复会话", cx)
  }
}

///|
/// 恢复不了原来的会话：说明原因，开新会话。
fn Chat::forget_session(
  self : Chat,
  reason : String,
  cx : @ui.Context[Chat],
) -> Unit {
  if self.replay is Apply {
    self.finish_replay(cx)
  }
  self.replay = Live
  self.saved_turns = []
  self.session = None
  self.transcript.push(
    Notice,
    "\{reason}，已开新会话：agent 不记得之前的对话",
  )
  self.request(NewSession, "session/new", {
    "cwd": Json::string(self.cwd),
    "mcpServers": [],
  })
}

///|
/// 回放结束：按存下的每轮用时结束回放出来的轮次，对上每轮的快照，算出改动。
fn Chat::finish_replay(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.replay = Live
  let saved = self.saved_turns
  self.saved_turns = []
  // 旁聊：回放出来的前几轮是主线程的，藏起来；存下的用时只有旁聊自己的轮次
  if self.side is Some(side) {
    self.hide_parent_turns(side.skip)
  }
  self.transcript.finish_replay(saved.map(turn => turn.duration))
  self.turn_git.clear()
  for t in 0..<self.transcript.turns().length() {
    let git = TurnGit::new()
    if t < saved.length() {
      git.before = saved[t].before
      git.after = saved[t].after
    }
    self.turn_git.push(git)
  }
  // 最近的轮次先算
  for t = self.turn_git.length() - 1; t >= 0; t = t - 1 {
    let git = self.turn_git[t]
    match (git.before, git.after) {
      (Some(before), Some(after)) => self.diff_snapshots(t, before, after, cx)
      // 回复结束前退出了，没有结束后的快照
      (Some(_), None) => git.failed = true
      _ => ()
    }
  }
  self.apply_rewinds()
}

///|
/// 能不能让 agent 退出：不显示、空闲（没在回复，没有等审批和排队的消息），而且
/// 之后能恢复会话。
fn Chat::idle(self : Chat) -> Bool {
  !self.foreground &&
  self.phase is Ready &&
  self.permission is None &&
  self.queue.is_empty() &&
  self.queued is None &&
  self.session is Some(_) &&
  (self.can_resume || self.can_load)
}

///|
/// 重新计时：空闲 `idle_timeout` 后让 agent 退出。
fn Chat::schedule_idle(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  if self.idle_timer is Some(timer) {
    timer.cancel()
    self.idle_timer = None
  }
  guard self.idle() else { return }
  self.idle_timer = Some(
    cx.after(self.idle_timeout, (this, cx) => {
      this.idle_timer = None
      if this.idle() {
        this.retire(cx)
      }
    }),
  )
}

///|
/// 让空闲的 agent 退出：关掉它的标准输入（agent 读到结尾自己退出），过 5 秒
/// 还没退出就结束它。线程马上回到 `Idle`，旧进程之后的输出和退出不再处理；
/// 再用时另起 agent 恢复会话。
fn Chat::retire(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.child is Some(child) else { return }
  self.child = None
  self.phase = Idle
  self.pending.clear()
  self.stderr_tail.clear()
  child.close_stdin()
  // 已经退出时 `kill` 什么也不做
  cx.app().after(5000.0, _ => child.kill()) |> ignore
  cx.notify()
}

///|
pub fn Chat::transcript(self : Chat) -> Transcript {
  self.transcript
}

// ---- 收发 ----

///|
fn Chat::write_message(self : Chat, message : Json) -> Unit {
  guard self.child is Some(child) else { return }
  child.write_line(message.stringify()) catch {
    @process.ProcessError(error) => self.fail("写入 agent 失败：\{error}")
  }
}

///|
fn Chat::request(
  self : Chat,
  kind : Pending,
  name : String,
  params : Json,
) -> Unit {
  let id = self.next_id
  self.next_id += 1
  self.pending.set(id, kind)
  self.write_message({
    "jsonrpc": "2.0",
    "id": Json::number(id.to_double()),
    "method": Json::string(name),
    "params": params,
  })
}

///|
fn Chat::respond(self : Chat, id : Json, result : Json) -> Unit {
  self.write_message({ "jsonrpc": "2.0", "id": id, "result": result })
}

///|
fn Chat::fail(self : Chat, message : String) -> Unit {
  self.phase = Failed
  self.sending = None
  self.transcript.finish_turn((self.clock)())
  self.transcript.push(Notice, message)
}

///|
/// agent 标准输出的一行：一条 JSON-RPC 消息。
fn Chat::on_line(self : Chat, line : String, cx : @ui.Context[Chat]) -> Unit {
  let message = @json.parse(line) catch {
    _ => {
      self.transcript.push(
        Notice,
        "agent 输出了无法解析的一行：\{line}",
      )
      cx.notify()
      return
    }
  }
  let params = field(message, "params").unwrap_or(Json::null())
  match (get_string(message, "method"), field(message, "id")) {
    (Some(name), Some(id)) => self.on_request(id, name, params, cx)
    (Some("session/update"), None) =>
      if field(params, "update") is Some(update) {
        self.on_update(update, cx)
      }
    (None, Some(id)) => self.on_response(id, message, cx)
    _ => ()
  }
  cx.notify()
}

///|
/// `session/update` 通知：设置项和命令列表自己记下，其余并进聊天记录。
fn Chat::on_update(self : Chat, update : Json, cx : @ui.Context[Chat]) -> Unit {
  match get_string(update, "sessionUpdate") {
    Some("config_option_update") => self.config = parse_config_options(update)
    Some("current_mode_update") => apply_mode_update(self.config, update)
    Some("available_commands_update") => self.commands = parse_commands(update)
    _ if self.replay is Skip => ()
    Some("session_info_update") => self.on_session_info(update)
    Some("tool_call") | Some("tool_call_update") => {
      if get_string(update, "toolCallId") is Some(id) {
        self.tool_meta(id).merge(update)
      }
      // 工具调用做完了，文件可能变了：面板正看着实时的改动时重新取
      if self.replay is Live &&
        get_string(update, "status") == Some("completed") {
        self.refresh_diff(cx)
      }
    }
    _ => ()
  }
  // 回复里有了新内容：不用再显示重试的说明
  if self.retrying is Some(_) &&
    get_string(update, "sessionUpdate")
    is (Some("agent_message_chunk")
    | Some("agent_thought_chunk")
    | Some("tool_call")
    | Some("tool_call_update")) {
    self.retrying = None
  }
  match self.replay {
    Live => self.transcript.apply(update)
    Apply => self.transcript.replay(update)
    Skip => ()
  }
}

///|
fn Chat::tool_meta(self : Chat, id : String) -> ToolMeta {
  match self.tools.get(id) {
    Some(meta) => meta
    None => {
      let meta = ToolMeta::new()
      self.tools.set(id, meta)
      meta
    }
  }
}

///|
fn Chat::on_response(
  self : Chat,
  id : Json,
  message : Json,
  cx : @ui.Context[Chat],
) -> Unit {
  guard id is Number(number, ..) &&
    self.pending.get(number.to_int()) is Some(kind) else {
    return
  }
  self.pending.remove(number.to_int())
  if field(message, "error") is Some(error) {
    let reason = get_string(error, "message").unwrap_or(error.stringify())
    // 没登录：告诉用户在终端里登录，而不只是一句英文
    let auth = is_auth_error(get_number(error, "code"), reason)
    let text = if auth {
      self.agent_spec.login_notice()
    } else {
      "agent 返回错误：\{reason}"
    }
    match kind {
      // 被插话顶掉的那一轮早就结束了，它的错误不用管
      Prompt(turn) =>
        if turn == self.transcript.turns().length() - 1 {
          self.phase = Ready
          self.retrying = None
          self.system_error = false
          self.finish_turn(cx)
          self.transcript.push(Notice, text)
          self.alert(
            if auth {
              "需要先登录"
            } else {
              "出错：\{reason}"
            },
            cx,
          )
        }
      SetConfig(id, previous, quiet) => {
        self.restore_config(id, previous)
        if !quiet {
          self.transcript.push(Notice, "设置没有生效：\{reason}")
        }
      }
      LoadSession | ResumeSession if !auth =>
        self.forget_session("恢复会话失败（\{reason}）", cx)
      ForkSession => self.fail("分叉失败：\{reason}")
      _ => self.fail(text)
    }
    return
  }
  let result = field(message, "result").unwrap_or(Json::null())
  match kind {
    Initialize => {
      if field(result, "agentInfo") is Some(info) &&
        get_string(info, "version") is Some(version) {
        self.agent = "\{self.agent_spec.name} \{version}"
      }
      let capabilities = field(result, "agentCapabilities").unwrap_or(
        Json::null(),
      )
      self.can_load = field(capabilities, "loadSession") is Some(True)
      self.can_resume = match field(capabilities, "sessionCapabilities") {
        Some(sessions) => field(sessions, "resume") is Some(_)
        None => false
      }
      self.can_fork = match field(capabilities, "sessionCapabilities") {
        Some(sessions) => field(sessions, "fork") is Some(_)
        None => false
      }
      self.can_image = match field(capabilities, "promptCapabilities") {
        Some(prompts) => field(prompts, "image") is Some(True)
        None => false
      }
      self.open_session(cx)
    }
    NewSession | ForkSession | LoadSession | ResumeSession => {
      if kind is (NewSession | ForkSession) {
        let id = get_string(result, "sessionId")
        if kind is ForkSession && id is None {
          self.fail("分叉失败：agent 没有返回会话编号")
          return
        }
        self.session = id
        self.fork_from = None
      }
      if self.replay is Apply {
        self.finish_replay(cx)
      }
      self.replay = Live
      self.phase = Ready
      let config = parse_session_config(result)
      // 恢复的会话用它自己的设置；回复里没带设置时保留原来的
      if kind is (NewSession | ForkSession) {
        self.config = config
        self.apply_preferences()
      } else if !config.is_empty() {
        self.config = config
      }
      if self.queued is Some(message) {
        self.queued = None
        self.prompt(message.text, cx, attachments=message.attachments)
      }
      cx.emit(self.events, Changed)
      self.schedule_idle(cx)
    }
    // 回复里是完整的设置，模型变了时思考强度的可选值也可能跟着变
    SetConfig(_, _, _) => {
      let config = parse_config_options(result)
      if !config.is_empty() {
        self.config = config
      }
    }
    // 插话时这一轮已经结束、新的一轮已经开始，被顶掉的那一轮的回复不用处理
    Prompt(turn) if turn != self.transcript.turns().length() - 1 => ()
    Prompt(_) => {
      self.phase = Ready
      self.finish_turn(cx)
      let failed = self.system_error
      self.system_error = false
      self.retrying = None
      self.last_stop = get_string(result, "stopReason")
      match self.last_stop {
        Some("end_turn") => ()
        Some("cancelled") => {
          self.queue_paused = true
          self.transcript.push(Notice, "已停止")
        }
        Some(reason) => self.transcript.push(Notice, "回复结束：\{reason}")
        None => ()
      }
      if failed {
        self.transcript.push(
          Notice,
          "\{self.agent_spec.name} 这一轮出错了，没有正常完成",
        )
      }
      if !self.queue_paused && !self.queue.is_empty() {
        let next = self.queue.remove(0)
        self.prompt(next.text, cx, attachments=next.attachments)
      } else if failed {
        self.alert("\{self.agent_spec.name} 出错了", cx)
      } else if self.last_stop != Some("cancelled") {
        self.alert(self.turn_summary(), cx)
      }
      self.schedule_idle(cx)
    }
  }
}

///|
/// agent 发来的请求。只处理权限请求，其余回复“不支持”。
fn Chat::on_request(
  self : Chat,
  id : Json,
  name : String,
  params : Json,
  cx : @ui.Context[Chat],
) -> Unit {
  guard name == "session/request_permission" else {
    self.write_message({
      "jsonrpc": "2.0",
      "id": id,
      "error": {
        "code": Json::number(-32601.0),
        "message": Json::string("客户端不支持 \{name}"),
      },
    })
  }
  let options = get_array(params, "options").map(item => {
    id: get_string(item, "optionId").unwrap_or(""),
    name: get_string(item, "name").unwrap_or(""),
    kind: get_string(item, "kind").unwrap_or(""),
  })
  let (title, meta) = match field(params, "toolCall") {
    Some(tool) => {
      let meta = match get_string(tool, "toolCallId") {
        Some(tool_id) => self.tool_meta(tool_id)
        None => ToolMeta::new()
      }
      meta.merge(tool)
      (permission_title(tool, meta), meta)
    }
    None => ("工具调用", ToolMeta::new())
  }
  match
    auto_approve(self.permission_mode, meta.kind, meta.paths, self.cwd, options) {
    Some(option) => self.select_option(id, option)
    None => {
      self.permission = Some({ id, title, options, meta, })
      self.alert("要审批：\{title}", cx)
    }
  }
}

///|
fn Chat::on_exit(self : Chat, code : Int32, cx : @ui.Context[Chat]) -> Unit {
  self.child = None
  let prompting = self.phase is Prompting
  self.phase = Exited(code)
  self.sending = None
  if prompting {
    self.finish_turn(cx)
    if code != 0 {
      self.alert("agent 异常退出（状态 \{code}）", cx)
    }
  }
  self.pending.clear()
  self.permission = None
  let message = if code == 0 {
    "agent 已退出"
  } else {
    "agent 异常退出（状态 \{code}）"
  }
  self.transcript.push(Notice, message)
  if code != 0 && !self.stderr_tail.is_empty() {
    self.transcript.push(Notice, self.stderr_tail.join("\n"))
  }
  cx.notify()
}

// ---- 用户操作 ----

///|
/// 一轮结束：记下用时，拍结束后的快照算出这一轮的改动。
fn Chat::finish_turn(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.transcript.finish_turn((self.clock)())
  self.file_refs.clear()
  self.finish_turn_git(cx)
  // 不是仓库时没有快照要等，用时直接存
  if self.repo is NotRepo {
    cx.emit(self.events, Changed)
  }
}

///|
/// 一条要发出的消息：文字和附件。
priv struct Outgoing {
  text : String
  attachments : Array[Attachment]
}

///|
/// 发出一条提示（带上附件），开始新的一轮。工作目录是 git 仓库时先拍快照再发
/// （这一轮的改动从这里算起）。
fn Chat::prompt(
  self : Chat,
  text : String,
  cx : @ui.Context[Chat],
  attachments~ : Array[Attachment] = [],
) -> Unit {
  guard self.session is Some(session) else { return }
  self.transcript.start_turn(text, (self.clock)())
  self.transcript.attach(
    self.transcript.turns()[self.transcript.turns().length() - 1].start,
    attachments.map(a => a.path),
  )
  self.turn_git.push(TurnGit::new())
  self.last_stop = None
  let turn = self.turn_git.length() - 1
  let content : Array[Json] = []
  if !text.is_empty() {
    content.push({ "type": "text", "text": Json::string(text) })
  }
  for link in self.files.links(text, self.cwd) {
    content.push(link)
  }
  for attachment in attachments {
    content.push(attachment.content(self.can_image))
  }
  let params : Json = {
    "sessionId": Json::string(session),
    "prompt": Json::array(content),
  }
  self.phase = Prompting
  self.list.scroll_to_end()
  if self.repo is NotRepo {
    self.request(Prompt(turn), "session/prompt", params)
    cx.emit(self.events, Changed)
    return
  }
  self.sending = Some(params)
  self.snapshot(
    (this, tree, cx) => {
      this.turn_git[turn].before = tree
      // 快照期间点了停止或者 agent 退出了：不发了
      if this.sending is Some(params) {
        this.sending = None
        this.request(Prompt(turn), "session/prompt", params)
      }
      this.ensure_diff(cx)
      cx.emit(this.events, Changed)
      cx.notify()
    },
    cx,
  )
}

///|
/// 取走输入框里的文字和附件（清空输入框和附件条）；两样都没有时返回 `None`。
fn Chat::take_input(self : Chat, cx : @ui.Context[Chat]) -> Outgoing? {
  let app = cx.app()
  let text = self.input.read(app).text().trim().to_owned()
  guard !text.is_empty() || !self.attachments.is_empty() else { return None }
  self.input.update(app, (input, cx) => input.set_text("", cx))
  // 客户端自己的命令（`/fork`、`/side`、`/btw`）不发给 agent
  if self.attachments.is_empty() && parse_client_command(text) is Some(command) {
    self.run_client_command(command, cx)
    return None
  }
  let attachments = self.attachments.copy()
  self.attachments.clear()
  Some({ text, attachments, })
}

///|
/// 发出输入框里的文字和附件，清空输入框；回复中按回车先排队，agent 空闲退出
/// 了先恢复会话再发。什么都没有、或 agent 还没就绪时不发。
fn Chat::send(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.phase is (Ready | Prompting | Idle) else { return }
  if self.editing is Some(_) {
    return self.submit_edit(cx)
  }
  guard self.take_input(cx) is Some(message) else { return }
  self.submit(message, cx) |> ignore
}

///|
/// 发出一条消息：空闲时直接发，回复中排到队里，agent 空闲退出了先恢复会话。
/// agent 还没就绪（启动中、已退出）时不发，返回 `false`。
fn Chat::submit(
  self : Chat,
  message : Outgoing,
  cx : @ui.Context[Chat],
) -> Bool {
  match self.phase {
    Ready => {
      // 停止后暂停的队列，发了新消息就接着发
      self.queue_paused = false
      self.prompt(message.text, cx, attachments=message.attachments)
    }
    Idle => {
      self.queued = Some(message)
      self.wake(cx)
    }
    Prompting => self.queue.push(message)
    _ => return false
  }
  cx.notify()
  true
}

///|
/// 立即发出排队的第 `index` 条（回复已经结束时）。
fn Chat::send_queued(
  self : Chat,
  index : Int32,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.phase is Ready && index < self.queue.length() else { return }
  self.queue_paused = false
  let message = self.queue.remove(index)
  self.prompt(message.text, cx, attachments=message.attachments)
  cx.notify()
}

///|
/// 插话（与 T3 Code 的 Steer 相同）：回复中把 `text` 插进来，不等这一轮结束。
/// 先通知 agent 取消当前这一轮，再发新的提示；这一轮在这里结束（标上“已插话”），
/// 新的一轮从 `text` 开始，agent 带着被打断那一轮的上下文接着做。被取消的那
/// 一轮的回复回来时不再处理（见 `on_response`）。
fn Chat::steer(
  self : Chat,
  text : String,
  cx : @ui.Context[Chat],
  attachments~ : Array[Attachment] = [],
) -> Unit {
  guard self.phase is Prompting && self.session is Some(session) else { return }
  // 上一条提示还在等快照、没发出去：不发了
  if self.sending is Some(_) {
    self.sending = None
  } else {
    if self.permission is Some(permission) {
      self.respond(permission.id, { "outcome": { "outcome": "cancelled" } })
      self.permission = None
    }
    self.write_message({
      "jsonrpc": "2.0",
      "method": "session/cancel",
      "params": { "sessionId": Json::string(session) },
    })
  }
  self.finish_turn(cx)
  self.transcript.push(Notice, "已插话")
  self.prompt(text, cx, attachments~)
  cx.notify()
}

///|
/// 输入框里的文字：回复中作为插话发出，否则照常发送（Cmd+回车）。
fn Chat::steer_input(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.phase is Prompting else { return self.send(cx) }
  guard self.take_input(cx) is Some(message) else { return }
  self.steer(message.text, cx, attachments=message.attachments)
}

///|
/// 把排队的第 `index` 条作为插话发出（回复中）。
fn Chat::steer_queued(
  self : Chat,
  index : Int32,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.phase is Prompting && index < self.queue.length() else { return }
  let message = self.queue.remove(index)
  self.steer(message.text, cx, attachments=message.attachments)
}

///|
/// 停止当前回复：通知 agent 取消，等着的权限请求按取消回复。
fn Chat::cancel(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.phase is Prompting && self.session is Some(session) else { return }
  // 提示还在等快照、没发出去：直接结束这一轮
  if self.sending is Some(_) {
    self.sending = None
    self.phase = Ready
    self.queue_paused = true
    self.last_stop = Some("cancelled")
    self.finish_turn(cx)
    self.transcript.push(Notice, "已停止")
    cx.notify()
    return
  }
  if self.permission is Some(permission) {
    self.respond(permission.id, { "outcome": { "outcome": "cancelled" } })
    self.permission = None
  }
  self.write_message({
    "jsonrpc": "2.0",
    "method": "session/cancel",
    "params": { "sessionId": Json::string(session) },
  })
  cx.notify()
}

///|
fn Chat::select_option(
  self : Chat,
  id : Json,
  option : PermissionOption,
) -> Unit {
  self.respond(id, {
    "outcome": { "outcome": "selected", "optionId": Json::string(option.id) },
  })
}

///|
fn Chat::choose(
  self : Chat,
  option : PermissionOption,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.permission is Some(permission) else { return }
  self.select_option(permission.id, option)
  self.transcript.push(Notice, "\{option.name}：\{permission.title}")
  self.permission = None
  cx.notify()
}

///|
/// 换权限档位，记成新线程的默认值。正在等的审批新档位能批准的，直接批准。
fn Chat::choose_permission(
  self : Chat,
  mode : PermissionMode,
  cx : @ui.Context[Chat],
) -> Unit {
  self.permission_mode = mode
  self.prefs.permission = mode
  if self.permission is Some(permission) &&
    auto_approve(
      mode,
      permission.meta.kind,
      permission.meta.paths,
      self.cwd,
      permission.options,
    )
    is Some(option) {
    self.select_option(permission.id, option)
    self.permission = None
  }
  cx.notify()
}

///|
/// 用户改了设置项：界面上先改过来，再告诉 agent；记成新线程的默认值。
fn Chat::choose_config(
  self : Chat,
  id : String,
  value : String,
  cx : @ui.Context[Chat],
) -> Unit {
  self.set_config(id, value, quiet=false)
  self.prefs.config.set(self.pref_key(id), value)
  cx.notify()
}

///|
fn Chat::set_config(
  self : Chat,
  id : String,
  value : String,
  quiet~ : Bool,
) -> Unit {
  guard self.session is Some(session) else { return }
  for option in self.config {
    if option.id == id {
      guard option.current != value else { return }
      let previous = option.current
      option.current = value
      let (name, params) = option.request(session, value)
      self.request(SetConfig(id, previous, quiet), name, params)
      return
    }
  }
}

///|
fn Chat::restore_config(self : Chat, id : String, previous : String) -> Unit {
  for option in self.config {
    if option.id == id {
      option.current = previous
    }
  }
}

///|
/// 会话建立后沿用上次的选择：只改 agent 认识、而且值在可选列表里的设置项。
/// 按 agent 给的顺序改（模型在思考强度前面）。
fn Chat::apply_preferences(self : Chat) -> Unit {
  // 分叉出来的线程沿用父线程的设置，其余的沿用窗口里最近的选择
  let wanted = match self.inherited {
    Some(inherited) => inherited
    None => self.prefs.config
  }
  for option in self.config {
    let key = match self.inherited {
      Some(_) => option.id
      None => self.pref_key(option.id)
    }
    if wanted.get(key) is Some(value) &&
      option.choices.iter().any(choice => choice.value == value) {
      self.set_config(option.id, value, quiet=true)
    }
  }
}

// ---- 界面 ----

///|
/// 对话区的状态文字和颜色。
fn Chat::status(self : Chat) -> (String, @scene.Rgba) {
  match self.phase {
    Preparing => ("正在创建 worktree…", text_subtle)
    Starting => (self.agent_spec.starting_text(self.slow_start), text_subtle)
    Ready => ("就绪", success)
    Prompting =>
      match self.retrying {
        Some(note) => ("回复中…（\{note}）", warning)
        None => ("回复中…", accent)
      }
    Exited(code) => ("已退出（\{code}）", danger)
    Idle => ("未连接", text_subtle)
    Failed => ("出错", danger)
  }
}

///|
/// 线程标题：第一条用户消息的第一行；恢复的线程回放前用存下的标题；都没有时
/// 为“新线程”。
fn Chat::title(self : Chat) -> String {
  for entry in self.transcript.entries() {
    if entry.kind is User {
      return first_line(entry.text, 48)
    }
  }
  self.saved_title.unwrap_or("新线程")
}

///|
/// 线程在侧栏里的状态：图标、颜色和文字，见 `ThreadStatus`。
fn Chat::thread_state(self : Chat) -> (@icons.IconName, @scene.Rgba, String) {
  self.status_kind().look()
}

///|
/// 线程开在 worktree 里时的分支名。
fn Chat::branch(self : Chat) -> String? {
  match self.repo {
    Repo({ worktree: Some(worktree), .. }) => Some(worktree.branch)
    _ => None
  }
}

///|
/// `text` 的第一行，超过 `max` 个字符时截断并加省略号。
fn first_line(text : String, max : Int32) -> String {
  let builder = StringBuilder()
  let mut count = 0
  for c in text {
    if c == '\n' {
      break
    }
    if count == max {
      builder.write_char('…')
      break
    }
    builder.write_char(c)
    count += 1
  }
  builder.to_string()
}

///|
fn usage_text(usage : (Double, Double, Double?)?) -> String {
  guard usage is Some((used, size, cost)) else { return "" }
  let k = (v : Double) => "\{(v / 1000.0).round().to_int()}k"
  let base = "上下文 \{k(used)} / \{k(size)}"
  match cost {
    Some(cost) => "\{base} · $\{(cost * 100.0).round() / 100.0}"
    None => base
  }
}

///|
/// 对话内容的最大宽度，窗口更宽时居中。
let content_width : Float = 800.0

///|
pub impl @ui.Render for Chat with fn render(self, window, cx) {
  // 打开窗口就能直接输入
  if window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let turns = self.transcript.turns().length()
  self.list.set_count(turns + 1)
  let transcript = @ui.list(self.list, @ui.div().flex_1().min_h(0.0).style(), i => {
    if i == 0 {
      self.prelude_item(cx)
    } else {
      self.turn_item(i - 1, window, cx)
    }
  })
  let root = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .key_context("Chat")
    // 输入框里粘贴时先看剪贴板里有没有文件或图片；文件拖到对话区上作为附件
    .capture_action(
      @ui.input_paste,
      cx.handler((this, window, cx) => this.paste_media(window, cx)),
    )
    .on_drop(
      @ui.external_paths,
      cx.listener((this, dropped : @ui.ExternalPaths, _, cx) => {
        this.attach(dropped.paths, cx)
      }),
    )
    .drag_over(@ui.external_paths, (s, _, _, _) => s.bg(surface_hover))
    .on_action(send_action, cx.handler((this, _, cx) => this.send(cx)))
    .on_action(steer_action, cx.handler((this, _, cx) => this.steer_input(cx)))
    .on_action(menu_up, cx.handler((this, _, cx) => this.move_menu(-1, cx)))
    .on_action(menu_down, cx.handler((this, _, cx) => this.move_menu(1, cx)))
    .on_action(
      menu_accept,
      cx.handler((this, window, cx) => this.accept_menu(window, cx)),
    )
    .on_action(
      menu_close,
      cx.handler((this, window, cx) => this.close_menus(window, cx)),
    )
    .on_action(edit_cancel, cx.handler((this, _, cx) => this.cancel_edit(cx)))
    .child(transcript)
  if self.permission is Some(permission) {
    root.child(permission_view(permission, self.cwd, cx)) |> ignore
  }
  root.child(self.composer(cx)).into_any()
}

///|
/// 还没有消息时的提示。
fn Chat::empty_state(self : Chat) -> @ui.Div {
  @ui.div()
  .flex_col()
  .items_center()
  .gap(10.0)
  .pt(120.0)
  .text_color(text_subtle)
  .child(@icons.icon(MessageSquare).size(28.0))
  .child(
    @ui.div().text_size(15.0).text_color(text_muted).child("开始一个对话"),
  )
  .child(@ui.div().text_size(12.0).child("工作目录：\{self.cwd}"))
}

///|
/// 审批卡：agent 请求权限时显示在输入框上方。选项按 agent 给的名字和类别画：
/// 允许一次是实心的，“以后都允许”类是描边的，拒绝类是灰的；选项多、名字长
/// （Codex 的“以后不再询问这类命令”）时换行。标题下面列出要执行的命令、要改的
/// 文件（相对 `cwd`）。
fn permission_view(
  permission : Permission,
  cwd : String,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let buttons = @ui.div().flex_row().flex_wrap().gap(8.0)
  for i, option in permission.options {
    let button = @ui.div()
      .id("permission-\{i}")
      .px(12.0)
      .py(6.0)
      .rounded(8.0)
      .text_size(13.0)
      .font_weight(600)
      .cursor_pointer()
      .on_click(cx.listener((this, _, _, cx) => this.choose(option, cx)))
      .child(option.name)
    match option.kind {
      "allow_once" =>
        button.bg(accent).text_color(on_accent).hover(s => s.bg(accent_hover))
        |> ignore
      kind if kind.has_prefix("allow") =>
        button
        .border(1.0)
        .border_color(accent)
        .text_color(accent)
        .hover(s => s.bg(surface_hover))
        |> ignore
      _ =>
        button
        .bg(surface_hover)
        .border(1.0)
        .border_color(border_strong)
        .hover(s => s.bg(border_strong))
        |> ignore
    }
    buttons.child(button) |> ignore
  }
  let meta = permission.meta
  let details = @ui.div()
    .flex_col()
    .gap(2.0)
    .text_size(12.0)
    .line_height(18.0)
    .text_color(text_muted)
  if meta.command is Some(command) {
    details.child(mono_block("$ \{command}").text_color(text_primary)) |> ignore
  }
  if meta.diffs.is_empty() {
    for path in meta.paths {
      details.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .child(@icons.icon(File).size(12.0).text_color(text_subtle))
        .child(
          @ui.div()
          .flex_1()
          .min_w(0.0)
          .truncate()
          .child(display_path(cwd, path)),
        ),
      )
      |> ignore
    }
  } else {
    for diff in meta.diffs {
      details.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .child(@icons.icon(FileDiff).size(12.0).text_color(text_subtle))
        .child(
          @ui.div()
          .flex_1()
          .min_w(0.0)
          .truncate()
          .child(display_path(cwd, diff.path)),
        )
        .child(line_stats(diff.added, diff.removed)),
      )
      |> ignore
    }
  }
  let card = @ui.div()
    .flex_col()
    .gap(10.0)
    .p(14.0)
    .rounded(12.0)
    .bg(surface)
    .border(1.0)
    .border_color(warning.opacity(0.45))
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(6.0)
      .text_size(12.0)
      .font_weight(600)
      .text_color(warning)
      .child(@icons.icon(ShieldExclamationPoint).size(14.0))
      .child("需要审批"),
    )
    .child(@ui.div().text_size(13.0).line_height(20.0).child(permission.title))
  if !meta.diffs.is_empty() || !meta.paths.is_empty() || meta.command is Some(_) {
    card.child(details) |> ignore
  }
  card.child(buttons) |> ignore
  @ui.div()
  .flex_none()
  .w_full()
  .max_w(content_width)
  .self_center()
  .px(24.0)
  .pb(8.0)
  .child(card)
}

///|
fn notice(text : String) -> @ui.Div {
  @ui.div()
  .flex_row()
  .justify_center()
  .text_size(12.0)
  .line_height(18.0)
  .text_color(text_subtle)
  .child(text)
}

///|
/// 工具调用状态的颜色和文字。
fn tool_status(status : String) -> (@scene.Rgba, String) {
  match status {
    "completed" => (success, "完成")
    "failed" => (danger, "失败")
    "in_progress" => (accent, "进行中")
    _ => (text_subtle, "等待")
  }
}

///|
/// 第 `index` 条回复的 Markdown：回复变长时只把新来的部分追加进去。
fn Chat::markdown(
  self : Chat,
  index : Int32,
  text : String,
) -> @markdown.Markdown {
  match self.markdowns.get(index) {
    Some(markdown) if markdown.source().length() <= text.length() => {
      let parsed = markdown.source().length()
      if parsed < text.length() {
        markdown.append(text.clamped_view(start=parsed).to_owned())
      }
      markdown
    }
    _ => {
      let markdown = @markdown.Markdown::new(text)
      self.markdowns.set(index, markdown)
      markdown
    }
  }
}

///|
/// 用系统默认的程序打开回复里的链接；只打开网页和邮件地址。
fn open_link(url : String, _window : @ui.Window, _app : @ui.App) -> Unit {
  guard url.has_prefix("https://") ||
    url.has_prefix("http://") ||
    url.has_prefix("mailto:") else {
    return
  }
  (@process.spawn(@host.opener(), [url]) catch { _ => return }) |> ignore
}

///|
fn Chat::entry_view(
  self : Chat,
  index : Int32,
  entry : Entry,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  match entry.kind {
    User => self.user_message(index, entry, cx)
    Agent =>
      @ui.div()
      .id("entry-\{index}")
      .child(
        self
        .markdown(index, entry.text)
        .render(
          markdown_style,
          on_link=open_link,
          base_dir=self.cwd,
          is_file_ref=text => self.file_ref(text) is Some(_),
          on_file_ref=cx.listener((this, text : String, _, cx) => {
            this.open_file_ref(text, cx)
          }),
        ),
      )
    Thought =>
      @ui.div()
      .flex_row()
      .items_start()
      .gap(8.0)
      .text_size(12.0)
      .line_height(18.0)
      .text_color(text_subtle)
      .child(@ui.div().flex_none().pt(2.0).child(@icons.icon(Brain).size(14.0)))
      // agent 的思考末尾常带空行（omp 以 "\n\n" 结尾），原样显示会多出空白
      .child(@ui.div().flex_1().child(entry.text.trim().to_owned()))
    Tool => self.tool_view(index, entry, cx)
    Plan =>
      @ui.div()
      .flex_col()
      .gap(6.0)
      .p(12.0)
      .rounded(10.0)
      .bg(surface)
      .border(1.0)
      .border_color(border)
      .text_size(13.0)
      .child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .font_weight(600)
        .child(@icons.icon(ListTodo).size(14.0))
        .child("计划"),
      )
      .child(
        @ui.div().line_height(20.0).text_color(text_muted).child(entry.text),
      )
    Notice => notice(entry.text)
  }
}
