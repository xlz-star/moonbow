// 动画状态的编号和播完回调。
//
// 元素树每帧重建，动画走到哪了要记在窗口里，编号就是查它的键。没有给 `id` 时用
// 调用处的源码位置（与 GPUI 的 `Window::use_state` 相同）：同一处代码每帧得到同一个
// 编号，不同的地方互不干扰。循环里、或同一个组件函数在一个父元素下调用几次时位置
// 相同，要传不同的 `id`，或者给外层元素不同的 `Div::id`。

///|
/// 动画状态在当前元素路径下的编号。
fn motion_id(id : String?, loc : SourceLoc) -> String {
  match id {
    Some(id) => id
    None => loc.to_string()
  }
}

///|
/// 同一帧里两处动画用同一份状态、目标却不同：值会来回跳。每个键只报一次。
fn Window::report_shared_motion(
  self : Window,
  key : String,
  loc : SourceLoc,
) -> Unit {
  if self.shared_motions.contains(key) {
    return
  }
  self.shared_motions.insert(key)
  println(
    "Moonbow: 两个动画在同一帧里共用了一份状态，画面会来回跳（在 \{loc} 调用，状态 \{key}）。循环里或多次调用的组件要传不同的 id，或者给外层元素不同的 .id(...)",
  )
}

///|
/// 本帧画完后调用动画的播完回调；里面可以改状态、`notify`。
fn Window::motion_finished(
  self : Window,
  on_finish : ((Window, App) -> Unit)?,
) -> Unit {
  if on_finish is Some(f) {
    self.app.after_update(() => f(self, self.app))
  }
}
