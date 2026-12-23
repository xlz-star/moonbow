///|
/// 待办窗口的逻辑尺寸。
pub let todo_width : Float = 480.0

///|
pub let todo_height : Float = 560.0

///|
pub let add_todo : @ui.Action = @ui.action("todo::add")

///|
/// 待办的按键：输入框里按回车添加。
pub fn bind_todo_keys(app : @ui.App) -> Unit {
  app.bind_keys([@ui.KeyBinding::new("enter", add_todo, context="Todo")])
}

///|
priv struct TodoItem {
  text : String
  mut done : Bool
}

///|
/// 待办视图：输入框 + 添加按钮 + 可勾选、可删除的列表。
struct Todo {
  input : @ui.Entity[@ui.TextInput]
  items : Array[TodoItem]
  scroll : @ui.ScrollHandle
  touch : Bool
  paste : ((@ui.Window, @ui.Entity[@ui.TextInput]) -> Unit)?
}

///|
pub fn Todo::new(cx : @ui.Context[Todo]) -> Todo {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="要做什么？回车添加")
    }),
    items: [],
    scroll: @ui.ScrollHandle::new(),
    touch: false,
    paste: None,
  }
}

///|
/// 触控示例按需唤起键盘，带三条可操作的示例数据。
pub fn Todo::touch(
  cx : @ui.Context[Todo],
  paste? : (@ui.Window, @ui.Entity[@ui.TextInput]) -> Unit,
) -> Todo {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="添加新待办", style={
        ..@ui.TextInputStyle::default(),
        padding_y: 10.0,
        padding_x: 14.0,
        corner_radius: 12.0,
      })
    }),
    items: [
      { text: "去图书馆还书", done: false, },
      { text: "整理周末的照片", done: false, },
      { text: "给阳台的绿植浇水", done: true, },
    ],
    scroll: @ui.ScrollHandle::new(),
    touch: true,
    paste,
  }
}

///|
pub fn Todo::input(self : Todo) -> @ui.Entity[@ui.TextInput] {
  self.input
}

///|
/// 每一项的 (文字, 是否已完成)。
pub fn Todo::items(self : Todo) -> Array[(String, Bool)] {
  self.items.map(item => (item.text, item.done))
}

///|
/// 把输入框里的文字加成一项并清空输入框；只有空白时不添加。
pub fn Todo::add(self : Todo, cx : @ui.Context[Todo]) -> Unit {
  let app = cx.app()
  let text = self.input.read(app).text().trim().to_owned()
  guard !text.is_empty() else { return }
  self.items.push({ text, done: false, })
  self.input.update(app, (input, cx) => input.set_text("", cx))
  cx.notify()
}

///|
pub fn Todo::toggle(self : Todo, index : Int32, cx : @ui.Context[Todo]) -> Unit {
  self.items[index].done = !self.items[index].done
  cx.notify()
}

///|
pub fn Todo::remove(self : Todo, index : Int32, cx : @ui.Context[Todo]) -> Unit {
  self.items.remove(index) |> ignore
  cx.notify()
}

///|
pub impl @ui.Render for Todo with fn render(self, window, cx) {
  // 桌面打开窗口就能直接输入，手机上轻点输入框再显示键盘。
  if !self.touch && window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let list = self.render_list(cx)
  let remaining = self.items.iter().filter(item => !item.done).count()
  if self.touch {
    return self.touch_view(window, cx, list, remaining)
  }
  @ui.div()
  .size_full()
  .flex_col()
  .gap(16.0)
  .p(24.0)
  .bg(@scene.rgb(0xF8FAFCU))
  .text_color(@scene.rgb(0x0F172AU))
  .key_context("Todo")
  .on_action(add_todo, cx.handler((this, _, cx) => this.add(cx)))
  .child(@ui.div().text_size(24.0).font_weight(700).child("待办 Todos"))
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .child(@ui.div().flex_1().child(self.input))
    .child(
      @ui.div()
      .id("add")
      .px(16.0)
      .py(7.0)
      .rounded(8.0)
      .bg(@scene.rgb(0x2563EBU))
      .hover(s => s.bg(@scene.rgb(0x1D4ED8U)))
      .active(s => s.bg(@scene.rgb(0x1E40AFU)))
      .text_color(@scene.rgb(0xFFFFFFU))
      .font_weight(600)
      .cursor_pointer()
      .on_click(cx.listener((this, _, _, cx) => this.add(cx)))
      .child("添加"),
    ),
  )
  .child(list)
  .child(
    @ui.div()
    .text_size(12.0)
    .text_color(@scene.rgb(0x64748BU))
    .child("\{remaining} 项未完成 · 共 \{self.items.length()} 项"),
  )
  .into_any()
}

///|
fn Todo::render_list(self : Todo, cx : @ui.Context[Todo]) -> @ui.AnyElement {
  let list = @ui.div().flex_1().min_h(0.0)
  if self.touch && !self.items.is_empty() {
    // 每行 56 点，另留 8 点间距。滚动时只构建可见行。
    let items = self.items
    return @ui.uniform_list(list, self.scroll, items.length(), 64.0, (
      start,
      end,
    ) => {
      Array::makei(end - start, offset => {
        let i = start + offset
        todo_row(i, items[i], cx, true).h(56.0).w_full()
      })
    })
  }
  list.flex_col().gap(8.0).overflow_y_scroll(self.scroll) |> ignore
  for i, item in self.items {
    list.child(todo_row(i, item, cx, self.touch)) |> ignore
  }
  if self.items.is_empty() {
    list.child(
      @ui.div()
      .py(24.0)
      .flex_row()
      .justify_center()
      .text_color(@scene.rgb(0x94A3B8U))
      .child("还没有待办，在上面输入一项"),
    )
    |> ignore
  }
  list.into_any()
}

///|
fn Todo::touch_view(
  self : Todo,
  window : @ui.Window,
  cx : @ui.Context[Todo],
  list : @ui.AnyElement,
  remaining : Int32,
) -> @ui.AnyElement {
  let (width, height) = window.viewport_size()
  let compact = height < 300.0
  let sheet = @ui.div()
    .size_full()
    .max_w(640.0)
    .flex_col()
    .px(if width < 360.0 { 14.0 } else { 22.0 })
    .py(if compact { 6.0 } else { 20.0 })
    .gap(if compact { 8.0 } else { 18.0 })
    .text_size(16.0)
    .text_color(@scene.rgb(0x0F172AU))
    .key_context("Todo")
    .on_action(add_todo, cx.handler((this, _, cx) => this.add(cx)))
  if !compact {
    sheet.child(
      @ui.div()
      .flex_row()
      .items_center()
      .justify_between()
      .child(@ui.div().text_size(28.0).font_weight(700).child("待办事项"))
      .child(
        @ui.div()
        .text_size(14.0)
        .text_color(@scene.rgb(0x475569U))
        .child("\{remaining} 项未完成"),
      ),
    )
    |> ignore
  }
  let editor = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(10.0)
    .child(@ui.div().flex_1().min_w(0.0).line_height(22.0).child(self.input))
  if self.paste is Some(paste) {
    let input = self.input
    editor.child(
      @ui.div()
      .id("paste")
      .flex_none()
      .h(44.0)
      .px(8.0)
      .flex_row()
      .items_center()
      .text_color(@scene.rgb(0x1D4ED8U))
      .on_mouse_down(Left, (_, window, _) => window.prevent_default())
      .on_click((_, window, _) => paste(window, input))
      .child("粘贴"),
    )
    |> ignore
  }
  editor.child(
    @ui.div()
    .id("add")
    .flex_none()
    .h(44.0)
    .px(18.0)
    .rounded(12.0)
    .flex_row()
    .items_center()
    .bg(@scene.rgb(0x2563EBU))
    .text_color(@scene.rgb(0xFFFFFFU))
    .font_weight(600)
    // 焦点留在输入框，软键盘不收，可以接着输入下一项
    .on_mouse_down(Left, (_, window, _) => window.prevent_default())
    .on_click(cx.listener((this, _, _, cx) => this.add(cx)))
    .child("添加"),
  )
  |> ignore
  sheet.child(editor).child(list) |> ignore
  @ui.div()
  .size_full()
  .flex_col()
  .items_center()
  .bg(@scene.rgb(0xF8FAFCU))
  .on_mouse_down(Left, (_, window, _) => {
    if !window.default_prevented() {
      window.blur()
    }
  })
  .child(sheet)
  .into_any()
}

///|
fn todo_row(
  i : Int32,
  item : TodoItem,
  cx : @ui.Context[Todo],
  touch : Bool,
) -> @ui.Div {
  let green = @scene.rgb(0x16A34AU)
  let check = @ui.div()
    .id("check-box")
    .size(20.0)
    .flex_none()
    .rounded(5.0)
    .border(2.0)
    .flex_row()
    .items_center()
    .justify_center()
  if item.done {
    check
    .bg(green)
    .border_color(green)
    .text_size(12.0)
    .text_color(@scene.rgb(0xFFFFFFU))
    .child("✓")
    |> ignore
  } else {
    check
    .bg(@scene.rgb(0xFFFFFFU))
    .border_color(@scene.rgb(0xCBD5E1U))
    .hover(s => s.border_color(@scene.rgb(0x94A3B8U)))
    |> ignore
  }
  let target = if touch {
    @ui.div()
    .flex_none()
    .size(44.0)
    .flex_row()
    .items_center()
    .justify_center()
    .child(check)
  } else {
    check
  }
  let label = @ui.div().flex_1().min_w(0.0)
  if touch {
    label.truncate() |> ignore
  }
  @ui.div()
  .id("todo-\{i}")
  .flex_none()
  .flex_row()
  .items_center()
  .gap(if touch { 4.0 } else { 12.0 })
  .px(if touch { 6.0 } else { 12.0 })
  .py(if touch { 6.0 } else { 10.0 })
  .rounded(if touch { 12.0 } else { 8.0 })
  .bg(@scene.rgb(0xFFFFFFU))
  .shadow_sm()
  .child(
    target
    .id("check")
    .a11y_role(CheckBox)
    .a11y_label(item.text)
    .a11y_checked(item.done)
    .cursor_pointer()
    .on_click(cx.listener((this, _, _, cx) => this.toggle(i, cx))),
  )
  .child(
    label
    .text_color(
      if item.done {
        @scene.rgb(0x94A3B8U)
      } else {
        @scene.rgb(0x0F172AU)
      },
    )
    .child(item.text),
  )
  .child(
    @ui.div()
    .id("remove")
    .a11y_label("删除 \{item.text}")
    .px(8.0)
    .flex_none()
    .py(if touch { 12.0 } else { 2.0 })
    .rounded(6.0)
    .text_size(if touch { 15.0 } else { 12.0 })
    .text_color(@scene.rgb(if touch { 0xB91C1CU } else { 0x94A3B8U }))
    .hover(s => s.bg(@scene.rgb(0xFEE2E2U)))
    .cursor_pointer()
    .on_click(cx.listener((this, _, _, cx) => this.remove(i, cx)))
    .child("删除"),
  )
}
