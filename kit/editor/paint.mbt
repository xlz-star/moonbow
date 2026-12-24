///|
pub(all) struct Style {
  font : String
  /// 字号，再乘上文字缩放倍数（`@ui.Window::text_scale`）。单行输入的行高是元素的高度，
  /// 外面给的高度要放得下放大后的字
  size : Float
  wrap : Bool
  numbers : Bool
  ink : @scene.Rgba
  muted : @scene.Rgba
  accent : @scene.Rgba
  highlight : @scene.Rgba
  selection : @scene.Rgba
}

///|
fn mark(
  w : @ui.Window,
  layout : @text.TextLayout,
  x : Float,
  y : Float,
  start : Int32,
  r : (Int32, Int32),
  color : @scene.Rgba,
  underline~ : Bool = false,
) -> Unit {
  for b in layout.range_bounds(r.0 - start, r.1 - start) {
    if underline {
      w.paint_underline(x + b.x, y + b.bottom() - 1, b.width, color)
    } else {
      w.paint_quad({ ..b, x: x + b.x, y: y + b.y, }, background=color)
    }
  }
}

///|
fn Editor::paint(
  self : Editor,
  w : @ui.Window,
  bounds : @scene.Bounds,
  s : Style,
  hits : Array[(Int32, Int32)],
) -> Unit {
  let doc = self.doc
  let field = self.placeholder is Some(_)
  let numbers = !field && s.numbers
  let size = s.size * w.text_scale()
  let lh = if field {
    bounds.height.max(1)
  } else {
    (size * 1.45).round().max(12)
  }
  let style = @text.TextStyle::new(
    font_size=size,
    line_height=lh,
    family=s.font,
  )
  let system = w.text_system()
  let last = doc.line_count()
  let gutter = if numbers {
    system.layout("0".repeat(last.to_string().length().max(2)), style).width() +
    20
  } else if field {
    0.0F
  } else {
    10.0F
  }
  let pad = if field { 0.0F } else { 6.0F }
  let area = @scene.Bounds::new(
    bounds.x + gutter,
    bounds.y + pad,
    (bounds.width - gutter - pad).max(1),
    (bounds.height - 2 * pad).max(1),
  )
  let p : Page = {
    doc,
    revision: doc.revision(),
    style,
    bounds: area,
    system,
    rows: {},
    width: if !field && s.wrap {
      Some(area.width)
    } else {
      None
    },
  }
  self.page = Some(p)
  self.caret = None
  self.scroll(p)
  let focused = self.focused(w)
  let current = doc.line_of(doc.cursor())
  let selection = doc.selection()
  let x = area.x - self.scroll_x
  let mut y = area.y - self.inset
  let mut line = self.first
  let from = doc.line_start(line)
  let mut hit = match hits.binary_search_by(r => r.1.compare(from)) {
    Ok(i) => i + 1
    Err(i) => i
  }
  w.with_content_mask(bounds, () => {
    while y < bounds.bottom() && line <= last {
      let start = doc.line_start(line)
      let end = doc.line_end(line)
      let layout = p.layout(line)
      let active = current == line
      if active {
        let (cx, cy) = layout.position_for_index(doc.cursor() - start)
        self.caret = Some(@scene.Bounds::new(x + cx, y + cy, 1.5, lh))
        if !field && focused && selection.0 == selection.1 {
          w.paint_quad(
            @scene.Bounds::new(bounds.x, y + cy, bounds.width, lh),
            background=s.highlight,
          )
        }
      }
      if numbers {
        let n = system.layout(line.to_string(), style)
        w.paint_text(
          n,
          area.x - 10 - n.width(),
          y,
          if active {
            s.ink
          } else {
            s.muted
          },
        )
      }
      w.with_content_mask(
        @scene.Bounds::new(area.x, bounds.y, area.width, bounds.height),
        () => {
          if selection.0 < selection.1 &&
            selection.1 > start &&
            selection.0 <= end {
            mark(w, layout, x, y, start, selection, s.selection)
            if selection.1 > end {
              let (ex, ey) = layout.position_for_index(end - start)
              w.paint_quad(
                @scene.Bounds::new(x + ex, y + ey, size * 0.5, lh),
                background=s.selection,
              )
            }
          }
          while hit < hits.length() && hits[hit].0 <= end {
            let r = hits[hit]
            mark(
              w,
              layout,
              x,
              y,
              start,
              r,
              if selection == r {
                @scene.rgba(0xEA5C00A0U)
              } else {
                @scene.rgba(0xEA830055U)
              },
            )
            if r.1 > end {
              break
            }
            hit += 1
          }
          if doc.text().is_empty() && self.placeholder is Some(hint) {
            w.paint_text(system.layout(hint, style), x, y, s.muted)
          } else {
            w.paint_text(layout, x, y, s.ink)
          }
          if doc.marked() is Some(m) {
            mark(w, layout, x, y, start, m, s.accent, underline=true)
          }
          if active &&
            focused &&
            self.caret is Some(caret) &&
            (selection.0 == selection.1 || doc.marked() is Some(_)) {
            let now = w.app().now()
            let phase = ((now - self.touched) / 530.0).to_int()
            if phase % 2 == 0 || !w.is_active() {
              w.paint_quad(caret, background=s.accent)
            }
            if w.is_active() {
              w.request_frame_at(self.touched + (phase + 1).to_double() * 530.0)
            }
          }
        },
      )
      y += p.height(line)
      line += 1
    }
    // 两端未显示完整的行也要绘制。即使单个折行段落超过一屏，也不测量屏外的行。
    let skipped = Float::from_int(self.first - 1) +
      self.inset / p.height(self.first)
    let remaining = Float::from_int(last - line + 1) +
      (y - area.bottom()).max(0) / p.height(line - 1)
    if !field && (skipped > 0 || remaining > 0) {
      let fraction = 1.0F - (skipped + remaining) / Float::from_int(last)
      let h = (area.height * fraction).max(16).min(area.height)
      let top = (area.height - h) * skipped / (skipped + remaining)
      w.paint_quad(
        @scene.Bounds::new(bounds.right() - 6, area.y + top, 4, h),
        background={ ..s.muted, a: 0.55, },
        corner_radii=@scene.Corners::all(2),
      )
    }
  })
}
