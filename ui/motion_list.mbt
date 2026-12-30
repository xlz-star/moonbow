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
  /// 开始这次移动时的幅度，见 `ListItemMotion::lift`
  mut lift_from : Float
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
/// 离开原位、到达新位置时，幅度在自身大小的这个比例以内升降。
let lift_range : Float = 0.25

///|
/// 挪动的幅度：离开原位时从 0 升到 1，快到新位置时落回 0。按挪了自身大小的几分之几算，
/// 所以和别的项交叉时总是 1。中途又换位时从此刻的值接着变。
fn ListItemMotion::lift(
  self : ListItemMotion,
  policy : Transition,
  now : Double,
) -> Float {
  let start = self.offset
  let (at, moving) = self.offset(policy, now)
  guard moving && self.place is Some(place) else { return 0.0 }
  let sizes = (x : Float, y : Float) => {
    (x.abs() / place.width.max(1.0)).max(y.abs() / place.height.max(1.0))
  }
  let left = clamp01(sizes(at.x, at.y) / lift_range)
  let gone = clamp01(sizes(start.x - at.x, start.y - at.y) / lift_range)
  (self.lift_from + (1.0 - self.lift_from) * gone).min(left)
}

///|
priv struct AnimatedList {
  id : String
  loc : SourceLoc
  items : Array[(String, () -> AnyElement)]
  container : Div
  policy : Transition
  effect : (Div, Float) -> Div
  moving : ((Div, Float) -> Div)?
  resize : Bool
  /// 各项在 `container` 的子元素里从第几个开始
  mut first : Int32
  mut state : ListMotion?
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
/// - `moving` 给正在滑动的项加效果，参数是幅度：离开原位时从 0 升到 1，快到时落回 0，
///   停着时不调用。换位的项会互相穿过，自己没有底色时文字会叠在一起，给它垫一层：
///   `moving=(item, t) => item.bg(paper.opacity((t * 4.0).min(1.0)))`，乘 4 让底色一动
///   就变实，否则起步和快停下时会透出下面的字。滑动中的项画在其余的上面，挪得最远的在
///   最上层。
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
  moving? : (Div, Float) -> Div,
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
    moving,
    resize,
    first: 0,
    state: None,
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
  let now = window.app.motion_time()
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
          lift_from: 0.0,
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
    self.state = Some(state)
    self.sync(state, first, window)
    let now = window.app.motion_time()
    let borders = self.container.style.border_widths
    self.first = self.container.children.length()
    for item in state.items {
      let goal = if item.leaving { 0.0 } else { 1.0 }
      let (value, status) = item.presence.sample(
        [goal],
        self.policy,
        now,
        window.app.reduce_motion(),
      )
      if status is (Delayed | Running) {
        window.request_motion_frame(status, item.presence.delay_end())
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
      let wrapper = if self.moving is Some(moving) {
        let lift = item.lift(self.policy, now)
        if lift > 0.0 {
          moving(wrapper, lift)
        } else {
          wrapper
        }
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
/// 滑动中的项画在其余的上面，这次挪得最远的在最上层：把一行提到最前面时，它盖住让位的
/// 各行，而不是被它们盖住。按整段距离排，途中不会换上下层；一样远的保持列表里的顺序。
/// 只换绘制的顺序：布局已经算完，读屏的顺序在预绘制时定。
fn AnimatedList::raise_moving(self : AnimatedList) -> Unit {
  guard self.state is Some(state) else { return }
  let children = self.container.children
  // （距离的平方，在列表里的下标，元素）
  let raised : Array[(Float, Int32, AnyElement)] = []
  let mut kept = self.first
  for i, item in state.items {
    let child = children[self.first + i]
    let { x, y, } = item.offset
    if x != 0.0 || y != 0.0 {
      raised.push((x * x + y * y, i, child))
    } else {
      children[kept] = child
      kept += 1
    }
  }
  raised.sort_by((a, b) => {
    let by_distance = a.0.compare(b.0)
    if by_distance != 0 {
      by_distance
    } else {
      a.1.compare(b.1)
    }
  })
  for entry in raised {
    children[kept] = entry.2
    kept += 1
  }
}

///|
impl Element for AnimatedList with fn paint(self, _bounds, window) {
  self.raise_moving()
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
  let now = window.app.motion_time()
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
      item.lift_from = item.lift(self.policy, now)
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
