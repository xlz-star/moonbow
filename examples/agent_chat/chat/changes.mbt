// 改动汇总：工具调用内容里的 `diff`（ACP 的 `{"type":"diff", path, oldText,
// newText}`）按行比较出增删行数，一轮结束后按文件汇总成一张卡片。

///|
/// 一次工具调用对一个文件的改动。
priv struct FileDiff {
  /// 绝对路径
  path : String
  added : Int32
  removed : Int32
  /// 新建的文件（没有 `oldText`）
  created : Bool
}

///|
/// 文字有几行，结尾的换行不算多一行。
fn line_count(text : String) -> Int32 {
  guard !text.is_empty() else { return 0 }
  let mut lines = 1
  for i = 0; i < text.length() - 1; i = i + 1 {
    if text.code_unit_at(i) == '\n' {
      lines += 1
    }
  }
  lines
}

///|
/// 按行比较，返回（增加的行数，删掉的行数）。
fn diff_stats(old : String, new : String) -> (Int32, Int32) {
  if old.is_empty() {
    return (line_count(new), 0)
  }
  if new.is_empty() {
    return (0, line_count(old))
  }
  let old_lines = old.split("\n").to_array()
  let new_lines = new.split("\n").to_array()
  let mut added = 0
  let mut removed = 0
  for edit in @piediff.Diff(old=old_lines[:], new=new_lines[:]).edits {
    match edit {
      Insert(len~, ..) => added += len
      Delete(len~, ..) => removed += len
      Equal(..) => ()
    }
  }
  (added, removed)
}

///|
/// 工具调用内容里的 `diff`。
fn parse_diffs(content : Array[Json]) -> Array[FileDiff] {
  let out = []
  for item in content {
    guard get_string(item, "type") == Some("diff") &&
      get_string(item, "path") is Some(path) else {
      continue
    }
    let new = get_string(item, "newText").unwrap_or("")
    match get_string(item, "oldText") {
      Some(old) => {
        let (added, removed) = diff_stats(old, new)
        out.push({ path, added, removed, created: false, })
      }
      None =>
        out.push({ path, added: line_count(new), removed: 0, created: true, })
    }
  }
  out
}

///|
/// 一轮里对一个文件的改动，几次改动的行数加在一起。
priv struct FileChange {
  /// 取自 agent 报的改动时是绝对路径，取自 git 时相对仓库根目录
  path : String
  mut added : Int32
  mut removed : Int32
  mut created : Bool
  mut deleted : Bool
  renamed : Bool
  /// 有没有行数：工具调用没给改动内容、只从 `locations` 知道改了哪个文件时没有
  mut counted : Bool
}

///|
fn change_for(changes : Array[FileChange], path : String) -> FileChange {
  for change in changes {
    if change.path == path {
      return change
    }
  }
  let change = {
    path,
    added: 0,
    removed: 0,
    created: false,
    deleted: false,
    renamed: false,
    counted: false,
  }
  changes.push(change)
  change
}

///|
/// git 算出的一轮改动换成卡片用的格式。
fn git_changes(files : Array[DiffFile]) -> Array[FileChange] {
  files.map(file => {
    path: file.path,
    added: file.added,
    removed: file.removed,
    created: file.status is Added,
    deleted: file.status is Deleted,
    renamed: file.status is Renamed,
    counted: !file.binary,
  })
}

///|
/// 第 `turn` 轮（记录是 `entries`）的改动：git 仓库里取两次快照之间的改动，
/// 包括 agent 用命令改的文件；不是仓库、或者还没算完时取 agent 报的改动。第二
/// 项为真表示取自 git。
fn Chat::turn_changes(
  self : Chat,
  turn : Int32,
  entries : ArrayView[Entry],
) -> (Array[FileChange], Bool) {
  guard turn < self.turn_git.length() else {
    return (collect_changes(entries, self.tools), false)
  }
  let git = self.turn_git[turn]
  match git.files {
    Some(files) => (git_changes(files), true)
    // 还在算：等算好再显示，免得先按 agent 报的改动显示一下又变
    None if git.pending() => ([], true)
    None => (collect_changes(entries, self.tools), false)
  }
}

///|
/// 这些记录里成功的工具调用改了哪些文件，按第一次改动的顺序。带改动内容的
/// 按内容算行数；没带内容的编辑、删除、移动只记下 `locations` 里的文件。
fn collect_changes(
  entries : ArrayView[Entry],
  tools : Map[String, ToolMeta],
) -> Array[FileChange] {
  let changes = []
  for entry in entries {
    guard entry.kind == Tool &&
      entry.status == "completed" &&
      tools.get(entry.key) is Some(meta) else {
      continue
    }
    if !meta.diffs.is_empty() {
      for diff in meta.diffs {
        let change = change_for(changes, diff.path)
        change.added += diff.added
        change.removed += diff.removed
        change.counted = true
        if diff.created {
          change.created = true
        }
      }
    } else if meta.kind is ("edit" | "delete" | "move") {
      for path in meta.paths {
        let change = change_for(changes, path)
        if meta.kind == "delete" {
          change.deleted = true
        }
      }
    }
  }
  changes
}

///|
/// 工作目录里的文件显示相对路径。
fn display_path(cwd : String, path : String) -> String {
  let prefix = comparison_path(cwd).trim_end(chars="/").to_owned() + "/"
  let inside = comparison_path(path)
  if inside.has_prefix(prefix) {
    inside.clamped_view(start=prefix.length()).to_owned()
  } else {
    path
  }
}

///|
/// 卡片里最多列多少个文件，其余合成一行。
let max_change_rows : Int32 = 12

///|
/// 增删行数：`+3 -1`，没有的一边不显示。
fn line_stats(added : Int32, removed : Int32) -> @ui.Div {
  let row = @ui.div().flex_none().flex_row().gap(6.0).text_size(12.0)
  if added > 0 {
    row.child(@ui.div().text_color(success).child("+\{added}")) |> ignore
  }
  if removed > 0 {
    row.child(@ui.div().text_color(danger).child("-\{removed}")) |> ignore
  }
  row
}

///|
/// 一轮的改动汇总卡：文件数和总行数，下面一个文件一行。改动取自 git 时
/// （`turn` 不是 `None`）点卡片在右面板看这一轮的 diff，点文件滚到这个文件。
fn Chat::changes_card(
  self : Chat,
  changes : Array[FileChange],
  turn : Int32?,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let mut added = 0
  let mut removed = 0
  for change in changes {
    added += change.added
    removed += change.removed
  }
  let card = @ui.div()
    .flex_col()
    .rounded(10.0)
    .bg(surface)
    .border(1.0)
    .border_color(border)
    .text_size(13.0)
  let header = @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .px(12.0)
    .py(8.0)
    .border_b(1.0)
    .border_color(border)
    .child(glyph(FileDiff).size(14.0).text_color(text_muted))
    .child(
      @ui.div()
      .flex_1()
      .font_weight(600)
      .child("改了 \{changes.length()} 个文件"),
    )
    .child(line_stats(added, removed))
  if turn is Some(t) {
    header
    .id("changes-\{t}")
    .rounded(10.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(cx.listener((this, _, _, cx) => this.open_changes(t, None, cx)))
    .child(
      @ui.div()
      .flex_none()
      .text_size(12.0)
      .text_color(accent)
      .child("查看 diff"),
    )
    |> ignore
  }
  card.child(header) |> ignore
  for i, change in changes {
    if i == max_change_rows {
      card.child(
        @ui.div()
        .px(12.0)
        .py(6.0)
        .text_size(12.0)
        .text_color(text_subtle)
        .child("还有 \{changes.length() - max_change_rows} 个文件"),
      )
      |> ignore
      break
    }
    let path = change.path
    let row = @ui.div()
      .flex_row()
      .items_center()
      .gap(8.0)
      .px(12.0)
      .py(5.0)
      .text_color(text_muted)
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .truncate()
        .child(
          if turn is Some(_) {
            path
          } else {
            display_path(self.cwd, path)
          },
        ),
      )
    if turn is Some(t) {
      row
      .id("changes-\{t}-\{i}")
      .cursor_pointer()
      .hover(s => s.bg(surface_hover))
      .on_click(
        cx.listener((this, _, _, cx) => this.open_changes(t, Some(path), cx)),
      )
      |> ignore
    }
    let tag = if change.deleted {
      Some("删除")
    } else if change.created {
      Some("新建")
    } else if change.renamed {
      Some("改名")
    } else {
      None
    }
    if tag is Some(tag) {
      row.child(@ui.div().text_size(12.0).text_color(text_subtle).child(tag))
      |> ignore
    }
    if change.counted {
      row.child(line_stats(change.added, change.removed)) |> ignore
    }
    card.child(row) |> ignore
  }
  card
}
