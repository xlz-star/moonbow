///|
priv struct InertElement(AnyElement)

///|
fn[R] Window::without_input(self : Window, f : () -> R) -> R {
  let previous = self.inert
  self.inert = true
  let result = f()
  self.inert = previous
  result
}

///|
/// 构建只参与布局与绘制的子树。用于录制尚未进入屏幕的页面，不登记命中、
/// 键盘、返回或输入法处理器，也不显示窗口级的延迟弹层。
pub fn Window::inert_element(
  self : Window,
  build : () -> AnyElement,
) -> AnyElement {
  AnyElement::new(InertElement(self.without_input(build)))
}

///|
impl Element for InertElement with fn request_layout(self, window) {
  window.without_input(() => self.0.request_layout(window))
}

///|
impl Element for InertElement with fn prepaint(self, bounds, window) {
  window.without_input(() => self.0.prepaint_offset(bounds, 0, 0, window))
}

///|
impl Element for InertElement with fn paint(self, _bounds, window) {
  window.without_input(() => self.0.paint(window))
}
