// 改编自 mdp 的代码编辑区。Copyright (c) 2026 Eric Hamiter，MIT，见 LICENSE-mdp。

///|
#derive(Eq)
pub(all) struct CodeStyle {
  language : String
  /// 字号，再乘上文字缩放倍数（`@ui.Window::text_scale`）
  size : Float
  family : String
  numbers : Bool
  wrap : Bool
  tab : Int32
  dark : Bool
  foreground : @scene.Rgba
  muted : @scene.Rgba
  accent : @scene.Rgba
}

///|
priv struct Row {
  start : Int32
  end : Int32
  y : Float
  layout : @text.TextLayout
  colors : Array[@scene.Rgba]
}

///|
priv struct Layout {
  revision : Int32
  style : CodeStyle
  width : Float
  extent : Float
  height : Float
  rows : Array[Row]
  starts : Array[Int32]
  gutter : Float
  font : @text.TextStyle
}

///|
fn Layout::row(self : Layout, offset : Int32) -> Row {
  self.rows[(lower_bound(self.starts, offset + 1) - 1).max(0)]
}

///|
fn Layout::at_y(self : Layout, y : Float) -> Int32 {
  let mut lo = 0
  let mut hi = self.rows.length()
  while lo + 1 < hi {
    let mid = (lo + hi) / 2
    if self.rows[mid].y <= y {
      lo = mid
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn Layout::index(self : Layout, x : Float, y : Float) -> Int32 {
  let row = self.rows[self.at_y(y)]
  row.start + row.layout.index_for_position(x - self.gutter, y - row.y)
}

///|
fn Layout::caret(self : Layout, offset : Int32) -> @scene.Bounds {
  let row = self.row(offset)
  let (x, y) = row.layout.position_for_index(offset - row.start)
  @scene.Bounds::new(self.gutter + x, row.y + y, 1.5, self.font.line_height)
}

///|
pub fn Editor::line_top(self : Editor, line : Int32) -> Float {
  guard self.layout is Some(layout) else { return 0 }
  match layout.rows.get(line) {
    Some(row) => row.y
    None => layout.height
  }
}

///|
fn Editor::measure(
  self : Editor,
  ts : @text.TextSystem,
  width : Float,
  style : CodeStyle,
) -> Layout {
  if self.layout is Some(old) &&
    old.revision == self.doc.revision() &&
    old.width == width &&
    old.style == style {
    return old
  }
  let font = @text.TextStyle::new(
    family=style.family,
    font_size=style.size,
    line_height=style.size * 1.45,
  )
  let theme = if style.dark {
    @highlight.Theme::dark()
  } else {
    @highlight.Theme::light()
  }
  let syntax = @highlight.tokenize(style.language, self.text()).unwrap_or([])
  let rows = []
  let starts = []
  let mut y = 16.0F
  let mut start = 0
  let mut extent = width
  let count = self.doc.line_count()
  let gutter = if style.numbers {
    28.0F +
    Float::from_int(count.to_string().length().max(2)) * style.size * 0.68
  } else {
    16.0F
  }
  let wrap_width = if style.wrap {
    Some((width - gutter - 16).max(8))
  } else {
    None
  }
  for line in self.text().split("\n") {
    let runs : Array[@text.TextRun] = []
    let colors : Array[@scene.Rgba] = []
    let mut at = 0
    if syntax.get(rows.length()) is Some(tokens) {
      for span in tokens {
        guard theme.style(span.token) is Some(s) else { continue }
        if span.start > at {
          runs.push({ len: span.start - at, style: font, })
          colors.push(style.foreground)
        }
        runs.push({
          len: span.end - span.start,
          style: {
            ..font,
            weight: s.weight.unwrap_or(400),
            italic: s.italic.unwrap_or(false),
            underline: s.underline.unwrap_or(false),
          },
        })
        colors.push(s.color.unwrap_or(style.foreground))
        at = span.end
      }
    }
    if at > 0 && at < line.length() {
      runs.push({ len: line.length() - at, style: font, })
      colors.push(style.foreground)
    }
    let layout = ts.layout(line.to_owned(), font, runs~, wrap_width?)
    let end = start + line.length()
    starts.push(start)
    rows.push(Row::{ start, end, y, layout, colors, })
    extent = extent.max(layout.width() + gutter + 16)
    y += layout.height().max(font.line_height)
    start = end + 1
  }
  let result = Layout::{
    revision: self.doc.revision(),
    style,
    width,
    extent,
    height: y + 16,
    rows,
    starts,
    gutter,
    font,
  }
  self.layout = Some(result)
  result
}

///|
fn paint_range(
  w : @ui.Window,
  row : Row,
  x : Float,
  y : Float,
  a : Int32,
  b : Int32,
  color : @scene.Rgba,
  underline~ : Bool = false,
) -> Unit {
  guard a < b && a < row.end && b > row.start else { return }
  for rect in row.layout.range_bounds(a - row.start, b - row.start) {
    let bounds = if underline {
      @scene.Bounds::new(x + rect.x, y + rect.bottom() - 1, rect.width, 1)
    } else {
      @scene.Bounds::new(x + rect.x, y + rect.y, rect.width, rect.height)
    }
    w.paint_quad(bounds, background=color)
  }
}

///|
fn Editor::paint_code(
  self : Editor,
  layout : Layout,
  bounds : @scene.Bounds,
  height : Float,
  w : @ui.Window,
  placeholder : String?,
) -> Unit {
  self.bounds = bounds
  let style = layout.style
  let x = bounds.x + layout.gutter
  let top = self.scroll.offset()
  let left = bounds.x + self.scroll.offset_x()
  let start = layout.at_y(top)
  let end = layout.at_y(top + height) + 1
  let (a, b) = self.selection()
  let focus = self.focus.is_focused(w)
  let caret = layout.caret(self.doc.cursor())
  let caret = {
    ..caret,
    x: x - layout.gutter + caret.x,
    y: bounds.y + caret.y,
  }
  if focus && a == b {
    w.paint_quad(
      @scene.Bounds::new(left, caret.y, layout.width, caret.height),
      background=if style.dark {
        @scene.rgba(0xffffff0aU)
      } else {
        @scene.rgba(0x4562ad0dU)
      },
    )
  }
  if style.numbers {
    let number_style = {
      ..layout.font,
      family: @text.monospace,
      font_size: style.size * 0.91,
    }
    for i in start..<end {
      let number = w.text_system().layout((i + 1).to_string(), number_style)
      w.paint_text(
        number,
        left + layout.gutter - number.width() - 14,
        bounds.y + layout.rows[i].y,
        if i == layout.at_y(caret.y - bounds.y + 1) && focus {
          style.foreground
        } else {
          style.muted
        },
      )
    }
  }
  w.with_content_mask(
    @scene.Bounds::new(
      left + layout.gutter - 2,
      bounds.y + top,
      (layout.width - layout.gutter + 2).max(1),
      height,
    ),
    () => {
      if self.text().is_empty() && placeholder is Some(hint) {
        w.paint_text(
          w.text_system().layout(hint, layout.font),
          x,
          bounds.y + 16,
          style.muted,
        )
      }
      for i in start..<end {
        let row = layout.rows[i]
        let y = bounds.y + row.y
        let mut hit = match
          self.hits.binary_search_by(m => {
            m.0.compare(row.start - self.query.length() + 1)
          }) {
          Ok(i) | Err(i) => i
        }
        while hit < self.hits.length() && self.hits[hit].0 < row.end {
          let pos = self.hits[hit].0
          paint_range(
            w,
            row,
            x,
            y,
            pos,
            pos + self.query.length(),
            @scene.rgba(0xf7ba3666U),
          )
          hit += 1
        }
        paint_range(
          w,
          row,
          x,
          y,
          a,
          b,
          if focus {
            @scene.rgba(0x579cf369U)
          } else {
            @scene.rgba(0xeb8b319aU)
          },
        )
        w.paint_text(row.layout, x, y, style.foreground, run_colors=row.colors)
        if self.doc.marked() is Some((begin, end)) {
          paint_range(w, row, x, y, begin, end, style.accent, underline=true)
        }
      }
      if focus && a == b {
        w.paint_quad(caret, background=style.accent)
      }
    },
  )
  w.on_mouse_event((event, phase, _, _) => {
    if phase is Capture && event is Up(_) {
      self.dragging = false
    }
  })
  w.handle_input(
    self.focus,
    {
      text: () => self.text(),
      selected_range: () => self.selection(),
      cursor_bounds: () => Some(caret),
      replace_text: (range, value) => {
        self.edit(range, value, false, None)
        w.refresh()
      },
      replace_and_mark_text: (range, value, sel) => {
        self.edit(range, value, true, sel)
        w.refresh()
      },
    },
    set_selection=range => {
      self.select(range.0, range.1)
      w.refresh()
    },
    keyboard={ keyboard_type: Text, return_key: Newline, one_time_code: false, },
  )
}

///|
/// 代码视图。读屏订阅时它是多行文本框（值、选区、设值和改选区的动作，见
/// `Editor::element`），`a11y_label` 是读屏读出的名字。
pub fn Editor::view(
  self : Editor,
  w : @ui.Window,
  width : Float,
  height : Float,
  style : CodeStyle,
  placeholder? : String,
  a11y_label? : String,
) -> @ui.Div {
  if self.index_revision != self.doc.revision() {
    self.index_hits()
  }
  if style.wrap {
    self.scroll.scroll_to_x(0)
  }
  // 事件处理时沿用上一次布局的文字倍数
  let measure = (w : @ui.Window) => {
    self.measure(w.text_system(), width, {
      ..style,
      size: style.size * self.text_scale,
    })
  }
  let pane = @ui.div()
    .id("source")
    .w(width)
    .h(height)
    .flex_none()
    .track_focus(self.focus)
    .cursor(Text)
    .on_key_down((e, w, _) => {
      // 下次绘制之前，平台可能已经送达多次编辑事件。
      let geometry = match e.keystroke.key {
        "tab"
        | "left"
        | "right"
        | "up"
        | "down"
        | "home"
        | "end"
        | "pageup"
        | "pagedown" => measure(w)
        "backspace" | "delete" if e.keystroke.modifiers.platform => measure(w)
        _ =>
          match self.layout {
            Some(layout) => layout
            None => measure(w)
          }
      }
      if self.code_key(e.keystroke, w, geometry) {
        w.stop_propagation()
        w.refresh()
      }
    })
    .on_mouse_down(Left, (e, w, _) => {
      self.focus.focus(w)
      if self.doc.marked() is Some(_) {
        self.doc.cancel_composition()
        w.reset_ime()
        self.changed()
      }
      let layout = measure(w)
      let x = e.position.x - self.bounds.x
      let y = e.position.y - self.bounds.y
      let p = layout.index(x, y)
      self.select(if e.modifiers.shift { self.doc.anchor() } else { p }, p)
      if w.click_count() >= 3 || x < layout.gutter + self.scroll.offset_x() {
        self.doc.select_line(p)
      } else if w.click_count() == 2 {
        self.doc.select_word(p)
      }
      self.dragging = true
      w.refresh()
    })
    .on_mouse_move((e, w, _) => {
      if self.dragging {
        let p = measure(w).index(
          e.position.x - self.bounds.x,
          e.position.y - self.bounds.y,
        )
        self.select(self.doc.anchor(), p)
        w.refresh()
      }
    })
  let pane = if style.wrap {
    pane.overflow_y_scroll(self.scroll)
  } else {
    pane.overflow_scroll(self.scroll)
  }
  if w.accessibility_recording() {
    self.describe(pane, a11y_label, placeholder, true, () => ())
  }
  pane.child(
    @ui.component(CodeBody::{
      build: w => {
        self.text_scale = w.text_scale()
        let layout = measure(w)
        self.reveal_caret(layout, width, height, style.wrap)
        let extent = if style.wrap { width } else { layout.extent }
        let content = layout.height.max(height)
        @ui.div()
        .w(extent)
        .h(content)
        .flex_none()
        .child(
          @ui.canvas((bounds, w) => {
            self.paint_code(layout, bounds, height, w, placeholder)
          })
          .w(extent)
          .h(content),
        )
        .into_any()
      },
    }),
  )
}

///|
/// 代码的排版推迟到布局时：那时才知道所在子树的文字倍数。
priv struct CodeBody {
  build : (@ui.Window) -> @ui.AnyElement
}

///|
impl @ui.RenderOnce for CodeBody with fn render(self, w, _app) {
  (self.build)(w)
}

///|
/// 编辑、移动光标之后把光标滚进可见范围。
fn Editor::reveal_caret(
  self : Editor,
  layout : Layout,
  width : Float,
  height : Float,
  wrap : Bool,
) -> Unit {
  guard self.reveal else { return }
  let caret = layout.caret(self.doc.cursor())
  let y = self.scroll.offset()
  if caret.y < y {
    self.scroll.scroll_to(caret.y - 12)
  } else if caret.bottom() > y + height {
    self.scroll.scroll_to(caret.bottom() - height + 12)
  }
  if !wrap {
    let x = self.scroll.offset_x()
    if caret.x < x + layout.gutter {
      self.scroll.scroll_to_x(caret.x - layout.gutter - 8)
    } else if caret.right() > x + width {
      self.scroll.scroll_to_x(caret.right() - width + 12)
    }
  }
  self.reveal = false
}
