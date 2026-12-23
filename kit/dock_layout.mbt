// 停靠面板的布局模型：中心和左、右、下三个停靠区各有一棵窗格树，树的叶子是 Tab 组（一
// 串面板加当前页），内部节点是沿一个方向排开的拆分（每个孩子一个占比）。拖动面板重排、
// 拖到别的组里或边上拆分、关闭、折叠都落在这棵树上，改完统一规整（`normalize`），整份布局
// 可以序列化成 JSON 再恢复。不依赖界面，可以直接做确定性测试。
//
// 移植自 gpui-component 的 `dock` 模块里的纯布局部分（`dock/layout/{tree,edit,normalize}.rs`、
// `dock/state.rs`，Apache-2.0），测试也跟着移植。与上游的不同：
//
// - 上游的拆分尺寸是 `Option<Pixels>`（没定的槽位用 0 当哨兵），这里是占比（`Double`，各孩子
//   之和为 1，没给的均分），窗口缩放时布局不用重算；停靠区自己的宽、高是像素；
// - 面板只有编号（字符串），内容由 `DockState` 登记的 `DockPanel` 提供；恢复布局时没登记的
//   编号被丢掉（上游把它连同负载原样保留，这里没有负载）；
// - 序列化是自己的 JSON 格式（见 `DockModel::to_json`），不兼容上游的 `DockAreaState`；
// - 没有上游的“缩放（zoom）”“锁定（locked）”“面板 id 变化事件”。

// ---- 基本类型 ----

///|
/// 拆分的方向：`Horizontal` 孩子左右并排，`Vertical` 上下叠放。
#derive(Eq, Debug)
pub(all) enum DockAxis {
  Horizontal
  Vertical
}

///|
/// 一个窗格（Tab 组）的哪一边：拖到边上就在那一边拆出新组。
#derive(Eq, Debug)
pub(all) enum DockEdge {
  EdgeLeft
  EdgeRight
  EdgeTop
  EdgeBottom
}

///|
/// 停靠区的位置。左右是“起点边、终点边”：从右往左的布局里对调。
#derive(Eq, Debug)
pub(all) enum DockPlacement {
  Center
  Left
  Right
  Bottom
}

///|
/// 放到一个 Tab 组上的方式：插到第几个标签的位置，或者在某一边拆出新组。
#derive(Eq, Debug)
pub(all) enum DockZone {
  InsertAt(Int32)
  SplitAt(DockEdge)
}

///|
/// 描述一棵窗格树的初始形状，给 `DockState::set_center`、`set_dock` 用。
#derive(Eq, Debug)
pub(all) enum DockSpec {
  /// 一个 Tab 组：面板编号和当前页
  Tabs(Array[String], active~ : Int32)
  /// 沿一个方向拆分：孩子和各自的占比（给空数组表示均分）
  Split(DockAxis, Array[DockSpec], sizes~ : Array[Double])
}

///|
/// 一个 Tab 组，当前页是第一个。
pub fn dock_tabs(panels : Array[String], active~ : Int32 = 0) -> DockSpec {
  Tabs(panels, active~)
}

///|
/// 沿 `axis` 拆分，`sizes` 是各孩子的占比（不给就均分，给了会按总和归一）。
pub fn dock_split(
  axis : DockAxis,
  children : Array[DockSpec],
  sizes~ : Array[Double] = [],
) -> DockSpec {
  Split(axis, children, sizes~)
}

///|
/// 窗格树的一个节点：拆分（有 `axis`）或 Tab 组。`id` 在整份布局里唯一，结构编辑和规整
/// 之后保持不变（视图按它保存位置、拖动状态）。
pub struct PaneNode {
  id : Int32
  priv axis : DockAxis?
  priv mut children : Array[PaneNode]
  /// 拆分时每个孩子的占比，长度和孩子数一致，总和为 1
  priv mut sizes : Array[Double]
  /// Tab 组时的面板编号
  priv panels : Array[String]
  priv mut active : Int32
}

///|
pub fn PaneNode::is_split(self : PaneNode) -> Bool {
  self.axis is Some(_)
}

///|
pub fn PaneNode::axis(self : PaneNode) -> DockAxis? {
  self.axis
}

///|
pub fn PaneNode::children(self : PaneNode) -> Array[PaneNode] {
  self.children
}

///|
pub fn PaneNode::sizes(self : PaneNode) -> Array[Double] {
  self.sizes
}

///|
pub fn PaneNode::panels(self : PaneNode) -> Array[String] {
  self.panels
}

///|
/// 当前页的序号（越界时已经钳在范围里；没有面板时是 0）。
pub fn PaneNode::active(self : PaneNode) -> Int32 {
  self.active
}

///|
/// 当前页的面板编号。
pub fn PaneNode::active_panel(self : PaneNode) -> String? {
  if self.active >= 0 && self.active < self.panels.length() {
    Some(self.panels[self.active])
  } else {
    None
  }
}

///|
/// 这棵子树里所有面板编号，深度优先、从前往后。
pub fn PaneNode::all_panels(self : PaneNode) -> Array[String] {
  let out = []
  self.collect_panels(out)
  out
}

///|
fn PaneNode::collect_panels(self : PaneNode, out : Array[String]) -> Unit {
  if self.is_split() {
    for child in self.children {
      child.collect_panels(out)
    }
  } else {
    for p in self.panels {
      out.push(p)
    }
  }
}

///|
/// 一个窗格树加分配节点编号的计数器；整份布局的几棵树共用一个计数器，节点编号不会重复。
pub struct DockCounter {
  priv mut next : Int32
}

///|
pub fn DockCounter::new() -> DockCounter {
  { next: 0, }
}

///|
fn DockCounter::take(self : DockCounter) -> Int32 {
  let id = self.next
  self.next += 1
  id
}

///|
fn dock_new_tabs(
  counter : DockCounter,
  panels : Array[String],
  active : Int32,
) -> PaneNode {
  { id: counter.take(), axis: None, children: [], sizes: [], panels, active, }
}

///|
/// 占比归一：长度对不上、有非正的值时均分。
fn dock_normalize_sizes(sizes : Array[Double], count : Int32) -> Array[Double] {
  if count == 0 {
    return []
  }
  let mut sum = 0.0
  let mut valid = sizes.length() == count
  if valid {
    for s in sizes {
      if s.is_nan() || s.is_inf() || s <= 0.0 {
        valid = false
      }
      sum = sum + s
    }
  }
  if !valid || sum <= 0.0 {
    return Array::make(count, 1.0 / count.to_double())
  }
  sizes.map(s => s / sum)
}

///|
/// 按描述建一棵树。
pub fn PaneNode::from_spec(counter : DockCounter, spec : DockSpec) -> PaneNode {
  match spec {
    Tabs(panels, active~) => dock_new_tabs(counter, panels.copy(), active)
    Split(axis, children, sizes~) => {
      let nodes = children.map(c => PaneNode::from_spec(counter, c))
      {
        id: counter.take(),
        axis: Some(axis),
        children: nodes,
        sizes: dock_normalize_sizes(sizes, nodes.length()),
        panels: [],
        active: 0,
      }
    }
  }
}

// ---- 规整 ----

///|
/// 规整：丢掉空的 Tab 组、只剩一个孩子的拆分换成那个孩子（孩子保留自己的编号）、同方向嵌套的
/// 拆分并进父拆分（占比按父槽位的份额折算）、当前页钳在范围里。根节点留着，哪怕是空 Tab 组。
/// 返回规整后的节点（可能是原来的某个孩子），空组返回 `None`。
fn PaneNode::normalized(self : PaneNode) -> PaneNode? {
  match self.axis {
    None => {
      if self.panels.is_empty() {
        return None
      }
      self.active = self.active.clamp(min=0, max=self.panels.length() - 1)
      Some(self)
    }
    Some(axis) => {
      let kids = []
      let weights = []
      for i in 0..<self.children.length() {
        match self.children[i].normalized() {
          None => ()
          Some(child) => {
            let weight = self.sizes[i]
            // 同方向的拆分并进来：孩子的占比乘上这个槽位的份额
            if child.axis == Some(axis) {
              for k in 0..<child.children.length() {
                kids.push(child.children[k])
                weights.push(child.sizes[k] * weight)
              }
            } else {
              kids.push(child)
              weights.push(weight)
            }
          }
        }
      }
      if kids.is_empty() {
        return None
      }
      if kids.length() == 1 {
        return Some(kids[0])
      }
      self.children = kids
      self.sizes = dock_normalize_sizes(weights, kids.length())
      Some(self)
    }
  }
}

///|
/// 一棵树（根）规整；根被整个丢掉时换成一个空 Tab 组。
fn dock_normalize_root(root : PaneNode, counter : DockCounter) -> PaneNode {
  match root.normalized() {
    Some(node) => node
    None => dock_new_tabs(counter, [], 0)
  }
}

// ---- 查找 ----

///|
fn PaneNode::find(self : PaneNode, id : Int32) -> PaneNode? {
  if self.id == id {
    return Some(self)
  }
  for child in self.children {
    if child.find(id) is Some(found) {
      return Some(found)
    }
  }
  None
}

///|
/// 含有面板 `panel` 的 Tab 组。
fn PaneNode::group_of(self : PaneNode, panel : String) -> PaneNode? {
  if self.is_split() {
    for child in self.children {
      if child.group_of(panel) is Some(found) {
        return Some(found)
      }
    }
    None
  } else if self.panels.contains(panel) {
    Some(self)
  } else {
    None
  }
}

///|
/// 节点 `id` 的父拆分和它在父里的序号。
fn PaneNode::parent_of(self : PaneNode, id : Int32) -> (PaneNode, Int32)? {
  for i in 0..<self.children.length() {
    if self.children[i].id == id {
      return Some((self, i))
    }
    if self.children[i].parent_of(id) is Some(found) {
      return Some(found)
    }
  }
  None
}

// ---- 布局 ----

///|
/// 一个停靠区：窗格树、像素尺寸（左右是宽，下面是高）和折叠状态。
pub struct DockPane {
  placement : DockPlacement
  priv mut root : PaneNode
  priv mut size : Double
  priv mut open : Bool
}

///|
pub fn DockPane::root(self : DockPane) -> PaneNode {
  self.root
}

///|
pub fn DockPane::size(self : DockPane) -> Double {
  self.size
}

///|
pub fn DockPane::is_open(self : DockPane) -> Bool {
  self.open
}

///|
/// 整份布局：中心，以及可能有的左、右、下停靠区。
pub struct DockModel {
  priv counter : DockCounter
  priv mut center : DockPane
  priv mut left : DockPane?
  priv mut right : DockPane?
  priv mut bottom : DockPane?
}

///|
pub fn DockModel::new() -> DockModel {
  let counter = DockCounter::new()
  {
    counter,
    center: {
      placement: Center,
      root: dock_new_tabs(counter, [], 0),
      size: 0.0,
      open: true,
    },
    left: None,
    right: None,
    bottom: None,
  }
}

///|
pub fn DockModel::center(self : DockModel) -> DockPane {
  self.center
}

///|
/// 某个位置的停靠区（没有时是 `None`；`Center` 总是有）。
pub fn DockModel::pane(
  self : DockModel,
  placement : DockPlacement,
) -> DockPane? {
  match placement {
    Center => Some(self.center)
    Left => self.left
    Right => self.right
    Bottom => self.bottom
  }
}

///|
fn DockModel::set_pane(self : DockModel, pane : DockPane) -> Unit {
  match pane.placement {
    Center => self.center = pane
    Left => self.left = Some(pane)
    Right => self.right = Some(pane)
    Bottom => self.bottom = Some(pane)
  }
}

///|
/// 设置中心区的窗格树。
pub fn DockModel::set_center(self : DockModel, spec : DockSpec) -> Unit {
  self.center = {
    placement: Center,
    root: dock_normalize_root(
      PaneNode::from_spec(self.counter, spec),
      self.counter,
    ),
    size: 0.0,
    open: true,
  }
}

///|
/// 设置（或替换）一个停靠区：窗格树、像素尺寸、是否展开。
pub fn DockModel::set_dock(
  self : DockModel,
  placement : DockPlacement,
  spec : DockSpec,
  size~ : Double = 240.0,
  open~ : Bool = true,
) -> Unit {
  if placement == Center {
    self.set_center(spec)
    return
  }
  self.set_pane({
    placement,
    root: dock_normalize_root(
      PaneNode::from_spec(self.counter, spec),
      self.counter,
    ),
    size,
    open,
  })
}

///|
/// 所有停靠区（中心在前，再是左、右、下里有的）。
pub fn DockModel::panes(self : DockModel) -> Array[DockPane] {
  let out = [self.center]
  for pane in [self.left, self.right, self.bottom] {
    if pane is Some(p) {
      out.push(p)
    }
  }
  out
}

///|
/// 整份布局里所有面板编号。
pub fn DockModel::all_panels(self : DockModel) -> Array[String] {
  let out = []
  for pane in self.panes() {
    pane.root.collect_panels(out)
  }
  out
}

///|
/// 含有面板 `panel` 的停靠区和 Tab 组。
pub fn DockModel::locate(
  self : DockModel,
  panel : String,
) -> (DockPane, PaneNode)? {
  for pane in self.panes() {
    if pane.root.group_of(panel) is Some(group) {
      return Some((pane, group))
    }
  }
  None
}

///|
/// 节点编号 `id` 所在的停靠区和节点。
pub fn DockModel::find_node(
  self : DockModel,
  id : Int32,
) -> (DockPane, PaneNode)? {
  for pane in self.panes() {
    if pane.root.find(id) is Some(node) {
      return Some((pane, node))
    }
  }
  None
}

// ---- 编辑 ----

///|
/// 把面板 `panel` 放进 Tab 组 `group`（编号），插在第 `index` 个位置（不给就放最后），
/// `activate` 时让它成为当前页。面板已经在布局里、组不存在都不改动，返回 `false`。
pub fn DockModel::insert_panel(
  self : DockModel,
  panel : String,
  group : Int32,
  index? : Int32,
  activate~ : Bool = true,
) -> Bool {
  if self.locate(panel) is Some(_) {
    return false
  }
  match self.find_node(group) {
    Some((_, node)) if !node.is_split() => {
      let at = index
        .unwrap_or(node.panels.length())
        .clamp(min=0, max=node.panels.length())
      node.panels.insert(at, panel)
      if activate {
        node.active = at
      } else if at <= node.active && node.panels.length() > 1 {
        node.active += 1
      }
      true
    }
    _ => false
  }
}

///|
/// 去掉面板 `panel`，空了的组、只剩一个孩子的拆分随之规整。返回有没有这个面板。
pub fn DockModel::remove_panel(self : DockModel, panel : String) -> Bool {
  guard self.locate(panel) is Some((pane, group)) else { return false }
  let at = group.panels.search(panel).unwrap_or(0)
  group.panels.remove(at) |> ignore
  // 去掉的是当前页或排在它前面的：当前页往前挪一格，不要跳到别的面板上
  if at < group.active || (at == group.active && group.active > 0) {
    group.active -= 1
  }
  pane.root = dock_normalize_root(pane.root, self.counter)
  true
}

///|
/// 让面板成为它所在组的当前页。
pub fn DockModel::activate(self : DockModel, panel : String) -> Bool {
  guard self.locate(panel) is Some((_, group)) else { return false }
  let at = group.panels.search(panel).unwrap_or(0)
  let changed = group.active != at
  group.active = at
  changed
}

///|
/// 拆分边对应的方向和新组是不是排在前面。
fn DockEdge::split_axis(self : DockEdge) -> (DockAxis, Bool) {
  match self {
    EdgeLeft => (Horizontal, true)
    EdgeRight => (Horizontal, false)
    EdgeTop => (Vertical, true)
    EdgeBottom => (Vertical, false)
  }
}

///|
/// 把面板 `panel` 移到 Tab 组 `group`（编号）上：`InsertAt(index)` 插到第 `index` 个标签的位置，
/// `SplitAt(edge)` 在那一边拆出一个只含它的新组（新组占一半）。可以跨停靠区。
///
/// 不改动、返回 `false` 的情况：面板或目标组不存在；拖回自己所在的组并且位置没变；组里只有
/// 它自己时往自己所在的组的边上拆分（没有意义）。移动之后原来的组空了就被规整掉，
/// 目标组的编号不变。
pub fn DockModel::move_panel(
  self : DockModel,
  panel : String,
  group : Int32,
  zone : DockZone,
) -> Bool {
  guard self.locate(panel) is Some((_, source)) else { return false }
  guard self.find_node(group) is Some((_, target)) else { return false }
  if target.is_split() {
    return false
  }
  match zone {
    InsertAt(index) => {
      if source.id == target.id {
        // 组内重排：先按原来的下标算出放下之后的位置
        let from = target.panels.search(panel).unwrap_or(0)
        let mut to = index.clamp(min=0, max=target.panels.length())
        if to > from {
          to -= 1
        }
        if to == from {
          return false
        }
        target.panels.remove(from) |> ignore
        target.panels.insert(to, panel)
        target.active = to
        return true
      }
      self.remove_panel(panel) |> ignore
      // 目标组在移除时可能被规整成了别的节点（它自己不会被丢，因为里面至少有别的面板）
      self.insert_panel(panel, group, index~, activate=true)
    }
    SplitAt(edge) => {
      if source.id == target.id && target.panels.length() == 1 {
        return false
      }
      self.remove_panel(panel) |> ignore
      guard self.find_node(group) is Some((pane, node)) else { return false }
      let (axis, before) = edge.split_axis()
      let fresh = dock_new_tabs(self.counter, [panel], 0)
      match pane.root.parent_of(node.id) {
        Some((parent, at)) if parent.axis == Some(axis) => {
          // 父拆分同方向：新组作为兄弟插在旁边，把这个槽位的份额一分为二
          let weight = parent.sizes[at]
          parent.sizes[at] = weight / 2.0
          let place = if before { at } else { at + 1 }
          parent.children.insert(place, fresh)
          parent.sizes.insert(place, weight / 2.0)
        }
        _ => {
          // 在原位置换成一个新的拆分，原来的组保持编号
          let holder : PaneNode = {
            id: self.counter.take(),
            axis: Some(axis),
            children: if before {
              [fresh, node]
            } else {
              [node, fresh]
            },
            sizes: [0.5, 0.5],
            panels: [],
            active: 0,
          }
          match pane.root.parent_of(node.id) {
            Some((parent, at)) => parent.children[at] = holder
            None => pane.root = holder
          }
        }
      }
      pane.root = dock_normalize_root(pane.root, self.counter)
      true
    }
  }
}

///|
/// 把拆分节点 `id` 的两个相邻孩子之间的分隔条移到 `boundary` 占整个拆分的比例处：
/// 第 `index` 和 `index + 1` 个孩子分摊它们原来的总占比，每个孩子至少留 `min_ratio`。
pub fn DockModel::resize_split(
  self : DockModel,
  id : Int32,
  index : Int32,
  boundary : Double,
  min_ratio~ : Double = 0.05,
) -> Bool {
  guard self.find_node(id) is Some((_, node)) else { return false }
  guard node.is_split() && index >= 0 && index + 1 < node.children.length() else {
    return false
  }
  let mut before = 0.0
  for k in 0..<index {
    before = before + node.sizes[k]
  }
  let total = node.sizes[index] + node.sizes[index + 1]
  let low = min_ratio.min(total / 2.0)
  let first = (boundary - before).clamp(min=low, max=total - low)
  if first == node.sizes[index] {
    return false
  }
  node.sizes[index] = first
  node.sizes[index + 1] = total - first
  true
}

///|
/// 设置停靠区的尺寸（像素）。
pub fn DockModel::resize_dock(
  self : DockModel,
  placement : DockPlacement,
  size : Double,
) -> Bool {
  guard self.pane(placement) is Some(pane) && placement != Center else {
    return false
  }
  if pane.size == size {
    return false
  }
  pane.size = size
  true
}

///|
/// 展开或折叠一个停靠区。
pub fn DockModel::set_open(
  self : DockModel,
  placement : DockPlacement,
  open : Bool,
) -> Bool {
  guard self.pane(placement) is Some(pane) && placement != Center else {
    return false
  }
  if pane.open == open {
    return false
  }
  pane.open = open
  true
}

// ---- 拖放落点 ----

///|
/// 面板拖到 Tab 组上时落点的判定（纯几何）：`bounds` 是组的范围，`bar_height` 是标签栏高度，
/// `tabs` 是各标签的范围（窗口坐标，按序号）。指针在标签栏里：插到离它最近的标签缝里
/// （标签中点的左边是这个标签前面，右边是后面，从右往左的布局里 `rtl` 为真，对调）；
/// 在内容区里：靠近四条边的 1/4 范围是在那一边拆分，中间是追加到组末尾。
pub fn dock_drop_zone(
  bounds : @scene.Bounds,
  bar_height : Float,
  tabs : Array[@scene.Bounds],
  x : Float,
  y : Float,
  rtl~ : Bool = false,
) -> DockZone {
  if y < bounds.y + bar_height {
    let mut index = 0
    for k in 0..<tabs.length() {
      let mid = tabs[k].x + tabs[k].width / 2.0
      let past = if rtl { x < mid } else { x > mid }
      if past {
        index = k + 1
      }
    }
    return InsertAt(index)
  }
  let content_top = bounds.y + bar_height
  let content_height = (bounds.height - bar_height).max(1.0)
  let fx = ((x - bounds.x) / bounds.width.max(1.0)).clamp(min=0.0, max=1.0)
  let fy = ((y - content_top) / content_height).clamp(min=0.0, max=1.0)
  // 离哪条边最近、并且落在那条边的 1/4 范围里
  let dl : Float = fx
  let dr : Float = 1.0 - fx
  let dt : Float = fy
  let db : Float = 1.0 - fy
  let nearest : Float = dl.min(dr).min(dt).min(db)
  if nearest >= 0.25 {
    return InsertAt(tabs.length())
  }
  if nearest == dl {
    SplitAt(EdgeLeft)
  } else if nearest == dr {
    SplitAt(EdgeRight)
  } else if nearest == dt {
    SplitAt(EdgeTop)
  } else {
    SplitAt(EdgeBottom)
  }
}

// ---- 序列化 ----

///|
/// 恢复布局时的错误：JSON 不合法或结构不对。
pub suberror DockLayoutError {
  Invalid(String)
}

///|
/// 数字写成 JSON：整数不带小数点，其余最多三位小数、去掉末尾的 0。
fn dock_json_number(value : Double) -> String {
  dock_format_digits(value, 3)
}

///|
fn dock_format_digits(value : Double, digits : Int32) -> String {
  if (value - value.round()).abs() < 1.0e-9 {
    return chart_format_number(value, 0)
  }
  let text = chart_format_number(value, digits)
  let mut end = text.length()
  while end > 0 && text[end - 1] == '0' {
    end -= 1
  }
  if end > 0 && text[end - 1] == '.' {
    end -= 1
  }
  text[:end].to_owned()
}

///|
fn dock_json_string(text : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for c in text {
    match c {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => out.write_char(c)
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
fn PaneNode::to_json(self : PaneNode) -> String {
  match self.axis {
    None => {
      let panels = self.panels.map(dock_json_string).join(",")
      "{\"tabs\":[\{panels}],\"active\":\{self.active}}"
    }
    Some(axis) => {
      let direction = if axis == Horizontal { "h" } else { "v" }
      let sizes = self.sizes.map(dock_json_number).join(",")
      let children = self.children.map(c => c.to_json()).join(",")
      "{\"split\":\"\{direction}\",\"sizes\":[\{sizes}],\"children\":[\{children}]}"
    }
  }
}

///|
fn DockPane::to_json(self : DockPane) -> String {
  "{\"open\":\{self.open},\"size\":\{dock_json_number(self.size)},\"node\":\{self.root.to_json()}}"
}

///|
/// 整份布局的 JSON：
///
/// ```json
/// {"version":1,"center":NODE,"left":{"open":true,"size":240,"node":NODE},"right":…,"bottom":…}
/// NODE = {"tabs":["a","b"],"active":0} | {"split":"h","sizes":[0.5,0.5],"children":[NODE,…]}
/// ```
///
/// 没有的停靠区不写；同一份布局总是写出同一个字符串。
pub fn DockModel::to_json(self : DockModel) -> String {
  let parts = ["\"version\":1", "\"center\":\{self.center.root.to_json()}"]
  if self.left is Some(p) {
    parts.push("\"left\":\{p.to_json()}")
  }
  if self.right is Some(p) {
    parts.push("\"right\":\{p.to_json()}")
  }
  if self.bottom is Some(p) {
    parts.push("\"bottom\":\{p.to_json()}")
  }
  "{" + parts.join(",") + "}"
}

///|
priv enum DockJson {
  Null
  Bool(Bool)
  Num(Double)
  Str(String)
  Arr(Array[DockJson])
  Obj(Array[(String, DockJson)])
}

///|
priv struct DockJsonParser {
  text : Array[Char]
  mut pos : Int32
}

///|
fn[T] DockJsonParser::fail(
  self : DockJsonParser,
  what : String,
) -> T raise DockLayoutError {
  raise Invalid(
    "布局 JSON 不合法（第 \{self.pos} 个字符）：\{what}",
  )
}

///|
fn DockJsonParser::skip(self : DockJsonParser) -> Unit {
  while self.pos < self.text.length() &&
        (
          self.text[self.pos] == ' ' ||
          self.text[self.pos] == '\n' ||
          self.text[self.pos] == '\r' ||
          self.text[self.pos] == '\t'
        ) {
    self.pos += 1
  }
}

///|
fn DockJsonParser::expect(
  self : DockJsonParser,
  c : Char,
) -> Unit raise DockLayoutError {
  self.skip()
  if self.pos < self.text.length() && self.text[self.pos] == c {
    self.pos += 1
  } else {
    self.fail("需要 \{c}")
  }
}

///|
fn DockJsonParser::literal(
  self : DockJsonParser,
  word : String,
  value : DockJson,
) -> DockJson raise DockLayoutError {
  for c in word {
    if self.pos < self.text.length() && self.text[self.pos] == c {
      self.pos += 1
    } else {
      self.fail("需要 \{word}")
    }
  }
  value
}

///|
fn DockJsonParser::string(
  self : DockJsonParser,
) -> String raise DockLayoutError {
  self.expect('"')
  let out = StringBuilder()
  while true {
    if self.pos >= self.text.length() {
      self.fail("字符串没有结束")
    }
    let c = self.text[self.pos]
    self.pos += 1
    if c == '"' {
      break
    }
    if c == '\\' {
      if self.pos >= self.text.length() {
        self.fail("转义没有结束")
      }
      let e = self.text[self.pos]
      self.pos += 1
      match e {
        'n' => out.write_char('\n')
        'r' => out.write_char('\r')
        't' => out.write_char('\t')
        '"' | '\\' | '/' => out.write_char(e)
        _ => self.fail("不认识的转义 \\\{e}")
      }
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn DockJsonParser::value(
  self : DockJsonParser,
) -> DockJson raise DockLayoutError {
  self.skip()
  if self.pos >= self.text.length() {
    self.fail("意外结束")
  }
  match self.text[self.pos] {
    '{' => {
      self.pos += 1
      let fields = []
      self.skip()
      if self.pos < self.text.length() && self.text[self.pos] == '}' {
        self.pos += 1
        return Obj(fields)
      }
      while true {
        let key = self.string()
        self.expect(':')
        fields.push((key, self.value()))
        self.skip()
        if self.pos < self.text.length() && self.text[self.pos] == ',' {
          self.pos += 1
          continue
        }
        self.expect('}')
        break
      }
      Obj(fields)
    }
    '[' => {
      self.pos += 1
      let items = []
      self.skip()
      if self.pos < self.text.length() && self.text[self.pos] == ']' {
        self.pos += 1
        return Arr(items)
      }
      while true {
        items.push(self.value())
        self.skip()
        if self.pos < self.text.length() && self.text[self.pos] == ',' {
          self.pos += 1
          continue
        }
        self.expect(']')
        break
      }
      Arr(items)
    }
    '"' => Str(self.string())
    't' => self.literal("true", Bool(true))
    'f' => self.literal("false", Bool(false))
    'n' => self.literal("null", Null)
    _ => {
      let start = self.pos
      while self.pos < self.text.length() &&
            (
              self.text[self.pos] == '-' ||
              self.text[self.pos] == '+' ||
              self.text[self.pos] == '.' ||
              self.text[self.pos] == 'e' ||
              self.text[self.pos] == 'E' ||
              (self.text[self.pos] >= '0' && self.text[self.pos] <= '9')
            ) {
        self.pos += 1
      }
      if self.pos == start {
        self.fail("意外的字符 \{self.text[self.pos]}")
      }
      let literal = String::from_array(
        self.text[start:self.pos].iter().collect(),
      )
      let n = @string.parse_double(literal) catch {
        _ => self.fail("数字不合法 \{literal}")
      }
      Num(n)
    }
  }
}

///|
fn DockJson::field(self : DockJson, name : String) -> DockJson? {
  match self {
    Obj(fields) => {
      for pair in fields {
        if pair.0 == name {
          return Some(pair.1)
        }
      }
      None
    }
    _ => None
  }
}

///|
fn PaneNode::from_json(
  counter : DockCounter,
  json : DockJson,
  known : (String) -> Bool,
) -> PaneNode raise DockLayoutError {
  if json.field("tabs") is Some(Arr(items)) {
    let panels = []
    for item in items {
      match item {
        Str(id) => if known(id) && !panels.contains(id) { panels.push(id) }
        _ => raise Invalid("tabs 里只能是字符串")
      }
    }
    let active = match json.field("active") {
      Some(Num(n)) => n.to_int()
      _ => 0
    }
    return dock_new_tabs(counter, panels, active)
  }
  if json.field("split") is Some(Str(direction)) {
    let axis = match direction {
      "h" => Horizontal
      "v" => Vertical
      _ => raise Invalid("split 只能是 h 或 v")
    }
    let children = match json.field("children") {
      Some(Arr(items)) => items.map(i => PaneNode::from_json(counter, i, known))
      _ => raise Invalid("split 节点缺少 children")
    }
    let sizes = match json.field("sizes") {
      Some(Arr(items)) =>
        items.map(i => {
          match i {
            Num(n) => n
            _ => 0.0
          }
        })
      _ => []
    }
    return {
      id: counter.take(),
      axis: Some(axis),
      children,
      sizes: dock_normalize_sizes(sizes, children.length()),
      panels: [],
      active: 0,
    }
  }
  raise Invalid("节点既不是 tabs 也不是 split")
}

///|
/// 从 `to_json` 写出的 JSON 恢复布局。`known` 判断面板编号是不是还存在（没登记的编号
/// 被丢掉，空组随之规整）；JSON 不合法或结构不对时抛 `DockLayoutError`，不改动任何东西。
pub fn DockModel::from_json(
  json : String,
  known~ : (String) -> Bool = _ => true,
) -> DockModel raise DockLayoutError {
  let parser : DockJsonParser = { text: json.iter().collect(), pos: 0, }
  let root = parser.value()
  parser.skip()
  if parser.pos != parser.text.length() {
    parser.fail("末尾有多余的内容")
  }
  let model = DockModel::new()
  match root.field("center") {
    Some(node) =>
      model.center = {
        placement: Center,
        root: dock_normalize_root(
          PaneNode::from_json(model.counter, node, known),
          model.counter,
        ),
        size: 0.0,
        open: true,
      }
    None => raise Invalid("缺少 center")
  }
  for
    placement in [
      DockPlacement::Left,
      DockPlacement::Right,
      DockPlacement::Bottom,
    ] {
    let name = match placement {
      Left => "left"
      Right => "right"
      _ => "bottom"
    }
    if root.field(name) is Some(dock) {
      let node = match dock.field("node") {
        Some(n) => n
        None => raise Invalid("\{name} 缺少 node")
      }
      let size = match dock.field("size") {
        Some(Num(n)) => n
        _ => 240.0
      }
      let open = match dock.field("open") {
        Some(Bool(b)) => b
        _ => true
      }
      model.set_pane({
        placement,
        root: dock_normalize_root(
          PaneNode::from_json(model.counter, node, known),
          model.counter,
        ),
        size,
        open,
      })
    }
  }
  model
}
