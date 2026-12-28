///|
/// 时钟由测试控制的窗口，每帧画一棵新的元素树。
struct Stage {
  now : Ref[Double]
  app : @ui.App
  window : @ui.Window
}

///|
fn stage() -> Stage {
  let now = Ref(1000.0)
  let app = @ui.App::new()
  app.set_clock(() => now.val)
  { now, app, window: @ui.Window::new(app), }
}

///|
/// 过 `ms` 毫秒后画一帧。
fn Stage::draw(self : Stage, root : @ui.Div, ms~ : Double = 0.0) -> Unit {
  self.now.val += ms
  self.window.draw(root.into_any(), 400.0, 300.0, 1.0)
}

///|
fn Stage::pending(self : Stage) -> Bool {
  self.window.next_frame_at() is Some(_)
}

///|
/// 颜色为 `c` 的矩形变换之后在窗口里的范围；没有画出来时为 `None`。
fn Stage::shown(self : Stage, c : @scene.Rgba) -> @scene.Bounds? {
  for quad in self.window.scene().quads() {
    if quad.background is Solid(color) &&
      color.r == c.r &&
      color.g == c.g &&
      color.b == c.b {
      return Some(quad.transform.map_bounds(quad.bounds))
    }
  }
  None
}

///|
fn Stage::alpha(self : Stage, c : @scene.Rgba) -> Float {
  for quad in self.window.scene().quads() {
    if quad.background is Solid(color) &&
      color.r == c.r &&
      color.g == c.g &&
      color.b == c.b {
      return color.a
    }
  }
  0.0
}

///|
fn even(ms : Double) -> @ui.Transition {
  @ui.Transition::new(ms).with_easing(Linear)
}

// ---- 编号、起点、播完回调 ----

///|
test "不传 id：不同调用处各记各的，同一处跨帧接着走" {
  let r = rig()
  let targets : Ref[(Float, Float)] = Ref((0.0, 0.0))
  let body = (w : @ui.Window) => {
    (
      w.transition(targets.val.0, even(100.0)),
      w.transition(targets.val.1, even(200.0)),
    )
  }
  assert_eq(r.frame(body), (0.0, 0.0))
  targets.val = (10.0, 10.0)
  r.frame(body) |> ignore
  r.advance(50.0)
  assert_eq(r.frame(body), (5.0, 2.5))
}

///|
test "from：第一次出现时从它出发，之后不再看它" {
  let r = rig()
  let target : Ref[Float] = Ref(1.0)
  let body = (w : @ui.Window) => w.transition(target.val, even(100.0), from=0.0)
  assert_eq(r.frame(body), 0.0)
  assert_true(r.pending())
  r.advance(50.0)
  assert_eq(r.frame(body), 0.5)
  r.advance(50.0)
  assert_eq(r.frame(body), 1.0)
  r.advance(50.0)
  assert_eq(r.frame(body), 1.0)
  assert_false(r.pending())
  // 弹簧同样
  let spring = (w : @ui.Window) => {
    w.spring((100.0 : Float), @ui.Spring::new(200.0), from=0.0)
  }
  assert_eq(r.frame(spring), 0.0)
  r.advance(60.0)
  let mid = r.frame(spring)
  assert_true(mid > 5.0 && mid < 95.0)
}

///|
test "on_finish：每次到达目标调用一次，中途换目标、停着不动都不调用" {
  let r = rig()
  let finished = Ref(0)
  let target : Ref[Float] = Ref(0.0)
  let done = (_ : @ui.Window, _ : @ui.App) => finished.val += 1
  let body = (w : @ui.Window) => {
    w.transition(target.val, even(100.0), on_finish=done)
  }
  r.frame(body) |> ignore
  r.frame(body) |> ignore
  assert_eq(finished.val, 0)
  target.val = 1.0
  r.frame(body) |> ignore
  r.advance(50.0)
  r.frame(body) |> ignore
  // 中途反向
  target.val = 0.0
  r.frame(body) |> ignore
  r.advance(40.0)
  r.frame(body) |> ignore
  assert_eq(finished.val, 0)
  r.advance(100.0)
  r.frame(body) |> ignore
  r.frame(body) |> ignore
  assert_eq(finished.val, 1)
  // 减少动态效果：直接到达，也算到达
  r.app.set_reduce_motion(true)
  target.val = 1.0
  r.frame(body) |> ignore
  r.frame(body) |> ignore
  assert_eq(finished.val, 2)
}

///|
test "on_finish：弹簧、关键帧、进出场、依次播放、with_animation 各调用一次" {
  let r = rig()
  let log : Array[String] = []
  let on = (name : String) => (_ : @ui.Window, _ : @ui.App) => log.push(name)
  let present = Ref(true)
  let target : Ref[Float] = Ref(0.0)
  let frames = @ui.Keyframes::new([
    @ui.Keyframe::new(0.0, (0.0 : Float)),
    @ui.Keyframe::new(1.0, 1.0),
  ])
  let body = (w : @ui.Window) => {
    w.spring(
      target.val,
      @ui.Spring::new(100.0).with_epsilon(0.1),
      on_finish=on("弹簧"),
    )
    |> ignore
    w.animate_keyframes(
      frames,
      @ui.Timing::new(100.0),
      on_finish=on("关键帧"),
    )
    |> ignore
    @ui.Presence::new(present.val)
    .with_transition(even(100.0))
    .on_finish((present, _, _) => {
      log.push(if present { "进场" } else { "退场" })
    })
    .sample(w)
    |> ignore
    @ui.Sequence::new((0.0 : Float))
    .with_step(1.0, even(50.0))
    .with_step(2.0, even(50.0))
    .on_finish(on("依次播放"))
    .sample(w)
    |> ignore
  }
  r.frame(body)
  target.val = 10.0
  r.frame(body)
  assert_eq(log, [])
  for _ in 0..<40 {
    r.advance(20.0)
    r.frame(body)
  }
  log.sort()
  let expected = ["关键帧", "进场", "弹簧", "依次播放"]
  expected.sort()
  assert_eq(log, expected)
  log.clear()
  present.val = false
  for _ in 0..<10 {
    r.frame(body)
    r.advance(20.0)
  }
  assert_eq(log, ["退场"])
  // 元素上的动画
  let s = stage()
  let ended = Ref(0)
  let root = () => {
    @ui.div().child(
      @ui.div().size(10.0).bg(color(1))
      |> @ui.with_animation(@ui.Animation::new(100.0), (d, t) => d.opacity(t), on_finish=(
        _,
        _,
      ) => ended.val += 1),
    )
  }
  s.draw(root())
  s.draw(root(), ms=50.0)
  assert_eq(ended.val, 0)
  s.draw(root(), ms=60.0)
  s.draw(root(), ms=60.0)
  assert_eq(ended.val, 1)
}

///|
test "弹簧的初速度：松手那一帧接上手指的速度，按住不动的时间不算" {
  let r = rig()
  let held = Ref(true)
  let run = (velocity : Float?) => {
    let id = "drag-\{velocity.unwrap_or(0.0)}"
    let at : Ref[Float] = Ref(50.0)
    let body = (w : @ui.Window) => {
      w.spring(
        at.val,
        @ui.Spring::new(300.0).with_travel(!held.val),
        id~,
        velocity?,
      )
    }
    held.val = true
    r.frame(body) |> ignore
    // 按住很久没有重画
    r.advance(3000.0)
    held.val = false
    at.val = 0.0
    let first = r.frame(body)
    r.advance(16.0)
    let second = r.frame(body)
    r.advance(16.0)
    // 后面几帧接着传同一个速度，不会再加一次
    (first, second, r.frame(body))
  }
  let (first, still, _) = run(None)
  assert_eq(first, 50.0)
  assert_true(still < 50.0)
  let (first, thrown, later) = run(Some(2000.0))
  assert_eq(first, 50.0)
  // 往反方向甩：先继续往外走
  assert_true(thrown > 70.0)
  assert_true(later - thrown < thrown - first)
}

///|
test "repeat_synced：先后出现的两个动画进度相同" {
  let s = stage()
  let bar = (c : UInt32, animation : @ui.Animation) => {
    @ui.div().h(10.0).bg(color(c))
    |> @ui.with_animation(
      animation,
      (d, t) => d.w(t * 100.0 + 1.0),
      id="bar-\{c}",
    )
  }
  let second = Ref(false)
  let root = (animation : @ui.Animation) => {
    let root = @ui.div().child(bar(1, animation))
    if second.val {
      root.child(bar(2, animation))
    } else {
      root
    }
  }
  let synced = @ui.Animation::new(400.0).repeat_synced()
  s.draw(root(synced), ms=30.0)
  second.val = true
  s.draw(root(synced), ms=70.0)
  // 时钟在 1100 毫秒：1100 mod 400 = 300
  assert_eq(s.shown(color(1)).unwrap().width, 76.0)
  assert_eq(s.shown(color(2)).unwrap().width, 76.0)
}

///|
test "with_max_fps：按上限安排下一帧，不合法的值不起作用" {
  let s = stage()
  let root = (fps : Double) => {
    @ui.div().child(
      @ui.div().size(10.0).bg(color(1))
      |> @ui.with_animation(
        @ui.Animation::new(1000.0).repeat().with_max_fps(fps),
        (d, t) => d.opacity(t),
      ),
    )
  }
  s.draw(root(20.0))
  assert_eq(s.window.next_frame_at(), Some(1050.0))
  s.draw(root(0.0))
  assert_eq(s.window.next_frame_at(), Some(1000.0))
}

// ---- 样式颜色 ----

///|
test "Div::transition：悬停时颜色逐渐变化，移开后退回，没有动画时不请求重绘" {
  let s = stage()
  let a = @scene.Rgba::{ r: 0.0, g: 0.0, b: 0.0, a: 1.0, }
  let b = @scene.Rgba::{ r: 1.0, g: 1.0, b: 1.0, a: 1.0, }
  let inherited = Ref(a)
  let root = () => {
    @ui.div().child(
      @ui.div()
      .id("row")
      .size(50.0)
      .bg(a)
      .hover(h => h.bg(b).text_color(b))
      .transition(even(100.0))
      .child(@ui.canvas((_, w) => inherited.val = w.inherited_text_color(a))),
    )
  }
  let background = () => {
    guard s.window.scene().quads()[0].background is Solid(c) else {
      abort("不是纯色")
    }
    c
  }
  s.draw(root())
  assert_eq(background(), a)
  assert_false(s.pending())
  move_to(s.window, 10.0, 10.0)
  s.draw(root())
  assert_eq(background(), a)
  assert_true(s.pending())
  s.draw(root(), ms=50.0)
  assert_eq(background(), { r: 0.5, g: 0.5, b: 0.5, a: 1.0, })
  assert_eq(inherited.val, { r: 0.5, g: 0.5, b: 0.5, a: 1.0, })
  s.draw(root(), ms=50.0)
  assert_eq(background(), b)
  s.draw(root(), ms=10.0)
  assert_false(s.pending())
  move_to(s.window, 200.0, 200.0)
  s.draw(root())
  s.draw(root(), ms=50.0)
  assert_eq(inherited.val.r, 0.5)
  s.draw(root(), ms=60.0)
  s.draw(root())
  assert_eq(background(), a)
  assert_eq(inherited.val, a)
  assert_false(s.pending())
}

///|
test "Div::transition：平时没有背景时按悬停色的色相淡入，不发黑；减少动态效果时直接切换" {
  let s = stage()
  let c = @scene.Rgba::{ r: 1.0, g: 0.5, b: 0.25, a: 1.0, }
  let root = () => {
    @ui.div().child(
      @ui.div().size(50.0).hover(h => h.bg(c)).transition(even(100.0)),
    )
  }
  s.draw(root())
  assert_eq(s.window.scene().quads().length(), 0)
  move_to(s.window, 10.0, 10.0)
  s.draw(root())
  s.draw(root(), ms=50.0)
  assert_eq(s.alpha(c), 0.5)
  move_to(s.window, 200.0, 200.0)
  s.draw(root())
  s.draw(root(), ms=100.0)
  assert_eq(s.window.scene().quads().length(), 0)
  s.app.set_reduce_motion(true)
  move_to(s.window, 10.0, 10.0)
  s.draw(root())
  assert_eq(s.alpha(c), 1.0)
  assert_false(s.pending())
}

// ---- 尺寸 ----

///|
test "animate_size：内容变高变矮时后面的元素跟着平滑移动，超出部分裁掉" {
  let s = stage()
  let height : Ref[Float] = Ref(40.0)
  let root = () => {
    @ui.div()
    .flex_col()
    .child(
      @ui.div().h(height.val).bg(color(1)) |> @ui.animate_size(even(100.0)),
    )
    .child(@ui.div().h(10.0).bg(color(2)))
  }
  let next_y = () => s.shown(color(2)).unwrap().y
  s.draw(root())
  assert_eq(next_y(), 40.0)
  assert_false(s.pending())
  height.val = 140.0
  // 变化的那一帧还在原来的高度，没有先跳过去
  s.draw(root())
  assert_eq(next_y(), 40.0)
  assert_eq(quad_of(s.window, color(1)).content_mask.bounds.bottom(), 40.0)
  assert_true(s.pending())
  s.draw(root(), ms=50.0)
  assert_eq(next_y(), 90.0)
  s.draw(root(), ms=50.0)
  s.draw(root())
  assert_eq(next_y(), 140.0)
  assert_false(s.pending())
  // 变矮，中途又变高
  height.val = 40.0
  s.draw(root())
  s.draw(root(), ms=50.0)
  assert_eq(next_y(), 90.0)
  height.val = 140.0
  s.draw(root())
  assert_eq(next_y(), 90.0)
  s.draw(root(), ms=200.0)
  s.draw(root())
  assert_eq(next_y(), 140.0)
  assert_false(s.pending())
}

///|
test "animate_size：宽度也过渡；容器变窄引起的变化直接跟上" {
  let s = stage()
  let width : Ref[Float] = Ref(40.0)
  let row = () => {
    @ui.div()
    .flex_row()
    .child(
      @ui.div().w(width.val).h(20.0).bg(color(1))
      |> @ui.animate_size(even(100.0), width=true),
    )
    .child(@ui.div().w(10.0).h(20.0).bg(color(2)))
  }
  s.draw(row())
  assert_eq(s.shown(color(2)).unwrap().x, 40.0)
  width.val = 80.0
  s.draw(row())
  s.draw(row(), ms=50.0)
  assert_eq(s.shown(color(2)).unwrap().x, 60.0)
  // 折行：容器从 100 变到 50，两块从一行变成两行
  let s = stage()
  let outer : Ref[Float] = Ref(100.0)
  let wrap = () => {
    @ui.div()
    .w(outer.val)
    .flex_col()
    .child(
      @ui.div()
      .flex_row()
      .flex_wrap()
      .child(@ui.div().w(40.0).h(20.0).flex_none())
      .child(@ui.div().w(40.0).h(20.0).flex_none())
      |> @ui.animate_size(even(100.0)),
    )
    .child(@ui.div().h(10.0).bg(color(3)))
  }
  s.draw(wrap())
  assert_eq(s.shown(color(3)).unwrap().y, 20.0)
  outer.val = 50.0
  s.draw(wrap())
  s.draw(wrap())
  assert_eq(s.shown(color(3)).unwrap().y, 40.0)
  assert_false(s.pending())
}

// ---- 列表 ----

///|
/// 每项 20 高的列表，后面跟一块 `color(99)`。
fn listing(items : Array[Int32], clicks : Array[Int32]) -> @ui.Div {
  @ui.div()
  .flex_col()
  .w(100.0)
  .child(
    @ui.animated_list(
      items,
      i => "\{i}",
      i => {
        @ui.div()
        .id("cell")
        .h(20.0)
        .bg(color(i.reinterpret_as_uint()))
        .on_click((_, _, _) => clicks.push(i))
        .into_any()
      },
      transition=even(100.0),
    ),
  )
  .child(@ui.div().h(5.0).bg(color(99)))
}

///|
test "animated_list：第一次出现不播放；插入时新项淡入，后面的项和列表高度平滑让位" {
  let s = stage()
  s.draw(listing([1, 2], []))
  assert_eq(s.shown(color(2)).unwrap().y, 20.0)
  assert_eq(s.alpha(color(1)), 1.0)
  assert_false(s.pending())
  s.draw(listing([1, 3, 2], []))
  assert_eq(s.shown(color(2)).unwrap().y, 20.0)
  assert_eq(s.shown(color(99)).unwrap().y, 40.0)
  s.draw(listing([1, 3, 2], []), ms=50.0)
  assert_eq(s.alpha(color(3)), 0.5)
  assert_eq(s.shown(color(3)).unwrap().y, 20.0)
  assert_eq(s.shown(color(2)).unwrap().y, 30.0)
  assert_eq(s.shown(color(99)).unwrap().y, 50.0)
  s.draw(listing([1, 3, 2], []), ms=60.0)
  s.draw(listing([1, 3, 2], []))
  assert_eq(s.alpha(color(3)), 1.0)
  assert_eq(s.shown(color(2)).unwrap().y, 40.0)
  assert_eq(s.shown(color(99)).unwrap().y, 60.0)
  assert_false(s.pending())
}

///|
test "animated_list：删掉的项在原处淡出、点不到，播完才卸载；退场中加回来接着用" {
  let s = stage()
  let clicks = []
  s.draw(listing([1, 2, 3], clicks))
  s.draw(listing([1, 3], clicks))
  s.draw(listing([1, 3], clicks), ms=50.0)
  assert_eq(s.alpha(color(2)), 0.5)
  assert_eq(s.shown(color(2)).unwrap().y, 20.0)
  assert_eq(s.shown(color(3)).unwrap().y, 30.0)
  // 点在 2 和 3 重叠的地方：只有 3 收到
  move_to(s.window, 10.0, 35.0)
  press_at(s.window, 10.0, 35.0)
  release_at(s.window, 10.0, 35.0)
  assert_eq(clicks, [3])
  // 又加回来：从现在的不透明度接着进场，3 从现在的位置退回去
  s.draw(listing([1, 2, 3], clicks))
  assert_eq(s.alpha(color(2)), 0.5)
  assert_eq(s.shown(color(3)).unwrap().y, 30.0)
  s.draw(listing([1, 2, 3], clicks), ms=200.0)
  s.draw(listing([1, 2, 3], clicks))
  assert_eq(s.alpha(color(2)), 1.0)
  assert_eq(s.shown(color(3)).unwrap().y, 40.0)
  // 全部删掉
  s.draw(listing([], clicks))
  s.draw(listing([], clicks), ms=200.0)
  assert_true(s.shown(color(1)) is None)
  s.draw(listing([], clicks))
  assert_eq(s.shown(color(99)).unwrap().y, 0.0)
  assert_false(s.pending())
}

///|
test "animated_list：换位时两项各自滑到新位置；中途再换从现在的位置出发" {
  let s = stage()
  s.draw(listing([1, 2, 3], []))
  s.draw(listing([3, 2, 1], []))
  assert_eq(s.shown(color(1)).unwrap().y, 0.0)
  s.draw(listing([3, 2, 1], []), ms=25.0)
  assert_eq(s.shown(color(1)).unwrap().y, 10.0)
  assert_eq(s.shown(color(2)).unwrap().y, 20.0)
  assert_eq(s.shown(color(3)).unwrap().y, 30.0)
  s.draw(listing([1, 2, 3], []))
  assert_eq(s.shown(color(1)).unwrap().y, 10.0)
  assert_eq(s.shown(color(3)).unwrap().y, 30.0)
  s.draw(listing([1, 2, 3], []), ms=100.0)
  assert_eq(s.shown(color(1)).unwrap().y, 0.0)
  s.draw(listing([1, 2, 3], []))
  assert_false(s.pending())
  // 减少动态效果：一步到位
  s.app.set_reduce_motion(true)
  s.draw(listing([3, 1], []))
  assert_true(s.shown(color(2)) is None)
  assert_eq(s.shown(color(3)).unwrap().y, 0.0)
  s.draw(listing([3, 1], []))
  assert_eq(s.shown(color(99)).unwrap().y, 40.0)
}

///|
test "animated_list：moving 只在滑动时调用，交叉时是 1，两头平滑；滑动中的画在停着的上面" {
  let s = stage()
  let lifts : Map[Int32, Float] = Map([])
  let list = (items : Array[Int32]) => {
    lifts.clear()
    @ui.div()
    .w(100.0)
    .child(
      @ui.animated_list(
        items,
        i => "\{i}",
        i => @ui.div().h(20.0).bg(color(i.reinterpret_as_uint())).into_any(),
        transition=even(100.0),
        moving=(item, t) => {
          // 从里面的背景色认不出是哪一项，按调用顺序记
          lifts[lifts.length()] = t
          item.bg(color(50).opacity(t))
        },
      ),
    )
  }
  let order = () => {
    s.window
    .scene()
    .quads()
    .iter()
    .filter_map(quad => {
      match quad.background {
        Solid(c) if c == color(1) => Some(1)
        Solid(c) if c == color(2) => Some(2)
        Solid(c) if c == color(3) => Some(3)
        _ => None
      }
    })
    .collect()
  }
  s.draw(list([1, 2, 3]))
  assert_eq(lifts.length(), 0)
  // 1 和 3 对调，2 不动
  s.draw(list([3, 2, 1]))
  assert_eq(lifts.length(), 0)
  // 走了 40 里的 2，是自身高度的十分之一
  s.draw(list([3, 2, 1]), ms=5.0)
  assert_eq(lifts.length(), 2)
  assert_true((lifts[0] - 0.4).abs() < 0.001)
  s.draw(list([3, 2, 1]), ms=45.0)
  assert_eq(lifts[0], 1.0)
  assert_eq(order(), [2, 3, 1])
  s.draw(list([3, 2, 1]), ms=45.0)
  assert_true((lifts[1] - 0.4).abs() < 0.001)
  s.draw(list([3, 2, 1]), ms=10.0)
  assert_eq(lifts.length(), 0)
  assert_eq(order(), [3, 2, 1])
  assert_false(s.pending())
  // 刚走一点又换回来：幅度从此刻的值往下落，不跳
  s.draw(list([1, 2, 3]))
  s.draw(list([1, 2, 3]), ms=5.0)
  let before = lifts[0]
  s.draw(list([3, 2, 1]))
  assert_true((lifts[0] - before).abs() < 0.001)
  s.draw(list([3, 2, 1]), ms=1.0)
  assert_true((lifts[0] - before).abs() < 0.05)
}

///|
test "animated_list：几项同时滑动时，挪得最远的画在最上面，途中不换；一样远的按列表顺序" {
  let s = stage()
  let list = (items : Array[Int32]) => {
    @ui.div()
    .w(100.0)
    .child(
      @ui.animated_list(
        items,
        i => "\{i}",
        i => @ui.div().h(20.0).bg(color(i.reinterpret_as_uint())).into_any(),
        transition=even(100.0),
        moving=(item, t) => item.bg(color(50).opacity((t * 4.0).min(1.0))),
      ),
    )
  }
  let order = () => {
    let found = []
    for quad in s.window.scene().quads() {
      for i in 1..<5 {
        if quad.background == Solid(color(i.reinterpret_as_uint())) {
          found.push(i)
        }
      }
    }
    found
  }
  s.draw(list([1, 2, 3, 4]))
  // 把第三项提到最前面：它挪 40，让位的两项各挪 20，第四项不动
  s.draw(list([3, 1, 2, 4]))
  for _ in 0..<9 {
    s.draw(list([3, 1, 2, 4]), ms=10.0)
    assert_eq(order(), [4, 1, 2, 3])
  }
  s.draw(list([3, 1, 2, 4]), ms=20.0)
  assert_eq(order(), [3, 1, 2, 4])
  // 从最前面放到第三位也一样
  s.draw(list([1, 2, 3, 4]))
  s.draw(list([1, 2, 3, 4]), ms=50.0)
  assert_eq(order(), [4, 1, 2, 3])
}

///|
test "hold_motion：期间动画的时间不走，之后接着走；定时器照常，可以嵌套" {
  let r = rig()
  let target : Ref[Float] = Ref(0.0)
  let body = (w : @ui.Window) => {
    (
      w.transition(target.val, even(100.0)),
      w.spring(target.val, @ui.Spring::new(300.0)),
    )
  }
  r.frame(body) |> ignore
  target.val = 100.0
  let (_, first) = r.frame(body)
  assert_eq(first, 0.0)
  r.app.hold_motion(() => {
    r.advance(60.0)
    r.app.hold_motion(() => r.advance(30.0))
  })
  assert_eq(r.app.now() - r.app.motion_time(), 90.0)
  r.advance(20.0)
  let (x, held) = r.frame(body)
  assert_eq(x, 20.0)
  // 和没有停顿时走 20 毫秒一样
  let q = rig()
  target.val = 0.0
  q.frame(body) |> ignore
  target.val = 100.0
  q.frame(body) |> ignore
  q.advance(20.0)
  assert_eq(q.frame(body).1, held)
}

// ---- 共享元素 ----

///|
fn cover(c : UInt32, width : Float, height : Float) -> @ui.Div {
  @ui.div().w(width).h(height).bg(color(c))
}

///|
test "共享元素：换到另一处时从旧位置飞过去，等比盖满、裁到当时的范围，画在最上面" {
  let s = stage()
  let open = Ref(false)
  let root = () => {
    let place = if open.val {
      @ui.div()
      .absolute()
      .left(100.0)
      .top(100.0)
      .w(200.0)
      .h(100.0)
      .overflow_hidden()
      .child(
        @ui.shared_element(
          "cover",
          cover(2, 200.0, 100.0),
          transition=even(100.0),
        ),
      )
    } else {
      @ui.div().child(
        @ui.shared_element(
          "cover",
          cover(1, 40.0, 40.0),
          radius=8.0,
          transition=even(100.0),
        ),
      )
    }
    @ui.div()
    .size_full()
    .child(place)
    .child(@ui.div().absolute().top(0.0).left(0.0).size(20.0).bg(color(5)))
  }
  s.draw(root())
  open.val = true
  s.draw(root())
  // 起点：盖满 40x40，宽的部分裁掉
  let quad = quad_of(s.window, color(2))
  assert_eq(quad.clip.bounds, @scene.Bounds::new(0.0, 0.0, 40.0, 40.0))
  assert_eq(quad.clip.corner_radii.top_left, 8.0)
  assert_eq(s.shown(color(2)), Some(@scene.Bounds::new(-20.0, 0.0, 80.0, 40.0)))
  // 最后画，盖住后面的兄弟
  let quads = s.window.scene().quads()
  assert_eq(quads[quads.length() - 1].background, Solid(color(2)))
  s.draw(root(), ms=50.0)
  let quad = quad_of(s.window, color(2))
  assert_eq(quad.clip.bounds, @scene.Bounds::new(50.0, 50.0, 120.0, 70.0))
  assert_eq(quad.clip.corner_radii.top_left, 4.0)
  s.draw(root(), ms=60.0)
  assert_eq(
    s.shown(color(2)),
    Some(@scene.Bounds::new(100.0, 100.0, 200.0, 100.0)),
  )
  assert_false(s.pending())
  // 飞到一半切回去：从看得见的位置出发
  open.val = false
  s.draw(root())
  s.draw(root(), ms=50.0)
  open.val = true
  s.draw(root())
  assert_eq(
    quad_of(s.window, color(2)).clip.bounds,
    @scene.Bounds::new(50.0, 50.0, 120.0, 70.0),
  )
}

///|
test "共享元素：两处同时在时飞向上层的，途中只画一个；布局移动、减少动态效果时不飞" {
  let s = stage()
  let open = Ref(false)
  let top : Ref[Float] = Ref(0.0)
  let root = () => {
    let root = @ui.div()
      .size_full()
      .child(
        @ui.div()
        .mt(top.val)
        .child(
          @ui.shared_element(
            "cover",
            cover(1, 40.0, 40.0),
            transition=even(100.0),
          ),
        ),
      )
    if open.val {
      root.child(
        @ui.deferred(
          @ui.div()
          .absolute()
          .left(200.0)
          .top(100.0)
          .child(
            @ui.shared_element(
              "cover",
              cover(2, 80.0, 80.0),
              transition=even(100.0),
            ),
          ),
        ),
      )
    } else {
      root
    }
  }
  s.draw(root())
  // 自己挪了位置：直接跟上
  top.val = 30.0
  s.draw(root())
  assert_eq(s.shown(color(1)).unwrap().y, 30.0)
  assert_false(s.pending())
  open.val = true
  s.draw(root())
  assert_true(s.shown(color(1)) is None)
  assert_eq(s.shown(color(2)), Some(@scene.Bounds::new(0.0, 30.0, 40.0, 40.0)))
  s.draw(root(), ms=110.0)
  assert_true(s.shown(color(1)) is Some(_))
  assert_eq(s.shown(color(2)).unwrap().x, 200.0)
  // 弹层关掉：飞回下面那个
  open.val = false
  s.draw(root())
  assert_eq(s.shown(color(1)).unwrap().x, 200.0)
  s.draw(root(), ms=110.0)
  s.app.set_reduce_motion(true)
  open.val = true
  s.draw(root())
  assert_eq(s.shown(color(2)).unwrap().x, 200.0)
  assert_false(s.pending())
}

///|
test "共享元素：同一个辅助函数画的两种大小也会飞，中途切回来接着飞；慢慢变大、窗口缩放时直接跟上" {
  let s = stage()
  let size : Ref[Float] = Ref(40.0)
  let root = () => {
    @ui.div().child(
      @ui.shared_element(
        "cover",
        cover(1, size.val, size.val),
        transition=even(100.0),
      ),
    )
  }
  let width = () => s.shown(color(1)).unwrap().width
  s.draw(root())
  size.val = 140.0
  s.draw(root())
  assert_eq(width(), 40.0)
  s.draw(root(), ms=50.0)
  assert_eq(width(), 90.0)
  size.val = 40.0
  s.draw(root())
  assert_eq(width(), 90.0)
  s.draw(root(), ms=110.0)
  assert_eq(width(), 40.0)
  size.val = 46.0
  s.draw(root())
  assert_eq(width(), 46.0)
  assert_false(s.pending())
  // 窗口变大，封面跟着变大
  size.val = 200.0
  s.window.draw(root().into_any(), 800.0, 600.0, 1.0)
  assert_eq(width(), 200.0)
  assert_false(s.pending())
}

///|
test "共享元素在缓存视图里：换地方时照样从旧位置起飞" {
  let s = stage()
  let (cached, _) = panel(s.app, (_, _) => {
    @ui.div()
    .size_full()
    .child(
      @ui.shared_element("cover", cover(1, 40.0, 40.0), transition=even(100.0)),
    )
  })
  let open = Ref(false)
  let (root, _) = host(s.app, s.window, () => {
    if open.val {
      @ui.div()
      .pt(100.0)
      .child(
        @ui.shared_element(
          "cover",
          cover(2, 40.0, 40.0),
          transition=even(100.0),
        ),
      )
    } else {
      @ui.div().child(@ui.cached_view(cached, box100()))
    }
  })
  let frame = (ms : Double) => {
    s.now.val += ms
    root.notify(s.app)
    render(s.window)
  }
  frame(0.0)
  frame(10.0)
  open.val = true
  frame(0.0)
  assert_eq(s.shown(color(2)).unwrap().y, 0.0)
  frame(110.0)
  assert_eq(s.shown(color(2)).unwrap().y, 100.0)
  open.val = false
  frame(0.0)
  assert_eq(s.shown(color(1)).unwrap().y, 100.0)
  frame(50.0)
  assert_eq(s.shown(color(1)).unwrap().y, 50.0)
}
