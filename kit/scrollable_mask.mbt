// 滚动遮罩，移植自 gpui-kit 的 `scrollable_mask.rs`（Apache-2.0）：盖在滚动容器
// 上的一层透明元素，只监听滚轮，按它的轴去拨动同一个 `ScrollHandle`。
//
// 遮罩要和被滚动的元素是兄弟：子元素预绘制时已经套上了滚动偏移，遮罩要是放在
// 里面，会随内容一起滑走，露出来的那部分就轮到外层的滚动容器去滚。
//
// 滚轮事件在捕获阶段处理：外层的滚动容器（列表）在子元素之后才登记监听，冒泡
// 阶段它们先收到，会在遮罩之前把事件的纵向分量吃掉。遮罩在命中区域被别的元素
// 盖住时（比如打开着的对话框、菜单）不响应。
//
// 到边缘时两个轴不一样，和平台的滚动容器一致：纵向遮罩把事件交给外层（CSS 的
// `overscroll-behavior: auto`），横向遮罩继续吃掉横向的事件（冒泡出去的横向分量
// 会被只能纵向滚的外层当成纵向滚动）。内容放得下（没有可滚的距离）时，只要事件
// 带纵向分量，横向遮罩就让给外层。
//
// 精确的滚动（触控板）按一次手势锁定轴（`OngoingScroll`，和 `ScrollBounce` 共用），
// 斜着扫的时候不会从这个事件到下一个换轴；按行的滚动（普通鼠标滚轮）没有阶段，
// 每个事件单独比较两个分量，大的那个算数。
//
// 和 gpui-kit 的不同：没有给每个遮罩单独的 id，锁轴的状态按遮罩在元素编号路径里
// 的位置和轴区分，同一个元素下同一种轴的两个遮罩共用一份。

///|
/// 一次把横向遮罩的内容真正拨动了的滚动：见 `last_horizontal_scroll_claim`。
pub struct HorizontalScrollClaim {
  priv at : Double
  priv delta_x : Float
}

///|
/// 这一步是什么时候处理的（应用时钟，毫秒）。
pub fn HorizontalScrollClaim::at(self : HorizontalScrollClaim) -> Double {
  self.at
}

///|
/// 内容移动了多远：正的往右（露出左边的），负的往左。
pub fn HorizontalScrollClaim::delta_x(self : HorizontalScrollClaim) -> Float {
  self.delta_x
}

///|
let last_horizontal_claim : Ref[HorizontalScrollClaim?] = Ref(None)

///|
/// 和边缘的距离小于它就当作没动，免得停在边缘的零头被当成还有空间可滚。
let claim_epsilon : Float = 0.5

///|
/// 遮罩按一次手势锁轴的状态（见 `OngoingScroll`），按遮罩在元素编号路径里的位置
/// 和轴保存。
let mask_ongoing_scrolls : @ui.KeyedState[OngoingScroll] = @ui.KeyedState::new()

///|
/// 最近一次横向遮罩用来拨动内容的滚动步，即真的改变了（夹紧后的）偏移、不是顶着
/// 边缘的那种。
///
/// 在滚动内容上叠自己的拖动手势的宿主（比如手机上从边缘滑出抽屉）靠它让横条先
/// 滚：横条在滑动方向上还有空间时，它认领这次滑动；滚到头之后不再有认领，宿主
/// 才接手。要在分发输入的线程上读。
pub fn last_horizontal_scroll_claim() -> HorizontalScrollClaim? {
  last_horizontal_claim.val
}

///|
/// 盖在父元素上的滚轮监听。用 `ScrollableMask::new` 按轴建，
/// 或者用 `ScrollableMask::vertical_wheel` 给横向滚动的元素配普通滚轮。
pub struct ScrollableMask {
  priv axis : @ui.Axis
  priv handle : @ui.ScrollHandle
  priv vertical_wheel : Bool
  priv mut hitbox : @ui.HitboxId?
}

///|
/// 按 `axis` 拨动 `handle`：横向用 `offset_x`，纵向用 `offset`。只处理这个轴上
/// 占优的滚轮事件，另一个轴占优的继续往外传。
pub fn ScrollableMask::new(
  axis : @ui.Axis,
  handle : @ui.ScrollHandle,
) -> ScrollableMask {
  { axis, handle, vertical_wheel: false, hitbox: None, }
}

///|
/// 盖在横向滚动的元素（标签条、菜单栏）上，用普通滚轮的竖向滚动横着拨它：普通
/// 滚轮只有这一个轴。拨到头以后滚轮交给父元素，页面照样滚过这条横条。带横向分量
/// 的事件留给滚动容器自己。
pub fn ScrollableMask::vertical_wheel(
  handle : @ui.ScrollHandle,
) -> ScrollableMask {
  { axis: Horizontal, handle, vertical_wheel: true, hitbox: None, }
}

///|
pub impl @ui.IntoElement for ScrollableMask with fn into_any(self) {
  @ui.AnyElement::new(self)
}

///|
/// 绝对定位盖住父元素，不占布局空间。
pub impl @ui.Element for ScrollableMask with fn request_layout(_self, window) {
  let style = @ui.Style::new()
  style.position = Absolute
  style.inset = @ui.Sides::all(Px(0.0))
  window.request_layout(style, [])
}

///|
/// 登记一个不挡住下面元素的命中区域：遮罩只用它判断鼠标在不在自己上面、有没有
/// 被别的元素盖住。
pub impl @ui.Element for ScrollableMask with fn prepaint(self, bounds, window) {
  self.hitbox = Some(window.insert_hitbox(bounds))
}

///|
pub impl @ui.Element for ScrollableMask with fn paint(self, _bounds, window) {
  guard self.hitbox is Some(hitbox) else { return }
  let horizontal = self.axis is Horizontal
  let handle = self.handle
  let vertical_wheel = self.vertical_wheel
  let view = window.current_view()
  let id = if horizontal {
    "scrollable-mask-horizontal"
  } else {
    "scrollable-mask-vertical"
  }
  let ongoing = window.use_keyed_state(mask_ongoing_scrolls, id, () => {
    OngoingScroll::new()
  })
  window.on_content_scroll(handle, hitbox, Capture, id~, (
    e,
    momentum,
    window,
    app,
  ) => {
    // 偏移可能还没收回到范围内（上一次滚动之后还没画过），比较时先夹紧
    let max = if horizontal {
      handle.max_offset_x()
    } else {
      handle.max_offset()
    }
    let raw = if horizontal { handle.offset_x() } else { handle.offset() }
    let current = raw.max(0.0).min(max)
    let set = (offset : Float) => {
      if horizontal {
        handle.scroll_to_x(offset)
      } else {
        handle.scroll_to(offset)
      }
    }
    if vertical_wheel {
      // 普通滚轮：只有按行的竖向事件才拨，拨到头就让给父元素。触控板的滑动是
      // 精确的位移，只有竖向分量时也不横着拨
      guard !e.precise && e.delta_x == 0.0 && e.delta_y != 0.0 else { return }
      let next = (current - e.delta_y).max(0.0).min(max)
      guard next != current else { return }
      set(next)
      window.redraw_view(view)
      window.stop_propagation()
      return
    }
    // 没有可横向滚的距离时，带竖向分量的事件都归父元素
    if horizontal && e.delta_y != 0.0 && max <= 0.0 {
      return
    }
    // 精确的滚动按手势锁轴，斜着扫不会从这个事件到下一个换掉响应的遮罩；按行的
    // 滚动没有阶段，不看它
    let (locked_x, locked_y) = if e.precise {
      ongoing.lock(e.delta_x, e.delta_y, e.touch_phase, app.now())
    } else {
      (e.delta_x, e.delta_y)
    }
    let mut dx = locked_x
    let mut dy = locked_y
    // 一次只许一个方向：两个分量都有时只留大的那个
    if dx != 0.0 && dy != 0.0 {
      if dx.abs() > dy.abs() {
        dy = 0.0
      } else {
        dx = 0.0
      }
    }
    if !horizontal {
      let next = (current - dy).max(0.0).min(max)
      // 到头了或者没有可滚的：交给外层
      guard next != current else { return }
      set(next)
      window.redraw_view(view)
      window.stop_propagation()
      return
    }
    guard dx != 0.0 else { return }
    // 记下这一步有没有真的拨动内容（见 `last_horizontal_scroll_claim`）
    let next = (current - dx).max(0.0).min(max)
    let moved = current - next
    if moved.abs() >= claim_epsilon {
      last_horizontal_claim.val = Some({ at: app.now(), delta_x: moved, })
    }
    // 到头了也吃掉事件，不让它冒泡出去被外层当成纵向滚动
    if next != raw {
      set(next)
      window.redraw_view(view)
    }
    if !momentum || next != raw {
      window.stop_propagation()
    }
  })
}
