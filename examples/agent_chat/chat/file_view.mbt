// 右面板的“文件”页：只读查看一个文件。文本用等高的虚拟列表显示，带行号、等宽
// 字体、语法高亮，制表符展开、长行截短；Markdown 文件默认显示渲染结果，可以切到
// 源码；二进制文件和超过 2 MB 的文件只给提示；图片用 `img` 显示。顶部是路径，
// 可以复制路径、用默认程序打开。

///|
/// 文件超过这么大（字节）就不显示内容。
let max_view_bytes : Int64 = 2097152L

///|
/// 一行最多显示这么多个字符，再长的截断并加省略号。
let max_line_chars : Int32 = 1000

///|
/// 制表符对齐到的列宽。
let tab_width : Int32 = 4

///|
let file_line_height : Float = 20.0

///|
priv enum FileContent {
  /// 文本：已经展开制表符、截短过的各行；认得语言时带语法高亮
  Lines(Array[String], @highlight.Highlighter?)
  /// 图片：文件的绝对路径
  Picture(String)
  /// 不显示内容，只给原因（二进制、太大、读不了）
  Message(String)
}

///|
priv struct FileView {
  /// 绝对路径
  path : String
  /// 显示用的路径：在工作目录里的是相对路径
  rel : String
  content : FileContent
  scroll : @ui.ScrollHandle
  /// 要看的那一行（从 1 数，对话里点了带行号的文件名），高亮显示
  line : Int32?
  /// Markdown 文件渲染出来的内容和它的列表
  markdown : (@markdown.Markdown, @ui.ListState)?
  /// Markdown 文件显示渲染结果（否则显示源码）
  mut preview : Bool
}

///|
/// 扩展名是图片（`img` 能解码的 PNG、JPEG）。`name` 要先转成小写。
fn is_image_name(name : String) -> Bool {
  name.has_suffix(".png") || name.has_suffix(".jpg") || name.has_suffix(".jpeg")
}

///|
/// 扩展名是 Markdown。`name` 要先转成小写。
fn is_markdown_name(name : String) -> Bool {
  name.has_suffix(".md") || name.has_suffix(".markdown")
}

///|
/// 一行文字显示出来的样子：制表符按 `tab_width` 对齐到列，超过 `max_line_chars`
/// 个字符的截断并加省略号，去掉行尾的 `\r`。
fn display_line(text : String) -> String {
  let out = StringBuilder()
  let mut column = 0
  for c in text {
    if c == '\r' {
      continue
    }
    if column >= max_line_chars {
      out.write_char('…')
      break
    }
    if c == '\t' {
      let pad = tab_width - column % tab_width
      for _ in 0..<pad {
        out.write_char(' ')
      }
      column += pad
    } else {
      out.write_char(c)
      column += 1
    }
  }
  out.to_string()
}

///|
/// 文本拆成显示的行：文件以换行结尾时不多出一个空行。
fn text_lines(text : String) -> Array[String] {
  let lines = []
  for line in text.split("\n") {
    lines.push(display_line(line.to_owned()))
  }
  if lines.length() > 1 && lines[lines.length() - 1].is_empty() {
    lines.pop() |> ignore
  }
  lines
}

///|
/// 一位小数的数。
fn one_decimal(value : Double) -> String {
  let tenths = (value * 10.0).round().to_int()
  "\{tenths / 10}.\{tenths % 10}"
}

///|
/// 字节数的显示。
fn size_text(bytes : Int64) -> String {
  if bytes < 1024L {
    "\{bytes} 字节"
  } else if bytes < 1048576L {
    "\{one_decimal(bytes.to_double() / 1024.0)} KB"
  } else {
    "\{one_decimal(bytes.to_double() / 1048576.0)} MB"
  }
}

///|
/// 读出文件内容：图片按扩展名认，其余的先看大小，再看前 8000 字节里有没有 NUL
/// （有就当二进制）。
fn load_file_content(path : String, name : String) -> FileContent {
  if is_image_name(name.to_lower()) {
    return Picture(path)
  }
  let size = @fs.file_size(path) catch {
    _ => return Message("文件不存在或者读不了")
  }
  if size > max_view_bytes {
    return Message(
      "文件有 \{size_text(size)}，超过 2 MB，不显示内容",
    )
  }
  let bytes = @fs.read_file_to_bytes(path) catch {
    _ => return Message("文件读不了")
  }
  for i = 0; i < bytes.length() && i < 8000; i = i + 1 {
    if bytes[i] == b'\x00' {
      return Message(
        "二进制文件（\{size_text(size)}），不显示内容",
      )
    }
  }
  let lines = text_lines(@utf8.decode_lossy(bytes))
  let highlighter = match @highlight.language_for_path(path) {
    Some(language) => @highlight.Highlighter::new(language, lines.join("\n"))
    None => None
  }
  Lines(lines, highlighter)
}

///|
/// 在右面板的“文件”页查看 `path`（绝对路径，或者相对当前线程工作目录的路径）。
/// 对话里点文件名、侧栏文件树里点文件都调用它。给了 `line`（从 1 数）时滚到
/// 那一行并高亮，Markdown 文件这时显示源码。
fn Workspace::open_file(
  self : Workspace,
  path : String,
  cx : @ui.Context[Workspace],
  line? : Int32,
) -> Unit {
  let cwd = self.threads[self.active].chat.read(cx.app()).cwd
  let full = @host.absolute_path(cwd, path)
  let rel = display_path(cwd, full)
  let content = load_file_content(full, basename(full))
  let markdown = match content {
    Lines(lines, _) if is_markdown_name(full.to_lower()) => {
      let markdown = @markdown.Markdown::new(lines.join("\n"))
      Some((markdown, @ui.ListState::new(markdown.item_count())))
    }
    _ => None
  }
  let scroll = @ui.ScrollHandle::new()
  if line is Some(n) {
    // 上面留出几行
    scroll.scroll_to(Float::from_int((n - 4).max(0)) * file_line_height)
  }
  self.file_view = Some({
    path: full,
    rel,
    content,
    scroll,
    line,
    markdown,
    preview: markdown is Some(_) && line is None,
  })
  self.panel_open = true
  self.panel_tab = Files
  self.sync_panel(cx)
  cx.notify()
}

///|
/// 文件里第 `n` 行（从 0 数）的文字：`line` 是已经展开制表符、截短过的这一行，
/// 有高亮器时用它配色（它的源码就是这些行接起来的）。
fn file_line(
  highlighter : @highlight.Highlighter?,
  n : Int32,
  line : String,
) -> @ui.Div {
  let cell = @ui.div().flex_1().min_w(0.0).truncate()
  match highlighter {
    Some(highlighter) => cell.child(highlighter.styled_line(n, syntax_theme))
    None => cell.child(line)
  }
}

///|
/// 路径所在的目录。
fn dirname(path : String) -> String {
  match path.rev_find("/") {
    Some(0) => "/"
    Some(2) if @host.drive_rooted(path) => path.clamped_view(end=3).to_owned()
    Some(i) => path.clamped_view(end=i).to_owned()
    None => "."
  }
}

///|
/// “文件”页：路径和按钮，下面是内容。
fn file_page_view(view : FileView, cx : @ui.Context[Workspace]) -> @ui.Div {
  let path = view.path
  let header = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(4.0)
    .h(36.0)
    .pl(12.0)
    .pr(8.0)
    .border_b(1.0)
    .border_color(border)
    .child(glyph(file_icon(basename(path))).size(14.0).text_color(text_subtle))
    .child(
      @ui.div()
      .flex_1()
      .min_w(0.0)
      .truncate()
      .text_size(12.0)
      .text_color(text_muted)
      .child(view.rel),
    )
  // Markdown 文件：在渲染结果和源码之间切换
  if view.markdown is Some(_) {
    header.child(
      icon_button(
        "file-preview",
        if view.preview {
          FileText
        } else {
          Eye
        },
        if view.preview {
          "看源码"
        } else {
          "看渲染结果"
        },
      )
      .size(24.0)
      .on_click(
        cx.listener((this, _, _, cx) => {
          if this.file_view is Some(view) {
            view.preview = !view.preview
          }
          cx.notify()
        }),
      ),
    )
    |> ignore
  }
  header
  .child(
    icon_button("file-copy-path", Copy, "复制路径")
    .size(24.0)
    .on_click(cx.listener((this, _, _, cx) => this.copy_file_path(path, cx))),
  )
  .child(
    icon_button("file-open", ExternalLink, "用默认程序打开")
    .size(24.0)
    .on_click((_, _, _) => @process.open(path)),
  )
  |> ignore
  let body = match view.content {
    Message(message) =>
      @ui.div()
      .flex_1()
      .min_h(0.0)
      .flex_col()
      .items_center()
      .justify_center()
      .gap(8.0)
      .text_size(13.0)
      .text_color(text_subtle)
      .child(glyph(File).size(24.0))
      .child(message)
    Picture(path) =>
      @ui.div()
      .flex_1()
      .min_h(0.0)
      .p(16.0)
      .child(
        @ui.img(@ui.ImageSource::File(path))
        .alt(basename(path))
        .w_full()
        .object_fit(ScaleDown)
        .fallback(
          @ui.div()
          .text_size(13.0)
          .text_color(text_subtle)
          .child("图片解码失败"),
        ),
      )
    Lines(lines, highlighter) =>
      match (view.preview, view.markdown) {
        (true, Some((markdown, list))) => markdown_page(markdown, list, path)
        _ => code_page(view, lines, highlighter)
      }
  }
  @ui.div().flex_1().min_h(0.0).flex_col().child(header).child(body)
}

///|
/// 文本的源码：行号加上各行，要看的那一行高亮。
fn code_page(
  view : FileView,
  lines : Array[String],
  highlighter : @highlight.Highlighter?,
) -> @ui.Div {
  let digits = lines.length().to_string().length()
  let gutter = Float::from_int(digits) * 7.3 + 16.0
  let target = view.line
  let list = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .font_family("monospace")
    .text_size(12.0)
  @ui.div()
  .flex_1()
  .min_h(0.0)
  .flex_col()
  .child(
    list
    |> @ui.uniform_list(view.scroll, lines.length(), file_line_height, (
      start,
      end,
    ) => {
      Array::makei(end - start, k => {
        let n = start + k
        let row = @ui.div().flex_row().items_center().h_full()
        if target == Some(n + 1) {
          row.bg(accent.opacity(0.16)) |> ignore
        }
        row
        .child(
          @ui.div()
          .flex_none()
          .w(gutter)
          .pr(10.0)
          .flex_row()
          .justify_end()
          .text_color(text_subtle)
          .child((n + 1).to_string()),
        )
        .child(file_line(highlighter, n, lines[n]))
      })
    }),
  )
}

///|
/// Markdown 文件渲染出来的样子：每个顶层块一项的虚拟列表，相对路径的图片相对
/// 文件所在的目录。
fn markdown_page(
  markdown : @markdown.Markdown,
  list : @ui.ListState,
  path : String,
) -> @ui.Div {
  let base_dir = dirname(path)
  @ui.div()
  .flex_1()
  .min_h(0.0)
  .flex_col()
  .child(
    @ui.list(list, @ui.div().flex_1().min_h(0.0).style(), i => {
      @ui.div()
      .px(24.0)
      .pt(if i == 0 { 16.0 } else { 0.0 })
      .text_size(markdown_style.font_size)
      .line_height(markdown_style.line_height)
      .text_color(text_primary)
      .child(
        markdown.render_item(i, markdown_style, on_link=open_link, base_dir~),
      )
    }),
  )
}

///|
fn Workspace::copy_file_path(
  self : Workspace,
  path : String,
  cx : @ui.Context[Workspace],
) -> Unit {
  cx.app().write_clipboard(path)
  self.show_toast("已复制路径", cx)
}
