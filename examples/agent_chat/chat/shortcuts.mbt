// 工作区的快捷键和命令：Cmd+N 新线程、Cmd+Shift+N 新 worktree 线程、Cmd+K 命令
// 面板、Cmd+B 开关侧栏、Cmd+Option+B 开关右面板、Cmd+1…9 切到侧栏里第 n 个线程、
// Ctrl+Tab / Ctrl+Shift+Tab 下一个 / 上一个线程、Cmd+Shift+E 文件列表。命令面板里
// 的命令和这些快捷键用同一套 `Command`。
// Windows 和 Linux 上使用 Ctrl 代替 Cmd，Alt 代替 Option。

///|
let command_modifier : String = if @host.MACOS { "cmd" } else { "ctrl" }

///|
let command_enter_label : String = if @host.MACOS {
  "⌘回车"
} else {
  "Ctrl+回车"
}

///|
let new_thread_action : @ui.Action = @ui.action("workspace::new_thread")

///|
let new_worktree_action : @ui.Action = @ui.action("workspace::new_worktree")

///|
let palette_action : @ui.Action = @ui.action("workspace::palette")

///|
let toggle_sidebar_action : @ui.Action = @ui.action("workspace::toggle_sidebar")

///|
let toggle_panel_action : @ui.Action = @ui.action("workspace::toggle_panel")

///|
let show_files_action : @ui.Action = @ui.action("workspace::show_files")

///|
let next_thread_action : @ui.Action = @ui.action("workspace::next_thread")

///|
let previous_thread_action : @ui.Action = @ui.action(
  "workspace::previous_thread",
)

///|
/// Cmd+1 … Cmd+9：侧栏里第 1 … 9 个线程。
let nth_thread_actions : Array[@ui.Action] = Array::makei(9, i => {
  @ui.action("workspace::thread_\{i + 1}")
})

///|
/// 菜单、重命名、命令面板和删除确认打开时的 Esc。
let overlay_close_action : @ui.Action = @ui.action("workspace::overlay_close")

///|
let rename_commit_action : @ui.Action = @ui.action("workspace::rename_commit")

///|
let palette_up_action : @ui.Action = @ui.action("workspace::palette_up")

///|
let palette_down_action : @ui.Action = @ui.action("workspace::palette_down")

///|
let palette_accept_action : @ui.Action = @ui.action("workspace::palette_accept")

///|
/// 工作区的按键绑定。快捷键挂在 `Workspace` 上下文（根视图）上，焦点在对话区、
/// 输入框里都生效；重命名和命令面板的输入框分别挂 `Rename`、`Palette` 上下文，
/// 回车、Esc、上下键先给它们。
fn workspace_bindings() -> Array[@ui.KeyBinding] {
  let bindings = [
    ("\{command_modifier}-n", new_thread_action),
    ("\{command_modifier}-shift-n", new_worktree_action),
    ("\{command_modifier}-k", palette_action),
    ("\{command_modifier}-b", toggle_sidebar_action),
    ("\{command_modifier}-alt-b", toggle_panel_action),
    ("\{command_modifier}-shift-e", show_files_action),
    ("ctrl-tab", next_thread_action),
    ("ctrl-shift-tab", previous_thread_action),
  ].map(entry => @ui.KeyBinding::new(entry.0, entry.1, context="Workspace"))
  for i, action in nth_thread_actions {
    bindings.push(
      @ui.KeyBinding::new(
        "\{command_modifier}-\{i + 1}",
        action,
        context="Workspace",
      ),
    )
  }
  bindings.push(
    @ui.KeyBinding::new("escape", overlay_close_action, context="Workspace"),
  )
  bindings.push(
    @ui.KeyBinding::new("enter", rename_commit_action, context="Rename"),
  )
  bindings.push(
    @ui.KeyBinding::new("escape", overlay_close_action, context="Rename"),
  )
  bindings.push(@ui.KeyBinding::new("up", palette_up_action, context="Palette"))
  bindings.push(
    @ui.KeyBinding::new("down", palette_down_action, context="Palette"),
  )
  bindings.push(
    @ui.KeyBinding::new("enter", palette_accept_action, context="Palette"),
  )
  bindings.push(
    @ui.KeyBinding::new("escape", overlay_close_action, context="Palette"),
  )
  bindings
}

///|
/// 命令面板里的命令，也是快捷键的去处。
priv enum Command {
  NewThread
  NewWorktreeThread
  ToggleSidebar
  TogglePanel
  ShowFiles
  AddProject
}

///|
let all_commands : Array[Command] = [
  NewThread,
  NewWorktreeThread,
  ToggleSidebar,
  TogglePanel,
  ShowFiles,
  AddProject,
]

///|
fn Command::label(self : Command) -> String {
  match self {
    NewThread => "新线程"
    NewWorktreeThread => "新 worktree 线程"
    ToggleSidebar => "切换侧栏"
    TogglePanel => "切换右面板"
    ShowFiles => "显示文件列表"
    AddProject => "添加项目"
  }
}

///|
fn Command::icon(self : Command) -> @icons.IconName {
  match self {
    NewThread => MessageSquarePlus
    NewWorktreeThread => GitBranch
    ToggleSidebar => PanelLeft
    TogglePanel => PanelRight
    ShowFiles => FolderTree
    AddProject => FolderPlus
  }
}

///|
/// 快捷键的显示文字，没有快捷键时为空。
fn Command::shortcut(self : Command) -> String {
  match self {
    NewThread => if @host.MACOS { "⌘N" } else { "Ctrl+N" }
    NewWorktreeThread => if @host.MACOS { "⇧⌘N" } else { "Ctrl+Shift+N" }
    ToggleSidebar => if @host.MACOS { "⌘B" } else { "Ctrl+B" }
    TogglePanel => if @host.MACOS { "⌥⌘B" } else { "Ctrl+Alt+B" }
    ShowFiles => if @host.MACOS { "⇧⌘E" } else { "Ctrl+Shift+E" }
    AddProject => ""
  }
}

///|
/// 执行命令。
fn Workspace::perform(
  self : Workspace,
  command : Command,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.menu = None
  match command {
    NewThread => self.open_thread(self.threads[self.active].project, false, cx)
    NewWorktreeThread => {
      let project = self.threads[self.active].project
      if self.projects[project].repo is Some(_) {
        self.open_thread(project, true, cx)
      } else {
        self.show_toast(
          "\{basename(self.projects[project].path)} 不是 git 仓库，不能开 worktree 线程",
          cx,
        )
      }
    }
    ToggleSidebar => {
      self.sidebar_open = !self.sidebar_open
      cx.notify()
    }
    TogglePanel => {
      self.panel_open = !self.panel_open
      self.sync_panel(cx)
      cx.notify()
    }
    ShowFiles => self.show_files(window, cx)
    AddProject => pick_project(window, cx)
  }
}

///|
/// 切到侧栏里第 `n`（从 0 数）个线程；没有那么多时什么都不做。
fn Workspace::select_nth(
  self : Workspace,
  n : Int32,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  let order = self.visible_threads(cx.app())
  if n < order.length() {
    self.select(order[n], window, cx)
  }
}

///|
/// 切到侧栏里的下一个（`delta` 为 1）或上一个（-1）线程，到头后绕回另一端；当前
/// 线程不在列表里（归档的）时从头（或尾）开始。
fn Workspace::select_step(
  self : Workspace,
  delta : Int32,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  let order = self.visible_threads(cx.app())
  guard !order.is_empty() else { return }
  let mut position = -1
  for i, t in order {
    if t == self.active {
      position = i
      break
    }
  }
  let target = if position < 0 {
    if delta > 0 {
      0
    } else {
      order.length() - 1
    }
  } else {
    (position + delta + order.length()) % order.length()
  }
  self.select(order[target], window, cx)
}
