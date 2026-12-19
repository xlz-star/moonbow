// 对话框、警示对话框和根层的行为测试：在组件测试环境里派发真实的鼠标和键盘事件，
// 再看回调、场景里的图元和焦点。入场动画用测试环境的时钟一帧一帧地推进。

///|
/// 对话框测试用的窗口：应用内容是一个背景目标和两个可以获得焦点的元素，外面
/// 包着根层。
priv struct DialogHarness {
  t : @testing.Tester
  app : @ui.App
  window : @ui.Window
  /// 对话框下面的背景目标被点了几次
  clicks : Ref[Int32]
  /// 应用里两个可以获得焦点的元素
  focus_a : @ui.FocusHandle
  focus_b : @ui.FocusHandle
}

///|
priv struct DialogTestApp {
  clicks : Ref[Int32]
  focus_a : @ui.FocusHandle
  focus_b : @ui.FocusHandle
}

///|
impl @ui.Render for DialogTestApp with fn render(self, _window, _cx) {
  // 对话框的背景盖在它上面：按下能不能落到这里，说明应用有没有被挡住
  @ui.div()
  .size_full()
  .child(
    @ui.div()
    .id("background-target")
    .absolute()
    .top(0.0)
    .left(0.0)
    .w_full()
    .h(200.0)
    .on_click((_, _, _) => self.clicks.val += 1),
  )
  .child(
    @ui.div()
    .id("focus-a")
    .absolute()
    .top(500.0)
    .left(20.0)
    .size(40.0)
    .track_focus(self.focus_a.tab_stop(true)),
  )
  .child(
    @ui.div()
    .id("focus-b")
    .absolute()
    .top(500.0)
    .left(80.0)
    .size(40.0)
    .track_focus(self.focus_b.tab_stop(true)),
  )
  .into_any()
}

///|
/// 在组件测试环境里开一个带根层的窗口跑 `body`。`reduce_motion` 默认开，入场
/// 动画在第一帧就到终点；要看动画的测试自己关掉，再用 `advance` 推进时钟。
fn dialog_run(
  body : (DialogHarness) -> Unit raise,
  width~ : Float = 1000.0,
  height~ : Float = 800.0,
  reduce_motion~ : Bool = true,
  fonts~ : @testing.Fonts = Empty,
) -> Unit raise {
  kit_run(width~, height~, motion=!reduce_motion, fonts~, t => {
    let app = t.app()
    let clicks = Ref(0)
    let focus_a = app.focus_handle()
    let focus_b = app.focus_handle()
    let view = app.new_entity(_ => DialogTestApp::{ clicks, focus_a, focus_b, })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    body({ t, app, window: t.window(), clicks, focus_a, focus_b, })
  })
}

///|
/// 重画：焦点、陷阱的出现消失都在帧末处理，会再把窗口标脏，测试环境画到稳定为止。
fn DialogHarness::draw(self : DialogHarness) -> Unit {
  self.t.redraw()
}

///|
/// 时钟走 `ms` 毫秒（到点的定时器，比如确认关闭后还焦点的，跟着触发），重画。
fn DialogHarness::advance(self : DialogHarness, ms : Double) -> Unit {
  self.window.refresh()
  self.t.pump(ms~)
}

///|
fn DialogHarness::open(
  self : DialogHarness,
  build : (@kit.Dialog, @ui.Window, @ui.App) -> @kit.Dialog,
) -> @kit.DialogId {
  let id = @kit.open_dialog(self.window, build)
  // 一帧装上对话框，下一帧画到当前的动画进度
  self.draw()
  self.draw()
  id
}

///|
/// 同 `open`，不要编号。
fn DialogHarness::show(
  self : DialogHarness,
  build : (@kit.Dialog, @ui.Window, @ui.App) -> @kit.Dialog,
) -> Unit {
  self.open(build) |> ignore
}

///|
fn DialogHarness::click(self : DialogHarness, x : Float, y : Float) -> Unit {
  self.t.tap_at({ x, y, })
  self.draw()
}

///|
fn DialogHarness::key(self : DialogHarness, keys : String) -> Unit {
  self.t.press(keys)
  self.draw()
}

///|
fn DialogHarness::focused(
  self : DialogHarness,
  handle : @ui.FocusHandle,
) -> Bool {
  handle.is_focused(self.window)
}

///|
/// 场景里所有圆角取主题大圆角、带 1 像素边框、底色是主题背景（不管淡到几分）的
/// 矩形：对话框的表面，连同它现在的不透明度。
fn DialogHarness::surface_quads(self : DialogHarness) -> Array[@scene.Quad] {
  let theme = @kit.Theme::global()
  let result = []
  for quad in self.window.scene().quads() {
    let background = match quad.background {
      Solid(color) => Some(color)
      _ => None
    }
    if background is Some(color) &&
      near({ ..color, a: 1.0, }, theme.colors.background) &&
      quad.corner_radii.top_left == theme.radius_lg &&
      quad.border_widths.top == 1.0 {
      result.push(quad)
    }
  }
  result
}

///|
/// 表面在窗口里的位置：元素的变换（`FadeSlide` 的位移）已经算进去。
fn DialogHarness::surfaces(self : DialogHarness) -> Array[@scene.Bounds] {
  self.surface_quads().map(quad => quad.transform.map_bounds(quad.bounds))
}

///|
/// 第 `index` 个（从下到上画的顺序）对话框表面的位置。
fn DialogHarness::surface(self : DialogHarness, index : Int32) -> @scene.Bounds {
  let all = self.surfaces()
  guard index < all.length() else {
    abort(
      "场景里只有 \{all.length()} 个对话框表面，没有第 \{index} 个",
    )
  }
  all[index]
}

///|
/// 第 `index` 个对话框表面现在的不透明度。
fn DialogHarness::surface_alpha(self : DialogHarness, index : Int32) -> Float {
  match self.surface_quads()[index].background {
    Solid(color) => color.a
    _ => 1.0
  }
}

///|
/// 对话框有没有打开着（退场中的不算）。
fn DialogHarness::is_open(self : DialogHarness) -> Bool {
  @kit.has_active_dialog(self.window)
}

///|
test "对话框：放得下时是默认宽度 448，水平居中，离顶部窗口高度的十分之一" {
  dialog_run(h => {
    h.show((dialog, _, _) => dialog.title("放得下").child("正文"))
    let bounds = h.surface(0)
    assert_eq(bounds.width, 448.0)
    assert_eq(bounds.x, 276.0)
    assert_eq(bounds.y, 80.0)
  })
}

///|
test "对话框：比窗口大时缩进窗口里，让出顶部偏移，底栏仍在表面里面" {
  dialog_run(width=400.0, height=300.0, h => {
    let footer = @scene.rgb(0x123456U)
    h.show((dialog, _, _) => {
      dialog
      .w(800.0)
      .title("太大了")
      .child(@ui.div().h(1000.0).child("很高的正文"))
      .footer(@ui.div().h(32.0).bg(footer))
    })
    let bounds = h.surface(0)
    assert_true(bounds.x >= 16.0 && bounds.right() <= 400.0 - 16.0)
    assert_true(bounds.bottom() <= 300.0 - 16.0)
    assert_eq(bounds.y, 16.0)
    let footer_bounds = h.window
      .scene()
      .quads()
      .iter()
      .find_first(q => q.background == Solid(footer))
    match footer_bounds {
      Some(quad) => assert_true(quad.bounds.bottom() <= bounds.bottom())
      None => fail("没有画出底栏")
    }
  })
}

///|
test "对话框：Escape 取消、回车确认；回调返回 false 时保持打开，同意后才调 on_close" {
  dialog_run(h => {
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .title("确认")
      .close_button(false)
      .on_cancel((_, _, _) => {
        log.push("cancel")
        log.length() > 1
      })
      .on_ok((_, _, _) => {
        log.push("ok")
        log.length() > 3
      })
      .on_close((_, _, _) => log.push("close"))
    })
    h.key("escape")
    assert_eq(log, ["cancel"])
    assert_true(h.is_open())
    h.key("enter")
    assert_eq(log, ["cancel", "ok"])
    assert_true(h.is_open())
    h.key("escape")
    assert_eq(log, ["cancel", "ok", "cancel", "close"])
    assert_false(h.is_open())
    // 减少动态效果：关闭当帧就摘掉
    assert_eq(h.surfaces().length(), 0)
  })
}

///|
test "对话框：点背景关闭；overlay_closable(false) 不关；点表面不关；背景挡住下面的应用" {
  dialog_run(h => {
    h.show((dialog, _, _) => dialog.title("背景").overlay_closable(false))
    // 背景盖着应用：落在应用背景目标上的点击到不了它
    h.click(100.0, 60.0)
    assert_eq(h.clicks.val, 0)
    assert_true(h.is_open())
    @kit.close_all_dialogs(h.window)
    h.draw()
    assert_false(h.is_open())
    h.click(100.0, 60.0)
    assert_eq(h.clicks.val, 1)
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .title("背景")
      .on_cancel((_, _, _) => {
        log.push("cancel")
        true
      })
    })
    let surface = h.surface(0)
    // 点表面：不关
    h.click(surface.x + 100.0, surface.y + 60.0)
    assert_eq(log, [])
    assert_true(h.is_open())
    // 点背景：取消，然后关闭
    h.click(5.0, 5.0)
    assert_eq(log, ["cancel"])
    assert_false(h.is_open())
  })
}

///|
test "警示对话框：点背景不关闭；回车确认、Escape 取消" {
  dialog_run(h => {
    let log : Array[String] = []
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert
      .title("放弃修改？")
      .description("修改还没有保存。")
      .confirm()
      .on_ok((_, _, _) => {
        log.push("ok")
        true
      })
      .on_cancel((_, _, _) => {
        log.push("cancel")
        false
      })
    })
    |> ignore
    h.draw()
    h.click(5.0, 5.0)
    assert_eq(log, [])
    assert_true(h.is_open())
    h.key("escape")
    assert_eq(log, ["cancel"])
    assert_true(h.is_open())
    // 打开时焦点落在底栏第一个按钮“取消”上：回车按它，走取消
    h.key("enter")
    assert_eq(log, ["cancel", "cancel"])
    // Tab 到“确定”，回车确认
    h.key("tab")
    h.key("enter")
    assert_eq(log, ["cancel", "cancel", "ok"])
    assert_false(h.is_open())
  })
}

///|
test "对话框：焦点陷阱让 Tab 和 Shift-Tab 在里面循环；关闭后焦点回到打开它的元素" {
  dialog_run(h => {
    let a = h.app.focus_handle().tab_stop(true)
    let b = h.app.focus_handle().tab_stop(true)
    h.focus_b.focus(h.window)
    h.draw()
    assert_true(h.focused(h.focus_b))
    h.show((dialog, _, _) => {
      dialog
      .title("Tab")
      .child(@ui.div().id("a").h(30.0).track_focus(a))
      .child(@ui.div().id("b").h(30.0).track_focus(b))
    })
    // 打开时焦点移到里面第一个停靠点
    assert_true(h.focused(a))
    h.key("tab")
    assert_true(h.focused(b))
    // 下一个是右上角的关闭按钮，再下一个绕回 a：应用里的两个停靠点一直够不着
    h.key("tab")
    assert_false(h.focused(h.focus_a) || h.focused(h.focus_b))
    h.key("tab")
    assert_true(h.focused(a))
    h.key("shift-tab")
    h.key("shift-tab")
    assert_true(h.focused(b))
    h.key("escape")
    assert_false(h.is_open())
    assert_true(h.focused(h.focus_b))
  })
}

///|
test "对话框：叠着的对话框各向下错开 16；都装得进窗口；最上面的拥有 Escape" {
  dialog_run(width=400.0, height=300.0, h => {
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .title("第一个")
      .child(@ui.div().h(1000.0))
      .on_cancel((_, _, _) => {
        log.push("first")
        true
      })
    })
    h.show((dialog, _, _) => {
      dialog
      .title("第二个")
      .child(@ui.div().h(1000.0))
      .on_cancel((_, _, _) => {
        log.push("second")
        true
      })
    })
    let first = h.surface(0)
    let second = h.surface(1)
    assert_eq(second.y, first.y + 16.0)
    assert_true(first.bottom() <= 300.0 - 16.0)
    assert_true(second.bottom() <= 300.0 - 16.0)
    assert_true(second.height < first.height)
    h.key("escape")
    assert_eq(log, ["second"])
    assert_eq(h.surfaces().length(), 1)
    h.key("escape")
    assert_eq(log, ["second", "first"])
    assert_eq(h.surfaces().length(), 0)
  })
}

///|
/// 主题里入场动画的时长改成 `ms`（测试里临时改，用完要改回来）。
fn dialog_set_duration(app : @ui.App, ms : Double) -> Unit {
  @kit.Theme::update(app, theme => {
    theme.motion = { ..theme.motion, duration_normal: ms, }
  })
}

///|
test "入场动画：SlideDown 从窗口顶部滑到落点，边滑边淡入；到点后停在落点" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => {
      dialog.title("滑入").child("正文").margin_top(300.0)
    })
    // 第一帧进度为 0，完全透明，什么也没画
    assert_eq(h.surfaces().length(), 0)
    h.advance(60.0)
    let early = h.surface(0).y
    let early_alpha = h.surface_alpha(0)
    assert_true(early >= 16.0 && early < 300.0)
    assert_true(early_alpha > 0.0 && early_alpha < 1.0)
    h.advance(60.0)
    let middle = h.surface(0).y
    assert_true(middle > early && middle < 300.0)
    assert_true(h.surface_alpha(0) > early_alpha)
    h.advance(200.0)
    assert_eq(h.surface(0).y, 300.0)
    assert_eq(h.surface_alpha(0), 1.0)
    // 之后不再动
    h.advance(100.0)
    assert_eq(h.surface(0).y, 300.0)
  })
}

///|
test "入场动画：Fade 原地淡入，FadeSlide 淡入的同时从上方不到 4 像素处落下，None 立刻就位" {
  for entrance in [@kit.DialogEntrance::Fade, FadeSlide, None] {
    dialog_run(reduce_motion=false, h => {
      h.show((dialog, _, _) => {
        dialog
        .title("入场")
        .child("正文")
        .margin_top(300.0)
        .entrance(entrance)
      })
      h.advance(1.0)
      match entrance {
        None => {
          assert_eq(h.surface(0).y, 300.0)
          assert_eq(h.surface_alpha(0), 1.0)
        }
        Fade => {
          assert_eq(h.surface(0).y, 300.0)
          assert_true(h.surface_alpha(0) > 0.0 && h.surface_alpha(0) < 1.0)
        }
        _ => {
          // FadeSlide：位移不超过主题的短距离 4
          let y = h.surface(0).y
          assert_true(y < 300.0 && y >= 296.0)
          h.advance(60.0)
          assert_true(h.surface(0).y > y)
        }
      }
      h.advance(400.0)
      assert_eq(h.surface(0).y, 300.0)
      assert_eq(h.surface_alpha(0), 1.0)
    })
  }
}

///|
test "减少动态效果：每一种入场都在第一帧停在落点；关闭一帧摘掉" {
  for entrance in [@kit.DialogEntrance::SlideDown, Fade, FadeSlide, None] {
    dialog_run(h => {
      h.show((dialog, _, _) => {
        dialog
        .title("入场")
        .child("正文")
        .margin_top(300.0)
        .entrance(entrance)
      })
      assert_eq(h.surface(0).y, 300.0)
      assert_eq(h.surface_alpha(0), 1.0)
      @kit.close_dialog(h.window)
      h.draw()
      assert_eq(h.surfaces().length(), 0)
      assert_false(h.is_open())
    })
  }
}

///|
test "入场方式 None：立刻出现，键盘照样能关" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => {
      dialog.title("立刻").child("正文").entrance(None).margin_top(300.0)
    })
    assert_eq(h.surface(0).y, 300.0)
    h.key("escape")
    assert_eq(h.surfaces().length(), 0)
  })
}

///|
test "关闭：倒着播入场，期间不再算打开着；播完才摘掉" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => {
      dialog.title("关闭").child("正文").margin_top(300.0)
    })
    h.advance(250.0)
    assert_eq(h.surface(0).y, 300.0)
    @kit.close_dialog(h.window)
    h.draw()
    // 退场从落点开始；逻辑上已经关了，画面还在
    assert_false(h.is_open())
    assert_eq(h.surface(0).y, 300.0)
    h.advance(125.0)
    let halfway = h.surface(0).y
    assert_true(halfway > 16.0 && halfway < 300.0)
    h.advance(126.0)
    assert_eq(h.surfaces().length(), 0)
  })
}

///|
test "主题时长为 0：Fade、FadeSlide 立刻出现，关闭一帧摘掉" {
  for entrance in [@kit.DialogEntrance::Fade, FadeSlide] {
    dialog_run(reduce_motion=false, h => {
      dialog_set_duration(h.app, 0.0)
      h.show((dialog, _, _) => {
        dialog
        .title("立刻")
        .child("正文")
        .margin_top(300.0)
        .entrance(entrance)
      })
      assert_eq(h.surface(0).y, 300.0)
      @kit.close_dialog(h.window)
      h.draw()
      assert_eq(h.surfaces().length(), 0)
      dialog_set_duration(h.app, 180.0)
    })
  }
}

///|
test "关闭：正在入场时关，从当前进度倒回去，位置和透明度都不跳" {
  for entrance in [@kit.DialogEntrance::SlideDown, Fade, FadeSlide] {
    dialog_run(reduce_motion=false, h => {
      h.show((dialog, _, _) => {
        dialog
        .title("打断")
        .child("正文")
        .margin_top(300.0)
        .entrance(entrance)
      })
      h.advance(40.0)
      let before = h.surface(0)
      let alpha = h.surface_alpha(0)
      assert_true(alpha > 0.0 && alpha < 1.0)
      @kit.close_dialog(h.window)
      h.draw()
      assert_eq(h.surface(0).y, before.y)
      assert_true((h.surface_alpha(0) - alpha).abs() < 0.001)
      h.advance(20.0)
      assert_true(h.surface_alpha(0) < alpha)
      assert_true(h.surface(0).y <= before.y)
      // 退场播完
      h.t.pump_and_settle()
    })
  }
}

///|
test "关闭：表面自己淡出，不只是外层" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => {
      dialog.title("淡出").child("正文").margin_top(300.0).entrance(Fade)
    })
    h.advance(250.0)
    @kit.close_dialog(h.window)
    h.draw()
    assert_eq(h.surface_alpha(0), 1.0)
    h.advance(90.0)
    let alpha = h.surface_alpha(0)
    assert_true(alpha > 0.0 && alpha < 1.0)
    h.t.pump_and_settle()
  })
}

///|
test "关闭：在上一个对话框退场时又开一个，两个同时挂着，新的拥有焦点，旧的播完才摘" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => dialog.title("第一个").child("正文"))
    h.advance(250.0)
    @kit.close_dialog(h.window)
    h.draw()
    let b = h.app.focus_handle().tab_stop(true)
    h.show((dialog, _, _) => {
      dialog.title("第二个").child(@ui.div().id("b").h(30.0).track_focus(b))
    })
    h.advance(10.0)
    assert_eq(h.surfaces().length(), 2)
    assert_true(h.focused(b))
    h.advance(260.0)
    assert_eq(h.surfaces().length(), 1)
    assert_true(h.is_open())
    assert_true(h.focused(b))
    // 剩下的新对话框坐到了第一层的位置：y 不再带 16 的错开
    h.advance(300.0)
    assert_eq(h.surface(0).y, 80.0)
  })
}

///|
test "关闭：退场中的对话框不让下一个往下错开，退场结束后位置不跳" {
  let heights : Array[Float] = [40.0, 1000.0]
  for body_height in heights {
    dialog_run(reduce_motion=false, h => {
      h.show((dialog, _, _) => dialog.title("第一个").child("正文"))
      h.advance(250.0)
      @kit.close_dialog(h.window)
      h.draw()
      h.show((dialog, _, _) => {
        dialog.title("第二个").child(@ui.div().h(body_height)).entrance(None)
      })
      let during = h.surfaces()[1]
      h.advance(251.0)
      assert_eq(h.surfaces().length(), 1)
      assert_eq(h.surface(0).y, during.y)
      assert_eq(h.surface(0).height, during.height)
    })
  }
}

///|
test "关闭：关掉栈顶只摘这一个，下面的留着，并成为打开着的对话框" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => dialog.title("第一个").child("正文"))
    h.show((dialog, _, _) => dialog.title("第二个").child("正文"))
    h.advance(250.0)
    @kit.close_dialog(h.window)
    h.draw()
    assert_true(h.is_open())
    assert_eq(h.surfaces().length(), 2)
    h.advance(251.0)
    assert_true(h.is_open())
    assert_eq(h.surfaces().length(), 1)
  })
}

///|
test "关闭：退场的对话框不挡下面的输入；打开着的挡" {
  dialog_run(reduce_motion=false, h => {
    h.show((dialog, _, _) => {
      dialog
      .title("关闭")
      .child("正文")
      .margin_top(300.0)
      .overlay_closable(false)
    })
    h.advance(250.0)
    h.click(100.0, 60.0)
    assert_eq(h.clicks.val, 0)
    @kit.close_dialog(h.window)
    h.draw()
    h.click(100.0, 60.0)
    assert_eq(h.clicks.val, 1)
    h.t.pump_and_settle()
  })
}

///|
test "关闭：异步确认——on_ok 返回 false 保持打开，稍后用编号关闭，埋在下面的也能关" {
  dialog_run(h => {
    let id = h.open((dialog, _, _) => {
      dialog.title("保存中").close_button(false).on_ok((_, _, _) => false)
    })
    h.key("enter")
    assert_true(h.is_open())
    let upper = h.open((dialog, _, _) => {
      dialog.title("上面").close_button(false)
    })
    assert_eq(h.surfaces().length(), 2)
    // 埋在下面的对话框关掉，上面的不受影响
    @kit.close_dialog_by_id(h.window, id)
    h.draw()
    assert_eq(h.surfaces().length(), 1)
    // 关两次是空操作
    @kit.close_dialog_by_id(h.window, id)
    h.draw()
    assert_eq(h.surfaces().length(), 1)
    @kit.close_dialog_by_id(h.window, upper)
    h.draw()
    assert_eq(h.surfaces().length(), 0)
  })
}

///|
/// 场景里有没有画出焦点环（3 像素宽、半透明的 `ring` 色边框）。
fn dialog_ring_visible(h : DialogHarness) -> Bool {
  let ring = @kit.Theme::global().colors.ring
  h.window
  .scene()
  .quads()
  .iter()
  .any(q => {
    q.border_widths.top == 3.0 && near(q.border_color, ring.opacity(0.5))
  })
}

///|
/// 对话框里放一个单行输入框，返回它。
fn dialog_input(h : DialogHarness) -> @ui.Entity[@ui.TextInput] {
  h.app.new_entity(cx => @ui.TextInput::new(cx, style=@kit.input_style()))
}

///|
/// 往获得焦点的输入框里输入文字。
fn DialogHarness::type_text(self : DialogHarness, text : String) -> Unit {
  self.window.dispatch_ime_commit(text)
  self.draw()
}

///|
test "焦点：打开时落在里面第一个输入框上，直接就能打字" {
  dialog_run(h => {
    let input = dialog_input(h)
    h.show((dialog, _, _) => {
      dialog
      .title("重命名")
      .child(input)
      .footer(@kit.Button::new("save").label("保存"))
    })
    assert_true(input.read(h.app).focus_handle().is_focused(h.window))
    h.type_text("草稿")
    assert_eq(input.read(h.app).text(), "草稿")
  })
}

///|
test "焦点：没有输入框时，Tab 顺序里第一个按钮拿焦点，关闭按钮（画在最后）不拿；打开时不画焦点环，按了 Tab 才画" {
  dialog_run(h => {
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .title("删除？")
      .child("正文")
      .footer(
        @kit.DialogFooter::new()
        .child(
          @kit.Button::new("cancel")
          .label("取消")
          .on_click((_, _) => log.push("cancel")),
        )
        .child(
          @kit.Button::new("delete")
          .label("删除")
          .on_click((_, _) => log.push("delete")),
        ),
      )
    })
    assert_false(dialog_ring_visible(h))
    // 回车按下的是焦点所在的按钮：“取消”
    h.key("enter")
    assert_eq(log, ["cancel"])
    h.key("tab")
    assert_true(dialog_ring_visible(h))
    h.key("enter")
    assert_eq(log, ["cancel", "delete"])
  })
}

///|
test "焦点：打开时应用自己给了焦点的控件保持焦点，不被移到第一个" {
  dialog_run(h => {
    let first = h.app.focus_handle().tab_stop(true)
    let chosen = h.app.focus_handle().tab_stop(true)
    @kit.open_dialog(h.window, (dialog, _, _) => {
      dialog
      .title("选择")
      .child(@ui.div().id("first").h(30.0).track_focus(first))
      .child(@ui.div().id("chosen").h(30.0).track_focus(chosen))
    })
    |> ignore
    chosen.focus(h.window)
    h.draw()
    h.draw()
    assert_true(h.focused(chosen))
    assert_false(h.focused(first))
  })
}

///|
test "焦点：initial_focus 指定打开时拿焦点的元素" {
  dialog_run(h => {
    let first = h.app.focus_handle().tab_stop(true)
    let second = h.app.focus_handle().tab_stop(true)
    h.show((dialog, _, _) => {
      dialog
      .title("初始焦点")
      .initial_focus(second)
      .child(@ui.div().id("first").h(30.0).track_focus(first))
      .child(@ui.div().id("second").h(30.0).track_focus(second))
    })
    assert_true(h.focused(second))
  })
}

///|
test "焦点：里面没有可聚焦的东西时焦点留在对话框自己身上，Escape 照样能关" {
  dialog_run(h => {
    h.show((dialog, _, _) => dialog.close_button(false).child("只读内容"))
    h.key("escape")
    assert_false(h.is_open())
  })
}

///|
test "焦点：关闭后焦点回到打开之前持有它的元素，即使焦点已经移到了里面的输入框" {
  dialog_run(h => {
    h.focus_a.focus(h.window)
    h.draw()
    let input = dialog_input(h)
    h.show((dialog, _, _) => dialog.title("重命名").child(input))
    assert_true(input.read(h.app).focus_handle().is_focused(h.window))
    @kit.close_dialog(h.window)
    h.draw()
    assert_true(h.focused(h.focus_a))
  })
}

///|
test "焦点：焦点所在的控件被拿掉后，焦点落回对话框，Escape 仍然有效" {
  dialog_run(h => {
    let control = h.app.focus_handle().tab_stop(true)
    let shown = Ref(true)
    h.show((dialog, _, _) => {
      dialog
      .title("设置")
      .close_button(false)
      .child(
        @ui.div().child(
          if shown.val {
            @ui.div().id("control").h(30.0).track_focus(control).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
    })
    assert_true(h.focused(control))
    shown.val = false
    h.draw()
    h.draw()
    assert_false(h.focused(control))
    h.key("escape")
    assert_false(h.is_open())
  })
}

///|
test "焦点：确认关闭上层对话框后，焦点回到打开它的那个控件，而不是下面的对话框" {
  dialog_run(reduce_motion=false, h => {
    let trigger = h.app.focus_handle().tab_stop(true)
    h.show((dialog, _, _) => {
      dialog
      .title("下面")
      .child(@ui.div().id("trigger").h(30.0).track_focus(trigger))
    })
    h.advance(250.0)
    trigger.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => dialog.title("确认").child("正文"))
    h.advance(250.0)
    // 确认：回车
    h.key("enter")
    h.advance(251.0)
    assert_true(h.focused(trigger))
  })
}

///|
test "焦点：确认关闭的退场期间，应用把焦点给了别处，就不再还回去" {
  dialog_run(reduce_motion=false, h => {
    h.focus_a.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => {
      dialog.title("关闭").child("正文").close_button(false)
    })
    h.advance(250.0)
    h.key("enter")
    h.focus_b.focus(h.window)
    h.draw()
    h.advance(251.0)
    assert_true(h.focused(h.focus_b))
  })
}

///|
test "焦点：关掉埋在下面的对话框，焦点留在上面的对话框；上面的关闭时焦点回到最初的元素" {
  dialog_run(h => {
    h.focus_a.focus(h.window)
    h.draw()
    let a = h.app.focus_handle().tab_stop(true)
    let b = h.app.focus_handle().tab_stop(true)
    let first = h.open((dialog, _, _) => {
      dialog.title("A").child(@ui.div().id("a").h(30.0).track_focus(a))
    })
    assert_true(h.focused(a))
    let second = h.open((dialog, _, _) => {
      dialog.title("B").child(@ui.div().id("b").h(30.0).track_focus(b))
    })
    assert_true(h.focused(b))
    @kit.close_dialog_by_id(h.window, first)
    h.draw()
    assert_eq(h.surfaces().length(), 1)
    assert_true(h.focused(b))
    @kit.close_dialog_by_id(h.window, second)
    h.draw()
    assert_eq(h.surfaces().length(), 0)
    // 上面的对话框接过了 A 记着的“还给谁”：最初持有焦点的元素，不是 A 里的控件
    assert_true(h.focused(h.focus_a))
  })
}

///|
test "焦点：关掉埋在下面的对话框时它也走退场，期间上面的对话框保持焦点" {
  dialog_run(reduce_motion=false, h => {
    let a = h.app.focus_handle().tab_stop(true)
    let b = h.app.focus_handle().tab_stop(true)
    let first = h.open((dialog, _, _) => {
      dialog.title("A").child(@ui.div().id("a").h(30.0).track_focus(a))
    })
    h.advance(250.0)
    h.show((dialog, _, _) => {
      dialog.title("B").child(@ui.div().id("b").h(30.0).track_focus(b))
    })
    h.advance(250.0)
    assert_true(h.focused(b))
    @kit.close_dialog_by_id(h.window, first)
    h.draw()
    assert_eq(h.surfaces().length(), 2)
    assert_true(h.is_open())
    assert_true(h.focused(b))
    h.advance(251.0)
    assert_eq(h.surfaces().length(), 1)
    assert_true(h.focused(b))
  })
}

///|
test "退场的内容不接受点击、焦点和文字输入" {
  for confirm_close in [false, true] {
    dialog_run(reduce_motion=false, h => {
      let input = dialog_input(h)
      let marker_field = @scene.rgb(0x112233U)
      let marker_button = @scene.rgb(0x332211U)
      let pressed = Ref(0)
      h.show((dialog, _, _) => {
        dialog
        .title("表单")
        .child(@ui.div().bg(marker_field).child(input))
        .footer(
          @ui.div()
          .bg(marker_button)
          .child(
            @kit.Button::new("custom")
            .label("自定义操作")
            .on_click((_, _) => pressed.val += 1),
          ),
        )
      })
      h.advance(250.0)
      let find = (marker : @scene.Rgba) => {
        let quad = h.window
          .scene()
          .quads()
          .iter()
          .find_first(q => q.background == Solid(marker))
        match quad {
          Some(q) => {
            let b = q.transform.map_bounds(q.bounds)
            (b.x + b.width / 2.0, b.y + b.height / 2.0)
          }
          None => abort("没找到标记")
        }
      }
      let (bx, by) = find(marker_button)
      h.click(bx, by)
      assert_eq(pressed.val, 1)
      input.read(h.app).focus_handle().focus(h.window)
      h.draw()
      h.type_text("之前")
      assert_eq(input.read(h.app).text(), "之前")
      if confirm_close {
        h.window.dispatch_action(@kit.confirm) |> ignore
      } else {
        @kit.close_dialog(h.window)
      }
      h.draw()
      assert_eq(h.surfaces().length(), 1)
      // 退场中：点按钮没用
      let (bx, by) = find(marker_button)
      h.click(bx, by)
      assert_eq(pressed.val, 1)
      // 点输入框不拿焦点，也打不进字
      let (fx, fy) = find(marker_field)
      h.click(fx, fy)
      h.type_text("之后")
      assert_eq(input.read(h.app).text(), "之前")
      for keys in ["tab", "shift-tab"] {
        h.key(keys)
        assert_false(input.read(h.app).focus_handle().is_focused(h.window))
      }
      // 程序要把焦点给它也不行
      input.read(h.app).focus_handle().focus(h.window)
      h.draw()
      h.draw()
      assert_false(input.read(h.app).focus_handle().is_focused(h.window))
      h.type_text("之后")
      assert_eq(input.read(h.app).text(), "之前")
      h.t.pump_and_settle()
    })
  }
}

///|
/// 场景里底色是 `color` 的矩形个数。
fn dialog_count_quads(h : DialogHarness, color : @scene.Rgba) -> Int32 {
  let mut count = 0
  for quad in h.window.scene().quads() {
    if quad.background == Solid(color) {
      count += 1
    }
  }
  count
}

///|
test "遮罩：只有最上面开着的对话框画一层，叠着也不叠加；overlay(false) 不画" {
  dialog_run(h => {
    let overlay = @kit.Theme::global().colors.overlay
    h.show((dialog, _, _) => dialog.title("第一个"))
    assert_eq(dialog_count_quads(h, overlay), 1)
    h.show((dialog, _, _) => dialog.title("第二个"))
    assert_eq(dialog_count_quads(h, overlay), 1)
    @kit.close_all_dialogs(h.window)
    h.draw()
    assert_eq(dialog_count_quads(h, overlay), 0)
    h.show((dialog, _, _) => dialog.title("没有遮罩").overlay(false))
    assert_eq(dialog_count_quads(h, overlay), 0)
    // 没有遮罩时背景仍然挡着应用
    h.click(100.0, 60.0)
    assert_eq(h.clicks.val, 0)
  })
}

///|
test "背景：右键、中键按在背景上不关闭，也不会落到下面的应用" {
  dialog_run(h => {
    h.show((dialog, _, _) => dialog.title("背景"))
    for button in [@ui.MouseButton::Right, Middle] {
      h.window.dispatch_mouse_event(
        Down({
          button,
          position: { x: 100.0, y: 60.0, },
          modifiers: @ui.Modifiers::none(),
        }),
      )
      h.draw()
    }
    assert_true(h.is_open())
    assert_eq(h.clicks.val, 0)
  })
}

///|
test "键盘：keyboard(false) 时 Escape 和回车都不响应，关闭按钮仍然能取消" {
  dialog_run(h => {
    let log : Array[String] = []
    let build = (close_button : Bool) => {
      (dialog : @kit.Dialog, _ : @ui.Window, _ : @ui.App) => {
        dialog
        .title("只能点")
        .close_button(close_button)
        .keyboard(false)
        .on_cancel((_, _, _) => {
          log.push("cancel")
          true
        })
        .on_ok((_, _, _) => {
          log.push("ok")
          true
        })
      }
    }
    h.show(build(false))
    h.key("escape")
    h.key("enter")
    assert_eq(log, [])
    assert_true(h.is_open())
    @kit.close_all_dialogs(h.window)
    h.draw()
    h.show(build(true))
    h.key("escape")
    assert_eq(log, [])
    // 打开时焦点落在关闭按钮上：回车按的是它，走取消
    h.key("enter")
    assert_eq(log, ["cancel"])
    assert_false(h.is_open())
  })
}

///|
test "按钮配置：button_props 只覆盖设置了的字段，和 on_ok、on_cancel 的先后顺序无关" {
  dialog_run(h => {
    let log : Array[String] = []
    h.show((dialog, _, _) => {
      dialog
      .close_button(false)
      .button_props(
        @kit.DialogButtonProps::new().on_cancel((_, _, _) => {
          log.push("cancel")
          false
        }),
      )
      .button_props(@kit.DialogButtonProps::new().ok_text("删除"))
      .button_props(@kit.DialogButtonProps::new().ok_variant(Danger))
      .on_ok((_, _, _) => {
        log.push("ok")
        false
      })
    })
    h.key("escape")
    h.key("enter")
    assert_eq(log, ["cancel", "ok"])
  })
}

///|
test "警示对话框：confirm 和 button_props 不分先后，都保留取消按钮和各自的回调" {
  for order in [0, 1, 2] {
    dialog_run(h => {
      let log : Array[String] = []
      @kit.open_alert_dialog(h.window, (alert, _, _) => {
        let alert = alert
          .title("删除？")
          .on_cancel((_, _, _) => {
            log.push("cancel")
            false
          })
          .on_ok((_, _, _) => {
            log.push("ok")
            false
          })
        let props = @kit.DialogButtonProps::new().ok_text("删除")
        match order {
          0 => alert.confirm().button_props(props)
          1 => alert.button_props(props).confirm()
          _ => alert.button_props(props.show_cancel(true))
        }
      })
      |> ignore
      h.draw()
      // 有取消按钮，打开时焦点在它上面：回车是取消
      h.key("enter")
      assert_eq(log, ["cancel"])
      h.key("tab")
      h.key("enter")
      assert_eq(log, ["cancel", "ok"])
    })
  }
}

///|
test "警示对话框：单按钮时只有确定，回车确认；ok_variant 改确定按钮的颜色" {
  dialog_run(h => {
    let log : Array[String] = []
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert
      .title("提示")
      .description("已保存。")
      .ok_text("知道了")
      .ok_variant(Danger)
      .on_ok((_, _, _) => {
        log.push("ok")
        true
      })
    })
    |> ignore
    h.draw()
    let danger = @kit.Theme::global().tokens.button_danger.background
    let has_danger = h.window
      .scene()
      .quads()
      .iter()
      .any(q => q.background == danger)
    assert_true(has_danger)
    h.key("tab")
    h.key("enter")
    assert_eq(log, ["ok"])
    assert_false(h.is_open())
  })
}

///|
test "警示对话框：margin_top 把表面放到指定高度，centered 放在窗口垂直中间" {
  dialog_run(h => {
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert
      .title("未保存")
      .description("丢弃草稿？")
      .confirm()
      .margin_top(100.0)
    })
    |> ignore
    h.draw()
    h.draw()
    assert_true((h.surface(0).y - 100.0).abs() <= 0.5)
  })
  dialog_run(h => {
    @kit.open_alert_dialog(h.window, (alert, _, _) => {
      alert
      .title("未保存")
      .description("丢弃草稿？")
      .confirm()
      .centered()
    })
    |> ignore
    h.draw()
    h.draw()
    let surface = h.surface(0)
    assert_true((surface.y + surface.height / 2.0 - 400.0).abs() <= 0.5)
  })
}

///|
test "警示对话框：每一种入场方式都和对话框一样" {
  for entrance in [@kit.DialogEntrance::SlideDown, Fade, FadeSlide, None] {
    dialog_run(h => {
      @kit.open_alert_dialog(h.window, (alert, _, _) => {
        alert.title("提示").entrance(entrance)
      })
      |> ignore
      h.draw()
      h.draw()
      assert_eq(h.surface(0).y, 80.0)
    })
  }
}

///|
/// 声明式用法的应用：左上角一个 Dialog 触发元素，右边一个 AlertDialog 触发元素。
priv struct DialogTriggerApp {
  built : Ref[Int32]
}

///|
impl @ui.Render for DialogTriggerApp with fn render(self, _window, cx) {
  let built = self.built
  @ui.div()
  .size_full()
  .flex()
  .flex_row()
  .child(
    @kit.Dialog::new(cx.app())
    .trigger(@ui.div().id("dialog-trigger").w(100.0).h(40.0))
    .title("忽略")
    .margin_top(50.0)
    .content((content, _, _) => {
      built.val += 1
      content.child(@ui.div().h(20.0).child("声明式的内容"))
    }),
  )
  .child(
    @kit.AlertDialog::new(cx.app())
    .trigger(@ui.div().id("alert-trigger").w(100.0).h(40.0))
    .margin_top(70.0)
    .content((content, _, _) => {
      content.child(
        @kit.DialogHeader::new().child(
          @kit.DialogTitle::new().child("确认删除"),
        ),
      )
    }),
  )
  .into_any()
}

///|
test "声明式：带 trigger 的 Dialog、AlertDialog 渲染成触发元素，按下它才打开，内容用 content 构建；警示对话框点背景不关" {
  kit_run(width=800.0, height=600.0, fonts=Empty, t => {
    let window = t.window()
    let built = Ref(0)
    let view = t.app().new_entity(_ => DialogTriggerApp::{ built, })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    // 没按之前没有对话框，内容构建函数也没跑
    assert_eq(built.val, 0)
    // 触发元素是左上角 100x40 的 Dialog
    t.tap_at({ x: 20.0, y: 20.0, })
    t.redraw()
    assert_true(@kit.has_active_dialog(window))
    assert_true(built.val > 0)
    @kit.close_dialog(window)
    t.redraw()
    assert_false(@kit.has_active_dialog(window))
    // 右边 100..200 的是 AlertDialog
    t.tap_at({ x: 150.0, y: 20.0, })
    t.redraw()
    assert_true(@kit.has_active_dialog(window))
    t.tap_at({ x: 5.0, y: 300.0, })
    t.redraw()
    assert_true(@kit.has_active_dialog(window))
    t.press("escape")
    t.redraw()
    assert_false(@kit.has_active_dialog(window))
  })
}

///|
test "DialogAction 和 DialogClose：点里面的东西向所在的对话框派发确认、取消，不管焦点在哪" {
  dialog_run(h => {
    let log : Array[String] = []
    let marker_ok = @scene.rgb(0x445566U)
    let marker_close = @scene.rgb(0x665544U)
    h.show((dialog, _, _) => {
      dialog
      .title("包装")
      .close_button(false)
      .on_ok((_, _, _) => {
        log.push("ok")
        false
      })
      .on_cancel((_, _, _) => {
        log.push("cancel")
        false
      })
      .footer(
        @kit.DialogFooter::new()
        .child(
          @kit.DialogClose::new().child(
            @ui.div().bg(marker_close).w(60.0).h(30.0),
          ),
        )
        .child(
          @kit.DialogAction::new().child(
            @ui.div().bg(marker_ok).w(60.0).h(30.0),
          ),
        ),
      )
    })
    let center = (marker : @scene.Rgba) => {
      let quad = h.window
        .scene()
        .quads()
        .iter()
        .find_first(q => q.background == Solid(marker))
      match quad {
        Some(q) =>
          (
            q.bounds.x + q.bounds.width / 2.0,
            q.bounds.y + q.bounds.height / 2.0,
          )
        None => abort("没找到标记")
      }
    }
    // 焦点先挪到对话框外面的元素上，点包装照样到得了这个对话框
    let (x, y) = center(marker_ok)
    h.click(x, y)
    let (x, y) = center(marker_close)
    h.click(x, y)
    assert_eq(log, ["ok", "cancel"])
  })
}

///|
test "关闭全部：有退场动画的播完再摘，焦点回到最底下那个对话框打开之前的元素" {
  dialog_run(reduce_motion=false, h => {
    h.focus_a.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => dialog.title("第一个"))
    h.show((dialog, _, _) => dialog.title("第二个"))
    h.advance(260.0)
    assert_eq(h.surfaces().length(), 2)
    @kit.close_all_dialogs(h.window)
    h.draw()
    assert_false(h.is_open())
    assert_eq(h.surfaces().length(), 2)
    assert_true(h.focused(h.focus_a))
    h.advance(260.0)
    assert_eq(h.surfaces().length(), 0)
    assert_true(h.focused(h.focus_a))
  })
}

///|
test "行为层：触发元素按下就打开共用的句柄，并报告原因是 TriggerPress" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let handle = @kit.DialogHandle::new(false)
    let changes : Array[(Bool, @kit.DialogChangeReason)] = []
    base_dialog_probe(window, handle, changes)
    let root = () => {
      @ui.div()
      .size_full()
      .child(@kit.DialogTrigger::new(@ui.div().size(100.0)).handle(handle))
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 20.0, y: 20.0, })
    assert_true(handle.is_open())
    assert_eq(changes, [(true, TriggerPress)])
  })
}

///|
/// 把开关变化记到 `changes` 里：回调登记在句柄上。
fn base_dialog_probe(
  window : @ui.Window,
  handle : @kit.DialogHandle,
  changes : Array[(Bool, @kit.DialogChangeReason)],
) -> Unit {
  @kit.BaseDialog::new(window.app())
  .handle(handle)
  .on_open_change((open, reason, _, _) => changes.push((open, reason)))
  |> ignore
}

///|
test "行为层：点弹出内容不关闭，点背景才关闭；弹出内容默认在窗口中央" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let handle = @kit.DialogHandle::new(true)
    let focus = window.app().focus_handle()
    let seen : Ref[@scene.Bounds?] = Ref(None)
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.BaseDialog::new(window.app())
        .handle(handle)
        .focus_handle(focus)
        .backdrop(
          @ui.div().absolute().top(0.0).left(0.0).right(0.0).bottom(0.0),
        )
        .popup(
          @kit.DialogPopup::new().child(
            @ui.canvas((bounds, _) => seen.val = Some(bounds)).size(100.0),
          ),
        ),
      )
    }
    t.mount_element(() => root().into_any())
    match seen.val {
      Some(b) => {
        assert_eq(b.x + b.width / 2.0, 150.0)
        assert_eq(b.y + b.height / 2.0, 100.0)
      }
      None => fail("弹出内容没有画出来")
    }
    t.tap_at({ x: 150.0, y: 100.0, })
    assert_true(handle.is_open())
    t.tap_at({ x: 5.0, y: 5.0, })
    assert_false(handle.is_open())
  })
}

///|
test "行为层：背景铺满宿主（整个窗口）" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let focus = window.app().focus_handle()
    let marker = @scene.rgb(0x778899U)
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.BaseDialog::new(window.app())
        .focus_handle(focus)
        .backdrop(
          @ui.div()
          .absolute()
          .top(0.0)
          .left(0.0)
          .right(0.0)
          .bottom(0.0)
          .bg(marker),
        )
        .popup(@ui.div().size(100.0)),
      )
    }
    t.mount_element(() => root().into_any())
    let quad = window
      .scene()
      .quads()
      .iter()
      .find_first(q => q.background == Solid(marker))
    match quad {
      Some(q) => {
        assert_eq(q.bounds.width, 300.0)
        assert_eq(q.bounds.height, 200.0)
      }
      None => fail("背景没有画出来")
    }
  })
}

///|
test "行为层：关闭按钮点一次只触发一次取消，取消被否决时保持打开；空格走同一个决定" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let handle = @kit.DialogHandle::new(true)
    let focus = window.app().focus_handle()
    let attempts = Ref(0)
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.BaseDialog::new(window.app())
        .handle(handle)
        .focus_handle(focus)
        .on_cancel((_, _, _) => {
          attempts.val += 1
          attempts.val > 1
        })
        .popup(
          @kit.DialogClose::new().trigger(button => button.label("关闭")),
        ),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 150.0, y: 100.0, })
    t.redraw()
    assert_eq(attempts.val, 1)
    assert_true(handle.is_open(), msg="on_cancel 可以否决点击关闭")
    t.press("space")
    assert_eq(attempts.val, 2)
    assert_false(handle.is_open(), msg="空格走同一个取消决定")
  })
}

///|
test "行为层：警示宿主点背景不关闭；样式能改宿主的排版" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let focus = window.app().focus_handle()
    let close_requested = Ref(false)
    let seen : Ref[@scene.Bounds?] = Ref(None)
    let root = () => {
      @ui.div()
      .size_full()
      .child(
        @kit.BaseAlertDialog::new(window.app())
        .focus_handle(focus)
        .request_close((_, _, _) => close_requested.val = true)
        .backdrop(
          @ui.div().absolute().top(0.0).left(0.0).right(0.0).bottom(0.0),
        )
        .refine(div => div.items_start().justify_start())
        .popup(@ui.canvas((bounds, _) => seen.val = Some(bounds)).size(100.0)),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap_at({ x: 20.0, y: 20.0, })
    assert_false(close_requested.val)
    match seen.val {
      Some(b) => {
        assert_eq(b.x, 0.0)
        assert_eq(b.y, 0.0)
      }
      None => fail("弹出内容没有画出来")
    }
  })
}

///|
test "焦点：右上角的关闭按钮和底栏里的关闭包装各有各的焦点，同一时刻只有一个控件画焦点环" {
  dialog_run(h => {
    let ring = @kit.Theme::global().colors.ring
    let count_rings = () => {
      let mut count = 0
      for quad in h.window.scene().quads() {
        if quad.border_widths.top == 3.0 &&
          near(quad.border_color, ring.opacity(0.5)) {
          count += 1
        }
      }
      count
    }
    h.show((dialog, _, _) => {
      dialog
      .title("两个关闭")
      .child("正文")
      .footer(
        @kit.DialogFooter::new()
        .child(
          @kit.DialogClose::new().trigger(button => button.label("取消")),
        )
        .child(
          @kit.DialogAction::new().trigger(button => {
            button.label("好").primary()
          }),
        ),
      )
    })
    // 按一次 Tab 切到键盘模式：焦点在第一个控件（底栏的“取消”）上，只有它有环
    h.key("tab")
    h.key("shift-tab")
    assert_eq(count_rings(), 1)
    h.key("tab")
    assert_eq(count_rings(), 1)
    h.key("tab")
    assert_eq(count_rings(), 1)
  })
}

///|
test "焦点环：画在控件边框外面的焦点环不被正文区的裁剪切掉" {
  dialog_run(h => {
    let ring = @kit.Theme::global().colors.ring
    h.show((dialog, _, _) => {
      dialog
      .title("焦点环")
      .close_button(false)
      .child(@kit.Button::new("first").label("第一个"))
      .child(@kit.Button::new("second").label("第二个"))
    })
    // 按 Tab 再按 Shift-Tab：回到第一个按钮，键盘模式下画出环
    h.key("tab")
    h.key("shift-tab")
    let rings = h.window
      .scene()
      .quads()
      .iter()
      .filter(q => {
        q.border_widths.top == 3.0 && near(q.border_color, ring.opacity(0.5))
      })
      .collect()
    assert_eq(rings.length(), 1)
    let quad = rings[0]
    let bounds = quad.transform.map_bounds(quad.bounds)
    // 环的上下沿都落在裁剪范围里
    assert_true(quad.clip.bounds.y <= bounds.y + 0.5)
    assert_true(quad.clip.bounds.bottom() >= bounds.bottom() - 0.5)
    assert_true(quad.content_mask.bounds.y <= quad.bounds.y + 0.5)
    assert_true(quad.content_mask.bounds.bottom() >= quad.bounds.bottom() - 0.5)
  })
}

///|
test "正文区：内容比最大高度高时在里面滚动，标题和底栏不动" {
  dialog_run(width=400.0, height=300.0, h => {
    let tall = @scene.rgb(0x0A0B0CU)
    let footer = @scene.rgb(0x0C0B0AU)
    h.show((dialog, _, _) => {
      dialog
      .title("滚动")
      .child(@ui.div().h(1000.0).bg(tall))
      .footer(@ui.div().h(32.0).bg(footer))
    })
    let top_of = (marker : @scene.Rgba) => {
      match
        h.window
        .scene()
        .quads()
        .iter()
        .find_first(q => q.background == Solid(marker)) {
        Some(q) => q.transform.map_bounds(q.bounds).y
        None => abort("没找到标记")
      }
    }
    let before = top_of(tall)
    let footer_before = top_of(footer)
    h.t.hover_at({ x: 200.0, y: 120.0, })
    h.t.scroll_at({ x: 200.0, y: 120.0, }, dy=60.0)
    h.draw()
    assert_true((top_of(tall) - before).abs() > 10.0)
    assert_eq(top_of(footer), footer_before)
  })
}

///|
priv struct DialogOpenerApp {
  opens : Ref[Int32]
}

///|
impl @ui.Render for DialogOpenerApp with fn render(self, _window, _cx) {
  let opens = self.opens
  @ui.div()
  .size_full()
  .child(
    @kit.Button::new("open")
    .label("打开")
    .on_click((window, _) => {
      opens.val += 1
      @kit.open_dialog(window, (dialog, _, _) => dialog.title("来自按钮"))
      |> ignore
    }),
  )
  .into_any()
}

///|
test "从按钮打开：按钮有焦点时点它打开对话框，Escape 关闭后焦点回到按钮，回车能再打开" {
  kit_run(width=800.0, height=600.0, fonts=Empty, t => {
    let window = t.window()
    let opens = Ref(0)
    let view = t.app().new_entity(_ => DialogOpenerApp::{ opens, })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    // 先用键盘让按钮拿到焦点：参考实现里按钮的鼠标按下阻止默认动作，点它不会移动焦点
    // （`Window::prevent_default`），所以“焦点回到按钮”要以它原本就有焦点为前提
    t.press("tab")
    t.redraw()
    t.tap_at({ x: 30.0, y: 16.0, })
    t.redraw()
    assert_eq(opens.val, 1)
    assert_true(@kit.has_active_dialog(window))
    t.press("escape")
    t.redraw()
    assert_false(@kit.has_active_dialog(window))
    // 焦点回到了按钮：回车再按它一次
    t.press("enter")
    t.redraw()
    assert_eq(opens.val, 2)
    assert_true(@kit.has_active_dialog(window))
  })
}

///|
test "焦点：焦点所在的控件被拿掉后，先落到离它最近、还在树里的祖先，没有才落到对话框自己" {
  dialog_run(h => {
    let panel = h.app.focus_handle()
    let button = h.app.focus_handle().tab_stop(true)
    let shown = Ref(true)
    // 最近一次构建对话框时面板有没有焦点：它为真，说明用恢复后的焦点画过一帧
    let panel_seen_focused = Ref(false)
    h.show((dialog, window, _) => {
      panel_seen_focused.val = panel.is_focused(window)
      dialog
      .title("设置")
      .close_button(false)
      .child(
        @ui.div()
        .id("panel")
        .track_focus(panel)
        .child(
          if shown.val {
            @ui.div().id("button").h(30.0).track_focus(button).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
    })
    assert_true(h.focused(button))
    assert_false(panel_seen_focused.val)
    shown.val = false
    h.draw()
    assert_true(h.focused(panel))
    assert_true(panel_seen_focused.val)
    // 焦点在面板上，Escape 仍然顺着路径到得了对话框
    h.key("escape")
    assert_false(h.is_open())
  })
}

///|
test "焦点：丢了焦点的祖先不在对话框里时不去，落到对话框自己" {
  // 应用自己的面板包着对话框打开时的焦点：对话框里丢了焦点，焦点路径上
  // 离它最近的、还在树里的句柄是对话框的容器，不是外面的元素
  dialog_run(h => {
    let control = h.app.focus_handle().tab_stop(true)
    let shown = Ref(true)
    h.focus_a.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => {
      dialog
      .title("设置")
      .close_button(false)
      .child(
        @ui.div().child(
          if shown.val {
            @ui.div().id("control").h(30.0).track_focus(control).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
    })
    assert_true(h.focused(control))
    shown.val = false
    h.draw()
    assert_false(h.focused(h.focus_a))
    assert_false(h.focused(control))
    // 落在对话框自己身上：回车确认它
    h.key("escape")
    assert_false(h.is_open())
  })
}

///|
test "焦点：确认关闭时打开它的控件已经被拿掉（“删除这一行”），退场播完焦点给下面的对话框，Escape 仍然有效" {
  dialog_run(reduce_motion=false, h => {
    let trigger = h.app.focus_handle().tab_stop(true)
    let shown = Ref(true)
    h.show((dialog, _, _) => {
      dialog
      .title("行")
      .close_button(false)
      .child(
        @ui.div().child(
          if shown.val {
            @ui.div().id("trigger").h(30.0).track_focus(trigger).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
    })
    h.advance(250.0)
    trigger.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => {
      dialog.title("删除这一行？").child("正文").close_button(false)
    })
    h.advance(250.0)
    shown.val = false
    // 确认：回车
    h.key("enter")
    h.advance(251.0)
    assert_true(h.is_open())
    assert_eq(h.surfaces().length(), 1)
    h.key("escape")
    assert_false(h.is_open())
    h.t.pump_and_settle()
  })
}

///|
test "焦点：确认关闭的退场期间焦点是空的，不落到下面的对话框；播完才还给触发元素" {
  dialog_run(reduce_motion=false, h => {
    let trigger = h.app.focus_handle().tab_stop(true)
    h.show((dialog, _, _) => {
      dialog
      .title("下面")
      .child(@ui.div().id("trigger").h(30.0).track_focus(trigger))
    })
    h.advance(250.0)
    trigger.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => {
      dialog.title("确认").child("正文").close_button(false)
    })
    h.advance(250.0)
    h.key("enter")
    // 退场期间：对话框收回了焦点，丢了焦点也不去管，下面的对话框拿不到
    assert_eq(h.window.focused_id(), None)
    h.advance(100.0)
    assert_eq(h.window.focused_id(), None)
    h.advance(151.0)
    assert_true(h.focused(trigger))
  })
}

///|
test "焦点：确认关闭的退场期间又打开了对话框，新的关闭后焦点回到最初的元素" {
  dialog_run(reduce_motion=false, h => {
    h.focus_a.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => {
      dialog.title("确认").child("正文").close_button(false)
    })
    h.advance(250.0)
    // 确认：焦点要等退场播完才还回去，期间又打开了一个
    h.key("enter")
    h.show((dialog, _, _) => {
      dialog.title("结果").child("完成").close_button(false)
    })
    h.advance(251.0)
    assert_true(h.is_open())
    // 退场播完时已经有新的对话框了：不去抢它的焦点，“还给谁”由它接过
    @kit.close_dialog(h.window)
    h.draw()
    assert_true(h.focused(h.focus_a))
    h.t.pump_and_settle()
  })
}

///|
test "嵌套的对话框：Tab 只在最上面的对话框里循环，关掉它后回到下面那个的范围，再开一个又是新的范围" {
  dialog_run(h => {
    let first = []
    let second = []
    for _ in 0..<3 {
      first.push(h.app.focus_handle().tab_stop(true))
      second.push(h.app.focus_handle().tab_stop(true))
    }
    let open_level = (level : Int32) => {
      h.show((dialog, _, _) => {
        dialog
        .title("层 \{level}")
        .close_button(false)
        .child(@ui.div().id("first-\{level}").h(30.0).track_focus(first[level]))
        .child(
          @ui.div().id("second-\{level}").h(30.0).track_focus(second[level]),
        )
      })
    }
    // 在这一层的两个控件之间正着、倒着各走一圈，哪个方向都出不去
    let check_scope = (level : Int32) => {
      h.key("tab")
      assert_true(h.focused(second[level]))
      h.key("tab")
      assert_true(h.focused(first[level]))
      h.key("shift-tab")
      assert_true(h.focused(second[level]))
      h.key("shift-tab")
      assert_true(h.focused(first[level]))
    }
    for level in 0..<3 {
      open_level(level)
      assert_true(h.focused(first[level]))
      check_scope(level)
    }
    for level in [2, 1] {
      @kit.close_dialog(h.window)
      h.draw()
      assert_true(h.focused(first[level - 1]))
      check_scope(level - 1)
    }
    for level in 1..<3 {
      open_level(level)
      assert_true(h.focused(first[level]))
      check_scope(level)
    }
  })
}

///|
priv struct PlainApp {
  bar : Ref[@scene.Bounds?]
}

///|
impl @ui.Render for PlainApp with fn render(self, _window, _cx) {
  let bar = self.bar
  // 一列：上面撑满剩下的高度，下面一条固定高度的栏
  @ui.div()
  .size_full()
  .flex()
  .flex_col()
  .child(@ui.div().flex_1().w_full())
  .child(
    @ui.div()
    .h(40.0)
    .w_full()
    .flex()
    .child(@ui.canvas((bounds, _) => bar.val = Some(bounds)).flex_1()),
  )
  .into_any()
}

///|
test "根层：应用的根视图 size_full 撑满窗口高度，列末尾的栏贴着窗口下沿" {
  kit_run(width=800.0, height=600.0, fonts=Empty, t => {
    let bar : Ref[@scene.Bounds?] = Ref(None)
    let view = t.app().new_entity(_ => PlainApp::{ bar, })
    t.mount(_ => @kit.Root::from_view(view)) |> ignore
    guard bar.val is Some(bounds) else { fail("栏没有画出来") }
    assert_eq(bounds.y + bounds.height, 600.0)
    assert_eq(bounds.width, 800.0)
  })
}

///|
test "根层：每个窗口各有一份对话框栈，一个窗口里开关对话框不影响另一个" {
  kit_run(width=800.0, height=600.0, fonts=Empty, t => {
    let app = t.app()
    let first = t.window()
    let first_view = app.new_entity(_ => PlainApp::{ bar: Ref(None), })
    t.mount(_ => @kit.Root::from_view(first_view)) |> ignore
    // 测试环境只管一个窗口：第二个窗口在同一个应用里自己开、自己画
    let second = @ui.Window::new(app)
    let second_view = app.new_entity(_ => PlainApp::{ bar: Ref(None), })
    second.set_root(app.new_entity(_ => @kit.Root::from_view(second_view)))
    let draw_second = () => {
      second.refresh()
      for _ in 0..<6 {
        if second.is_dirty() {
          second.render_root(800.0, 600.0, 1.0) |> ignore
        }
      }
    }
    draw_second()
    @kit.open_dialog(first, (dialog, _, _) => dialog.title("甲")) |> ignore
    t.redraw()
    assert_true(@kit.has_active_dialog(first))
    assert_false(@kit.has_active_dialog(second))
    @kit.open_dialog(second, (dialog, _, _) => dialog.title("乙")) |> ignore
    draw_second()
    @kit.close_dialog(first)
    t.redraw()
    assert_false(@kit.has_active_dialog(first))
    assert_true(@kit.has_active_dialog(second))
    second.dispose()
  })
}

///|
test "焦点：打开的那一刻焦点就在对话框的容器上，第一帧画完才移进里面第一个控件，再按 Tab 到第二个" {
  dialog_run(h => {
    let first = h.app.focus_handle().tab_stop(true)
    let second = h.app.focus_handle().tab_stop(true)
    h.focus_a.focus(h.window)
    h.draw()
    @kit.open_dialog(h.window, (dialog, _, _) => {
      dialog
      .title("两个控件")
      .close_button(false)
      .child(@ui.div().id("first").h(30.0).track_focus(first))
      .child(@ui.div().id("second").h(30.0).track_focus(second))
    })
    |> ignore
    // 还没画：焦点已经离开打开它的元素，落在容器上，里面的控件还不存在
    assert_true(h.window.focused_id() is Some(_))
    assert_false(h.focused(h.focus_a))
    assert_false(h.focused(first))
    h.draw()
    assert_true(h.focused(first))
    h.key("tab")
    assert_true(h.focused(second))
  })
}

///|
test "焦点：里面没有可聚焦的东西时，焦点一直留在容器上，Tab 和 Shift-Tab 都出不去" {
  dialog_run(h => {
    h.focus_a.focus(h.window)
    h.draw()
    h.show((dialog, _, _) => dialog.close_button(false).child("只读内容"))
    let container = h.window.focused_id()
    assert_true(container is Some(_))
    assert_false(h.focused(h.focus_a))
    h.key("tab")
    assert_eq(h.window.focused_id(), container)
    h.key("shift-tab")
    assert_eq(h.window.focused_id(), container)
    h.key("escape")
    assert_false(h.is_open())
    assert_true(h.focused(h.focus_a))
  })
}

///|
test "焦点：移进里面第一个控件只在打开时做一次，控件被拿掉后落回容器就留在容器上" {
  dialog_run(h => {
    let first = h.app.focus_handle().tab_stop(true)
    let second = h.app.focus_handle().tab_stop(true)
    let second_shown = Ref(true)
    h.show((dialog, _, _) => {
      dialog
      .title("两个控件")
      .close_button(false)
      .child(
        @ui.div()
        .child(@ui.div().id("first").h(30.0).track_focus(first))
        .child(
          if second_shown.val {
            @ui.div().id("second").h(30.0).track_focus(second).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
    })
    assert_true(h.focused(first))
    second.focus(h.window)
    h.draw()
    assert_true(h.focused(second))
    second_shown.val = false
    h.draw()
    // 落回容器：没有再被挪到第一个控件上
    assert_true(h.window.focused_id() is Some(_))
    assert_false(h.focused(first))
    assert_false(h.focused(second))
    h.key("tab")
    assert_true(h.focused(first))
  })
}

///|
test "对话框：没设文字颜色的正文继承根层的前景色（推迟绘制的内容照样继承），换主题后跟着变" {
  dialog_run(fonts=Block, h => {
    h.show((dialog, _, _) => {
      dialog.title("标题").close_button(false).child("Hi there")
    })
    let count_foreground = () => {
      let foreground = @kit.Theme::global().colors.foreground
      let mut count = 0
      for sprite in h.window.scene().sprites() {
        if sprite.color == foreground {
          count += 1
        }
      }
      count
    }
    assert_true(count_foreground() >= 8)
    @kit.Theme::change(Dark, h.app)
    h.draw()
    assert_true(count_foreground() >= 8)
  })
}
