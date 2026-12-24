// 滚动类组件测试共用的手势：`HostFinger` 按移动端宿主的顺序把一根手指交给窗口，
// `Pad` 是报手势阶段的触控板。

///|
/// 宿主怎么交付抬手后的惯性。
#derive(Eq, Debug)
enum HostKind {
  /// iOS、鸿蒙、Android 默认：抬手没有事件，惯性接着用同一种位移，停下才 `Ended`
  Joined
  /// Android 的 `ScrollPhysics::Cupertino`：抬手先 `Ended`，惯性单独交付
  Split
}

///|
/// 手势最后归了谁。
#derive(Eq, Debug)
enum FingerOwner {
  Undecided
  /// 框架接管了原始触点（多指、`on_pan`）
  Claimed
  Back
  Touch
  Pan
  Scroll
}

///|
struct HostFinger {
  t : @testing.Tester
  kind : HostKind
  origin : @ui.Point
  mut at : @ui.Point
  mut owner : FingerOwner
}

///|
fn finger_down(
  t : @testing.Tester,
  x : Float,
  y : Float,
  kind~ : HostKind = Joined,
) -> HostFinger {
  let at : @ui.Point = { x, y, }
  let finger = { t, kind, origin: at, at, owner: Undecided, }
  finger.pointer(Down)
  t.window().dispatch_touch(Down(at)) |> ignore
  t.pump()
  finger
}

///|
fn HostFinger::pointer(self : HostFinger, phase : @ui.PointerPhase) -> Unit {
  let claimed = self.t
    .window()
    .dispatch_pointer({
      id: 0,
      phase,
      position: self.at,
      time: self.t.now(),
      more: false,
    })
  if claimed {
    self.owner = Claimed
  }
}

///|
/// 发一个滚动事件，位置一直是手指的落点（和宿主一样），返回画面或内容有没有跟着动。
fn HostFinger::scroll(
  self : HostFinger,
  phase : @ui.TouchPhase,
  dx : Float,
  dy : Float,
  momentum~ : Bool = false,
) -> Bool {
  let event : @ui.ScrollWheelEvent = {
    position: self.origin,
    delta_x: dx,
    delta_y: dy,
    modifiers: @ui.Modifiers::none(),
    precise: true,
    touch_phase: phase,
  }
  match self.kind {
    Joined => self.t.window().dispatch_scroll(event)
    Split => self.t.window().dispatch_touch_scroll(event, momentum~)
  }
}

///|
/// 移动 (`dx`, `dy`)，过了 16 毫秒。第一次越过 8 像素时按宿主的顺序仲裁：系统返回、
/// 横滑、面板、滚动。
fn HostFinger::move_by(self : HostFinger, dx : Float, dy : Float) -> Unit {
  self.t.pump(ms=16.0)
  let window = self.t.window()
  self.at = { x: self.at.x + dx, y: self.at.y + dy, }
  self.pointer(Move)
  match self.owner {
    Undecided => {
      let tx = self.at.x - self.origin.x
      let ty = self.at.y - self.origin.y
      if tx.abs().max(ty.abs()) > 8.0 {
        if self.origin.x <= 20.0 &&
          tx > ty.abs() &&
          window.dispatch_back(
            Started(right=false, progress=tx / window.viewport_size().0),
          ) {
          self.owner = Back
        } else if window.dispatch_touch(Move(self.at)) {
          self.owner = Touch
        } else if ty.abs() > tx.abs() &&
          window.dispatch_vertical_pan(Begin(self.origin, ty)) {
          self.owner = Pan
        } else {
          self.owner = Scroll
          self.scroll(Started, 0.0, 0.0) |> ignore
          self.scroll(Moved, dx, dy) |> ignore
        }
      }
    }
    Touch => window.dispatch_touch(Move(self.at)) |> ignore
    Scroll => self.scroll(Moved, dx, dy) |> ignore
    Pan =>
      window.dispatch_vertical_pan(Move(self.at.y - self.origin.y)) |> ignore
    Back | Claimed => ()
  }
  self.t.pump()
}

///|
/// 分 `steps` 步移动 (`dx`, `dy`)。
fn HostFinger::drag(
  self : HostFinger,
  dx : Float,
  dy : Float,
  steps~ : Int32 = 10,
) -> Unit {
  let n = Float::from_int(steps)
  for _ in 0..<steps {
    self.move_by(dx / n, dy / n)
  }
}

///|
/// 抬手。`fling` 是松手时每秒的竖向位移：按指数衰减每帧推算惯性，内容不再动时停下，
/// 和各宿主相同。
fn HostFinger::up(self : HostFinger, fling~ : Float = 0.0) -> Unit {
  let window = self.t.window()
  self.pointer(Up)
  match self.owner {
    Undecided =>
      if window.dispatch_touch(Up(self.at)) || true {
        window.dispatch_tap(self.at)
      }
    Touch => window.dispatch_touch(Up(self.at)) |> ignore
    Pan =>
      window.dispatch_vertical_pan(End(self.at.y - self.origin.y, fling))
      |> ignore
    Back => window.dispatch_back(Released(0.0, 0.0)) |> ignore
    Claimed => ()
    Scroll => {
      let momentum = self.kind == Split
      if momentum {
        self.scroll(Ended, 0.0, 0.0) |> ignore
      }
      let mut velocity = fling
      while velocity.abs() > 12.0 {
        self.t.pump(ms=16.0)
        let moved = self.scroll(Moved, 0.0, velocity * 0.016, momentum~)
        self.t.pump()
        if !moved {
          break
        }
        velocity = velocity * 0.96
      }
      self.scroll(Ended, 0.0, 0.0, momentum~) |> ignore
    }
  }
  self.t.pump()
}

///|
/// 触控板的一次滚动事件，过了 16 毫秒。
fn pad(
  t : @testing.Tester,
  x : Float,
  y : Float,
  phase : @ui.TouchPhase,
  dx~ : Float = 0.0,
  dy~ : Float = 0.0,
  precise~ : Bool = true,
) -> Unit {
  t.pump(ms=16.0)
  t
  .window()
  .dispatch_mouse_event(
    ScrollWheel({
      position: { x, y, },
      delta_x: dx,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise,
      touch_phase: phase,
    }),
  )
  t.pump()
}

///|
/// 元素 `id` 的位置。
fn box_of(
  t : @testing.Tester,
  id : String,
) -> @scene.Bounds raise @testing.TesterError {
  t.one(@testing.by_id(id)).node.bounds
}

///|
/// 高 `height`、带编号 `row-i` 的一行。
fn plain_row(i : Int32, height : Float) -> @ui.Div {
  @ui.div().id("row-\{i}").w_full().h(height).flex_none().child("第 \{i} 行")
}

///|
test "回弹：抬手后惯性还是位移的平台，拉出去的边缘松手就往回走，不被惯性接着拉" {
  for kind in ([Joined, Split] : Array[HostKind]) {
    for wheel in [true, false] {
      kit_run(width=300.0, height=300.0, motion=true, t => {
        let scroll = @ui.ScrollHandle::new()
        t.mount_element(() => {
          @kit.ScrollBounce::new(
            "bounce",
            scroll,
            @ui.uniform_list(@ui.div().size_full(), scroll, 50, 40.0, (a, b) => {
              Array::makei(b - a, i => plain_row(a + i, 40.0))
            }),
          )
          .enabled(true)
          .scroll_wheel(wheel)
          .motion(@kit.ScrollBounceMotion::touch())
          .into_any()
        })
        let finger = finger_down(t, 150.0, 50.0, kind~)
        finger.drag(0.0, 120.0)
        let held = box_of(t, "row-0").y
        assert_true(held > 40.0)
        // 停住再抬手，之后仍有惯性事件
        t.pump(ms=120.0)
        finger.pointer(Up)
        if kind == Split {
          finger.scroll(Ended, 0.0, 0.0) |> ignore
        }
        for _ in 0..<6 {
          t.pump(ms=16.0)
          finger.scroll(Moved, 0.0, 30.0, momentum=kind == Split) |> ignore
        }
        t.pump()
        assert_true(box_of(t, "row-0").y < held)
        finger.scroll(Ended, 0.0, 0.0, momentum=kind == Split) |> ignore
        t.pump_and_settle()
        assert_eq((box_of(t, "row-0").y, scroll.offset()), (0.0, 0.0))
      })
    }
  }
}
