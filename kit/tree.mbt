// 树，移植自 gpui-kit 的 `base/tree.rs`、`tree.rs`（Apache-2.0）：层级节点，点文件夹展开、
// 折叠，键盘上下左右移动，可以多选，只构建看得见的行（虚拟列表，上万个节点也不卡）。
// 数据是 `TreeItem`（编号、标签、子节点），状态是 `TreeState`（拍平的可见行、选中、滚动位置），
// `Tree` 是把状态画出来的元素；和 `List` 一样，状态放在实体里，由调用方保存。
//
// 键盘（焦点在树上，按键由 `setup` 登记）：
//
// - 上下方向键移动选中（跳过禁用的节点，到头绕回；没有选中时下键从第一个、上键从最后一个开始），
//   Home、End 到第一个、最后一个；
// - 终点边的方向键展开选中的文件夹（从左往右是右键，从右往左是左键），另一个方向键折叠；
// - 回车切换选中文件夹的展开状态，并发出 `Confirmed`；
// - 多选时 Shift 加上下方向键把选中范围从锚点扩到新位置（到头不绕回），Cmd（Windows、
//   Linux 是 Ctrl）加 A 全选（连折叠起来的子节点一起选，禁用的除外）。
//
// 鼠标：点击（按下后在同一行松开）选中并展开、折叠文件夹；多选时 Cmd 或 Ctrl 加点击增减一项
// 而不展开，Shift 加点击选中从锚点到这一项的范围；点禁用的节点什么也不做。
//
// 懒加载：`TreeItem::folder(true)` 让一个还没有子节点的节点也是文件夹。用户展开它时发出
// `Expanded(编号)`，应用在这里去取子节点：先 `TreeState::set_loading(编号, true)`（箭头位置
// 变成转圈），取到后 `TreeState::set_children(编号, 子节点)`。
//
// 与 gpui-kit 的不同：
//
// - 选中按节点编号保存，不是按行号：折叠、展开、重新加载子节点后选中仍然跟着节点；
// - 单选的树也发 `SelectionChanged`；选中事件和展开事件合在 `TreeEvent` 一个事件里；
// - 多选时 Cmd/Ctrl+A 只选已经加载过的节点（gpui-kit 连以后加进来的也算）；
// - 多一个 `Confirmed` 事件（回车）、`TreeItem::icon`、`TreeState::set_children`、
//   `TreeState::set_loading`（gpui-kit 的懒加载要应用自己换整棵树）；
// - 没有右键菜单、没有读屏树；右键点击什么也不做。

///|
/// 树里的一个节点，是引用类型：同一个节点放进树、再从树里取出来是同一份，展开状态等一起变。
pub struct TreeItem {
  /// 区分节点的编号，在整棵树里要唯一
  id : String
  label : String
  /// 子节点
  children : Array[TreeItem]
  priv mut expanded : Bool
  priv mut disabled : Bool
  priv mut folder : Bool
  priv mut loading : Bool
  priv mut icon : @icons.IconName?
}

///|
pub fn TreeItem::new(id : String, label : String) -> TreeItem {
  {
    id,
    label,
    children: [],
    expanded: false,
    disabled: false,
    folder: false,
    loading: false,
    icon: None,
  }
}

///|
pub fn TreeItem::child(self : TreeItem, child : TreeItem) -> TreeItem {
  self.children.push(child)
  self
}

///|
pub fn TreeItem::children(
  self : TreeItem,
  children : Array[TreeItem],
) -> TreeItem {
  self.children.append(children)
  self
}

///|
/// 是否展开（子节点是否可见），默认折叠。
pub fn TreeItem::expanded(self : TreeItem, expanded : Bool) -> TreeItem {
  self.expanded = expanded
  self
}

///|
/// 禁用：不能点、不能选、键盘跳过，也不能展开、折叠。
pub fn TreeItem::disabled(self : TreeItem, disabled : Bool) -> TreeItem {
  self.disabled = disabled
  self
}

///|
/// 声明成文件夹，即使还没有子节点（空目录，或者展开时才加载子节点）。传 `false` 只是
/// 去掉声明，有子节点的节点照样是文件夹。
pub fn TreeItem::folder(self : TreeItem, folder : Bool) -> TreeItem {
  self.folder = folder
  self
}

///|
/// 默认行里的图标，代替文件夹、文件的图标。
pub fn TreeItem::icon(self : TreeItem, icon : @icons.IconName) -> TreeItem {
  self.icon = Some(icon)
  self
}

///|
pub fn TreeItem::is_folder(self : TreeItem) -> Bool {
  self.folder || !self.children.is_empty()
}

///|
pub fn TreeItem::is_expanded(self : TreeItem) -> Bool {
  self.expanded
}

///|
pub fn TreeItem::is_disabled(self : TreeItem) -> Bool {
  self.disabled
}

///|
/// 子节点正在加载（见 `TreeState::set_loading`）。
pub fn TreeItem::is_loading(self : TreeItem) -> Bool {
  self.loading
}

///|
/// `target_id` 节点的祖先，从最近的父节点到根；不在这棵子树里时为 `None`，是自己时为空数组。
pub fn TreeItem::ancestors(
  self : TreeItem,
  target_id : String,
) -> Array[TreeItem]? {
  if self.id == target_id {
    return Some([])
  }
  for child in self.children {
    if child.ancestors(target_id) is Some(path) {
      path.push(self)
      return Some(path)
    }
  }
  None
}

///|
/// 拍平后的一行：节点和它的深度（根是 0）。
pub struct TreeEntry {
  item : TreeItem
  depth : Int32
}

///|
pub fn TreeEntry::is_root(self : TreeEntry) -> Bool {
  self.depth == 0
}

///|
pub fn TreeEntry::is_folder(self : TreeEntry) -> Bool {
  self.item.is_folder()
}

///|
pub fn TreeEntry::is_expanded(self : TreeEntry) -> Bool {
  self.item.is_expanded()
}

///|
pub fn TreeEntry::is_disabled(self : TreeEntry) -> Bool {
  self.item.is_disabled()
}

///|
/// 树发出的事件。
#derive(Eq, Debug)
pub(all) enum TreeEvent {
  /// 用户（点击、键盘）展开了这个节点，参数是节点编号；`reveal_item`、`set_selected_item`
  /// 为了露出目标而展开祖先时也发。`set_items` 不发。懒加载的节点在这里去取子节点
  Expanded(String)
  /// 用户折叠了这个节点
  Collapsed(String)
  /// 选中的节点变了
  SelectionChanged
  /// 在选中的节点上按了回车
  Confirmed(String)
}

///|
/// 渲染一行时交给自定义行的交互状态。
pub struct TreeEntryState {
  selected : Bool
  /// 前一行也选中了（只在多选的树里、选中的行上才可能为真）
  previous_selected : Bool
  /// 后一行也选中了（同上）
  next_selected : Bool
  /// 键盘光标（选中范围的活动端）所在的行
  lead : Bool
}

///|
/// 树的按键：Shift 加上下方向键扩选，Cmd/Ctrl 加 A 全选。
let tree_extend_up : @ui.Action = @ui.action("kit::TreeExtendUp")

///|
let tree_extend_down : @ui.Action = @ui.action("kit::TreeExtendDown")

///|
let tree_select_all : @ui.Action = @ui.action("kit::TreeSelectAll")

///|
/// 树的按键，焦点在树上时生效。
pub fn tree_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("up", select_up, context="KitTree"),
    @ui.KeyBinding::new("down", select_down, context="KitTree"),
    @ui.KeyBinding::new("left", select_left, context="KitTree"),
    @ui.KeyBinding::new("right", select_right, context="KitTree"),
    @ui.KeyBinding::new("home", select_first, context="KitTree"),
    @ui.KeyBinding::new("end", select_last, context="KitTree"),
    @ui.KeyBinding::new("enter", confirm, context="KitTree"),
    @ui.KeyBinding::new("shift-up", tree_extend_up, context="KitTree"),
    @ui.KeyBinding::new("shift-down", tree_extend_down, context="KitTree"),
    @ui.KeyBinding::new(
      if @host.command_is_platform() {
        "cmd-a"
      } else {
        "ctrl-a"
      },
      tree_select_all,
      context="KitTree",
    ),
  ]
}

///|
/// 树的状态：根节点、拍平的可见行、选中、滚动位置。用 `cx.new_entity(cx => TreeState::new(cx))`
/// 在实体里创建，用 `Tree::new` 画出来。
pub struct TreeState {
  priv focus : @ui.FocusHandle
  priv roots : Array[TreeItem]
  priv entries : Array[TreeEntry]
  priv index : Map[String, Int32]
  priv scroll : @ui.ScrollHandle
  priv row_height : Float
  /// 一行文字随文字倍数多占的高度，见 `TreeState::update_text_growth`
  priv mut text_growth : Float
  priv multiple : Bool
  /// 选中的节点编号（含折叠起来看不见的）
  priv selected : Map[String, Bool]
  /// 键盘光标：选中范围的活动端
  priv mut lead : String?
  /// Shift 扩选范围的固定端
  priv mut anchor : String?
  priv events : @ui.EventEmitter[TreeEvent]
  // ---- 下面几项由 `Tree` 每帧设置 ----
  priv mut id : String
  priv mut render_item : ((
    Int32,
    TreeEntry,
    TreeEntryState,
    @ui.Window,
    @ui.App,
  ) -> @ui.AnyElement)?
  priv mut bounce : Bool?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv mut a11y_label : String?
}

///|
/// 新建树的状态。`multiple` 允许多选；`row_height` 是标准字号下每一行的高度（虚拟列表
/// 要求等高），文字放大时每行再加上文字多占的高度。
pub fn TreeState::new(
  cx : @ui.Context[TreeState],
  multiple~ : Bool = false,
  row_height~ : Float = 28.0,
) -> TreeState {
  {
    focus: cx.focus_handle(),
    roots: [],
    entries: [],
    index: {},
    scroll: @ui.ScrollHandle::new(),
    row_height,
    text_growth: 0.0,
    multiple,
    selected: {},
    lead: None,
    anchor: None,
    events: @ui.EventEmitter::new(),
    id: "tree",
    render_item: None,
    bounce: None,
    refine: None,
    a11y_label: None,
  }
}

///|
pub fn TreeState::events(self : TreeState) -> @ui.EventEmitter[TreeEvent] {
  self.events
}

///|
/// 键盘焦点句柄。
pub fn TreeState::focus_handle(self : TreeState) -> @ui.FocusHandle {
  self.focus
}

///|
/// 把焦点交给树。
pub fn TreeState::focus(self : TreeState, window : @ui.Window) -> Unit {
  self.focus.focus(window)
}

///|
/// 是不是多选的树。
pub fn TreeState::is_multiple(self : TreeState) -> Bool {
  self.multiple
}

///|
/// 现在可见的行（从上到下）。
pub fn TreeState::entries(self : TreeState) -> Array[TreeEntry] {
  self.entries
}

///|
pub fn TreeState::entry(self : TreeState, ix : Int32) -> TreeEntry? {
  if ix >= 0 && ix < self.entries.length() {
    Some(self.entries[ix])
  } else {
    None
  }
}

///|
/// 节点现在在第几行；折叠起来看不见时为 `None`。
pub fn TreeState::index_of(self : TreeState, id : String) -> Int32? {
  self.index.get(id)
}

///|
fn TreeState::rebuild(self : TreeState) -> Unit {
  self.entries.clear()
  self.index.clear()
  for root in self.roots {
    self.add_entry(root, 0)
  }
}

///|
fn TreeState::add_entry(
  self : TreeState,
  item : TreeItem,
  depth : Int32,
) -> Unit {
  self.index[item.id] = self.entries.length()
  self.entries.push({ item, depth, })
  if item.expanded {
    for child in item.children {
      self.add_entry(child, depth + 1)
    }
  }
}

///|
/// 换整棵树。选中、键盘光标清掉；不发展开事件。
pub fn TreeState::set_items(
  self : TreeState,
  items : Array[TreeItem],
  cx : @ui.Context[TreeState],
) -> Unit {
  let had_selection = !self.selected.is_empty()
  self.roots.clear()
  self.roots.append(items)
  self.selected.clear()
  self.lead = None
  self.anchor = None
  self.rebuild()
  if had_selection {
    cx.emit(self.events, SelectionChanged)
  }
  cx.notify()
}

///|
fn tree_find(items : Array[TreeItem], id : String) -> TreeItem? {
  for item in items {
    if item.id == id {
      return Some(item)
    }
    if tree_find(item.children, id) is Some(found) {
      return Some(found)
    }
  }
  None
}

///|
/// 在根节点里找 `id` 的祖先（最近的在前）。
fn TreeState::ancestors_of(self : TreeState, id : String) -> Array[TreeItem]? {
  for root in self.roots {
    if root.ancestors(id) is Some(path) {
      return Some(path)
    }
  }
  None
}

///|
/// 给 `id` 节点换子节点（懒加载取到数据后调用），同时结束它的加载状态。节点已经展开时
/// 新的子节点立刻可见。找不到节点时什么也不做。
pub fn TreeState::set_children(
  self : TreeState,
  id : String,
  children : Array[TreeItem],
  cx : @ui.Context[TreeState],
) -> Unit {
  guard tree_find(self.roots, id) is Some(item) else { return }
  item.children.clear()
  item.children.append(children)
  item.loading = false
  // 被换掉的子节点不能再留在选中里
  self.prune_selection()
  self.rebuild()
  cx.notify()
}

///|
/// 标记 `id` 节点的子节点正在加载：它的箭头换成转圈。
pub fn TreeState::set_loading(
  self : TreeState,
  id : String,
  loading : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard tree_find(self.roots, id) is Some(item) else { return }
  if item.loading != loading {
    item.loading = loading
    cx.notify()
  }
}

///|
/// 去掉已经不在树里的节点的选中。
fn TreeState::prune_selection(self : TreeState) -> Unit {
  let stale : Array[String] = []
  for id, _ in self.selected {
    if tree_find(self.roots, id) is None {
      stale.push(id)
    }
  }
  for id in stale {
    self.selected.remove(id)
  }
  if self.lead is Some(id) && tree_find(self.roots, id) is None {
    self.lead = None
  }
  if self.anchor is Some(id) && tree_find(self.roots, id) is None {
    self.anchor = None
  }
}

///|
fn TreeState::is_row_selected(self : TreeState, ix : Int32) -> Bool {
  let entry = self.entries[ix]
  !entry.item.disabled && self.selected.contains(entry.item.id)
}

///|
fn TreeState::lead_index(self : TreeState) -> Int32? {
  match self.lead {
    Some(id) => self.index.get(id)
    None => None
  }
}

///|
/// 选中的行（单选时是那一个，多选时是键盘光标所在的那个，光标没选中时为 `None`）。
pub fn TreeState::selected_index(self : TreeState) -> Int32? {
  match self.lead_index() {
    Some(ix) if self.is_row_selected(ix) => Some(ix)
    _ => None
  }
}

///|
/// 所有选中的可见行，按显示顺序。折叠起来的子节点保持选中，展开后又出现；禁用的节点从不算选中。
pub fn TreeState::selected_indices(self : TreeState) -> Array[Int32] {
  let result = []
  for ix in 0..<self.entries.length() {
    if self.is_row_selected(ix) {
      result.push(ix)
    }
  }
  result
}

///|
/// 所有选中的节点编号（含折叠起来看不见的），没有特定顺序。
pub fn TreeState::selected_ids(self : TreeState) -> Array[String] {
  let result = []
  for id, _ in self.selected {
    result.push(id)
  }
  result
}

///|
pub fn TreeState::selected_item(self : TreeState) -> TreeItem? {
  match self.selected_index() {
    Some(ix) => Some(self.entries[ix].item)
    None => None
  }
}

///|
/// 用 `ids` 换掉选中，返回有没有变化。
fn TreeState::replace_selection(self : TreeState, ids : Array[String]) -> Bool {
  let next : Map[String, Bool] = Map([])
  for id in ids {
    next[id] = true
  }
  let mut changed = next.length() != self.selected.length()
  if !changed {
    for id, _ in next {
      if !self.selected.contains(id) {
        changed = true
        break
      }
    }
  }
  if changed {
    self.selected.clear()
    for id, _ in next {
      self.selected[id] = true
    }
  }
  changed
}

///|
fn TreeState::finish_selection(
  self : TreeState,
  changed : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  if changed {
    cx.emit(self.events, SelectionChanged)
  }
  cx.notify()
}

///|
/// 只选中第 `ix` 行（`None` 清空选中）。
pub fn TreeState::set_selected_index(
  self : TreeState,
  ix : Int32?,
  cx : @ui.Context[TreeState],
) -> Unit {
  match ix {
    Some(ix) if ix >= 0 && ix < self.entries.length() => {
      let id = self.entries[ix].item.id
      let ids = if self.entries[ix].item.disabled && self.multiple {
        []
      } else {
        [id]
      }
      let changed = self.replace_selection(ids)
      self.lead = Some(id)
      self.anchor = Some(id)
      self.finish_selection(changed, cx)
    }
    _ => {
      let changed = self.replace_selection([])
      self.finish_selection(changed, cx)
    }
  }
}

///|
/// 用 `indices` 换掉选中：第一个是下次 Shift 扩选的锚点，最后一个是键盘光标。多选时
/// 跳过禁用的；单选时只取最后一个。
pub fn TreeState::set_selected_indices(
  self : TreeState,
  indices : Array[Int32],
  cx : @ui.Context[TreeState],
) -> Unit {
  let valid = indices.filter(ix => ix >= 0 && ix < self.entries.length())
  if !self.multiple {
    match valid.last() {
      Some(ix) => self.set_selected_index(Some(ix), cx)
      None => self.set_selected_index(None, cx)
    }
    return
  }
  let enabled = valid.filter(ix => !self.entries[ix].item.disabled)
  let ids = enabled.map(ix => self.entries[ix].item.id)
  let changed = self.replace_selection(ids)
  self.anchor = match enabled.get(0) {
    Some(ix) => Some(self.entries[ix].item.id)
    None => None
  }
  self.lead = match enabled.last() {
    Some(ix) => Some(self.entries[ix].item.id)
    None => None
  }
  self.finish_selection(changed, cx)
}

///|
/// 选中 `id` 节点，它藏在折叠的文件夹里时先展开它的祖先。`None` 清空选中。
pub fn TreeState::set_selected_item(
  self : TreeState,
  id : String?,
  cx : @ui.Context[TreeState],
) -> Unit {
  match id {
    Some(id) => {
      if self.index.get(id) is None {
        self.expand_ancestors(id, cx)
      }
      self.set_selected_index(self.index.get(id), cx)
    }
    None => self.set_selected_index(None, cx)
  }
}

///|
/// 展开 `id` 的所有祖先（已经展开的不动），每个新展开的发 `Expanded`。
fn TreeState::expand_ancestors(
  self : TreeState,
  id : String,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.ancestors_of(id) is Some(path) else { return }
  // `path` 从最近的父节点排到根；从根开始展开，事件的顺序是由外到内
  let mut changed = false
  let mut i = path.length() - 1
  while i >= 0 {
    let item = path[i]
    if !item.expanded {
      item.expanded = true
      changed = true
      cx.emit(self.events, Expanded(item.id))
    }
    i -= 1
  }
  if changed {
    self.rebuild()
    cx.notify()
  }
}

///|
/// 滚到 `id` 节点：先展开它的祖先。
pub fn TreeState::reveal_item(
  self : TreeState,
  id : String,
  strategy : ListScrollStrategy,
  cx : @ui.Context[TreeState],
) -> Unit {
  self.expand_ancestors(id, cx)
  if self.index.get(id) is Some(ix) {
    self.scroll_to_item(ix, strategy)
  }
}

///|
/// 一行现在的高度：标准字号下的行高加上文字放大多占的部分。
fn TreeState::fitted_row_height(self : TreeState) -> Float {
  self.row_height + self.text_growth
}

///|
/// 每次渲染时按文字倍数更新行高；行高变了滚动位置按比例换算，看着的行不动。
fn TreeState::update_text_growth(self : TreeState, window : @ui.Window) -> Unit {
  let growth = text_growth(window, rem(0.875) * 1.4)
  if growth != self.text_growth {
    let before = self.fitted_row_height()
    self.text_growth = growth
    self.scroll.scroll_to(
      self.scroll.offset() * self.fitted_row_height() / before,
    )
  }
}

///|
/// 滚到第 `ix` 行：`Top` 是滚进可视区域（已经在里面不动），`Center` 居中。滚动范围
/// 在树画出来之后才知道，树还没画过时什么也不做。
pub fn TreeState::scroll_to_item(
  self : TreeState,
  ix : Int32,
  strategy : ListScrollStrategy,
) -> Unit {
  let max = self.scroll.max_offset()
  if max <= 0.0 || ix < 0 || ix >= self.entries.length() {
    return
  }
  let height = self.fitted_row_height()
  let top = Float::from_int(ix) * height
  let content = Float::from_int(self.entries.length()) * height
  let viewport = content - max
  let offset = self.scroll.offset()
  match strategy {
    Top =>
      if top < offset {
        self.scroll.scroll_to(top)
      } else if top + height > offset + viewport {
        self.scroll.scroll_to(top + height - viewport)
      }
    Center =>
      self.scroll.scroll_to(
        (top + height / 2.0 - viewport / 2.0).clamp(min=0.0, max~),
      )
  }
}

///|
/// 切换第 `ix` 行的展开状态（文件夹、没禁用才有效），发 `Expanded` 或 `Collapsed`。
pub fn TreeState::toggle_expand(
  self : TreeState,
  ix : Int32,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard ix >= 0 && ix < self.entries.length() else { return }
  let item = self.entries[ix].item
  guard item.is_folder() && !item.disabled else { return }
  item.expanded = !item.expanded
  cx.emit(
    self.events,
    if item.expanded {
      Expanded(item.id)
    } else {
      Collapsed(item.id)
    },
  )
  self.rebuild()
  cx.notify()
}

///|
/// 按节点编号把文件夹展开或折叠：已经是目标状态、不是文件夹、禁用时什么也不做。
/// 读屏的展开、收起用它。
fn TreeState::set_expanded(
  self : TreeState,
  id : String,
  expanded : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.index.get(id) is Some(ix) else { return }
  let item = self.entries[ix].item
  if item.is_folder() && !item.disabled && item.expanded != expanded {
    self.toggle_expand(ix, cx)
  }
}

///|
/// 第 `from` 到 `to` 行（含两端，不分先后）里没禁用的节点编号。
fn TreeState::range_ids(
  self : TreeState,
  from : Int32,
  to : Int32,
) -> Array[String] {
  let lo = from.min(to)
  let hi = from.max(to)
  let ids = []
  for ix in lo..<=hi {
    if !self.entries[ix].item.disabled {
      ids.push(self.entries[ix].item.id)
    }
  }
  ids
}

///|
/// 选中下一个（上一个）没禁用的行，到头绕回；没有选中时从对应的一端开始；全是禁用的则不动。
fn TreeState::select_adjacent(
  self : TreeState,
  forward : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  let len = self.entries.length()
  if len == 0 {
    return
  }
  let step = if forward { 1 } else { len - 1 }
  let mut ix = match self.lead_index() {
    Some(current) => (current + step) % len
    None => if forward { 0 } else { len - 1 }
  }
  for _ in 0..<len {
    if !self.entries[ix].item.disabled {
      let id = self.entries[ix].item.id
      let changed = self.replace_selection([id])
      self.lead = Some(id)
      self.anchor = Some(id)
      self.scroll_to_item(ix, Top)
      self.finish_selection(changed, cx)
      return
    }
    ix = (ix + step) % len
  }
}

///|
/// 键盘光标移到下一个没禁用的行，选中从锚点到它的范围；到头不绕回。
fn TreeState::extend_adjacent(
  self : TreeState,
  forward : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  let len = self.entries.length()
  guard self.lead_index() is Some(lead) else {
    self.select_adjacent(forward, cx)
    return
  }
  let mut next : Int32? = None
  if forward {
    for ix in (lead + 1)..<len {
      if !self.entries[ix].item.disabled {
        next = Some(ix)
        break
      }
    }
  } else {
    let mut ix = lead - 1
    while ix >= 0 {
      if !self.entries[ix].item.disabled {
        next = Some(ix)
        break
      }
      ix -= 1
    }
  }
  guard next is Some(ix) else { return }
  let anchor_ix = match self.anchor {
    Some(id) => self.index.get(id).unwrap_or(lead)
    None => lead
  }
  if self.anchor is None {
    self.anchor = self.lead
  }
  let changed = self.replace_selection(self.range_ids(anchor_ix, ix))
  self.lead = Some(self.entries[ix].item.id)
  self.scroll_to_item(ix, Top)
  self.finish_selection(changed, cx)
}

///|
fn TreeState::select_edge(
  self : TreeState,
  first : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  let len = self.entries.length()
  let mut found : Int32? = None
  if first {
    for ix in 0..<len {
      if !self.entries[ix].item.disabled {
        found = Some(ix)
        break
      }
    }
  } else {
    let mut ix = len - 1
    while ix >= 0 {
      if !self.entries[ix].item.disabled {
        found = Some(ix)
        break
      }
      ix -= 1
    }
  }
  guard found is Some(ix) else { return }
  let id = self.entries[ix].item.id
  let changed = self.replace_selection([id])
  self.lead = Some(id)
  self.anchor = Some(id)
  self.scroll_to_item(ix, Top)
  self.finish_selection(changed, cx)
}

///|
/// 选中整棵树里（含折叠起来的、已经加载的）所有没禁用的节点。
fn TreeState::select_all_items(
  self : TreeState,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.multiple else { return }
  let ids : Array[String] = []
  fn walk(items : Array[TreeItem], ids : Array[String]) -> Unit {
    for item in items {
      if !item.disabled {
        ids.push(item.id)
      }
      walk(item.children, ids)
    }
  }

  walk(self.roots, ids)
  let changed = self.replace_selection(ids)
  self.finish_selection(changed, cx)
}

///|
/// 展开或折叠键盘光标所在的文件夹；已经是目标状态、不是文件夹时什么也不做。
fn TreeState::set_lead_expanded(
  self : TreeState,
  expanded : Bool,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.lead_index() is Some(ix) else { return }
  let item = self.entries[ix].item
  if item.is_folder() && item.expanded != expanded {
    self.toggle_expand(ix, cx)
  }
}

///|
/// 回车：切换光标所在文件夹的展开状态，并发出 `Confirmed`。
fn TreeState::confirm_lead(
  self : TreeState,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.lead_index() is Some(ix) else { return }
  let item = self.entries[ix].item
  guard !item.disabled else { return }
  if item.is_folder() {
    self.toggle_expand(ix, cx)
  }
  cx.emit(self.events, Confirmed(item.id))
  cx.notify()
}

///|
/// 点击第 `ix` 行（按下后在同一行松开）。
fn TreeState::on_entry_click(
  self : TreeState,
  id : String,
  modifiers : @ui.Modifiers,
  cx : @ui.Context[TreeState],
) -> Unit {
  guard self.index.get(id) is Some(ix) else { return }
  guard !self.entries[ix].item.disabled else { return }
  if self.multiple {
    let secondary = command_pressed(modifiers)
    let changed = if modifiers.shift {
      // 从锚点到这一行；同时按着 Cmd/Ctrl 时并进原来的选中
      let anchor_ix = match self.anchor {
        Some(anchor) => self.index.get(anchor).unwrap_or(ix)
        None => ix
      }
      if self.anchor is None {
        self.anchor = Some(id)
      }
      let range = self.range_ids(anchor_ix, ix)
      if secondary {
        for existing, _ in self.selected {
          range.push(existing)
        }
      }
      self.replace_selection(range)
    } else if secondary {
      let was = self.selected.contains(id)
      if was {
        self.selected.remove(id)
      } else {
        self.selected[id] = true
      }
      self.anchor = Some(id)
      true
    } else {
      let changed = self.replace_selection([id])
      self.anchor = Some(id)
      changed
    }
    self.lead = Some(id)
    if modifiers.shift || secondary {
      // 带修饰键的点击只改选中，不展开、折叠
      self.finish_selection(changed, cx)
      return
    }
    if changed {
      cx.emit(self.events, SelectionChanged)
    }
  } else {
    let changed = self.replace_selection([id])
    self.lead = Some(id)
    self.anchor = Some(id)
    if changed {
      cx.emit(self.events, SelectionChanged)
    }
  }
  self.toggle_expand(ix, cx)
  cx.notify()
}
