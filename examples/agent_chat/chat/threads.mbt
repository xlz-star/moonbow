// 线程的管理：分组、最后活动时间、未读、置顶、归档、重命名和删除。界面在
// `sidebar.mbt`，快捷键和命令在 `shortcuts.mbt`。

///|
/// 墙钟时间（毫秒，1970 年起），线程的最后活动时间用它。
fn wall_clock() -> Double {
  @env.now().to_double()
}

///|
/// 侧栏里线程的分组方式。
#derive(Eq)
priv enum GroupMode {
  /// 按项目分组（默认）
  ByProject
  /// 按状态分组：需要你处理、运行中、已完成、其它
  ByStatus
}

///|
/// 存进 state.json 的名字。
fn GroupMode::name(self : GroupMode) -> String {
  match self {
    ByProject => "project"
    ByStatus => "status"
  }
}

///|
/// 读 state.json 里的名字；没有或者不认识时按项目分组（旧文件没有这个字段）。
fn GroupMode::parse(name : String?) -> GroupMode {
  match name {
    Some("status") => ByStatus
    _ => ByProject
  }
}

///|
/// “按状态”分组时线程所在的组。
priv enum ThreadGroup {
  /// 要审批，或者出错了：需要你处理
  Attention
  /// 正在运行
  Running
  /// 做完了
  Done
  /// 其它：还没开始对话、agent 已退出
  Other
}

///|
fn ThreadGroup::index(self : ThreadGroup) -> Int32 {
  match self {
    Attention => 0
    Running => 1
    Done => 2
    Other => 3
  }
}

///|
let thread_groups : Array[ThreadGroup] = [Attention, Running, Done, Other]

///|
fn ThreadGroup::label(self : ThreadGroup) -> String {
  match self {
    Attention => "需要你处理"
    Running => "运行中"
    Done => "已完成"
    Other => "其它"
  }
}

///|
fn ThreadGroup::icon(self : ThreadGroup) -> @icons.IconName {
  match self {
    Attention => ShieldExclamationPoint
    Running => LoaderCircle
    Done => CircleCheck
    Other => MessageSquare
  }
}

///|
/// 线程属于哪一组，按侧栏的线程状态（`Chat::status_kind`）分：要审批、在问你、
/// 出错的要你处理；正在回复或者在建 worktree 的是运行中；其余有过 agent 回复的
/// 是已完成，没有的（新线程、正常退出）是其它。
fn Chat::attention(self : Chat) -> ThreadGroup {
  match self.status_kind() {
    NeedsApproval | WaitingReply | Failed => Attention
    Preparing | Running(_) => Running
    Exited => Other
    New | Connecting | Stopped | Done =>
      if self.transcript.entries().iter().any(e => e.kind is Agent) {
        Done
      } else {
        Other
      }
  }
}

///|
/// 同步 Dock 图标的角标：没归档的线程里未读的和等审批的有几个；没有时不显示。
fn Workspace::sync_badge(self : Workspace, cx : @ui.Context[Workspace]) -> Unit {
  let app = cx.app()
  let mut count = 0
  for thread in self.threads {
    let chat = thread.chat.read(app)
    // 旁聊不在侧栏里，不算未读，只有等审批的才提醒
    let unread = thread.unread && chat.side is None
    if !thread.archived && (unread || chat.permission is Some(_)) {
      count += 1
    }
  }
  let badge = if count > 0 { count.to_string() } else { "" }
  if badge != self.badge {
    self.badge = badge
    app.set_dock_badge(badge)
  }
}

// ---- 相对时间 ----

///|
let day_ms : Double = 86400000.0

///|
/// 公历日期（年、月、日），参数是 1970-01-01 起的天数。
fn civil_from_days(days : Int32) -> (Int32, Int32, Int32) {
  let z = days + 719468
  let era = (if z >= 0 { z } else { z - 146096 }) / 146097
  let doe = z - era * 146097
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  (yoe + era * 400 + (if m <= 2 { 1 } else { 0 }), m, d)
}

///|
/// 时间戳（毫秒）在时区 `tz`（毫秒，东八区是 +28800000）里的公历日期。
fn date_of(time : Double, tz : Double) -> (Int32, Int32, Int32) {
  civil_from_days(((time + tz) / day_ms).floor().to_int())
}

///|
/// 线程最后活动的时间（`then`，墙钟毫秒）相对 `now` 怎么显示：刚刚、3 分钟前、
/// 2 小时前、昨天、3 天前，一周以上显示日期（不是今年的带上年份）。`then` 没有
/// 记录（0）时为空。`tz` 是本地时区相对 UTC 的偏移，只用在日期上。
fn relative_time(now : Double, then : Double, tz~ : Double = 0.0) -> String {
  if then <= 0.0 {
    return ""
  }
  let minutes = ((now - then) / 60000.0).floor().to_int()
  if minutes < 1 {
    return "刚刚"
  }
  if minutes < 60 {
    return "\{minutes} 分钟前"
  }
  let hours = minutes / 60
  if hours < 24 {
    return "\{hours} 小时前"
  }
  let days = hours / 24
  if days < 2 {
    return "昨天"
  }
  if days < 7 {
    return "\{days} 天前"
  }
  let (year, month, day) = date_of(then, tz)
  if year == date_of(now, tz).0 {
    "\{month}月\{day}日"
  } else {
    "\{year}年\{month}月\{day}日"
  }
}

///|
/// 当前本地时区的 UTC 偏移（毫秒）。
extern "C" fn local_tz_offset() -> Double = "agent_chat_local_tz_offset"

// ---- 活动和未读 ----

///|
/// 线程的一次状态快照：用来看后台有没有结束一轮、来了审批请求，以及什么时候有过
/// 活动。
#derive(Eq)
priv struct Activity {
  /// 结束了的轮数
  finished : Int32
  /// 聊天记录的条数
  entries : Int32
  /// 正在回复（或者在建 worktree）
  busy : Bool
  /// 有等着用户选的审批请求
  permission : Bool
  /// 正在回放恢复的会话：聊天记录是补出来的，不算新活动
  replaying : Bool
}

///|
fn Chat::activity(self : Chat) -> Activity {
  let turns = self.transcript.turns()
  let count = turns.length()
  // 只有最后一轮可能没结束
  let finished = if count > 0 && turns[count - 1].duration is None {
    count - 1
  } else {
    count
  }
  {
    finished,
    entries: self.transcript.entries().length(),
    busy: self.phase is (Prompting | Preparing),
    permission: self.permission is Some(_),
    replaying: !(self.replay is Live),
  }
}

///|
/// 从 `before` 到现在，有没有值得用户来看一眼的事：结束了一轮，或者来了新的审批
/// 请求。回放期间的变化不算。
fn Activity::needs_attention_since(self : Activity, before : Activity) -> Bool {
  !self.replaying &&
  !before.replaying &&
  (self.finished > before.finished || (self.permission && !before.permission))
}

///|
/// 侧栏里一个线程：属于哪个项目，对应的聊天，以及侧栏自己记的状态。
priv struct Thread {
  /// 所在项目的下标
  project : Int32
  chat : @ui.Entity[Chat]
  /// 用户改的标题，优先于自动标题
  mut custom_title : String?
  mut pinned : Bool
  mut archived : Bool
  /// 最后活动的时间（墙钟，毫秒），0 是没有记录
  mut last_active : Double
  /// 后台结束了一轮（或来了审批请求）而用户还没看过
  mut unread : Bool
  /// 上次观察到的状态
  mut activity : Activity
  /// 对聊天的订阅（事件、通知），线程删除时取消
  subscriptions : Array[@ui.Subscription]
  /// 面板的“旁聊”页里选中的旁聊（这个线程的旁聊之一）
  mut side_pick : Thread?
}

///|
fn Thread::new(
  project : Int32,
  chat : @ui.Entity[Chat],
  activity : Activity,
  now : Double,
) -> Thread {
  {
    project,
    chat,
    custom_title: None,
    pinned: false,
    archived: false,
    last_active: now,
    unread: false,
    activity,
    subscriptions: [],
    side_pick: None,
  }
}

///|
/// 侧栏和标题栏里显示的标题：用户改的优先。
fn Thread::display_title(self : Thread, app : @ui.App) -> String {
  match self.custom_title {
    Some(title) => title
    None => self.chat.read(app).title()
  }
}

///|
/// 记下线程的新状态 `activity`：有变化时更新最后活动时间；线程不是用户正看着的
/// （`viewing` 为假）而结束了一轮、来了审批请求时标成未读。返回有没有变化。
fn Thread::observe(
  self : Thread,
  activity : Activity,
  now : Double,
  viewing~ : Bool,
) -> Bool {
  let before = self.activity
  if activity == before {
    return false
  }
  self.activity = activity
  if !activity.replaying && !before.replaying {
    self.last_active = now
  }
  if !viewing && activity.needs_attention_since(before) {
    self.unread = true
  }
  true
}

// ---- 分组 ----

///|
/// 分组用到的线程信息。
priv struct ThreadInfo {
  project : Int32
  pinned : Bool
  archived : Bool
  group : ThreadGroup
  last_active : Double
  /// 是旁聊：不出现在侧栏里
  side : Bool
}

///|
priv enum SectionKind {
  Pinned
  Project(Int32)
  Status(ThreadGroup)
  Archived
}

///|
/// 侧栏里的一组：线程在 `infos` 里的下标，按显示的顺序。
priv struct Section {
  kind : SectionKind
  threads : Array[Int32]
}

///|
/// 把线程分成侧栏里的各组：置顶的在最上面，归档的在最下面；其余按项目（每个项目
/// 一组，没有线程也留着）或者按状态（空的组不列）。按项目时保持线程原来的顺序；
/// 置顶、归档和按状态的组里最近活动的在前。
fn build_sections(
  infos : Array[ThreadInfo],
  mode : GroupMode,
  projects : Int32,
) -> Array[Section] {
  let pinned = []
  let archived = []
  let by_project : Array[Array[Int32]] = Array::makei(projects, _ => [])
  let by_status : Array[Array[Int32]] = thread_groups.map(_ => [])
  for i, info in infos {
    // 旁聊不在侧栏里，由主线程的“旁聊”页显示
    if info.side {
      continue
    }
    if info.archived {
      archived.push(i)
    } else if info.pinned {
      pinned.push(i)
    } else {
      match mode {
        ByProject => by_project[info.project].push(i)
        ByStatus => by_status[info.group.index()].push(i)
      }
    }
  }
  let recent = (list : Array[Int32]) => {
    list.sort_by((a, b) => {
      let order = infos[b].last_active.compare(infos[a].last_active)
      if order != 0 {
        order
      } else {
        a.compare(b)
      }
    })
    list
  }
  let sections = []
  if !pinned.is_empty() {
    sections.push({ kind: Pinned, threads: recent(pinned), })
  }
  match mode {
    ByProject =>
      for p, threads in by_project {
        sections.push({ kind: Project(p), threads, })
      }
    ByStatus =>
      for group in thread_groups {
        let threads = by_status[group.index()]
        if !threads.is_empty() {
          sections.push({ kind: Status(group), threads: recent(threads), })
        }
      }
  }
  if !archived.is_empty() {
    sections.push({ kind: Archived, threads: recent(archived), })
  }
  sections
}

///|
fn Workspace::thread_infos(
  self : Workspace,
  app : @ui.App,
) -> Array[ThreadInfo] {
  self.threads.map(thread => {
    project: thread.project,
    pinned: thread.pinned,
    archived: thread.archived,
    group: thread.chat.read(app).attention(),
    side: thread.chat.read(app).side is Some(_),
    last_active: thread.last_active,
  })
}

///|
fn Workspace::sections(self : Workspace, app : @ui.App) -> Array[Section] {
  build_sections(
    self.thread_infos(app),
    self.group_mode,
    self.projects.length(),
  )
}

///|
/// 侧栏里看得到的线程（线程下标），按显示的顺序：不含归档的和折叠起来的项目里
/// 的。Cmd+数字和 Ctrl+Tab 按这个顺序切换。
fn Workspace::visible_threads(self : Workspace, app : @ui.App) -> Array[Int32] {
  let order = []
  for section in self.sections(app) {
    match section.kind {
      Archived => ()
      Project(p) if self.projects[p].collapsed => ()
      _ => order.append(section.threads)
    }
  }
  order
}

///|
/// 线程在列表里的下标。
fn Workspace::index_of(self : Workspace, thread : Thread) -> Int32? {
  for i, other in self.threads {
    if physical_equal(other, thread) {
      return Some(i)
    }
  }
  None
}

// ---- 观察聊天 ----

///|
/// 建立对输入框和各线程聊天的观察。要等工作区建好之后（第一次渲染）才建：创建
/// 输入框、聊天时排队的通知在构造结束时处理，那时观察者还不能更新工作区。
fn Workspace::attach(self : Workspace, cx : @ui.Context[Workspace]) -> Unit {
  guard !self.attached else { return }
  self.attached = true
  cx.observe(self.palette.input, (this, _, cx) => this.palette_input_changed(cx))
  |> ignore
  cx.observe(self.files_filter, (this, _, cx) => this.files_filter_changed(cx))
  |> ignore
  for thread in self.threads {
    thread.subscriptions.push(
      cx.observe(thread.chat, (this, _, cx) => this.chat_changed(thread, cx)),
    )
  }
}

///|
/// 聊天通知了：记下最后活动的时间；后台的线程结束了一轮或者来了审批请求就标成
/// 未读。
fn Workspace::chat_changed(
  self : Workspace,
  thread : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  let before = thread.activity
  let chat = thread.chat.read(cx.app())
  let activity = chat.activity()
  let viewing = self.active < self.threads.length() &&
    physical_equal(self.threads[self.active], thread)
  guard thread.observe(activity, wall_clock(), viewing~) else { return }
  self.sync_badge(cx)
  // 当前线程做完了一轮：文件的状态（改过哪些）可能变了
  if viewing && activity.finished > before.finished {
    self.refresh_files(cx, reload_list=false)
  }
  cx.notify()
}

// ---- 置顶、归档 ----

///|
fn Workspace::toggle_pin(
  self : Workspace,
  thread : Thread,
  cx : @ui.Context[Workspace],
) -> Unit {
  thread.pinned = !thread.pinned
  self.save(cx)
  cx.notify()
}

///|
/// 归档：agent 退出（回复到一半的先结束这一轮），线程移到“已归档”里；归档的是
/// 当前线程时切到相邻的线程。取消归档只是放回主列表。
fn Workspace::set_archived(
  self : Workspace,
  thread : Thread,
  archived : Bool,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.index_of(thread) is Some(index) else { return }
  guard thread.archived != archived else { return }
  // 旁聊跟着主线程归档、取消归档
  let sides = self.sides_of(thread, cx.app())
  if !archived {
    thread.archived = false
    for side in sides {
      side.archived = false
    }
    self.save(cx)
    cx.notify()
    return
  }
  let next = if index == self.active {
    self.neighbor(index, cx.app())
  } else {
    None
  }
  thread.archived = true
  thread.pinned = false
  thread.side_pick = None
  thread.chat.update(cx.app(), (chat, cx) => chat.shut_down(cx))
  for side in sides {
    side.archived = true
    side.chat.update(cx.app(), (chat, cx) => chat.shut_down(cx))
  }
  if index == self.active {
    self.switch_after_removal(index, next, thread.project, cx)
  } else {
    self.save(cx)
    cx.notify()
  }
}

///|
/// 线程 `index` 去掉（归档或删除）之后切到哪个线程：显示顺序里它的下一个，没有
/// 就前一个，再没有就任意一个没归档的（比如折叠起来的项目里的）。都没有时是
/// `None`。
fn Workspace::neighbor(
  self : Workspace,
  index : Int32,
  app : @ui.App,
) -> Int32? {
  let order = self.visible_threads(app)
  let mut position = -1
  for i, t in order {
    if t == index {
      position = i
      break
    }
  }
  if position + 1 < order.length() {
    return Some(order[position + 1])
  }
  if position > 0 {
    return Some(order[position - 1])
  }
  for i, thread in self.threads {
    if i != index && !thread.archived && thread.chat.read(app).side is None {
      return Some(i)
    }
  }
  None
}

///|
/// 当前线程（`index`）归档或删除之后：切到 `next`（它在原来的列表里的下标）；
/// 一个都没有时在 `project` 里开新线程。`index` 还在列表里（归档）或者已经去掉
/// （删除，`removed` 为真）都行。
fn Workspace::switch_after_removal(
  self : Workspace,
  index : Int32,
  next : Int32?,
  project : Int32,
  cx : @ui.Context[Workspace],
  removed~ : Bool = false,
) -> Unit {
  match next {
    Some(next) => {
      // 去掉线程之后，后面的下标往前挪一位
      let next = if removed && next > index { next - 1 } else { next }
      self.focus_active = true
      // 当前线程已经不在列表里时，`activate` 不能再对它调用 `set_foreground`
      if removed {
        self.active = next
      }
      self.activate(next, cx)
    }
    None => self.open_thread(project, false, cx)
  }
}

// ---- 重命名 ----

///|
/// 正在原地改标题的线程，以及输入框在侧栏里还是顶栏里。
priv struct Rename {
  thread : Thread
  in_top_bar : Bool
}

///|
fn Workspace::begin_rename(
  self : Workspace,
  thread : Thread,
  in_top_bar : Bool,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.menu = None
  self.renaming = Some({ thread, in_top_bar, })
  let title = thread.display_title(cx.app())
  self.rename_input.update(cx.app(), (input, cx) => input.set_text(title, cx))
  self.focus_rename = true
  cx.notify()
}

///|
/// 回车保存：空标题回到自动标题。
fn Workspace::commit_rename(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.renaming is Some({ thread, .. }) else { return }
  self.renaming = None
  let text = self.rename_input.read(cx.app()).text().trim().to_owned()
  thread.custom_title = if text.is_empty() { None } else { Some(text) }
  self.focus_active = true
  self.save(cx)
  cx.notify()
}

///|
fn Workspace::cancel_rename(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.renaming is Some(_) else { return }
  self.renaming = None
  self.focus_active = true
  cx.notify()
}

// ---- 删除 ----

///|
/// 等用户确认的删除。
priv struct DeleteConfirm {
  thread : Thread
  /// 同时删除 worktree 和分支（只有开在 worktree 里的线程有这个选项）
  mut remove_worktree : Bool
  /// 删掉这个线程后，还有几个别的线程在用它的 worktree（分叉出来的线程和原线程
  /// 共用一个）：不是 0 时不能删 worktree 和分支
  shared : Int32
}

///|
/// 清理脚本：`sh -c 脚本 sh <临时 index> <worktree 目录> <分支>`。删临时 index；
/// 给了 worktree 目录时删 worktree 再删分支，分支删不掉（比如 worktree 还在用）
/// 才算失败。
let dispose_script : String =
  #|rm -f "$1"
  #|[ -z "$2" ] && exit 0
  #|git worktree remove --force "$2" 2>/dev/null
  #|git worktree prune
  #|git branch -D "$3" >/dev/null

///|
/// 线程删掉：agent 立刻结束；排在 git 任务之后删除临时 index，要求时再删 worktree
/// 和分支，做完后释放聊天。失败时用 `report` 说明原因。
fn Chat::dispose(
  self : Chat,
  project : String,
  remove_worktree : Bool,
  report : (String) -> Unit,
  cx : @ui.Context[Chat],
) -> Unit {
  if self.child is Some(child) {
    self.child = None
    child.kill()
  }
  self.phase = Idle
  self.pending.clear()
  self.permission = None
  self.queue.clear()
  self.queued = None
  self.sending = None
  if self.idle_timer is Some(timer) {
    timer.cancel()
    self.idle_timer = None
  }
  // 排队没开始的 git 任务不再做
  self.git_jobs.clear()
  let (root, branch) = match self.repo {
    Repo({ root, worktree: Some(worktree), .. }) if remove_worktree =>
      (root, worktree.branch)
    _ => ("", "")
  }
  let index = "\{data_dir()}/indexes/\{self.thread_id}"
  let entity = cx.entity()
  self.git_queue(
    GitJob((_, app) => {
      let result = run_command(
        app,
        "/bin/sh",
        ["-c", dispose_script, "sh", index, root, branch],
        project,
      )
      if result.code != 0 {
        report(
          "删除 worktree 的分支 \{branch} 失败：\{result.message()}",
        )
      }
      // 这个任务属于要释放的聊天，等它结束再释放
      app.after(0.0, app => app.release(entity)) |> ignore
    }),
    cx,
  )
}

///|
/// 删除线程：结束它的 agent，从列表和 state.json 去掉，删它的临时 index；它的
/// 旁聊一起删。`remove_worktree` 时再删 worktree 和分支，别的线程（分叉出来的）
/// 还在用同一个 worktree 时不删。删掉的是当前线程时切到相邻的线程，一个都不剩时
/// 开新线程。
fn Workspace::delete_thread(
  self : Workspace,
  thread : Thread,
  remove_worktree : Bool,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.index_of(thread) is Some(_) else { return }
  for side in self.sides_of(thread, cx.app()) {
    self.delete_thread(side, false, cx)
  }
  guard self.index_of(thread) is Some(index) else { return }
  let app = cx.app()
  let remove_worktree = remove_worktree &&
    self.worktree_users_after_delete(thread, app) == 0
  let was_active = index == self.active
  let next = if was_active { self.neighbor(index, app) } else { None }
  let project = self.projects[thread.project].path
  let workspace = cx.entity()
  thread.chat.update(app, (chat, cx) => {
    chat.dispose(
      project,
      remove_worktree,
      message => {
        workspace.update(app, (this, cx) => this.show_toast(message, cx))
      },
      cx,
    )
  })
  for subscription in thread.subscriptions {
    subscription.unsubscribe()
  }
  self.threads.remove(index) |> ignore
  // 主线程的旁聊页里选中的是它的话，不再选
  for other in self.threads {
    if other.side_pick is Some(picked) && physical_equal(picked, thread) {
      other.side_pick = None
    }
  }
  self.hovered = None
  self.menu = None
  self.confirm = None
  if self.renaming is Some({ thread: renamed, .. }) &&
    physical_equal(renamed, thread) {
    self.renaming = None
  }
  if was_active {
    self.switch_after_removal(index, next, thread.project, cx, removed=true)
  } else {
    if index < self.active {
      self.active -= 1
    }
    self.save(cx)
    cx.notify()
  }
}

// ---- 提示 ----

///|
/// 窗口左下角显示一条提示，几秒后消失。
fn Workspace::show_toast(
  self : Workspace,
  message : String,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.toast = Some(message)
  if self.toast_timer is Some(timer) {
    timer.cancel()
  }
  self.toast_timer = Some(
    cx.after(6000.0, (this, cx) => {
      this.toast = None
      this.toast_timer = None
      cx.notify()
    }),
  )
  cx.notify()
}

///|
/// 每分钟重画一次，相对时间（“3 分钟前”）跟着走。
fn start_clock(cx : @ui.Context[Workspace]) -> Unit {
  cx.after(60000.0, (_, cx) => {
    cx.notify()
    start_clock(cx)
  })
  |> ignore
}

// ---- 聊天的结束 ----

///|
/// 归档：回复到一半的先结束这一轮，清掉审批请求和排队的消息，agent 退出。
fn Chat::shut_down(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  if self.phase is Prompting {
    self.finish_turn(cx)
  }
  self.permission = None
  self.queue.clear()
  self.sending = None
  self.retire(cx)
}
