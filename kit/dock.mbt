// 停靠面板区：中心加左、右、下三个停靠区，每个区是一棵窗格树（Tab 组和拆分），面板是 Tab 页。
// 可以拖动分隔条调整尺寸、折叠停靠区、拖动标签重排或拖到别的组里（落在内容区的边上就拆出新组）、
// 关闭面板；整份布局可以序列化成 JSON 再恢复。参照 gpui-component 的 `dock` 模块（Apache-2.0）；
// 布局树的编辑、规整和序列化在 `dock_layout.mbt`（纯函数，有确定性测试），这里是视图和交互。
//
// 用法：状态放在 `DockState` 实体里（面板登记、布局、拖动），`DockArea` 把它嵌进元素树：
//
// ```mbt nocheck
// let state = cx.new_entity(DockState::new)
// state.update(app, (s, cx) => {
//   s.register(DockPanel::new("files", "文件", (w, a) => files_view()))
//   s.register(DockPanel::new("editor", "编辑器", (w, a) => editor_view()))
//   s.set_center(dock_tabs(["editor"]), cx)
//   s.set_dock(Left, dock_tabs(["files"]), cx, size=240.0)
// })
// DockArea::new("dock", state)
// ```
//
// - 区域：中心占剩余空间；左、右两个停靠区（从右往左的布局里对调，`Left` 是起点边）和下面一个，
//   各有像素尺寸；折叠后留一条窄的边条，点上面的按钮展开；没有面板的停靠区不画；
// - 调整尺寸：拖动停靠区和中心之间、拆分的孩子之间的分隔条（鼠标；触屏用单指拖动 `on_pan`）；
//   分隔条是 Tab 停靠点，聚焦后方向键移动 16 像素（Shift 64 像素）；
// - Tab 面板：点标签切换；拖动标签（鼠标按住移动超过 4 像素，触屏单指拖动）在标签栏里重排，拖到
//   别的组的标签栏里插进去，拖到内容区边缘 1/4 的范围里在那一边拆出新组，拖到中间追加到组末尾；
//   拖动时画落点提示和跟手的标签，松开落下，Esc 取消；键盘：焦点在标签上时左右方向键换页
//   （从右往左对调），Alt 加左右方向键移动标签；
// - 标签栏放不下时用滚轮横向滚动；换页、栏宽变化时把当前标签滚到整个露出，旁边的标签露出
//   一截，触屏点它换过去（在标签上单指拖动是移动标签）；
// - 关闭：标签上的关闭按钮（`DockPanel::closable`），关掉的面板仍登记着，`show_panel` 可以再打开；
// - 序列化：`DockState::to_json`、`restore`，布局变化时调用 `on_change` 回调（参数是新的 JSON）；
// - 无障碍：标签栏是 `TabList`、标签是 `Tab`（选中状态），面板内容是 `TabPanel`；分隔条是
//   `Splitter`（方向、当前占比或像素），支持增减动作；停靠区是带名字的 `Group`；面板移动后
//   用 `Window::announce` 公告“某某已移到某处”。
//
// 与上游的不同：见 `dock_layout.mbt` 文件头；另外这里没有标签的右键菜单，
// 没有面板的缩放（zoom）、锁定，拖动的落点只在可见的 Tab 组之间选。

// ---- 面板 ----

///|
/// 一个面板：编号（布局里按它引用）、标题和内容。
pub struct DockPanel {
  priv id : String
  priv title : String
  priv mut icon : @icons.IconName?
  priv mut closable : Bool
  priv content : (@ui.Window, @ui.App) -> @ui.AnyElement
}

///|
/// `content` 每帧在面板显示时调用一次。
pub fn DockPanel::new(
  id : String,
  title : String,
  content : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> DockPanel {
  { id, title, icon: None, closable: true, content, }
}

///|
pub fn DockPanel::icon(self : DockPanel, icon : @icons.IconName) -> DockPanel {
  self.icon = Some(icon)
  self
}

///|
/// 标签上有没有关闭按钮，默认有。
pub fn DockPanel::closable(self : DockPanel, closable : Bool) -> DockPanel {
  self.closable = closable
  self
}

// ---- 状态 ----

///|
priv enum DockResize {
  /// 拆分节点 `id` 的第 `index` 和 `index + 1` 个孩子之间
  ResizeSplit(Int32, Int32)
  /// 停靠区和中心之间
  ResizePane(DockPlacement)
}

///|
priv struct DockDrag {
  panel : String
  start : @ui.Point
  /// 1 鼠标、2 触屏单指拖动
  source : Int32
  mut active : Bool
  mut pointer : @ui.Point
  mut target : (Int32, DockZone)?
}

///|
priv struct DockResizing {
  what : DockResize
  source : Int32
}

///|
/// 标准字号下标签栏的高度。
let dock_bar_height : Float = 36.0

///|
/// 分隔条的厚度。
let dock_divider : Float = 6.0

///|
/// 停靠区折叠后的边条厚度。
let dock_rail : Float = 28.0

///|
/// 露出当前标签时，旁边的标签留出多少。
let dock_tab_peek : Float = 24.0

///|
/// 停靠区的最小尺寸；中心至少留的尺寸。
let dock_min_size : Float = 120.0

///|
let dock_min_center : Float = 160.0

///|
/// 鼠标按住标签移动超过这个距离才算拖动（逻辑像素）。
let dock_drag_slop : Float = 4.0

///|
/// 一个 Tab 组的标签栏跨帧保存的状态。
priv struct DockStrip {
  scroll : TabScroll
  motion : TabBarState
  /// 上一次露出当前标签时的情形：当前面板、序号、标签个数、栏宽。有变化才再露出一次，
  /// 用户自己滚走之后不拉回来
  mut shown : (String, Int32, Int32, Float)?
  /// 下一次渲染时露出当前标签：要等标签按新的布局量过位置
  mut pending : Bool
}

///|
pub struct DockState {
  priv mut id : String
  priv model : DockModel
  priv panels : Map[String, DockPanel]
  /// 上一帧画出来的位置（窗口坐标）：整个区域、Tab 组、标签、拆分节点
  priv mut area : @scene.Bounds
  priv groups : Map[Int32, @scene.Bounds]
  priv tabs : Map[String, @scene.Bounds]
  priv splits : Map[Int32, @scene.Bounds]
  priv strips : Map[Int32, DockStrip]
  /// 标签栏现在的高度，跟着文字倍数变
  priv mut bar_height : Float
  priv mut drag : DockDrag?
  priv mut resizing : DockResizing?
  priv mut on_change : ((String) -> Unit)?
}

///|
pub fn DockState::new(_cx : @ui.Context[DockState]) -> DockState {
  {
    id: "dock",
    model: DockModel::new(),
    panels: Map([]),
    area: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    groups: Map([]),
    tabs: Map([]),
    splits: Map([]),
    strips: Map([]),
    bar_height: dock_bar_height,
    drag: None,
    resizing: None,
    on_change: None,
  }
}

///|
/// 登记一个面板（编号相同的覆盖）。登记不等于显示：面板要出现在布局里才画。
pub fn DockState::register(self : DockState, panel : DockPanel) -> Unit {
  self.panels[panel.id] = panel
}

///|
/// 当前布局（只读用：查询节点、面板、尺寸；改动用 `DockState` 上的方法，它们会重画并通知）。
pub fn DockState::model(self : DockState) -> DockModel {
  self.model
}

///|
/// 布局变化时调用，参数是新布局的 JSON（`DockModel::to_json`），应用把它存起来下次恢复。
pub fn DockState::on_change(
  self : DockState,
  callback : (String) -> Unit,
) -> Unit {
  self.on_change = Some(callback)
}

///|
fn DockState::changed(self : DockState, cx : @ui.Context[DockState]) -> Unit {
  cx.notify()
  if self.on_change is Some(callback) {
    callback(self.model.to_json())
  }
}

///|
/// 设置中心区的窗格树。
pub fn DockState::set_center(
  self : DockState,
  spec : DockSpec,
  cx : @ui.Context[DockState],
) -> Unit {
  self.model.set_center(spec)
  self.changed(cx)
}

///|
/// 设置一个停靠区：窗格树、像素尺寸（左右是宽、下面是高）、是否展开。
pub fn DockState::set_dock(
  self : DockState,
  placement : DockPlacement,
  spec : DockSpec,
  cx : @ui.Context[DockState],
  size~ : Double = 240.0,
  open~ : Bool = true,
) -> Unit {
  self.model.set_dock(placement, spec, size~, open~)
  self.changed(cx)
}

///|
pub fn DockState::to_json(self : DockState) -> String {
  self.model.to_json()
}

///|
/// 从 `to_json` 的结果恢复布局：登记过的面板留下，没登记的丢掉。JSON 不合法时抛错，
/// 布局不变。
pub fn DockState::restore(
  self : DockState,
  json : String,
  cx : @ui.Context[DockState],
) -> Unit raise DockLayoutError {
  let restored = DockModel::from_json(json, known=id => self.panels.contains(id))
  self.model.replace_with(restored)
  self.changed(cx)
}

///|
pub fn DockState::toggle_dock(
  self : DockState,
  placement : DockPlacement,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.model.pane(placement) is Some(pane) {
    self.set_dock_open(placement, !pane.is_open(), cx)
  }
}

///|
/// 展开或折叠一个停靠区。宽度连两侧的最小尺寸和中心都放不下时，展开一侧会收起另一侧。
pub fn DockState::set_dock_open(
  self : DockState,
  placement : DockPlacement,
  open : Bool,
  cx : @ui.Context[DockState],
) -> Unit {
  guard self.model.set_open(placement, open) else { return }
  let opposite : DockPlacement? = match placement {
    Left => Some(DockPlacement::Right)
    Right => Some(DockPlacement::Left)
    _ => None
  }
  let both = dock_min_center + (dock_min_size + dock_divider) * 2.0
  if open &&
    opposite is Some(other) &&
    self.area.width > 0.0 &&
    self.area.width < both {
    self.model.set_open(other, false) |> ignore
  }
  self.changed(cx)
}

///|
/// 切到面板 `panel` 所在的页。
pub fn DockState::activate(
  self : DockState,
  panel : String,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.model.activate(panel) {
    self.changed(cx)
  }
}

///|
/// 关闭面板（从布局里拿掉，仍登记着）。
pub fn DockState::close_panel(
  self : DockState,
  panel : String,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.model.remove_panel(panel) {
    self.changed(cx)
  }
}

///|
/// 把已登记、但不在布局里的面板放进某个停靠区的第一个 Tab 组（区是空的就新建一个组），
/// 并切过去。面板已经在布局里时只切过去。
pub fn DockState::show_panel(
  self : DockState,
  panel : String,
  placement : DockPlacement,
  cx : @ui.Context[DockState],
) -> Unit {
  if !self.panels.contains(panel) {
    return
  }
  if self.model.locate(panel) is Some(_) {
    self.activate(panel, cx)
    return
  }
  match self.model.pane(placement) {
    Some(pane) => {
      let group = pane.root().first_group()
      self.model.insert_panel(panel, group.id, activate=true) |> ignore
      self.model.set_open(placement, true) |> ignore
    }
    None => self.model.set_dock(placement, dock_tabs([panel]))
  }
  self.changed(cx)
}

///|
/// 把面板移到某个组上，见 `DockModel::move_panel`。
pub fn DockState::move_panel(
  self : DockState,
  panel : String,
  group : Int32,
  zone : DockZone,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.model.move_panel(panel, group, zone) {
    self.changed(cx)
  }
}

///|
/// 子树里第一个（最靠前的）Tab 组。
fn PaneNode::first_group(self : PaneNode) -> PaneNode {
  if self.is_split() && !self.children.is_empty() {
    self.children[0].first_group()
  } else {
    self
  }
}

///|
/// 整个布局换成 `other` 的（编号计数器也换掉，节点编号随之重来）。
fn DockModel::replace_with(self : DockModel, other : DockModel) -> Unit {
  self.counter.next = other.counter.next
  self.center = other.center
  self.left = other.left
  self.right = other.right
  self.bottom = other.bottom
}

// ---- 拖动和调整尺寸 ----

///|
fn DockState::drop_target(
  self : DockState,
  position : @ui.Point,
  rtl : Bool,
) -> (Int32, DockZone)? {
  for entry in self.groups {
    let (id, bounds) = entry
    if bounds.contains(position.x, position.y) {
      match self.model.find_node(id) {
        Some((_, node)) if !node.is_split() => {
          let tabs = []
          for panel in node.panels() {
            if self.tabs.get(panel) is Some(b) {
              tabs.push(b)
            }
          }
          return Some(
            (
              id,
              dock_drop_zone(
                bounds,
                self.bar_height,
                tabs,
                position.x,
                position.y,
                rtl~,
              ),
            ),
          )
        }
        _ => ()
      }
    }
  }
  None
}

///|
/// 落点提示的矩形（窗口坐标）：标签栏里是一条插入线，内容区边上是那一半。
fn DockState::drop_rect(
  self : DockState,
  group : Int32,
  zone : DockZone,
  rtl : Bool,
) -> @scene.Bounds? {
  guard self.groups.get(group) is Some(bounds) else { return None }
  match zone {
    InsertAt(index) => {
      let tabs = []
      if self.model.find_node(group) is Some((_, node)) {
        for panel in node.panels() {
          if self.tabs.get(panel) is Some(b) {
            tabs.push(b)
          }
        }
      }
      let x = if tabs.is_empty() {
        if rtl {
          bounds.right()
        } else {
          bounds.x
        }
      } else if index <= 0 {
        if rtl {
          tabs[0].right()
        } else {
          tabs[0].x
        }
      } else if index >= tabs.length() {
        let last = tabs[tabs.length() - 1]
        if rtl {
          last.x
        } else {
          last.right()
        }
      } else if rtl {
        tabs[index].right()
      } else {
        tabs[index].x
      }
      // 标签滚出标签栏时，插入线贴着栏的边
      let x = x.clamp(
        min=bounds.x + 1.0,
        max=(bounds.right() - 1.0).max(bounds.x + 1.0),
      )
      Some(
        @scene.Bounds::new(x - 1.0, bounds.y + 4.0, 2.0, self.bar_height - 8.0),
      )
    }
    SplitAt(edge) => {
      let top = bounds.y + self.bar_height
      let height = bounds.height - self.bar_height
      Some(
        match edge {
          EdgeLeft =>
            @scene.Bounds::new(bounds.x, top, bounds.width / 2.0, height)
          EdgeRight =>
            @scene.Bounds::new(
              bounds.x + bounds.width / 2.0,
              top,
              bounds.width / 2.0,
              height,
            )
          EdgeTop =>
            @scene.Bounds::new(bounds.x, top, bounds.width, height / 2.0)
          EdgeBottom =>
            @scene.Bounds::new(
              bounds.x,
              top + height / 2.0,
              bounds.width,
              height / 2.0,
            )
        },
      )
    }
  }
}

///|
/// 开始（或者接手）拖动一个标签：`source` 为 1 是鼠标按下（还没越过阈值），2 是触屏拖动
/// （马上算拖动）。
fn DockState::begin_drag(
  self : DockState,
  panel : String,
  position : @ui.Point,
  source : Int32,
) -> Unit {
  self.drag = Some({
    panel,
    start: position,
    source,
    active: source == 2,
    pointer: position,
    target: None,
  })
}

///|
fn DockState::pointer_move(
  self : DockState,
  position : @ui.Point,
  source : Int32,
  rtl : Bool,
  window : @ui.Window,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.drag is Some(drag) && drag.source == source {
    drag.pointer = position
    if !drag.active {
      let dx = position.x - drag.start.x
      let dy = position.y - drag.start.y
      if dx * dx + dy * dy >= dock_drag_slop * dock_drag_slop {
        drag.active = true
      }
    }
    if drag.active {
      drag.target = self.drop_target(position, rtl)
      cx.notify()
    }
  }
  if self.resizing is Some(resizing) && resizing.source == source {
    self.apply_resize(resizing.what, position, rtl, cx)
  }
  ignore(window)
}

///|
fn DockState::pointer_up(
  self : DockState,
  position : @ui.Point,
  source : Int32,
  rtl : Bool,
  window : @ui.Window,
  cx : @ui.Context[DockState],
) -> Unit {
  if self.resizing is Some(resizing) && resizing.source == source {
    self.apply_resize(resizing.what, position, rtl, cx)
    self.resizing = None
    cx.notify()
  }
  if self.drag is Some(drag) && drag.source == source {
    self.drag = None
    if drag.active {
      let target = self.drop_target(position, rtl)
      if target is Some((group, zone)) {
        let moved = self.model.move_panel(drag.panel, group, zone)
        if moved {
          self.announce_move(drag.panel, window)
          self.changed(cx)
          return
        }
      }
    }
    cx.notify()
  }
}

///|
fn DockState::cancel(self : DockState, cx : @ui.Context[DockState]) -> Unit {
  if self.drag is Some(_) || self.resizing is Some(_) {
    self.drag = None
    self.resizing = None
    cx.notify()
  }
}

///|
fn DockState::placement_name(
  self : DockState,
  placement : DockPlacement,
  text : KitStrings,
) -> String {
  ignore(self)
  match placement {
    Center => text.dock_center
    Left => text.dock_left
    Right => text.dock_right
    Bottom => text.dock_bottom
  }
}

///|
fn DockState::announce_move(
  self : DockState,
  panel : String,
  window : @ui.Window,
) -> Unit {
  if self.model.locate(panel) is Some((pane, _)) {
    let title = match self.panels.get(panel) {
      Some(p) => p.title
      None => panel
    }
    let text = KitStrings::of(window)
    window.announce(
      kit_format(text.dock_moved, [
        title,
        self.placement_name(pane.placement, text),
      ]),
    )
  }
}

///|
/// 指针拖动分隔条：算出新的占比或尺寸。
fn DockState::apply_resize(
  self : DockState,
  what : DockResize,
  position : @ui.Point,
  rtl : Bool,
  cx : @ui.Context[DockState],
) -> Unit {
  let area = self.area
  let changed = match what {
    ResizeSplit(id, index) =>
      match (self.splits.get(id), self.model.find_node(id)) {
        (Some(b), Some((_, node))) => {
          let horizontal = node.axis() == Some(Horizontal)
          let boundary = if horizontal {
            let offset = if rtl {
              b.right() - position.x
            } else {
              position.x - b.x
            }
            offset / b.width.max(1.0)
          } else {
            (position.y - b.y) / b.height.max(1.0)
          }
          self.model.resize_split(id, index, boundary.to_double())
        }
        _ => false
      }
    ResizePane(placement) => {
      // 指针在分隔条中心：减掉半个分隔条，停靠区的边正好对着分隔条的边
      let half = dock_divider / 2.0
      let size = match placement {
        Left =>
          if rtl {
            area.right() - position.x - half
          } else {
            position.x - area.x - half
          }
        Right =>
          if rtl {
            position.x - area.x - half
          } else {
            area.right() - position.x - half
          }
        _ => area.bottom() - position.y - half
      }
      // 中心至少留 `dock_min_center`：宽度里还要扣掉另一侧停靠区占的位置
      let other = match placement {
        Left => self.side_extent(Right)
        Right => self.side_extent(Left)
        _ => 0.0
      }
      let extent = if placement == Bottom { area.height } else { area.width }
      let high = (extent - dock_min_center - other - dock_divider).max(
        dock_min_size,
      )
      self.model.resize_dock(
        placement,
        size.clamp(min=dock_min_size, max=high).to_double(),
      )
    }
  }
  if changed {
    self.changed(cx)
  }
}

///|
/// 某一侧停靠区现在占的宽度：展开时是尺寸加分隔条，折叠是边条，没有（或没有面板）是 0。
fn DockState::side_extent(self : DockState, placement : DockPlacement) -> Float {
  match self.model.pane(placement) {
    Some(pane) if !pane.root().all_panels().is_empty() =>
      if pane.is_open() {
        Float::from_double(pane.size()) + dock_divider
      } else {
        dock_rail
      }
    _ => 0.0
  }
}

///|
/// 键盘移动分隔条 `delta` 像素（右、下为正）。
fn DockState::nudge(
  self : DockState,
  what : DockResize,
  delta : Float,
  rtl : Bool,
  cx : @ui.Context[DockState],
) -> Unit {
  let changed = match what {
    ResizeSplit(id, index) =>
      match (self.splits.get(id), self.model.find_node(id)) {
        (Some(b), Some((_, node))) => {
          let horizontal = node.axis() == Some(Horizontal)
          let extent = if horizontal { b.width } else { b.height }
          let signed = if horizontal && rtl { -delta } else { delta }
          let mut before = 0.0
          for k in 0..<(index + 1) {
            before = before + node.sizes()[k]
          }
          self.model.resize_split(
            id,
            index,
            before + (signed / extent.max(1.0)).to_double(),
          )
        }
        _ => false
      }
    ResizePane(placement) =>
      match self.model.pane(placement) {
        Some(pane) => {
          // 往中心方向是变大：左（起点）边往终点方向、右边往起点方向、下面往上
          let toward : Float = match placement {
            Left => if rtl { -delta } else { delta }
            Right => if rtl { delta } else { -delta }
            _ => -delta
          }
          self.model.resize_dock(
            placement,
            (pane.size() + toward.to_double()).max(dock_min_size.to_double()),
          )
        }
        None => false
      }
  }
  if changed {
    self.changed(cx)
  }
}

// ---- 元素 ----

///|
/// 停靠面板区元素：把状态嵌进元素树。
pub struct DockArea {
  priv id : String
  priv state : @ui.Entity[DockState]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建。`id` 在窗口里要唯一：标签的 id 是 `<id>-tab-<面板>`，Tab 组是 `<id>-group-<节点>`，
/// 分隔条是 `<id>-divider-<节点>-<序号>`（拆分）或 `<id>-divider-<位置>`（停靠区）。
pub fn DockArea::new(id : String, state : @ui.Entity[DockState]) -> DockArea {
  { id, state, refine: None, }
}

///|
pub fn DockArea::refine(self : DockArea, f : (@ui.Div) -> @ui.Div) -> DockArea {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for DockArea with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend DockArea with @ui.IntoElement::{into_any}

///|
pub impl @ui.RenderOnce for DockArea with fn render(self, _window, app) {
  self.state.update(app, (state, _) => state.id = self.id)
  let root = @ui.div().id(self.id).size_full().child(self.state)
  let root = match self.refine {
    Some(f) => f(root)
    None => root
  }
  root.into_any()
}

// ---- 画 ----

///|
fn DockState::panel_title(self : DockState, id : String) -> String {
  match self.panels.get(id) {
    Some(p) => p.title
    None => id
  }
}

///|
fn DockState::divider(
  self : DockState,
  what : DockResize,
  id : String,
  horizontal : Bool,
  label : String,
  window : @ui.Window,
  cx : @ui.Context[DockState],
  rtl : Bool,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let active = match self.resizing {
    Some(r) => same_resize(r.what, what)
    None => false
  }
  let bar = @ui.div()
    .id(id)
    .flex_none()
    .flex()
    .items_center()
    .justify_center()
    .cursor(if horizontal { ResizeColumn } else { ResizeRow })
    .on_mouse_down(Left, (_, window, _) => {
      self.resizing = Some({ what, source: 1, })
      window.stop_propagation()
      cx.notify()
    })
    .on_pan((event, window, _) => {
      match event {
        Begin(..) => {
          self.resizing = Some({ what, source: 2, })
          self.drag = None
          window.refresh()
        }
        Update(position~, ..) => self.pointer_move(position, 2, rtl, window, cx)
        End(..) | Cancel => {
          self.resizing = None
          window.refresh()
        }
      }
    })
  let rule = @ui.div().bg(if active { c.ring } else { c.border })
  if horizontal {
    bar.w(dock_divider).h_full() |> ignore
    rule.w(1.0).h_full() |> ignore
  } else {
    bar.h(dock_divider).w_full() |> ignore
    rule.h(1.0).w_full() |> ignore
  }
  bar.hover(s => s.bg(c.accent.opacity(0.6))) |> ignore
  bar.child(rule) |> ignore
  // 键盘：聚焦后方向键移动
  let focus = window.use_focus_handle(id).tab_stop(true)
  bar
  .track_focus(focus)
  .on_key_down((event, window, _) => {
    let step : Float = if event.keystroke.modifiers.shift { 64.0 } else { 16.0 }
    let delta : Float = match event.keystroke.key {
      "left" => if horizontal { -step } else { 0.0 }
      "right" => if horizontal { step } else { 0.0 }
      "up" => if horizontal { 0.0 } else { -step }
      "down" => if horizontal { 0.0 } else { step }
      _ => 0.0
    }
    if delta != 0.0 {
      window.stop_propagation()
      self.nudge(what, delta, rtl, cx)
    }
  })
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(bar, radius=2.0, line=Edge) |> ignore
  }
  if window.accessibility_recording() {
    bar
    .a11y_role(Splitter)
    .a11y_label(label)
    .a11y_orientation(if horizontal { Vertical } else { Horizontal })
    // 增、减和右（下）、左（上）方向键走同一个 `nudge`，步长 16
    .a11y_on_increment((_, _) => self.nudge(what, 16.0, rtl, cx))
    .a11y_on_decrement((_, _) => self.nudge(what, -16.0, rtl, cx))
    |> ignore
  }
  bar
}

///|
fn same_resize(a : DockResize, b : DockResize) -> Bool {
  match (a, b) {
    (ResizeSplit(x, i), ResizeSplit(y, j)) => x == y && i == j
    (ResizePane(p), ResizePane(q)) => p == q
    _ => false
  }
}

///|
fn DockState::build_tab(
  self : DockState,
  panel : DockPanel,
  active : Bool,
  group : PaneNode,
  index : Int32,
  scroll : TabScroll,
  window : @ui.Window,
  cx : @ui.Context[DockState],
  rtl : Bool,
  text : KitStrings,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let id = "\{self.id}-tab-\{panel.id}"
  let label = dir_row(window.app())
    .gap(6.0)
    .child(
      if panel.icon is Some(icon) {
        @ui.div().child(@icons.icon(icon).size(14.0).decorative())
      } else {
        @ui.div()
      },
    )
    .child(
      @ui.div()
      .text_size(13.0)
      .line_height(20.0)
      .whitespace_nowrap()
      .child(panel.title),
    )
  let tab = dir_row(window.app())
    .h_full()
    .flex_none()
    .px(12.0)
    .gap(8.0)
    .text_color(if active { c.tab_active_foreground } else { c.tab_foreground })
    .child(label)
  if active {
    tab.bg(c.tab_active).border_b(2.0).border_color(c.primary) |> ignore
  } else {
    tab.hover(s => s.bg(c.accent.opacity(0.5))) |> ignore
  }
  if panel.closable {
    let close = @ui.div()
      .flex_none()
      .w(16.0)
      .h(16.0)
      .flex()
      .items_center()
      .justify_center()
      .rounded(3.0)
      .text_color(c.muted_foreground)
      .hover(s => s.bg(c.accent))
      .child(@icons.icon(X).size(12.0).decorative())
      .on_mouse_down(Left, (_, window, _) => window.stop_propagation())
      .on_click((_, window, _) => {
        window.stop_propagation()
        self.close_panel(panel.id, cx)
      })
    close.id("\{id}-close") |> ignore
    if window.accessibility_recording() {
      close
      .a11y_role(Button)
      .a11y_label(kit_format(text.dock_close_panel, [panel.title]))
      |> ignore
    }
    tab.child(close) |> ignore
  }
  // 漫游焦点：只有当前页的标签是 Tab 停靠点，方向键在标签之间换页（见标签栏的按键处理）
  let focus = window.use_focus_handle(id).tab_stop(active)
  tab
  .id(id)
  .track_focus(focus)
  .cursor_pointer()
  .on_mouse_down(Left, (event, _, _) => {
    self.activate(panel.id, cx)
    self.begin_drag(panel.id, event.position, 1)
  })
  .on_click((_, _, _) => self.activate(panel.id, cx))
  .on_pan((event, window, _) => {
    match event {
      Begin(position~, ..) => {
        self.activate(panel.id, cx)
        self.begin_drag(panel.id, position, 2)
        window.refresh()
      }
      Update(position~, ..) => self.pointer_move(position, 2, rtl, window, cx)
      End(..) => {
        let at = match self.drag {
          Some(d) => d.pointer
          None => { x: 0.0, y: 0.0, }
        }
        self.pointer_up(at, 2, rtl, window, cx)
      }
      Cancel => self.cancel(cx)
    }
  })
  .child(
    fill_probe((bounds, _) => {
      self.tabs[panel.id] = bounds
      scroll.measure_item(index, bounds) |> ignore
    }),
  )
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(tab, radius=0.0, line=Inside(c.foreground)) |> ignore
  }
  if window.accessibility_recording() {
    tab
    .a11y_role(Tab)
    .a11y_label(panel.title)
    .a11y_selected(active)
    .a11y_position(index + 1, group.panels().length())
    |> ignore
  }
  tab
}

///|
/// 取 Tab 组标签栏的状态，并把进行中的滚动推进一帧。
fn DockState::strip(
  self : DockState,
  group : PaneNode,
  rtl : Bool,
  window : @ui.Window,
) -> DockStrip {
  let strip = match self.strips.get(group.id) {
    Some(strip) => strip
    None => {
      let strip : DockStrip = {
        scroll: TabScroll::new(),
        motion: TabBarState::new(group.active()),
        shown: None,
        pending: false,
      }
      self.strips[group.id] = strip
      strip
    }
  }
  strip.scroll.resize(group.panels().length())
  if strip.pending {
    strip.pending = false
    strip.motion.reveal_tab(
      strip.scroll,
      group.active(),
      dock_tab_peek,
      rtl,
      window,
    )
  }
  strip.motion.advance_reveal(
    strip.scroll,
    "\{self.id}-strip-\{group.id}-reveal",
    window,
  )
  strip
}

///|
/// 标签都按这一帧的布局量过之后调用：当前标签、标签个数或栏宽变了，而当前标签没有整个
/// 露出时，下一帧滚过去。换页时带动画，第一次出现和栏宽变化时直接到位。
fn DockStrip::reveal_active(
  self : DockStrip,
  group : PaneNode,
  rtl : Bool,
  window : @ui.Window,
) -> Unit {
  let scroll = self.scroll
  let active = group.active()
  let width = scroll.viewport.width
  let now = (
    group.active_panel().unwrap_or(""),
    active,
    scroll.item_count(),
    width,
  )
  guard width > 0.0 && self.shown != Some(now) else { return }
  let animate = self.shown is Some((_, _, _, before)) && before == width
  self.shown = Some(now)
  let offset = scroll.offset()
  guard scroll.offset_revealing(
      active,
      dock_tab_peek,
      rtl,
      offset~,
      max=scroll.max_offset(),
    )
    is Some(to) &&
    to != offset else {
    return
  }
  if animate {
    self.pending = true
  } else {
    self.motion.reveal = None
    scroll.scroll_to(to)
  }
  window.request_animation_frame()
}

///|
fn DockState::build_group(
  self : DockState,
  pane : DockPane,
  group : PaneNode,
  first : Bool,
  window : @ui.Window,
  app : @ui.App,
  cx : @ui.Context[DockState],
  rtl : Bool,
  text : KitStrings,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let bar = h_flex()
    .id("\{self.id}-bar-\{group.id}")
    .flex_row_dir(app)
    .h(self.bar_height)
    .w_full()
    .flex_none()
    .bg(c.tab_bar)
    .border_b(1.0)
    .border_color(c.border)
  let panels = group.panels()
  let strip = self.strip(group, rtl, window)
  let scroll = strip.scroll
  // 标签条的内容：至少和可视区域一样宽，放不下时由外面的容器滚动
  let tabs = @ui.div().flex().flex_row_dir(app).flex_none().h_full()
  tabs.style().min_width = @ui.Length::Fraction(1.0)
  for i in 0..<panels.length() {
    if self.panels.get(panels[i]) is Some(panel) {
      tabs.child(
        self.build_tab(
          panel,
          i == group.active(),
          group,
          i,
          scroll,
          window,
          cx,
          rtl,
          text,
        ),
      )
      |> ignore
    }
  }
  let viewport = @ui.div()
    .id("\{self.id}-strip-\{group.id}")
    .flex()
    .flex_row()
    .flex_1()
    .min_w(0.0)
    .h_full()
    .overflow_x_scroll(scroll.handle)
    .hide_scrollbars()
    .child(fill_probe((bounds, _) => scroll.measure_viewport(bounds) |> ignore))
    .child(tabs)
    // 排在标签后面：这时标签都量过了
    .child(fill_probe((_, window) => strip.reveal_active(group, rtl, window)))
  if window.accessibility_recording() {
    // 标签列表就是会滚动的这一层：滚动状态和动作留在它上面
    viewport
    .a11y_role(TabList)
    .a11y_orientation(Horizontal)
    .a11y_label(self.placement_name(pane.placement, text))
    |> ignore
  }
  bar.child(viewport) |> ignore
  // 停靠区第一个组的右端（终点边）放折叠按钮
  if first && pane.placement != Center {
    let icon = match pane.placement {
      Left => cc_icon(PanelLeft, size=16.0)
      Right => cc_icon(PanelRight, size=16.0)
      _ => cb_icon(PanelBottom).decorative()
    }
    let button = @ui.div()
      .flex_none()
      .w(28.0)
      .h(28.0)
      .mx(4.0)
      .flex()
      .items_center()
      .justify_center()
      .text_color(c.muted_foreground)
      .child(icon)
    cb_activatable(
      button,
      "\{self.id}-collapse-\{pane.placement.index()}",
      window,
      radius=theme.radius,
      (_, _, _) => self.set_dock_open(pane.placement, false, cx),
    )
    |> ignore
    button.hover(s => s.bg(c.accent)) |> ignore
    if window.accessibility_recording() {
      button.a11y_role(Button).a11y_label(text.collapse) |> ignore
    }
    bar.child(button) |> ignore
  }
  // 标签栏的键盘：左右换页，Alt 加左右移动标签
  bar.on_key_down((event, window, _) => {
    let key = event.keystroke.key
    if (key != "left" && key != "right") || panels.is_empty() {
      return
    }
    let forward = (key == "right") != rtl
    let current = group.active()
    let next = if forward { current + 1 } else { current - 1 }
    if next < 0 || next >= panels.length() {
      return
    }
    window.stop_propagation()
    if event.keystroke.modifiers.alt {
      // 把当前标签移到 next 的位置（落点序号按放下前的下标算）
      let zone = InsertAt(if next > current { next + 1 } else { next })
      self.move_panel(panels[current], group.id, zone, cx)
      self.announce_move(panels[current], window)
    } else {
      self.activate(panels[next], cx)
    }
  })
  |> ignore
  let content = @ui.div()
    .id("\{self.id}-panel-\{group.id}")
    .flex_1()
    .min_h(0.0)
    .w_full()
    .overflow_hidden()
  match group.active_panel() {
    Some(id) =>
      match self.panels.get(id) {
        Some(panel) => {
          content.child((panel.content)(window, app)) |> ignore
          if window.accessibility_recording() {
            content.a11y_role(TabPanel).a11y_label(panel.title) |> ignore
          }
        }
        None => ()
      }
    None => ()
  }
  v_flex()
  .id("\{self.id}-group-\{group.id}")
  .size_full()
  .min_w(0.0)
  .min_h(0.0)
  .bg(c.background)
  .child(bar)
  .child(content)
  .child(fill_probe((bounds, _) => self.groups[group.id] = bounds))
}

///|
fn DockState::build_node(
  self : DockState,
  pane : DockPane,
  node : PaneNode,
  first_group : Int32,
  window : @ui.Window,
  app : @ui.App,
  cx : @ui.Context[DockState],
  rtl : Bool,
  text : KitStrings,
) -> @ui.Div {
  match node.axis() {
    None =>
      self.build_group(
        pane,
        node,
        node.id == first_group,
        window,
        app,
        cx,
        rtl,
        text,
      )
    Some(axis) => {
      let horizontal = axis == Horizontal
      let container = if horizontal {
        @ui.div().flex().flex_row_dir(app)
      } else {
        v_flex()
      }
      container
      .id("\{self.id}-split-\{node.id}")
      .size_full()
      .min_w(0.0)
      .min_h(0.0)
      |> ignore
      let kids = node.children()
      let sizes = node.sizes()
      for i in 0..<kids.length() {
        if i > 0 {
          container.child(
            self.divider(
              ResizeSplit(node.id, i - 1),
              "\{self.id}-divider-\{node.id}-\{i - 1}",
              horizontal,
              text.resize,
              window,
              cx,
              rtl,
            ),
          )
          |> ignore
        }
        let cell = self.build_node(
          pane,
          kids[i],
          first_group,
          window,
          app,
          cx,
          rtl,
          text,
        )
        let holder = @ui.div()
          .min_w(0.0)
          .min_h(0.0)
          .overflow_hidden()
          .child(cell)
        if horizontal {
          holder.w_relative(Float::from_double(sizes[i])).h_full() |> ignore
        } else {
          holder.h_relative(Float::from_double(sizes[i])).w_full() |> ignore
        }
        container.child(holder) |> ignore
      }
      container.child(fill_probe((bounds, _) => self.splits[node.id] = bounds))
    }
  }
}

///|
fn DockPlacement::index(self : DockPlacement) -> Int32 {
  match self {
    Center => 0
    Left => 1
    Right => 2
    Bottom => 3
  }
}

///|
/// 一个停靠区：展开时是窗格树，折叠时是一条带展开按钮的边条。
fn DockState::build_dock(
  self : DockState,
  pane : DockPane,
  window : @ui.Window,
  app : @ui.App,
  cx : @ui.Context[DockState],
  rtl : Bool,
  text : KitStrings,
) -> @ui.Div? {
  if pane.root().all_panels().is_empty() {
    return None
  }
  let theme = Theme::global()
  let c = theme.colors
  let placement = pane.placement
  let side = placement != Bottom
  if !pane.is_open() {
    let icon = match placement {
      Left => cc_icon(PanelLeft, size=16.0)
      Right => cc_icon(PanelRight, size=16.0)
      _ => cb_icon(PanelBottom).decorative()
    }
    let button = @ui.div()
      .w(24.0)
      .h(24.0)
      .flex()
      .items_center()
      .justify_center()
      .text_color(c.muted_foreground)
      .child(icon)
    cb_activatable(
      button,
      "\{self.id}-expand-\{placement.index()}",
      window,
      radius=theme.radius,
      (_, _, _) => self.set_dock_open(placement, true, cx),
    )
    |> ignore
    button.hover(s => s.bg(c.accent)) |> ignore
    if window.accessibility_recording() {
      button
      .a11y_role(Button)
      .a11y_label(
        kit_format(text.dock_expand_side, [self.placement_name(placement, text)]),
      )
      |> ignore
    }
    let rail = h_flex()
      .flex_none()
      .items_start()
      .justify_center()
      .p(2.0)
      .bg(c.sidebar)
      .child(button)
    if side {
      rail.w(dock_rail).h_full().flex_col().border_color(c.border) |> ignore
      if placement == Left {
        rail.border_r(1.0) |> ignore
      } else {
        rail.border_l(1.0) |> ignore
      }
    } else {
      rail.h(dock_rail).w_full().border_t(1.0).border_color(c.border) |> ignore
    }
    return Some(rail)
  }
  let first = pane.root().first_group().id
  let tree = self.build_node(
    pane,
    pane.root(),
    first,
    window,
    app,
    cx,
    rtl,
    text,
  )
  let dock = @ui.div().id("\{self.id}-dock-\{placement.index()}").child(tree)
  if side {
    // 窗口变窄时两侧跟着收窄，给中心留出 `dock_min_center`；存下来的尺寸不变
    dock.w(Float::from_double(pane.size())).min_w(dock_min_size).h_full()
    |> ignore
  } else {
    dock.flex_none().h(Float::from_double(pane.size())).w_full() |> ignore
  }
  if window.accessibility_recording() {
    dock.a11y_role(Group).a11y_label(self.placement_name(placement, text))
    |> ignore
  }
  Some(dock)
}

///|
pub impl @ui.Render for DockState with fn render(self, window, cx) {
  let theme = Theme::global()
  let c = theme.colors
  let app = window.app()
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let text = KitStrings::of(window)
  let model = self.model
  self.bar_height = fit_text_height(window, dock_bar_height, 20.0)
  let left = match model.pane(Left) {
    Some(p) => self.build_dock(p, window, app, cx, rtl, text)
    None => None
  }
  let right = match model.pane(Right) {
    Some(p) => self.build_dock(p, window, app, cx, rtl, text)
    None => None
  }
  let bottom = match model.pane(Bottom) {
    Some(p) => self.build_dock(p, window, app, cx, rtl, text)
    None => None
  }
  let center_pane = model.center()
  let center = if center_pane.root().all_panels().is_empty() {
    @ui.div()
    .size_full()
    .flex()
    .items_center()
    .justify_center()
    .text_color(c.muted_foreground)
    .text_size(13.0)
    .child(KitStrings::of(window).empty)
  } else {
    self.build_node(
      center_pane,
      center_pane.root(),
      center_pane.root().first_group().id,
      window,
      app,
      cx,
      rtl,
      text,
    )
  }
  let divider = (placement : DockPlacement, horizontal : Bool) => {
    self.divider(
      ResizePane(placement),
      "\{self.id}-divider-\{placement.index()}",
      horizontal,
      kit_format(text.dock_resize_side, [self.placement_name(placement, text)]),
      window,
      cx,
      rtl,
    )
  }
  let column = v_flex()
    .flex_1()
    .min_w(dock_min_center)
    .h_full()
    .child(@ui.div().flex_1().min_h(0.0).w_full().child(center))
  if bottom is Some(dock) {
    if model.pane(Bottom).map(p => p.is_open()).unwrap_or(false) {
      column.child(divider(Bottom, false)) |> ignore
    }
    column.child(dock) |> ignore
  }
  let row = @ui.div().flex().flex_row_dir(app).size_full().bg(c.background)
  if left is Some(dock) {
    row.child(dock) |> ignore
    if model.pane(Left).map(p => p.is_open()).unwrap_or(false) {
      row.child(divider(Left, true)) |> ignore
    }
  }
  row.child(column) |> ignore
  if right is Some(dock) {
    if model.pane(Right).map(p => p.is_open()).unwrap_or(false) {
      row.child(divider(Right, true)) |> ignore
    }
    row.child(dock) |> ignore
  }
  let root = @ui.div()
    .id("\{self.id}-root")
    .size_full()
    .text_color(c.foreground)
    .on_key_down((event, window, _) => {
      if event.keystroke.key == "escape" &&
        (self.drag is Some(_) || self.resizing is Some(_)) {
        window.stop_propagation()
        self.cancel(cx)
      }
    })
    .child(row)
  // 全局指针：拖动标签和分隔条时，指针移出本区域也继续
  root.child(
    fill_probe((bounds, window) => {
      self.area = bounds
      window.on_mouse_event((event, phase, window, _) => {
        if !(phase is Capture) {
          return
        }
        match event {
          Move(e) => self.pointer_move(e.position, 1, rtl, window, cx)
          Up(e) =>
            if e.button is Left {
              self.pointer_up(e.position, 1, rtl, window, cx)
            }
          _ => ()
        }
      })
    }),
  )
  |> ignore
  // 落点提示和跟手的标签
  if self.drag is Some(drag) && drag.active {
    if drag.target is Some((group, zone)) {
      if self.drop_rect(group, zone, rtl) is Some(r) {
        root.child(
          @ui.div()
          .absolute()
          .left(r.x - self.area.x)
          .top(r.y - self.area.y)
          .w(r.width)
          .h(r.height)
          .rounded(if zone is InsertAt(_) { 1.0 } else { theme.radius })
          .bg(c.primary.opacity(if zone is InsertAt(_) { 1.0 } else { 0.18 }))
          .border(if zone is InsertAt(_) { 0.0 } else { 1.0 })
          .border_color(c.primary),
        )
        |> ignore
      }
    }
    let ghost = h_flex()
      .absolute()
      .left(drag.pointer.x - self.area.x + 10.0)
      .top(drag.pointer.y - self.area.y + 10.0)
      .px(10.0)
      .h(fit_text_height(window, 28.0, 13.0 * 1.4))
      .rounded(theme.radius)
      .bg(c.popover)
      .text_color(c.popover_foreground)
      .text_size(13.0)
      .child(self.panel_title(drag.panel))
    popover_shadow(ghost) |> ignore
    root.child(ghost.a11y_exclude()) |> ignore
  }
  root.into_any()
}
