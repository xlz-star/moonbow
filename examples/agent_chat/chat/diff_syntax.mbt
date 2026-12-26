// diff 的语法高亮。diff 里只有改动附近的几行，注释、字符串可能从改动范围以外
// 开始（例如改动从文档字符串中间开始），只看这几行会把后面全当成字符串。所以
// 面板显示改动时按需取两侧的全文（`git cat-file`），旧文件一侧（删除的行）、新
// 文件一侧（上下文行和新增的行）各用全文高亮，每行按行号取 token。全文还没取到
// 或者取不到（太大、出错）时退回只用 diff 里的行：两侧各自接成一段源码。

///|
/// 一个文件改动前后的全文。
priv enum FileSources {
  /// 两侧的版本（tree 或 commit 的对象名），还没取
  NotLoaded(String, String)
  /// 旧文件、新文件的全文，制表符已经展开（同 diff 的行）；这一侧没有时是 `None`
  Loaded(String?, String?)
  /// 没有全文可用：不知道两侧的版本（测试里直接解析的 diff）、正在取、不取
  /// （二进制、不认识的语言）或者取不到
  Unavailable
}

///|
priv struct DiffSyntax {
  old : @highlight.Highlighter?
  new : @highlight.Highlighter?
  /// 每行在它那一侧源码里的行号（从 0 数），上下文行取新的一侧；`@@` 行等是 -1
  index : Array[Int32]
}

///|
/// 按文件路径认语言；不认识的语言没有高亮器。
fn DiffSyntax::build(file : DiffFile) -> DiffSyntax {
  let index = Array::make(file.lines.length(), -1)
  guard @highlight.language_for_path(file.path) is Some(language) else {
    return { old: None, new: None, index, }
  }
  let highlighter = (source : String?) => {
    match source {
      Some(source) => @highlight.Highlighter::new(language, source)
      None => None
    }
  }
  if file.sources is Loaded(old, new) {
    for i, line in file.lines {
      index[i] = match line.kind {
        Removed => line.old_no - 1
        Context | Added => line.new_no - 1
        _ => -1
      }
    }
    return { old: highlighter(old), new: highlighter(new), index, }
  }
  let old_lines : Array[String] = []
  let new_lines : Array[String] = []
  for i, line in file.lines {
    match line.kind {
      Context => {
        old_lines.push(line.text)
        index[i] = new_lines.length()
        new_lines.push(line.text)
      }
      Removed => {
        index[i] = old_lines.length()
        old_lines.push(line.text)
      }
      Added => {
        index[i] = new_lines.length()
        new_lines.push(line.text)
      }
      _ => ()
    }
  }
  let side = (lines : Array[String]) => {
    if lines.is_empty() {
      None
    } else {
      highlighter(Some(lines.join("\n")))
    }
  }
  { old: side(old_lines), new: side(new_lines), index, }
}

///|
/// 第 `l` 行的语法高亮区间（相对行首）。第一次用到时才建高亮器，每个高亮器只算
/// 到用到的那一行。
fn DiffFile::syntax_tokens(
  self : DiffFile,
  l : Int32,
) -> Array[@highlight.TokenSpan] {
  let syntax = match self.syntax {
    Some(syntax) => syntax
    None => {
      let syntax = DiffSyntax::build(self)
      self.syntax = Some(syntax)
      syntax
    }
  }
  guard l >= 0 && l < syntax.index.length() && syntax.index[l] >= 0 else {
    return []
  }
  let highlighter = if self.lines[l].kind is Removed {
    syntax.old
  } else {
    syntax.new
  }
  match highlighter {
    Some(highlighter) => highlighter.tokens(syntax.index[l])
    None => []
  }
}

///|
/// 记下 diff 两侧的版本，面板显示时再取全文。
fn with_revs(
  files : Array[DiffFile],
  old : String,
  new : String,
) -> Array[DiffFile] {
  for file in files {
    file.sources = NotLoaded(old, new)
  }
  files
}

///|
/// 一次取全文的文件数，剩下的这批取完再取。
let sources_batch : Int32 = 40

///|
/// 取全文：`sh -c 脚本 sh <版本:路径>...`，每个参数输出一份。取得到的先输出
/// `\001` 一行，再输出内容和一个换行；不存在或者超过 1 MB 的只输出 `\002` 一行。
let sources_script : String =
  #|for spec in "$@"; do
  #|  size=$(git cat-file -s "$spec" 2>/dev/null) || size=-1
  #|  if [ "$size" -ge 0 ] && [ "$size" -le 1048576 ]; then
  #|    printf '\001\n'
  #|    git cat-file blob "$spec"
  #|    printf '\n'
  #|  else
  #|    printf '\002\n'
  #|  fi
  #|done

///|
/// `sources_script` 的输出拆成一份份全文，顺序同参数；每行的制表符展开（同 diff
/// 的行）。内容以换行结尾时末尾多出一个空行，不影响按行号取高亮。
fn parse_sources(lines : ArrayView[String]) -> Array[String?] {
  let out : Array[String?] = []
  let body : Array[String] = []
  let mut open = false
  for line in lines {
    if line == "\u{1}" || line == "\u{2}" {
      if open {
        out.push(Some(body.join("\n")))
        body.clear()
      }
      open = line == "\u{1}"
      if !open {
        out.push(None)
      }
    } else if open {
      body.push(expand_tabs(line))
    }
  }
  if open {
    out.push(Some(body.join("\n")))
  }
  out
}

///|
/// 面板正显示着的改动里，认得语言、还没取全文的文件去取，每批 `sources_batch`
/// 个，取完一批接着取下一批。只读对象，不占 git 队列（不等快照）。
fn Chat::ensure_sources(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.diff.visible &&
    self.repo is Repo(info) &&
    self.diff_files().0 is Some(files) else {
    return
  }
  let batch : Array[DiffFile] = []
  let specs = ["-c", sources_script, "sh"]
  for file in files {
    guard file.sources is NotLoaded(old, new) else { continue }
    if file.binary ||
      file.lines.is_empty() ||
      @highlight.language_for_path(file.path) is None {
      file.sources = Unavailable
      continue
    }
    file.sources = Unavailable
    batch.push(file)
    specs.push("\{old}:\{file.old_path}")
    specs.push("\{new}:\{file.path}")
    if batch.length() == sources_batch {
      break
    }
  }
  guard !batch.is_empty() else { return }
  cx.spawn((this, app) => {
    let result = run_command(app, "/bin/sh", specs, info.root)
    let sources = if result.code == 0 && !result.truncated {
      parse_sources(result.out[:])
    } else {
      []
    }
    this.update(app, (this, cx) => {
      for i, file in batch {
        file.sources = if sources.length() == batch.length() * 2 {
          Loaded(sources[2 * i], sources[2 * i + 1])
        } else {
          Unavailable
        }
        // 换成用全文高亮
        file.syntax = None
      }
      this.ensure_sources(cx)
      cx.notify()
    })
  })
  |> ignore
}
