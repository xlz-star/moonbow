// 右面板的“改动”页（参考 T3 Code 的 Diff 面板和 Orca 的合并 diff）：顶部是 Git
// 卡片（分支、提交、推送、PR），下面切换来源（本轮 / 未提交 / 分支 / 相对主分
// 支）和轮次，再下面是文件列表和所有文件连在一起的统一 diff，两侧行号，增删
// 行带底色、成对的增删行按词标出变化的片段，文件可以折叠，悬停一行可以在下面
// 批注。diff 用变高度的虚拟列表画（批注行比代码行高），再长也只画看得见的行；
// 长行不折行，截短。

///|
priv enum DiffSource {
  /// 某一轮的改动（两次快照之间）
  Turn
  /// 工作区相对 HEAD 的改动，包括未跟踪的文件
  Uncommitted
  /// worktree 相对起点的改动，包括已经提交的
  Branch
  /// 主分支和 HEAD 的 merge-base 到当前工作区的改动，包括已经提交和未提交的
  MainBranch
}

///|
/// 现取的改动（回复中的这一轮、未提交、分支），`key` 说明是哪一份。
priv struct LiveDiff {
  key : String
  files : Array[DiffFile]
  truncated : Bool
  error : String?
}

///|
priv struct DiffView {
  mut source : DiffSource
  /// 看第几轮；`None` 时跟着最新的一轮
  mut turn : Int32?
  /// 面板正显示着这个线程的改动页：只有这时才去取改动
  mut visible : Bool
  mut live : LiveDiff?
  /// 正在取的那一份的 `key`
  mut loading : String?
  /// 取的过程中又要求刷新：取完再取一次
  mut stale : Bool
  /// 折叠起来的文件（路径）
  collapsed : Map[String, Bool]
  /// 展开成的各行，和展开时用的文件、折叠状态的版本
  mut rows : Array[DiffRow]
  mut rows_files : Array[DiffFile]
  mut rows_version : Int32
  mut version : Int32
  /// 这些文件里最大的行号有几位，定行号栏的宽度
  mut digits : Int32
  list : @ui.ListState
  file_scroll : @ui.ScrollHandle
  mut files_open : Bool
  /// 鼠标悬停的那一行（在 `rows` 里的下标），行号旁显示“+”
  mut hover : Int32?
  git : GitCard
  /// 所有来源的批注，见 `annotations.mbt`
  notes : Array[Annotation]
  /// 正在写的批注
  mut draft : Draft?
  /// 批注输入框，第一次写批注时才建
  mut note_input : @ui.Entity[@ui.TextInput]?
  /// 发送批注时的提示（agent 还没就绪）
  mut notes_message : String?
}

///|
fn DiffView::new() -> DiffView {
  {
    source: Turn,
    turn: None,
    visible: false,
    live: None,
    loading: None,
    stale: false,
    collapsed: Map([]),
    rows: [],
    rows_files: [],
    rows_version: -1,
    version: 0,
    digits: 3,
    list: @ui.ListState::new(0),
    file_scroll: @ui.ScrollHandle::new(),
    files_open: true,
    hover: None,
    git: GitCard::new(),
    notes: [],
    draft: None,
    note_input: None,
    notes_message: None,
  }
}

///|
/// diff 每行的高度。
let diff_row_height : Float = 22.0

///|
/// 文件列表最多显示几行，再多就在列表里滚动。
let max_file_rows : Int32 = 8

///|
/// 改动页看的那一轮；还没有对话时是 `None`。
fn Chat::diff_turn(self : Chat) -> Int32? {
  let count = self.turn_git.length()
  guard count > 0 else { return None }
  match self.diff.turn {
    Some(t) if t < count => Some(t)
    _ => Some(count - 1)
  }
}

///|
/// 要现取的那一份：（键，比较的起点）。已经算好（结束的轮次）或者没法算时是
/// `None`。
fn Chat::live_diff_target(self : Chat) -> (String, String)? {
  guard self.repo is Repo(info) else { return None }
  match self.diff.source {
    Turn =>
      match self.diff_turn() {
        Some(t) => {
          let git = self.turn_git[t]
          match (git.files, git.before) {
            (None, Some(before)) => Some(("turn:\{t}", before))
            _ => None
          }
        }
        None => None
      }
    Uncommitted => Some(("uncommitted", "head"))
    Branch =>
      match info.worktree {
        Some(worktree) => Some(("branch", worktree.base))
        None => None
      }
    MainBranch =>
      match self.diff.git.status {
        Some({ main: Some(main), .. }) => Some(("main", main.merge_base))
        _ => None
      }
  }
}

///|
/// 面板显示的改动和它的状态：（文件，截断了没有，出错的说明）；没有可显示的
/// 时文件是 `None`。
fn Chat::diff_files(self : Chat) -> (Array[DiffFile]?, Bool, String?) {
  if self.diff.source is Turn &&
    self.diff_turn() is Some(t) &&
    self.turn_git[t].files is Some(files) {
    return (Some(files), false, None)
  }
  match (self.live_diff_target(), self.diff.live) {
    (Some((key, _)), Some(live)) if live.key == key =>
      (Some(live.files), live.truncated, live.error)
    _ => (None, false, None)
  }
}

///|
/// 现取的那一份还没取过时去取。
fn Chat::ensure_diff(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  self.ensure_sources(cx)
  guard self.diff.visible && self.live_diff_target() is Some((key, from)) else {
    return
  }
  let fresh = match self.diff.live {
    Some(live) => live.key == key
    None => false
  }
  if !fresh && self.diff.loading != Some(key) {
    self.fetch_diff(key, from, cx)
  }
}

///|
/// 重新取正在看的那一份（工作区可能变了）。
fn Chat::refresh_diff(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.diff.visible && self.live_diff_target() is Some((key, from)) else {
    return
  }
  if self.diff.loading is Some(_) {
    self.diff.stale = true
  } else {
    self.fetch_diff(key, from, cx)
  }
}

///|
/// 拍一次快照，取 `from` 和快照之间的改动。
fn Chat::fetch_diff(
  self : Chat,
  key : String,
  from : String,
  cx : @ui.Context[Chat],
) -> Unit {
  self.diff.loading = Some(key)
  self.git_queue(
    GitJob((this, app) => {
      guard this.upgrade() is Some(chat) else { return }
      guard chat.read(app).repo is Repo(info) else {
        this.update(app, (this, _) => this.diff.loading = None)
        return
      }
      let result = run_command(
        app,
        "/bin/sh",
        ["-c", snapshot_script, "sh", info.index, from],
        info.root,
      )
      this.update(app, (this, cx) => this.diff_fetched(key, result, cx))
    }),
    cx,
  )
}

///|
/// 快照脚本的输出：第一行是快照，第二行是起点，后面是两者之间的改动。
fn Chat::diff_fetched(
  self : Chat,
  key : String,
  result : CommandResult,
  cx : @ui.Context[Chat],
) -> Unit {
  let live = if (result.code == 0 || result.truncated) &&
    result.out.length() >= 2 {
    {
      key,
      files: with_revs(parse_diff(result.out[2:]), result.out[1], result.out[0]),
      truncated: result.truncated,
      error: None,
    }
  } else {
    { key, files: [], truncated: false, error: Some(result.message()), }
  }
  self.diff.live = Some(live)
  // 现取的 diff 变了：批注重新对齐到现在的行
  if live.error is None && !live.truncated {
    self.reanchor_notes(key, live.files)
  }
  self.diff.loading = None
  self.ensure_sources(cx)
  if self.diff.stale {
    self.diff.stale = false
    self.refresh_diff(cx)
  }
  cx.notify()
}

///|
/// 面板开始或不再显示这个线程的改动页。
fn Chat::set_diff_visible(
  self : Chat,
  visible : Bool,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.diff.visible != visible else { return }
  self.diff.visible = visible
  if visible {
    // 隐藏期间工作区可能变了：现取的结果作废
    self.diff.live = None
    self.ensure_diff(cx)
    self.refresh_git_status(cx)
  }
}

///|
fn Chat::select_diff_source(
  self : Chat,
  source : DiffSource,
  cx : @ui.Context[Chat],
) -> Unit {
  self.diff.source = source
  self.diff.list.reset(0)
  self.diff.draft = None
  self.diff.hover = None
  self.diff.version += 1
  self.ensure_diff(cx)
  cx.notify()
}

///|
/// 看第 `turn` 轮，`None` 时跟着最新的一轮。
fn Chat::select_diff_turn(
  self : Chat,
  turn : Int32?,
  cx : @ui.Context[Chat],
) -> Unit {
  self.diff.source = Turn
  self.diff.turn = match turn {
    Some(t) if t + 1 >= self.turn_git.length() => None
    other => other
  }
  self.diff.list.reset(0)
  self.diff.draft = None
  self.diff.hover = None
  self.diff.version += 1
  self.ensure_diff(cx)
  cx.notify()
}

///|
/// 改动卡上点了：打开面板看第 `turn` 轮，给了文件时滚到它。
fn Chat::open_changes(
  self : Chat,
  turn : Int32,
  path : String?,
  cx : @ui.Context[Chat],
) -> Unit {
  self.select_diff_turn(Some(turn), cx)
  cx.emit(self.events, OpenChanges)
  if path is Some(path) {
    self.scroll_diff_to(path)
  }
}

///|
fn Chat::toggle_diff_file(
  self : Chat,
  path : String,
  cx : @ui.Context[Chat],
) -> Unit {
  if self.diff.collapsed.contains(path) {
    self.diff.collapsed.remove(path)
  } else {
    self.diff.collapsed.set(path, true)
  }
  self.diff.version += 1
  cx.notify()
}

///|
/// diff 滚到文件 `path` 的标题（折叠着时展开）。
fn Chat::scroll_diff_to(self : Chat, path : String) -> Unit {
  if self.diff.collapsed.contains(path) {
    self.diff.collapsed.remove(path)
    self.diff.version += 1
  }
  guard self.diff_files() is (Some(files), _, _) else { return }
  let rows = self.diff_rows_for(files)
  for i, row in rows {
    if row is FileHeader(f) && files[f].path == path {
      self.diff.list.scroll_to_item(i)
      return
    }
  }
}

///|
/// `files` 展开成的行；文件和折叠状态都没变时沿用上次的结果。
fn Chat::diff_rows_for(self : Chat, files : Array[DiffFile]) -> Array[DiffRow] {
  let view = self.diff
  if !physical_equal(view.rows_files, files) {
    let mut max_no = 0
    for file in files {
      for line in file.lines {
        max_no = max_no.max(line.old_no).max(line.new_no)
      }
    }
    view.digits = max_no.to_string().length().max(3)
  }
  if !physical_equal(view.rows_files, files) ||
    view.rows_version != view.version {
    view.rows = diff_rows(
      files[:],
      view.collapsed,
      notes=self.note_map(),
      draft=self.draft_key(),
    )
    view.rows_files = files
    view.rows_version = view.version
  }
  view.rows
}

// ---- 界面 ----

///|
/// 来源切换里的一个按钮。
fn segment(
  id : String,
  label : String,
  active : Bool,
  on_click : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let button = @ui.div()
    .id(id)
    .flex_none()
    .px(10.0)
    .h(24.0)
    .line_height(24.0)
    .rounded(6.0)
    .text_size(12.0)
    .cursor_pointer()
    .on_click(on_click)
    .child(label)
  if active {
    button.bg(surface_hover).text_color(text_primary)
  } else {
    button.text_color(text_muted).hover(s => s.bg(surface))
  }
}

///|
/// 文件状态的字母和颜色。
fn status_badge(file : DiffFile) -> (String, @scene.Rgba) {
  match file.status {
    Added => ("A", success)
    Deleted => ("D", danger)
    Renamed => ("R", accent)
    Modified => ("M", warning)
  }
}

///|
/// 路径拆成目录（带结尾的 `/`）和文件名。
fn split_path(path : String) -> (String, String) {
  let path = @host.slashes(path)
  match path.rev_find("/") {
    Some(i) =>
      (
        path.clamped_view(end=i + 1).to_owned(),
        path.clamped_view(start=i + 1).to_owned(),
      )
    None => ("", path)
  }
}

///|
/// 目录淡一些、文件名正常颜色的路径；太长时截短目录，文件名保持完整。
fn path_label(path : String) -> @ui.Div {
  let (dir, name) = split_path(path)
  let label = @ui.div().flex_1().min_w(0.0).flex_row().overflow_hidden()
  if !dir.is_empty() {
    label.child(
      @ui.div().min_w(0.0).truncate().text_color(text_subtle).child(dir),
    )
    |> ignore
  }
  label.child(@ui.div().flex_none().child(name))
}

///|
/// 当前看的这份改动叫什么，批注发给 agent 时说明用。
fn Chat::diff_scope_label(self : Chat) -> String {
  match self.diff.source {
    Turn =>
      match self.diff_turn() {
        Some(t) => "第 \{t + 1} 轮"
        None => "本轮"
      }
    Uncommitted => "未提交"
    Branch => "分支"
    MainBranch => "相对主分支"
  }
}

///|
/// 改动页：Workspace 的右面板里调用，事件交给线程 `entity` 处理。
fn diff_panel(entity : @ui.Entity[Chat], chat : Chat) -> @ui.Div {
  let update = (f : (Chat, @ui.Context[Chat]) -> Unit) => {
    (_ : @ui.ClickEvent, _ : @ui.Window, app : @ui.App) => entity.update(app, f)
  }
  let page = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .on_action(note_save, (_, app) => {
      entity.update(app, (c, cx) => c.save_note(cx))
    })
    .on_action(note_cancel, (_, app) => {
      entity.update(app, (c, cx) => c.cancel_note(cx))
    })
    .on_action(commit_submit, (_, app) => {
      entity.update(app, (c, cx) => c.commit_changes(cx))
    })
    .on_action(commit_close, (_, app) => {
      entity.update(app, (c, cx) => {
        c.diff.git.form_open = false
        cx.notify()
      })
    })
  guard chat.repo is Repo(info) else {
    let text = if chat.repo is Checking {
      "正在检查工作目录…"
    } else {
      "工作目录不是 git 仓库，看不了改动"
    }
    return page.child(panel_message(text))
  }
  if chat.git_card(entity) is Some(card) {
    page.child(card) |> ignore
  }
  // 来源切换和刷新
  let sources = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .px(12.0)
    .pt(10.0)
    .child(
      segment(
        "diff-turn",
        "本轮",
        chat.diff.source is Turn,
        update((c, cx) => c.select_diff_source(Turn, cx)),
      ),
    )
    .child(
      segment(
        "diff-uncommitted",
        "未提交",
        chat.diff.source is Uncommitted,
        update((c, cx) => c.select_diff_source(Uncommitted, cx)),
      ),
    )
  if info.worktree is Some(_) {
    sources.child(
      segment(
        "diff-branch",
        "分支",
        chat.diff.source is Branch,
        update((c, cx) => c.select_diff_source(Branch, cx)),
      ),
    )
    |> ignore
  }
  // 认得出主分支时才有“相对主分支”；正看着它时主分支没了也留着，面板里说明
  if chat.diff.git.status is Some({ main: Some(_), .. }) ||
    chat.diff.source is MainBranch {
    sources.child(
      segment(
        "diff-main",
        "相对主分支",
        chat.diff.source is MainBranch,
        update((c, cx) => c.select_diff_source(MainBranch, cx)),
      ),
    )
    |> ignore
  }
  sources.child(@ui.div().flex_1()) |> ignore
  sources.child(
    small_button(
      "diff-refresh",
      if chat.diff.loading is Some(_) || chat.diff.git.loading {
        LoaderCircle
      } else {
        RefreshCw
      },
      "刷新改动",
    ).on_click(update((c, cx) => c.refresh_panel(cx))),
  )
  |> ignore
  page.child(sources).child(chat.diff_scope_row(update)) |> ignore
  let (files, truncated, error) = chat.diff_files()
  guard error is None else {
    return page.child(panel_message("读取改动失败：\{error.unwrap()}"))
  }
  guard files is Some(files) else {
    let text = match chat.diff.source {
      Turn =>
        match chat.diff_turn() {
          None => "还没有对话"
          Some(t) =>
            if chat.turn_git[t].before is None {
              "这一轮没有快照（发出时还不知道工作目录是不是仓库）"
            } else {
              "正在读取改动…"
            }
        }
      MainBranch =>
        match chat.diff.git.status {
          Some({ main: None, .. }) =>
            "没有认出主分支（origin/HEAD、main、master 都没有，或者当前就在主分支上）"
          _ => "正在读取改动…"
        }
      _ => "正在读取改动…"
    }
    return page.child(panel_message(text))
  }
  guard !files.is_empty() else {
    return page.child(panel_message("没有改动"))
  }
  if truncated {
    page.child(
      @ui.div()
      .flex_none()
      .px(12.0)
      .py(4.0)
      .text_size(12.0)
      .text_color(warning)
      .child("改动太多，只显示了前面一部分"),
    )
    |> ignore
  }
  page
  .child(file_list(chat, files, update))
  .child(chat.diff_body(entity, files, update))
  |> ignore
  if chat.notes_footer(entity) is Some(footer) {
    page.child(footer) |> ignore
  }
  page
}

///|
/// 来源下面一行：本轮时是轮次切换和这一轮的状态，分支时是分支名；右边是合计。
fn Chat::diff_scope_row(
  self : Chat,
  update : ((Chat, @ui.Context[Chat]) -> Unit) -> (
    @ui.ClickEvent,
    @ui.Window,
    @ui.App,
  ) -> Unit,
) -> @ui.Div {
  let row = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .h(36.0)
    .px(12.0)
    .text_size(12.0)
    .text_color(text_muted)
  match self.diff.source {
    Turn =>
      if self.diff_turn() is Some(t) {
        let turns = self.transcript.turns()
        let last = self.turn_git.length() - 1
        let state = match turns.get(t) {
          Some({ duration: Some(d), .. }) => duration_text(d)
          Some(_) => "进行中"
          None => ""
        }
        let prev = small_button("diff-prev", ChevronLeft, "上一轮")
        let next = small_button("diff-next", ChevronRight, "下一轮")
        if t > 0 {
          prev.on_click(update((c, cx) => c.select_diff_turn(Some(t - 1), cx)))
          |> ignore
        } else {
          prev.text_color(border_strong) |> ignore
        }
        if t < last {
          next.on_click(update((c, cx) => c.select_diff_turn(Some(t + 1), cx)))
          |> ignore
        } else {
          next.text_color(border_strong) |> ignore
        }
        row
        .child(prev)
        .child(
          @ui.div()
          .flex_none()
          .text_color(text_primary)
          .child("第 \{t + 1} / \{last + 1} 轮"),
        )
        .child(next)
        .child(@ui.div().flex_none().text_color(text_subtle).child(state))
        |> ignore
      }
    Uncommitted =>
      row.child(
        @ui.div().flex_none().child("相对 HEAD，包括未跟踪的文件"),
      )
      |> ignore
    Branch =>
      if self.repo is Repo({ worktree: Some(worktree), .. }) {
        row
        .child(glyph(GitBranch).size(13.0))
        .child(@ui.div().min_w(0.0).truncate().child(worktree.branch))
        .child(
          @ui.div()
          .flex_none()
          .text_color(text_subtle)
          .child("起点 \{worktree.base.clamped_view(end=7)}"),
        )
        |> ignore
      }
    MainBranch =>
      if self.diff.git.status is Some({ main: Some(main), .. }) {
        row
        .child(glyph(GitBranch).size(13.0))
        .child(@ui.div().min_w(0.0).truncate().child("相对 \{main.name}"))
        .child(
          @ui.div()
          .flex_none()
          .text_color(text_subtle)
          .child("合并基点 \{main.merge_base.clamped_view(end=7)}"),
        )
        |> ignore
      }
  }
  row.child(@ui.div().flex_1()) |> ignore
  if self.diff_files() is (Some(files), _, _) && !files.is_empty() {
    let (count, added, removed) = diff_totals(files[:])
    row
    .child(@ui.div().flex_none().child("\{count} 个文件"))
    .child(line_stats(added, removed))
    |> ignore
  }
  row
}

///|
/// 文件列表：点一个文件，diff 滚到它。
fn file_list(
  chat : Chat,
  files : Array[DiffFile],
  update : ((Chat, @ui.Context[Chat]) -> Unit) -> (
    @ui.ClickEvent,
    @ui.Window,
    @ui.App,
  ) -> Unit,
) -> @ui.Div {
  let open = chat.diff.files_open
  let section = @ui.div()
    .flex_none()
    .flex_col()
    .border_t(1.0)
    .border_b(1.0)
    .border_color(border)
    .child(
      @ui.div()
      .id("diff-files-toggle")
      .flex_row()
      .items_center()
      .gap(6.0)
      .h(28.0)
      .px(12.0)
      .text_size(12.0)
      .text_color(text_subtle)
      .cursor_pointer()
      .hover(s => s.bg(surface))
      .on_click(
        update((c, cx) => {
          c.diff.files_open = !c.diff.files_open
          cx.notify()
        }),
      )
      .child(glyph(if open { ChevronDown } else { ChevronRight }).size(13.0))
      .child("文件"),
    )
  guard open else { return section }
  let height = Float::from_int(files.length().min(max_file_rows)) * 24.0
  section.child(
    @ui.div().flex_none().h(height)
    |> @ui.uniform_list(chat.diff.file_scroll, files.length(), 24.0, (
      start,
      end,
    ) => {
      Array::makei(end - start, k => {
        file_row(start + k, files[start + k], update)
      })
    }),
  )
}

///|
fn file_row(
  index : Int32,
  file : DiffFile,
  update : ((Chat, @ui.Context[Chat]) -> Unit) -> (
    @ui.ClickEvent,
    @ui.Window,
    @ui.App,
  ) -> Unit,
) -> @ui.Div {
  let (letter, color) = status_badge(file)
  let path = file.path
  @ui.div()
  .id("diff-file-\{index}")
  .flex_row()
  .items_center()
  .gap(8.0)
  .h_full()
  .px(12.0)
  .text_size(12.0)
  .cursor_pointer()
  .hover(s => s.bg(surface))
  .on_click(
    update((c, cx) => {
      c.scroll_diff_to(path)
      cx.notify()
    }),
  )
  .child(
    @ui.div()
    .flex_none()
    .w(12.0)
    .font_weight(600)
    .text_color(color)
    .child(letter),
  )
  .child(path_label(path))
  .child(line_stats(file.added, file.removed))
}

///|
/// 所有文件连在一起的 diff，变高度的虚拟列表：代码行等高，批注条和批注输入框
/// 按内容的高度。
fn Chat::diff_body(
  self : Chat,
  entity : @ui.Entity[Chat],
  files : Array[DiffFile],
  update : ((Chat, @ui.Context[Chat]) -> Unit) -> (
    @ui.ClickEvent,
    @ui.Window,
    @ui.App,
  ) -> Unit,
) -> @ui.AnyElement {
  let rows = self.diff_rows_for(files)
  self.diff.list.set_count(rows.length())
  let gutter = Float::from_int(self.diff.digits) * 7.3 + 12.0
  let collapsed = self.diff.collapsed
  let hover = self.diff.hover
  let list = @ui.list(self.diff.list, @ui.div().flex_1().min_h(0.0).style(), i => {
    match rows[i] {
      FileHeader(f) =>
        file_header_row(f, files[f], collapsed.contains(files[f].path), update)
      Line(f, l) => line_row(entity, i, files[f], l, gutter, hover == Some(i))
      NoContent(f) => no_content_row(files[f], gutter)
      Note(n) =>
        if self.diff.draft is Some(Editing(editing)) && editing == n {
          self.note_editor(entity, gutter)
        } else {
          note_bar(entity, n, self.diff.notes[n], gutter)
        }
      NewNote => self.note_editor(entity, gutter)
    }
  })
  // 鼠标移到代码行以外的地方（标题、批注、空白）：行号旁的“+”收起来
  @ui.div()
  .flex_1()
  .min_h(0.0)
  .flex_col()
  .font_family("monospace")
  .text_size(12.0)
  .on_mouse_move((_, _, app) => {
    entity.update(app, (c, cx) => {
      if c.diff.hover is Some(_) {
        c.diff.hover = None
        cx.notify()
      }
    })
  })
  .child(list)
  .into_any()
}

///|
fn file_header_row(
  index : Int32,
  file : DiffFile,
  collapsed : Bool,
  update : ((Chat, @ui.Context[Chat]) -> Unit) -> (
    @ui.ClickEvent,
    @ui.Window,
    @ui.App,
  ) -> Unit,
) -> @ui.Div {
  let (letter, color) = status_badge(file)
  let path = file.path
  let label = if file.status is Renamed {
    "\{file.old_path} → \{file.path}"
  } else {
    file.path
  }
  @ui.div()
  .id("diff-header-\{index}")
  .flex_row()
  .items_center()
  .gap(6.0)
  .h(diff_row_height)
  .px(8.0)
  .bg(surface)
  .border_t(1.0)
  .border_color(border)
  .font_family("")
  .cursor_pointer()
  .hover(s => s.bg(surface_hover))
  .on_click(update((c, cx) => c.toggle_diff_file(path, cx)))
  .child(
    glyph(if collapsed { ChevronRight } else { ChevronDown })
    .size(13.0)
    .text_color(text_subtle),
  )
  .child(
    @ui.div()
    .flex_none()
    .w(12.0)
    .font_weight(600)
    .text_color(color)
    .child(letter),
  )
  .child(path_label(label))
  .child(line_stats(file.added, file.removed))
}

///|
/// 一行代码的文字：`tokens` 是语法高亮的区间，`emphasis` 是词级 diff 标出的
/// 变化片段（都是 UTF-16 下标、左闭右开、按起点排好），变化片段用 `mark` 做
/// 底色。两者会交叠，而富文本的区间不能重叠：按所有端点切成小段，每段取所在
/// token 的颜色和所在变化片段的底色。
fn line_content(
  text : String,
  tokens : Array[@highlight.TokenSpan],
  emphasis : Array[(Int32, Int32)],
  mark : @scene.Rgba,
) -> @ui.StyledText {
  let styled = @ui.styled_text(text)
  let cuts = [0, text.length()]
  for span in tokens {
    cuts.push(span.start)
    cuts.push(span.end)
  }
  for range in emphasis {
    cuts.push(range.0)
    cuts.push(range.1)
  }
  cuts.sort()
  let mut t = 0
  let mut e = 0
  for i in 0..<(cuts.length() - 1) {
    let start = cuts[i]
    let end = cuts[i + 1]
    if start >= end {
      continue
    }
    while t < tokens.length() && tokens[t].end <= start {
      t += 1
    }
    while e < emphasis.length() && emphasis[e].1 <= start {
      e += 1
    }
    let color = if t < tokens.length() && tokens[t].start <= start {
      syntax_theme.style(tokens[t].token)
    } else {
      None
    }
    let marked = e < emphasis.length() && emphasis[e].0 <= start
    match (color, marked) {
      (None, false) => ()
      (Some(style), false) => styled.highlight(start, end, style) |> ignore
      (None, true) =>
        styled.highlight(start, end, @ui.HighlightStyle::new(background=mark))
        |> ignore
      (Some(style), true) =>
        styled.highlight(start, end, { ..style, background: Some(mark), })
        |> ignore
    }
  }
  styled
}

///|
/// `file` 的第 `l` 行；`hovered` 时行号旁显示“+”，点了在这一行下面写批注。
fn line_row(
  entity : @ui.Entity[Chat],
  index : Int32,
  file : DiffFile,
  l : Int32,
  gutter : Float,
  hovered : Bool,
) -> @ui.Div {
  let line = file.lines[l]
  let number = (n : Int32) => {
    @ui.div()
    .flex_none()
    .w(gutter)
    .pr(8.0)
    .flex_row()
    .justify_end()
    .text_color(text_subtle)
    .child(if n > 0 { n.to_string() } else { "" })
  }
  let row = @ui.div().flex_row().items_center().h(diff_row_height)
  match line.kind {
    Hunk =>
      row
      .bg(accent.opacity(0.08))
      .text_color(text_subtle)
      .child(@ui.div().flex_none().w(note_indent(gutter)))
      .child(@ui.div().flex_1().min_w(0.0).truncate().child(line.text))
    NoNewline =>
      row
      .text_color(text_subtle)
      .child(@ui.div().flex_none().w(note_indent(gutter)))
      .child(
        @ui.div().flex_1().font_family("").child("文件末尾没有换行"),
      )
    Context | Added | Removed => {
      let (sign, background, sign_color, mark) = match line.kind {
        Added =>
          ("+", Some(success.opacity(0.12)), success, success.opacity(0.35))
        Removed =>
          ("-", Some(danger.opacity(0.12)), danger, danger.opacity(0.35))
        _ => (" ", None, text_subtle, @scene.transparent)
      }
      if background is Some(background) {
        row.bg(background) |> ignore
      }
      let path = file.path
      let add = @ui.div()
        .flex_none()
        .w(16.0)
        .h_full()
        .flex_row()
        .items_center()
        .justify_center()
      if hovered {
        add
        .id("diff-add-\{index}")
        .a11y_label("加批注")
        .cursor_pointer()
        .child(
          @ui.div()
          .size(14.0)
          .rounded(3.0)
          .flex_row()
          .items_center()
          .justify_center()
          .bg(accent)
          .child(glyph(Plus).size(11.0).text_color(on_accent)),
        )
        .on_click((_, window, app) => {
          entity.update(app, (c, cx) => c.start_note(path, line, window, cx))
        })
        |> ignore
      }
      row
      .on_mouse_move((_, window, app) => {
        entity.update(app, (c, cx) => {
          if c.diff.hover != Some(index) {
            c.diff.hover = Some(index)
            cx.notify()
          }
        })
        window.stop_propagation()
      })
      .child(add)
      .child(number(line.old_no))
      .child(number(line.new_no))
      .child(@ui.div().flex_none().w(16.0).text_color(sign_color).child(sign))
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .h(diff_row_height)
        .line_height(diff_row_height)
        .pr(8.0)
        .truncate()
        .text_color(text_primary)
        .child(
          line_content(
            line.text,
            file.syntax_tokens(l),
            line_emphasis(file.lines, l),
            mark,
          ),
        ),
      )
    }
  }
}

///|
/// 二进制文件、只改了名字或权限的文件：没有内容可显示。
fn no_content_row(file : DiffFile, gutter : Float) -> @ui.Div {
  let text = if file.binary {
    "二进制文件"
  } else if file.status is Renamed {
    "只改了名字"
  } else if file.status is Added {
    "空文件"
  } else if file.status is Deleted {
    "删除了空文件"
  } else {
    "只改了文件权限"
  }
  @ui.div()
  .flex_row()
  .items_center()
  .h(diff_row_height)
  .font_family("")
  .text_color(text_subtle)
  .child(@ui.div().flex_none().w(note_indent(gutter)))
  .child(text)
}

///|
fn panel_message(text : String) -> @ui.Div {
  @ui.div()
  .flex_none()
  .px(16.0)
  .py(24.0)
  .text_size(13.0)
  .line_height(20.0)
  .text_color(text_subtle)
  .child(text)
}

///|
/// 小的图标按钮（面板里用）。
fn small_button(id : String, icon : @icons.IconName, label : String) -> @ui.Div {
  @ui.div()
  .id(id)
  .a11y_label(label)
  .flex_none()
  .flex_row()
  .items_center()
  .justify_center()
  .size(24.0)
  .rounded(6.0)
  .text_color(text_muted)
  .cursor_pointer()
  .hover(s => s.bg(surface_hover))
  .child(glyph(icon).size(14.0))
}
