// 增删、换位带动画的列表（与 Compose 的 `Modifier.animateItem`、Flutter 的
// `AnimatedList` 相同）。
//
// 新来的项在自己的位置上按进度出现；删掉的项退出布局，留在原处按进度消失；其余的
// 项从上一帧的位置滑到新位置。滑动只是预绘制时的偏移，布局一步到位：项增删、换位的
// 那一帧，把新旧位置之差记成偏移，之后收到 0。别的原因引起的移动（某一项自己变高、
// 列表滚动）照常立刻生效。

///|
/// 列表里一项跨帧的状态。
priv struct ListItemMotion {
  key : String
  /// 画出这一项。删掉之后用最后一次的数据继续画，直到退场播完
  mut build : () -> AnyElement
  /// 0（不在）到 1（完全在场）
  presence : ValueTransition
  mut leaving : Bool
  /// 上一帧在容器里的位置，没有画过时为 `None`
  mut place : @scene.Bounds?
  /// 从哪个偏移开始、什么时候开始收到 0
  mut offset : Point
  mut moved_at : Double
}

///|
/// `animated_list` 跨帧的状态。
priv struct ListMotion {
  mut items : Array[ListItemMotion]
  /// 上一帧在场的各项，按顺序
  mut order : Array[String]
  /// 这一帧有增删或换位
  mut moved : Bool
}

///|
/// 这一项此刻的偏移，第二个值是还在不在动。
fn ListItemMotion::offset(
  self : ListItemMotion,
  policy : Transition,
  now : Double,
) -> (Point, Bool) {
  if self.offset.x == 0.0 && self.offset.y == 0.0 {
    return (self.offset, false)
  }
  let (progress, status) = policy.progress(
    (now - self.moved_at).max(0.0),
    policy.duration,
  )
  if status == Finished {
    self.offset = { x: 0.0, y: 0.0, }
    return (self.offset, false)
  }
  let left : Float = 1.0 - policy.easing.sample(progress)
  ({ x: self.offset.x * left, y: self.offset.y * left, }, true)
}

///|
priv struct AnimatedList {
  id : String
  loc : SourceLoc
  items : Array[(String, () -> AnyElement)]
  container : Div
  policy : Transition
  effect : (Div, Float) -> Div
  resize : Bool
  mut child : AnyElement?
}

///|
/// 增删、换位带动画的一组元素：`items` 变了，新来的项淡入，删掉的项在原处淡出，其余
/// 的项滑到新位置，列表的高度也跟着平滑变化。数据照常放在数组里直接增删，不用通知
/// 列表：
///
/// ```
/// @ui.animated_list(self.todos, todo => todo.id, todo => row(todo, cx).into_any())
/// ```
///
/// - `key` 给每一项一个稳定、互不相同的编号，不要用下标。
/// - `render` 画一项。删掉的项在退场期间用最后一次的数据继续画，点不到；所以里面
///   只用传进来的这一项，不要再按下标去取数据。
/// - `container` 决定排法，默认从上往下排；间距、横排、折行都设在它上面，例如
///   `container=@ui.div().flex_row().flex_wrap().gap(8.0)`。
/// - `transition` 是出现、消失和移动共用的时长和缓动。
/// - `effect` 按进度（0 到 1）给出现、消失中的项加效果，默认只改不透明度，还可以加
///   `scale`、`translate`；进度到 1 之后不再调用。
/// - `resize=false` 时列表的高度直接变化。容器自己定了高度或能滚动时传 `false`。
///
/// 第一次出现时已有的项不播放动画。每一项每帧都会构建，适合几十到几百项；更长的列表
/// 用 `uniform_list` 或 `list`，它们没有增删动画。
#callsite(autofill(loc))
pub fn[T] animated_list(
  items : Array[T],
  key : (T) -> String,
  render : (T) -> AnyElement,
  container~ : Div = div().flex_col(),
  transition~ : Transition = Transition::new(250.0),
  effect~ : (Div, Float) -> Div = (item, t) => item.opacity(t),
  resize~ : Bool = true,
  id? : String,
  loc~ : SourceLoc,
) -> AnyElement {
  AnyElement::new(AnimatedList::{
    id: motion_id(id, loc),
    loc,
    items: items.map(item => (key(item), () => render(item))),
    container,
    policy: transition,
    effect,
    resize,
    child: None,
  })
}

///|
/// 对照这一帧的各项更新状态：没见过的开始进场，不见了的开始退场，退场播完的丢掉。
fn AnimatedList::sync(
  self : AnimatedList,
  state : ListMotion,
  first : Bool,
  window : Window,
) -> Unit {
  let now = window.app.now()
  let known : Map[String, ListItemMotion] = Map([])
  for item in state.items {
    known[item.key] = item
  }
  let present = []
  let order = []
  let seen = @hashset.HashSet([])
  for i, entry in self.items {
    let (name, build) = entry
    let key = if seen.contains(name) {
      window.report_shared_motion(
        "\{window.global_element_id()}/\{name}",
        self.loc,
      )
      "\{name}#\{i}"
    } else {
      name
    }
    seen.insert(key)
    order.push(key)
    let item = match known.get(key) {
      Some(item) => {
        item.build = build
        item.leaving = false
        item
      }
      None =>
        {
          key,
          build,
          presence: if first {
            ValueTransition::new([1.0], self.policy, now)
          } else {
            ValueTransition::starting([0.0], [1.0], self.policy, now)
          },
          leaving: false,
          place: None,
          offset: { x: 0.0, y: 0.0, },
          moved_at: now,
        }
    }
    present.push(item)
  }
  state.moved = !first && order != state.order
  state.order = order
  // 退场的项排在前面，画在其余的下面
  let items = []
  for item in state.items {
    if !seen.contains(item.key) && item.place is Some(_) {
      item.leaving = true
      let (_, status) = item.presence.sample(
        [0.0],
        self.policy,
        now,
        window.app.reduce_motion(),
      )
      if status is (Delayed | Running) {
        items.push(item)
      }
    }
  }
  items.append(present)
  state.items = items
}

///|
impl Element for AnimatedList with fn request_layout(self, window) {
  window.with_element_id(Some(self.id), () => {
    let key = window.global_element_id() + "#list"
    let (state, first) = match window.element_state(key) {
      Some(ListSlot(state)) => (state, false)
      _ => {
        let state = { items: [], order: [], moved: false, }
        window.set_element_state(key, ListSlot(state))
        (state, true)
      }
    }
    self.sync(state, first, window)
    let now = window.app.now()
    let borders = self.container.style.border_widths
    for item in state.items {
      let goal = if item.leaving { 0.0 } else { 1.0 }
      let (value, status) = item.presence.sample(
        [goal],
        self.policy,
        now,
        window.app.reduce_motion(),
      )
      if status is (Delayed | Running) {
        window.request_animation_frame()
      }
      let progress = Float::from_double(value[0])
      let wrapper = div().id("item-\{item.key}")
      if item.leaving && item.place is Some(place) {
        // 退出布局，留在原来的位置和大小
        wrapper
        .absolute()
        .left(place.x - borders.left)
        .top(place.y - borders.top)
        .w(place.width)
        .h(place.height)
        .child(window.inert_element(item.build))
        |> ignore
      } else {
        wrapper.child((item.build)()) |> ignore
      }
      let wrapper = if progress < 1.0 {
        (self.effect)(wrapper, progress)
      } else {
        wrapper
      }
      self.container.child(
        AnyElement::new(ListEntry::{
          list: state,
          item,
          policy: self.policy,
          child: wrapper.into_any(),
        }),
      )
      |> ignore
    }
    let child = if self.resize {
      animate_size(self.container, self.policy, id="size")
    } else {
      self.container.into_any()
    }
    self.child = Some(child)
    child.request_layout(window)
  })
}

///|
impl Element for AnimatedList with fn prepaint(self, bounds, window) {
  if self.child is Some(child) {
    window.with_element_id(Some(self.id), () => {
      child.bounds = bounds
      child.element.prepaint(bounds, window)
    })
  }
}

///|
impl Element for AnimatedList with fn paint(self, _bounds, window) {
  if self.child is Some(child) {
    child.paint(window)
  }
}

///|
/// 列表里的一项：布局节点就是里面元素的节点，预绘制时按偏移挪开。
priv struct ListEntry {
  list : ListMotion
  item : ListItemMotion
  policy : Transition
  child : AnyElement
}

///|
impl Element for ListEntry with fn request_layout(self, window) {
  self.child.request_layout(window)
}

///|
impl Element for ListEntry with fn prepaint(self, bounds, window) {
  let item = self.item
  let now = window.app.now()
  let layout = window.layout(self.child.layout_id)
  if window.app.reduce_motion() || self.policy.duration <= 0.0 {
    item.offset = { x: 0.0, y: 0.0, }
  } else if self.list.moved && item.place is Some(old) {
    let (offset, _) = item.offset(self.policy, now)
    let next : Point = {
      x: old.x + offset.x - layout.x,
      y: old.y + offset.y - layout.y,
    }
    if next.x != offset.x || next.y != offset.y {
      item.offset = next
      item.moved_at = now
    }
  }
  item.place = Some(
    @scene.Bounds::new(layout.x, layout.y, layout.width, layout.height),
  )
  let (offset, moving) = item.offset(self.policy, now)
  if moving {
    window.request_animation_frame()
  }
  self.child.prepaint_offset(bounds, offset.x, offset.y, window)
}

///|
impl Element for ListEntry with fn paint(self, _bounds, window) {
  self.child.paint(window)
}
