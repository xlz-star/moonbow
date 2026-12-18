// 检查树：元素在预绘制阶段登记自己的位置、文字和交互信息，测试按它查找元素、
// 断言界面和计算点击位置（与 Flutter 的元素树、GPUI 的 `debug_bounds` 相同的
// 用途）。默认关闭，关闭时预绘制只多一次布尔判断。
//
// 记录和命中区域一样随缓存视图录制、重放，推迟绘制的元素挂在原位置下面。

///|
/// 检查树节点的种类。
#derive(Eq, Debug)
pub(all) enum InspectKind {
  /// 窗口：检查树的根
  Root
  Div
  /// 文字（`text`、字符串子元素、`StyledText`）
  Text
  /// 文字输入框
  Input
  Image
  Svg
}

///|
/// 一条检查记录，预绘制时登记。
priv struct InspectRecord {
  /// 父记录在本帧记录里的下标，-1 表示挂在根下
  parent : Int32
  kind : InspectKind
  id : String?
  path : String
  bounds : @scene.Bounds
  visible : @scene.Bounds?
  text : String?
  view : Int32
  color : @scene.Rgba?
  mut background : @scene.Rgba?
  mut focus : Int32?
  mut hitbox : Int32?
  mut clickable : Bool
  mut scrollable : Bool
}

///|
let no_inspect_records : Array[InspectRecord] = []

///|
/// 检查树的一个节点。坐标都是窗口坐标（逻辑像素），已经套用祖先的变换。
pub struct InspectNode {
  kind : InspectKind
  /// `Div::id` 等给的编号
  id : String?
  /// 从根到它的元素编号路径（`Window::global_element_id`）
  path : String
  bounds : @scene.Bounds
  /// 裁剪后实际可见的部分；完全被裁掉时是 `None`
  visible : @scene.Bounds?
  /// 文字元素的内容；输入框是显示出来的文字（密码框是掩码）
  text : String?
  /// 所在视图的实体编号（`Entity::id`），不在任何视图里时是 -1
  view : Int32
  /// 文字颜色（文字和输入框）
  color : @scene.Rgba?
  /// 纯色背景（`Div::bg` 设的），没有或是渐变时为 `None`
  background : @scene.Rgba?
  /// 焦点句柄编号
  focus : Int32?
  /// 上一帧拥有焦点
  focused : Bool
  /// 登记的命中区域
  hitbox : HitboxId?
  /// 挂了点击、按下、松开或拖动处理，或者是输入框、可点击的文字
  clickable : Bool
  /// 可以滚动
  scrollable : Bool
  children : Array[InspectNode]
}

///|
/// 开始或停止登记检查记录。开始时整个窗口下一帧重画（缓存视图里的记录也要
/// 录下来），之后 `Window::inspect` 返回最近一帧的检查树。
pub fn Window::set_inspect(self : Window, enabled : Bool) -> Unit {
  if self.inspecting != enabled {
    self.inspecting = enabled
    self.inspect_records.clear()
    self.refresh()
  }
}

///|
/// 是否在登记检查记录。
pub fn Window::is_inspecting(self : Window) -> Bool {
  self.inspecting
}

///|
/// 最近一帧的检查树，根节点是整个窗口。没有开启 `Window::set_inspect` 时根下
/// 没有子节点。
pub fn Window::inspect(self : Window) -> InspectNode {
  let (width, height, _) = self.last_frame
  let window_bounds = @scene.Bounds::new(0.0, 0.0, width, height)
  let root : InspectNode = {
    kind: Root,
    id: None,
    path: "",
    bounds: window_bounds,
    visible: Some(window_bounds),
    text: None,
    view: -1,
    color: None,
    background: None,
    focus: None,
    focused: false,
    hitbox: None,
    clickable: false,
    scrollable: false,
    children: [],
  }
  let nodes : Array[InspectNode] = Array(capacity=self.inspect_records.length())
  for record in self.inspect_records {
    let node : InspectNode = {
      kind: record.kind,
      id: record.id,
      path: record.path,
      bounds: record.bounds,
      visible: record.visible,
      text: record.text,
      view: record.view,
      color: record.color,
      background: record.background,
      focus: record.focus,
      focused: record.focus is Some(id) && self.focused == Some(id),
      hitbox: match record.hitbox {
        Some(id) => Some(HitboxId(id))
        None => None
      },
      clickable: record.clickable,
      scrollable: record.scrollable,
      children: [],
    }
    nodes.push(node)
    if record.parent >= 0 {
      nodes[record.parent].children.push(node)
    } else {
      root.children.push(node)
    }
  }
  root
}

///|
/// 窗口坐标 `position` 处的命中区域，最上层在前；遇到挡住下层的区域为止（与
/// 鼠标事件的命中测试相同，基于最近一帧）。
pub fn Window::hitboxes_at(self : Window, position : Point) -> Array[HitboxId] {
  self.hit_test(Some(position)).map(id => HitboxId(id))
}

///|
/// 局部坐标的范围换成窗口坐标：有变换时取四个角的外接矩形。
fn Window::to_window_bounds(
  self : Window,
  bounds : @scene.Bounds,
) -> @scene.Bounds {
  if self.transform.is_identity() {
    return bounds
  }
  let corners = [
    self.transform.apply(bounds.x, bounds.y),
    self.transform.apply(bounds.x + bounds.width, bounds.y),
    self.transform.apply(bounds.x, bounds.y + bounds.height),
    self.transform.apply(bounds.x + bounds.width, bounds.y + bounds.height),
  ]
  let (x0, y0) = corners[0]
  let mut left = x0
  let mut top = y0
  let mut right = x0
  let mut bottom = y0
  for corner in corners {
    let (x, y) = corner
    left = left.min(x)
    top = top.min(y)
    right = right.max(x)
    bottom = bottom.max(y)
  }
  @scene.Bounds::new(left, top, right - left, bottom - top)
}

///|
/// 登记一条检查记录，返回它的下标。`enter` 为真时之后登记的记录挂在它下面，
/// 直到 `inspect_exit`。
fn Window::inspect_record(
  self : Window,
  kind : InspectKind,
  bounds : @scene.Bounds,
  id? : String,
  text? : String,
  color? : @scene.Rgba,
  focus? : Int32,
  hitbox? : HitboxId,
  clickable~ : Bool = false,
  enter~ : Bool = false,
) -> Int32 {
  let base = self.global_element_id()
  let path = match id {
    Some(id) => if base.is_empty() { id } else { base + "/" + id }
    None => base
  }
  let clipped = bounds.intersect(self.content_mask().bounds)
  let visible : @scene.Bounds? = if clipped.is_empty() {
    None
  } else {
    let shown = self.to_window_bounds(clipped)
    let shown = if self.transform.is_identity() {
      shown
    } else {
      shown.intersect(self.clip.bounds)
    }
    if shown.is_empty() {
      None
    } else {
      Some(shown)
    }
  }
  let index = self.inspect_records.length()
  self.inspect_records.push({
    parent: self.inspect_parent,
    kind,
    id,
    path,
    bounds: self.to_window_bounds(bounds),
    visible,
    text,
    view: self.painting_view,
    color,
    background: None,
    focus,
    hitbox: match hitbox {
      Some(HitboxId(id)) => Some(id)
      None => None
    },
    clickable,
    scrollable: false,
  })
  if enter {
    self.inspect_parent = index
  }
  index
}

///|
/// 结束 `inspect_record(enter=true)` 登记的记录：之后的记录挂回它的父记录下。
fn Window::inspect_exit(self : Window, index : Int32) -> Unit {
  self.inspect_parent = self.inspect_records[index].parent
}

///|
/// 录下缓存视图一个阶段里登记的检查记录：父记录在阶段开始之前的改成 -1，
/// 重放时挂到当时正在预绘制的记录下面。
fn Window::record_inspect(self : Window, mark : Int32) -> Array[InspectRecord] {
  let records = self.inspect_records
  if mark >= records.length() {
    return no_inspect_records
  }
  let result = Array(capacity=records.length() - mark)
  for i in mark..<records.length() {
    let record = records[i]
    result.push({
      ..record,
      parent: if record.parent < mark {
        -1
      } else {
        record.parent - mark
      },
    })
  }
  result
}

///|
/// 重放缓存视图录下的检查记录。
fn Window::replay_inspect(
  self : Window,
  records : Array[InspectRecord],
) -> Unit {
  let anchor = self.inspect_parent
  let base = self.inspect_records.length()
  for record in records {
    self.inspect_records.push({
      ..record,
      parent: if record.parent < 0 {
        anchor
      } else {
        base + record.parent
      },
    })
  }
}
