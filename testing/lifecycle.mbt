// 模拟应用级的事件：生命周期、收到链接、被系统回收以后重新打开。

///|
/// 改变应用的状态，和真机一样按顺序经过中间状态，窗口的前台状态随之变化，再画一帧。只有
/// `Active` 时当前窗口是活动窗口。
pub fn Tester::set_lifecycle(self : Tester, state : @ui.Lifecycle) -> Unit {
  if state is Active {
    self.make_active()
  } else {
    for tester in self.env.windows {
      tester.window.set_active(false)
    }
  }
  self.app.set_lifecycle(state)
  self.pump()
}

///|
/// 用链接打开应用，再画一帧。应用还没有调用 `@ui.App::on_open_link` 时先存着，和冷启动一样。
pub fn Tester::open_link(self : Tester, url : String) -> Unit {
  self.app.open_link(url)
  self.pump()
}

///|
/// 应用退到后台，返回交给系统保存的文字。交给 `Tester::new` 的 `saved_state` 可以从头启动一个
/// 恢复它的应用。
pub fn Tester::save_state(self : Tester) -> String {
  self.set_lifecycle(Background)
  self.app.saved_state()
}

///|
/// 应用退到后台、保存状态，然后被系统结束，再从头启动。返回新应用的 `Tester`，窗口尺寸、外观、
/// `setup` 等和原来一样；根视图要重新 `mount`。旧的 `Tester` 不要再用，它没做完的工作随进程一起
/// 没了，测试结束时只检查新的。通道替身保留。
pub fn Tester::restart(self : Tester) -> Tester {
  let saved_state = self.save_state()
  let errors = self.env.task_errors.copy()
  for tester in self.env.windows {
    tester.window.dispose()
  }
  self.env.windows.clear()
  self.env.task_errors.clear()
  let next = Tester::new(
    width=self.width,
    height=self.height,
    scale=self.scale,
    seed=self.seed,
    fonts=self.env.fonts,
    input=self.input,
    appearance=self.appearance,
    direction=self.env.direction,
    text_scale=self.env.text_scale,
    saved_state~,
    setup?=self.env.setup,
  )
  next.env.allow_pending = self.env.allow_pending
  next.env.task_errors.append(errors)
  // 剪贴板归系统管，不随应用重启
  next.clipboard.item = self.clipboard.item
  next.clipboard.supports = self.clipboard.supports
  next.clipboard.error = self.clipboard.error
  self.env.restarted = Some(next)
  next
}
