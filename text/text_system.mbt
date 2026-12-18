///|
/// 文本样式。尺寸单位是逻辑像素。
#derive(Eq, Hash, Debug)
pub(all) struct TextStyle {
  font_size : Float
  line_height : Float
  /// 字距（逻辑像素）。不指定时使用系统字体的字距，指定 0 时关闭自动字距。
  /// 左对齐的横排行首留半个显式字距，光标和选区仍按完整的前进宽度计算。
  letter_spacing : Float?
  /// 字体族名；空字符串表示系统默认字体，`monospace` 表示等宽字体。
  family : String
  /// 字重，400 为常规，700 为粗体。
  weight : Int32
  /// 斜体。
  italic : Bool
  /// 下划线，位置和粗细取自字体（`post` 表）。
  underline : Bool
  /// 删除线，位置和粗细取自字体（`OS/2` 表）。
  strikethrough : Bool
}

///|
/// 等宽字体的族名（macOS 上是 SF Mono，Windows 上是 Consolas，Linux 和移动端
/// 上是系统的等宽字体），用作 `TextStyle` 的 `family`。
pub let monospace : String = "monospace"

///|
/// `line_height` 省略时取字号的 1.4 倍。
pub fn TextStyle::new(
  font_size~ : Float = 14.0,
  line_height? : Float,
  letter_spacing? : Float,
  family~ : String = "",
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  underline~ : Bool = false,
  strikethrough~ : Bool = false,
) -> TextStyle {
  {
    font_size,
    line_height: line_height.unwrap_or(font_size * 1.4),
    letter_spacing,
    family,
    weight,
    italic,
    underline,
    strikethrough,
  }
}

///|
/// 一段文字里的一部分及其样式（富文本）：从上一段的末尾开始，长 `len`
/// （UTF-16）。`style` 里的字距、字体族、字重、斜体、下划线和删除线生效，字号和
/// 行高取整段文字的样式。
#derive(Eq, Hash, Debug)
pub(all) struct TextRun {
  len : Int32
  style : TextStyle
}

///|
/// 塑形缓存的键：塑形结果与折行宽度无关，改宽度时只需重新折行。
#derive(Eq, Hash)
priv struct ShapeKey {
  text : String
  style : TextStyle
  runs : Array[TextRun]
}

///|
/// 排版缓存的键。没有换行宽度时 `wrap_width` 为 -1。
#derive(Eq, Hash)
priv struct LayoutKey {
  text : String
  style : TextStyle
  runs : Array[TextRun]
  wrap_width : Float
  auto_line_height : Bool
}

///|
priv struct LaidLine {
  /// 行顶相对文本块顶部的距离（逻辑像素）。
  top : Float
  height : Float
  /// 保留字体度量，使用同一份排版的窗口可以采用不同的基线取整方式。
  ascent : Float
  glyph_height : Float
  /// 绘制时字形 x 要减去的量：从左到右的行贴左边缘，从右到左的行贴右边缘
  /// （有折行宽度时取折行宽度，即容器宽度；否则取最宽一行）。
  mut x : Float
  /// 左对齐时的字形起点修正，不改变行宽或光标位置。
  first_letter_inset : Float
  /// 所在段落从右到左（段落方向由第一个强方向字符决定）。
  rtl : Bool
  /// 本行的可见宽度（行尾空格不算），对齐用。
  width : Float
  /// 本行所在段落在整段文本中的起点（UTF-16 偏移）。
  offset : Int32
  /// 本行第一个字符的偏移（UTF-16，相对整段文本）。
  start : Int32
  /// 按显示顺序（从左到右）排列的字形；`start` / `end` 相对段落。从右到左的
  /// 字形（bidi level 为奇数）逻辑起点在右边。
  glyphs : ArrayView[@cosmic.LayoutGlyph]
  /// 下划线、删除线覆盖的字形区段（下标指向 `glyphs`）。
  decorations : Array[@cosmic.DecorationSpan]
}

///|
/// 排好版的一段文本，可多次绘制。坐标和尺寸都是逻辑像素。
struct TextLayout {
  lines : Array[LaidLine]
  width : Float
  height : Float
  line_height : Float
  auto_line_height : Bool
  /// 折行宽度不小于它时，这份排版不变（每段文字都是从左到右的一行、放得下），
  /// 可以直接复用；无法保证相同的字形顺序和折行时为无穷大。
  fit_width : Float
}

///|
/// 一段文本的塑形结果，以及按宽度排过的、能复用到更宽折行宽度的那份排版。
priv struct ShapedText {
  buffer : @cosmic.Buffer
  mut fit : TextLayout?
}

///|
/// 所有行中最宽的一行的宽度。
pub fn TextLayout::width(self : TextLayout) -> Float {
  self.width
}

///|
/// 只改变折行宽度时，能否保证文字位置和分行结果都不变。
pub fn TextLayout::can_reuse_at_width(self : TextLayout, width : Float) -> Bool {
  self.fit_width < @float.infinity && width >= self.fit_width
}

///|
/// 所有视觉行的高度之和。
pub fn TextLayout::height(self : TextLayout) -> Float {
  self.height
}

///|
/// 视觉行数（自动换行后的行数）。
pub fn TextLayout::line_count(self : TextLayout) -> Int32 {
  self.lines.length()
}

///|
/// 文字的水平对齐方式：每一行在容器宽度里靠左、居中或靠右。
#derive(Eq, Debug)
pub(all) enum TextAlign {
  Left
  Center
  Right
}

///|
/// 宽 `line_width` 的一行在宽 `box_width` 的容器里按 `align` 摆放时，要向右挪多远
/// （逻辑像素）。与 GPUI 相同，行比容器宽时不钳到 0：居中的行两边各溢出一半，
/// 靠右的行露出末尾，由外层的裁剪区域截掉。
pub fn line_align_offset(
  line_width : Float,
  box_width : Float,
  align : TextAlign,
) -> Float {
  let free = box_width - line_width
  match align {
    Left => 0.0
    Center => free / 2.0
    Right => free
  }
}

///|
/// 第 `line` 行在宽 `box_width` 的容器里按 `align` 摆放时要向右挪多远（逻辑
/// 像素）；越界的行不挪。
pub fn TextLayout::align_offset(
  self : TextLayout,
  line : Int32,
  box_width : Float,
  align : TextAlign,
) -> Float {
  if line >= 0 && line < self.lines.length() {
    line_align_offset(self.lines[line].width, box_width, align)
  } else {
    0.0
  }
}

///|
/// 纵坐标 `y`（相对文本块顶部，逻辑像素）落在第几行；超出范围的取第一行或
/// 最后一行。
pub fn TextLayout::line_at(self : TextLayout, y : Float) -> Int32 {
  let last = self.lines.length() - 1
  if last <= 0 {
    return 0
  }
  if !self.auto_line_height {
    return (y / self.line_height).floor().to_int().clamp(min=0, max=last)
  }
  // 找到行顶不超过 y 的最后一行，边界上的点属于下一行。
  let mut lo = 0
  let mut hi = last
  while lo < hi {
    let mid = lo + (hi - lo + 1) / 2
    if self.lines[mid].top <= y {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  lo
}

///|
/// 样式指定的行高。开启 `auto_line_height` 时为最小行高。
pub fn TextLayout::line_height(self : TextLayout) -> Float {
  self.line_height
}

///|
/// 第 `line` 个视觉行的 (行顶, 实际高度)，从 0 开始。越过末行返回 (总高, 0)。
pub fn TextLayout::line_metrics(
  self : TextLayout,
  line : Int32,
) -> (Float, Float) {
  if line < 0 {
    (0.0, 0.0)
  } else if line >= self.lines.length() {
    (self.height, 0.0)
  } else {
    let row = self.lines[line]
    (row.top, row.height)
  }
}

///|
fn LaidLine::baseline(self : LaidLine, round_baseline : Bool) -> Float {
  if round_baseline {
    let leading = self.height - self.glyph_height.round()
    self.top + (self.ascent + leading * 0.5).round()
  } else {
    self.top + (self.height - self.glyph_height) * 0.5 + self.ascent
  }
}

///|
/// 首行字母基线距文本块顶部的逻辑像素数。首行没有字形时返回 `None`。
/// `round_baseline` 与 `TextSystem::paint` 的行内取整方式一致。
pub fn TextLayout::first_baseline(
  self : TextLayout,
  round_baseline~ : Bool = false,
) -> Float? {
  match self.lines.get(0) {
    Some(line) if !line.glyphs.is_empty() => Some(line.baseline(round_baseline))
    _ => None
  }
}

///|
/// 第 `line` 行的可见宽度（行尾空格不算）；越界为 0。
pub fn TextLayout::line_width(self : TextLayout, line : Int32) -> Float {
  if line >= 0 && line < self.lines.length() {
    self.lines[line].width
  } else {
    0.0
  }
}

///|
/// 文本偏移 `index`（UTF-16）处的光标位置：(x, 所在行的行顶 y)，相对文本块左上角。
/// 落在换行处的偏移算到下一行行首。从右到左的文字里，字符的起点在字形右边。
pub fn TextLayout::position_for_index(
  self : TextLayout,
  index : Int32,
) -> (Float, Float) {
  guard !self.lines.is_empty() else { return (0.0, 0.0) }
  let mut line = self.lines[0]
  for l in self.lines {
    if l.start <= index {
      line = l
    }
  }
  (line_x_for_index(line, index), line.top)
}

///|
fn line_x_for_index(line : LaidLine, index : Int32) -> Float {
  guard !line.glyphs.is_empty() else { return 0.0 }
  // 偏移正好在某个字形末尾时光标贴着该字形的逻辑终点
  let mut after : Float? = None
  let mut left = line.glyphs[0].x
  let mut right = left
  for g in line.glyphs {
    let start = line.offset + g.start
    let end = line.offset + g.end
    let rtl = g.level % 2 == 1
    if index >= start && index < end {
      // 一个字形对应多个字符（连字等）时按比例分
      let along = g.w *
        Float::from_int(index - start) /
        Float::from_int(end - start)
      return (if rtl { g.x + g.w - along } else { g.x + along }) - line.x
    }
    if index == end {
      after = Some(if rtl { g.x } else { g.x + g.w })
    }
    left = left.min(g.x)
    right = right.max(g.x + g.w)
  }
  if after is Some(x) {
    return x - line.x
  }
  // 不在本行任何字形上（折行处被吞掉的空格等）：取行的逻辑起点或终点
  let at_start = index <= line.start
  (if at_start != line.rtl { left } else { right }) - line.x
}

///|
/// 离 (`x`, `y`)（相对文本块左上角）最近的光标位置，返回文本偏移（UTF-16）。
/// 取水平方向最近的字形：点在它的逻辑前半部分时光标落在字形前，后半部分时
/// 落在字形后（从右到左的字形，前半部分在右边）。
pub fn TextLayout::index_for_position(
  self : TextLayout,
  x : Float,
  y : Float,
) -> Int32 {
  guard !self.lines.is_empty() else { return 0 }
  let line = self.lines[self.line_at(y)]
  guard !line.glyphs.is_empty() else { return line.start }
  let mut best = line.glyphs[0]
  let mut best_distance = @float.infinity
  for g in line.glyphs {
    let left = g.x - line.x
    let distance = if x < left {
      left - x
    } else if x > left + g.w {
      x - left - g.w
    } else {
      0.0
    }
    if distance < best_distance {
      best = g
      best_distance = distance
    }
  }
  let left_half = x < best.x - line.x + best.w / 2.0
  let rtl = best.level % 2 == 1
  line.offset + (if left_half != rtl { best.start } else { best.end })
}

///|
/// 文本区间 [`start`, `end`)（UTF-16 偏移）在每一行上占的矩形，相对文本块
/// 左上角，高度是行高。一行里取落在区间内的字形从最左到最右的范围；区间在
/// 某行没有字形时不出矩形。
pub fn TextLayout::range_bounds(
  self : TextLayout,
  start : Int32,
  end : Int32,
) -> Array[@scene.Bounds] {
  let out = []
  for line in self.lines {
    let mut left = @float.infinity
    let mut right = -@float.infinity
    for g in line.glyphs {
      if line.offset + g.start < end && line.offset + g.end > start {
        left = left.min(g.x)
        right = right.max(g.x + g.w)
      }
    }
    if right > left {
      out.push(
        @scene.Bounds::new(left - line.x, line.top, right - left, line.height),
      )
    }
  }
  out
}

///|
/// 字形在图集里的位置，以及相对绘制原点的偏移（设备像素）。`color` 为真时
/// 图块在图集的彩色页（emoji 等彩色字形），绘制时不着色。
priv struct GlyphTile {
  tile : @scene.AtlasTile
  left : Int32
  top : Int32
  color : Bool
}

///|
/// 常用字形先按字形编号和水平子像素位置查表。槽冲突时仍比较完整的键，
/// 未命中再查图集索引，不重复光栅化。
priv struct GlyphSlot {
  mut key : @cosmic.CacheKey
  mut value : GlyphTile?
}

///|
priv struct GlyphCache {
  /// `None` 表示该字形没有可绘制的像素（空格等）。
  glyphs : @hashmap.HashMap[@cosmic.CacheKey, GlyphTile?]
  recent_glyphs : FixedArray[GlyphSlot?]
}

///|
priv extenum @scene.AtlasCache += {
  Glyphs(GlyphCache)
}

///|
fn new_glyph_cache() -> @scene.AtlasCache {
  Glyphs({
    glyphs: @hashmap.HashMap([]),
    recent_glyphs: FixedArray::make(512, None),
  })
}

///|
/// 文本系统：字体管理、塑形和折行（各自带缓存）、把字形光栅化进图集并生成精灵。
///
/// 塑形和排版缓存按帧轮换，见 `FrameCache`。
struct TextSystem {
  mut font_system : @cosmic.FontSystem
  /// 系统默认字体族；没加载到系统字体时用通用无衬线族。
  mut default_family : @cosmic.Family
  /// 等宽字体通常由排版器按固定字宽标记选择，系统未标记时可以指定族名。
  mut mono_family : @cosmic.Family
  scaler : @cosmic.GlyphRasterizer
  /// 字体编号只在本系统内有效，图块坐标只在各自的图集内有效。
  glyph_owner : Ref[Unit]
  shapes : FrameCache[ShapeKey, ShapedText]
  layouts : FrameCache[LayoutKey, TextLayout]
  /// 本帧 `layout` 用到的排版键，按调用顺序（有重复）；`finish_frame` 时清空
  usage : Array[LayoutKey]
  /// 还没加载的回退字体，文本里第一次出现它覆盖的字符时才加载（见
  /// `load_system_fonts`）
  pending_fonts : Array[PendingFont]
  mut pending_mac_mono : Bool
  mut pending_mac_cjk : Bool
  /// 默认字体的 `trak` 字距表，见 `tracking.mbt`
  mut tracking : Tracking?
  /// 相邻普通文本常用同一组字体属性和字距。富文本的段号只在该段内有效。
  mut last_attrs : (TextStyle, @cosmic.Attrs)?
  /// 斜体字体：第一次排斜体文字时才加载
  pending_italic : Array[FontSource]
  /// 已加载的字体里有没有某个字符的字形，按需查过的记在这里；加载新字体时
  /// 清空
  coverage : @hashmap.HashMap[Int32, Bool]
  /// 已经加载的字体文件，同一个文件不重复加载
  loaded_files : @hashmap.HashMap[String, Bool]
  /// 调用 `load_system_fonts` 后启用 Linux 和移动端的系统回退，记录查过的码点或字符段。
  mut fallback_probed : @hashmap.HashMap[Int32, Bool]?
  /// iOS 上需要由 CoreText 光栅化的字体（`hvgl` 轮廓或 `sbix` 位图）。
  coretext_fonts : @hashmap.HashMap[Int32, Bool]
}

///|
pub fn TextSystem::new() -> TextSystem {
  {
    font_system: @cosmic.FontSystem::new().set_fallback_profile(
      host_fallback_profile(),
    ),
    default_family: SansSerif,
    mono_family: Monospace,
    scaler: @cosmic.GlyphRasterizer::new(),
    glyph_owner: Ref(()),
    shapes: FrameCache::new(),
    layouts: FrameCache::new(),
    usage: [],
    pending_fonts: [],
    pending_mac_mono: false,
    pending_mac_cjk: false,
    tracking: None,
    last_attrs: None,
    pending_italic: [],
    coverage: @hashmap.HashMap([]),
    loaded_files: @hashmap.HashMap([]),
    fallback_probed: None,
    coretext_fonts: @hashmap.HashMap([]),
  }
}

///|
/// 加载一份字体文件（TTF / OTF / TTC）。
pub fn TextSystem::load_font(self : TextSystem, data : Bytes) -> Unit {
  // 加载字体会把回退配置重置成 moon_cosmic 的默认值（原生目标上恒为 macOS），
  // 按当前系统重新设置，回退才会找本系统的字体族
  self.font_system = self.font_system
    .load_font_data(data)
    .set_fallback_profile(host_fallback_profile())
  self.coverage.clear()
  self.last_attrs = None
}

///|
/// 把没有指定字体族的文字（以及 `monospace`）都改用字体族 `family`。测试里只加载
/// 一份测试字体时用它，排版结果不受本机系统字体影响。
pub fn TextSystem::set_default_family(
  self : TextSystem,
  family : String,
) -> Unit {
  self.default_family = Name(family)
  self.mono_family = Name(family)
  self.last_attrs = None
}

///|
/// 已加载的字体里有没有 `code` 的字形。
fn TextSystem::has_glyph(self : TextSystem, code : Int32) -> Bool {
  if self.coverage.get(code) is Some(found) {
    return found
  }
  let found = self.font_system
    .fonts()
    .iter()
    .any(font => {
      font
      .charmap_proxy()
      .materialize(font.font())
      .map(code.reinterpret_as_uint()) !=
      0
    })
  self.coverage.set(code, found)
  found
}

///|
/// 已加载的字体数（TTC 中的每个字体各算一个）。
pub fn TextSystem::font_count(self : TextSystem) -> Int32 {
  self.font_system.fonts().length()
}

///|
/// 塑形属性。光学字号取字号（macOS 上逻辑像素就是 pt），带 `opsz` 轴的字体
/// （SF）按它选字形；默认字体带 `trak` 表时按字号加字距。两者都是 CoreText
/// 的默认行为，缺了的话小字号会明显偏紧（12 px 时窄约 13%）。`metadata` 会
/// 原样带到字形上，绘制富文本时按它取颜色。
fn TextSystem::attrs(
  self : TextSystem,
  style : TextStyle,
  metadata~ : Int32 = 0,
) -> @cosmic.Attrs {
  if metadata == 0 &&
    self.last_attrs is Some((previous, attrs)) &&
    (physical_equal(previous, style) || previous == style) {
    return attrs
  }
  let family : @cosmic.Family = if style.family.is_empty() {
    self.default_family
  } else if style.family == monospace {
    self.mono_family
  } else {
    Name(style.family)
  }
  let attrs = @cosmic.Attrs::with_metadata(metadata)
    .family(family)
    .weight(@cosmic.Weight::new(style.weight))
    .optical_size(style.font_size)
  // moon_skrifa 0.2.0 的 TrueType 解释器在字形间共享可变状态。Windows 的
  // 微软雅黑会因此随绘制顺序改变轮廓。关闭指令微调，保留子像素定位。
  let attrs = if @host.WINDOWS {
    attrs.cache_key_flags(@cosmic.CACHE_KEY_FLAG_DISABLE_HINTING)
  } else {
    attrs
  }
  let attrs = if style.italic { attrs.style(Italic) } else { attrs }
  let attrs = if style.underline { attrs.underline(Single) } else { attrs }
  let attrs = if style.strikethrough { attrs.strikethrough() } else { attrs }
  let attrs = match (style.letter_spacing, self.tracking) {
    (Some(px), _) if style.font_size > 0.0 =>
      attrs.letter_spacing(px / style.font_size)
    (None, Some(tracking)) if style.family.is_empty() =>
      attrs.letter_spacing(
        Float::from_double(tracking.em_at(style.font_size.to_double())),
      )
    _ => attrs
  }
  if metadata == 0 {
    self.last_attrs = Some((style, attrs))
  }
  attrs
}

///|
/// 排版 `text`。给出 `wrap_width` 时自动换行：断点取自 UAX #14（拉丁文字在
/// 词间断开，汉字之间可以断开，避头尾由断行算法处理），一个词比整行还宽时
/// 在字形之间断开；行尾空格不计入宽度。混排方向按 UAX #9 逐行重排。
///
/// `runs` 非空时是富文本：各部分按自己的样式塑形，字形带上所在部分的序号
/// （从 1 开始），`paint` 按序号取颜色；没覆盖到的末尾用 `style`。
///
/// `auto_line_height=true` 时各行独立取字体上伸与下伸之和，四舍五入到逻辑像素，
/// 不低于样式行高。空行仍使用样式行高。
///
/// 同一帧或上一帧排过的相同文本直接复用；只有宽度变了时复用塑形结果，只重新折行。
pub fn TextSystem::layout(
  self : TextSystem,
  text : String,
  style : TextStyle,
  wrap_width? : Float,
  runs~ : Array[TextRun] = [],
  auto_line_height~ : Bool = false,
) -> TextLayout {
  let key = {
    text,
    style,
    runs,
    wrap_width: wrap_width.unwrap_or(-1.0),
    auto_line_height,
  }
  self.usage.push(key)
  self.layouts.get_or_insert(key, () => {
    let shaped = self.shapes.get_or_insert({ text, style, runs, }, () => {
      buffer: self.shape(text, style, runs),
      fit: None,
    })
    // 宽度变了，但这段文本在原来的宽度下就是不折行的单行、新宽度也放得下：
    // 折行结果不会变，不必重新排版
    match (wrap_width, shaped.fit) {
      (Some(w), Some(fit)) if fit.auto_line_height == auto_line_height &&
        fit.can_reuse_at_width(w) => fit
      _ => {
        let laid = self.lay_out(shaped.buffer, key, wrap_width)
        if laid.fit_width < @float.infinity {
          shaped.fit = Some(laid)
        }
        laid
      }
    }
  })
}

///|
/// 单行排版（与 GPUI 的 `truncate` 相同）：只排第一行、不折行，宽度超过
/// `max_width` 时截短并在末尾加 `ellipsis`；原文不止一行时总是带省略号。截断
/// 点按字形簇的逻辑顺序累加前进宽度求出，从右到左的文字同样适用；截断处的
/// 空白去掉。不给 `max_width` 时不截短。`runs` 同 `layout`，截掉的部分一起去掉，
/// 省略号用 `style`。
pub fn TextSystem::layout_truncated(
  self : TextSystem,
  text : String,
  style : TextStyle,
  max_width? : Float,
  ellipsis~ : String = "…",
  runs~ : Array[TextRun] = [],
) -> TextLayout {
  let mut line_end = 0
  while line_end < text.length() &&
        text[line_end] != '\n' &&
        text[line_end] != '\r' {
    line_end += 1
  }
  let more = line_end < text.length()
  let first = if more {
    text.clamped_view(end=line_end).to_owned()
  } else {
    text
  }
  let full = self.layout(first, style, runs=clip_runs(runs, line_end))
  guard max_width is Some(max_width) else {
    return if more {
      self.layout(first + ellipsis, style, runs=clip_runs(runs, line_end))
    } else {
      full
    }
  }
  if !more && full.width <= max_width {
    return full
  }
  let available = max_width - self.layout(ellipsis, style).width
  // 字形按簇的逻辑起点排好；同一簇的几个字形（组合符号、连字）宽度合在一起
  let glyphs : Array[(Int32, Int32, Float)] = []
  for line in full.lines {
    for g in line.glyphs {
      glyphs.push((g.start, g.end, g.w))
    }
  }
  glyphs.sort_by((a, b) => a.0.compare(b.0))
  let mut used : Float = 0.0
  let mut cut = 0
  let mut i = 0
  while i < glyphs.length() {
    let start = glyphs[i].0
    let mut end = start
    let mut width : Float = 0.0
    let mut j = i
    while j < glyphs.length() && glyphs[j].0 == start {
      end = end.max(glyphs[j].1)
      width += glyphs[j].2
      j += 1
    }
    if used + width > available {
      break
    }
    used += width
    cut = end
    i = j
  }
  while cut > 0 && is_blank_unit(first, cut - 1) {
    cut -= 1
  }
  self.layout(
    first.clamped_view(end=cut).to_owned() + ellipsis,
    style,
    runs=clip_runs(runs, cut),
  )
}

///|
/// `runs` 只留下覆盖前 `length` 个 UTF-16 单位的部分。
fn clip_runs(runs : Array[TextRun], length : Int32) -> Array[TextRun] {
  let out = []
  let mut pos = 0
  for run in runs {
    if pos >= length {
      break
    }
    let len = run.len.min(length - pos)
    out.push({ ..run, len, })
    pos += len
  }
  out
}

///|
/// 用 moon_cosmic 塑形（不限宽）。返回的 Buffer 换宽度重新折行时复用塑形结果。
fn TextSystem::shape(
  self : TextSystem,
  text : String,
  style : TextStyle,
  runs : Array[TextRun],
) -> @cosmic.Buffer {
  if self.pending_mac_mono &&
    (
      style.family == monospace ||
      style.family == ".SF NS Mono" ||
      runs
      .iter()
      .any(r => r.style.family == monospace || r.style.family == ".SF NS Mono")
    ) {
    self.pending_mac_mono = false
    self.load_font_file(mac_mono_font) |> ignore
  }
  if self.pending_mac_cjk &&
    (
      style.family.has_prefix("PingFang") ||
      runs.iter().any(r => r.style.family.has_prefix("PingFang"))
    ) {
    self.load_mac_cjk()
  }
  self.load_pending_fonts(text)
  if !self.pending_italic.is_empty() &&
    (style.italic || runs.iter().any(run => run.style.italic)) {
    for source in self.pending_italic {
      self.load_source(source) |> ignore
    }
    self.pending_italic.clear()
  }
  let buffer = @cosmic.Buffer::new(
    @cosmic.Metrics::new(style.font_size, style.line_height),
  ).set_wrap(WordOrGlyph)
  let buffer = if runs.is_empty() {
    buffer.set_text(text, @cosmic.AttrsList::new(self.attrs(style)), Advanced)
  } else {
    // 多段落的富文本要用 `set_rich_text`：`set_text` 把同一份分段样式套在
    // 每个段落上
    let spans = []
    let mut start = 0
    for i, run in runs {
      let end = (start + run.len).min(text.length())
      let run_style = {
        ..run.style,
        font_size: style.font_size,
        line_height: style.line_height,
      }
      spans.push(
        (
          text.clamped_view(start~, end~).to_owned(),
          self.attrs(run_style, metadata=i + 1),
        ),
      )
      start = end
    }
    if start < text.length() {
      spans.push((text.clamped_view(start~).to_owned(), self.attrs(style)))
    }
    buffer.set_rich_text(spans, self.attrs(style), Advanced, None)
  }
  // 只塑形：折行排版在 `lay_out` 里按宽度做，这里不必先排一遍无宽度的版
  buffer.shape_all_with_font_system(self.font_system)
}

///|
/// 加载 `text` 用得到、还没加载的回退字体：字符在它的范围里，而且已加载的字体
/// 都没有这个字形（`force` 的字体不看这一条）；U+FE0F 要求前一个字符按 emoji
/// 显示，见到它就加载 emoji 字体。其他按需查询的字体见 `load_fallback_fonts`。
fn TextSystem::load_pending_fonts(self : TextSystem, text : String) -> Unit {
  if !self.pending_mac_cjk &&
    self.pending_fonts.is_empty() &&
    self.fallback_probed is None {
    return
  }
  // 系统延迟加载的字体均不覆盖 ASCII，避免按候选字体反复遍历普通标签。
  let mut start = 0
  while start < text.length() && text.code_unit_at(start) < 0x80 {
    start += 1
  }
  if start == text.length() {
    return
  }
  // 在彩色表情字体之前查找苹方，以保留普通符号的单色字形。
  if self.pending_mac_cjk &&
    text[start:]
    .iter()
    .any(c => {
      let code = c.to_int()
      needs_fallback_font(code) &&
      !is_color_emoji(code) &&
      !is_hebrew(code) &&
      !is_arabic(code) &&
      !self.has_glyph(code)
    }) {
    self.load_mac_cjk()
  }
  let mut i = 0
  while i < self.pending_fonts.length() {
    let font = self.pending_fonts[i]
    let needed = text[start:]
      .iter()
      .any(c => {
        let code = c.to_int()
        (font.covers)(code) &&
        (font.force || code == 0xFE0F || !self.has_glyph(code))
      })
    if needed {
      self.pending_fonts.remove(i) |> ignore
      self.load_source(font.source) |> ignore
    } else {
      i += 1
    }
  }
  if self.fallback_probed is Some(probed) {
    self.load_fallback_fonts(text, start, probed)
  }
}

///|
/// 字体是不是带 `sbix` 表的位图字体（Apple Color Emoji）。
fn TextSystem::is_sbix_font(self : TextSystem, font_id : Int32) -> Bool {
  match self.font_system.get_font_entry(font_id) {
    Some(entry) => entry.font().table_offset(0x73626978U) != 0U
    None => false
  }
}

///|
fn is_blank_unit(text : String, index : Int32) -> Bool {
  guard index >= 0 && index < text.length() else { return false }
  match text.code_unit_at(index) {
    // 空格、制表符、不换行空格、全角空格
    0x20 | 0x09 | 0xA0 | 0x3000 => true
    _ => false
  }
}

///|
/// 跳过 `text` 在 `i` 处的一个换行符（`\r\n`、`\r` 或 `\n`）。
fn skip_line_ending(text : String, i : Int32) -> Int32 {
  if i < text.length() && text[i] == '\r' {
    if i + 1 < text.length() && text[i + 1] == '\n' {
      i + 2
    } else {
      i + 1
    }
  } else if i < text.length() && text[i] == '\n' {
    i + 1
  } else {
    i
  }
}

///|
/// 直接使用折行结果里的字体度量。每段的字形偏移都从 0 开始，段间跳过原文的换行符。
fn TextSystem::lay_out(
  self : TextSystem,
  shaped : @cosmic.Buffer,
  key : LayoutKey,
  wrap_width : Float?,
) -> TextLayout {
  let text = key.text
  let line_height = key.style.line_height
  // 不限宽时排版引擎按塑形顺序放字形，给出宽度时则按双向级别重排。
  // 纯左到右、字形前进量非负的短行，宽度足够时两条路径的结果相同。
  let mut single = true
  let buffer = shaped
    .set_size(wrap_width, None)
    .layout_all_with_font_system(self.font_system)
  let lines : Array[LaidLine] = Array(capacity=buffer.lines.length())
  let mut natural : Float = 0.0
  let mut width : Float = 0.0
  let mut height : Float = 0.0
  let mut offset = 0
  let mut has_rtl = false
  for paragraph in buffer.lines {
    let rtl = paragraph.shape_opt().unwrap().rtl
    let rows = paragraph.layout_opt().unwrap()
    let content = paragraph.text()
    if rtl || rows.length() > 1 {
      single = false
    }
    has_rtl = has_rtl || rtl
    for row in rows {
      let glyphs = row.glyphs
      if glyphs.length() > 512 {
        single = false
      }
      let mut start = if glyphs.is_empty() { 0 } else { content.length() }
      let mut left = @float.infinity
      let mut right = -@float.infinity
      let mut visible_left = @float.infinity
      let mut visible_right = -@float.infinity
      for g in glyphs {
        if g.level != 0 || g.w < 0.0 {
          single = false
        }
        start = start.min(g.start)
        left = left.min(g.x)
        right = right.max(g.x + g.w)
        if !is_blank_unit(content, g.start) {
          visible_left = visible_left.min(g.x)
          visible_right = visible_right.max(g.x + g.w)
        }
      }
      let line_width : Float = if visible_right < visible_left {
        0.0
      } else if rtl {
        right - visible_left
      } else {
        visible_right - left
      }
      width = width.max(line_width)
      natural = natural.max(right)
      let x : Float = if glyphs.is_empty() {
        0.0
      } else if rtl {
        right
      } else {
        left
      }
      // 显式字距已计入前进宽度，仅在行首分一半给左侧。
      let first_letter_inset = if rtl || glyphs.is_empty() {
        0.0F
      } else {
        let span = glyphs[0].metadata
        let style = if span == 0 { key.style } else { key.runs[span - 1].style }
        style.letter_spacing.unwrap_or(0.0) * 0.5F
      }
      let glyph_height = row.max_ascent + row.max_descent
      let h = if key.auto_line_height {
        line_height.max(glyph_height.round())
      } else {
        line_height
      }
      lines.push({
        top: height,
        height: h,
        ascent: row.max_ascent,
        glyph_height,
        x,
        first_letter_inset,
        width: line_width,
        rtl,
        offset,
        start: offset + start,
        glyphs: glyphs[:],
        decorations: row.decorations,
      })
      height = if key.auto_line_height {
        height + h
      } else {
        Float::from_int(lines.length()) * line_height
      }
    }
    offset = skip_line_ending(text, offset + content.length())
  }
  // 从右到左的行贴容器右边缘。不限宽时到这里才知道最宽行的宽度。
  if has_rtl {
    let edge = wrap_width.unwrap_or(width).max(width)
    for line in lines {
      if line.rtl && !line.glyphs.is_empty() {
        line.x -= edge
      }
    }
  }
  // 复用的条件：每段一行、都是从左到右、这次的折行宽度本来就放得下。留一点余量，
  // 免得浮点累加顺序不同时恰好卡在边界上。
  let fit_width = natural * 1.0001 + 0.01
  {
    lines,
    width,
    height,
    auto_line_height: key.auto_line_height,
    line_height,
    fit_width: match wrap_width {
      None if single => fit_width
      Some(w) if single && w >= fit_width => fit_width
      _ => @float.infinity
    },
  }
}

///|
/// 结束一帧：上一帧之后再没用到的塑形和排版结果从缓存里移除。
pub fn TextSystem::finish_frame(self : TextSystem) -> Unit {
  self.shapes.finish_frame()
  self.layouts.finish_frame()
  // moon_cosmic 的塑形片段缓存自己不会淘汰，按帧修剪：上两帧没用过的丢掉
  self.font_system.shape_run_cache.trim(1UL)
  self.usage.clear()
}

///|
/// 本帧到目前为止用到的排版，见 `TextSystem::usage_since`。
struct TextUsage {
  keys : Array[LayoutKey]
}

///|
/// 本帧使用记录的当前位置。
pub fn TextSystem::usage_mark(self : TextSystem) -> Int32 {
  self.usage.length()
}

///|
/// 从 `mark` 到现在 `layout` 用到的排版。界面沿用上一帧的绘制结果、没有重新
/// 排版时，用 `retain_usage` 让这些排版留在缓存里。
pub fn TextSystem::usage_since(self : TextSystem, mark : Int32) -> TextUsage {
  { keys: self.usage[mark:].to_owned(), }
}

///|
/// 把 `usage` 里的排版和它们的塑形结果标成本帧用过，并记进本帧的使用记录。
/// 已经不在缓存里的不会重新生成。
pub fn TextSystem::retain_usage(self : TextSystem, usage : TextUsage) -> Unit {
  for key in usage.keys {
    self.layouts.retain(key)
    self.shapes.retain({ text: key.text, style: key.style, runs: key.runs, })
    self.usage.push(key)
  }
}

///|
/// 取字形在图集里的位置，第一次用到时光栅化并放进图集。
fn TextSystem::glyph_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  cache : GlyphCache,
  key : @cosmic.CacheKey,
) -> GlyphTile? {
  let bin = match key.x_bin {
    Zero => 0
    One => 1
    Two => 2
    Three => 3
  }
  let index = (key.glyph_id * 4 + bin) % cache.recent_glyphs.length()
  let slot = cache.recent_glyphs[index]
  if slot is Some(cached) && cached.key == key {
    return cached.value
  }
  let value = match cache.glyphs.get(key) {
    Some(tile) => tile
    None => {
      let tile = self.rasterize_tile(atlas, key)
      cache.glyphs.set(key, tile)
      tile
    }
  }
  match slot {
    Some(cached) => {
      cached.key = key
      cached.value = value
    }
    None => cache.recent_glyphs[index] = Some({ key, value, })
  }
  value
}

///|
fn TextSystem::rasterize_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : @cosmic.CacheKey,
) -> GlyphTile? {
  if self.needs_coretext(key.font_id) {
    return self.coretext_tile(atlas, key)
  }
  match self.scaler.rasterize(self.font_system, key) {
    Some((placement, data, content, source)) => {
      let width = placement.width.reinterpret_as_int()
      let height = placement.height.reinterpret_as_int()
      let (tile, color) = match content {
        Mask => (atlas.insert(width, height, data[:]), false)
        // emoji 等彩色字形：RGBA（sRGB 编码、非预乘）放进彩色页
        Color => (atlas.insert_color(width, height, data[:]), true)
        SubpixelMask => (None, false)
      }
      // sbix 位图的原点在左下角（originOffsetY 是位图底边相对基线的偏移），
      // moon_swash 直接把它当成了顶边，位图会整个画到基线下面；换算成顶边
      // 到基线的距离。只有 sbix（macOS 的 Apple Color Emoji）要换算：CBDT
      // （Linux、Android 的 Noto Color Emoji）给的 bearingY 本来就是顶边到基线的距离，
      // Windows 的 Segoe UI Emoji 是 COLR 彩色轮廓，不走位图
      let top = match source {
        ColorBitmap(_) if self.is_sbix_font(key.font_id) =>
          placement.top + height
        _ => placement.top
      }
      tile.map(tile => { tile, left: placement.left, top, color, })
    }
    None => self.cbdt_tile(atlas, key)
  }
}

///|
/// 把 `layout` 画进 `scene`：左上角位于设备像素 (`x`, `y`)，`scale` 为缩放系数。
/// 字形按设备像素光栅化（带 1/4 像素的水平子像素定位），保证高分屏下清晰；
/// 下划线和删除线画成矩形，竖直方向对齐到设备像素，粗细至少 1 个设备像素。
/// `round_baseline=true` 时先把字体高度取整到逻辑像素，再均分多余行距并取整
/// 行内基线。行顶和文本块坐标保留小数，行高和命中范围不变。
///
/// 富文本里第 i 部分（从 1 开始，见 `layout` 的 `runs`）的字形用
/// `run_colors[i - 1]`，其余用 `color`。`align` 让每一行在宽 `box_width`（逻辑
/// 像素）的容器里靠左、居中或靠右，`box_width` 为 0 且靠左时不挪。
pub fn TextSystem::paint(
  self : TextSystem,
  layout : TextLayout,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  x : Float,
  y : Float,
  scale : Float,
  color : @scene.Rgba,
  content_mask~ : @scene.ContentMask = @scene.unmasked,
  run_colors~ : Array[@scene.Rgba] = [],
  align~ : TextAlign = Left,
  box_width~ : Float = 0.0,
  round_baseline~ : Bool = false,
) -> Unit {
  guard atlas.cache(self.glyph_owner, new_glyph_cache) is Glyphs(cache) else {
    abort("字形索引类型不匹配")
  }
  let glyph_color = (glyph : @cosmic.LayoutGlyph) => {
    let run = glyph.metadata
    if run > 0 && run <= run_colors.length() {
      run_colors[run - 1]
    } else {
      color
    }
  }
  for line in layout.lines {
    // 对齐：每一行按自己的宽度在 `box_width` 里靠左、居中或靠右
    let shift = line_align_offset(line.width, box_width, align) * scale
    let x = x + shift
    let inset = if align is Left { line.first_letter_inset } else { 0.0F }
    let baseline = line.baseline(round_baseline)
    let origin = (x + (inset - line.x) * scale, y + baseline * scale)
    for glyph in line.glyphs {
      let physical = glyph.physical(origin, scale)
      guard self.glyph_tile(atlas, cache, physical.cache_key) is Some(g) else {
        continue
      }
      let bounds = @scene.Bounds::new(
        Float::from_int(physical.x + g.left),
        Float::from_int(physical.y - g.top),
        Float::from_int(g.tile.width),
        Float::from_int(g.tile.height),
      )
      if g.color {
        scene.insert_polychrome_sprite(
          @scene.PolychromeSprite::new(bounds, g.tile, content_mask~),
        )
      } else {
        scene.insert_sprite(
          @scene.MonochromeSprite::new(
            bounds,
            glyph_color(glyph),
            g.tile,
            content_mask~,
          ),
        )
      }
    }
    // 回退字体（英文用 UI 字体、汉字用中文字体）会把一段装饰拆成几个区段，各带各的字体
    // 度量；相邻且装饰相同的区段合成一条线，度量取第一段的，和浏览器一样
    let spans = line.decorations
    let mut i = 0
    while i < spans.length() {
      let first = spans[i]
      let mut end = first.glyph_end
      i += 1
      while i < spans.length() &&
            spans[i].glyph_start == end &&
            spans[i].data.text_decoration == first.data.text_decoration {
        end = spans[i].glyph_end
        i += 1
      }
      paint_decoration(
        scene,
        line,
        first,
        first.glyph_start,
        end,
        x,
        y,
        scale,
        baseline,
        if first.glyph_start < line.glyphs.length() {
          glyph_color(line.glyphs[first.glyph_start])
        } else {
          color
        },
        content_mask,
      )
    }
  }
}

///|
/// 画 `glyphs[glyph_start:glyph_end]` 下面的装饰线，度量取自 `span`。
fn paint_decoration(
  scene : @scene.Scene,
  line : LaidLine,
  span : @cosmic.DecorationSpan,
  glyph_start : Int32,
  glyph_end : Int32,
  x : Float,
  y : Float,
  scale : Float,
  baseline : Float,
  color : @scene.Rgba,
  content_mask : @scene.ContentMask,
) -> Unit {
  let start = glyph_start.clamp(min=0, max=line.glyphs.length())
  let end = glyph_end.clamp(min=start, max=line.glyphs.length())
  guard end > start else { return }
  let mut left = line.glyphs[start].x
  let mut right = left
  for g in line.glyphs[start:end] {
    left = left.min(g.x)
    right = right.max(g.x + g.w)
  }
  let data = span.data
  let size = span.font_size
  // 偏移是线顶相对基线的距离（向上为正，单位 em），与 moon_cosmic 的渲染一致
  let rect = (metrics : @cosmic.DecorationMetrics) => {
    let top = (y + (baseline - metrics.offset * size) * scale).round()
    let thickness = (metrics.thickness * size * scale).round().max(1.0)
    scene.insert_quad(
      @scene.Quad::new(
        @scene.Bounds::new(
          x + (left - line.x) * scale,
          top,
          (right - left) * scale,
          thickness,
        ),
        background=Solid(color),
        content_mask~,
      ),
    )
  }
  if !(data.text_decoration.underline is None) {
    rect(data.underline_metrics)
  }
  if data.text_decoration.strikethrough {
    rect(data.strikethrough_metrics)
  }
}
