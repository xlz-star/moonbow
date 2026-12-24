///|
/// 使用已有输入实体，保留其输入法、撤销历史和校验规则。
/// 按钮和方向键都只发出步长，由调用方根据当前值处理上下界。
pub struct NumberInput {
  priv id : String
  priv input : @ui.Entity[@ui.TextInput]
  priv step : Int32
  priv change : (Int32, @ui.Window, @ui.App) -> Unit
}

///|
pub fn NumberInput::new(
  id : String,
  input : @ui.Entity[@ui.TextInput],
  change : (Int32, @ui.Window, @ui.App) -> Unit,
  step~ : Int32 = 1,
) -> NumberInput {
  { id, input, change, step: step.max(1), }
}

///|
pub fn NumberInput::render(
  self : NumberInput,
  window : @ui.Window,
  size~ : Float = 28,
  separator~ : @scene.Rgba = Theme::global().colors.input,
) -> @ui.Div {
  let focus = self.input.read(window.app()).focus_handle()
  let apply = (delta : Int32, w : @ui.Window, app : @ui.App) => {
    focus.focus(w)
    (self.change)(delta, w, app)
  }
  let recording = window.accessibility_recording()
  let button = (delta : Int32) => {
    let b = @ui.div()
      .id("\{self.id}-\{delta}")
      .flex_none()
      .w(size)
      .h_full()
      .flex_row()
      .items_center()
      .justify_center()
      .cursor_pointer()
      .border_color(separator)
      .hover(s => s.bg(@scene.rgba(0x80808033U)))
      .active(s => s.bg(@scene.rgba(0x80808066U)))
      .on_click((_, w, app) => apply(delta, w, app))
      .child(
        @icons.icon(if delta > 0 { Plus } else { Minus })
        .size(size / 2)
        .decorative(),
      )
    if recording {
      let text = KitStrings::of(window)
      b
      .a11y_role(Button)
      .a11y_label(if delta > 0 { text.increase } else { text.decrease })
      |> ignore
    }
    if delta > 0 {
      b.border_l(1)
    } else {
      b.border_r(1)
    }
  }
  let root = @ui.div()
    .flex_row()
    .items_center()
    .h(fit_text_height(window, size, size * 0.7))
    .min_w(0)
    .overflow_hidden()
    .on_action(@ui.input_up, (w, app) => apply(self.step, w, app))
    .on_action(@ui.input_down, (w, app) => apply(-self.step, w, app))
    .child(button(-self.step))
    .child(@ui.div().flex_1().min_w(0).child(self.input))
    .child(button(self.step))
  if recording {
    // 一组：减少按钮、输入框、增加按钮；读屏的增减动作也走同一份步长
    root
    .a11y_role(Group)
    .a11y_on_increment((w, app) => apply(self.step, w, app))
    .a11y_on_decrement((w, app) => apply(-self.step, w, app))
    |> ignore
  }
  root
}
