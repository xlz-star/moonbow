///|
/// 待办窗口的逻辑尺寸。
pub let todo_width : Float = 480.0

///|
pub let todo_height : Float = 560.0

///|
let add_todo : @ui.Action = @ui.action("todo::add")

///|
/// 待办的按键：输入框里按回车添加。
pub fn setup_todo(app : @ui.App) -> Unit {
  @kit.setup(app)
  app.bind_keys([@ui.KeyBinding::new("enter", add_todo, context="Todo")])
}

///|
/// 在窗口里打开待办。手机上用触屏的尺寸，带几条示例数据。
pub fn mount_todo(window : @ui.Window, app : @ui.App) -> Unit {
  setup_todo(app)
  @kit.Theme::follow_system(window) |> ignore
  window.set_title("待办")
  let touch = @host.IOS || @host.ANDROID || @host.OHOS
  window.set_root(
    app.new_entity(cx => {
      Todo::new(cx, touch~, items=if touch { sample_items } else { [] })
    }),
  )
}

///|
/// 手机上打开时已有的待办：文字和是否完成。
pub let sample_items : Array[(String, Bool)] = [
  ("去图书馆还书", false),
  ("整理周末的照片", false),
  ("给阳台的绿植浇水", true),
]

///|
priv struct TodoItem {
  /// 行的编号跟着这一项走：删掉前面的行，后面的行仍认得出是谁
  id : Int32
  text : String
  mut done : Bool
}

///|
/// 待办视图：输入框、添加按钮，和可勾选、可删除的列表。
struct Todo {
  input : @ui.Entity[@ui.TextInput]
  items : Array[TodoItem]
  mut next_id : Int32
  scroll : @ui.ScrollHandle
  touch : Bool
}

///|
/// `touch` 为真时行和按钮按手指的尺寸来，轻点输入框才唤起键盘。
pub fn Todo::new(
  cx : @ui.Context[Todo],
  touch~ : Bool = false,
  items~ : Array[(String, Bool)] = [],
) -> Todo {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(
        cx,
        placeholder="要做什么？回车添加",
        return_key=Done,
        style_fn=() => @kit.input_style(size=if touch { Large } else { Medium }),
      )
    }),
    items: items.mapi((id, item) => { id, text: item.0, done: item.1, }),
    next_id: items.length(),
    scroll: @ui.ScrollHandle::new(),
    touch,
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
fn Todo::add(self : Todo, cx : @ui.Context[Todo]) -> Unit {
  let app = cx.app()
  let text = self.input.read(app).text().trim().to_owned()
  guard !text.is_empty() else { return }
  self.items.push({ id: self.next_id, text, done: false, })
  self.next_id += 1
  self.input.update(app, (input, cx) => input.set_text("", cx))
  cx.notify()
}

///|
pub impl @ui.Render for Todo with fn render(self, window, cx) {
  let colors = @kit.Theme::global().colors
  window.set_background(colors.background)
  // 桌面打开窗口就能直接输入，手机上轻点输入框再显示键盘。
  if !self.touch && window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let remaining = self.items.iter().filter(item => !item.done).count()
  let page = @kit.v_flex()
    .size_full()
    .max_w(640.0)
    .p(if self.touch { 20.0 } else { 24.0 })
    .gap(16.0)
  // 键盘弹出后剩不下多少高度，标题让给列表
  if window.viewport_size().1 >= 300.0 {
    page.child(
      @kit.h_flex()
      .items_center()
      .justify_between()
      .child(
        @ui.div()
        .text_size(@kit.rem(1.5))
        .font_weight(700)
        .child("待办 Todos"),
      )
      .child(
        @ui.div()
        .text_size(@kit.rem(0.75))
        .text_color(colors.muted_foreground)
        .child("\{remaining} 项未完成 · 共 \{self.items.length()} 项"),
      ),
    )
    |> ignore
  }
  let add = @kit.Button::new("add")
    .label("添加")
    .primary()
    .on_click(
      cx.handler((this, window, cx) => {
        this.add(cx)
        // 鼠标点按钮会拿走焦点，还给输入框好接着输入；手机上点按钮不影响键盘
        if !this.touch {
          this.input.read(cx.app()).focus_handle().focus(window)
        }
      }),
    )
  if self.touch {
    add.refine(button => button.h(44.0).px(18.0)) |> ignore
  }
  page
  .child(
    @kit.h_flex()
    .gap(8.0)
    .child(@ui.div().flex_1().min_w(0.0).child(self.input))
    .child(add),
  )
  .child(self.list(cx))
  |> ignore
  let root = @kit.v_flex()
    .size_full()
    .items_center()
    .bg(colors.background)
    .text_color(colors.foreground)
    .text_size(@kit.rem(if self.touch { 1.0 } else { 0.875 }))
    .key_context("Todo")
    .on_action(add_todo, cx.handler((this, _, cx) => this.add(cx)))
    .child(page)
  if self.touch {
    // 点空白处收起键盘；点按钮和输入框时它们会拦下默认动作
    root.on_mouse_down(Left, (_, window, _) => {
      if !window.default_prevented() {
        window.blur()
      }
    })
    |> ignore
  }
  root.into_any()
}

///|
/// 待办的列表，每行一样高，只构建看得见的行。
fn Todo::list(self : Todo, cx : @ui.Context[Todo]) -> @ui.AnyElement {
  let list = @ui.div().flex_1().min_h(0.0)
  if self.items.is_empty() {
    return list
      .flex_row()
      .justify_center()
      .pt(24.0)
      .text_color(@kit.Theme::global().colors.muted_foreground)
      .child("还没有待办，在上面输入一项")
      .into_any()
  }
  // 行之间没有间距，每行多算 8 点，画的时候空出来
  let height : Float = if self.touch { 56.0 } else { 40.0 }
  @ui.uniform_list(list, self.scroll, self.items.length(), height + 8.0, (
    start,
    end,
  ) => {
    Array::makei(end - start, offset => {
      self.row(self.items[start + offset], cx).h(height)
    })
  })
}

///|
fn Todo::row(self : Todo, item : TodoItem, cx : @ui.Context[Todo]) -> @ui.Div {
  let theme = @kit.Theme::global()
  let colors = theme.colors
  let text = @ui.div().truncate().child(item.text)
  if item.done {
    text.line_through().text_color(colors.muted_foreground) |> ignore
  }
  let check = @kit.Checkbox::new("check")
    .checked(item.done)
    .child(text)
    // 整行左侧都能点，不用对准小方框
    .refine(check => check.flex_1().min_w(0.0).h_full().items_center())
    .on_click(
      cx.listener((_, done : Bool, _, cx) => {
        item.done = done
        cx.notify()
      }),
    )
  let remove = @kit.Button::new("remove")
    .icon(Trash)
    .a11y_label("删除 \{item.text}")
    .ghost()
    .on_click(
      cx.handler((this, _, cx) => {
        this.items.retain(other => other.id != item.id)
        cx.notify()
      }),
    )
  if self.touch {
    check.large() |> ignore
    remove.refine(button => button.size(44.0)) |> ignore
  }
  @kit.h_flex()
  .id("todo-\{item.id}")
  .w_full()
  .items_center()
  .gap(8.0)
  .pl(12.0)
  .pr(4.0)
  .rounded(theme.radius)
  .border(1.0)
  .border_color(colors.border)
  .child(check)
  .child(remove)
}
