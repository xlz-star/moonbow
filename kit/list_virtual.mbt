// 纵向虚拟列表，对应 gpui-kit `virtual_list.rs` 的 `v_virtual_list`（Apache-2.0）：
// 每一项有自己的高度（`sizes`，由调用方给出），只构建滚到可见范围里的项。
//
// 列表在外层布局里只有一个节点，没有子节点：`Infer` 时是测量叶子，高度按全部项
// 的高度（加上项之间的间距）算，宽度按单独布局一个样本项量到的宽度算；`Auto` 时
// 只按容器的样式定。预绘制时按自己的位置、滚动偏移和各项的高度算出看得见的项
// （往后多画一项），只构建这些项，各自单独布局在“内容宽度 x 项高”的块里
// （`layout_as_root`，布局树按项的下标保留在句柄里），放到“内容顶边 + 项的位置 -
// 滚动偏移”处，容器的裁剪区域把露出去的部分裁掉。滚动只改预绘制时的位置，不改
// 任何布局样式：外层的布局树不因滚动重新计算，滚动后还看得见的项沿用自己的
// 布局，只有新露出来的项要布局。
//
// 与 gpui-kit 的不同：
//
// - 只能纵向滚动：容器的子元素在预绘制时才构建（`Div::lazy_children`），只给出
//   纵向的滚动范围。样本项量到的宽度只用来定列表按内容的宽度，不撑出横向滚动
//   范围；纵向列表的项撑满内容宽度，gpui-kit 里这个范围也总是 0。
// - 没有 `h_virtual_list`。回弹靠外面套 `ScrollBounce`（`List` 是这么做的），也没有
//   gpui-kit 的滚轮认领（`paint_scroll_claim`）：没包回弹的虚拟列表滚到头时把滚轮
//   交给外层，gpui-kit 里列表自己认领滚轮、到头也拦住。

///|
/// 滚到某一项时放在哪里。
pub(all) enum ListScrollStrategy {
  /// 滚进可视区域：已经在里面不动；在上面就贴着顶边，在下面就贴着底边
  Top
  /// 居中
  Center
}

///|
/// 虚拟列表的尺寸怎么定（与 GPUI 的 `ListSizingBehavior` 相同）。
pub(all) enum ListSizingBehavior {
  /// 按内容定：高度是全部项的高度，宽度是样本项的宽度；容器的尺寸、`max_h`
  /// 照常生效
  Infer
  /// 只按容器的样式定，不看项
  Auto
}

///|
/// 各项沿纵向的高度（含项之间的间距）和它们的累计位置，按 `sizes` 和间距算出，
/// 两者都没变时不重算。
priv struct ItemSizeLayout {
  /// 按哪个 `sizes` 数组算的
  mut items_sizes : Array[Float]?
  /// 按多大的间距算的
  mut gap : Float?
  /// 每一项的高度，最后一项以外都加上间距
  mut sizes : Array[Float]
  /// 每一项顶边的位置，从内容顶边算起
  mut origins : Array[Float]
  /// 全部项的高度
  mut content_height : Float
}

///|
/// 虚拟列表的滚动状态，由调用方持有并跨帧保留，交给 `v_virtual_list`。
pub struct VirtualListHandle {
  priv scroll : @ui.ScrollHandle
  /// 上一帧可视区域的高度
  priv mut viewport : Float
  /// 下一帧要滚到的项
  priv mut pending : (Int32, ListScrollStrategy)?
  /// 上一帧构建了哪些项 [start, end)
  priv mut built : (Int32, Int32)
  /// 上一帧的项数
  priv mut items_count : Int32
  /// 上一帧内容区（去掉边框和内边距）的宽度：量样本项时按它布局
  priv mut last_content_width : Float?
  priv layout : ItemSizeLayout
  /// `layout` 是按多大的文字倍数排的
  priv mut text_scale : Float
  /// 各项单独布局用的布局树，按项的下标
  priv roots : @ui.LayoutRoots[Int32]
  /// 量样本项用的布局树
  priv measure_root : @ui.LayoutRoot
  /// 增删换位动画的状态：只在视口附近保留
  priv mut motion : VirtualListMotion?
}

///|
pub fn VirtualListHandle::new() -> VirtualListHandle {
  {
    scroll: @ui.ScrollHandle::new(),
    viewport: 0.0,
    pending: None,
    built: (0, 0),
    items_count: 0,
    last_content_width: None,
    layout: {
      items_sizes: None,
      gap: None,
      sizes: [],
      origins: [],
      content_height: 0.0,
    },
    text_scale: 1.0,
    roots: @ui.LayoutRoots::new(),
    measure_root: @ui.LayoutRoot::new(),
    motion: None,
  }
}

///|
// `List` 首次为空时没有虚拟列表，也要记住它已经显示过空状态。刚删光时旧行
// 还没进入预绘制阶段，继续画虚拟列表，直到最后一条绘制记录过期。
fn VirtualListHandle::show_empty(self : VirtualListHandle) -> Bool {
  match self.motion {
    None => {
      self.motion = Some(VirtualListMotion::new(count=0))
      true
    }
    Some(motion) => {
      if !motion.rows.is_empty() {
        return false
      }
      motion.count = 0
      true
    }
  }
}

///|
/// 内容向上滚过的距离。
pub fn VirtualListHandle::offset(self : VirtualListHandle) -> Float {
  self.scroll.offset()
}

///|
/// 上一帧布局得到的最大滚动距离。
pub fn VirtualListHandle::max_offset(self : VirtualListHandle) -> Float {
  self.scroll.max_offset()
}

///|
/// 直接滚到 `offset`，下一帧起生效。
pub fn VirtualListHandle::scroll_to(
  self : VirtualListHandle,
  offset : Float,
) -> Unit {
  self.pending = None
  self.scroll.scroll_to(offset)
}

///|
/// 上一帧可视区域的高度，还没画过时为 0。
pub fn VirtualListHandle::viewport_height(self : VirtualListHandle) -> Float {
  self.viewport
}

///|
/// 上一帧构建了哪些项 [start, end)。
pub fn VirtualListHandle::built_range(
  self : VirtualListHandle,
) -> (Int32, Int32) {
  self.built
}

///|
/// 下一帧滚到第 `index` 项。
pub fn VirtualListHandle::scroll_to_item(
  self : VirtualListHandle,
  index : Int32,
  strategy : ListScrollStrategy,
) -> Unit {
  self.pending = Some((index, strategy))
}

///|
/// 下一帧滚到最后一项。
pub fn VirtualListHandle::scroll_to_bottom(self : VirtualListHandle) -> Unit {
  self.scroll_to_item((self.items_count - 1).max(0), Top)
}

///|
/// 它底下的滚动句柄，也就是纵向滚动容器用的那个：套 `ScrollBounce` 时交给它。
pub fn VirtualListHandle::base_handle(
  self : VirtualListHandle,
) -> @ui.ScrollHandle {
  self.scroll
}

///|
priv struct VirtualList {
  container : @ui.Div
  handle : VirtualListHandle
  sizes : Array[Float]
  render : (Int32, Int32) -> Array[@ui.AnyElement]
  sizing : ListSizingBehavior
  item_to_measure_index : Int32
  animation : VirtualListAnimation?
}

///|
// 预绘制闭包由容器持有，只捕获动画参数，避免通过 VirtualList 持有容器自身。
priv struct VirtualListAnimation {
  key : (Int32) -> String
  /// 出现、消失和移动共用的过渡
  transition : @ui.Transition
  /// 出现、消失中的项按进度加的效果
  effect : (@ui.Div, Float) -> @ui.Div
  /// 移动中的项按幅度加的效果
  moving : ((@ui.Div, Float) -> @ui.Div)?
}

///|
/// 纵向范围 [`start`, `end`)（从内容顶边算起）碰到的项，再往后多画一项（不超过
/// 最后一项）。`origins`、`sizes` 是各项的位置和高度（含间距）；两头都是二分查找。
fn visible_range(
  origins : Array[Float],
  sizes : Array[Float],
  start : Float,
  end : Float,
) -> (Int32, Int32) {
  let count = origins.length()
  // 项的底边随下标递增：第一个底边越过 `edge` 的项
  let ends_before = (edge : Float) => {
    let mut low = 0
    let mut high = count
    while low < high {
      let mid = low + (high - low) / 2
      if origins[mid] + sizes[mid] <= edge {
        low = mid + 1
      } else {
        high = mid
      }
    }
    low
  }
  let first = ends_before(start)
  let past_end = ends_before(end)
  let last = if past_end == count { count } else { (past_end + 2).min(count) }
  (first, last.max(first))
}

///|
/// 按 `strategy` 算出滚到第 `index` 项的滚动偏移（内容向上滚过的距离）；没有这
/// 一项时返回 `current`。`viewport` 是内容区（去掉边框和内边距）的高度。
fn scroll_target(
  layout : ItemSizeLayout,
  index : Int32,
  strategy : ListScrollStrategy,
  current : Float,
  viewport : Float,
) -> Float? {
  guard index >= 0 && index < layout.origins.length() else { return None }
  let top = layout.origins[index]
  let size = layout.sizes[index]
  match strategy {
    Center => Some(top + size / 2.0 - viewport / 2.0)
    Top =>
      Some(
        if top < current {
          top
        } else if top + size - current > viewport {
          top + size - viewport
        } else {
          current
        },
      )
  }
}

///|
/// 文字倍数变成 `scale` 时，变之前可视区域顶边落在哪一项、过了它的几分之几；没变或者
/// 停在开头时是 `None`。各项按新高度排好后滚回这里，看着的内容不动。
fn VirtualListHandle::take_text_anchor(
  self : VirtualListHandle,
  scale : Float,
) -> (Int32, Float)? {
  if scale == self.text_scale {
    return None
  }
  self.text_scale = scale
  let offset = self.scroll.offset()
  let layout = self.layout
  let (first, _) = visible_range(layout.origins, layout.sizes, offset, offset)
  guard offset > 0.0 && first < layout.origins.length() else { return None }
  Some((first, (offset - layout.origins[first]) / layout.sizes[first]))
}

///|
/// 各项的高度和位置：`sizes` 和间距都没变时沿用上一次的结果。
fn VirtualList::size_layout(self : VirtualList, gap : Float) -> ItemSizeLayout {
  let layout = self.handle.layout
  let same_sizes = match layout.items_sizes {
    Some(sizes) => physical_equal(sizes, self.sizes) || sizes == self.sizes
    None => false
  }
  if !same_sizes || layout.gap != Some(gap) {
    let count = self.sizes.length()
    let sizes = Array::makei(count, i => {
      if i + 1 == count {
        self.sizes[i]
      } else {
        self.sizes[i] + gap
      }
    })
    let origins = Array::make(count, Float::from_int(0))
    let mut cumulative : Float = 0.0
    for i, size in sizes {
      origins[i] = cumulative
      cumulative += size
    }
    layout.items_sizes = Some(self.sizes)
    layout.gap = Some(gap)
    layout.sizes = sizes
    layout.origins = origins
    layout.content_height = cumulative
  }
  layout
}

///|
/// 单独布局样本项（第 `item_to_measure_index` 项），量出列表按内容的宽度：宽度
/// 按上一帧的内容宽度，还没画过时按 min-content（与 gpui-kit 相同）。
fn VirtualList::measure_item(self : VirtualList, window : @ui.Window) -> Float {
  let count = self.sizes.length()
  if count == 0 {
    return 0.0
  }
  let index = self.item_to_measure_index.min(count - 1)
  let items = (self.render)(index, index + 1)
  guard items.pop() is Some(item) else { return 0.0 }
  let width : @ui.AvailableSpace = match self.handle.last_content_width {
    Some(w) if w != 0.0 => Definite(w)
    _ => MinContent
  }
  let (measured, _) = item.layout_as_root(
    self.handle.measure_root,
    width,
    MinContent,
    window,
  )
  measured
}

///|
impl @ui.Element for VirtualList with fn request_layout(self, window) {
  let content_width = self.measure_item(window)
  let style = self.container.style()
  let anchor = self.handle.take_text_anchor(window.text_scale())
  let layout = self.size_layout(style.gap_y)
  if anchor is Some((index, fraction)) && index < layout.origins.length() {
    self.handle.scroll.scroll_to(
      layout.origins[index] + layout.sizes[index] * fraction,
    )
  }
  let border = style.border_widths
  let padding = style.padding
  let inset_x = padding.left + padding.right + border.left + border.right
  let inset_y = padding.top + padding.bottom + border.top + border.bottom
  let handle = self.handle
  let render = self.render
  let animation = self.animation
  if !(animation is Some(config) &&
    list_motion_enabled(config.transition, window)) {
    handle.motion = None
  } else if handle.motion is None {
    handle.motion = Some(VirtualListMotion::new())
  }
  let content_height = if self.sizing is Infer &&
    handle.motion is Some(motion) &&
    (motion.count > self.sizes.length() || motion.exiting) &&
    !motion.rows.is_empty() {
    layout.content_height.max(handle.viewport - inset_y)
  } else {
    layout.content_height
  }
  self.container.lazy_children(
    border.top + padding.top + layout.content_height,
    (bounds, offset_x, offset_y, window) => {
      let left = bounds.x + border.left + padding.left - offset_x
      let top = bounds.y + border.top + padding.top - offset_y
      let width = (bounds.width - inset_x).max(0.0)
      let height = (bounds.height - inset_y).max(0.0)
      // 内容坐标里的可视范围：上内边距下面的项也要画
      let (start, end) = if layout.origins.is_empty() {
        (0, 0)
      } else {
        visible_range(
          layout.origins,
          layout.sizes,
          offset_y - padding.top,
          offset_y + height,
        )
      }
      handle.built = (start, end)
      if start >= end && handle.motion is None {
        return []
      }
      let mut items = []
      window.with_content_mask(bounds, () => {
        if start < end {
          items = render(start, end)
        }
        if handle.motion is Some(motion) && animation is Some(config) {
          // 删掉底部的行可能使滚动位置被容器收回。这部分位移随删除动画过渡，
          // 用户自己滚过的部分仍然即时生效。
          let clamped = if motion.count > layout.sizes.length() {
            (motion.scroll - handle.max_offset()).max(0)
          } else {
            0.0F
          }
          items = config.motion_items(
            motion,
            layout,
            start,
            items,
            left,
            top,
            width,
            offset_y,
            height,
            clamped,
            content_height > layout.content_height,
            window,
          )
          return
        }
        for k, item in items {
          let index = start + k
          item.layout_as_root(
            handle.roots.root(index, window),
            Definite(width),
            Definite(layout.sizes[index]),
            window,
          )
          |> ignore
          item.prepaint_at(left, top + layout.origins[index], window)
        }
      })
      items
    },
  )
  |> ignore
  match self.sizing {
    Auto => window.request_layout(style, [])
    Infer =>
      window.request_measured_layout(
        style,
        (known_width, known_height, available_width, available_height) => {
          let width = match (known_width, available_width) {
            (Some(w), _) => w
            (None, Definite(w)) => (w - inset_x).max(0.0)
            _ => content_width
          }
          let height = match (known_height, available_height) {
            (Some(h), _) => h
            (None, Definite(h)) => (h - inset_y).max(0.0)
            _ => content_height
          }
          (width, height)
        },
        key="v_virtual_list \{content_width} \{content_height}",
      )
  }
}

///|
impl @ui.Element for VirtualList with fn prepaint(self, bounds, window) {
  let style = self.container.style()
  let border = style.border_widths
  let padding = style.padding
  let content_width = (bounds.width -
  border.left -
  border.right -
  padding.left -
  padding.right).max(0.0)
  let content_height = (bounds.height -
  border.top -
  border.bottom -
  padding.top -
  padding.bottom).max(0.0)
  let handle = self.handle
  handle.items_count = self.sizes.length()
  handle.last_content_width = Some(content_width)
  handle.viewport = bounds.height
  // 要滚到的项：按这一帧的可视区域算，超出范围的部分由容器收回
  if handle.pending is Some((index, strategy)) {
    handle.pending = None
    if scroll_target(
        handle.layout,
        index,
        strategy,
        handle.scroll.offset(),
        content_height,
      )
      is Some(target) {
      handle.scroll.scroll_to(target)
    }
  }
  @ui.Element::prepaint(self.container, bounds, window)
}

///|
impl @ui.Element for VirtualList with fn paint(self, bounds, window) {
  @ui.Element::paint(self.container, bounds, window)
}

///|
/// 把 `container` 变成纵向滚动的虚拟列表：一共 `sizes.length()` 项，`sizes[i]`
/// 是第 `i` 项的高度，每帧只调用 `render(start, end)` 构建看得见的项 [start, end)。
/// `sizes` 交出来以后不要原地修改，高度变了换一个数组。
///
/// 每一项单独布局在宽为内容宽度（容器去掉边框和内边距）、高为 `sizes[i]` 的块
/// 里；容器的 `gap_y` 是项之间的间距。`container` 里只放项，不能有别的子元素。
/// `sizing` 为 `Infer` 时列表按内容定高（容器的 `max_h` 照常生效：不够高时按
/// 内容，超过后滚动），宽度没有确定值时按样本项（第 `item_to_measure_index` 项）
/// 的宽度；`Auto` 时只按容器的样式定。
///
/// 传 `key` 开启动画，按下标返回互不相同的稳定业务编号。只在视口附近取编号，
/// 首帧和滚动新露出的项不播动画。`transition` 默认 250 毫秒；`effect` 按在场
/// 进度（0 到 1）设置增删效果，默认淡入淡出；`moving` 的幅度在换位时从 0 升到
/// 1，接近目标时落回 0。退场只回放最后一次绘制，旧项不再接收输入。
pub fn v_virtual_list(
  container : @ui.Div,
  handle : VirtualListHandle,
  sizes : Array[Float],
  render : (Int32, Int32) -> Array[@ui.AnyElement],
  sizing~ : ListSizingBehavior = Auto,
  item_to_measure_index~ : Int32 = 0,
  key? : (Int32) -> String,
  transition~ : @ui.Transition = list_item_transition,
  effect~ : (@ui.Div, Float) -> @ui.Div = list_item_fade,
  moving? : (@ui.Div, Float) -> @ui.Div,
) -> @ui.AnyElement {
  @ui.AnyElement::new(VirtualList::{
    container: container.overflow_y_scroll(handle.scroll),
    handle,
    sizes,
    render,
    sizing,
    item_to_measure_index,
    animation: key.map(key => VirtualListAnimation::{
      key,
      transition,
      effect,
      moving,
    }),
  })
}
