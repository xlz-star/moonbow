// 可选文本：给 `text` 元素加上触屏选择（长按选词、手柄、复制菜单），见
// `touch_selection.mbt`。选区只在触屏选择激活期间存在，点到别处就收起；
// 文字只读，菜单里只有复制、选择和全选。目前按左对齐处理选区矩形。

///|
/// 可选的文字元素，见 `Text::selectable`。
struct SelectableText {
  text : Text
  id : String?
  mut key : String
  mut hitbox : HitboxId?
}

///|
/// 让文字可以在触屏上选择：长按选词并显示手柄和菜单，拖动手柄调整范围，菜单
/// 复制选中的文字。`id` 区分同一位置的多段文字；省略时用元素路径加文字内容。
pub fn Text::selectable(self : Text, id? : String) -> SelectableText {
  { text: self, id, key: "", hitbox: None, }
}

///|
pub impl IntoElement for SelectableText with fn into_any(self) {
  AnyElement::new(self)
}

///|
impl Element for SelectableText with fn request_layout(self, window) {
  self.key = match self.id {
    Some(id) => "text-\{id}"
    None => "text-\{window.global_element_id()}#\{self.text.content}"
  }
  Element::request_layout(self.text, window)
}

///|
impl Element for SelectableText with fn prepaint(self, bounds, window) {
  Element::prepaint(self.text, bounds, window)
  self.hitbox = if window.inert {
    None
  } else {
    Some(window.insert_hitbox(bounds))
  }
}

///|
/// 选中范围是 `start` 到 `end` 时，文字里的第 `start` 个 UTF-16 单元到第 `end`
/// 个的矩形，左上角在 `origin`。
fn SelectableText::range_rects(
  self : SelectableText,
  origin : Point,
  start : Int32,
  end : Int32,
) -> Array[@scene.Bounds] {
  match self.text.layout {
    Some(layout) if start != end =>
      layout
      .range_bounds(start, end)
      .map(r => {
        @scene.Bounds::new(origin.x + r.x, origin.y + r.y, r.width, r.height)
      })
    _ => []
  }
}

///|
fn SelectableText::owner(
  self : SelectableText,
  bounds : @scene.Bounds,
  window : Window,
) -> SelectionOwner {
  let transform = window.transform
  let identity = transform.is_identity()
  let inverse = transform.inverse()
  let to_window = (b : @scene.Bounds) => {
    if identity {
      b
    } else {
      transform.map_bounds(b)
    }
  }
  let to_local = (p : Point) => {
    match inverse {
      Some(inv) if !identity => {
        let (x, y) = inv.apply(p.x, p.y)
        { x, y, }
      }
      _ => p
    }
  }
  let key = self.key
  let content = self.text.content
  let origin : Point = { x: bounds.x, y: bounds.y, }
  let mask = window.content_mask().bounds
  let selection = () => {
    match window.touch_sel.text_range {
      Some((k, range)) if k == key => range
      _ => (0, 0)
    }
  }
  {
    key,
    range: selection,
    set_range: range => {
      let len = content.length()
      let start = range.0.clamp(min=0, max=len)
      window.touch_sel.text_range = Some(
        (key, (start, range.1.clamp(min=start, max=len))),
      )
    },
    text_length: () => content.length(),
    index_at: p => {
      match self.text.layout {
        Some(layout) => {
          let q = to_local(p)
          layout
          .index_for_position(q.x - origin.x, q.y - origin.y)
          .min(content.length())
        }
        None => 0
      }
    },
    caret_at: index => {
      match self.text.layout {
        Some(layout) => {
          let (x, y) = layout.position_for_index(index)
          to_window(
            @scene.Bounds::new(
              origin.x + x,
              origin.y + y,
              2.0,
              layout.line_metrics(layout.line_at(y)).1,
            ),
          )
        }
        None => to_window(@scene.Bounds::new(origin.x, origin.y, 2.0, 16.0))
      }
    },
    range_rects: () => {
      let (start, end) = selection()
      self.range_rects(origin, start, end).map(to_window)
    },
    visible: to_window(bounds.intersect(mask)),
    editable: false,
    secure: false,
    accent: @scene.rgb(0x2563EBU),
    cut: () => (),
    copy: () => {
      let (start, end) = selection()
      if start != end {
        window
        .app()
        .write_clipboard(content.clamped_view(start~, end~).to_owned())
      }
    },
    paste: () => (),
    select_word: () => {
      let (start, _) = selection()
      let range = word_range_at(content, start)
      window.touch_sel.text_range = Some((key, range))
    },
  }
}

///|
impl Element for SelectableText with fn paint(self, bounds, window) {
  let t = window.touch_sel
  let active = t.active == Some(self.key)
  // 选区底色在文字下面
  if active && t.text_range is Some((key, (start, end))) && key == self.key {
    for rect in self.range_rects({ x: bounds.x, y: bounds.y, }, start, end) {
      window.paint_quad(rect, background=@scene.rgba(0x2563EB40U))
    }
  }
  Element::paint(self.text, bounds, window)
  if window.inert {
    return
  }
  if active {
    window.register_selection_owner(self.owner(bounds, window))
  }
  guard self.hitbox is Some(hitbox) else { return }
  window.on_mouse_event((event, phase, window, _) => {
    guard phase is Bubble else { return }
    // 手指长按：选词并显示手柄和菜单
    if event is Down(e) &&
      e.button is Right &&
      window.touch_input() &&
      window.is_hovered(hitbox) {
      let owner = self.owner(bounds, window)
      let content = self.text.content
      guard !content.is_empty() else { return }
      let index = (owner.index_at)(e.position)
      window.touch_sel.text_range = Some(
        (self.key, word_range_at(content, index)),
      )
      window.begin_touch_selection(owner)
    }
  })
}
