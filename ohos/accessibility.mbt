// 读屏：把框架的语义树交给 ArkUI 的无障碍 provider（`ArkUI_AccessibilityProvider`，API 13+）。
//
// 无障碍服务的查询不一定在 UI 线程，所以节点表放在 napi.c 的 C 数据里：这里在订阅回调中把每个
// 变化的节点翻译成 ArkUI 的概念（组件类型、状态位、动作位、边界、文字）逐个交给 C；读屏发来的
// 动作由 C 排回 UI 线程，再回到本文件的 `perform`。协议见 `docs/host-ohos.md`。

// ArkUI 动作位，和 `ArkUI_Accessibility_ActionType` 一致

///|
const ACT_CLICK : Int32 = 0x10

///|
const ACT_LONG_CLICK : Int32 = 0x20

///|
const ACT_GAIN_FOCUS : Int32 = 0x40

///|
const ACT_CLEAR_FOCUS : Int32 = 0x80

///|
const ACT_SCROLL_FORWARD : Int32 = 0x100

///|
const ACT_SCROLL_BACKWARD : Int32 = 0x200

///|
const ACT_SELECT_TEXT : Int32 = 0x2000

///|
const ACT_SET_TEXT : Int32 = 0x4000

///|
const ACT_SET_CURSOR : Int32 = 0x100000

// 节点状态位，和 napi.c 的 `GPUI_A11Y_*` 一致

///|
const FLAG_ENABLED : Int32 = 1

///|
const FLAG_CHECKABLE : Int32 = 2

///|
const FLAG_CHECKED : Int32 = 4

///|
const FLAG_SELECTED : Int32 = 8

///|
const FLAG_EDITABLE : Int32 = 16

///|
const FLAG_PASSWORD : Int32 = 32

///|
const FLAG_SCROLLABLE : Int32 = 64

///|
/// 隐藏的节点和 TextRun：连同子树当作不存在
const FLAG_SKIP : Int32 = 128

///|
const FLAG_CLIPS : Int32 = 256

///|
/// 读屏可以停留的节点（`accessibilityLevel` 为 yes）
const FLAG_IMPORTANT : Int32 = 512

///|
const FLAG_MULTILINE : Int32 = 1024

///|
const FLAG_FOCUSABLE : Int32 = 2048

///|
/// 表格、列表支持多选（`GridInfo.selectionMode`）
const FLAG_MULTISELECTABLE : Int32 = 4096

///|
/// 表格的行头、列头单元格（`GridItemInfo.heading`）
const FLAG_HEADING : Int32 = 8192

///|
/// `gpui_ohos_a11y_relation` 的种类：名字来自的节点、说明来自的节点
const RELATION_LABELLED : Int32 = 0

///|
const RELATION_DESCRIBED : Int32 = 1

///|
extern "C" fn a11y_begin(full : Bool, focus : Int64) -> Unit = "gpui_ohos_a11y_begin"

///|
#borrow(type_name, label, value, description, hint)
extern "C" fn a11y_node(
  id : Int64,
  type_name : String,
  flags : Int32,
  actions : Int32,
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  label : String,
  value : String,
  description : String,
  hint : String,
) -> Unit = "gpui_ohos_a11y_node"

///|
extern "C" fn a11y_child(id : Int64) -> Unit = "gpui_ohos_a11y_child"

///|
extern "C" fn a11y_scroll(
  x : Double,
  y : Double,
  max_x : Double,
  max_y : Double,
) -> Unit = "gpui_ohos_a11y_scroll"

///|
extern "C" fn a11y_range(min : Double, max : Double, current : Double) -> Unit = "gpui_ohos_a11y_range"

///|
extern "C" fn a11y_selection(start : Int32, end : Int32) -> Unit = "gpui_ohos_a11y_selection"

///|
extern "C" fn a11y_collection(
  rows : Int32,
  columns : Int32,
  row : Int32,
  column : Int32,
  row_span : Int32,
  column_span : Int32,
  position : Int32,
  size : Int32,
) -> Unit = "gpui_ohos_a11y_collection"

///|
extern "C" fn a11y_end() -> Unit = "gpui_ohos_a11y_end"

///|
extern "C" fn a11y_relation(kind : Int32, id : Int64) -> Unit = "gpui_ohos_a11y_relation"

///|
#borrow(text)
extern "C" fn a11y_announce(text : String, assertive : Bool) -> Unit = "gpui_ohos_a11y_announce"

///|
/// 节点的 ArkUI 组件类型。有增减动作的节点不论角色都当作滑块，读屏才给上下调节的手势；
/// 能翻页滚动的和文本框除外。
fn node_type(node : @ui.Node) -> String {
  let role = node.role()
  if @a11y.adjustable(node) &&
    !@a11y.is_text_input(role) &&
    !(role is SpinButton) &&
    !is_scrollable(node) {
    "Slider"
  } else {
    component_type(role)
  }
}

///|
/// ArkUI 的组件类型名，读屏据此朗读“按钮”“滑块”等。
fn component_type(role : @ui.Role) -> String {
  match role {
    Button | DefaultButton | Tab | DisclosureTriangle => "Button"
    CheckBox | MenuItemCheckBox => "Checkbox"
    RadioButton | MenuItemRadio => "Radio"
    Switch => "Toggle"
    Slider => "Slider"
    ScrollBar => "ScrollBar"
    ProgressIndicator | Meter => "Progress"
    SpinButton => "Counter"
    TextInput
    | SearchInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput
    | EmailInput
    | NumberInput
    | PasswordInput
    | PhoneNumberInput
    | UrlInput => "TextInput"
    MultilineTextInput => "TextArea"
    Link => "Hyperlink"
    Image | SvgRoot | Canvas => "Image"
    Label
    | TextRun
    | Paragraph
    | Heading
    | Caption
    | Alert
    | Status
    | Tooltip
    | Legend
    | Time
    | Timer
    | Log => "Text"
    List | ListBox | Feed | DescriptionList | Tree => "List"
    ListItem | ListBoxOption | MenuListOption | TreeItem | ListMarker =>
      "ListItem"
    Table | Grid | TreeGrid | ListGrid | LayoutTable => "Grid"
    Cell | GridCell | ColumnHeader | RowHeader | LayoutTableCell => "GridItem"
    Row | RowGroup | LayoutTableRow => "Row"
    ComboBox | EditableComboBox => "Select"
    ScrollView => "Scroll"
    TabList => "TabBar"
    TabPanel => "TabContent"
    Menu | MenuBar | MenuListPopup => "Menu"
    MenuItem => "MenuItem"
    Dialog | AlertDialog => "Dialog"
    WebView | Iframe | RootWebArea => "Web"
    Splitter => "Divider"
    Window | Application | Pane => "Stack"
    _ => "Column"
  }
}

///|
fn is_range(role : @ui.Role) -> Bool {
  match role {
    Slider | SpinButton | ProgressIndicator | Meter | ScrollBar => true
    _ => false
  }
}

///|
fn is_collection(role : @ui.Role) -> Bool {
  match role {
    Table | Grid | TreeGrid | ListGrid | LayoutTable => true
    _ => false
  }
}

///|
/// 框架的动作换成 ArkUI 的动作位。ArkUI 没有增减、展开、聚焦动作：增减借用滚动，
/// 展开收起和文本框聚焦借用点击，`perform` 里再换回来。
fn arkui_actions(node : @ui.Node, role : @ui.Role) -> Int32 {
  let mut mask = ACT_GAIN_FOCUS | ACT_CLEAR_FOCUS
  let click = node.supports_action(Click)
  if click ||
    node.supports_action(Expand) ||
    node.supports_action(Collapse) ||
    (@a11y.is_text_input(role) && node.supports_action(Focus)) {
    mask = mask | ACT_CLICK
  }
  if node.supports_action(ShowContextMenu) {
    mask = mask | ACT_LONG_CLICK
  }
  if node.supports_action(ScrollDown) ||
    node.supports_action(ScrollRight) ||
    node.supports_action(Increment) {
    mask = mask | ACT_SCROLL_FORWARD
  }
  if node.supports_action(ScrollUp) ||
    node.supports_action(ScrollLeft) ||
    node.supports_action(Decrement) {
    mask = mask | ACT_SCROLL_BACKWARD
  }
  if node.supports_action(SetValue) && @a11y.is_text_input(role) {
    mask = mask | ACT_SET_TEXT
  }
  if node.supports_action(SetTextSelection) {
    mask = mask | ACT_SELECT_TEXT | ACT_SET_CURSOR
  }
  mask
}

///|
fn is_scrollable(node : @ui.Node) -> Bool {
  node.supports_action(ScrollDown) ||
  node.supports_action(ScrollUp) ||
  node.supports_action(ScrollLeft) ||
  node.supports_action(ScrollRight)
}

///|
/// ArkUI 没有原生字段、写进 `accessibilityDescription` 的状态。勾选、选中、位置
/// （`currentItemIndex` / `itemCount`）、表格行列和可多选表格（`GridInfo`）走原生字段。
fn state_parts(
  node : @ui.Node,
  words : @a11y.Words,
  type_name : String,
) -> Array[String] {
  let role = node.role()
  let parts = @a11y.state_words(node, words, state => {
    match state {
      Current
      | Expanded
      | Mixed
      | Level
      | Busy
      | Invalid
      | Required
      | ReadOnly
      | Sort => true
      // `Select` 本来就读作下拉选择
      Popup => type_name != "Select"
      Multiselectable => !is_collection(role)
      Checked | Position => false
    }
  })
  if node.state_description() is Some(state) && !state.is_empty() {
    parts.insert(0, state)
  }
  parts
}

///|
/// 节点的 `accessibilityDescription`：状态在前，节点自己的说明在后（和状态词同义的不念两遍）。
fn description_text(
  node : @ui.Node,
  words : @a11y.Words,
  parts : Array[String],
) -> String {
  let spoken = match node.sort_direction() {
    Some(direction) => [@a11y.sort_word(direction, words)]
    None => []
  }
  let all = parts.copy()
  if @a11y.description_without(node, spoken) is Some(description) {
    all.push(description)
  }
  all.join(", ")
}

///|
fn node_flags(node : @ui.Node, role : @ui.Role, text : String) -> Int32 {
  let mut flags = 0
  if !node.is_disabled() {
    flags = flags | FLAG_ENABLED
  }
  match node.toggled() {
    Some(True) => flags = flags | FLAG_CHECKABLE | FLAG_CHECKED
    Some(False) => flags = flags | FLAG_CHECKABLE
    // 混合态没有原生字段：不报可勾选，免得读成“未选中”，文字里说“部分选中”
    Some(Mixed) | None => ()
  }
  if node.is_selected() == Some(true) {
    flags = flags | FLAG_SELECTED
  }
  if @a11y.is_text_input(role) {
    flags = flags | FLAG_FOCUSABLE
    if !node.is_read_only() {
      flags = flags | FLAG_EDITABLE
    }
    if role == PasswordInput {
      flags = flags | FLAG_PASSWORD
    }
    if role == MultilineTextInput {
      flags = flags | FLAG_MULTILINE
    }
  }
  if node.supports_action(Focus) {
    flags = flags | FLAG_FOCUSABLE
  }
  if is_scrollable(node) {
    flags = flags | FLAG_SCROLLABLE
  }
  if node.clips_children() {
    flags = flags | FLAG_CLIPS
  }
  if node.is_multiselectable() && is_collection(role) {
    flags = flags | FLAG_MULTISELECTABLE
  }
  if role is (ColumnHeader | RowHeader) {
    flags = flags | FLAG_HEADING
  }
  if node.is_hidden() || role == TextRun {
    flags = flags | FLAG_SKIP
  }
  let named = !node.label().unwrap_or("").is_empty() ||
    !node.value().unwrap_or("").is_empty() ||
    !node.description().unwrap_or("").is_empty() ||
    !node.labelled_by().is_empty() ||
    !text.is_empty()
  if !@a11y.is_container(role) ||
    named ||
    node.supports_action(Click) ||
    @a11y.adjustable(node) {
    flags = flags | FLAG_IMPORTANT
  }
  flags
}

///|
/// 字形簇序号换成 UTF-16 偏移（ArkUI 的文本偏移是 UTF-16 码元）。
fn utf16_offset(text : String, cluster : Int32) -> Int32 {
  if cluster <= 0 {
    return 0
  }
  let mut offset = 0
  let mut index = 0
  for g in @segmentation.graphemes(text[:]).iter() {
    if index >= cluster {
      break
    }
    offset += g.length()
    index += 1
  }
  offset
}

///|
/// UTF-16 偏移换成字形簇序号，落在簇中间时取这个簇的前边界。
fn cluster_index(text : String, offset : Int32) -> Int32 {
  let mut index = 0
  let mut start = 0
  for g in @segmentation.graphemes(text[:]).iter() {
    let next = start + g.length()
    if offset < next {
      break
    }
    start = next
    index += 1
  }
  index
}

///|
/// 把一个节点交给 C。`children` 总是整体替换。
fn publish_node(id : @ui.NodeId, node : @ui.Node) -> Unit {
  let role = node.role()
  let value = node.value().unwrap_or("")
  let hint = match node.tooltip() {
    Some(tip) if !tip.is_empty() => tip
    _ => node.placeholder().unwrap_or("")
  }
  let bounds = node.bounds().unwrap_or(@ui.Rect(0.0, 0.0, 0.0, 0.0))
  let identifier = id.to_u64().reinterpret_as_int64()
  let words = @mobile.accessibility_words()
  let type_name = node_type(node)
  let parts = state_parts(node, words, type_name)
  let mut flags = node_flags(node, role, hint)
  if !parts.is_empty() {
    // 只有状态的分组也要能停留，否则“必填”“输入无效”读不到
    flags = flags | FLAG_IMPORTANT
  }
  a11y_node(
    identifier,
    type_name,
    flags,
    arkui_actions(node, role),
    bounds.x0,
    bounds.y0,
    bounds.x1,
    bounds.y1,
    node.label().unwrap_or(""),
    value,
    description_text(node, words, parts),
    hint,
  )
  if (flags & FLAG_SKIP) != 0 {
    return
  }
  // 滚动偏移和最大偏移：C 一侧据此把滚动带来的行进出和内容变化分开
  let scroll_x = node.scroll_x()
  let scroll_y = node.scroll_y()
  if scroll_x is Some(_) || scroll_y is Some(_) {
    a11y_scroll(
      scroll_x.unwrap_or(0.0),
      scroll_y.unwrap_or(0.0),
      node.scroll_x_max().unwrap_or(0.0),
      node.scroll_y_max().unwrap_or(0.0),
    )
  }
  for child in node.children() {
    a11y_child(child.to_u64().reinterpret_as_int64())
  }
  for target in node.labelled_by() {
    a11y_relation(RELATION_LABELLED, target.to_u64().reinterpret_as_int64())
  }
  // 分组的说明本来就是里面的子元素，不挂第二遍
  if !@a11y.is_container(role) {
    for target in node.described_by() {
      a11y_relation(RELATION_DESCRIBED, target.to_u64().reinterpret_as_int64())
    }
  }
  if is_range(role) {
    if node.numeric_value() is Some(current) {
      a11y_range(
        node.min_numeric_value().unwrap_or(0.0),
        node.max_numeric_value().unwrap_or(100.0),
        current,
      )
    }
  }
  if @a11y.is_text_input(role) && node.text_selection() is Some(selection) {
    a11y_selection(
      utf16_offset(value, selection.anchor.character_index),
      utf16_offset(value, selection.focus.character_index),
    )
  }
  let position = node.position_in_set().unwrap_or(-1)
  let size = node.size_of_set().unwrap_or(-1)
  let rows = if is_collection(role) {
    node.row_count().unwrap_or(-1)
  } else {
    -1
  }
  let columns = if is_collection(role) {
    node.column_count().unwrap_or(-1)
  } else {
    -1
  }
  let row = node.row_index().unwrap_or(-1)
  let column = node.column_index().unwrap_or(-1)
  if position >= 0 || rows >= 0 || row >= 0 || column >= 0 {
    a11y_collection(
      rows,
      columns,
      row,
      column,
      node.row_span().unwrap_or(1),
      node.column_span().unwrap_or(1),
      position,
      size,
    )
  }
}

///|
fn publish(event : @ui.AccessibilityEvent) -> Unit {
  match event {
    Tree(update) => {
      a11y_begin(
        update.tree() is Some(_),
        update.focus().to_u64().reinterpret_as_int64(),
      )
      for entry in update.nodes() {
        publish_node(entry.id(), entry.node())
      }
      a11y_end()
    }
    Announcement(text, politeness) =>
      a11y_announce(text, politeness is Assertive)
  }
}

///|
fn request(
  action : @ui.AccessAction,
  id : @ui.NodeId,
  data? : @ui.ActionData,
) -> Bool {
  let request = @ui.ActionRequest(action, @accesskit.TreeId::root(), id)
  if data is Some(data) {
    request.set_data(data)
  }
  @mobile.accessibility_perform(request)
}

///|
/// 读屏发来的 ArkUI 动作。`text` 是设值的文字，`first`、`second` 是选区或光标位置
/// （UTF-16 偏移）。C 在 UI 线程调用，返回有没有元素处理。
fn perform(
  identifier : Int64,
  action : Int32,
  text : String,
  first : Int32,
  second : Int32,
) -> Bool {
  let id = @ui.NodeId::from_u64(identifier.reinterpret_as_uint64())
  guard @mobile.accessibility_node(id) is Some(node) else { return false }
  let role = node.role()
  match action {
    ACT_CLICK =>
      if node.supports_action(Click) {
        request(Click, id)
      } else if node.supports_action(Focus) && @a11y.is_text_input(role) {
        request(Focus, id)
      } else if node.supports_action(Expand) && node.is_expanded() != Some(true) {
        request(Expand, id)
      } else if node.supports_action(Collapse) {
        request(Collapse, id)
      } else {
        false
      }
    ACT_LONG_CLICK => request(ShowContextMenu, id)
    // 读屏自己的焦点和键盘焦点是两回事，不移动键盘焦点；只把读屏落到的节点滚进可见范围
    ACT_GAIN_FOCUS => {
      ignore(request(ScrollIntoView, id))
      true
    }
    ACT_CLEAR_FOCUS => true
    ACT_SCROLL_FORWARD =>
      if node.supports_action(ScrollDown) {
        request(ScrollDown, id, data=ScrollUnit(Page))
      } else if node.supports_action(ScrollRight) {
        request(ScrollRight, id, data=ScrollUnit(Page))
      } else {
        request(Increment, id)
      }
    ACT_SCROLL_BACKWARD =>
      if node.supports_action(ScrollUp) {
        request(ScrollUp, id, data=ScrollUnit(Page))
      } else if node.supports_action(ScrollLeft) {
        request(ScrollLeft, id, data=ScrollUnit(Page))
      } else {
        request(Decrement, id)
      }
    ACT_SET_TEXT => request(SetValue, id, data=Value(text))
    ACT_SELECT_TEXT | ACT_SET_CURSOR => {
      // 选区的位置指向文本框里放文字的 TextRun 子节点，序号按字形簇
      let value = node.value().unwrap_or("")
      let mut run = None
      for child in node.children() {
        if @mobile.accessibility_node(child) is Some(candidate) &&
          candidate.role() == TextRun {
          run = Some(child)
          break
        }
      }
      guard run is Some(run) else { return false }
      let anchor = cluster_index(value, first)
      let focus = if action == ACT_SET_CURSOR {
        anchor
      } else {
        cluster_index(value, second)
      }
      request(
        SetTextSelection,
        id,
        data=SetTextSelection(
          @ui.TextSelection(
            @ui.TextPosition(run, anchor),
            @ui.TextPosition(run, focus),
          ),
        ),
      )
    }
    _ => false
  }
}
