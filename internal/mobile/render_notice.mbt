// 从来没有画出过画面时的提示。应用商店按清单里的图形版本过滤设备，拦不住侧载和模拟器：驱动创建失败时
// 用户只会看到空白页，要由宿主说明原因。画出过一次之后再出错，画面还在，只静默重试。

///|
/// 一个进程一份，由 `Host` 持有。
priv struct RenderNotice {
  /// 成功呈现过
  mut presented : Bool
  /// 宿主正显示着提示
  mut shown : Bool
}

///|
fn RenderNotice::new() -> RenderNotice {
  { presented: false, shown: false, }
}

///|
/// 立即重建也失败了，和 `on_render_error` 同一时机。
fn RenderNotice::fail(self : RenderNotice) -> Unit {
  if !self.presented {
    self.show(true)
  }
}

///|
/// 成功呈现了一帧。
fn RenderNotice::present(self : RenderNotice) -> Unit {
  self.presented = true
  self.show(false)
}

///|
/// 窗口断开了，提示由宿主随窗口一起关掉。新窗口上仍画不出来时再通知一次。
fn RenderNotice::detach(self : RenderNotice) -> Unit {
  self.shown = false
}

///|
fn RenderNotice::show(self : RenderNotice, shown : Bool) -> Unit {
  if self.shown == shown {
    return
  }
  self.shown = shown
  if sinks.render_unavailable is Some(sink) {
    sink(shown)
  }
}
