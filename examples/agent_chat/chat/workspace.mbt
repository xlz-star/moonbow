// 主窗口（T3 Code 的组织方式）：左侧栏按项目分组列出线程，项目是一个文件夹；
// 中间是当前线程的对话；右侧是可开关的面板，分“改动”“详情”“旁聊”几页。新线程
// 开在项目目录里，或者开在新的 worktree 里（独立的分支和目录），也可以从最新的
// 回复分叉出来（见 `fork.mbt`）。拖动侧栏和面板的边缘改宽度。

///|
let sidebar_min : Float = 180.0

///|
let sidebar_max : Float = 420.0

///|
let panel_min : Float = 300.0

///|
let panel_max : Float = 960.0

///|
/// 侧栏里的项目：一个文件夹。
priv struct Project {
  /// 绝对路径
  path : String
  /// git 仓库的根目录；不是仓库或者还没查完时是 `None`
  mut repo : String?
  mut collapsed : Bool
}

///|
#derive(Eq)
priv enum PanelTab {
  Changes
  Details
  /// 只读查看的文件（打开了文件才有这一页）
  Files
  /// 这个线程的旁聊，见 `fork.mbt`
  Side
}

///|
/// 主窗口的根视图。每个线程是一个 agent 会话，各自一个子进程。
struct Workspace {
  /// 内置的 agent 和检测结果，见 `agents.mbt`
  agents : Array[AgentSpec]
  /// 新线程用的 agent 的编号：菜单里最近选的，存在 state.json 里
  mut agent : String
  projects : Array[Project]
  threads : Array[Thread]
  mut active : Int32
  thread_scroll : @ui.ScrollHandle
  mut sidebar_open : Bool
  mut sidebar_width : Float
  mut panel_open : Bool
  mut panel_width : Float
  mut panel_tab : PanelTab
  /// 打开了新线程菜单的项目
  mut thread_menu : Int32?
  /// 下一帧把输入焦点交给当前线程（新开的线程）
  mut focus_active : Bool
  /// 新线程沿用的设置项和权限档位
  prefs : Preferences
  /// 不显示的线程空闲多久（毫秒）后 agent 退出
  idle_timeout : Double
  /// 侧栏的分组方式
  mut group_mode : GroupMode
  /// 侧栏底部的“已归档”是否展开
  mut archive_open : Bool
  mut sidebar_tab : SidebarTab
  /// 鼠标正悬停着的线程行（显示“⋯”按钮）
  mut hovered : Thread?
  /// 这次鼠标移动里有线程行处理过：鼠标移到别处时据此清掉 `hovered`
  mut hover_hit : Bool
  /// 线程行上打开的右键菜单
  mut menu : ThreadMenu?
  /// 等用户确认的删除
  mut confirm : DeleteConfirm?
  /// 正在原地改标题的线程
  mut renaming : Rename?
  rename_input : @ui.Entity[@ui.TextInput]
  mut focus_rename : Bool
  palette : Palette
  mut focus_palette : Bool
  /// 侧栏文件页的过滤框和上一次的内容
  files_filter : @ui.Entity[@ui.TextInput]
  mut files_query : String
  /// 各工作目录的文件树
  trees : Map[String, FileTree]
  /// 右面板“文件”页里打开的文件
  mut file_view : FileView?
  /// 窗口左下角的提示
  mut toast : String?
  mut toast_timer : @ui.Timer?
  /// 本地时区相对 UTC 的偏移（毫秒），显示日期用
  tz_offset : Double
  /// 观察输入框和聊天的订阅已经建立（第一次渲染时建立，见 `Workspace::attach`）
  mut attached : Bool
  /// Dock 图标上显示的角标，见 `Workspace::sync_badge`
  mut badge : String
  /// 下一帧把输入焦点交给面板里选中的旁聊（新建的空旁聊）
  mut focus_side : Bool
}

///|
/// 打开项目 `dirs`（绝对路径，至少一个）和上次存下的项目、线程（见
/// `persist.mbt`）。第一个项目里有存下的线程时切到上次用的那个（agent 这时才
/// 启动并恢复会话），否则开新线程。内置的 agent 见 `agents.mbt`，`command` 是
/// omp 的启动命令；`agent` 是新线程用的 agent 的编号，没给时用上次选的。给了
/// `prompt` 时总是开新线程，会话建立后自动发出它。不显示的线程空闲
/// `idle_timeout` 毫秒后 agent 退出，再用时恢复会话。
pub fn Workspace::new(
  cx : @ui.Context[Workspace],
  command : Array[String],
  dirs : Array[String],
  prompt? : String,
  agent? : String,
  idle_timeout~ : Double = 600000.0,
) -> Workspace {
  let prefs = Preferences::new()
  let agents = builtin_agents(command)
  detect_agents(agents, @process.program_available)
  cx.app().bind_keys(workspace_bindings())
  let rename_style : @ui.TextInputStyle = {
    ..bare_input_style(),
    padding_x: 6.0,
    padding_y: 2.0,
    corner_radius: 4.0,
    border_width: 1.0,
    border_color: accent,
    focus_border_color: accent,
    background: surface,
  }
  let new_input = (
    placeholder : String,
    style : @ui.TextInputStyle,
    context : String,
  ) => {
    cx.new_entity(cx => {
      let input = @ui.TextInput::new(cx, placeholder~, style~)
      input.set_key_context(context, cx)
      input
    })
  }
  let palette_input = new_input(
    "搜索线程和命令",
    bare_input_style(),
    "Palette",
  )
  let files_filter = new_input("过滤文件", bare_input_style(), "")
  let workspace = {
    agents,
    agent: default_agent_id,
    projects: [],
    threads: [],
    active: 0,
    thread_scroll: @ui.ScrollHandle::new(),
    sidebar_open: true,
    sidebar_width: 260.0,
    panel_open: false,
    panel_width: 480.0,
    panel_tab: Changes,
    thread_menu: None,
    focus_active: false,
    prefs,
    idle_timeout,
    group_mode: ByProject,
    archive_open: false,
    sidebar_tab: Threads,
    hovered: None,
    hover_hit: false,
    menu: None,
    confirm: None,
    renaming: None,
    rename_input: new_input("标题", rename_style, "Rename"),
    focus_rename: false,
    palette: {
      input: palette_input,
      open: false,
      selected: 0,
      query: "",
      scroll: @ui.ScrollHandle::new(),
    },
    focus_palette: false,
    files_filter,
    files_query: "",
    trees: Map([]),
    file_view: None,
    badge: "",
    toast: None,
    toast_timer: None,
    tz_offset: local_tz_offset(),
    attached: false,
    focus_side: false,
  }
  let saved = load_state()
  if saved is Some(state) {
    workspace.group_mode = state.group
    workspace.archive_open = state.archive_open
    for project in state.projects {
      let index = workspace.add_project(project.0, cx)
      workspace.projects[index].collapsed = project.1
    }
  }
  workspace.agent = pick_default_agent(
    agents,
    match saved {
      Some(state) => state.agent
      None => None
    },
  )
  // 命令行指定的 agent 给第一个线程用，也记成默认的；不认识的编号开出的线程
  // 会说明原因
  let first_agent = match agent {
    Some(id) =>
      match find_agent(agents, id) {
        Some(spec) => {
          workspace.agent = id
          spec
        }
        None => AgentSpec::unknown(id)
      }
    None => workspace.agent_spec()
  }
  for dir in dirs {
    workspace.add_project(dir, cx) |> ignore
  }
  let first = workspace.add_project(dirs[0], cx)
  // 第一个项目里要切过去的线程，和它是不是上次用的那个（归档的不算）
  let mut reopen : (Int32, Bool)? = None
  if saved is Some(state) {
    for saved_thread in state.threads {
      // 主线程没了的旁聊（主线程没发过消息就没存）没有上下文可言，丢掉
      if saved_thread.side is Some((parent, _)) &&
        !state.threads.iter().any(other => other.id == parent) {
        continue
      }
      let project = workspace.add_project(saved_thread.project, cx)
      let spec = find_agent(agents, saved_thread.agent).unwrap_or(
        AgentSpec::unknown(saved_thread.agent),
      )
      let chat = cx.new_entity(cx => {
        Chat::restore(cx, spec, saved_thread, prefs, idle_timeout~)
      })
      let thread = workspace.add_thread(project, chat, cx)
      thread.custom_title = saved_thread.custom_title
      thread.pinned = saved_thread.pinned
      thread.archived = saved_thread.archived
      thread.last_active = saved_thread.last_active
      thread.unread = saved_thread.unread
      // 上次用的线程优先，没有时用这个项目最后一个线程
      if project == first &&
        !saved_thread.archived &&
        saved_thread.side is None &&
        !(reopen is Some((_, true))) {
        reopen = Some(
          (
            workspace.threads.length() - 1,
            state.active == Some(saved_thread.id),
          ),
        )
      }
    }
    // 旁聊开头的说明里要主线程的标题
    for thread in workspace.threads {
      if thread.chat.read(cx.app()).side is Some(side) &&
        workspace.thread_by_id(side.parent, cx.app()) is Some(parent) {
        side.parent_title = parent.display_title(cx.app())
      }
    }
  }
  match (reopen, prompt) {
    (Some((index, _)), None) => workspace.active = index
    _ => {
      let chat = cx.new_entity(cx => {
        Chat::new(
          cx,
          first_agent,
          workspace.projects[first].path,
          prefs,
          prompt?,
          idle_timeout~,
        )
      })
      workspace.add_thread(first, chat, cx) |> ignore
      workspace.active = workspace.threads.length() - 1
    }
  }
  workspace.threads[workspace.active].unread = false
  workspace.threads[workspace.active].chat.update(cx.app(), (chat, cx) => {
    chat.set_foreground(true, cx)
  })
  start_clock(cx)
  workspace
}

///|
/// 加入项目（已经有了就不重复加），返回它的下标；查一下它是不是 git 仓库。
fn Workspace::add_project(
  self : Workspace,
  path : String,
  cx : @ui.Context[Workspace],
) -> Int32 {
  let path = @host.slashes(path)
  let path = if path == "/" || (@host.drive_rooted(path) && path.length() == 3) {
    path
  } else {
    path.trim_end(chars="/").to_owned()
  }
  for i, project in self.projects {
    if project.path == path {
      return i
    }
  }
  let index = self.projects.length()
  self.projects.push({ path, repo: None, collapsed: false, })
  cx.spawn((this, app) => {
    let result = run_command(app, "git", ["rev-parse", "--show-toplevel"], path)
    guard result.code == 0 && result.out.get(0) is Some(root) else { return }
    this.update(app, (this, cx) => {
      this.projects[index].repo = Some(root)
      cx.notify()
    })
  })
  |> ignore
  index
}

///|
/// 用系统的文件夹选择框加项目，加好后在里面开一个线程。
fn pick_project(window : @ui.Window, cx : @ui.Context[Workspace]) -> Unit {
  let entity = cx.weak_entity()
  window.prompt_files(
    OpenFolder,
    (selection, _, app) => {
      entity.update(app, (this, cx) => {
        match selection {
          Selected([path, ..]) => {
            let index = this.add_project(path, cx)
            this.projects[index].collapsed = false
            this.open_thread(index, false, cx)
          }
          Unavailable =>
            this.show_toast("系统的文件选择框打不开", cx)
          Selected([]) | Cancelled => ()
        }
      })
    },
    title="选择项目文件夹",
  )
  |> ignore
}

///|
/// 登记线程，订阅它的事件：点了改动卡就打开面板的改动页，要存盘的状态变了
/// 就存盘，要分叉或开旁聊就交给 `fork_thread`、`start_side`，点了系统通知就切过去
/// （见 `Workspace::reveal`）；它每次刷新时，记最后活动的时间和未读（见
/// `Workspace::chat_changed`）。给了 `at` 时插在列表的这个位置，否则加在末尾。
fn Workspace::add_thread(
  self : Workspace,
  project : Int32,
  chat : @ui.Entity[Chat],
  cx : @ui.Context[Workspace],
  at? : Int32,
) -> Thread {
  let app = cx.app()
  let thread = Thread::new(
    project,
    chat,
    chat.read(app).activity(),
    wall_clock(),
  )
  match at {
    Some(index) => {
      self.threads.insert(index, thread)
      if self.active >= index {
        self.active += 1
      }
    }
    None => self.threads.push(thread)
  }
  thread.subscriptions.push(
    cx.subscribe(chat.read(app).events, (this, event, cx) => {
      match event {
        // 旁聊的改动在主线程的改动页里看，这里没有对应的页
        OpenChanges =>
          if chat.read(cx.app()).side is None {
            this.panel_open = true
            this.panel_tab = Changes
            this.sync_panel(cx)
            cx.notify()
          }
        OpenFile(path, line) => this.open_file(path, cx, line?)
        Changed => this.save(cx)
        Fork => this.fork_thread(thread, cx)
        Side(question) => this.start_side(thread, question, cx)
        Reveal => this.reveal(thread, cx)
      }
    }),
  )
  if self.attached {
    thread.subscriptions.push(
      cx.observe(chat, (this, _, cx) => this.chat_changed(thread, cx)),
    )
  }
  thread
}

///|
/// 在项目里开新线程（`worktree` 为真时开在新的 worktree 里），切换过去。
fn Workspace::open_thread(
  self : Workspace,
  project : Int32,
  worktree : Bool,
  cx : @ui.Context[Workspace],
) -> Unit {
  let spec = self.agent_spec()
  let path = self.projects[project].path
  let prefs = self.prefs
  let idle_timeout = self.idle_timeout
  let chat = cx.new_entity(cx => {
    Chat::new(cx, spec, path, prefs, worktree~, idle_timeout~)
  })
  self.add_thread(project, chat, cx) |> ignore
  self.thread_menu = None
  self.focus_active = true
  self.activate(self.threads.length() - 1, cx)
}

///|
fn Workspace::select(
  self : Workspace,
  index : Int32,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.activate(index, cx)
  // 输入焦点跟着线程走
  let app = cx.app()
  self.threads[index].chat.read(app).input
  .read(app)
  .focus_handle()
  .focus(window)
}

///|
/// 切换当前线程：它的 agent 没在运行时启动并恢复会话，原来的线程开始计空闲。
fn Workspace::activate(
  self : Workspace,
  index : Int32,
  cx : @ui.Context[Workspace],
) -> Unit {
  let app = cx.app()
  let previous = self.active
  self.active = index
  self.threads[index].unread = false
  self.sync_badge(cx)
  if previous != index {
    self.threads[previous].chat.update(app, (chat, cx) => {
      chat.set_foreground(false, cx)
    })
  }
  self.threads[index].chat.update(app, (chat, cx) => {
    chat.set_foreground(true, cx)
  })
  self.sync_panel(cx)
  self.save(cx)
  cx.notify()
}

///|
/// 切到 `thread`；它是旁聊时切到主线程，在右面板里选中它。
fn Workspace::reveal(
  self : Workspace,
  thread : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  let app = cx.app()
  let shown = match thread.chat.read(app).side {
    Some(side) => side.parent
    None => thread.chat.read(app).thread_id
  }
  for i, owner in self.threads {
    guard owner.chat.read(app).thread_id == shown else { continue }
    if physical_equal(owner, thread) {
      self.focus_active = true
    } else {
      owner.side_pick = Some(thread)
      self.panel_open = true
      self.panel_tab = Side
      self.focus_side = true
    }
    return self.activate(i, cx)
  }
}

///|
/// 把项目和线程存进 state.json（见 `persist.mbt`）。
fn Workspace::save(self : Workspace, cx : @ui.Context[Workspace]) -> Unit {
  self.sync_badge(cx)
  let app = cx.app()
  let threads = []
  for thread in self.threads {
    let project = self.projects[thread.project].path
    if thread.chat.read(app).saved(project) is Some(saved) {
      threads.push({
        ..saved,
        custom_title: thread.custom_title,
        pinned: thread.pinned,
        archived: thread.archived,
        last_active: thread.last_active,
        unread: thread.unread,
      })
    }
  }
  save_state({
    projects: self.projects.map(project => (project.path, project.collapsed)),
    threads,
    active: Some(self.threads[self.active].chat.read(app).thread_id),
    group: self.group_mode,
    archive_open: self.archive_open,
    agent: Some(self.agent),
  })
}

///|
/// 面板的状态变了（开关、换页、换线程）：告诉各线程面板是不是正显示着它的改动页
/// （只有那个线程去取改动），和旁聊是不是显示着（见 `Workspace::sync_sides`）。
fn Workspace::sync_panel(self : Workspace, cx : @ui.Context[Workspace]) -> Unit {
  let app = cx.app()
  for i, thread in self.threads {
    let visible = self.panel_open &&
      self.panel_tab == Changes &&
      i == self.active
    thread.chat.update(app, (chat, cx) => chat.set_diff_visible(visible, cx))
  }
  self.sync_sides(cx)
  cx.notify()
}

///|
pub impl @ui.Render for Workspace with fn render(self, window, cx) {
  self.attach(cx)
  let app = cx.app()
  let thread = self.threads[self.active]
  let state = thread.chat.read(app)
  if self.focus_active {
    self.focus_active = false
    state.input.read(app).focus_handle().focus(window)
  }
  if self.focus_side {
    self.focus_side = false
    if thread.side_pick is Some(side) {
      let input = side.chat.read(app).input
      input.read(app).focus_handle().focus(window)
    }
  }
  if self.focus_rename {
    self.focus_rename = false
    self.rename_input.read(app).focus_handle().focus(window)
  }
  if self.focus_palette {
    self.focus_palette = false
    self.palette.input.read(app).focus_handle().focus(window)
  }
  let root = @ui.div()
    .size_full()
    .flex_row()
    .bg(background)
    .text_color(text_primary)
    .text_size(14.0)
    .key_context("Workspace")
    .on_mouse_move(
      // 鼠标移到没有线程行的地方：清掉悬停的线程行
      cx.listener((this, _, _, cx) => {
        if !this.hover_hit && this.hovered is Some(_) {
          this.hovered = None
          cx.notify()
        }
        this.hover_hit = false
      }),
    )
    // 拖分隔线：宽度跟着鼠标走（侧栏从左边量起，右侧面板从右边量起）
    .on_drag_move(
      splitter_drag,
      cx.listener((this, e : @ui.DragMoveEvent[SplitterEdge], _, cx) => {
        let x = e.event.position.x
        match e.drag {
          Sidebar =>
            this.sidebar_width = (x - e.bounds.x)
              .max(sidebar_min)
              .min(sidebar_max)
          Panel =>
            this.panel_width = (e.bounds.x + e.bounds.width - x)
              .max(panel_min)
              .min(panel_max)
        }
        cx.notify()
      }),
    )
    .on_action(
      new_thread_action,
      cx.handler((this, window, cx) => this.perform(NewThread, window, cx)),
    )
    .on_action(
      new_worktree_action,
      cx.handler((this, window, cx) => {
        this.perform(NewWorktreeThread, window, cx)
      }),
    )
    .on_action(
      palette_action,
      cx.handler((this, _, cx) => {
        if this.palette.open {
          this.close_palette(cx)
        } else {
          this.open_palette(cx)
        }
      }),
    )
    .on_action(
      toggle_sidebar_action,
      cx.handler((this, window, cx) => this.perform(ToggleSidebar, window, cx)),
    )
    .on_action(
      toggle_panel_action,
      cx.handler((this, window, cx) => this.perform(TogglePanel, window, cx)),
    )
    .on_action(
      show_files_action,
      cx.handler((this, window, cx) => this.perform(ShowFiles, window, cx)),
    )
    .on_action(
      next_thread_action,
      cx.handler((this, window, cx) => this.select_step(1, window, cx)),
    )
    .on_action(
      previous_thread_action,
      cx.handler((this, window, cx) => this.select_step(-1, window, cx)),
    )
  for i, action in nth_thread_actions {
    root.on_action(
      action,
      cx.handler((this, window, cx) => this.select_nth(i, window, cx)),
    )
    |> ignore
  }
  // 浮层打开时 Esc 关浮层；没有浮层时不接管，留给对话区
  if self.palette.open ||
    self.menu is Some(_) ||
    self.confirm is Some(_) ||
    self.renaming is Some(_) {
    root.on_action(
      overlay_close_action,
      cx.handler((this, _, cx) => this.close_overlays(cx)),
    )
    |> ignore
  }
  if self.renaming is Some(_) {
    root.on_action(
      rename_commit_action,
      cx.handler((this, _, cx) => this.commit_rename(cx)),
    )
    |> ignore
  }
  if self.palette.open {
    root
    .on_action(
      palette_up_action,
      cx.handler((this, _, cx) => this.palette_move(-1, cx)),
    )
    .on_action(
      palette_down_action,
      cx.handler((this, _, cx) => this.palette_move(1, cx)),
    )
    .on_action(
      palette_accept_action,
      cx.handler((this, window, cx) => {
        this.palette_accept(this.palette.selected, window, cx)
      }),
    )
    |> ignore
  }
  if self.sidebar_open {
    root.child(self.sidebar(cx)).child(splitter("sidebar-resize", Sidebar))
    |> ignore
  }
  root.child(
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .h_full()
    .flex_col()
    .child(self.top_bar(thread, cx))
    .child(thread.chat),
  )
  |> ignore
  if self.panel_open {
    root
    .child(splitter("panel-resize", Panel))
    .child(self.panel(thread.chat, state, cx))
    |> ignore
  }
  if self.palette.open {
    root.child(self.palette_overlay(cx)) |> ignore
  }
  if self.confirm is Some(confirm) {
    root.child(confirm_overlay(confirm, cx)) |> ignore
  }
  if self.menu is Some(menu) {
    root.child(menu_overlay(menu, window, cx)) |> ignore
  }
  if self.toast is Some(message) {
    root.child(toast_overlay(message)) |> ignore
  }
  root.into_any()
}

///|
/// 侧栏里的项目：折叠箭头、文件夹名，右边是开新线程的按钮（git 仓库可以选
/// 开在新 worktree 里）。
fn Workspace::project_row(
  self : Workspace,
  index : Int32,
  project : Project,
  first : Bool,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let add = icon_button(
      "project-add-\{index}",
      Plus,
      "在 \{basename(project.path)} 里开新线程",
    )
    .size(22.0)
    .on_click(
      cx.listener((this, _, window, cx) => {
        this.thread_menu = if this.thread_menu == Some(index) {
          None
        } else {
          Some(index)
        }
        cx.notify()
        window.stop_propagation()
      }),
    )
  let wrapper = @ui.div().flex_none().child(add)
  if self.thread_menu == Some(index) {
    wrapper.child(@ui.deferred(self.thread_menu_card(index, cx))) |> ignore
  }
  @ui.div()
  .id("project-\{index}")
  .flex_none()
  .flex_row()
  .items_center()
  .gap(6.0)
  .h(30.0)
  .pl(6.0)
  .pr(4.0)
  .mt(if first { 0.0 } else { 8.0 })
  .rounded(6.0)
  .text_size(12.0)
  .text_color(text_subtle)
  .cursor_pointer()
  .hover(s => s.bg(surface_hover))
  .on_click(
    cx.listener((this, _, _, cx) => {
      this.projects[index].collapsed = !this.projects[index].collapsed
      this.save(cx)
      cx.notify()
    }),
  )
  .child(
    glyph(if project.collapsed { ChevronRight } else { ChevronDown }).size(13.0),
  )
  .child(glyph(Folder).size(14.0))
  .child(
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .truncate()
    .font_weight(600)
    .child(basename(project.path)),
  )
  .child(wrapper)
}

///|
/// 对话上方的标题栏：开关侧栏、项目 / 线程标题（点一下改标题）、分支、状态、用量、
/// 开关右面板。
fn Workspace::top_bar(
  self : Workspace,
  thread : Thread,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let chat = thread.chat.read(cx.app())
  let (status, status_color) = chat.status()
  let project = self.projects[thread.project]
  let editing = self.renaming is Some({ thread: target, in_top_bar: true, }) &&
    physical_equal(target, thread)
  let title = if editing {
    @ui.div()
    .flex_1()
    .min_w(120.0)
    .on_mouse_down_out(cx.listener((this, _, _, cx) => this.commit_rename(cx)))
    .child(self.rename_input)
  } else {
    @ui.div()
    .flex_1()
    .min_w(120.0)
    .flex_row()
    .child(
      @ui.div()
      .id("top-title")
      .min_w(0.0)
      .truncate()
      .font_weight(600)
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => this.begin_rename(thread, true, cx)),
      )
      .child(thread.display_title(cx.app())),
    )
  }
  let bar = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(8.0)
    .h(48.0)
    .px(10.0)
    .border_b(1.0)
    .border_color(border)
    .child(
      icon_button("toggle-sidebar", PanelLeft, "切换侧栏").on_click(
        cx.listener((this, _, _, cx) => {
          this.sidebar_open = !this.sidebar_open
          cx.notify()
        }),
      ),
    )
    .child(
      @ui.div()
      .flex_none()
      .text_color(text_subtle)
      .child("\{basename(project.path)} /"),
    )
    .child(title)
  if chat.branch() is Some(branch) {
    bar.child(
      @ui.div()
      .min_w(0.0)
      .flex_row()
      .items_center()
      .gap(4.0)
      .px(6.0)
      .h(22.0)
      .rounded(6.0)
      .bg(surface)
      .text_size(12.0)
      .text_color(text_muted)
      .child(glyph(GitBranch).size(12.0))
      .child(@ui.div().min_w(0.0).max_w(160.0).truncate().child(branch)),
    )
    |> ignore
  }
  bar.child(self.agent_tag(chat)) |> ignore
  bar
  .child(
    @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .text_size(12.0)
    .text_color(status_color)
    .child(@ui.div().size(7.0).rounded(3.5).bg(status_color))
    .child(status),
  )
  .child(
    @ui.div()
    .min_w(0.0)
    .truncate()
    .px(4.0)
    .text_size(12.0)
    .text_color(text_subtle)
    .child(usage_text(chat.transcript.usage())),
  )
  .child(
    icon_button("toggle-panel", PanelRight, "切换右面板").on_click(
      cx.listener((this, _, _, cx) => {
        this.panel_open = !this.panel_open
        this.sync_panel(cx)
        cx.notify()
      }),
    ),
  )
}

///|
/// 右面板：上面切换“改动”“详情”，打开了文件时还有“文件”页。
fn Workspace::panel(
  self : Workspace,
  entity : @ui.Entity[Chat],
  chat : Chat,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let tab = (id : String, label : String, value : PanelTab) => {
    segment(
      id,
      label,
      self.panel_tab == value,
      cx.listener((this, _, _, cx) => {
        this.panel_tab = value
        this.sync_panel(cx)
        cx.notify()
      }),
    )
  }
  let content = match self.panel_tab {
    Changes => diff_panel(entity, chat)
    Details => details(chat)
    Files =>
      match self.file_view {
        Some(view) => file_page_view(view, cx)
        None => hint_text("在侧栏的文件列表里点一个文件查看")
      }
    Side => self.side_panel(self.threads[self.active], cx)
  }
  let tabs = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .h(48.0)
    .pl(12.0)
    .pr(10.0)
    .border_b(1.0)
    .border_color(border)
    .child(tab("tab-changes", "改动", Changes))
    .child(tab("tab-details", "详情", Details))
    .child(tab("tab-side", "旁聊", Side))
  if self.file_view is Some(_) {
    tabs.child(tab("tab-files", "文件", Files)) |> ignore
  }
  @ui.div()
  .flex_none()
  .w(self.panel_width)
  .h_full()
  .flex_col()
  .bg(panel_bg)
  .child(
    tabs
    .child(@ui.div().flex_1())
    .child(
      icon_button("close-panel", X, "关闭右面板").on_click(
        cx.listener((this, _, _, cx) => {
          this.panel_open = false
          this.sync_panel(cx)
          cx.notify()
        }),
      ),
    ),
  )
  .child(content)
}

///|
/// 详情页：agent、状态、工作目录、分支、会话、上下文用量。
fn details(chat : Chat) -> @ui.Div {
  let (status, _) = chat.status()
  let usage = usage_text(chat.transcript.usage())
  let page = @ui.div()
    .flex_col()
    .gap(16.0)
    .p(16.0)
    .child(detail("Agent", chat.agent))
    .child(detail("状态", status))
    .child(detail("工作目录", chat.cwd))
  if chat.repo is Repo({ worktree: Some(worktree), .. }) {
    page
    .child(detail("分支", worktree.branch))
    .child(detail("起点", worktree.base))
    |> ignore
  }
  page
  .child(detail("会话", chat.session.unwrap_or("未建立")))
  .child(detail("上下文", if usage.is_empty() { "—" } else { usage }))
}

///|
fn detail(label : String, value : String) -> @ui.Div {
  @ui.div()
  .flex_col()
  .gap(4.0)
  .child(@ui.div().text_size(11.0).text_color(text_subtle).child(label))
  .child(@ui.div().text_size(13.0).line_height(18.0).child(value))
}

///|
/// 拖的是哪条分隔线：拖动的载荷。
priv enum SplitterEdge {
  Sidebar
  Panel
}

///|
let splitter_drag : @ui.DragType[SplitterEdge] = @ui.DragType::new()

///|
/// 竖直分隔线：1 px 的线，两侧各 3 px 也能拖。拖动的区域置顶绘制，盖在两边
/// 的内容上；拖动时工作区的 `on_drag_move` 按鼠标位置改宽度。
fn splitter(id : String, edge : SplitterEdge) -> @ui.Div {
  @ui.div()
  .flex_none()
  .w(1.0)
  .h_full()
  .bg(border)
  .child(
    @ui.deferred(
      @ui.div()
      .id(id)
      .absolute()
      .top(0.0)
      .bottom(0.0)
      .left(-3.0)
      .w(7.0)
      .cursor(ResizeColumn)
      .on_drag(splitter_drag, edge, (_, _, _, app) => @ui.Empty::view(app)),
    ),
  )
}

///|
/// 装饰用的图标：旁边有文字，或者所在的按钮有名字，读屏跳过它。
fn glyph(name : @icons.IconName) -> @ui.Svg {
  @icons.icon(name).decorative()
}

///|
/// 方形的图标按钮，悬停时加底色。`label` 给读屏念。
fn icon_button(id : String, icon : @icons.IconName, label : String) -> @ui.Div {
  @ui.div()
  .id(id)
  .a11y_label(label)
  .flex_none()
  .flex_row()
  .items_center()
  .justify_center()
  .size(28.0)
  .rounded(6.0)
  .text_color(text_muted)
  .cursor_pointer()
  .hover(s => s.bg(surface_hover))
  .child(glyph(icon))
}

///|
/// 路径的最后一段。
fn basename(path : String) -> String {
  let path = @host.slashes(path)
  let trimmed = path.trim_end(chars="/")
  match trimmed.rev_find("/") {
    Some(i) => trimmed.clamped_view(start=i + 1).to_owned()
    None => if trimmed.is_empty() { path } else { trimmed.to_owned() }
  }
}
