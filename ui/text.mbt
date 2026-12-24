///|
/// 文字的水平对齐方式，定义在 `text` 包里，这里重新导出，只依赖 `ui` 的代码也能用。
pub using @text {type TextAlign}

///|
/// 文字元素：单一样式，样式和颜色继承自祖先元素；宽度受限时自动换行，继承到
/// `whitespace_nowrap` 时排成一行，继承到 `text_ellipsis`、`line_clamp` 时超出的截短，
/// 每一行按继承到的 `text_align` 在元素宽度里对齐。
struct Text {
  content : String
  mut resolved : ResolvedText
  mut layout : @text.TextLayout?
  mut layout_width : Float
  mut font_count : Int32
  mut paint_cache : TextPaintCache?
  mut intrinsic : @layout_geometry.Size[Double]?
  mut handle : TextHandle?
}

///|
pub fn text(content : String) -> Text {
  {
    content,
    resolved: default_text,
    layout: None,
    layout_width: 0.0,
    font_count: 0,
    paint_cache: None,
    intrinsic: None,
    handle: None,
  }
}

///|
/// 文字最近一次的排版结果。由调用方持有并跨帧保留，交给 `Text::track` 或
/// `StyledText::track`，每一帧排好版后更新；在事件处理函数里读到的是当前显示的结果，在
/// `render` 里读到的是上一帧的。
struct TextHandle {
  mut layout : @text.TextLayout?
}

///|
pub fn TextHandle::new() -> TextHandle {
  { layout: None, }
}

///|
/// 文字放不下，有一部分换成了省略号。例如只在这时才显示完整内容的提示。
pub fn TextHandle::is_truncated(self : TextHandle) -> Bool {
  self.layout is Some(layout) && layout.is_truncated()
}

///|
/// 最近一次的排版；还没显示过时是 `None`。
pub fn TextHandle::layout(self : TextHandle) -> @text.TextLayout? {
  self.layout
}

///|
/// 把排版结果记到 `handle` 里，用来查询有没有被截短。
pub fn Text::track(self : Text, handle : TextHandle) -> Text {
  self.handle = Some(handle)
  self
}

///|
/// 同 `Text::track`。
pub fn StyledText::track(self : StyledText, handle : TextHandle) -> StyledText {
  self.handle = Some(handle)
  self
}

///|
/// 绘制时的文字颜色是 `color` 时用的渐变：状态样式（悬停等）改了颜色时用纯色。
fn ResolvedText::fill_for(
  self : ResolvedText,
  color : @scene.Rgba,
) -> @scene.Background? {
  if color == self.color {
    self.fill
  } else {
    None
  }
}

///|
pub impl IntoElement for Text with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend Text with IntoElement::{into_any}

///|
/// 字符串直接作为文字子元素。
pub impl IntoElement for String with fn into_any(self) {
  AnyElement::new(text(self))
}

///|
let text_layout_style : LayoutStyle = Style::new().layout_style()

///|
pub impl Element for Text with fn request_layout(self, window) {
  let resolved = window.text_style()
  self.resolved = resolved
  self.layout = None
  self.intrinsic = None
  window.push_layout_node(
    text_layout_style,
    no_layout_children,
    PlainText(self, resolved),
    0,
  )
}

///|
/// 排版和宽度无关：不换行，也不截短。
fn ResolvedText::fixed_lines(self : ResolvedText) -> Bool {
  self.nowrap && self.line_limit() == 0
}

///|
/// 布局测量和预绘制必须使用相同的折行判断。省略号的位置取决于确切宽度，截短过的排版
/// 只能用在原来的宽度上（`can_reuse_at_width` 为假）。
fn Text::fits_width(
  self : Text,
  layout : @text.TextLayout,
  width : Float,
) -> Bool {
  self.layout_width == width ||
  self.resolved.fixed_lines() ||
  layout.can_reuse_at_width(width)
}

///|
fn text_extent(value : Float, rounding : Bool) -> Float {
  if rounding {
    value.ceil()
  } else {
    value
  }
}

///|
fn measure_plain_text(
  text_system : @text.TextSystem,
  text : Text,
  resolved : ResolvedText,
  known_width : Float?,
  known_height : Float?,
  available_width : AvailableSpace,
  rounding : Bool,
) -> (Float, Float) {
  if known_width is Some(w) && known_height is Some(h) {
    return (w, h)
  }
  let width = text_available_width(known_width, available_width)
  let layout = if text.layout is Some(previous) &&
    text.font_count == text_system.font_count() &&
    physical_equal(text.resolved, resolved) &&
    (match width {
      Some(w) => text.fits_width(previous, w)
      // 不限宽时只能复用未自动折行、也没有截断的排版。
      None =>
        resolved.fixed_lines() || previous.can_reuse_at_width(text.layout_width)
    }) {
    previous
  } else {
    layout_text(text_system, text.content, resolved, width)
  }
  // 按逻辑像素取整的窗口仍向上取整，避免宽度被截短多折出一行。
  (
    known_width.unwrap_or(text_extent(layout.width(), rounding)),
    known_height.unwrap_or(text_extent(layout.height(), rounding)),
  )
}

///|
/// 普通文字的最小、最大内容宽度都按不限宽排版。还要检查最终宽度：
/// 行尾空白等可能让重新折行的结果不同，遇到这种情况仍走完整测量。
fn Text::intrinsic_size(
  self : Text,
  system : @text.TextSystem,
  resolved : ResolvedText,
  rounding : Bool,
) -> @layout_geometry.Size[Double]? {
  if self.intrinsic is Some(_) {
    return self.intrinsic
  }
  if resolved.line_limit() > 0 {
    return None
  }
  let layout = layout_text(system, self.content, resolved, None)
  let w = text_extent(layout.width(), rounding)
  let h = text_extent(layout.height(), rounding)
  let constrained = if resolved.nowrap || layout.can_reuse_at_width(w) {
    layout
  } else {
    let constrained = layout_text(system, self.content, resolved, Some(w))
    if text_extent(constrained.width(), rounding) != w ||
      text_extent(constrained.height(), rounding) != h {
      return None
    }
    constrained
  }
  self.layout = Some(constrained)
  self.layout_width = w
  self.font_count = system.font_count()
  self.intrinsic = Some({ width: w.to_double(), height: h.to_double(), })
  self.intrinsic
}

///|
/// 文字的测量结果只取决于内容和文字样式（颜色、对齐不影响尺寸）。
fn text_measure_key(content : String, style : @text.TextStyle) -> String {
  let spacing = match style.letter_spacing {
    None => ""
    Some(value) => value.to_string()
  }
  "\{style.font_size}\u{1}\{style.line_height}\u{1}\{spacing}\u{1}\{style.weight}\u{1}\{style.italic}\u{1}\{style.family}\u{1}\{content}"
}

///|
/// 排版方式也是测量键的一部分：截短、不换行和折行得到的尺寸不同。
fn text_mode_key(resolved : ResolvedText) -> String {
  let limit = resolved.line_limit()
  if limit > 0 {
    let place = match resolved.ellipsis_place() {
      Start => "start"
      Middle => "middle"
      End => "end"
    }
    "\{limit}\u{1}\{place}\u{1}\{resolved.nowrap}\u{1}"
  } else if resolved.nowrap {
    "nowrap\u{1}"
  } else {
    ""
  }
}

///|
/// 测量时文字可用的宽度：已知的宽度优先，其次是确定的可用宽度；最小内容宽度
/// 和最大内容宽度都不设限，文字排成一行（与 GPUI 相同）。于是在 flex 行里，
/// 文字的最小内容宽度就是它的完整宽度，装它的容器不加 `min_w(0.0)`（或
/// `overflow_hidden`、确定的宽度）就不会被压窄折行。截短（省略号）同样只在宽度
/// 已知或确定时生效；不换行的文字不看这个宽度。
fn text_available_width(
  known_width : Float?,
  available_width : AvailableSpace,
) -> Float? {
  match known_width {
    Some(w) => Some(w)
    None =>
      match available_width {
        Definite(w) => Some(w)
        MinContent | MaxContent => None
      }
  }
}

///|
/// 按继承到的样式排版 `content`：要截短时在宽度 `width` 处折行或只排一行，超出的换成
/// 省略号；不换行时排成一行，宽度是内容的宽度，超出的部分留给外层裁剪；否则在 `width`
/// 处折行（`None` 表示不限宽）。
fn layout_text(
  text_system : @text.TextSystem,
  content : String,
  resolved : ResolvedText,
  width : Float?,
  runs? : Array[@text.TextRun],
) -> @text.TextLayout {
  let wrap_width : Float? = if resolved.nowrap { None } else { width }
  let limit = resolved.line_limit()
  if limit > 0 {
    text_system.layout_truncated(
      content,
      resolved.style,
      max_width?=if resolved.ellipsis { width } else { wrap_width },
      max_lines=limit,
      at=resolved.ellipsis_place(),
      runs?,
    )
  } else {
    text_system.layout(content, resolved.style, wrap_width?, runs?)
  }
}

///|
pub impl Element for Text with fn prepaint(self, bounds, window) {
  if window.a11y_on {
    window.a11y_text(self.content, bounds)
  }
  if window.inspecting {
    window.inspect_record(
      Text,
      bounds,
      text=self.content,
      color=self.resolved.color,
    )
    |> ignore
  }
  let text_system = window.text_system()
  // 同一叶子测量时或上一帧已经排过。布局树配对时核对内容和样式，
  // 这里只需再核对最终宽度和可能新增的回退字体。
  let layout = if self.layout is Some(layout) &&
    self.font_count == text_system.font_count() &&
    self.fits_width(layout, bounds.width) {
    layout
  } else {
    let layout = layout_text(
      text_system,
      self.content,
      self.resolved,
      Some(bounds.width),
    )
    self.layout = Some(layout)
    self.font_count = text_system.font_count()
    layout
  }
  self.layout_width = bounds.width
  if self.handle is Some(handle) {
    handle.layout = Some(layout)
  }
}

///|
/// 排版和绘制条件连续两次相同才录制，移动中的文字、计数器等不会每帧复制场景。
/// 图元带有图集位置、变换和裁剪信息，所以这些条件也必须相同才能重放。
priv struct TextPaintCache {
  layout : @text.TextLayout
  window_id : Int32
  bounds : @scene.Bounds
  scale : Float
  round_baseline : Bool
  align : TextAlign
  color : @scene.Rgba
  fill : @scene.Background?
  mask : @scene.ContentMask
  transform : @scene.Transform
  clip : @scene.ContentMask
  opacity : Float
  mut recording : @scene.SceneRecording?
}

///|
pub impl Element for Text with fn paint(self, bounds, window) {
  guard self.layout is Some(layout) else { return }
  let scene = window.scene
  let color = window.inherited_text_color(self.resolved.color)
  let fill = self.resolved.fill_for(color)
  let align = self.resolved.align
  let mask = window.content_mask()
  let mut mark : @scene.SceneMark? = None
  if self.paint_cache is Some(cache) &&
    physical_equal(cache.layout, layout) &&
    cache.window_id == window.id &&
    cache.scale == window.scale &&
    cache.round_baseline == window.round_text_baseline &&
    cache.bounds == bounds &&
    cache.align == align &&
    cache.color == color &&
    cache.fill == fill &&
    cache.mask == mask &&
    cache.opacity == scene.opacity() &&
    cache.transform == scene.transform() &&
    cache.clip == scene.clip() {
    if cache.recording is Some(recording) {
      scene.replay(recording)
      return
    }
    mark = Some(scene.mark())
  } else {
    self.paint_cache = Some({
      layout,
      window_id: window.id,
      bounds,
      scale: window.scale,
      round_baseline: window.round_text_baseline,
      align,
      color,
      fill,
      mask,
      opacity: scene.opacity(),
      transform: scene.transform(),
      clip: scene.clip(),
      recording: None,
    })
  }
  window.paint_text(
    layout,
    bounds.x,
    bounds.y,
    color,
    align~,
    box_width=bounds.width,
    fill?,
  )
  if mark is Some(mark) && self.paint_cache is Some(cache) {
    let recording = scene.record_since(mark)
    // 波浪线是路径，所在的图集页隔几帧不画就可能换成别的内容，每次重画
    if window.atlas.recorded_pages(recording).is_empty() {
      cache.recording = Some(recording)
    }
  }
}

///|
/// 富文本里一个区间对继承来的文字样式的覆盖；`None` 表示沿用（与 GPUI 的
/// `HighlightStyle` 相同）。
#derive(Eq, Debug)
pub(all) struct HighlightStyle {
  color : @scene.Rgba?
  /// 文字后面的圆角底色（行内代码用），左右各多出 2 px
  background : @scene.Rgba?
  weight : Int32?
  italic : Bool?
  family : String?
  underline : Bool?
  strikethrough : Bool?
}

///|
pub fn HighlightStyle::new(
  color? : @scene.Rgba,
  background? : @scene.Rgba,
  weight? : Int32,
  italic? : Bool,
  family? : String,
  underline? : Bool,
  strikethrough? : Bool,
) -> HighlightStyle {
  { color, background, weight, italic, family, underline, strikethrough, }
}

///|
/// 富文本元素（与 GPUI 的 `StyledText`、`InteractiveText` 相同）：一段文字，
/// 其中若干区间按 `HighlightStyle` 覆盖继承来的样式；可以让一些区间响应点击
/// （链接）。宽度受限时自动换行，继承到 `truncate`、`line_clamp` 时超出的截短，截短后
/// 区间仍按原文的偏移对应。
struct StyledText {
  content : String
  /// (起点, 终点, 样式)，UTF-16 偏移，按起点排好、互不重叠
  highlights : Array[(Int32, Int32, HighlightStyle)]
  mut id : String?
  click_ranges : Array[(Int32, Int32)]
  mut on_click : ((Int32, Window, App) -> Unit)?
  /// 鼠标在可点击区间上时，区间里的文字改用这个颜色
  mut hover_color : @scene.Rgba?
  // ---- 本帧 ----
  mut resolved : ResolvedText
  /// 交给文本系统的分段样式和各段颜色，布局阶段按继承到的样式算出
  runs : Array[@text.TextRun]
  colors : Array[@scene.Rgba]
  /// 各段的颜色是不是继承来的：继承的段在绘制时跟着外层状态样式的文字颜色走
  inherited : Array[Bool]
  mut layout : @text.TextLayout?
  mut global_id : String
  /// 可点击区间的命中区域：(区间下标, 命中区域)，一个区间折成几行就有几个
  hitboxes : Array[(Int32, HitboxId)]
  mut handle : TextHandle?
}

///|
pub fn styled_text(content : String) -> StyledText {
  {
    content,
    highlights: [],
    id: None,
    click_ranges: [],
    on_click: None,
    hover_color: None,
    resolved: default_text,
    runs: [],
    colors: [],
    inherited: [],
    layout: None,
    global_id: "",
    hitboxes: [],
    handle: None,
  }
}

///|
/// 区间 [`start`, `end`)（UTF-16 偏移）按 `style` 覆盖样式。区间要按起点从小到
/// 大添加、互不重叠，和前一个区间重叠的部分不生效。
pub fn StyledText::highlight(
  self : StyledText,
  start : Int32,
  end : Int32,
  style : HighlightStyle,
) -> StyledText {
  self.highlights.push((start, end, style))
  self
}

///|
/// 让 `ranges` 里的区间响应点击：左键在第 i 个区间上按下、又在同一区间上
/// 松开时调用 `handler(i)`；鼠标在区间上时光标是手形。`id` 是跨帧稳定的元素
/// 编号（按下和松开可能分属两帧）。
pub fn StyledText::on_click(
  self : StyledText,
  id : String,
  ranges : Array[(Int32, Int32)],
  handler : (Int32, Window, App) -> Unit,
) -> StyledText {
  self.id = Some(id)
  for range in ranges {
    self.click_ranges.push(range)
  }
  self.on_click = Some(handler)
  self
}

///|
/// 鼠标悬停在可点击区间（`on_click`）上时，区间里的文字改用 `color`。只换
/// 整段落在区间里的文字的颜色；和相邻区间样式相同、合并成一段的文字不换。
pub fn StyledText::hover_color(
  self : StyledText,
  color : @scene.Rgba,
) -> StyledText {
  self.hover_color = Some(color)
  self
}

///|
/// 本帧各段文字的颜色：继承颜色的段用绘制时外层的文字颜色（悬停等状态样式
/// 可能改了它）；鼠标悬停在可点击区间上并设了 `hover_color` 时，整段落在这个
/// 区间里的文字换成悬停色。
fn StyledText::paint_colors(
  self : StyledText,
  window : Window,
) -> Array[@scene.Rgba] {
  let base = window.inherited_text_color(self.resolved.color)
  let mut colors = self.colors
  if base != self.resolved.color {
    colors = colors.mapi((i, c) => if self.inherited[i] { base } else { c })
  }
  guard self.hover_color is Some(color) else { return colors }
  let mut hovered = -1
  for entry in self.hitboxes {
    if window.is_hovered(entry.1) {
      hovered = entry.0
      break
    }
  }
  guard hovered >= 0 else { return colors }
  let (start, end) = self.click_ranges[hovered]
  let colors = colors.copy()
  let mut pos = 0
  for i, run in self.runs {
    let run_end = pos + run.len
    if run.len > 0 && pos >= start && run_end <= end {
      colors[i] = color
    }
    pos = run_end
  }
  colors
}

///|
pub impl IntoElement for StyledText with fn into_any(self) {
  AnyElement::new(self)
}

///|
pub extend StyledText with IntoElement::{into_any}

///|
/// 按继承到的样式算出分段样式和颜色：区间之间的空隙用继承的样式。
fn StyledText::resolve_runs(self : StyledText) -> Unit {
  self.runs.clear()
  self.colors.clear()
  self.inherited.clear()
  let base = self.resolved.style
  let length = self.content.length()
  let mut pos = 0
  for highlight in self.highlights {
    let (start, end, h) = highlight
    let start = start.clamp(min=pos, max=length)
    let end = end.clamp(min=start, max=length)
    if start > pos {
      self.runs.push({ len: start - pos, style: base, })
      self.colors.push(self.resolved.color)
      self.inherited.push(true)
    }
    if end > start {
      self.runs.push({
        len: end - start,
        style: {
          ..base,
          family: h.family.unwrap_or(base.family),
          weight: h.weight.unwrap_or(base.weight),
          italic: h.italic.unwrap_or(base.italic),
          underline: h.underline.unwrap_or(base.underline),
          strikethrough: h.strikethrough.unwrap_or(base.strikethrough),
        },
      })
      self.colors.push(h.color.unwrap_or(self.resolved.color))
      self.inherited.push(h.color is None)
    }
    pos = end
  }
}

///|
pub impl Element for StyledText with fn request_layout(self, window) {
  self.resolved = window.text_style()
  self.resolve_runs()
  let text_system = window.text_system()
  let content = self.content
  let style = self.resolved.style
  let runs = self.runs
  let key = StringBuilder()
  key.write_string(text_mode_key(self.resolved))
  key.write_string(text_measure_key(content, style))
  for run in runs {
    let s = run.style
    key.write_string(
      "\u{2}\{run.len}\u{1}\{s.weight}\u{1}\{s.italic}\u{1}\{s.family}",
    )
  }
  let resolved = self.resolved
  let rounding = window.layout_state.rounding
  window.request_measured_layout(
    Style::new(),
    (known_width, known_height, available_width, _) => {
      let layout = layout_text(
        text_system,
        content,
        resolved,
        text_available_width(known_width, available_width),
        runs~,
      )
      (
        known_width.unwrap_or(text_extent(layout.width(), rounding)),
        known_height.unwrap_or(text_extent(layout.height(), rounding)),
      )
    },
    key=key.to_string(),
  )
}

///|
pub impl Element for StyledText with fn prepaint(self, bounds, window) {
  if window.a11y_on {
    window.a11y_text(self.content, bounds)
  }
  if window.inspecting {
    window.inspect_record(
      Text,
      bounds,
      id?=self.id,
      text=self.content,
      color=self.resolved.color,
      clickable=self.on_click is Some(_),
    )
    |> ignore
  }
  window.with_element_id(self.id, () => {
    self.global_id = window.global_element_id()
    let text_system = window.text_system()
    let layout = layout_text(
      text_system,
      self.content,
      self.resolved,
      Some(bounds.width),
      runs=self.runs,
    )
    self.layout = Some(layout)
    if self.handle is Some(handle) {
      handle.layout = Some(layout)
    }
    self.hitboxes.clear()
    guard self.on_click is Some(_) else { return }
    for i, range in self.click_ranges {
      for rect in layout.range_bounds(range.0, range.1) {
        let hitbox = window.insert_hitbox(
          @scene.Bounds::new(
            bounds.x + rect.x + self.line_shift(layout, rect, bounds.width),
            bounds.y + rect.y,
            rect.width,
            rect.height,
          ),
          cursor=Pointer,
        )
        if !window.inert {
          window.hitboxes[window.hitboxes.length() - 1].clickable = true
        }
        self.hitboxes.push((i, hitbox))
      }
    }
  })
}

///|
/// 文字区间的矩形 `rect`（相对文本块）所在那一行因对齐要向右挪多远。
fn StyledText::line_shift(
  self : StyledText,
  layout : @text.TextLayout,
  rect : @scene.Bounds,
  box_width : Float,
) -> Float {
  let line = layout.line_at(rect.y + layout.line_height() / 2.0)
  layout.align_offset(line, box_width, self.resolved.align)
}

///|
pub impl Element for StyledText with fn paint(self, bounds, window) {
  guard self.layout is Some(layout) else { return }
  // 底色只盖住字的高度，不盖满整个行高
  let style = self.resolved.style
  let inset = ((style.line_height - style.font_size * 1.3) / 2.0).max(0.0)
  for highlight in self.highlights {
    let (start, end, h) = highlight
    guard h.background is Some(background) else { continue }
    for rect in layout.range_bounds(start, end) {
      window.paint_quad(
        @scene.Bounds::new(
          bounds.x + rect.x + self.line_shift(layout, rect, bounds.width) - 2.0,
          bounds.y + rect.y + inset,
          rect.width + 4.0,
          rect.height - inset * 2.0,
        ),
        background~,
        corner_radii=@scene.Corners::all(4.0),
      )
    }
  }
  let color = window.inherited_text_color(self.resolved.color)
  window.paint_text(
    layout,
    bounds.x,
    bounds.y,
    color,
    run_colors=self.paint_colors(window),
    align=self.resolved.align,
    box_width=bounds.width,
    fill?=self.resolved.fill_for(color),
  )
  guard self.on_click is Some(handler) && !self.hitboxes.is_empty() else {
    return
  }
  let global_id = self.global_id
  let hitboxes = self.hitboxes.copy()
  let hovered_range = (window : Window) => {
    let mut found = -1
    for entry in hitboxes {
      if window.is_hovered(entry.1) {
        found = entry.0
        break
      }
    }
    found
  }
  let view = window.painting_view
  window.on_mouse_event((event, phase, window, app) => {
    guard phase is Bubble else { return }
    match event {
      Down(e) if e.button is Left => {
        let i = hovered_range(window)
        if i >= 0 {
          window.press("\{global_id}#\{i}", view)
        }
      }
      Up(e) if e.button is Left => {
        let i = hovered_range(window)
        if i >= 0 && window.is_pressed("\{global_id}#\{i}") {
          handler(i, window, app)
        }
      }
      _ => ()
    }
  })
}
