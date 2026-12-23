// 无障碍树：窗口的公共接口。
//
// 框架每帧在预绘制阶段为有语义的元素登记节点，帧末整理成一棵 AccessKit 的树，
// 和上一帧比较后只把变化的节点交给宿主（`TreeUpdate`）。宿主是平台层：
// NSAccessibility、UIAccessibility、Android 的 `AccessibilityNodeProvider`、
// 鸿蒙的无障碍节点、Windows 的 UIA、Linux 的 AT-SPI，它们把节点翻译成平台的
// 对象，再把读屏发来的动作（`ActionRequest`）交回 `Window::perform_accessibility`。
//
// ## 零开销
//
// 只有订阅了（`Window::observe_accessibility`）或者占着需求
// （`Window::retain_accessibility`）才生成。宿主在读屏激活时订阅、关闭时取消；
// 没人订阅时，元素的预绘制里只多一次布尔判断，不分配、不登记，窗口里也不留
// 任何语义数据（`Window::accessibility_stats` 的计数不动）。
//
// ## 线程和时序
//
// - 整个接口只能在 UI 线程（跑 `App` 事件循环的线程）调用，和 `Window` 的其它
//   方法一样；MoonBit 的引用计数不是原子的，节点对象也不能交给别的线程。平台
//   的无障碍回调不在 UI 线程时（UIA、AT-SPI），宿主在订阅回调里把更新拷成自己的
//   数据（或 `TreeUpdate::to_json`），再把动作请求排回 UI 线程调用。
// - 订阅的回调在 `Window::draw`（`render_root`）末尾同步调用，位于 `App::update`
//   里：回调里不要再画帧；`announce` 的公告在调用时立刻回调。
// - 第一次订阅后窗口整体重绘一帧，那一帧发出完整的树（`TreeUpdate::tree` 有值）；
//   之后每帧只发变化的节点，没有变化（节点、焦点都没变）的帧不回调。订阅时
//   窗口已经有树，立刻补发一份完整的树给新的订阅者。
// - `TreeUpdate::focus` 是获得焦点的元素的节点，没有时是根节点。
// - 节点的边界是窗口逻辑坐标（左上角为原点，含元素自己和祖先的变换），宿主按
//   窗口缩放换成设备像素、再换成屏幕坐标。
//
// 角色对照、组件接入方法见 `docs/accessibility.md`。

///|
/// 读屏公告的急迫程度。
#derive(Eq, Debug)
pub(all) enum Politeness {
  /// 等当前朗读完再读
  Polite
  /// 立刻打断
  Assertive
}

///|
/// 交给宿主的无障碍事件。
pub(all) enum AccessibilityEvent {
  /// 语义树的更新：第一次是完整的树，之后只含变化的节点
  Tree(TreeUpdate)
  /// 读屏公告，见 `Window::announce`
  Announcement(String, Politeness)
}

///|
/// 语义层的累计计数。没人订阅时全部保持为 0，测试用它证明“不订阅不生成”。
#derive(Eq, Debug)
pub(all) struct AccessibilityStats {
  /// 生成过语义树的帧数
  frames : Int32
  /// 预绘制时登记的元素数（缓存视图重放的不算）
  recorded : Int32
  /// 构建过的 AccessKit 节点数（没变化的节点沿用上一帧的，不重建）
  nodes_built : Int32
  /// 发出的树更新数
  updates : Int32
}

///|
priv struct A11yStats {
  mut frames : Int32
  mut recorded : Int32
  mut nodes_built : Int32
  mut updates : Int32
}

///|
/// 登记的遮挡区域：`occlude()` 的命中区域。下层完整落在它里面的节点读屏够不着。
priv struct A11yOccluder {
  rect : Rect
  /// 登记时已有的条目数：下标小于它的条目在它下面
  seq : Int32
  /// 登记时最内层还没结束的条目（它和它的祖先不算被遮挡），没有时 -1
  top : Int32
}

///|
/// 缓存视图重画时录下的语义：条目的父节点相对这一段，段外的是 -1。
priv struct A11ySlice {
  entries : Array[A11yEntry]
  occluders : Array[A11yOccluder]
}

///|
/// 已经发给宿主的节点。
priv struct A11yPublished {
  data : A11yNodeData
  node : Node
  /// 最近一次出现在哪一帧（`A11yState::generation`），不是本帧的就是已经消失的节点
  mut generation : Int32
}

///|
/// 窗口里的语义状态。
priv struct A11yState {
  observers : Array[(Int32, (AccessibilityEvent) -> Unit)]
  /// 不订阅、只按需查询的占用数，见 `Window::retain_accessibility`
  mut holds : Int32
  /// 有人要语义：订阅者或占用者。下一帧开始时据此决定生成与否
  mut requested : Bool
  mut announce_live : Bool
  mut title : String
  stats : A11yStats
  // ---- 本帧 ----
  /// 帧末整理时整个交给 `A11yTree`，下一帧开始时换一个新的
  mut entries : Array[A11yEntry]
  mut occluders : Array[A11yOccluder]
  /// 还没结束的条目的下标
  stack : Array[Int32]
  /// 在 `a11y_exclude` 的子树里的层数，大于 0 时不登记
  mut excluded : Int32
  /// 没有进树的裁剪容器（只有 `overflow_hidden`、没有语义的 `Div`）留下的可见范围，窗口坐标。
  /// 宿主按树上祖先的裁剪标记收缩边界，这些容器不在树上，由框架自己收缩
  mut clip : Rect?
  /// 编号路径上各种元素已出现的次数，给没有 `id` 的元素排序号
  counts : @hashmap.HashMap[String, Int32]
  /// 本帧已占用的节点编号，值是它的键
  claimed : @hashmap.HashMap[UInt64, String]
  // ---- 已发布 ----
  /// 已经发出过完整的树
  mut sent : Bool
  published : @hashmap.HashMap[UInt64, A11yPublished]
  mut generation : Int32
  mut published_focus : NodeId
  /// 最近一帧整理出来的树：按编号查节点、执行动作用
  mut last : A11yTree?
  /// 还没被取走的公告（只在有人要语义时记）
  announcements : Array[(String, Politeness)]
}

///|
fn A11yState::new() -> A11yState {
  {
    observers: [],
    holds: 0,
    requested: false,
    announce_live: false,
    title: "",
    stats: { frames: 0, recorded: 0, nodes_built: 0, updates: 0, },
    entries: [],
    occluders: [],
    stack: [],
    excluded: 0,
    clip: None,
    counts: @hashmap.HashMap([]),
    claimed: @hashmap.HashMap([]),
    sent: false,
    published: @hashmap.HashMap([]),
    generation: 0,
    published_focus: NodeId::root(),
    last: None,
    announcements: [],
  }
}

// ---- 订阅 ----

///|
/// 订阅无障碍事件（读屏激活时宿主调用）。第一个订阅者（或占用者）出现时窗口
/// 整体重绘一帧并开始生成语义树；订阅时已经有树的话，立刻补发一份完整的树。
/// 取消订阅（`Subscription::unsubscribe`）后没有订阅者、占用者了，语义数据全部
/// 释放，之后的帧不再生成。
pub fn Window::observe_accessibility(
  self : Window,
  observer : (AccessibilityEvent) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  self.a11y.observers.push((key, observer))
  self.a11y_update_demand()
  if self.a11y.sent {
    observer(Tree(self.accessibility_tree()))
  }
  {
    cancel: Some(() => {
      self.a11y.observers.retain(entry => entry.0 != key)
      self.a11y_update_demand()
    }),
  }
}

///|
/// 不要回调、只想随时查询（`accessibility_node`、`accessibility_tree`）时占住
/// 语义生成：测试、按需拉取的宿主用。占用期间每帧生成语义树，不发事件。
pub fn Window::retain_accessibility(self : Window) -> Subscription {
  self.a11y.holds += 1
  self.a11y_update_demand()
  let released = Ref(false)
  {
    cancel: Some(() => {
      if !released.val {
        released.val = true
        self.a11y.holds -= 1
        self.a11y_update_demand()
      }
    }),
  }
}

///|
fn Window::a11y_update_demand(self : Window) -> Unit {
  let st = self.a11y
  let want = !st.observers.is_empty() || st.holds > 0
  guard want != st.requested else { return }
  st.requested = want
  if want {
    // 缓存视图里没有语义，整窗重画一帧才有完整的树
    self.refresh()
  } else {
    st.sent = false
    st.published.clear()
    st.generation = 0
    st.last = None
    st.announcements.clear()
    st.entries.clear()
    st.occluders.clear()
    st.stack.clear()
    st.counts.clear()
    st.claimed.clear()
    self.a11y_on = false
  }
}

///|
/// 有人要语义（订阅者或占用者）。
pub fn Window::accessibility_active(self : Window) -> Bool {
  self.a11y.requested
}

///|
/// 本帧正在生成语义：元素在 `render` 里用它守住 `a11y_` 开头的声明，没有读屏时
/// 一次分配也没有。语义只在帧内、有人要的时候生成，所以只能在 `render`、布局和
/// 预绘制期间用；帧外恒为 `false`。
///
/// ```
/// let button = div().id("save").on_click(...).child("保存")
/// if window.accessibility_recording() {
///   button.a11y_description("保存当前文档") |> ignore
/// }
/// ```
pub fn Window::accessibility_recording(self : Window) -> Bool {
  self.a11y_on
}

///|
/// 不能原生支持实时区域的宿主（iOS）设为 `true`：实时区域（`Div::a11y_live`）的
/// 内容变化时，框架额外发一条 `Announcement`。默认关闭，宿主能自己处理节点上的
/// `live` 属性时不要打开，否则会读两遍。
pub fn Window::set_announce_live_regions(self : Window, enabled : Bool) -> Unit {
  self.a11y.announce_live = enabled
}

///|
/// 语义层的累计计数。
pub fn Window::accessibility_stats(self : Window) -> AccessibilityStats {
  let s = self.a11y.stats
  {
    frames: s.frames,
    recorded: s.recorded,
    nodes_built: s.nodes_built,
    updates: s.updates,
  }
}

// ---- 公告 ----

///|
/// 让读屏朗读一句话（保存成功、新消息、错误提示），不改变界面。没人要语义时
/// 什么也不做。
pub fn Window::announce(
  self : Window,
  text : String,
  politeness~ : Politeness = Polite,
) -> Unit {
  guard self.a11y.requested && !text.is_empty() else { return }
  self.a11y_deliver_announcement(text, politeness)
}

///|
fn Window::a11y_deliver_announcement(
  self : Window,
  text : String,
  politeness : Politeness,
) -> Unit {
  let st = self.a11y
  if st.announcements.length() >= 64 {
    st.announcements.remove(0) |> ignore
  }
  st.announcements.push((text, politeness))
  for entry in st.observers.copy() {
    (entry.1)(Announcement(text, politeness))
  }
}

///|
/// 取走还没取走的公告（按发出的顺序）。回调订阅之外的占用者用它读公告。
pub fn Window::take_accessibility_announcements(
  self : Window,
) -> Array[(String, Politeness)] {
  let taken = self.a11y.announcements.copy()
  self.a11y.announcements.clear()
  taken
}

// ---- 查询 ----

///|
/// 根节点（窗口）的编号，恒定。
pub fn Window::accessibility_root(_self : Window) -> NodeId {
  NodeId::root()
}

///|
/// 最近一帧里获得焦点的节点，没有时是根节点。
pub fn Window::accessibility_focus(self : Window) -> NodeId {
  self.a11y.published_focus
}

///|
/// 按编号取最近一帧发出的节点。节点是只读的：不要修改它。
pub fn Window::accessibility_node(self : Window, id : NodeId) -> Node? {
  self.a11y.published.get(id.to_u64()).map(p => p.node)
}

///|
/// 最近一帧的完整树：按前序（父在子前、兄弟按绘制顺序）排列的节点。没有树时
/// （没人要语义，或者还没画过帧）是空的。
pub fn Window::accessibility_nodes(self : Window) -> Array[(NodeId, Node)] {
  let nodes : Array[(NodeId, Node)] = []
  guard self.a11y.sent else { return nodes }
  fn walk(id : NodeId) -> Unit {
    guard self.a11y.published.get(id.to_u64()) is Some(p) else { return }
    nodes.push((id, p.node))
    for child in p.node.children() {
      walk(child)
    }
  }

  walk(NodeId::root())
  nodes
}

///|
/// 最近一帧的完整树，格式和第一次订阅时收到的相同：新订阅的宿主、按需拉取的
/// 宿主用。
pub fn Window::accessibility_tree(self : Window) -> TreeUpdate {
  let update = TreeUpdate(@accesskit.TreeId::root(), self.a11y.published_focus)
  update.set_tree({
    root: NodeId::root(),
    toolkit_name: Some("Moonbow"),
    toolkit_version: None,
  })
  for entry in self.accessibility_nodes() {
    update.push_node(entry.0, entry.1)
  }
  update
}

///|
/// 节点读屏够得着：它和它的祖先都不是隐藏的（显式隐藏、被模态层或不透明的上层
/// 盖住）。不存在的节点返回 `false`。
pub fn Window::accessibility_is_reachable(self : Window, id : NodeId) -> Bool {
  guard self.a11y.last is Some(tree) else { return false }
  guard tree.lookup(id) is Some(i) else {
    return id == NodeId::root() && self.a11y.sent
  }
  !tree.hidden[i] && !tree.absorbed[i]
}

///|
/// 节点支持的动作，按动作编号排列。
pub fn node_actions(node : Node) -> Array[AccessAction] {
  @accesskit.action_mask_to_action_vec(node.actions_mask())
}

///|
/// 记下窗口标题，作为根节点的名字。`Window::set_title` 调用。
fn Window::a11y_set_title(self : Window, title : String) -> Unit {
  self.a11y.title = title
}
