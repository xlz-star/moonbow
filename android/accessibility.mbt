// Android 读屏：把框架的语义树翻译成宿主 `GPUIAccessibility.java` 能直接填
// `AccessibilityNodeInfo` 的 JSON，再把 `AccessibilityNodeProvider.performAction`
// 发来的动作换回 `ActionRequest`。协议见 `docs/accessibility.md`，Android 一侧的
// 做法见 `docs/host-android.md`。
//
// 只在系统开启了无障碍服务（TalkBack、UiAutomation 等）时才订阅；没有订阅者的窗口里
// 不生成任何语义数据。

///|
#borrow(json)
extern "C" fn accessibility_update(json : String) -> Unit = "gpui_android_accessibility_update"

///|
#borrow(text)
extern "C" fn accessibility_announce(text : String, assertive : Bool) -> Unit = "gpui_android_accessibility_announce"

///|
/// 窗口在 `init` 回调里才有；读屏可能早于首帧开启，所以先记下开关。
priv struct Access {
  mut window : @ui.Window?
  mut wanted : Bool
}

///|
let access : Access = { window: None, wanted: false, }

///|
/// 登记出口。`run` 在启动时调用一次。
fn setup_accessibility() -> Unit {
  @mobile.set_accessibility_sink(event => {
    match event {
      Tree(update) => accessibility_update(tree_json(update).stringify())
      Announcement(text, politeness) =>
        accessibility_announce(text, politeness is Assertive)
    }
  })
}

///|
/// 首帧 `init` 之前窗口还不存在，由 `run` 包装的 `init` 调用。
fn attach_accessibility(window : @ui.Window) -> Unit {
  access.window = Some(window)
  if access.wanted {
    // 实时区域由 Android 自己处理（`setLiveRegion`），不需要框架补公告
    @mobile.accessibility_set_active(true)
  }
}

///|
// 动作和状态位，和 `GPUIAccessibility.java` 的常量一一对应。
const ACT_CLICK : Int32 = 1

///|
const ACT_FOCUS : Int32 = 2

///|
const ACT_BLUR : Int32 = 4

///|
const ACT_COLLAPSE : Int32 = 8

///|
const ACT_EXPAND : Int32 = 16

///|
const ACT_DECREMENT : Int32 = 32

///|
const ACT_INCREMENT : Int32 = 64

///|
const ACT_SCROLL_DOWN : Int32 = 128

///|
const ACT_SCROLL_LEFT : Int32 = 256

///|
const ACT_SCROLL_RIGHT : Int32 = 512

///|
const ACT_SCROLL_UP : Int32 = 1024

///|
const ACT_SCROLL_INTO_VIEW : Int32 = 2048

///|
const ACT_SET_SCROLL_OFFSET : Int32 = 4096

///|
const ACT_SET_TEXT_SELECTION : Int32 = 8192

///|
const ACT_SET_VALUE : Int32 = 16384

///|
const ACT_SHOW_CONTEXT_MENU : Int32 = 32768

///|
const ACT_REPLACE_SELECTED_TEXT : Int32 = 65536

///|
const ACT_SHOW_TOOLTIP : Int32 = 131072

///|
const ACT_HIDE_TOOLTIP : Int32 = 262144

///|
/// 宿主发来的动作编号（`access` 入口的 `action`）：2 的幂对应上面的位，自定义动作是 -1。
const CUSTOM_ACTION : Int32 = -1

///|
fn action_bit(action : @ui.AccessAction) -> Int32 {
  match action {
    Click => ACT_CLICK
    Focus => ACT_FOCUS
    Blur => ACT_BLUR
    Collapse => ACT_COLLAPSE
    Expand => ACT_EXPAND
    Decrement => ACT_DECREMENT
    Increment => ACT_INCREMENT
    ScrollDown => ACT_SCROLL_DOWN
    ScrollLeft => ACT_SCROLL_LEFT
    ScrollRight => ACT_SCROLL_RIGHT
    ScrollUp => ACT_SCROLL_UP
    ScrollIntoView => ACT_SCROLL_INTO_VIEW
    SetScrollOffset => ACT_SET_SCROLL_OFFSET
    SetTextSelection => ACT_SET_TEXT_SELECTION
    SetValue => ACT_SET_VALUE
    ShowContextMenu => ACT_SHOW_CONTEXT_MENU
    ReplaceSelectedText => ACT_REPLACE_SELECTED_TEXT
    ShowTooltip => ACT_SHOW_TOOLTIP
    HideTooltip => ACT_HIDE_TOOLTIP
    _ => 0
  }
}

///|
// 状态位。
const F_DISABLED : Int32 = 1

///|
const F_SELECTED : Int32 = 2

///|
const F_HIDDEN : Int32 = 4

///|
const F_CLIPS : Int32 = 8

///|
const F_READ_ONLY : Int32 = 16

///|
const F_REQUIRED : Int32 = 32

///|
const F_INVALID : Int32 = 64

///|
const F_BUSY : Int32 = 128

///|
const F_PASSWORD : Int32 = 256

///|
const F_MULTILINE : Int32 = 512

///|
const F_EDITABLE : Int32 = 1024

///|
const F_HEADING : Int32 = 2048

///|
const F_MODAL : Int32 = 4096

///|
const F_LIVE_ATOMIC : Int32 = 8192

///|
const F_DIALOG : Int32 = 16384

///|
const F_SELECTABLE : Int32 = 32768

///|
/// 文本框里放文字的 `TextRun` 子节点：值已经在文本框上，读屏不再单独出现它。
const F_TEXT_RUN : Int32 = 65536

///|
const F_MULTISELECTABLE : Int32 = 131072

///|
/// 表格的行头、列头单元格。
const F_CELL_HEADER : Int32 = 262144

///|
/// 角色对应的 Android 控件类名：读屏用它读出“按钮”“复选框”等控件类型。
fn class_of(role : @ui.Role) -> String {
  match role {
    Button | DefaultButton | DisclosureTriangle | Tab => "android.widget.Button"
    CheckBox | MenuItemCheckBox => "android.widget.CheckBox"
    RadioButton | MenuItemRadio => "android.widget.RadioButton"
    Switch => "android.widget.Switch"
    Slider | SpinButton => "android.widget.SeekBar"
    ProgressIndicator | Meter => "android.widget.ProgressBar"
    TextInput
    | MultilineTextInput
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
    | UrlInput => "android.widget.EditText"
    Image | SvgRoot | GraphicsSymbol => "android.widget.ImageView"
    ComboBox | EditableComboBox => "android.widget.Spinner"
    List | ListBox | Menu | MenuBar | MenuListPopup | Feed | Tree | ListGrid =>
      "android.widget.ListView"
    Table | Grid | TreeGrid => "android.widget.GridView"
    ScrollView => "android.widget.ScrollView"
    TabList => "android.widget.TabWidget"
    Toolbar => "android.widget.Toolbar"
    Dialog | AlertDialog => "android.app.Dialog"
    Label
    | TextRun
    | Link
    | Heading
    | Paragraph
    | MenuItem
    | MenuListOption
    | ListBoxOption
    | Caption
    | Legend
    | Status
    | Alert
    | Tooltip
    | Cell
    | GridCell
    | RowHeader
    | ColumnHeader
    | Abbr
    | Time
    | Timer
    | Code
    | Emphasis
    | Strong
    | Mark
    | TreeItem => "android.widget.TextView"
    _ => "android.view.View"
  }
}

///|
/// 节点的控件类名。有增减动作的节点不论角色都当作 `SeekBar`，TalkBack 才给上下调节的手势；
/// 能滚动的除外（向前、向后是翻页）。
fn node_class(node : @ui.Node) -> String {
  let role = node.role()
  if @a11y.adjustable(node) &&
    !@a11y.is_text_input(role) &&
    !(node.supports_action(ScrollUp) ||
    node.supports_action(ScrollDown) ||
    node.supports_action(ScrollLeft) ||
    node.supports_action(ScrollRight)) {
    "android.widget.SeekBar"
  } else {
    class_of(role)
  }
}

///|
/// `AccessibilityNodeInfo` 的状态描述：Android 没有原生字段的状态，加上节点自己的状态描述
/// 和当值用的 `value`。TalkBack 见到状态描述就不再念勾选状态，所以描述非空时勾选状态要一起
/// 写进去。必填另外放在 `rq` 里（API 36 起有原生字段）。
fn state_text(
  node : @ui.Node,
  words : @a11y.Words,
  class_name : String,
) -> String? {
  let role = node.role()
  // 没有名字也没有值、里面还有别的节点的容器：状态没有主语，“menu pop-up”这类词单独念出来只是噪声
  let named = @a11y.is_text_input(role) ||
    node.label() is Some(_) ||
    node.description() is Some(_) ||
    node.value() is Some(_) ||
    node.children().is_empty()
  let parts = @a11y.state_words(node, words, state => {
    match state {
      // 必填也写进状态描述：这版 TalkBack 不念 API 36 的原生必填标记
      Current | Level | Busy | Invalid | ReadOnly | Sort | Mixed | Required =>
        true
      // 下拉框本来就读作下拉列表
      Popup => named && class_name != "android.widget.Spinner"
      // 有展开、收起动作时 TalkBack 从动作念出展开状态
      Expanded =>
        !node.supports_action(Expand) && !node.supports_action(Collapse)
      // `CollectionItemInfo`、`CollectionInfo`、`setChecked` 有原生字段
      Position | Multiselectable | Checked => false
    }
  })
  let out = []
  if node.state_description() is Some(state) && !state.is_empty() {
    out.push(state)
  }
  // 有名字（或图片）时值是状态；否则值就是这个元素的文字
  if !@a11y.is_text_input(role) &&
    (
      node.label() is Some(_) ||
      node.description() is Some(_) ||
      class_name == "android.widget.ImageView"
    ) &&
    node.value() is Some(value) &&
    !value.is_empty() {
    out.push(value)
  }
  out.append(parts)
  match node.toggled() {
    Some(True) | Some(False) if !out.is_empty() =>
      out.insert(
        0,
        @a11y.toggle_word(role, node.toggled() is Some(True), words),
      )
    _ => ()
  }
  if out.is_empty() {
    None
  } else {
    Some(out.join(", "))
  }
}

///|
fn num(value : Double) -> Json {
  Json::number(value)
}

///|
fn int_json(value : Int32) -> Json {
  Json::number(value.to_double())
}

///|
fn id_json(id : @ui.NodeId) -> Json {
  // 64 位编号放进 JSON 数字会丢精度，用十进制字符串
  Json::string(id.to_u64().to_string())
}

///|
fn utf8_width(code : Int32) -> Int32 {
  if code < 0x80 {
    1
  } else if code < 0x800 {
    2
  } else if code < 0x10000 {
    3
  } else {
    4
  }
}

///|
/// 文字运行节点（`TextRun`）里各字形簇边界的 UTF-16 偏移，含 0 和文本长度。节点的
/// `character_lengths` 是每个字形簇的 UTF-8 字节数，选区的位置是字形簇序号。
fn cluster_offsets(run : @ui.Node) -> Array[Int32] {
  let text = run.value().unwrap_or("")
  let lengths = run.character_lengths()
  let offsets = [0]
  if lengths.is_empty() {
    return offsets
  }
  let mut utf8 = 0
  let mut utf16 = 0
  let mut k = 0
  let mut target = lengths[0]
  for c in text {
    let code = c.to_int()
    utf8 += utf8_width(code)
    utf16 += if code >= 0x10000 { 2 } else { 1 }
    if utf8 == target {
      offsets.push(utf16)
      k += 1
      if k >= lengths.length() {
        break
      }
      target += lengths[k]
    }
  }
  offsets
}

///|
/// 文本框的选区换成 UTF-16 偏移（`EditText` 的选区单位）。
fn utf16_selection(window : @ui.Window, node : @ui.Node) -> (Int32, Int32)? {
  guard node.text_selection() is Some(selection) else { return None }
  guard window.accessibility_node(selection.anchor.node) is Some(run) else {
    return None
  }
  let offsets = cluster_offsets(run)
  let at = (p : @ui.TextPosition) => {
    offsets[p.character_index.clamp(min=0, max=offsets.length() - 1)]
  }
  Some((at(selection.anchor), at(selection.focus)))
}

///|
/// 一个节点的 JSON。键名很短，含义见 `GPUIAccessibility.java` 的 `Node::apply`。
fn node_json(
  window : @ui.Window,
  words : @a11y.Words,
  id : @ui.NodeId,
  node : @ui.Node,
) -> Json {
  let o : Map[String, Json] = Map([])
  let role = node.role()
  let class_name = node_class(node)
  o["i"] = id_json(id)
  o["k"] = Json::string(class_name)
  if node.bounds() is Some(r) {
    o["b"] = Json::array([num(r.x0), num(r.y0), num(r.x1), num(r.y1)])
  }
  let children = node.children()
  if !children.is_empty() {
    o["c"] = Json::array(children.map(id_json))
  }
  if node.label() is Some(label) {
    o["n"] = Json::string(label)
  }
  if node.value() is Some(value) {
    o["v"] = Json::string(value)
  }
  // kit 给排序表头写的同义说明并进状态描述，不再念第二遍
  let spoken = match node.sort_direction() {
    Some(direction) => [@a11y.sort_word(direction, words)]
    None => []
  }
  if @a11y.description_without(node, spoken) is Some(description) {
    o["d"] = Json::string(description)
  }
  if node.tooltip() is Some(tooltip) {
    o["h"] = Json::string(tooltip)
  }
  if node.placeholder() is Some(placeholder) {
    o["p"] = Json::string(placeholder)
  }
  if state_text(node, words, class_name) is Some(state) {
    o["sd"] = Json::string(state)
  }
  if node.role_description() is Some(description) {
    o["rd"] = Json::string(description)
  }
  if node.has_popup() is Some(_) {
    o["pop"] = int_json(1)
  }
  // 树：集合信息标成层级结构
  match role {
    Tree | TreeGrid => o["hi"] = int_json(1)
    _ => ()
  }
  // 说明来自的节点（错误文字）：分组的说明本来就是里面的子元素，不挂第二遍
  let described = node.described_by()
  if !described.is_empty() && !@a11y.is_container(role) {
    o["db"] = Json::array(described.map(id_json))
  }
  let mut flags = 0
  if node.is_disabled() {
    flags = flags | F_DISABLED
  }
  if node.is_selected() is Some(selected) {
    flags = flags | F_SELECTABLE
    if selected {
      flags = flags | F_SELECTED
    }
  }
  if node.is_hidden() {
    flags = flags | F_HIDDEN
  }
  if node.clips_children() {
    flags = flags | F_CLIPS
  }
  if node.is_read_only() {
    flags = flags | F_READ_ONLY
  }
  if node.is_required() {
    flags = flags | F_REQUIRED
  }
  if node.is_multiselectable() {
    flags = flags | F_MULTISELECTABLE
  }
  if node.invalid() is Some(_) {
    flags = flags | F_INVALID
  }
  if node.is_busy() {
    flags = flags | F_BUSY
  }
  if node.is_modal() {
    flags = flags | F_MODAL
  }
  if node.is_live_atomic() {
    flags = flags | F_LIVE_ATOMIC
  }
  match role {
    PasswordInput => flags = flags | F_PASSWORD
    MultilineTextInput => flags = flags | F_MULTILINE
    Heading => flags = flags | F_HEADING
    ColumnHeader | RowHeader => flags = flags | F_CELL_HEADER
    TextRun => flags = flags | F_TEXT_RUN
    Dialog | AlertDialog => flags = flags | F_DIALOG
    _ => ()
  }
  if @a11y.is_text_input(role) && !node.is_read_only() {
    flags = flags | F_EDITABLE
  }
  if flags != 0 {
    o["f"] = int_json(flags)
  }
  let mut actions = 0
  for action in @ui.node_actions(node) {
    actions = actions | action_bit(action)
  }
  // 只给和当前状态相反的展开、收起动作，TalkBack 据此念“已展开 / 已收起”
  match node.is_expanded() {
    Some(true) => actions = actions & ACT_EXPAND.lnot()
    Some(false) => actions = actions & ACT_COLLAPSE.lnot()
    None => ()
  }
  if actions != 0 {
    o["a"] = int_json(actions)
  }
  let custom = node.custom_actions()
  if !custom.is_empty() {
    o["ca"] = Json::array(
      custom.map(c => Json::array([int_json(c.id), Json::string(c.description)])),
    )
  }
  match node.toggled() {
    Some(False) => o["tg"] = int_json(0)
    Some(True) => o["tg"] = int_json(1)
    Some(Mixed) => o["tg"] = int_json(2)
    None => ()
  }
  match node.is_expanded() {
    Some(true) => o["ex"] = int_json(1)
    Some(false) => o["ex"] = int_json(2)
    None => ()
  }
  match node.live() {
    Some(Polite) => o["lv"] = int_json(1)
    Some(Assertive) => o["lv"] = int_json(2)
    _ => ()
  }
  if node.numeric_value() is Some(current) {
    o["rg"] = Json::array([
      num(node.min_numeric_value().unwrap_or(0.0)),
      num(node.max_numeric_value().unwrap_or(100.0)),
      num(current),
    ])
  }
  if node.scroll_x() is Some(_) || node.scroll_y() is Some(_) {
    o["sc"] = Json::array([
      num(node.scroll_x().unwrap_or(0.0)),
      num(node.scroll_x_max().unwrap_or(0.0)),
      num(node.scroll_y().unwrap_or(0.0)),
      num(node.scroll_y_max().unwrap_or(0.0)),
    ])
  }
  if @a11y.is_text_input(role) {
    if utf16_selection(window, node) is Some((start, end)) {
      o["sel"] = Json::array([int_json(start), int_json(end)])
    }
  }
  if node.level() is Some(level) {
    o["lvl"] = int_json(level)
  }
  if node.position_in_set() is Some(position) &&
    node.size_of_set() is Some(size) {
    o["pos"] = Json::array([int_json(position), int_json(size)])
  }
  if node.row_count() is Some(rows) {
    o["tb"] = Json::array([
      int_json(rows),
      int_json(node.column_count().unwrap_or(0)),
    ])
  }
  if node.row_index() is Some(row) {
    o["ce"] = Json::array([
      int_json(row),
      int_json(node.column_index().unwrap_or(0)),
      int_json(node.row_span().unwrap_or(1)),
      int_json(node.column_span().unwrap_or(1)),
    ])
  }
  let labelled = node.labelled_by()
  if !labelled.is_empty() {
    o["lb"] = Json::array(labelled.map(id_json))
  }
  Json::object(o)
}

///|
fn tree_json(update : @ui.TreeUpdate) -> Json {
  let window = access.window.unwrap()
  let words = @a11y.Words::of(window.locale())
  let o : Map[String, Json] = Map([])
  match update.tree() {
    Some(info) => {
      o["full"] = Json::boolean(true)
      o["root"] = id_json(info.root_id())
    }
    None => ()
  }
  o["focus"] = id_json(update.focus())
  o["nodes"] = Json::array(
    update.nodes().map(u => node_json(window, words, u.id(), u.node())),
  )
  Json::object(o)
}

///|
/// 读屏开关和动作的入口，`GPUIActivity.nativeAccessibility` 调用。
/// `op`：0 关闭，1 开启，2 执行动作，3 关闭手势。动作：`action` 是 `ACT_*` 位，自定义
/// 动作是 `CUSTOM_ACTION`（编号放在 `a`）；`a`、`b`、`text` 是动作的参数。
fn accessibility_entry(
  op : Int32,
  node : Int64,
  action : Int32,
  a : Double,
  b : Double,
  text : String,
) -> Bool {
  match op {
    0 => {
      access.wanted = false
      @mobile.accessibility_set_active(false)
      true
    }
    1 => {
      access.wanted = true
      // 窗口还没有（首帧之前）时，等 `init` 再订阅
      if access.window is Some(_) {
        @mobile.accessibility_set_active(true)
      }
      true
    }
    2 => perform_access_action(node, action, a, b, text)
    3 => @mobile.accessibility_dismiss()
    _ => false
  }
}

///|
fn perform_access_action(
  node : Int64,
  code : Int32,
  a : Double,
  b : Double,
  text : String,
) -> Bool {
  guard access.window is Some(window) else { return false }
  let id = @accesskit.NodeId::from_u64(node.reinterpret_as_uint64())
  let (action, data) : (@ui.AccessAction, @ui.ActionData?) = match code {
    ACT_CLICK => (Click, None)
    ACT_FOCUS => (Focus, None)
    ACT_BLUR => (Blur, None)
    ACT_COLLAPSE => (Collapse, None)
    ACT_EXPAND => (Expand, None)
    ACT_DECREMENT => (Decrement, None)
    ACT_INCREMENT => (Increment, None)
    ACT_SCROLL_DOWN => (ScrollDown, Some(ScrollUnit(unit_of(a))))
    ACT_SCROLL_LEFT => (ScrollLeft, Some(ScrollUnit(unit_of(a))))
    ACT_SCROLL_RIGHT => (ScrollRight, Some(ScrollUnit(unit_of(a))))
    ACT_SCROLL_UP => (ScrollUp, Some(ScrollUnit(unit_of(a))))
    ACT_SCROLL_INTO_VIEW => (ScrollIntoView, None)
    ACT_SET_SCROLL_OFFSET =>
      (SetScrollOffset, Some(SetScrollOffset(@accesskit.Point::Point(a, b))))
    ACT_SET_VALUE =>
      // b 为 1 时是数值（`ACTION_SET_PROGRESS`），否则是文字（`ACTION_SET_TEXT`）
      if b == 1.0 {
        (SetValue, Some(NumericValue(a)))
      } else {
        (SetValue, Some(Value(text)))
      }
    ACT_SHOW_CONTEXT_MENU => (ShowContextMenu, None)
    ACT_REPLACE_SELECTED_TEXT => (ReplaceSelectedText, Some(Value(text)))
    ACT_SET_TEXT_SELECTION =>
      match text_selection_data(window, id, a, b) {
        Some(data) => (SetTextSelection, Some(data))
        None => return false
      }
    ACT_SHOW_TOOLTIP => (ShowTooltip, None)
    ACT_HIDE_TOOLTIP => (HideTooltip, None)
    CUSTOM_ACTION => (CustomAction, Some(CustomAction(a.to_int())))
    _ => return false
  }
  let request = @ui.ActionRequest(action, @accesskit.TreeId::root(), id)
  if data is Some(data) {
    request.set_data(data)
  }
  @mobile.accessibility_perform(request)
}

///|
fn unit_of(page : Double) -> @accesskit.ScrollUnit {
  if page == 1.0 {
    Page
  } else {
    Item
  }
}

///|
/// 读屏给的 UTF-16 选区换成字形簇序号，放进 `TextRun` 子节点的位置里。
fn text_selection_data(
  window : @ui.Window,
  id : @ui.NodeId,
  start : Double,
  end : Double,
) -> @ui.ActionData? {
  guard window.accessibility_node(id) is Some(input) else { return None }
  let mut run : @ui.NodeId? = None
  for child in input.children() {
    if window.accessibility_node(child) is Some(node) && node.role() is TextRun {
      run = Some(child)
      break
    }
  }
  guard run is Some(run_id) else { return None }
  guard window.accessibility_node(run_id) is Some(run) else { return None }
  let offsets = cluster_offsets(run)
  let index = (offset : Double) => {
    let mut k = 0
    for i in 0..<offsets.length() {
      if offsets[i] <= offset.to_int() {
        k = i
      }
    }
    k
  }
  Some(
    SetTextSelection(
      @accesskit.TextSelection::TextSelection(
        @accesskit.TextPosition::TextPosition(run_id, index(start)),
        @accesskit.TextPosition::TextPosition(run_id, index(end)),
      ),
    ),
  )
}
