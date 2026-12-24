// 把 Markdown 画成元素树：每个块一个元素，段落和标题是富文本。流式追加时
// 前面的块文字不变，排版直接命中文本系统的缓存，只有最后一块重新排版。

///|
/// Markdown 的外观。尺寸单位是逻辑像素。
#derive(Eq, Debug)
pub(all) struct MarkdownStyle {
  text : @scene.Rgba
  /// 引用、列表符号、代码块标题
  muted : @scene.Rgba
  /// 链接、勾选框
  link : @scene.Rgba
  /// 行内代码的文字和底色
  code : @scene.Rgba
  code_background : @scene.Rgba
  /// 代码块、表头的底色
  block_background : @scene.Rgba
  border : @scene.Rgba
  /// 字号和行高都是没乘文字缩放倍数的值，见 `@ui.Window::text_scale`
  font_size : Float
  line_height : Float
  code_font_size : Float
  code_line_height : Float
  /// 块之间的距离；紧凑列表（项之间没有空行）的项之间用 4
  block_gap : Float
}

///|
/// 浅色外观。
pub fn MarkdownStyle::default() -> MarkdownStyle {
  {
    text: @scene.rgb(0x1F2328U),
    muted: @scene.rgb(0x59636EU),
    link: @scene.rgb(0x0969DAU),
    code: @scene.rgb(0x1F2328U),
    code_background: @scene.rgb(0xEFF1F3U),
    block_background: @scene.rgb(0xF6F8FAU),
    border: @scene.rgb(0xD1D9E0U),
    font_size: 14.0,
    line_height: 22.0,
    code_font_size: 13.0,
    code_line_height: 20.0,
    block_gap: 12.0,
  }
}

///|
/// 一个代码块算好的结果，按元素编号缓存在 `Markdown` 里：代码没变时每帧只
/// 比较一下原文，不重新展开制表符、不重新高亮。
priv struct CodeEntry {
  /// 解析出的原文和围栏后面的信息串，用来判断缓存是否还有效
  raw : String
  info : String
  /// 去掉末尾换行、制表符展开成 4 个空格后的代码
  source : String
  /// 标题栏写的语言名：信息串的第一个词
  label : String
  /// 认识这个语言时的高亮结果，按行缓存
  highlighter : @highlight.Highlighter?
  /// 每行的起点（`source` 里的 UTF-16 偏移），代码块分段显示时截取用；
  /// 行按 `\n` 分，`code_entry` 已经把 `\r\n`、`\r` 换成了 `\n`
  starts : Array[Int32]
}

///|
priv struct Context {
  style : MarkdownStyle
  /// 可点击文字悬停时的颜色
  hover : @scene.Rgba
  syntax : @highlight.Theme
  base_dir : String?
  resolve_image : ((String) -> @ui.ImageSource?)?
  /// 行内代码是不是文件名，是的话可以点开
  file_ref : ((String) -> Bool, (String, @ui.Window, @ui.App) -> Unit)?
  on_link : ((String, @ui.Window, @ui.App) -> Unit)?
  codes : Map[String, CodeEntry]
}

///|
let dark_syntax : @highlight.Theme = @highlight.Theme::dark()

///|
let light_syntax : @highlight.Theme = @highlight.Theme::light()

///|
/// 代码高亮的配色跟着代码块的底色走：深色底用深色配色，浅色底用浅色配色。
fn default_syntax(style : MarkdownStyle) -> @highlight.Theme {
  let c = style.block_background
  if c.r * 0.299 + c.g * 0.587 + c.b * 0.114 < 0.5 {
    dark_syntax
  } else {
    light_syntax
  }
}

///|
fn mix(a : @scene.Rgba, b : @scene.Rgba, t : Float) -> @scene.Rgba {
  {
    r: a.r + (b.r - a.r) * t,
    g: a.g + (b.g - a.g) * t,
    b: a.b + (b.b - a.b) * t,
    a: a.a + (b.a - a.a) * t,
  }
}

///|
fn Markdown::context(
  self : Markdown,
  style : MarkdownStyle,
  on_link : ((String, @ui.Window, @ui.App) -> Unit)?,
  syntax : @highlight.Theme?,
  base_dir : String?,
  resolve_image : ((String) -> @ui.ImageSource?)?,
  is_file_ref : ((String) -> Bool)?,
  on_file_ref : ((String, @ui.Window, @ui.App) -> Unit)?,
) -> Context {
  {
    style,
    hover: mix(style.link, style.text, 0.5),
    syntax: syntax.unwrap_or(default_syntax(style)),
    base_dir,
    resolve_image,
    file_ref: match (is_file_ref, on_file_ref) {
      (Some(is_file), Some(on_file)) => Some((is_file, on_file))
      _ => None
    },
    on_link,
    codes: self.codes,
  }
}

///|
/// 画成元素树。
///
/// - `on_link(目标地址)`：点链接（和点图片）时调用；不给时链接不响应点击。
/// - `syntax`：代码块的语法高亮配色；不给时按代码块的底色选深色或浅色。围栏
///   里的语言认不出来（或没写）的代码块保持原样。
/// - `base_dir`：`![](相对路径)` 的相对路径从这个目录算起；绝对路径（和
///   `file://`）的图片直接显示，不给基准目录时相对路径的图片显示成链接。
/// - `resolve_image(目标地址)`：把图片的目标地址换成图片来源，优先于上面的
///   本地路径规则；调用方用它处理 `http(s)` 地址（自己下载、缓存，给出
///   `ImageSource::File` 或 `Data`）。返回 `None` 的图片再按本地路径处理，
///   都不行就显示成 alt 文字的链接。图片加载中、解码失败时也是这个链接。
/// - `is_file_ref(文字)` 和 `on_file_ref(文字)` 要一起给：`is_file_ref` 对每段
///   行内代码调用（每帧每段一次，要廉价或自己缓存），返回 `true` 的显示成
///   链接样式（悬停变色、手形光标），点击时调用 `on_file_ref(那段文字)`。
///   链接文字里的行内代码不算。普通链接 `[x](相对路径)` 仍走 `on_link`。
///
/// 代码块右上角的按钮把代码复制到剪贴板。里面的元素编号（复制按钮、可点击
/// 的段落）只在本文档内唯一，同一个窗口里有多篇文档时，外面要套一个带 `id`
/// 的元素。
pub fn Markdown::render(
  self : Markdown,
  style : MarkdownStyle,
  on_link? : (String, @ui.Window, @ui.App) -> Unit,
  syntax? : @highlight.Theme,
  base_dir? : String,
  resolve_image? : (String) -> @ui.ImageSource?,
  is_file_ref? : (String) -> Bool,
  on_file_ref? : (String, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let cx = self.context(
    style, on_link, syntax, base_dir, resolve_image, is_file_ref, on_file_ref,
  )
  let column = @ui.div()
    .flex_col()
    .gap(style.block_gap)
    .text_color(style.text)
    .text_size(style.font_size)
    .line_height(style.line_height)
  let mut i = 0
  for block in self.settled {
    if !is_hidden(block) {
      column.child(render_block(cx, block, "b\{i}")) |> ignore
    }
    i += 1
  }
  for block in self.tail {
    if !is_hidden(block) {
      column.child(render_block(cx, block, "b\{i}")) |> ignore
    }
    i += 1
  }
  column
}

///|
/// 文档的一段：`block` 是顶层块的序号。很长的代码块切成几段，`first`、
/// `count` 是这一段的起始行和行数，`last` 表示是不是代码块的最后一段；
/// 整个块是一项时 `count` 为 -1。
priv struct Piece {
  block : Int32
  first : Int32
  count : Int32
  last : Bool
}

///|
/// 代码块超过这么多行时，按项分段显示，每段这么多行。
let code_chunk_lines : Int32 = 60

///|
fn Markdown::block_at(self : Markdown, index : Int32) -> @moonmd.Block? {
  let settled = self.settled.length()
  if index >= 0 && index < settled {
    Some(self.settled[index])
  } else if index >= settled && index - settled < self.tail.length() {
    Some(self.tail[index - settled])
  } else {
    None
  }
}

///|
/// 代码一共几行：`\n`、`\r\n`、`\r` 各是一个换行，没有换行也是一行。
fn count_lines(text : StringView) -> Int32 {
  let mut lines = 1
  let n = text.length()
  let mut i = 0
  while i < n {
    match text.code_unit_at(i) {
      0x0A => lines += 1
      0x0D => {
        if i + 1 < n && text.code_unit_at(i + 1) == 0x0A {
          i += 1
        }
        lines += 1
      }
      _ => ()
    }
    i += 1
  }
  lines
}

///|
fn Markdown::pieces(self : Markdown) -> Array[Piece] {
  if self.pieces is Some(pieces) {
    return pieces
  }
  let pieces = []
  for i in 0..<(self.settled.length() + self.tail.length()) {
    match self.block_at(i) {
      Some(Code(code)) => {
        let lines = count_lines(code.text.trim_end(chars="\r\n"))
        if lines > code_chunk_lines {
          let mut first = 0
          while first < lines {
            let count = code_chunk_lines.min(lines - first)
            pieces.push({
              block: i,
              first,
              count,
              last: first + count >= lines,
            })
            first += count
          }
          continue
        }
        pieces.push({ block: i, first: 0, count: -1, last: true, })
      }
      _ => pieces.push({ block: i, first: 0, count: -1, last: true, })
    }
  }
  self.pieces = Some(pieces)
  pieces
}

///|
/// 文档分成几项，配合 `Markdown::render_item` 把整篇文档放进虚拟列表
/// （`@ui.list`）：列表的项数用它，第 `i` 项画 `render_item(i, ...)`。每个顶层
/// 的块是一项；超过 60 行的代码块切成每 60 行一项，列表不必为露出来的几行
/// 构建整个长代码块。追加内容后项数可能变，记得 `ListState::set_count`。
pub fn Markdown::item_count(self : Markdown) -> Int32 {
  self.pieces().length()
}

///|
/// 第 `index` 项（从 0 数起）画成的元素，参数和 `Markdown::render` 相同；越界
/// 时是个空元素。
///
/// 和 `render` 的区别：项的底部带 `block_gap` 的间距（列表项之间没有间距；
/// 切开的代码块只有最后一段带），套在 `list` 的项里；文字颜色、字号、行高要
/// 由外面设好（`render` 在整篇的外层设）。元素编号和 `render` 里相同。画出来
/// 的元素是新建的，已经排过版的文字命中文本系统的缓存，代码块的高亮结果
/// 缓存在 `Markdown` 里。
pub fn Markdown::render_item(
  self : Markdown,
  index : Int32,
  style : MarkdownStyle,
  on_link? : (String, @ui.Window, @ui.App) -> Unit,
  syntax? : @highlight.Theme,
  base_dir? : String,
  resolve_image? : (String) -> @ui.ImageSource?,
  is_file_ref? : (String) -> Bool,
  on_file_ref? : (String, @ui.Window, @ui.App) -> Unit,
) -> @ui.AnyElement {
  let pieces = self.pieces()
  guard index >= 0 && index < pieces.length() else {
    return @ui.div().into_any()
  }
  let piece = pieces[index]
  guard self.block_at(piece.block) is Some(block) && !is_hidden(block) else {
    return @ui.div().into_any()
  }
  let cx = self.context(
    style, on_link, syntax, base_dir, resolve_image, is_file_ref, on_file_ref,
  )
  let id = "b\{piece.block}"
  let element = match block {
    Code(code) if piece.count >= 0 =>
      code_block(cx, code, id, first=piece.first, count=piece.count).into_any()
    _ => render_block(cx, block, id)
  }
  if piece.last {
    @ui.div().pb(style.block_gap).child(element).into_any()
  } else {
    element
  }
}

///|
fn render_blocks(
  cx : Context,
  blocks : Array[@moonmd.Block],
  path : String,
  tight~ : Bool = false,
) -> @ui.Div {
  let column = @ui.div()
    .flex_col()
    .gap(if tight { 4.0 } else { cx.style.block_gap })
  for i, block in blocks {
    if !is_hidden(block) {
      column.child(render_block(cx, block, "\{path}.\{i}")) |> ignore
    }
  }
  column
}

///|
fn render_block(
  cx : Context,
  block : @moonmd.Block,
  id : String,
) -> @ui.AnyElement {
  let style = cx.style
  match block {
    Paragraph(content) => inline_content(cx, content, id)
    Heading(heading) => {
      let size : Float = match heading.level {
        1 => 22.0
        2 => 19.0
        3 => 17.0
        _ => 15.0
      }
      @ui.div()
      .pt(4.0)
      .text_size(size)
      .line_height((size * 1.4).round())
      .font_weight(600)
      .child(inline_content(cx, heading.content, id))
      .into_any()
    }
    Code(code) => code_block(cx, code, id).into_any()
    Quote(children) =>
      @ui.div()
      .pl(12.0)
      .border_l(3.0)
      .border_color(style.border)
      .text_color(style.muted)
      .child(render_blocks(cx, children, id))
      .into_any()
    List(list) => list_view(cx, list, id).into_any()
    Table(table) => table_view(cx, table, id).into_any()
    Html(html) => html_block(cx, html, id)
    Break => @ui.div().h(1.0).my(4.0).bg(style.border).into_any()
    Footnote(footnote) =>
      @ui.div()
      .flex_row()
      .gap(6.0)
      .text_color(style.muted)
      .child(@ui.div().flex_none().child("\{footnote.number}."))
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .child(render_blocks(cx, footnote.blocks, id)),
      )
      .into_any()
  }
}

///|
/// 不显示的块：只有 HTML 注释的 HTML 块（`<!-- toc -->` 之类）。
fn is_hidden(block : @moonmd.Block) -> Bool {
  match block {
    Html(html) => is_comment_only(html)
    _ => false
  }
}

///|
/// HTML 块里除了注释和空白没有别的东西。
fn is_comment_only(html : String) -> Bool {
  let text = html.trim().to_owned()
  guard text.has_prefix("<!--") else { return false }
  let mut rest = text
  while rest.has_prefix("<!--") {
    guard rest.find("-->") is Some(end) else { return false }
    rest = rest.clamped_view(start=end + 3).trim().to_owned()
  }
  rest.is_empty()
}

///|
/// HTML 块：只由 `<img>` 标签（和不显示的其他标签）组成时显示成图片，否则
/// 照原文显示。
fn html_block(cx : Context, html : String, id : String) -> @ui.AnyElement {
  if html_images(html) is Some(images) {
    let pictures = []
    for image in images {
      if resolve_image(cx, image.0) is Some(source) {
        pictures.push({
          source,
          dest: image.0,
          alt: if image.1.is_empty() {
            []
          } else {
            [Text(image.1)]
          },
        })
      }
    }
    // 有的图片认不出来时整块照原文显示，不丢信息
    if !pictures.is_empty() && pictures.length() == images.length() {
      return pictures_view(cx, pictures, "\{id}.p")
    }
  }
  @ui.div()
  .text_color(cx.style.muted)
  .child(html.trim_end(chars="\n").to_owned())
  .into_any()
}

// ---- 行内 ----

///|
/// 行内元素叠加起来的样式。
#derive(Eq)
priv struct Marks {
  strong : Bool
  emphasis : Bool
  strike : Bool
  link : Bool
  code : Bool
  /// 可以点开的文件名（行内代码）：相邻的两个不合并成一段，悬停变色才能
  /// 只换其中一个
  file_ref : Bool
}

///|
let plain : Marks = {
  strong: false,
  emphasis: false,
  strike: false,
  link: false,
  code: false,
  file_ref: false,
}

///|
/// 可点击区间的目标。
priv enum Destination {
  Link(String)
  FileRef(String)
}

///|
/// 把行内元素拼成一段文字，记下各区间的样式和链接。
priv struct Inlines {
  buffer : StringBuilder
  mut length : Int32
  highlights : Array[(Int32, Int32, Marks)]
  links : Array[(Int32, Int32)]
  destinations : Array[Destination]
  /// 行内代码是不是可以点开的文件名
  is_file_ref : ((String) -> Bool)?
}

///|
fn Inlines::push(self : Inlines, text : String, marks : Marks) -> Unit {
  guard !text.is_empty() else { return }
  let start = self.length
  self.buffer.write_string(text)
  self.length += text.length()
  guard marks != plain else { return }
  // 和前一个区间相连、样式相同时合并：拆开塑形会丢掉两段之间的字距调整
  match self.highlights.last() {
    Some((s, e, m)) if e == start && m == marks && !marks.file_ref =>
      self.highlights[self.highlights.length() - 1] = (s, self.length, m)
    _ => self.highlights.push((start, self.length, marks))
  }
}

///|
fn Inlines::walk(
  self : Inlines,
  inlines : Array[@moonmd.Inline],
  marks : Marks,
) -> Unit {
  for inline in inlines {
    match inline {
      Text(text) => self.push(text, marks)
      Code(code) =>
        // 链接里的行内代码跟着链接走，不再单独可点
        if !marks.link &&
          self.is_file_ref is Some(is_file_ref) &&
          is_file_ref(code) {
          let start = self.length
          self.push(code, { ..marks, code: true, file_ref: true, })
          self.links.push((start, self.length))
          self.destinations.push(FileRef(code))
        } else {
          self.push(code, { ..marks, code: true, })
        }
      Emphasis(children) => self.walk(children, { ..marks, emphasis: true, })
      Strong(children) => self.walk(children, { ..marks, strong: true, })
      Strike(children) => self.walk(children, { ..marks, strike: true, })
      Link(link) => self.link(link.dest, link.content, marks, "")
      // 显示不了的图片（地址认不出来，或者夹在别的行内元素里）：替代文字，
      // 点开看原图
      Image(image) => self.link(image.dest, image.content, marks, image.dest)
      Html(html) => self.push(html, marks)
      Break(Soft) => self.push(" ", marks)
      Break(Hard) => self.push("\n", marks)
      FootnoteRef(reference) =>
        self.push("[\{reference.number}]", { ..marks, link: true, })
    }
  }
}

///|
/// 链接：内容为空时显示 `fallback`。
fn Inlines::link(
  self : Inlines,
  destination : String,
  content : Array[@moonmd.Inline],
  marks : Marks,
  fallback : String,
) -> Unit {
  let start = self.length
  self.walk(content, { ..marks, link: true, })
  if self.length == start {
    self.push(fallback, { ..marks, link: true, })
  }
  if self.length > start {
    self.links.push((start, self.length))
    self.destinations.push(Link(destination))
  }
}

///|
fn highlight_style(marks : Marks, style : MarkdownStyle) -> @ui.HighlightStyle {
  @ui.HighlightStyle::new(
    color?=if marks.link || marks.file_ref {
      Some(style.link)
    } else if marks.code {
      Some(style.code)
    } else {
      None
    },
    background?=if marks.code { Some(style.code_background) } else { None },
    weight?=if marks.strong { Some(600) } else { None },
    italic?=if marks.emphasis { Some(true) } else { None },
    family?=if marks.code { Some(@text.monospace) } else { None },
    strikethrough?=if marks.strike { Some(true) } else { None },
  )
}

///|
fn new_inlines(cx : Context) -> Inlines {
  {
    buffer: StringBuilder(),
    length: 0,
    highlights: [],
    links: [],
    destinations: [],
    is_file_ref: match cx.file_ref {
      Some((is_file_ref, _)) => Some(is_file_ref)
      None => None
    },
  }
}

///|
/// 拼好的行内元素变成富文本：区间样式，和（调用方给了处理函数时）可点击的
/// 区间。`id` 是可点击时的元素编号。
fn Inlines::text(
  self : Inlines,
  cx : Context,
  id : String,
  clickable~ : Bool = true,
) -> @ui.StyledText {
  let text = @ui.styled_text(self.buffer.to_string())
  for highlight in self.highlights {
    let (start, end, marks) = highlight
    text.highlight(start, end, highlight_style(marks, cx.style)) |> ignore
  }
  // 没有处理函数的链接不响应点击
  let ranges = []
  let targets = []
  for i, range in self.links {
    let destination = self.destinations[i]
    let clickable = match destination {
      Link(_) => cx.on_link is Some(_)
      FileRef(_) => cx.file_ref is Some(_)
    }
    if clickable {
      ranges.push(range)
      targets.push(destination)
    }
  }
  if clickable && !ranges.is_empty() {
    text
    .on_click(id, ranges, (i, window, app) => {
      match targets[i] {
        Link(destination) =>
          if cx.on_link is Some(on_link) {
            on_link(destination, window, app)
          }
        FileRef(name) =>
          if cx.file_ref is Some((_, on_file_ref)) {
            on_file_ref(name, window, app)
          }
      }
    })
    .hover_color(cx.hover)
    |> ignore
  }
  text
}

///|
/// 一串行内元素画成一段富文本，`id` 是可点击时的元素编号。
fn inline_text(
  cx : Context,
  inlines : Array[@moonmd.Inline],
  id : String,
) -> @ui.StyledText {
  let built = new_inlines(cx)
  built.walk(inlines, plain)
  built.text(cx, id)
}

///|
/// 一串行内元素：没有能显示的图片时是一段富文本；有的话图片单独占行，前后的
/// 文字各是一段富文本，竖着排。
fn inline_content(
  cx : Context,
  inlines : Array[@moonmd.Inline],
  id : String,
) -> @ui.AnyElement {
  guard split_pictures(cx, inlines) is Some(segments) else {
    return inline_text(cx, inlines, id).into_any()
  }
  let column = @ui.div().flex_col().gap(8.0)
  for i, segment in segments {
    match segment {
      Texts(items) =>
        column.child(inline_text(cx, items, "\{id}.t\{i}")) |> ignore
      Pictures(pictures) =>
        column.child(pictures_view(cx, pictures, "\{id}.p\{i}")) |> ignore
    }
  }
  column.into_any()
}

// ---- 代码块、列表、表格 ----

///|
/// 这个代码块的算好的结果：缓存里的原文没变就直接用。
fn code_entry(cx : Context, code : @moonmd.Code, id : String) -> CodeEntry {
  if cx.codes.get(id) is Some(entry) &&
    entry.raw == code.text &&
    entry.info == code.info {
    return entry
  }
  // 换行统一成 `\n`（和 `count_lines` 的规则一致），制表符展开成 4 个空格
  let mut text = code.text
  if text.contains_char('\r') {
    text = text
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
  }
  let source = text
    .trim_end(chars="\n")
    .to_owned()
    .replace_all(old="\t", new="    ")
  let starts = [0]
  for i in 0..<source.length() {
    if source[i] == '\n' {
      starts.push(i + 1)
    }
  }
  let label = match code.info.split(" ").next() {
    Some(word) => word.to_owned()
    None => ""
  }
  let highlighter = match @highlight.language_for_fence(code.info) {
    Some(language) => @highlight.Highlighter::new(language, source)
    None => None
  }
  let entry = {
    raw: code.text,
    info: code.info,
    source,
    label,
    highlighter,
    starts,
  }
  cx.codes[id] = entry
  entry
}

///|
/// 代码块：标题栏写语言名，右边是复制按钮；代码用等宽字体，太长的行折行。
/// 认识围栏里的语言时按语法着色，不认识的保持原样。
///
/// 只显示第 `first` 行起的 `count` 行时（`count` 为负数是全部）是长代码块的
/// 一段：第一段带标题栏和上边框，最后一段带下边框，几段拼起来和整个代码块
/// 一样；复制按钮复制整个代码块的代码。
fn code_block(
  cx : Context,
  code : @moonmd.Code,
  id : String,
  first~ : Int32 = 0,
  count~ : Int32 = -1,
) -> @ui.Div {
  let style = cx.style
  let entry = code_entry(cx, code, id)
  let source = entry.source
  let total = entry.starts.length()
  let count = if count < 0 { total - first } else { count.min(total - first) }
  let is_first = first == 0
  let is_last = first + count >= total
  let body = @ui.div()
    .px(12.0)
    .font_family(@text.monospace)
    .text_size(style.code_font_size)
    .line_height(style.code_line_height)
  if is_first {
    body.pt(10.0) |> ignore
  }
  if is_last {
    body.pb(10.0) |> ignore
  }
  match entry.highlighter {
    Some(highlighter) =>
      body.child(highlighter.styled_lines(first, count, cx.syntax)) |> ignore
    None =>
      if first == 0 && count == total {
        body.child(source) |> ignore
      } else if count > 0 {
        let end = if first + count < total {
          entry.starts[first + count] - 1
        } else {
          source.length()
        }
        body.child(
          source.clamped_view(start=entry.starts[first], end~).to_owned(),
        )
        |> ignore
      }
  }
  let top : Float = if is_first { 8.0 } else { 0.0 }
  let bottom : Float = if is_last { 8.0 } else { 0.0 }
  let frame = @ui.div()
    .flex_col()
    .corner_radii({
      top_left: top,
      top_right: top,
      bottom_right: bottom,
      bottom_left: bottom,
    })
    .border_l(1.0)
    .border_r(1.0)
    .border_color(style.border)
    .bg(style.block_background)
    .overflow_hidden()
  if is_first {
    frame.border_t(1.0) |> ignore
  }
  if is_last {
    frame.border_b(1.0) |> ignore
  }
  if is_first {
    frame.child(
      scaled(scale => {
        // 文字放大多占多少，标题栏就长多少
        let growth = (scale - 1.0).max(0.0) * 16.0
        @ui.div()
        .flex_row()
        .items_center()
        .h(32.0 + growth.ceil())
        .pl(12.0)
        .pr(4.0)
        .border_b(1.0)
        .border_color(style.border)
        .text_size(12.0)
        .line_height(16.0)
        .text_color(style.muted)
        .child(@ui.div().flex_1().child(entry.label))
        .child(
          @ui.div()
          .id("\{id}-copy")
          .flex_row()
          .items_center()
          .justify_center()
          .size(24.0)
          .rounded(6.0)
          .cursor_pointer()
          .hover(s => s.bg(style.border))
          .on_click((_, _, app) => app.write_clipboard(source))
          .child(@icons.icon(Copy).size(14.0)),
        )
        .into_any()
      }),
    )
    |> ignore
  }
  frame.child(body)
}

///|
fn list_view(cx : Context, list : @moonmd.ListBlock, id : String) -> @ui.Div {
  let style = cx.style
  let column = @ui.div()
    .flex_col()
    .gap(if list.tight { 4.0 } else { style.block_gap })
  // 有序列表的序号列按最宽的序号留宽，项的文字才对得齐
  let digits_width : Float = match list.kind {
    Ordered(start, _) => {
      let mut digits = 1
      let mut last = start + list.items.length() - 1
      while last >= 10 {
        digits += 1
        last = last / 10
      }
      Float::from_int(digits) * 8.0
    }
    Bullet(_) => 0.0
  }
  for i, item in list.items {
    let marker = match item.task {
      Plain => {
        let text = match list.kind {
          Bullet(_) => "•"
          Ordered(start, delimiter) => "\{start + i}\{delimiter}"
        }
        scaled(scale => {
          @ui.div()
          .flex_none()
          .flex_row()
          .justify_end()
          .min_w((digits_width * scale + 8.0).max(16.0))
          .text_color(style.muted)
          .child(text)
          .into_any()
        })
      }
      task => checkbox(style, task is Checked)
    }
    column.child(
      @ui.div()
      .flex_row()
      .items_start()
      .gap(8.0)
      .child(marker)
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .child(render_blocks(cx, item.blocks, "\{id}.\{i}", tight=list.tight)),
      ),
    )
    |> ignore
  }
  column
}

///|
/// 任务列表的勾选框，和第一行文字竖直居中。
fn checkbox(style : MarkdownStyle, checked : Bool) -> @ui.AnyElement {
  let checkbox = @ui.div()
    .flex_row()
    .items_center()
    .justify_center()
    .size(14.0)
    .rounded(3.0)
    .border(1.0)
  let checkbox = if checked {
    checkbox
    .bg(style.link)
    .border_color(style.link)
    .text_color(@scene.rgb(0xFFFFFFU))
    .child(@icons.icon(Check).size(11.0))
  } else {
    checkbox.border_color(style.muted)
  }
  scaled(scale => {
    @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .h(style.line_height * scale)
    .child(checkbox)
    .into_any()
  })
}

///|
/// 尺寸要跟着文字缩放倍数变的一小块：布局时才知道所在子树的倍数，拿到它再构造元素。
priv struct Scaled {
  build : (Float) -> @ui.AnyElement
}

///|
impl @ui.RenderOnce for Scaled with fn render(self, window, _app) {
  (self.build)(window.text_scale())
}

///|
fn scaled(build : (Float) -> @ui.AnyElement) -> @ui.AnyElement {
  @ui.component(Scaled::{ build, })
}

///|
/// 表格：各列等宽，表头加粗、带底色，单元格按列的对齐方式摆放。
fn table_view(cx : Context, table : @moonmd.Table, id : String) -> @ui.Div {
  let style = cx.style
  let columns = table.align.length()
  let row = (cells : Array[Array[@moonmd.Inline]], r : Int32) => {
    let row = @ui.div().flex_row()
    for c, cell in cells {
      let div = @ui.div().flex_1().min_w(0.0).flex_row().px(10.0).py(6.0)
      match table.align[c] {
        Right => div.justify_end() |> ignore
        Center => div.justify_center() |> ignore
        _ => ()
      }
      if c + 1 < columns {
        div.border_r(1.0).border_color(style.border) |> ignore
      }
      row.child(div.child(inline_content(cx, cell, "\{id}.\{r}.\{c}")))
      |> ignore
    }
    row
  }
  let column = @ui.div()
    .flex_col()
    .rounded(8.0)
    .border(1.0)
    .border_color(style.border)
    .overflow_hidden()
    .child(row(table.head, 0).bg(style.block_background).font_weight(600))
  for r, cells in table.body {
    column.child(row(cells, r + 1).border_t(1.0).border_color(style.border))
    |> ignore
  }
  column
}
