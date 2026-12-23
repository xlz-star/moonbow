// 语义树的测试工具：按角色和名字找节点、读状态、执行语义动作、做文本快照，以及
// 基于语义树的无障碍检查。和 Flutter 的 `find.bySemanticsLabel`、
// `tester.semantics` 同类。
//
// 语义树在窗口里默认不生成（没有读屏时零开销）。第一次用这里的任何查询时，
// `Tester` 占住语义生成（`Window::retain_accessibility`）并重画一帧，之后每帧
// 都有；测试自己已经订阅了的窗口（`Window::observe_accessibility`）不受影响。
// 动作走 `Window::perform_accessibility`，和读屏发来的动作是同一条路径：点击
// 调用 `on_click` 的回调，聚焦走焦点句柄，其余走 `Div::a11y_on_action` 登记的
// 处理；做完画一帧。

///|
/// 语义树里的一个节点，带着它在树里的位置。
pub struct SemanticsNode {
  id : @ui.NodeId
  node : @ui.Node
  /// 节点的名字（读屏读出来的）：显式的名字，其次是 `labelled_by` 引用的节点
  /// 的文字，静态文字（`Label`）是它的内容。没有时是空字符串
  name : String
  /// 从根节点的子节点到它的父节点（不含根），由外向内
  ancestors : Array[@ui.NodeId]
  /// 读屏够得着：它和它的祖先都没有隐藏（显式隐藏、被模态层或不透明的上层
  /// 盖住的节点不可达）
  reachable : Bool
  /// 窗口的焦点在这个节点上
  focused : Bool
}

///|
fn semantic_name(node : @ui.Node, lookup : (@ui.NodeId) -> @ui.Node?) -> String {
  if node.label() is Some(label) && !label.is_empty() {
    return label
  }
  if node.role() == Label {
    return node.value().unwrap_or("")
  }
  let parts = []
  for target in node.labelled_by() {
    if lookup(target) is Some(n) {
      let text = match n.label() {
        Some(l) => l
        None => n.value().unwrap_or("")
      }
      if !text.is_empty() {
        parts.push(text)
      }
    }
  }
  parts.join(" ")
}

///|
/// 节点的值（滑块的“30%”、文本框的内容；密码框是圆点）。
pub fn SemanticsNode::value(self : SemanticsNode) -> String? {
  self.node.value()
}

///|
pub fn SemanticsNode::role(self : SemanticsNode) -> @ui.Role {
  self.node.role()
}

///|
/// 节点支持的动作。
pub fn SemanticsNode::actions(self : SemanticsNode) -> Array[@ui.AccessAction] {
  @ui.node_actions(self.node)
}

///|
pub fn SemanticsNode::supports(
  self : SemanticsNode,
  action : @ui.AccessAction,
) -> Bool {
  self.node.supports_action(action)
}

///|
/// 勾选状态，没有勾选概念的节点是 `None`。
pub fn SemanticsNode::toggled(self : SemanticsNode) -> @ui.Toggled? {
  self.node.toggled()
}

///|
pub fn SemanticsNode::is_disabled(self : SemanticsNode) -> Bool {
  self.node.is_disabled()
}

///|
pub fn SemanticsNode::is_selected(self : SemanticsNode) -> Bool? {
  self.node.is_selected()
}

///|
pub fn SemanticsNode::is_expanded(self : SemanticsNode) -> Bool? {
  self.node.is_expanded()
}

///|
/// 窗口逻辑坐标里的边界。
pub fn SemanticsNode::bounds(self : SemanticsNode) -> @ui.Rect? {
  self.node.bounds()
}

// ---- 查找条件 ----

///|
/// 在语义树里找节点的条件，可以组合。默认只找读屏够得着的节点。
pub struct SemanticsFinder {
  /// 出错时显示的说明
  describe : String
  priv hidden : Bool
  priv select : (Array[SemanticsNode]) -> Array[SemanticsNode]
}

///|
pub impl Show for SemanticsFinder with fn output(self, logger) {
  logger.write_string(self.describe)
}

///|
fn semantic_filter(
  describe : String,
  pred : (SemanticsNode) -> Bool,
) -> SemanticsFinder {
  { describe, hidden: false, select: all => all.filter(pred), }
}

///|
fn name_matches(name : String, want : String, exact : Bool) -> Bool {
  if exact {
    name == want
  } else {
    name.contains(want)
  }
}

///|
/// 角色是 `role` 的节点；给了 `name` 时名字也要匹配（`exact=false` 时包含即可）：
/// `by_role(Button, name="保存")`。
pub fn by_role(
  role : @ui.Role,
  name? : String,
  exact~ : Bool = true,
) -> SemanticsFinder {
  let describe = match name {
    Some(n) => "角色 \{role} 名字 \"\{n}\""
    None => "角色 \{role}"
  }
  semantic_filter(describe, n => {
    guard n.role() == role else { return false }
    match name {
      Some(want) => name_matches(n.name, want, exact)
      None => true
    }
  })
}

///|
/// 名字匹配的节点（任何角色）。
pub fn by_label(label : String, exact~ : Bool = true) -> SemanticsFinder {
  semantic_filter("名字 \"\{label}\"", n => name_matches(n.name, label, exact))
}

///|
/// 值匹配的节点（`exact=false` 时包含即可）。
pub fn by_semantic_value(
  value : String,
  exact~ : Bool = true,
) -> SemanticsFinder {
  semantic_filter("值 \"\{value}\"", n => {
    match n.value() {
      Some(v) => name_matches(v, value, exact)
      None => false
    }
  })
}

///|
/// 获得焦点的节点。
pub fn semantic_focused() -> SemanticsFinder {
  semantic_filter("获得焦点的节点", n => n.focused)
}

///|
/// 满足 `pred` 的节点。
pub fn by_semantic_predicate(
  describe : String,
  pred : (SemanticsNode) -> Bool,
) -> SemanticsFinder {
  semantic_filter(describe, pred)
}

///|
/// 连读屏够不着的（隐藏、被模态层盖住的）节点也找。
pub fn SemanticsFinder::include_hidden(
  self : SemanticsFinder,
) -> SemanticsFinder {
  { ..self, hidden: true, describe: self.describe + "（含隐藏的）", }
}

///|
/// 位于 `of` 找到的某个节点里面的节点。
pub fn SemanticsFinder::within(
  self : SemanticsFinder,
  of~ : SemanticsFinder,
) -> SemanticsFinder {
  {
    describe: "\{of.describe} 里的 \{self.describe}",
    hidden: self.hidden,
    select: all => {
      let outer = (of.select)(all).map(n => n.id)
      (self.select)(all).filter(n => {
        n.ancestors.iter().any(a => outer.iter().any(o => o == a))
      })
    },
  }
}

///|
/// 第 `index` 个（从 0 开始，按语义树的前序）。
pub fn SemanticsFinder::at(
  self : SemanticsFinder,
  index : Int32,
) -> SemanticsFinder {
  {
    describe: "\{self.describe} 中的第 \{index + 1} 个",
    hidden: self.hidden,
    select: all => {
      let found = (self.select)(all)
      if index >= 0 && index < found.length() {
        [found[index]]
      } else {
        []
      }
    },
  }
}

// ---- 取树 ----

///|
/// 确保语义树在生成，并且最新一帧已经画出来。
fn Tester::ensure_semantics(self : Tester) -> Unit {
  if !self.window.accessibility_active() {
    // 占用不释放：整个测试里都要
    self.window.retain_accessibility() |> ignore
  }
  if self.window.is_dirty() || self.window.accessibility_nodes().is_empty() {
    self.pump()
  }
}

///|
/// 最新一帧的语义树，按前序（父在子前，兄弟按绘制顺序）。根节点（窗口）也在。
pub fn Tester::semantic_nodes(self : Tester) -> Array[SemanticsNode] {
  self.ensure_semantics()
  let window = self.window
  let lookup = (id : @ui.NodeId) => window.accessibility_node(id)
  let focus = window.accessibility_focus()
  let nodes : Array[SemanticsNode] = []
  fn walk(
    id : @ui.NodeId,
    ancestors : Array[@ui.NodeId],
    reachable : Bool,
  ) -> Unit {
    guard window.accessibility_node(id) is Some(node) else { return }
    let reachable = reachable && !node.is_hidden()
    nodes.push({
      id,
      node,
      name: semantic_name(node, lookup),
      ancestors,
      reachable,
      focused: id == focus && id != window.accessibility_root(),
    })
    let inner = if id == window.accessibility_root() {
      []
    } else {
      let next = ancestors.copy()
      next.push(id)
      next
    }
    for child in node.children() {
      walk(child, inner, reachable)
    }
  }

  walk(window.accessibility_root(), [], true)
  nodes
}

///|
/// 找到的全部节点。
pub fn Tester::find_semantics(
  self : Tester,
  finder : SemanticsFinder,
) -> Array[SemanticsNode] {
  let all = self.semantic_nodes()
  let candidates = if finder.hidden {
    all
  } else {
    all.filter(n => n.reachable)
  }
  (finder.select)(candidates)
}

///|
/// 找到的节点个数。
pub fn Tester::count_semantics(
  self : Tester,
  finder : SemanticsFinder,
) -> Int32 {
  self.find_semantics(finder).length()
}

///|
fn describe_semantic(n : SemanticsNode) -> String {
  if n.name.is_empty() {
    "\{n.role()}"
  } else {
    "\{n.role()} \"\{n.name}\""
  }
}

///|
/// 正好一个，没有或者有多个时报错（列出树里读屏够得着的节点）。
pub fn Tester::semantic(
  self : Tester,
  finder : SemanticsFinder,
) -> SemanticsNode raise TesterError {
  let all = self.semantic_nodes()
  let candidates = if finder.hidden {
    all
  } else {
    all.filter(n => n.reachable)
  }
  match (finder.select)(candidates) {
    [one] => one
    [] => {
      let near = all
        .filter(n => n.reachable && n.id != self.window.accessibility_root())
        .map(describe_semantic)
      let near = if near.length() > 12 { near[:12].to_owned() } else { near }
      raise NotFound(finder=finder.describe, near~)
    }
    many =>
      raise Ambiguous(finder=finder.describe, found=many.map(describe_semantic))
  }
}

///|
/// 正好找到一个，否则报错。
pub fn Tester::expect_semantic(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  self.semantic(finder) |> ignore
}

///|
/// 一个都找不到（读屏够不着的算找不到），否则报错。
pub fn Tester::expect_no_semantic(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  let found = self.find_semantics(finder)
  if !found.is_empty() {
    raise Ambiguous(
      finder="不应存在的 \{finder.describe}",
      found=found.map(describe_semantic),
    )
  }
}

// ---- 动作 ----

///|
/// 对 `finder` 找到的节点执行语义动作 `action`（`data` 是动作的参数），做完画
/// 一帧。节点不支持这个动作，或者没有元素处理它时报错。
pub fn Tester::semantic_action(
  self : Tester,
  finder : SemanticsFinder,
  action : @ui.AccessAction,
  data? : @ui.ActionData,
) -> Unit raise TesterError {
  let target = self.semantic(finder)
  let supported = target.actions().map(a => "\{a}")
  if !target.supports(action) {
    raise NotFound(finder="\{finder.describe} 上的动作 \{action}", near=[
      "该节点支持的动作：" + supported.join(", "),
    ])
  }
  if !self.window.perform_accessibility_action(target.id, action, data?) {
    raise NotFound(
      finder="\{finder.describe} 上的动作 \{action}（没有元素处理它）",
      near=["该节点支持的动作：" + supported.join(", ")],
    )
  }
  self.pump()
}

///|
/// 语义点击（读屏的默认动作），调用元素的 `on_click`。
pub fn Tester::semantic_tap(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  self.semantic_action(finder, Click)
}

///|
pub fn Tester::semantic_focus(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  self.semantic_action(finder, Focus)
}

///|
/// 把滑块、步进器调大一档。
pub fn Tester::semantic_increment(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  self.semantic_action(finder, Increment)
}

///|
/// 把滑块、步进器调小一档。
pub fn Tester::semantic_decrement(
  self : Tester,
  finder : SemanticsFinder,
) -> Unit raise TesterError {
  self.semantic_action(finder, Decrement)
}

///|
/// 给文本框设新的文字值。
pub fn Tester::semantic_set_value(
  self : Tester,
  finder : SemanticsFinder,
  text : String,
) -> Unit raise TesterError {
  self.semantic_action(finder, SetValue, data=Value(text))
}

///|
/// 窗口里还没取走的读屏公告（`Window::announce`）。
pub fn Tester::announcements(self : Tester) -> Array[(String, @ui.Politeness)] {
  self.ensure_semantics()
  self.window.take_accessibility_announcements()
}

// ---- 更新记录 ----

///|
/// 订阅窗口的无障碍事件并记录下来，测试增量更新用。
pub struct SemanticsRecorder {
  /// 收到的树更新，按顺序；第一个是完整的树
  updates : Array[@ui.TreeUpdate]
  announcements : Array[(String, @ui.Politeness)]
  priv subscription : @ui.Subscription
}

///|
/// 开始记录。记录之前窗口已有的树会作为第一个更新补发。
pub fn Tester::record_semantics(self : Tester) -> SemanticsRecorder {
  let updates = []
  let announcements = []
  let subscription = self.window.observe_accessibility(event => {
    match event {
      Tree(update) => updates.push(update)
      Announcement(text, politeness) => announcements.push((text, politeness))
    }
  })
  self.pump()
  { updates, announcements, subscription, }
}

///|
/// 清空已记录的更新，之后只记新的。
pub fn SemanticsRecorder::clear(self : SemanticsRecorder) -> Unit {
  self.updates.clear()
  self.announcements.clear()
}

///|
/// 最近一次更新里发出的节点编号。
pub fn SemanticsRecorder::last_changed(
  self : SemanticsRecorder,
) -> Array[@ui.NodeId] {
  match self.updates.last() {
    Some(update) => update.nodes().map(n => n.id())
    None => []
  }
}

///|
/// 停止记录。
pub fn SemanticsRecorder::stop(self : SemanticsRecorder) -> Unit {
  self.subscription.unsubscribe()
}

// ---- 文本快照 ----

///|
fn describe_state(node : @ui.Node) -> Array[String] {
  let states = []
  match node.toggled() {
    Some(True) => states.push("checked")
    Some(Mixed) => states.push("mixed")
    Some(False) => states.push("unchecked")
    None => ()
  }
  match node.is_selected() {
    Some(true) => states.push("selected")
    _ => ()
  }
  match node.is_expanded() {
    Some(true) => states.push("expanded")
    Some(false) => states.push("collapsed")
    None => ()
  }
  if node.is_disabled() {
    states.push("disabled")
  }
  if node.is_read_only() {
    states.push("read-only")
  }
  if node.is_required() {
    states.push("required")
  }
  if node.is_hidden() {
    states.push("hidden")
  }
  if node.is_modal() {
    states.push("modal")
  }
  if node.is_busy() {
    states.push("busy")
  }
  if node.level() is Some(level) {
    states.push("level=\{level}")
  }
  if node.live() is Some(live) && live != Off {
    states.push("live=\{live}")
  }
  states
}

///|
/// 语义树的文本形式，用来做快照（`inspect(t.semantics_snapshot(), content=...)`）。
/// 每个节点一行，缩进表示层级：`角色 "名字" 值=... [状态] 动作=[...]`。
/// `bounds=true` 时带窗口坐标里的边界（布局变化会让快照变），默认不带。
pub fn Tester::semantics_snapshot(
  self : Tester,
  bounds~ : Bool = false,
) -> String {
  self.ensure_semantics()
  let window = self.window
  let lookup = (id : @ui.NodeId) => window.accessibility_node(id)
  let buf = StringBuilder()
  fn walk(id : @ui.NodeId, depth : Int32) -> Unit {
    guard window.accessibility_node(id) is Some(node) else { return }
    for _ in 0..<depth {
      buf.write_string("  ")
    }
    buf.write_string("\{node.role()}")
    let name = semantic_name(node, lookup)
    if node.role() != Label && !name.is_empty() {
      buf.write_string(" \{@debug.to_string(name)}")
    }
    if node.value() is Some(value) && !(node.role() == Label && value == name) {
      buf.write_string(" value=\{@debug.to_string(value)}")
    }
    if node.role() == Label {
      if node.value() is Some(value) {
        buf.write_string(" \{@debug.to_string(value)}")
      }
    }
    if node.numeric_value() is Some(v) {
      buf.write_string(
        " range=\{v}[\{node.min_numeric_value().unwrap_or(0.0)}..\{node.max_numeric_value().unwrap_or(0.0)}]",
      )
    }
    let states = describe_state(node)
    if !states.is_empty() {
      buf.write_string(" [" + states.join(", ") + "]")
    }
    let actions = @ui.node_actions(node)
    if !actions.is_empty() {
      buf.write_string(" actions=[" + actions.map(a => "\{a}").join(", ") + "]")
    }
    if bounds && node.bounds() is Some(r) {
      buf.write_string(
        " @(\{r.x0.round().to_int()}, \{r.y0.round().to_int()}, \{(r.x1 - r.x0).round().to_int()}x\{(r.y1 - r.y0).round().to_int()})",
      )
    }
    buf.write_char('\n')
    for child in node.children() {
      walk(child, depth + 1)
    }
  }

  walk(window.accessibility_root(), 0)
  buf.to_string()
}

// ---- 基于语义树的检查 ----

///|
/// 一条基于语义树的检查规则（和 `Guideline` 不同，它看的是读屏看到的树，不是
/// 元素检查树）。
pub struct SemanticsGuideline {
  name : String
  priv check : (Array[SemanticsNode]) -> Array[String]
}

///|
/// 可以操作的节点必须有名字：能点击的节点，以及按钮、复选框、单选、开关、
/// 链接、标签页、菜单项、滑块、文本框这些控件。名字取显式名字、`labelled_by`
/// 引用的文字，文本框也认占位文字。没有名字的控件读屏只会读出一个“按钮”，
/// 用户不知道它做什么。
pub fn labeled_controls() -> SemanticsGuideline {
  {
    name: "可以操作的节点必须有名字",
    check: all => {
      let violations = []
      for n in all {
        guard n.reachable && needs_name(n) else { continue }
        let name = n.name
        let placeholder_ok = is_text_field(n.role()) &&
          n.node.placeholder().unwrap_or("") != ""
        if name.trim().is_empty() && !placeholder_ok {
          violations.push(describe_unnamed(n))
        }
      }
      violations
    },
  }
}

///|
fn is_text_field(role : @ui.Role) -> Bool {
  match role {
    TextInput
    | MultilineTextInput
    | SearchInput
    | PasswordInput
    | EmailInput
    | UrlInput
    | NumberInput
    | PhoneNumberInput
    | DateInput
    | DateTimeInput
    | TimeInput
    | MonthInput
    | WeekInput => true
    _ => false
  }
}

///|
fn needs_name(n : SemanticsNode) -> Bool {
  if n.node.supports_action(Click) {
    return true
  }
  match n.role() {
    Button
    | DefaultButton
    | CheckBox
    | RadioButton
    | Switch
    | Link
    | Tab
    | MenuItem
    | MenuItemCheckBox
    | MenuItemRadio
    | Slider
    | SpinButton
    | ComboBox => true
    role => is_text_field(role)
  }
}

///|
fn describe_unnamed(n : SemanticsNode) -> String {
  let at = match n.bounds() {
    Some(r) =>
      " @(\{r.x0.round().to_int()}, \{r.y0.round().to_int()}, \{(r.x1 - r.x0).round().to_int()}x\{(r.y1 - r.y0).round().to_int()})"
    None => ""
  }
  "没有名字的 \{n.role()}\{at}"
}

///|
/// 图片要么有描述，要么标成装饰（`Img::decorative`、`Svg::decorative`，不进语义
/// 树）。语义树里没有描述的图片节点就是违例。放在按钮、链接里的图片，描述并进
/// 外层的名字，不单独出现，所以不算。
pub fn image_descriptions() -> SemanticsGuideline {
  {
    name: "图片需要描述，或者标记为装饰",
    check: all => {
      let violations = []
      for n in all {
        guard n.reachable && n.role() == Image else { continue }
        if n.node.label().unwrap_or("").trim().is_empty() {
          let at = match n.bounds() {
            Some(r) =>
              " @(\{r.x0.round().to_int()}, \{r.y0.round().to_int()}, \{(r.x1 - r.x0).round().to_int()}x\{(r.y1 - r.y0).round().to_int()})"
            None => ""
          }
          violations.push("没有描述的图片\{at}")
        }
      }
      violations
    },
  }
}

///|
/// 检查最新一帧的语义树是否符合 `guideline`，不符合时列出所有违例。
pub fn Tester::expect_semantics_guideline(
  self : Tester,
  guideline : SemanticsGuideline,
) -> Unit raise TesterError {
  let all = self.semantic_nodes()
  let violations = (guideline.check)(all)
  if !violations.is_empty() {
    raise GuidelineFailed(guideline=guideline.name, violations~)
  }
}

///|
/// 语义树上的全部检查：控件有名字、图片有描述。
pub fn Tester::expect_accessible(self : Tester) -> Unit raise TesterError {
  self.expect_semantics_guideline(labeled_controls())
  self.expect_semantics_guideline(image_descriptions())
}
