// 输入框的触屏选择：长按选词、选择手柄和编辑菜单，见 `touch_selection.mbt`。

///|
fn TextInput::touch_key(self : TextInput) -> String {
  "input-\{self.focus.id}"
}

///|
/// 长按（或触屏双击）：选中 `position` 处的词并显示手柄和菜单。密码框选中
/// 全部文字，词边界对圆点没有意义。点在空白处（没有词）时只放光标，菜单显示
/// 粘贴、全选。
fn TextInput::touch_select(
  self : TextInput,
  window : Window,
  input : Entity[TextInput],
  position : Point?,
  cx : Context[TextInput],
) -> Unit {
  window.focus(self.focus.id)
  let index = position.map(point => self.index_for_mouse(point))
  if self.marked is Some(_) {
    self.accept_composition(cx)
    self.last_edit = None
    window.reset_ime()
  }
  if position is Some(point) && index is Some(index) {
    let index = index.min(self.content.length())
    let length = self.content.length()
    // 点在行尾的空白处（文字之外）：只放光标
    let beyond = self.layout is Some(_) &&
      (index == length || self.content.code_unit_at(index).to_int() == 10) &&
      point.x - self.caret_bounds(index).x > 6.0
    let range = if self.keyboard.keyboard_type is Password {
      (0, length)
    } else if beyond {
      (index, index)
    } else {
      word_range_at(self.content, index)
    }
    self.selected = if self.content.is_empty() { (0, 0) } else { range }
    self.reversed = false
    self.last_edit = None
    self.changed(cx)
  }
  window.begin_touch_selection(TextInput::touch_owner(input, window, cx.app()))
}

///|
/// 在输入框里操作选区的接口。几何都换算成窗口坐标：输入框在有变换的元素里时
/// （`Window::with_transform`），登记时的变换一并带上。
fn TextInput::touch_owner(
  input : Entity[TextInput],
  window : Window,
  app : App,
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
  let state = input.read(app)
  let mask = window.content_mask().bounds
  {
    key: state.touch_key(),
    range: () => input.read(app).selected,
    set_range: range => {
      input.update(app, (this, cx) => {
        let selection = this.clamp_range(range)
        if selection != this.selected {
          this.selected = selection
          this.reversed = false
          this.last_edit = None
          this.changed(cx)
        }
      })
    },
    text_length: () => input.read(app).content.length(),
    index_at: p => input.read(app).index_for_mouse(to_local(p)),
    caret_at: index => to_window(input.read(app).caret_bounds(index)),
    range_rects: () => {
      let this = input.read(app)
      let (start, end) = this.selected
      match this.layout {
        Some(layout) if start != end => {
          let origin_x = this.bounds.x + this.offset_x
          let origin_y = this.bounds.y - this.scroll_y
          layout
          .range_bounds(
            this.display_index(start, start=true),
            this.display_index(end),
          )
          .map(r => {
            to_window(
              @scene.Bounds::new(
                origin_x + r.x,
                origin_y + r.y,
                r.width,
                r.height,
              ),
            )
          })
        }
        _ => []
      }
    },
    visible: to_window(state.bounds.intersect(mask)),
    editable: true,
    secure: state.keyboard.keyboard_type is Password,
    accent: state.style.caret_color,
    cut: () => input.update(app, (this, cx) => this.cut(cx)),
    copy: () => input.update(app, (this, cx) => this.copy(window, cx)),
    paste: () => input.update(app, (this, cx) => this.paste(cx)),
    select_word: () => {
      input.update(app, (this, cx) => {
        this.select_word_at(this.cursor_offset(), cx)
      })
    },
  }
}
