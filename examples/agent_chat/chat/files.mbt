// 侧栏的文件页：当前线程工作目录的文件树。文件列表取自 `git ls-files`（不是
// git 仓库时用系统目录枚举，排除 .git、node_modules、_build 之类），最多 `max_files`
// 个；`git status` 里改过的文件标 M / A / D，有改动的文件夹标一个点。文件夹可折叠，
// 过滤框里输入时改成按模糊匹配列出文件。点文件在右面板的“文件”页里查看（见
// `file_view.mbt`）。

///|
/// 文件在 git 里的状态。
priv enum FileMark {
  Edit
  Create
  Remove
}

///|
fn FileMark::letter(self : FileMark) -> String {
  match self {
    Edit => "M"
    Create => "A"
    Remove => "D"
  }
}

///|
fn FileMark::color(self : FileMark) -> @scene.Rgba {
  match self {
    Edit => warning
    Create => success
    Remove => danger
  }
}

///|
/// 目录树的一个节点。
priv struct TreeNode {
  name : String
  /// 相对工作目录的路径，目录以 `/` 结尾
  path : String
  is_dir : Bool
  children : Array[TreeNode]
}

///|
/// 把文件路径（相对工作目录，用 `/` 分隔，不带结尾的 `/`）建成目录树：同一级里
/// 文件夹在前，各自按名字排（不分大小写）；重复的路径只算一个。
fn build_tree(paths : Array[String]) -> TreeNode {
  let root : TreeNode = { name: "", path: "", is_dir: true, children: [], }
  let dirs : Map[String, TreeNode] = Map([])
  let seen : Map[String, Bool] = Map([])
  for path in paths {
    if path.is_empty() || seen.contains(path) {
      continue
    }
    seen.set(path, true)
    let mut parent = root
    let mut start = 0
    for i = 0; i < path.length(); i = i + 1 {
      if path.code_unit_at(i) == '/' {
        let dir = path.clamped_view(end=i + 1).to_owned()
        parent = match dirs.get(dir) {
          Some(node) => node
          None => {
            let node : TreeNode = {
              name: path.clamped_view(start~, end=i).to_owned(),
              path: dir,
              is_dir: true,
              children: [],
            }
            parent.children.push(node)
            dirs.set(dir, node)
            node
          }
        }
        start = i + 1
      }
    }
    parent.children.push({
      name: path.clamped_view(start~).to_owned(),
      path,
      is_dir: false,
      children: [],
    })
  }
  sort_tree(root)
  root
}

///|
fn sort_tree(node : TreeNode) -> Unit {
  node.children.sort_by((a, b) => {
    if a.is_dir != b.is_dir {
      if a.is_dir {
        -1
      } else {
        1
      }
    } else {
      let order = a.name.to_lower().lexical_compare(b.name.to_lower())
      if order != 0 {
        order
      } else {
        a.name.lexical_compare(b.name)
      }
    }
  })
  for child in node.children {
    if child.is_dir {
      sort_tree(child)
    }
  }
}

///|
/// 文件树里显示的一行。
priv struct TreeRow {
  /// 相对工作目录的路径，目录以 `/` 结尾
  path : String
  name : String
  /// 缩进的层数
  depth : Int32
  is_dir : Bool
  /// 目录是否展开
  open : Bool
}

///|
fn walk_tree(
  node : TreeNode,
  depth : Int32,
  expanded : Map[String, Bool],
  rows : Array[TreeRow],
) -> Unit {
  for child in node.children {
    let open = child.is_dir && expanded.get(child.path) == Some(true)
    rows.push({
      path: child.path,
      name: child.name,
      depth,
      is_dir: child.is_dir,
      open,
    })
    if open {
      walk_tree(child, depth + 1, expanded, rows)
    }
  }
}

///|
/// 按展开的目录（路径带结尾的 `/`）把树摊成显示的行。
fn flatten_tree(
  root : TreeNode,
  expanded : Map[String, Bool],
) -> Array[TreeRow] {
  let rows = []
  walk_tree(root, 0, expanded, rows)
  rows
}

// ---- git status ----

///|
/// `git status --short` 的一行：路径和状态。`??`（没跟踪）算新增，任一边是 `D` 算
/// 删除，`A` 算新增，其余（改动、改名、类型变化、冲突）算改动。
fn parse_status_line(line : String) -> (String, FileMark)? {
  guard line.length() >= 4 else { return None }
  let x = line.code_unit_at(0)
  let y = line.code_unit_at(1)
  guard line.code_unit_at(2) == ' ' else { return None }
  let path = unquote_path(line.clamped_view(start=3))
  let mark = if x == '?' || x == 'A' {
    Create
  } else if x == 'D' || y == 'D' {
    Remove
  } else {
    Edit
  }
  Some((path, mark))
}

///|
/// `git status --porcelain` 各行里每个文件的标记。
fn parse_file_marks(lines : Array[String]) -> Map[String, FileMark] {
  let marks = Map([])
  for line in lines {
    if parse_status_line(line) is Some((path, mark)) {
      marks.set(path, mark)
    }
  }
  marks
}

///|
/// 有改动的文件所在的各级目录（路径带结尾的 `/`）。
fn dirty_dirs_of(marks : Map[String, FileMark]) -> Map[String, Bool] {
  let dirs = Map([])
  for path, _ in marks {
    for i = 0; i < path.length(); i = i + 1 {
      if path.code_unit_at(i) == '/' {
        dirs.set(path.clamped_view(end=i + 1).to_owned(), true)
      }
    }
  }
  dirs
}

// ---- 状态 ----

///|
/// 一个工作目录的文件树。
priv struct FileTree {
  cwd : String
  mut state : FileListState
  /// 列表来自 git（是仓库），改动状态才有意义
  mut from_git : Bool
  mut root : TreeNode
  /// 文件路径，过滤用
  index : FileIndex
  status : Map[String, FileMark]
  mut dirty_dirs : Map[String, Bool]
  /// 展开的目录
  expanded : Map[String, Bool]
  /// 文件太多，只列了前面的
  mut truncated : Bool
  /// 列不出来的原因
  mut error : String?
  scroll : @ui.ScrollHandle
  /// 摊开的行，展开折叠或重新载入后失效
  mut rows : Array[TreeRow]?
  /// 过滤结果缓存：查询和对应的文件路径
  mut matches : (String, Array[String])?
}

///|
fn FileTree::new(cwd : String) -> FileTree {
  {
    cwd,
    state: Loading,
    from_git: false,
    root: build_tree([]),
    index: FileIndex::new(),
    status: Map([]),
    dirty_dirs: Map([]),
    expanded: Map([]),
    truncated: false,
    error: None,
    scroll: @ui.ScrollHandle::new(),
    rows: None,
    matches: None,
  }
}

///|
/// 换上新的文件列表（相对工作目录的路径，每行一个），最多收 `max_files` 个。
fn FileTree::set_files(
  self : FileTree,
  lines : Array[String],
  truncated : Bool,
) -> Unit {
  let paths = []
  for line in lines {
    let line = line.trim_end(chars="\r")
    let path = if line.has_prefix("./") {
      line.clamped_view(start=2)
    } else {
      line
    }
    let path = unquote_path(path)
    if !path.is_empty() && paths.length() < max_files {
      paths.push(path)
    }
  }
  self.root = build_tree(paths)
  self.index.paths.clear()
  for path in paths {
    self.index.paths.push(path)
  }
  self.truncated = truncated || lines.length() > max_files
  self.state = Loaded
  self.error = None
  self.rows = None
  self.matches = None
}

///|
fn FileTree::set_status(self : FileTree, lines : Array[String]) -> Unit {
  self.status.clear()
  for path, mark in parse_file_marks(lines) {
    self.status.set(path, mark)
  }
  self.dirty_dirs = dirty_dirs_of(self.status)
}

///|
/// 过滤结果列出的最多文件数。
let max_filter_results : Int32 = 300

///|
/// 显示的行：查询为空时是展开的树，否则是按模糊匹配列出的文件（深度都是 0）。
fn FileTree::visible_rows(self : FileTree, query : String) -> Array[TreeRow] {
  if query.is_empty() {
    match self.rows {
      Some(rows) => rows
      None => {
        let rows = flatten_tree(self.root, self.expanded)
        self.rows = Some(rows)
        rows
      }
    }
  } else {
    let paths = match self.matches {
      Some((q, paths)) if q == query => paths
      _ => {
        let paths = self.index.search(query, max_filter_results)
        self.matches = Some((query, paths))
        paths
      }
    }
    paths.map(path => {
      path,
      name: split_path(path).1,
      depth: 0,
      is_dir: false,
      open: false,
    })
  }
}

///|
fn FileTree::toggle(self : FileTree, path : String) -> Unit {
  if self.expanded.get(path) == Some(true) {
    self.expanded.remove(path)
  } else {
    self.expanded.set(path, true)
  }
  self.rows = None
}

// ---- 载入 ----

///|
/// 非 Git 目录。Windows 的 find.exe 搜索文本，改用 PowerShell 遍历，跳过目录联接。
fn list_directory_command(mentions~ : Bool) -> (String, Array[String]) {
  if @host.WINDOWS {
    let hidden = if mentions { "$true" } else { "$false" }
    let script = "$skipDot = \{hidden}\n" +
      (
        #|[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        #|function ListFiles($dir, $prefix) {
        #|  foreach ($item in Get-ChildItem -LiteralPath $dir -Force) {
        #|    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        #|    if ($skipDot -and $item.Name.StartsWith('.')) { continue }
        #|    if ($item.PSIsContainer) {
        #|      if ($item.Name -in '.git','node_modules','_build','.build','target') { continue }
        #|      ListFiles $item.FullName ($prefix + $item.Name + '/')
        #|    } elseif ($item.Name -ne '.DS_Store') { $prefix + $item.Name }
        #|  }
        #|}
        #|ListFiles . ''
      )
    ("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script])
  } else if mentions {
    (
      "find",
      [
        ".", "-type", "f", "-not", "-path", "*/.*", "-not", "-path", "*/node_modules/*",
        "-not", "-path", "*/_build/*",
      ],
    )
  } else {
    (
      "find",
      [
        ".", "-type", "f", "-not", "-path", "*/.git/*", "-not", "-path", "*/node_modules/*",
        "-not", "-path", "*/_build/*", "-not", "-path", "*/target/*", "-not", "-path",
        "*/.build/*", "-not", "-name", ".DS_Store",
      ],
    )
  }
}

///|
/// 列出 `cwd` 里的文件，返回结果和它是不是 git 仓库：仓库里取没被忽略的文件，不是仓库时
/// 改用系统目录枚举。
async fn list_files(
  app : @ui.App,
  cwd : String,
  mentions~ : Bool,
) -> (CommandResult, Bool) noraise {
  let listed = run_command(
    app,
    "git",
    [..git_config, "ls-files", "--cached", "--others", "--exclude-standard"],
    cwd,
    max_lines=max_files,
  )
  if listed.code == 0 || listed.truncated {
    return (listed, true)
  }
  let (program, args) = list_directory_command(mentions~)
  (run_command(app, program, args, cwd, max_lines=max_files), false)
}

///|
/// 当前线程工作目录的文件树，没有时建一个并开始载入。
fn Workspace::file_tree(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> FileTree {
  let cwd = self.threads[self.active].chat.read(cx.app()).cwd
  match self.trees.get(cwd) {
    Some(tree) => tree
    None => {
      let tree = FileTree::new(cwd)
      self.trees.set(cwd, tree)
      tree.load(cx, reload_list=true)
      tree
    }
  }
}

///|
/// 重新取文件列表（`reload_list`）和改动状态。文件页没在显示时什么都不做。
fn Workspace::refresh_files(
  self : Workspace,
  cx : @ui.Context[Workspace],
  reload_list~ : Bool = true,
) -> Unit {
  guard self.sidebar_open && self.sidebar_tab is Files else { return }
  let tree = self.file_tree(cx)
  if tree.state is Loading && !reload_list {
    return
  }
  tree.load(cx, reload_list~)
}

///|
/// 载入文件列表（`reload_list`），再取改动状态。
fn FileTree::load(
  self : FileTree,
  cx : @ui.Context[Workspace],
  reload_list~ : Bool,
) -> Unit {
  if reload_list {
    self.state = Loading
  }
  cx.spawn((this, app) => {
    if reload_list {
      let (listed, from_git) = list_files(app, self.cwd, mentions=false)
      self.from_git = from_git
      if !from_git {
        self.status.clear()
        self.dirty_dirs = Map([])
      }
      if listed.code == 0 || listed.truncated {
        self.set_files(listed.out, listed.truncated)
      } else {
        self.set_files([], false)
        self.error = Some(listed.message())
      }
      this.update(app, (_, cx) => cx.notify())
    }
    guard self.from_git else { return }
    // 路径相对工作目录，只含工作目录以内的文件
    let status = run_command(
      app,
      "git",
      [..git_config, "status", "--short", "--no-renames", "-uall", "--", "."],
      self.cwd,
      max_lines=max_files,
    )
    if status.code == 0 || status.truncated {
      self.set_status(status.out)
      this.update(app, (_, cx) => cx.notify())
    }
  })
  |> ignore
}

///|
/// 过滤框里的文字变了：文件列表滚回顶部。
fn Workspace::files_filter_changed(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  let query = self.files_filter.read(cx.app()).text()
  guard query != self.files_query else { return }
  self.files_query = query
  let cwd = self.threads[self.active].chat.read(cx.app()).cwd
  if self.trees.get(cwd) is Some(tree) {
    tree.scroll.scroll_to(0.0)
  }
  cx.notify()
}

///|
/// 显示侧栏的文件页（Cmd+Shift+E）：侧栏收起时先打开，焦点给过滤框。
fn Workspace::show_files(
  self : Workspace,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.sidebar_open = true
  self.sidebar_tab = Files
  self.file_tree(cx) |> ignore
  self.files_filter.read(cx.app()).focus_handle().focus(window)
  cx.notify()
}

// ---- 界面 ----

///|
/// 文件按扩展名选图标。
fn file_icon(name : String) -> @icons.IconName {
  let lower = name.to_lower()
  if is_image_name(lower) {
    Image
  } else if lower.has_suffix(".md") ||
    lower.has_suffix(".txt") ||
    lower.has_suffix(".rst") {
    FileText
  } else {
    File
  }
}

///|
/// 侧栏的文件页：过滤框和刷新按钮，下面是文件树（等高的虚拟列表）。
fn Workspace::file_page(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let tree = self.file_tree(cx)
  let query = self.files_filter.read(cx.app()).text().trim().to_owned()
  let bar = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(4.0)
    .px(8.0)
    .pb(6.0)
    .child(
      @ui.div()
      .flex_1()
      .min_w(0.0)
      .flex_row()
      .items_center()
      .gap(6.0)
      .h(28.0)
      .px(8.0)
      .rounded(6.0)
      .bg(surface)
      .border(1.0)
      .border_color(border)
      .text_size(13.0)
      .child(glyph(Search).size(13.0).text_color(text_subtle))
      .child(@ui.div().flex_1().min_w(0.0).child(self.files_filter)),
    )
    .child(
      icon_button("files-refresh", RefreshCw, "刷新文件列表")
      .size(26.0)
      .on_click(cx.listener((this, _, _, cx) => this.refresh_files(cx))),
    )
  let body = if tree.state is Loading {
    hint_text("正在读取文件…")
  } else if tree.error is Some(message) {
    hint_text("读取不了文件列表：\{message}")
  } else {
    let rows = tree.visible_rows(query)
    if rows.is_empty() {
      hint_text(
        if query.is_empty() {
          "没有文件"
        } else {
          "没有匹配的文件"
        },
      )
    } else {
      let opened = match self.file_view {
        Some(view) => view.rel
        None => ""
      }
      let list = @ui.div().flex_1().min_h(0.0).px(4.0).flex_col()
      @ui.div()
      .flex_1()
      .min_h(0.0)
      .flex_col()
      .child(
        list
        |> @ui.uniform_list(tree.scroll, rows.length(), file_row_height, (
          start,
          end,
        ) => {
          Array::makei(end - start, k => {
            tree_row(tree, rows[start + k], start + k, query, opened, cx)
          })
        }),
      )
      .child(
        if tree.truncated {
          hint_text("文件太多，只列了前 \{max_files} 个")
        } else {
          @ui.div()
        },
      )
    }
  }
  @ui.div().flex_1().min_h(0.0).flex_col().child(bar).child(body)
}

///|
let file_row_height : Float = 24.0

///|
fn hint_text(text : String) -> @ui.Div {
  @ui.div()
  .flex_none()
  .px(16.0)
  .py(8.0)
  .text_size(12.0)
  .line_height(18.0)
  .text_color(text_subtle)
  .child(text)
}

///|
/// 文件树里的一行：缩进、折叠箭头、图标、名字，右边是改动状态。过滤时没有缩进，
/// 名字后面带目录。
fn tree_row(
  tree : FileTree,
  row : TreeRow,
  index : Int32,
  query : String,
  opened : String,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let path = row.path
  let mark = if row.is_dir { None } else { tree.status.get(path) }
  let dirty = row.is_dir && tree.dirty_dirs.contains(path)
  let line = @ui.div()
    .id("file-\{index}")
    .flex_row()
    .items_center()
    .gap(4.0)
    .h_full()
    .pl(6.0 + 12.0 * Float::from_int(row.depth))
    .pr(8.0)
    .rounded(4.0)
    .text_size(13.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(
      cx.listener((this, _, _, cx) => {
        if row.is_dir {
          tree.toggle(path)
          cx.notify()
        } else {
          this.open_file(path, cx)
        }
      }),
    )
  if !row.is_dir && path == opened {
    line.bg(surface_hover) |> ignore
  }
  if row.is_dir {
    line
    .child(
      glyph(if row.open { ChevronDown } else { ChevronRight })
      .size(12.0)
      .text_color(text_subtle),
    )
    .child(
      glyph(if row.open { FolderOpen } else { Folder })
      .size(14.0)
      .text_color(text_muted),
    )
    |> ignore
  } else {
    line
    .child(@ui.div().flex_none().w(12.0))
    .child(glyph(file_icon(row.name)).size(14.0).text_color(text_subtle))
    |> ignore
  }
  let name = @ui.div()
    .flex_none()
    .max_w(10000.0)
    .truncate()
    .text_color(if mark is Some(Remove) { text_subtle } else { text_primary })
    .child(row.name)
  line.child(
    if query.is_empty() {
      @ui.div().flex_1().min_w(0.0).truncate().child(row.name)
    } else {
      // 过滤结果：名字后面带上所在的目录
      let dir = split_path(path).0
      @ui.div()
      .flex_1()
      .min_w(0.0)
      .flex_row()
      .gap(6.0)
      .truncate()
      .child(name)
      .child(@ui.div().text_size(11.0).text_color(text_subtle).child(dir))
    },
  )
  |> ignore
  if mark is Some(mark) {
    line.child(
      @ui.div()
      .flex_none()
      .w(12.0)
      .text_size(11.0)
      .font_weight(600)
      .text_color(mark.color())
      .child(mark.letter()),
    )
    |> ignore
  } else if dirty {
    line.child(@ui.div().flex_none().size(6.0).rounded(3.0).bg(warning))
    |> ignore
  }
  line
}
