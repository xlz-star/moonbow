// `@` 引用工作区里的文件和目录：用 `git ls-files` 或系统目录枚举取得文件列表，
// 模糊匹配后把引用到的路径作为 `resource_link` 附在消息里
// （ACP 要求所有 agent 都认这种内容），agent 自己去读。

///|
priv enum FileListState {
  NotLoaded
  Loading
  Loaded
}

///|
priv struct FileIndex {
  mut state : FileListState
  /// 相对工作目录的路径；目录以 `/` 结尾
  paths : Array[String]
  known : Map[String, Bool]
}

///|
/// 列表最多收这么多条，再大的仓库只取前面的。
let max_files : Int32 = 50000

///|
fn FileIndex::new() -> FileIndex {
  { state: NotLoaded, paths: [], known: Map([]), }
}

///|
fn FileIndex::insert(self : FileIndex, path : String) -> Unit {
  if !self.known.contains(path) && self.paths.length() < max_files {
    self.known.set(path, true)
    self.paths.push(path)
  }
}

///|
/// 收下一行文件路径，顺带收下它所在的各级目录。
fn FileIndex::add(self : FileIndex, line : String) -> Unit {
  let path = line.trim_end(chars="\r")
  let path = if path.has_prefix("./") {
    path.clamped_view(start=2)
  } else {
    path
  }
  guard !path.is_empty() else { return }
  let path = path.to_owned()
  for i = 0; i < path.length(); i = i + 1 {
    if path.code_unit_at(i) == '/' {
      self.insert(path.clamped_view(end=i + 1).to_owned())
    }
  }
  self.insert(path)
}

///|
fn ascii_lower(c : Char) -> Char {
  if c >= 'A' && c <= 'Z' {
    (c.to_int() + 32).unsafe_to_char()
  } else {
    c
  }
}

///|
fn is_path_separator(c : Char) -> Bool {
  c == '/' || c == '_' || c == '-' || c == '.' || c == ' '
}

///|
/// 模糊匹配的得分：`query` 的字符按顺序都在 `candidate` 里出现才算匹配（不分
/// 大小写），连续、在词首、在文件名里的匹配加分，文件名里直接含有查询再加分，
/// 路径越长越减分。不匹配时为 `None`。
fn fuzzy_score(candidate : String, query : String) -> Int32? {
  if query.is_empty() {
    return Some(0)
  }
  let chars = candidate.to_array()
  let wanted = query.to_array().map(ascii_lower)
  // 文件名从最后一个 `/` 之后开始（目录去掉结尾的 `/`）
  let mut name_start = 0
  for i = 0; i < chars.length() - 1; i = i + 1 {
    if chars[i] == '/' {
      name_start = i + 1
    }
  }
  let mut score = 0
  let mut matched = 0
  let mut previous = -2
  for i, c in chars {
    guard matched < wanted.length() else { break }
    if ascii_lower(c) == wanted[matched] {
      score += 10
      if previous == i - 1 {
        score += 15
      }
      if i == 0 || is_path_separator(chars[i - 1]) {
        score += 20
      }
      if i >= name_start {
        score += 5
      }
      previous = i
      matched += 1
    }
  }
  guard matched == wanted.length() else { return None }
  let name = candidate.clamped_view(start=name_start).to_owned().to_lower()
  if name.contains(query.to_lower()) {
    score += 40
  }
  Some(score - chars.length() / 3)
}

///|
/// 路径有几级（目录结尾的 `/` 不算）。
fn path_depth(path : String) -> Int32 {
  let mut depth = 0
  for i = 0; i < path.length() - 1; i = i + 1 {
    if path.code_unit_at(i) == '/' {
      depth += 1
    }
  }
  depth
}

///|
/// 和 `query` 最匹配的至多 `limit` 条路径。查询为空时按层级浅、路径名排。
fn FileIndex::search(
  self : FileIndex,
  query : String,
  limit : Int32,
) -> Array[String] {
  let scored : Array[(Int32, String)] = []
  for path in self.paths {
    if fuzzy_score(path, query) is Some(score) {
      scored.push((score, path))
    }
  }
  if query.is_empty() {
    scored.sort_by((a, b) => {
      let depth = path_depth(a.1).compare(path_depth(b.1))
      if depth != 0 {
        depth
      } else {
        a.1.lexical_compare(b.1)
      }
    })
  } else {
    scored.sort_by((a, b) => {
      if a.0 != b.0 {
        b.0.compare(a.0)
      } else {
        a.1.length().compare(b.1.length())
      }
    })
  }
  scored[:limit.min(scored.length())].iter().map(entry => entry.1).to_array()
}

///|
fn is_space_unit(c : UInt16) -> Bool {
  c == ' ' || c == '\n' || c == '\t' || c == '\r'
}

///|
/// 引用到这些字符为止：空白和中英文标点（`.`、`-`、`_`、`/` 都可能在路径里）。
fn is_mention_stop(c : UInt16) -> Bool {
  is_space_unit(c) ||
  c == ',' ||
  c == ';' ||
  c == '!' ||
  c == '?' ||
  c == '(' ||
  c == ')' ||
  c == '"' ||
  c == '\'' ||
  c == '，' ||
  c == '。' ||
  c == '；' ||
  c == '：' ||
  c == '！' ||
  c == '？' ||
  c == '（' ||
  c == '）' ||
  c == '、' ||
  c == '“' ||
  c == '”' ||
  c == '《' ||
  c == '》'
}

///|
fn is_ascii_alnum(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}

///|
/// `i` 处的 `@` 能不能开始一个引用：在开头，或者前面不是英文字母和数字（中文
/// 里常不空格直接写 `看看@ui`；邮件地址不算）。
fn mention_starts_at(text : String, i : Int32) -> Bool {
  text.code_unit_at(i) == '@' &&
  (i == 0 || !is_ascii_alnum(text.code_unit_at(i - 1)))
}

///|
/// 消息里的各个引用：[`@` 的位置, 终点)，至少有一个字符的路径。
fn mention_ranges(text : String) -> Array[(Int32, Int32)] {
  let out = []
  let mut i = 0
  while i < text.length() {
    if mention_starts_at(text, i) {
      let mut end = i + 1
      while end < text.length() && !is_mention_stop(text.code_unit_at(end)) {
        end += 1
      }
      // 句末的点、冒号不算路径
      while end > i + 1 &&
            (
              text.code_unit_at(end - 1) == '.' ||
              text.code_unit_at(end - 1) == ':'
            ) {
        end -= 1
      }
      if end > i + 1 {
        out.push((i, end))
      }
      i = end
    } else {
      i += 1
    }
  }
  out
}

///|
/// 文件列表里的相对路径转成与附件相同的 `file://` 地址。
fn file_uri(cwd : String, path : String) -> String {
  path_uri(@host.absolute_path(cwd, path))
}

///|
/// 消息里引用的、在文件列表里的路径，作为 `resource_link` 附在消息后面。
fn FileIndex::links(
  self : FileIndex,
  text : String,
  cwd : String,
) -> Array[Json] {
  let out : Array[Json] = []
  let seen : Map[String, Bool] = Map([])
  for range in mention_ranges(text) {
    let path = text.clamped_view(start=range.0 + 1, end=range.1).to_owned()
    if self.known.contains(path) && !seen.contains(path) {
      seen.set(path, true)
      out.push({
        "type": "resource_link",
        "uri": Json::string(file_uri(cwd, path)),
        "name": Json::string(path),
      })
    }
  }
  out
}

///|
/// 用户消息里的引用（`@路径`）和开头的命令（`/名字`）换个颜色。
fn message_text(text : String) -> @ui.StyledText {
  let styled = @ui.styled_text(text)
  let style = @ui.HighlightStyle::new(color=mention)
  if text.has_prefix("/") {
    let mut end = 1
    while end < text.length() && !is_space_unit(text.code_unit_at(end)) {
      end += 1
    }
    if end > 1 {
      styled.highlight(0, end, style) |> ignore
    }
  }
  for range in mention_ranges(text) {
    styled.highlight(range.0, range.1, style) |> ignore
  }
  styled
}

///|
/// 开始列工作区的文件（只列一次）。
fn Chat::load_files(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.files.state is NotLoaded else { return }
  self.files.state = Loading
  let cwd = self.cwd
  cx.spawn((this, app) => {
    let (listed, _) = list_files(app, cwd, mentions=true)
    this.update(app, (this, cx) => {
      for line in listed.out {
        this.files.add(line)
      }
      this.files.state = Loaded
      this.update_completion(cx)
      cx.notify()
    })
  })
  |> ignore
}
