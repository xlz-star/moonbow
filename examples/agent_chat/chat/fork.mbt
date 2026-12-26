// 分叉和旁聊（对标 Orca 的“Fork from this response”和 T3 Code 的 side chat）：
//
// - 分叉：从线程最新的回复起新开一个线程，带着原线程的对话和上下文接着聊，原线程
//   不变。ACP 的 `session/fork` 总是复制整个会话、不能截在旧的回复上，所以只能从
//   最新的回复分叉。
// - 旁聊：带着原线程当前的上下文问一个小问题，对话不进原线程，原线程可以继续
//   工作。旁聊也是一个聊天（`Chat`），不出现在侧栏里，显示在右面板的“旁聊”页。
//
// 两者都是新开一个 agent 进程，初始化后发 `session/fork`（见 `Chat::open_session`），
// 原线程的 agent 不需要在运行；agent 要在 initialize 里声明 `sessionCapabilities.fork`。
// 分叉的线程和旁聊都用原线程的启动命令、工作目录、worktree、权限档位和设置。

///|
/// 旁聊的来历。
priv struct SideInfo {
  /// 主线程的编号
  parent : String
  /// 分出来时主线程已有的轮数（包括正在进行的一轮）：`session/load` 回放出来的
  /// 前这么多轮是主线程的，不属于旁聊
  skip : Int32
  /// 主线程的标题，对话开头的说明里显示
  mut parent_title : String
}

///|
/// 分叉和旁聊能不能用，要看的状态。
priv struct ForkState {
  can_fork : Bool
  has_session : Bool
  /// 正在回放恢复的会话，对话还不完整
  replaying : Bool
  prompting : Bool
  /// 已有的轮数，包括正在进行的一轮
  turns : Int32
  /// 当前聊天本身是旁聊
  side : Bool
}

///|
/// 不能从最新的回复分叉的原因；能分叉时是 `None`。
fn fork_blocker(state : ForkState) -> String? {
  if state.side {
    Some("旁聊不能再分叉")
  } else if !state.can_fork {
    Some("这个 agent 不支持分叉")
  } else if !state.has_session {
    Some("还没有会话，不能分叉")
  } else if state.replaying {
    Some("正在恢复会话，等一下再分叉")
  } else if state.prompting {
    Some("回复中不能分叉，等这一轮结束")
  } else if state.turns == 0 {
    Some("还没有回复，不能分叉")
  } else {
    None
  }
}

///|
/// 不能开旁聊的原因；能开时是 `None`。回复中也能开：旁聊带着当时的上下文，主
/// 线程继续工作。
fn side_blocker(state : ForkState) -> String? {
  if state.side {
    Some("旁聊里不能再开旁聊")
  } else if !state.can_fork {
    Some("这个 agent 不支持分叉，不能开旁聊")
  } else if !state.has_session {
    Some("还没有会话，不能开旁聊")
  } else if state.replaying {
    Some("正在恢复会话，等一下再开旁聊")
  } else if state.turns == 0 {
    Some("还没有对话，旁聊没有上下文可带")
  } else {
    None
  }
}

///|
fn Chat::fork_state(self : Chat) -> ForkState {
  {
    can_fork: self.can_fork,
    has_session: self.session is Some(_),
    replaying: !(self.replay is Live),
    prompting: self.phase is Prompting,
    turns: self.transcript.turns().length(),
    side: self.side is Some(_),
  }
}

///|
/// 最新的回复下面显示“分叉”：agent 支持、有会话、这一轮已经结束。
fn Chat::can_fork_latest(self : Chat) -> Bool {
  fork_blocker(self.fork_state()) is None
}

// ---- 客户端的斜杠命令 ----

///|
/// 客户端自己处理的斜杠命令，不发给 agent。
priv enum ClientCommand {
  /// `/fork`：从最新的回复分叉出新线程
  ForkLatest
  /// `/side 问题`、`/btw 问题`：开旁聊，问题可以为空
  AskSide(String)
}

///|
/// `text`（已去掉首尾空白）是不是客户端命令：`/fork`、`/side [问题]`、
/// `/btw [问题]`。`/fork` 后面不能再跟文字。
fn parse_client_command(text : String) -> ClientCommand? {
  let text = text.trim().to_owned()
  guard text.has_prefix("/") else { return None }
  let mut end = 1
  while end < text.length() && !is_space_unit(text.code_unit_at(end)) {
    end += 1
  }
  let name = text.clamped_view(end~).to_owned()
  let rest = text.clamped_view(start=end).trim().to_owned()
  match name {
    "/fork" => if rest.is_empty() { Some(ForkLatest) } else { None }
    "/side" | "/btw" => Some(AskSide(rest))
    _ => None
  }
}

///|
/// `/` 菜单里的一条客户端命令。
priv struct ClientEntry {
  name : String
  /// 参数的提示，没有参数时为空
  hint : String
  detail : String
  icon : @icons.IconName
}

///|
let client_commands : Array[ClientEntry] = [
  {
    name: "fork",
    hint: "",
    detail: "从最新的回复分叉出新线程",
    icon: GitFork,
  },
  {
    name: "side",
    hint: "问题",
    detail: "旁聊：带着上下文问个小问题，不进主线程",
    icon: MessageSquarePlus,
  },
  { name: "btw", hint: "问题", detail: "同 /side", icon: MessageSquarePlus, },
]

///|
/// agent 自己的命令和客户端命令重名时，用客户端的（发送时先拦下，见
/// `Chat::take_input`），菜单里不再列 agent 的。
fn is_client_command_name(name : String) -> Bool {
  client_commands.iter().any(command => command.name == name)
}

///|
/// `/` 菜单里列的客户端命令（名字和菜单项）：现在能用的才列。
fn Chat::client_entries(self : Chat) -> Array[(String, MenuEntry)] {
  let state = self.fork_state()
  let out = []
  for command in client_commands {
    let blocked = if command.name == "fork" {
      fork_blocker(state)
    } else {
      side_blocker(state)
    }
    guard blocked is None else { continue }
    let label = if command.hint.is_empty() {
      "/\{command.name}"
    } else {
      "/\{command.name} \{command.hint}"
    }
    out.push(
      (
        command.name,
        {
          icon: Some(command.icon),
          label,
          detail: command.detail,
          checked: false,
          value: "/\{command.name} ",
        },
      ),
    )
  }
  out
}

///|
/// 执行客户端命令：现在不能用时在对话里说明原因，能用时交给工作区（它管线程）。
fn Chat::run_client_command(
  self : Chat,
  command : ClientCommand,
  cx : @ui.Context[Chat],
) -> Unit {
  let state = self.fork_state()
  match command {
    ForkLatest =>
      match fork_blocker(state) {
        Some(reason) => self.transcript.push(Notice, reason)
        None => cx.emit(self.events, Fork)
      }
    AskSide(question) =>
      match side_blocker(state) {
        Some(reason) => self.transcript.push(Notice, reason)
        None => cx.emit(self.events, Side(question))
      }
  }
  cx.notify()
}

// ---- 分叉出来的聊天 ----

///|
/// 从 `parent` 的会话分叉出来的聊天：用它的 agent（同一个编号和启动命令）、工作目录、
/// worktree、权限档位和设置，启动 agent 后 `session/fork` 它的会话。`copy` 为真时带上 `parent` 已有的
/// 对话（分叉的线程），否则聊天记录从空开始（旁聊，`side` 记着来历）。给了
/// `prompt` 时分叉成功后自动发出它。调用方要保证 `parent` 有会话。
fn Chat::forked(
  cx : @ui.Context[Chat],
  parent : Chat,
  copy~ : Bool,
  side~ : SideInfo?,
  prompt~ : String?,
  idle_timeout~ : Double,
) -> Chat {
  let chat = Chat::create(
    cx,
    parent.agent_spec,
    parent.cwd,
    parent.prefs,
    thread_id=new_thread_id(),
    phase=Starting,
    prompt~,
    idle_timeout~,
  )
  chat.fork_from = parent.session
  chat.side = side
  chat.permission_mode = parent.permission_mode
  let inherited = Map([])
  for option in parent.config {
    inherited.set(option.id, option.current)
  }
  chat.inherited = Some(inherited)
  chat.commands = parent.commands.copy()
  if copy {
    chat.copy_conversation(parent)
  }
  chat.start_agent(cx)
  // 和原线程用同一个 worktree（同一个分支和目录），快照用自己的临时 index
  match parent.repo {
    Repo(info) => {
      chat.repo = Repo({
        root: info.root,
        index: "\{data_dir()}/indexes/\{chat.thread_id}",
        worktree: info.worktree,
      })
      chat.snapshot((_, _, _) => (), cx)
      chat.ensure_diff(cx)
      chat.refresh_git_status(cx)
    }
    _ => chat.detect_repo(cx)
  }
  chat
}

///|
/// 把 `parent` 已有的对话复制过来：聊天记录、每轮的快照和改动、工具调用的信息。
/// 记录和轮次各自独立；每轮的改动文件（算好的 diff）只读，两边共用。
fn Chat::copy_conversation(self : Chat, parent : Chat) -> Unit {
  self.transcript = parent.transcript.copy()
  for git in parent.turn_git {
    self.turn_git.push({
      before: git.before,
      after: git.after,
      files: git.files,
      failed: git.failed,
    })
  }
  for id, meta in parent.tools {
    self.tools.set(id, meta)
  }
  for turn, _ in parent.hidden_turns {
    self.hidden_turns.set(turn, true)
  }
  for turn, files in parent.rewound_files {
    self.rewound_files.set(turn, files)
  }
  self.last_stop = parent.last_stop
}

///|
/// 旁聊回放结束后，去掉回放出来的前 `count` 轮（主线程的）。回放期间按记录下标
/// 缓存的东西跟着清掉。
fn Chat::hide_parent_turns(self : Chat, count : Int32) -> Unit {
  self.transcript.drop_turns(count)
  self.markdowns.clear()
  self.expanded.clear()
}

///|
/// 旁聊在切换条里的名字：第一个问题；还没问时是“新旁聊”。
fn Chat::side_title(self : Chat) -> String {
  for entry in self.transcript.entries() {
    if entry.kind is User {
      return first_line(entry.text, 24)
    }
  }
  self.saved_title.unwrap_or("新旁聊")
}

///|
/// 最近一条有回复的轮次的最后一条回复；一条都没有时是 `None`。
fn Chat::latest_answer(self : Chat) -> String? {
  let turns = self.transcript.turns()
  for t = turns.length() - 1; t >= 0; t = t - 1 {
    if self.transcript.answer(t) is Some(i) {
      return Some(self.transcript.entries()[i].text)
    }
  }
  None
}

///|
/// 加到输入框末尾，和已有的文字隔一个空行；光标移到末尾。
fn Chat::append_to_input(
  self : Chat,
  block : String,
  cx : @ui.Context[Chat],
) -> Unit {
  let app = cx.app()
  let text = append_block(self.input.read(app).text(), block)
  self.input.update(app, (input, cx) => input.set_text(text, cx))
  cx.notify()
}

///|
/// `current` 后面接上 `block`，中间隔一个空行；`current` 是空的或者已经以空行
/// 结尾时不再加。
fn append_block(current : String, block : String) -> String {
  if current.is_empty() {
    block
  } else if current.has_suffix("\n\n") {
    current + block
  } else if current.has_suffix("\n") {
    current + "\n" + block
  } else {
    current + "\n\n" + block
  }
}

///|
/// 旁聊的回答作为引用加到主线程的输入框：第一行标出是哪个旁聊，后面逐行加 `> `。
fn side_quote(label : String, answer : String) -> String {
  let lines = ["> 旁聊「\{label}」的回答："]
  for line in answer.trim().split("\n") {
    lines.push(if line.trim().is_empty() { ">" } else { "> \{line}" })
  }
  lines.join("\n") + "\n\n"
}

// ---- 工作区：分叉、旁聊 ----

///|
fn Workspace::thread_by_id(
  self : Workspace,
  id : String,
  app : @ui.App,
) -> Thread? {
  for thread in self.threads {
    if thread.chat.read(app).thread_id == id {
      return Some(thread)
    }
  }
  None
}

///|
/// `parent` 的旁聊，按创建顺序。
fn Workspace::sides_of(
  self : Workspace,
  parent : Thread,
  app : @ui.App,
) -> Array[Thread] {
  let id = parent.chat.read(app).thread_id
  self.threads.filter(thread => {
    thread.chat.read(app).side is Some({ parent: owner, .. }) && owner == id
  })
}

///|
/// 删除线程 `index`（连同 `gone` 里标出的、一起删掉的线程）之后，还有几个线程在
/// 用它的 worktree（按分支名认，分叉的线程和原线程共用一个 worktree）；线程没有
/// worktree 时是 0。
fn worktree_users_left(
  branches : Array[String?],
  gone : Array[Bool],
  index : Int32,
) -> Int32 {
  guard branches[index] is Some(branch) else { return 0 }
  let mut count = 0
  for i, other in branches {
    if i != index && !gone[i] && other == Some(branch) {
      count += 1
    }
  }
  count
}

///|
/// 删除 `thread`（它的旁聊一起删）之后，还有几个线程在用它的 worktree。
fn Workspace::worktree_users_after_delete(
  self : Workspace,
  thread : Thread,
  app : @ui.App,
) -> Int32 {
  guard self.index_of(thread) is Some(index) else { return 0 }
  let id = thread.chat.read(app).thread_id
  let branches = self.threads.map(other => other.chat.read(app).branch())
  let gone = self.threads.map(other => {
    other.chat.read(app).side is Some({ parent: owner, .. }) && owner == id
  })
  worktree_users_left(branches, gone, index)
}

///|
/// 从 `parent` 最新的回复分叉出新线程：排在它下面，同一个项目，对话复制过来，
/// 标题是“原标题（分叉）”，切换过去并马上启动 agent。原线程不变。
fn Workspace::fork_thread(
  self : Workspace,
  parent : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.index_of(parent) is Some(index) else { return }
  let app = cx.app()
  let source = parent.chat.read(app)
  let idle_timeout = self.idle_timeout
  let chat = cx.new_entity(cx => {
    Chat::forked(cx, source, copy=true, side=None, prompt=None, idle_timeout~)
  })
  let thread = self.add_thread(parent.project, chat, cx, at=index + 1)
  thread.custom_title = Some("\{parent.display_title(app)}（分叉）")
  self.thread_menu = None
  self.focus_active = true
  self.activate(index + 1, cx)
}

///|
/// 为 `parent` 开一个旁聊：从它当前的会话分叉，聊天记录从空开始；给了问题就
/// 自动发出。打开右面板的“旁聊”页并选中它。
fn Workspace::start_side(
  self : Workspace,
  parent : Thread,
  question : String,
  cx : @ui.Context[Workspace],
) -> Unit {
  let app = cx.app()
  let source = parent.chat.read(app)
  let side : SideInfo = {
    parent: source.thread_id,
    skip: source.transcript.turns().length(),
    parent_title: parent.display_title(app),
  }
  let prompt = if question.is_empty() { None } else { Some(question) }
  let idle_timeout = self.idle_timeout
  let chat = cx.new_entity(cx => {
    Chat::forked(
      cx,
      source,
      copy=false,
      side=Some(side),
      prompt~,
      idle_timeout~,
    )
  })
  let thread = self.add_thread(parent.project, chat, cx)
  parent.side_pick = Some(thread)
  self.panel_open = true
  self.panel_tab = Side
  // 空的旁聊接着就要输入；带问题的留在主线程的输入框里，主线程还在忙时不打断
  self.focus_side = question.is_empty()
  self.sync_panel(cx)
}

///|
/// 删掉旁聊（结束它的 agent，从列表和 state.json 去掉），面板改选剩下的最后一个。
fn Workspace::delete_side(
  self : Workspace,
  parent : Thread,
  side : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.delete_thread(side, false, cx)
  parent.side_pick = self.sides_of(parent, cx.app()).last()
  self.sync_panel(cx)
}

///|
/// 关掉面板里选中的旁聊：没问过的（没有轮次）直接删掉；问过的留在切换条里，
/// 只是收起。
fn Workspace::close_side(
  self : Workspace,
  parent : Thread,
  side : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  if side.chat.read(cx.app()).transcript.turns().is_empty() {
    self.delete_side(parent, side, cx)
  } else {
    parent.side_pick = None
    self.sync_panel(cx)
  }
}

///|
/// 把旁聊最近的回答作为引用加到主线程的输入框，输入焦点回到主线程。
fn Workspace::add_side_to_parent(
  self : Workspace,
  parent : Thread,
  side : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  let app = cx.app()
  let chat = side.chat.read(app)
  guard chat.latest_answer() is Some(answer) else {
    self.show_toast("这个旁聊还没有回答", cx)
    return
  }
  let quote = side_quote(chat.side_title(), answer)
  parent.chat.update(app, (chat, cx) => chat.append_to_input(quote, cx))
  self.focus_active = true
  cx.notify()
}

///|
/// 旁聊显示在右面板的“旁聊”页时才算在前台（agent 在运行）：其余的空闲久了让
/// agent 退出，和不显示的线程一样。
fn Workspace::sync_sides(self : Workspace, cx : @ui.Context[Workspace]) -> Unit {
  let app = cx.app()
  let shown = if self.panel_open && self.panel_tab is Side {
    self.threads[self.active].side_pick
  } else {
    None
  }
  for thread in self.threads {
    guard thread.chat.read(app).side is Some(_) else { continue }
    let foreground = match shown {
      Some(side) => physical_equal(side, thread)
      None => false
    }
    if thread.chat.read(app).foreground != foreground {
      thread.chat.update(app, (chat, cx) => chat.set_foreground(foreground, cx))
    }
  }
}

// ---- 界面：“旁聊”页 ----

///|
/// 对话开头的说明：这个旁聊是从哪个线程分出来的。
fn side_notice(side : SideInfo) -> @ui.Div {
  notice(
    "从「\{side.parent_title}」分出的旁聊，带着它的上下文；这里的对话不进主线程",
  )
}

///|
/// 右面板“旁聊”页上的一个小按钮：图标加文字；`enabled` 为假时变灰、不响应。
fn side_action(
  id : String,
  icon : @icons.IconName,
  label : String,
  enabled : Bool,
  on_click : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let button = @ui.div()
    .id(id)
    .flex_none()
    .flex_row()
    .items_center()
    .gap(4.0)
    .px(8.0)
    .py(3.0)
    .rounded(6.0)
    .text_size(12.0)
    .child(glyph(icon).size(13.0))
    .child(label)
  if enabled {
    button
    .text_color(text_muted)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(on_click)
  } else {
    button.text_color(text_subtle).opacity(0.5)
  }
}

///|
/// 还没有旁聊时的页面：说明用法，加一个“新建旁聊”按钮；现在不能开时写明原因。
fn Workspace::side_empty(
  self : Workspace,
  parent : Thread,
  blocker : String?,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  ignore(self)
  let line = (text : String) => {
    @ui.div()
    .text_size(12.0)
    .line_height(18.0)
    .text_color(text_subtle)
    .child(text)
  }
  let page = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .gap(10.0)
    .p(16.0)
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(8.0)
      .font_weight(600)
      .child(glyph(MessageSquarePlus).size(16.0).text_color(text_muted))
      .child("旁聊"),
    )
    .child(
      line(
        "带着这个线程当前的上下文问一个小问题：对话不会写进它的历史，它可以继续工作。",
      ),
    )
    .child(
      line("也可以在输入框里输入 /side 问题 或 /btw 问题。"),
    )
  match blocker {
    Some(reason) =>
      page.child(@ui.div().text_size(12.0).text_color(warning).child(reason))
    None =>
      page.child(
        @ui.div()
        .flex_row()
        .child(
          @ui.div()
          .id("side-new")
          .px(12.0)
          .py(6.0)
          .rounded(8.0)
          .text_size(13.0)
          .font_weight(600)
          .bg(accent)
          .text_color(on_accent)
          .cursor_pointer()
          .hover(s => s.bg(accent_hover))
          .on_click(
            cx.listener((this, _, _, cx) => this.start_side(parent, "", cx)),
          )
          .child("新建旁聊"),
        ),
      )
  }
}

///|
/// 右面板的“旁聊”页：这个线程的旁聊切换条（右边“+”新建），选中的旁聊的操作
/// （加到对话、删除、关闭）和它自己的对话、输入框。
fn Workspace::side_panel(
  self : Workspace,
  parent : Thread,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let app = cx.app()
  let sides = self.sides_of(parent, app)
  let blocker = side_blocker(parent.chat.read(app).fork_state())
  if sides.is_empty() {
    return self.side_empty(parent, blocker, cx)
  }
  let picked = match parent.side_pick {
    Some(side) if sides.iter().any(other => physical_equal(other, side)) =>
      Some(side)
    _ => None
  }
  let chips = @ui.div()
    .flex_1()
    .min_w(0.0)
    .flex_row()
    .flex_wrap()
    .items_center()
    .gap(4.0)
  for i, side in sides {
    let chat = side.chat.read(app)
    let (_, color, _) = chat.thread_state()
    let chip = @ui.div()
      .id("side-chip-\{i}")
      .flex_none()
      .flex_row()
      .items_center()
      .gap(6.0)
      .h(24.0)
      .px(8.0)
      .rounded(6.0)
      .text_size(12.0)
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => {
          parent.side_pick = Some(side)
          this.sync_panel(cx)
        }),
      )
      .child(@ui.div().flex_none().size(6.0).rounded(3.0).bg(color))
      .child(
        @ui.div().min_w(0.0).max_w(150.0).truncate().child(chat.side_title()),
      )
    if picked is Some(current) && physical_equal(current, side) {
      chip.bg(surface_hover).text_color(text_primary) |> ignore
    } else {
      chip.text_color(text_muted).hover(s => s.bg(surface)) |> ignore
    }
    chips.child(chip) |> ignore
  }
  let add = icon_button("side-add-new", Plus, "新旁聊").size(24.0)
  let add = match blocker {
    None =>
      add.on_click(
        cx.listener((this, _, _, cx) => this.start_side(parent, "", cx)),
      )
    Some(reason) =>
      add
      .opacity(0.5)
      .on_click(cx.listener((this, _, _, cx) => this.show_toast(reason, cx)))
  }
  let page = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .child(
      @ui.div()
      .flex_none()
      .flex_row()
      .items_start()
      .gap(6.0)
      .px(12.0)
      .py(8.0)
      .border_b(1.0)
      .border_color(border)
      .child(chips)
      .child(add),
    )
  guard picked is Some(side) else {
    return page.child(
      hint_text("选一个旁聊，或者点右上角的“+”新建一个"),
    )
  }
  let can_add = side.chat.read(app).latest_answer() is Some(_)
  page
  .child(
    @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .px(10.0)
    .py(4.0)
    .child(
      side_action(
        "side-add-to-parent",
        ArrowDownToLine,
        "加到对话",
        can_add,
        cx.listener((this, _, _, cx) => {
          this.add_side_to_parent(parent, side, cx)
        }),
      ),
    )
    .child(@ui.div().flex_1())
    .child(
      side_action(
        "side-delete",
        Trash,
        "删除",
        true,
        cx.listener((this, _, _, cx) => this.delete_side(parent, side, cx)),
      ),
    )
    .child(
      side_action(
        "side-close",
        X,
        "关闭",
        true,
        cx.listener((this, _, _, cx) => this.close_side(parent, side, cx)),
      ),
    ),
  )
  .child(@ui.div().flex_1().min_h(0.0).flex_col().child(side.chat))
}
