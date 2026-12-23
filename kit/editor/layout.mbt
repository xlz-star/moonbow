///|
/// 只排版视口和光标所在行。用逻辑行与行内像素偏移锚定滚动，换行时无需遍历全文。
priv struct Page {
  doc : @editing.Document
  style : @text.TextStyle
  bounds : @scene.Bounds
  width : Float?
  rows : Map[Int32, @text.TextLayout]
  mut revision : Int32
  system : @text.TextSystem
}

///|
fn Page::layout(self : Page, line : Int32) -> @text.TextLayout {
  // 在下一帧绘制前可能同时收到输入法事件和光标移动按键。
  if self.revision != self.doc.revision() {
    self.rows.clear()
    self.revision = self.doc.revision()
  }
  if self.rows.get(line) is Some(layout) {
    return layout
  }
  let doc = self.doc
  let width = self.width
  let text = doc.text()[doc.line_start(line):doc.line_end(line)].to_owned()
  let layout = self.system.layout(text, self.style, wrap_width?=width)
  self.rows[line] = layout
  layout
}

///|
fn Page::height(self : Page, line : Int32) -> Float {
  if self.width is None {
    self.style.line_height
  } else {
    self.layout(line).height().max(self.style.line_height)
  }
}

///|
fn Page::position(self : Page) -> (Int32, Float, Float) {
  let line = self.doc.line_of(self.doc.cursor())
  let (x, y) = self
    .layout(line)
    .position_for_index(self.doc.cursor() - self.doc.line_start(line))
  (line, x, y)
}

///|
fn Page::index(self : Page, line : Int32, x : Float, y : Float) -> Int32 {
  let mut at = line
  let mut dy = y
  while dy < 0 && at > 1 {
    at -= 1
    dy += self.height(at)
  }
  if dy < 0 {
    return 0
  }
  while dy >= self.height(at) {
    if at == self.doc.line_count() {
      return self.doc.text().length()
    }
    dy -= self.height(at)
    at += 1
  }
  self.doc.line_start(at) + self.layout(at).index_for_position(x, dy)
}

///|
fn Editor::index(self : Editor, page : Page, pos : @ui.Point) -> Int32 {
  page.index(
    self.first.min(page.doc.line_count()),
    pos.x - page.bounds.x + self.scroll_x,
    pos.y - page.bounds.y + self.inset,
  )
}

///|
fn Editor::normalize_scroll(self : Editor, p : Page) -> Unit {
  let last = p.doc.line_count()
  self.first = self.first.min(last)
  while self.inset >= p.height(self.first) && self.first < last {
    self.inset -= p.height(self.first)
    self.first += 1
  }
  let mut bottom = -self.inset
  let mut line = self.first
  while line <= last && bottom < p.bounds.height {
    bottom += p.height(line)
    line += 1
  }
  if bottom < p.bounds.height {
    self.inset -= p.bounds.height - bottom
  }
  while self.inset < 0 && self.first > 1 {
    self.first -= 1
    self.inset += p.height(self.first)
  }
  self.inset = self.inset.max(0)
}

///|
/// 内容移动 `(dx, dy)`，返回画面有没有动。到头了不必重画，触屏的惯性也据此停下。
fn Editor::scroll_by(self : Editor, dx : Float, dy : Float) -> Bool {
  guard self.page is Some(p) else { return false }
  let (first, inset, x) = (self.first, self.inset, self.scroll_x)
  self.reveal = false
  self.scroll_x = (x - dx).clamp(min=0, max=self.max_scroll_x)
  self.inset -= dy
  self.normalize_scroll(p)
  // 到底时按行高重新算出的位置有舍入误差
  self.first != first ||
  (self.inset - inset).abs() > 0.01 ||
  (self.scroll_x - x).abs() > 0.01
}

///|
fn Editor::scroll(self : Editor, p : Page) -> Unit {
  let bounds = p.bounds
  let height = p.style.line_height
  let last = p.doc.line_count()
  self.first = self.first.min(last)
  if self.reveal {
    let (line, x, y) = p.position()
    let mut top = -self.inset
    let mut i = self.first
    while i < line && top < bounds.height {
      top += p.height(i)
      i += 1
    }
    if line < self.first || top + y < 0 {
      self.first = line
      self.inset = y
    } else if top + y + height > bounds.height {
      self.first = line
      self.inset = y + height - bounds.height
    }
    if x < self.scroll_x {
      self.scroll_x = x
    }
    if x + 3 > self.scroll_x + bounds.width {
      self.scroll_x = x + 3 - bounds.width
    }
    self.reveal = false
  }
  self.normalize_scroll(p)
  let mut widest = 0.0F
  let mut top = -self.inset
  let mut line = self.first
  while line <= last && top < bounds.height {
    widest = widest.max(p.layout(line).width())
    top += p.height(line)
    line += 1
  }
  self.max_scroll_x = if p.width is Some(_) {
    0
  } else {
    (widest + 3 - bounds.width).max(0)
  }
  self.scroll_x = self.scroll_x.clamp(min=0, max=self.max_scroll_x)
}

///|
fn Editor::vertical(self : Editor, key : String, selecting : Bool) -> Unit {
  guard self.page is Some(p) else { return }
  let (line, x, y) = p.position()
  let goal = self.goal.unwrap_or(x)
  let height = p.style.line_height
  let step = if key == "pageup" || key == "pagedown" {
    (p.bounds.height - height).max(height)
  } else {
    height
  }
  let dy = if key == "up" || key == "pageup" { -step } else { step }
  self.doc.move_to(p.index(line, goal, y + dy + height * 0.5), selecting~)
  self.goal = Some(goal)
}
