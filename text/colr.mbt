// COLR v1 彩色字形：矢量图层，填纯色或渐变，图层之间可以带混合模式。Android 13 起的
// Noto Color Emoji 和一些 Linux 发行版的同名字体只有这种格式，moon_swash 只支持 v0。
//
// moon_skrifa 遍历绘制树，回调先记成一串操作：每次填充的裁剪范围当场由 moon_zeno 光栅化
// 成覆盖率。遍历完才知道整个字形占多大，再分配画布依次合成。

///|
/// 带 COLR v1 表的字体。
priv struct ColrFont {
  font : @skrifa.FontRef
  outlines : @outline.OutlineGlyphCollection
  /// 第一个调色板
  palette : Array[@skrifa.Color]
  units_per_em : Double
}

///|
fn ColrFont::open(entry : @cosmic.FontEntry) -> ColrFont? {
  let data = entry.source_data()
  let index = entry.source_index().reinterpret_as_uint()
  let font = match @skrifa.FontRef::from_index(data, index) {
    Some(font) => font
    None => return None
  }
  guard font.table(0x434F4C52U) is Some(colr) &&
    colr.length() > 1 &&
    colr[1] == b'\x01' else {
    return None
  }
  guard font.table(0x68656164U) is Some(head) && head.length() > 19 else {
    return None
  }
  let units = (head[18].to_int() << 8) | head[19].to_int()
  guard units > 0 else { return None }
  Some({
    font,
    outlines: @outline.OutlineGlyphCollection::from_font(font),
    palette: match font.color_palettes().get(0) {
      Some(palette) => palette.colors()
      None => []
    },
    units_per_em: units.to_double(),
  })
}

///|
fn TextSystem::colr_font(self : TextSystem, font_id : Int32) -> ColrFont? {
  if self.loader.colr_fonts.get(font_id) is Some(cached) {
    return cached
  }
  let font = match self.font_system.get_font_entry(font_id) {
    Some(entry) => ColrFont::open(entry)
    None => None
  }
  self.loader.colr_fonts.set(font_id, font)
  font
}

///|
/// 画 COLR v1 字形。`None` 表示字体或字形不是这种格式。
fn TextSystem::colr_tile(
  self : TextSystem,
  atlas : @scene.Atlas,
  key : @cosmic.CacheKey,
) -> GlyphTile?? {
  guard self.colr_font(key.font_id) is Some(font) else { return None }
  let size = Float::reinterpret_from_uint(key.font_size_bits).to_double()
  let scale = size / font.units_per_em
  let bin = match key.x_bin() {
    Zero => 0.0
    One => 0.25
    Two => 0.5
    Three => 0.75
  }
  // 字体坐标 y 向上，画布向下；模拟斜体按 14 度倾斜
  let slant = if key.has_fake_italic() { 0.24932800284318 } else { 0.0 }
  let painter : ColrPainter = {
    font,
    transforms: [
      { xx: scale, yx: 0.0, xy: scale * slant, yy: -scale, dx: bin, dy: 0.0, },
    ],
    clips: [],
    steps: [],
  }
  let glyph = @skrifa.GlyphId::GlyphId(key.glyph_id.to_uint16())
  guard font.font.paint_colr_v1(glyph, painter) is Ok(_) else { return None }
  Some(painter.compose(atlas))
}

// ---- 裁剪 ----

///|
/// 裁剪范围：设备像素的矩形 [x0, x1) × [y0, y1)，加上矩形里逐像素的覆盖率。
/// 没有 `mask` 时整个矩形都在范围里。
priv struct ColrClip {
  x0 : Int32
  y0 : Int32
  x1 : Int32
  y1 : Int32
  mask : Array[Byte]?
}

///|
fn ColrClip::coverage(self : ColrClip, x : Int32, y : Int32) -> Int32 {
  match self.mask {
    Some(mask) =>
      mask[(y - self.y0) * (self.x1 - self.x0) + x - self.x0].to_int()
    None => 255
  }
}

///|
fn ColrClip::intersect(self : ColrClip, inner : ColrClip) -> ColrClip {
  let x0 = self.x0.max(inner.x0)
  let y0 = self.y0.max(inner.y0)
  let x1 = self.x1.min(inner.x1).max(x0)
  let y1 = self.y1.min(inner.y1).max(y0)
  if self.mask is None &&
    (
      inner.mask is None ||
      (x0 == inner.x0 && y0 == inner.y0 && x1 == inner.x1 && y1 == inner.y1)
    ) {
    return { x0, y0, x1, y1, mask: inner.mask, }
  }
  let mask = Array::new(capacity=(x1 - x0) * (y1 - y0))
  for y in y0..<y1 {
    for x in x0..<x1 {
      let c = self.coverage(x, y) * inner.coverage(x, y)
      mask.push(((c + 127) / 255).to_byte())
    }
  }
  { x0, y0, x1, y1, mask: Some(mask), }
}

///|
/// 把轮廓收集成设备坐标的路径。
priv struct ColrPen {
  transform : @skrifa.Transform
  commands : Array[@zeno.Command]
}

///|
fn ColrPen::at(self : ColrPen, x : Double, y : Double) -> @zeno.Vector {
  let (x, y) = self.transform.apply(x, y)
  @zeno.Vector(x, y)
}

///|
impl @outline.OutlinePen for ColrPen with fn move_to(self, x, y) {
  self.commands.push(MoveTo(self.at(x, y)))
}

///|
impl @outline.OutlinePen for ColrPen with fn line_to(self, x, y) {
  self.commands.push(LineTo(self.at(x, y)))
}

///|
impl @outline.OutlinePen for ColrPen with fn quad_to(self, cx, cy, x, y) {
  self.commands.push(QuadTo(self.at(cx, cy), self.at(x, y)))
}

///|
impl @outline.OutlinePen for ColrPen with fn curve_to(
  self,
  ax,
  ay,
  bx,
  by,
  x,
  y,
) {
  self.commands.push(CurveTo(self.at(ax, ay), self.at(bx, by), self.at(x, y)))
}

///|
impl @outline.OutlinePen for ColrPen with fn close(self) {
  self.commands.push(Close)
}

// ---- 遍历 ----

///|
priv enum ColrStep {
  /// 在裁剪范围里填充；没有裁剪时填满整个画布。变换把画刷坐标换成设备坐标
  Fill(ColrClip?, @skrifa.Transform, @skrifa.Brush)
  PushLayer
  /// 最上面的图层按混合模式合进下面一层
  PopLayer(@skrifa.CompositeMode)
}

///|
priv struct ColrPainter {
  font : ColrFont
  /// 当前变换在最后，至少有一个
  transforms : Array[@skrifa.Transform]
  /// 每一项都已经和外层求过交
  clips : Array[ColrClip]
  steps : Array[ColrStep]
}

///|
fn ColrPainter::transform(self : ColrPainter) -> @skrifa.Transform {
  self.transforms[self.transforms.length() - 1]
}

///|
fn ColrPainter::push_clip(self : ColrPainter, clip : ColrClip) -> Unit {
  self.clips.push(
    match self.clips.last() {
      Some(outer) => outer.intersect(clip)
      None => clip
    },
  )
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn push_transform(
  self,
  transform,
) {
  self.transforms.push(self.transform().mul(transform))
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn pop_transform(self) {
  self.transforms.pop() |> ignore
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn push_clip_glyph(self, glyph) {
  let pen : ColrPen = { transform: self.transform(), commands: [], }
  self.font.outlines.draw_unscaled(glyph, pen) |> ignore
  if pen.commands.is_empty() {
    self.push_clip({ x0: 0, y0: 0, x1: 0, y1: 0, mask: None, })
    return
  }
  let (mask, at) = @zeno.Mask(pen.commands).render()
  self.push_clip({
    x0: at.left,
    y0: at.top,
    x1: at.left + at.width.reinterpret_as_int(),
    y1: at.top + at.height.reinterpret_as_int(),
    mask: Some(mask),
  })
}

///|
/// 裁剪框只是字形范围的提示，向外取整，不做抗锯齿。
impl @skrifa.ColorPainter for ColrPainter with fn push_clip_box(self, box) {
  let (ax, ay, bx, by) = box
  let t = self.transform()
  let (x, y) = t.apply(ax, ay)
  let mut x0 = x
  let mut x1 = x
  let mut y0 = y
  let mut y1 = y
  for corner in [(ax, by), (bx, ay), (bx, by)] {
    let (x, y) = t.apply(corner.0, corner.1)
    x0 = x0.min(x)
    x1 = x1.max(x)
    y0 = y0.min(y)
    y1 = y1.max(y)
  }
  self.push_clip({
    x0: x0.floor().to_int(),
    y0: y0.floor().to_int(),
    x1: x1.ceil().to_int(),
    y1: y1.ceil().to_int(),
    mask: None,
  })
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn pop_clip(self) {
  self.clips.pop() |> ignore
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn fill(self, brush) {
  self.steps.push(Fill(self.clips.last(), self.transform(), brush))
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn fill_glyph(
  self,
  glyph,
  transform,
  brush,
) {
  @skrifa.ColorPainter::push_clip_glyph(self, glyph)
  let t = match transform {
    Some(t) => self.transform().mul(t)
    None => self.transform()
  }
  self.steps.push(Fill(self.clips.last(), t, brush))
  @skrifa.ColorPainter::pop_clip(self)
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn paint_cached_color_glyph(
  _self,
  _glyph,
) {
  Ok(Unimplemented)
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn push_layer(self, _mode) {
  self.steps.push(PushLayer)
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn pop_layer(self) {
  self.steps.push(PopLayer(SrcOver))
}

///|
impl @skrifa.ColorPainter for ColrPainter with fn pop_layer_with_mode(
  self,
  mode,
) {
  self.steps.push(PopLayer(mode))
}

// ---- 合成 ----

///|
/// 画布：预乘的 RGBA，每个分量 0 到 1；左上角在设备坐标 (`x0`, `y0`)。
priv struct ColrCanvas {
  x0 : Int32
  y0 : Int32
  width : Int32
  height : Int32
  layers : Array[FixedArray[Double]]
}

///|
/// 按记下的操作合成，放进图集的彩色页。什么也没画或者放不进图集时是 `None`。
fn ColrPainter::compose(self : ColrPainter, atlas : @scene.Atlas) -> GlyphTile? {
  let mut bounds : ColrClip? = None
  for step in self.steps {
    if step is Fill(Some(clip), _, _) && clip.x1 > clip.x0 && clip.y1 > clip.y0 {
      bounds = Some(
        match bounds {
          Some(b) =>
            {
              x0: b.x0.min(clip.x0),
              y0: b.y0.min(clip.y0),
              x1: b.x1.max(clip.x1),
              y1: b.y1.max(clip.y1),
              mask: None,
            }
          None => { ..clip, mask: None, }
        },
      )
    }
  }
  guard bounds is Some(area) else { return None }
  let width = area.x1 - area.x0
  let height = area.y1 - area.y0
  guard width <= atlas.page_size() && height <= atlas.page_size() else {
    return None
  }
  let length = width * height * 4
  let canvas : ColrCanvas = {
    x0: area.x0,
    y0: area.y0,
    width,
    height,
    layers: [FixedArray::make(length, 0.0)],
  }
  for step in self.steps {
    match step {
      Fill(clip, transform, brush) =>
        canvas.fill(clip.unwrap_or(area), transform, brush, self.font.palette)
      PushLayer => canvas.layers.push(FixedArray::make(length, 0.0))
      PopLayer(mode) =>
        if canvas.layers.length() > 1 && canvas.layers.pop() is Some(source) {
          let below = canvas.layers[canvas.layers.length() - 1]
          for i = 0; i < length; i = i + 4 {
            colr_blend(mode, source, below, i)
          }
        }
    }
  }
  let result = canvas.layers[0]
  let pixels : Array[Byte] = Array::make(length, b'\x00')
  for i = 0; i < length; i = i + 4 {
    let alpha = result[i + 3]
    if alpha > 0.0 {
      for k in 0..<3 {
        pixels[i + k] = colr_byte(result[i + k] / alpha)
      }
      pixels[i + 3] = colr_byte(alpha)
    }
  }
  atlas
  .insert_color(width, height, Bytes::from_array(pixels[:])[:])
  .map(tile => { tile, left: area.x0, top: -area.y0, color: true, })
}

///|
fn colr_byte(value : Double) -> Byte {
  (value.clamp(min=0.0, max=1.0) * 255.0 + 0.5).to_int().to_byte()
}

///|
/// 色标：位置加非预乘的颜色。
priv struct ColrStop {
  offset : Double
  r : Double
  g : Double
  b : Double
  a : Double
}

///|
/// 调色板颜色。编号 0xFFFF 表示文字颜色；图集里的彩色图块不分文字颜色，按黑色画。
fn colr_stop(
  palette : Array[@skrifa.Color],
  offset : Double,
  index : Int32,
  alpha : Double,
) -> ColrStop {
  match palette.get(index) {
    Some(c) =>
      {
        offset,
        r: c.r().to_int().to_double() / 255.0,
        g: c.g().to_int().to_double() / 255.0,
        b: c.b().to_int().to_double() / 255.0,
        a: c.a().to_int().to_double() / 255.0 * alpha,
      }
    None => { offset, r: 0.0, g: 0.0, b: 0.0, a: alpha, }
  }
}

///|
/// 用画刷填满裁剪范围，叠在最上面的图层上。
fn ColrCanvas::fill(
  self : ColrCanvas,
  clip : ColrClip,
  transform : @skrifa.Transform,
  brush : @skrifa.Brush,
  palette : Array[@skrifa.Color],
) -> Unit {
  let (stops, extend_mode) = match brush {
    Solid(index, alpha) =>
      ([colr_stop(palette, 0.0, index, alpha)], @skrifa.Extend::Pad)
    LinearGradient(_, _, stops, e)
    | RadialGradient(_, _, _, _, stops, e)
    | SweepGradient(_, _, _, stops, e) =>
      (
        stops.map(s => colr_stop(palette, s.offset, s.palette_index, s.alpha)),
        e,
      )
  }
  // 设备坐标换回画刷坐标；变换压扁成一条线时没有东西可画
  let det = transform.xx * transform.yy - transform.xy * transform.yx
  guard !stops.is_empty() && det != 0.0 else { return }
  let solid = brush is Solid(_, _)
  let layer = self.layers[self.layers.length() - 1]
  let first = stops[0]
  for y in clip.y0..<clip.y1 {
    for x in clip.x0..<clip.x1 {
      let coverage = clip.coverage(x, y)
      if coverage == 0 {
        continue
      }
      let mut from = first
      let mut to = first
      let mut mix = 0.0
      if !solid {
        let dx = x.to_double() + 0.5 - transform.dx
        let dy = y.to_double() + 0.5 - transform.dy
        let at = colr_position(
          brush,
          (transform.yy * dx - transform.xy * dy) / det,
          (transform.xx * dy - transform.yx * dx) / det,
        )
        if at.is_nan() {
          continue
        }
        let at = match extend_mode {
          Repeat => at - at.floor()
          Reflect => {
            let u = at - (at / 2.0).floor() * 2.0
            if u > 1.0 {
              2.0 - u
            } else {
              u
            }
          }
          _ => at
        }
        for stop in stops {
          to = stop
          if stop.offset > at {
            break
          }
          from = stop
        }
        if to.offset > from.offset {
          mix = ((at - from.offset) / (to.offset - from.offset)).clamp(
            min=0.0,
            max=1.0,
          )
        }
      }
      // 颜色按非预乘插值，和 Skia 一致
      let alpha = (from.a + (to.a - from.a) * mix) *
        coverage.to_double() /
        255.0
      let i = ((y - self.y0) * self.width + x - self.x0) * 4
      let keep = 1.0 - alpha
      layer[i] = (from.r + (to.r - from.r) * mix) * alpha + layer[i] * keep
      layer[i + 1] = (from.g + (to.g - from.g) * mix) * alpha +
        layer[i + 1] * keep
      layer[i + 2] = (from.b + (to.b - from.b) * mix) * alpha +
        layer[i + 2] * keep
      layer[i + 3] = alpha + layer[i + 3] * keep
    }
  }
}

///|
/// 画刷坐标 (`x`, `y`) 在渐变上的位置，0 是起点、1 是终点；不在渐变范围里时是 NaN。
fn colr_position(brush : @skrifa.Brush, x : Double, y : Double) -> Double {
  match brush {
    Solid(_, _) => 0.0
    LinearGradient((x0, y0), (x1, y1), _, _) => {
      let dx = x1 - x0
      let dy = y1 - y0
      ((x - x0) * dx + (y - y0) * dy) / (dx * dx + dy * dy)
    }
    RadialGradient((x0, y0), r0, (x1, y1), r1, _, _) => {
      // 圆心和半径都随位置 t 线性变化，找经过这一点、半径不为负的最大的 t
      let dx = x1 - x0
      let dy = y1 - y0
      let dr = r1 - r0
      let px = x - x0
      let py = y - y0
      let a = dx * dx + dy * dy - dr * dr
      let b = px * dx + py * dy + r0 * dr
      let c = px * px + py * py - r0 * r0
      let (near, far) = if a.abs() < 1.0e-9 {
        let t = c / (2.0 * b)
        (t, t)
      } else {
        let root = (b * b - a * c).sqrt()
        let t = (b + root) / a
        let u = (b - root) / a
        (t.min(u), t.max(u))
      }
      if r0 + far * dr >= 0.0 {
        far
      } else if r0 + near * dr >= 0.0 {
        near
      } else {
        @double.not_a_number
      }
    }
    SweepGradient((cx, cy), start, end, _, _) => {
      // moon_skrifa 已经把角度换成顺时针的度数，字体坐标 y 向上
      let turn = 360.0 - @math.atan2(y - cy, x - cx) * 180.0 / @math.PI
      let angle = if turn >= 360.0 { turn - 360.0 } else { turn }
      if start == end {
        if angle < start {
          0.0
        } else {
          1.0
        }
      } else {
        (angle - start) / (end - start)
      }
    }
  }
}

///|
/// 把 `source` 里从 `i` 开始的像素按 `mode` 合进 `below`，都是预乘的 RGBA。公式见 W3C 的
/// Compositing and Blending。
fn colr_blend(
  mode : @skrifa.CompositeMode,
  source : FixedArray[Double],
  below : FixedArray[Double],
  i : Int32,
) -> Unit {
  let sa = source[i + 3]
  let ba = below[i + 3]
  // Porter-Duff：两边各乘一个系数再相加
  let porter = (fs : Double, fb : Double) => {
    for k in 0..<4 {
      below[i + k] = (source[i + k] * fs + below[i + k] * fb).min(1.0)
    }
  }
  // 混合模式：重叠的部分用 `mixed` 的颜色，其余和 SrcOver 一样
  let blend = (mixed : (Double, Double, Double)) => {
    let (r, g, b) = mixed
    for k, m in [r, g, b] {
      below[i + k] = source[i + k] * (1.0 - ba) +
        below[i + k] * (1.0 - sa) +
        m * sa * ba
    }
    below[i + 3] = sa + ba - sa * ba
  }
  let color = (pixel : FixedArray[Double], alpha : Double) => {
    if alpha > 0.0 {
      (pixel[i] / alpha, pixel[i + 1] / alpha, pixel[i + 2] / alpha)
    } else {
      (0.0, 0.0, 0.0)
    }
  }
  let separable = (f : (Double, Double) -> Double) => {
    let (br, bg, bb) = color(below, ba)
    let (sr, sg, sb) = color(source, sa)
    blend((f(br, sr), f(bg, sg), f(bb, sb)))
  }
  match mode {
    Clear => porter(0.0, 0.0)
    Src => porter(1.0, 0.0)
    Dest => ()
    SrcOver | Unknown => porter(1.0, 1.0 - sa)
    DestOver => porter(1.0 - ba, 1.0)
    SrcIn => porter(ba, 0.0)
    DestIn => porter(0.0, sa)
    SrcOut => porter(1.0 - ba, 0.0)
    DestOut => porter(0.0, 1.0 - sa)
    SrcAtop => porter(ba, 1.0 - sa)
    DestAtop => porter(1.0 - ba, sa)
    Xor => porter(1.0 - ba, 1.0 - sa)
    Plus => porter(1.0, 1.0)
    Screen => separable((b, s) => b + s - b * s)
    Overlay => separable((b, s) => colr_hard_light(s, b))
    Darken => separable((b, s) => b.min(s))
    Lighten => separable((b, s) => b.max(s))
    ColorDodge =>
      separable((b, s) => {
        if b <= 0.0 {
          0.0
        } else if s >= 1.0 {
          1.0
        } else {
          (b / (1.0 - s)).min(1.0)
        }
      })
    ColorBurn =>
      separable((b, s) => {
        if b >= 1.0 {
          1.0
        } else if s <= 0.0 {
          0.0
        } else {
          1.0 - ((1.0 - b) / s).min(1.0)
        }
      })
    HardLight => separable(colr_hard_light)
    SoftLight =>
      separable((b, s) => {
        if s <= 0.5 {
          b - (1.0 - 2.0 * s) * b * (1.0 - b)
        } else {
          let d = if b <= 0.25 {
            ((16.0 * b - 12.0) * b + 4.0) * b
          } else {
            b.sqrt()
          }
          b + (2.0 * s - 1.0) * (d - b)
        }
      })
    Difference => separable((b, s) => (b - s).abs())
    Exclusion => separable((b, s) => b + s - 2.0 * b * s)
    Multiply => separable((b, s) => b * s)
    HslHue => {
      let b = color(below, ba)
      let hue = colr_set_saturation(color(source, sa), colr_saturation(b))
      blend(colr_set_luminosity(hue, colr_luminosity(b)))
    }
    HslSaturation => {
      let b = color(below, ba)
      let tone = colr_set_saturation(b, colr_saturation(color(source, sa)))
      blend(colr_set_luminosity(tone, colr_luminosity(b)))
    }
    HslColor =>
      blend(
        colr_set_luminosity(
          color(source, sa),
          colr_luminosity(color(below, ba)),
        ),
      )
    HslLuminosity =>
      blend(
        colr_set_luminosity(
          color(below, ba),
          colr_luminosity(color(source, sa)),
        ),
      )
  }
}

///|
fn colr_hard_light(b : Double, s : Double) -> Double {
  if s <= 0.5 {
    2.0 * b * s
  } else {
    let s = 2.0 * s - 1.0
    b + s - b * s
  }
}

///|
fn colr_luminosity(c : (Double, Double, Double)) -> Double {
  0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2
}

///|
fn colr_saturation(c : (Double, Double, Double)) -> Double {
  c.0.max(c.1).max(c.2) - c.0.min(c.1).min(c.2)
}

///|
/// 换成亮度 `target`，超出 0 到 1 的分量向亮度收拢。
fn colr_set_luminosity(
  c : (Double, Double, Double),
  target : Double,
) -> (Double, Double, Double) {
  let shift = target - colr_luminosity(c)
  let (r, g, b) = (c.0 + shift, c.1 + shift, c.2 + shift)
  let low = r.min(g).min(b)
  let high = r.max(g).max(b)
  let clip = (v : Double) => {
    let v = if low < 0.0 {
      target + (v - target) * target / (target - low)
    } else {
      v
    }
    if high > 1.0 {
      target + (v - target) * (1.0 - target) / (high - target)
    } else {
      v
    }
  }
  (clip(r), clip(g), clip(b))
}

///|
fn colr_set_saturation(
  c : (Double, Double, Double),
  target : Double,
) -> (Double, Double, Double) {
  let low = c.0.min(c.1).min(c.2)
  let range = colr_saturation(c)
  if range <= 0.0 {
    return (0.0, 0.0, 0.0)
  }
  let k = target / range
  ((c.0 - low) * k, (c.1 - low) * k, (c.2 - low) * k)
}
