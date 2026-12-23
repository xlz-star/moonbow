// 文本框的读屏名字：`set_a11y_label` 直接给名字，`set_a11y_labelled_by` 引用标签元素。

///|
struct LabelledInputs {
  by_label : @ui.Entity[@ui.TextInput]
  by_reference : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for LabelledInputs with fn render(self, _window, _cx) {
  @ui.div()
  .w(300.0)
  .flex_col()
  .child(@ui.div().id("email-label").a11y_role(Label).child("邮箱"))
  .child(self.by_label)
  .child(self.by_reference)
  .into_any()
}

///|
test "文本框：名字来自显式的名字或引用的标签元素，和占位文字、值无关；去掉后名字消失" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let by_label = app.new_entity(cx => @ui.TextInput::new(cx))
  let by_reference = app.new_entity(cx => @ui.TextInput::new(cx))
  by_label.update(app, (input, cx) => input.set_a11y_label(Some("姓名"), cx))
  by_reference.update(app, (input, cx) => {
    input.set_a11y_labelled_by(["email-label"], cx)
  })
  window.set_root(
    app.new_entity(_ => LabelledInputs::{ by_label, by_reference, }),
  )
  let sub = window.retain_accessibility()
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let inputs = window.accessibility_nodes().filter(e => e.1.role() == TextInput)
  assert_eq(inputs.length(), 2)
  assert_eq(inputs[0].1.label(), Some("姓名"))
  assert_eq(inputs[0].1.labelled_by(), [])
  assert_eq(inputs[1].1.label(), None)
  // 引用解析成标签元素的节点，读屏读出它的文字
  let targets = inputs[1].1.labelled_by()
  assert_eq(targets.length(), 1)
  assert_eq(
    window.accessibility_node(targets[0]).unwrap().value(),
    Some("邮箱"),
  )
  // 用读屏设了值，名字不变
  assert_true(
    window.perform_accessibility_action(
      inputs[1].0,
      @ui.AccessAction::SetValue,
      data=Value("a@b.c"),
    ),
  )
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let again = window.accessibility_nodes().filter(e => e.1.role() == TextInput)
  assert_eq(again[1].1.value(), Some("a@b.c"))
  assert_eq(again[1].1.labelled_by(), targets)
  // 去掉名字：节点上不再有
  by_label.update(app, (input, cx) => input.set_a11y_label(None, cx))
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let removed = window
    .accessibility_nodes()
    .filter(e => e.1.role() == TextInput)
  assert_eq(removed[0].1.label(), None)
  sub.unsubscribe()
}
