// 表单的布局，移植自 gpui-kit 的 `form/form.rs`、`form/field.rs`（Apache-2.0）：一组字段，
// 每个字段是“标签 + 控件 + 说明或错误”，可以标签在控件上面（默认）或左边，可以分栏，
// 底部有一个靠终点边的页脚放按钮。校验规则、值的保存和提交在 `form_state.mbt`
// （`FormState`），两部分可以单独用：`Form`、`FormField` 只管排版，错误由调用方传给
// `FormField::error`，或者由 `FormState::field` 带上（文字按所在位置的语言画）。
//
// 字段：标签前面可以带必填星号（`required`），说明和错误占同一个位置——有错误时错误
// 取代说明，用危险色、带图标，不只靠颜色表示。
//
// 与 gpui-kit 的不同：
//
// - 没有网格，分栏用“一行放 `columns` 栏、字段按 `col_span` 占栏”的横排实现：每行
//   平分宽度，字段按栏数等比例伸展，放不满一行的最后一行不会拉伸到整行（字段仍按
//   栏宽对齐）；没有 `col_start`、`col_end`；
// - 标签宽度默认 140，只在标签在左边时生效；
// - 读屏：表单是 `Form`；每个字段是 `Div::a11y_field`，标签给名字，必填、无效、说明或错误文字
//   由里面的控件报——焦点在输入框上就能听到“必填”和错误原因。控件没有自己的名字时用标签当
//   名字；字段里不止一个控件，或控件自己有名字时，字段是以标签命名的 `Group`。必填的星号只是
//   装饰，读屏跳过。`FormState::submit` 没通过时向读屏公告出错的字段数和第一条错误；
// - 字段要用 `FormField::new(id)` 给编号（交互状态按它保存）；用 `FormState::field(name)`
//   创建时编号就是字段名。

///|
/// 一个表单字段。
pub struct FormField {
  priv id : String
  priv mut label : @ui.AnyElement?
  priv mut label_indent : Bool
  priv mut description : @ui.AnyElement?
  priv mut error : FormError?
  priv mut visible : Bool
  priv mut required : Bool
  priv mut align : FormAlign?
  priv mut col_span : Int32
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 控件在标签那一行里的纵向对齐。
#derive(Eq, Debug)
pub(all) enum FormAlign {
  Start
  Center
  End
}

///|
/// 新建字段。`id` 在同一个表单里要唯一。
pub fn FormField::new(id : String) -> FormField {
  {
    id,
    label: None,
    label_indent: true,
    description: None,
    error: None,
    visible: true,
    required: false,
    align: None,
    col_span: 1,
    children: [],
    refine: None,
  }
}

///|
/// 标签，文字或任意元素。
pub fn[E : @ui.IntoElement] FormField::label(
  self : FormField,
  label : E,
) -> FormField {
  self.label = Some(label.into_any())
  self
}

///|
/// 没有标签的字段在标签在左边的表单里，默认让出标签的宽度，控件和别的字段的控件对齐；
/// 设成 `false` 时控件贴着表单的起点边。有标签的字段总是显示标签，不受它影响。
pub fn FormField::label_indent(self : FormField, indent : Bool) -> FormField {
  self.label_indent = indent
  self
}

///|
/// 说明（控件下面的小字），文字或任意元素；有错误时被错误取代。
pub fn[E : @ui.IntoElement] FormField::description(
  self : FormField,
  description : E,
) -> FormField {
  self.description = Some(description.into_any())
  self
}

///|
/// 校验错误，比如“请输入有效的邮箱地址”。只在值无效时给，`None` 不显示。错误取代说明，
/// 用危险色、带图标。
pub fn FormField::error(self : FormField, error : String?) -> FormField {
  self.error = error.map(message => Message(message))
  self
}

///|
/// 是否显示，默认显示。不显示的字段不占位置。
pub fn FormField::visible(self : FormField, visible : Bool) -> FormField {
  self.visible = visible
  self
}

///|
/// 必填：标签后面加危险色的星号。
pub fn FormField::required(self : FormField, required : Bool) -> FormField {
  self.required = required
  self
}

///|
/// 控件在标签那一行里的纵向对齐，默认靠上。
pub fn FormField::align(self : FormField, align : FormAlign) -> FormField {
  self.align = Some(align)
  self
}

///|
/// 在分栏的表单里占几栏，默认 1。
pub fn FormField::col_span(self : FormField, span : Int32) -> FormField {
  self.col_span = span.max(1)
  self
}

///|
/// 控件，可以加多个。
pub fn[E : @ui.IntoElement] FormField::child(
  self : FormField,
  child : E,
) -> FormField {
  self.children.push(child.into_any())
  self
}

///|
/// 在字段自己的样式之后再追加样式。
pub fn FormField::refine(
  self : FormField,
  f : (@ui.Div) -> @ui.Div,
) -> FormField {
  self.refine = Some(f)
  self
}

///|
/// 表单里所有字段共用的排版设置。
priv struct FormProps {
  size : Size
  vertical : Bool
  label_width : Float
  label_text_size : Float?
}

///|
/// 画一个字段：上面一行是“标签 + 控件”，下面一行是说明或错误（标签在左边时让出标签的宽度）。
fn FormField::render_field(
  self : FormField,
  props : FormProps,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  let recording = window.accessibility_recording()
  let theme = Theme::global()
  let c = theme.colors
  let vertical = props.vertical
  let has_label = self.label is Some(_) || self.label_indent
  let row = fn() {
    if vertical {
      v_flex()
    } else {
      h_flex().flex_row_dir(app)
    }
  }
  let gap : Float = match props.size {
    Large => 8.0
    _ => 4.0
  }
  let inner_gap = if vertical { gap / 2.0 } else { gap }
  let main = row().id(self.id).gap(inner_gap)
  match self.align {
    Some(Start) => main.items_start() |> ignore
    Some(Center) => main.items_center() |> ignore
    Some(End) => main.items_end() |> ignore
    None => ()
  }
  // 标签。标签在左边时占固定宽度，让各行的控件对齐
  let label_slot = fn() {
    let slot = @ui.div().flex_none()
    if !vertical {
      slot.w(props.label_width) |> ignore
    }
    slot
  }
  if has_label {
    let label = label_slot()
      .text_size(props.label_text_size.unwrap_or(rem(0.875)))
      .font_weight(500)
    if self.label is Some(element) {
      let text = @ui.div().overflow_hidden().child(element)
      if recording {
        text.id("\{self.id}-label").a11y_role(Label) |> ignore
      }
      let line = h_flex().flex_row_dir(app).gap(4.0).child(text)
      if self.required {
        let star = @ui.div().text_color(text_tint(c.danger)).child("*")
        if recording {
          star.a11y_exclude() |> ignore
        }
        line.child(star) |> ignore
      }
      label.child(line) |> ignore
    }
    main.child(label) |> ignore
  }
  main.child(@ui.div().w_full().flex_1().min_w(0.0).children(self.children))
  |> ignore
  // 说明或错误
  let note = row().gap(inner_gap)
  if has_label && !vertical {
    note.child(label_slot()) |> ignore
  }
  let note_id = "\{self.id}-note"
  match self.error {
    Some(error) => {
      let text = @ui.div().min_w(0.0).child(error.text(window.locale()))
      if recording {
        text.id(note_id).a11y_role(Label) |> ignore
      }
      note.child(
        h_flex()
        .flex_row_dir(app)
        .min_w(0.0)
        .gap(4.0)
        .text_size(rem(0.75))
        .text_color(text_tint(c.danger))
        .child(@icons.icon(CircleX).size(rem(0.75)).decorative())
        .child(text),
      )
      |> ignore
    }
    None =>
      match self.description {
        Some(description) => {
          let text = @ui.div()
            .min_w(0.0)
            .text_size(rem(0.75))
            .text_color(c.muted_foreground)
            .child(description)
          if recording {
            text.id(note_id).a11y_role(Label) |> ignore
          }
          note.child(text) |> ignore
        }
        None => ()
      }
  }
  let root = v_flex().flex_1().min_w(0.0).gap(gap / 2.0)
  root.style().flex_grow = Float::from_int(self.col_span)
  if recording {
    root.id("\{self.id}-field").a11y_role(Group).a11y_field() |> ignore
    if self.label is Some(_) {
      root.a11y_labelled_by(["\{self.id}-label"]) |> ignore
    }
    if self.required {
      root.a11y_required() |> ignore
    }
    if self.error is Some(_) {
      root.a11y_invalid() |> ignore
    }
    if self.error is Some(_) || self.description is Some(_) {
      root.a11y_described_by([note_id]) |> ignore
    }
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.child(main) |> ignore
  if self.error is Some(_) || self.description is Some(_) {
    root.child(note) |> ignore
  }
  root.into_any()
}

///|
/// 表单：一组字段加页脚。
///
/// ```mbt nocheck
/// Form::new()
///   .label_layout(Horizontal)
///   .child(FormField::new("name").label("名字").required(true).child(input))
///   .footer(Button::new("save").label("保存").primary())
/// ```
pub struct Form {
  priv fields : Array[FormField]
  priv mut footer : @ui.AnyElement?
  priv mut size : Size
  priv mut vertical : Bool
  priv mut columns : Int32
  priv mut label_width : Float
  priv mut label_text_size : Float?
  priv mut state : @ui.Entity[FormState]?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建表单：单栏，标签在控件上面。
pub fn Form::new() -> Form {
  {
    fields: [],
    footer: None,
    size: Medium,
    vertical: true,
    columns: 1,
    label_width: 140.0,
    label_text_size: None,
    state: None,
    refine: None,
  }
}

///|
/// 标签在控件左边的表单。
pub fn Form::horizontal() -> Form {
  Form::new().label_layout(Horizontal)
}

///|
/// 标签在控件上面的表单（默认）。
pub fn Form::vertical() -> Form {
  Form::new().label_layout(Vertical)
}

///|
/// 标签和控件的排布：`Vertical`（默认）标签在上，`Horizontal` 标签在左。不改变分栏。
pub fn Form::label_layout(self : Form, layout : @ui.Axis) -> Form {
  self.vertical = layout is Vertical
  self
}

///|
/// 标签在左边时标签的宽度，默认 140。
pub fn Form::label_width(self : Form, width : Float) -> Form {
  self.label_width = width
  self
}

///|
/// 标签的字号，默认 0.875rem。
pub fn Form::label_text_size(self : Form, size : Float) -> Form {
  self.label_text_size = Some(size)
  self
}

///|
/// 分几栏，默认 1。
pub fn Form::columns(self : Form, columns : Int32) -> Form {
  self.columns = columns.max(1)
  self
}

///|
pub fn Form::with_size(self : Form, size : Size) -> Form {
  self.size = size
  self
}

///|
pub fn Form::small(self : Form) -> Form {
  self.with_size(Small)
}

///|
pub fn Form::large(self : Form) -> Form {
  self.with_size(Large)
}

///|
pub fn Form::child(self : Form, field : FormField) -> Form {
  self.fields.push(field)
  self
}

///|
pub fn Form::children(self : Form, fields : Array[FormField]) -> Form {
  self.fields.append(fields)
  self
}

///|
/// 页脚：所有字段之后的整行，内容靠终点边，放提交、取消按钮。再调用一次换掉它；没设置
/// 就没有页脚这一行。
pub fn[E : @ui.IntoElement] Form::footer(self : Form, footer : E) -> Form {
  self.footer = Some(footer.into_any())
  self
}

///|
/// 关联表单状态：焦点在表单里时按回车提交（按键由 `setup` 登记）。
pub fn Form::state(self : Form, state : @ui.Entity[FormState]) -> Form {
  self.state = Some(state)
  self
}

///|
/// 在表单自己的样式之后再追加样式（内边距、间距）。
pub fn Form::refine(self : Form, f : (@ui.Div) -> @ui.Div) -> Form {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Form with fn into_any(self) {
  @ui.component(self)
}

///|
/// 表单的按键：焦点在关联了状态的表单里时回车提交。
pub fn form_bindings() -> Array[@ui.KeyBinding] {
  [@ui.KeyBinding::new("enter", confirm, context="KitForm")]
}

///|
pub impl @ui.RenderOnce for Form with fn render(self, window, app) {
  let gap : Float = match self.size {
    XSmall | Small => 6.0
    Large => 12.0
    _ => 8.0
  }
  let props : FormProps = {
    size: self.size,
    vertical: self.vertical,
    label_width: self.label_width,
    label_text_size: self.label_text_size,
  }
  let root = v_flex().w_full().gap_y(gap)
  if self.state is Some(_) {
    root.key_context("KitForm") |> ignore
  }
  if window.accessibility_recording() {
    root.a11y_role(Form) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if self.state is Some(state) {
    root.on_action(confirm, (window, app) => {
      state.update(app, (s, cx) => s.submit(window, cx)) |> ignore
    })
    |> ignore
  }
  // 按栏数排行：一行放满 `columns` 栏就换行，没显示的字段不占栏
  let mut line : @ui.Div? = None
  let mut used = 0
  for field in self.fields {
    if !field.visible {
      continue
    }
    let span = field.col_span.min(self.columns)
    if used + span > self.columns {
      if line is Some(done) {
        root.child(done) |> ignore
      }
      line = None
      used = 0
    }
    let current = match line {
      Some(current) => current
      None => {
        let created = h_flex().flex_row_dir(app).items_start().gap_x(gap * 3.0)
        line = Some(created)
        created
      }
    }
    current.child(field.render_field(props, window, app)) |> ignore
    used += span
    if used >= self.columns {
      root.child(current) |> ignore
      line = None
      used = 0
    }
  }
  if line is Some(done) {
    // 最后一行没放满：补空位，字段仍按栏宽对齐
    for _ in used..<self.columns {
      done.child(@ui.div().flex_1().min_w(0.0)) |> ignore
    }
    root.child(done) |> ignore
  }
  if self.footer is Some(footer) {
    root.child(
      h_flex().flex_row_dir(app).min_w(0.0).justify_flex_end().child(footer),
    )
    |> ignore
  }
  root.into_any()
}
