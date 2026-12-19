// 白盒测试共用的测试环境，和黑盒测试里的 `kit_setup`、`kit_run`（`kit_test.mbt`）
// 相同。

///|
/// 组件测试的环境设置：登记组件按键、浅色主题、gpui-kit 默认的提示设置（这几样
/// 是全局的，每个测试重新装一遍）。`motion` 为假时关掉动态效果，动画在第一帧
/// 就到终点。
fn kit_setup(motion~ : Bool = false) -> (@ui.App) -> Unit {
  app => {
    setup(app)
    Theme::change(Light, app)
    TooltipDefaults::new().install(app)
    app.set_reduce_motion(!motion)
  }
}

///|
/// 在组件测试环境里跑 `body`（见 `@testing.run`）：默认 300x200 的窗口、方块
/// 测试字体、关掉动态效果。
fn kit_run(
  body : (@testing.Tester) -> Unit raise,
  width~ : Float = 300.0,
  height~ : Float = 200.0,
  motion~ : Bool = false,
  fonts~ : @testing.Fonts = Block,
  input~ : @testing.InputMode = Mouse,
  direction~ : @ui.LayoutDirection = Ltr,
) -> Unit raise {
  @testing.run(
    body,
    width~,
    height~,
    fonts~,
    input~,
    direction~,
    setup=kit_setup(motion~),
  )
}
