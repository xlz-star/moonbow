// 读屏：把 `Window::observe_accessibility` 的树更新翻译成 NSAccessibility 的角色和属性，序列化
// 成 JSON 交给 `macos_accessibility.c`；读屏发来的动作翻译回 `ActionRequest`。
//
// 角色对照见 `docs/accessibility.md` 的“角色对照表”，整体接入方式见 `docs/host-macos.md`。
// 这个文件只有纯函数，不碰 AppKit，所以角色映射和 JSON 都有单元测试。

///|
/// AccessKit 角色对应的 NSAccessibility 角色和子角色（没有子角色是空串）。
fn ax_role(role : @ui.Role) -> (String, String) {
  match role {
    Button | DefaultButton => ("AXButton", "")
    CheckBox => ("AXCheckBox", "")
    Switch => ("AXCheckBox", "AXSwitch")
    RadioButton => ("AXRadioButton", "")
    Slider => ("AXSlider", "")
    ProgressIndicator | Meter => ("AXProgressIndicator", "")
    SpinButton => ("AXIncrementor", "")
    TextInput
    | EmailInput
    | NumberInput
    | UrlInput
    | PhoneNumberInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput => ("AXTextField", "")
    SearchInput => ("AXTextField", "AXSearchField")
    PasswordInput => ("AXTextField", "AXSecureTextField")
    MultilineTextInput => ("AXTextArea", "")
    Link => ("AXLink", "")
    Heading => ("AXHeading", "")
    Image
    | SvgRoot
    | Canvas
    | GraphicsObject
    | GraphicsSymbol
    | GraphicsDocument => ("AXImage", "")
    Label | TextRun | Paragraph | Caption => ("AXStaticText", "")
    List | ListBox | Feed => ("AXList", "")
    ComboBox | EditableComboBox => ("AXPopUpButton", "")
    Menu | MenuListPopup => ("AXMenu", "")
    MenuBar => ("AXMenuBar", "")
    MenuItem | MenuListOption | MenuItemCheckBox | MenuItemRadio =>
      ("AXMenuItem", "")
    Table | Grid | TreeGrid => ("AXTable", "")
    Row => ("AXRow", "")
    Cell | GridCell | ColumnHeader | RowHeader => ("AXCell", "")
    Tree => ("AXOutline", "")
    TreeItem => ("AXRow", "AXOutlineRow")
    TabList => ("AXTabGroup", "")
    Tab => ("AXRadioButton", "AXTabButton")
    ScrollView => ("AXScrollArea", "")
    ScrollBar => ("AXScrollBar", "")
    Splitter => ("AXSplitter", "")
    Toolbar => ("AXToolbar", "")
    Tooltip => ("AXHelpTag", "")
    Dialog | AlertDialog => ("AXGroup", "AXApplicationDialog")
    Status | Alert | Log | Timer | Marquee => ("AXGroup", "AXApplicationStatus")
    _ => ("AXGroup", "")
  }
}

///|
/// 名字放在 AXTitle 的角色（按钮一类，名字就是它的文字）；其余的名字放在 AXDescription。
fn ax_title_role(role : @ui.Role) -> Bool {
  match role {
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
    | MenuListOption
    | Heading => true
    _ => false
  }
}

///|
fn ax_is_text_input(role : @ui.Role) -> Bool {
  match role {
    TextInput
    | EmailInput
    | NumberInput
    | UrlInput
    | PhoneNumberInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput
    | SearchInput
    | PasswordInput
    | MultilineTextInput => true
    _ => false
  }
}

///|
/// 按节点属性定 AX 角色：弹出菜单（列表）的按钮是菜单（弹出）按钮，可切换的按钮是开关式
/// 复选框，不定进度是忙碌指示器；其余按角色。
fn ax_node_role(node : @ui.Node) -> (String, String) {
  match (node.role(), node.has_popup(), node.toggled()) {
    (Button | DefaultButton, Some(Menu), _) => ("AXMenuButton", "")
    (Button | DefaultButton, Some(Listbox), _) => ("AXPopUpButton", "")
    (Button | DefaultButton, None, Some(_)) => ("AXCheckBox", "AXToggle")
    (ProgressIndicator | Meter, _, _) if node.is_busy() &&
      node.numeric_value() is None => ("AXBusyIndicator", "")
    (RadioGroup, _, _) => ("AXRadioGroup", "")
    (role, _, _) => ax_role(role)
  }
}

///|
fn ax_is_menu_item(role : @ui.Role) -> Bool {
  role is (MenuItem | MenuItemCheckBox | MenuItemRadio | MenuListOption)
}

///|
/// NSAccessibility 没有原生属性、要用文字读出来的状态。展开（`AXExpanded` /
/// `AXDisclosing`）、必填、排序、勾选值、单选和标签的序号由系统处理。
fn ax_wants_word(node : @ui.Node, ax : String, state : @a11y.State) -> Bool {
  let role = node.role()
  match state {
    Current | Multiselectable | ReadOnly | Invalid => true
    // 菜单项的 `AXValue` 读屏不念
    Checked => ax_is_menu_item(role) && node.toggled() is Some(True)
    Popup => ax != "AXMenuButton" && ax != "AXPopUpButton"
    Level => !(role is (Heading | TreeItem))
    Position => !(ax_is_menu_item(role) || role is (RadioButton | Tab))
    Busy => ax != "AXBusyIndicator"
    Mixed => ax_is_menu_item(role)
    Expanded | Required | Sort => false
  }
}

///|
/// 节点里引用别的节点的编号列表。
fn ax_ids(ids : Array[@ui.NodeId]) -> Json {
  Json::array(ids.map(id => Json::string(id.to_u64().to_string())))
}

///|
fn ax_node_json(id : @ui.NodeId, node : @ui.Node, words : @a11y.Words) -> Json {
  let role = node.role()
  let (ax, subrole) = ax_node_role(node)
  let obj : Map[String, Json] = {
    "id": Json::string(id.to_u64().to_string()),
    "role": Json::string(ax),
    "enabled": Json::boolean(!node.is_disabled()),
    // 文本框里的 TextRun 只是文字的载体，值已经放在文本框上，不单独成为读屏元素
    "hidden": Json::boolean(node.is_hidden() || role is TextRun),
  }
  if !subrole.is_empty() {
    obj["subrole"] = Json::string(subrole)
  }
  // 值：勾选三态、数值、标题级别、文字
  let mut value : Json? = None
  if node.toggled() is Some(toggled) {
    if !ax_is_menu_item(role) {
      value = Some(
        Json::number(
          match toggled {
            False => 0.0
            True => 1.0
            Mixed => 2.0
          },
        ),
      )
    }
  } else if node.numeric_value() is Some(number) {
    value = Some(Json::number(number))
  } else if role is Heading && node.level() is Some(level) {
    value = Some(Json::number(level.to_double()))
  } else if node.value() is Some(text) {
    value = Some(Json::string(text))
  } else if ax_is_text_input(role) {
    value = Some(Json::string(""))
  }
  // 状态词接在名字后面（静态文字接在值后面），这是 VoiceOver 一定会念的地方
  let spoken = @a11y.state_words(node, words, state => {
    ax_wants_word(node, ax, state)
  })
  if node.state_description() is Some(state) && !state.is_empty() {
    if value is Some(_) {
      obj["valuedesc"] = Json::string(state)
    } else {
      spoken.push(state)
    }
  }
  let mut name = node.label().unwrap_or("")
  if !spoken.is_empty() {
    let suffix = spoken.join(", ")
    if ax == "AXStaticText" && value is Some(String(text)) {
      value = Some(
        Json::string(
          if text.is_empty() {
            suffix
          } else {
            "\{text}, \{suffix}"
          },
        ),
      )
    } else if name.is_empty() {
      name = suffix
    } else {
      name = "\{name}, \{suffix}"
    }
  }
  if !name.is_empty() {
    obj[if ax_title_role(role) { "title" } else { "label" }] = Json::string(
      name,
    )
  }
  if value is Some(value) {
    obj["value"] = value
  }
  if node.min_numeric_value() is Some(min) {
    obj["min"] = Json::number(min)
  }
  if node.max_numeric_value() is Some(max) {
    obj["max"] = Json::number(max)
  }
  // 说明：悬停提示优先，其次是说明文字（和排序方向、状态词重复的不再念）
  if node.sort_direction() is Some(direction) {
    spoken.push(@a11y.sort_word(direction, words))
    obj["sort"] = Json::number(
      match direction {
        Ascending => 1.0
        Descending => 2.0
        Other => 0.0
      },
    )
  }
  if node.tooltip() is Some(tip) && !tip.is_empty() {
    obj["help"] = Json::string(tip)
  } else if @a11y.description_without(node, spoken) is Some(description) {
    obj["help"] = Json::string(description)
  }
  if node.placeholder() is Some(placeholder) {
    obj["placeholder"] = Json::string(placeholder)
  }
  if node.url() is Some(url) {
    obj["url"] = Json::string(url)
  }
  if node.is_selected() is Some(true) {
    obj["selected"] = Json::boolean(true)
  }
  if node.is_expanded() is Some(expanded) {
    obj["expanded"] = Json::boolean(expanded)
  }
  if node.is_required() {
    obj["required"] = Json::boolean(true)
  }
  if node.is_read_only() {
    obj["readOnly"] = Json::boolean(true)
  }
  if node.is_modal() {
    obj["modal"] = Json::boolean(true)
  }
  if role is TreeItem {
    obj["outline"] = Json::boolean(true)
    if node.level() is Some(level) {
      // 节点的层级从 1 数，`AXDisclosureLevel` 从 0 数
      obj["level"] = Json::number((level - 1).to_double())
    }
  }
  if node.row_count() is Some(rows) {
    obj["rows"] = Json::number(rows.to_double())
  }
  if node.column_count() is Some(columns) {
    obj["columns"] = Json::number(columns.to_double())
  }
  match (node.row_index(), node.column_index()) {
    (Some(row), Some(column)) =>
      obj["cell"] = Json::array(
        [
          row,
          column,
          node.row_span().unwrap_or(1),
          node.column_span().unwrap_or(1),
        ].map(n => Json::number(n.to_double())),
      )
    (Some(row), None) => obj["index"] = Json::number(row.to_double())
    _ => ()
  }
  if node.orientation() is Some(orientation) {
    obj["orientation"] = Json::number(
      match orientation {
        Horizontal => 1.0
        Vertical => 2.0
      },
    )
  }
  if node.bounds() is Some(rect) {
    obj["frame"] = Json::array([
      Json::number(rect.min_x()),
      Json::number(rect.min_y()),
      Json::number(rect.width()),
      Json::number(rect.height()),
    ])
  }
  // 关系：名字、说明来自的节点在宿主里查询时解析；分组的说明文字本来就是里面的子元素
  let labelled = node.labelled_by()
  if !labelled.is_empty() {
    obj["lb"] = ax_ids(labelled)
  }
  let described = node.described_by()
  if !described.is_empty() && !@a11y.is_container(role) {
    obj["db"] = ax_ids(described)
  }
  let controls = node.controls()
  if !controls.is_empty() {
    obj["controls"] = ax_ids(controls)
  }
  let actions = []
  for action in @ui.node_actions(node) {
    match action {
      Click => actions.push(Json::string("press"))
      Increment => actions.push(Json::string("increment"))
      Decrement => actions.push(Json::string("decrement"))
      ShowContextMenu => actions.push(Json::string("show_menu"))
      ScrollIntoView => actions.push(Json::string("scroll_to_visible"))
      _ => ()
    }
  }
  let custom = []
  for action in node.custom_actions() {
    if action.id == @ui.access_dismiss_action_id {
      actions.push(Json::string("cancel"))
    } else {
      custom.push(
        Json::array([
          Json::number(action.id.to_double()),
          Json::string(action.description),
        ]),
      )
    }
  }
  if !custom.is_empty() {
    obj["custom"] = Json::array(custom)
  }
  obj["actions"] = Json::array(actions)
  // 子节点列表原样发出，隐藏的由宿主在查询时跳过
  obj["children"] = ax_ids(node.children())
  Json::object(obj)
}

///|
/// 树更新的 JSON：`full` 为真时整棵树替换，否则只更新列出的节点。状态词用 `words` 的语言。
fn ax_update_json(update : @ui.TreeUpdate, words : @a11y.Words) -> String {
  let nodes = []
  for entry in update.nodes() {
    let node = entry.node()
    // 节点按更新里的顺序发，宿主按编号合并
    nodes.push(ax_node_json(entry.id(), node, words))
  }
  Json::object({
    "root": Json::string("0"),
    "focus": Json::string(update.focus().to_u64().to_string()),
    "full": Json::boolean(update.tree() is Some(_)),
    "nodes": Json::array(nodes),
  }).stringify()
}

///|
/// 读屏动作编码，和 `macos_accessibility.c` 里的 `MB_AX_*` 一致。
fn ax_perform(
  window : @ui.Window,
  node : UInt64,
  code : Int32,
  number : Double,
  text : String,
) -> Bool {
  let id = @ui.NodeId::from_u64(node)
  match code {
    0 => window.perform_accessibility_action(id, Click)
    1 => window.perform_accessibility_action(id, Focus)
    2 => window.perform_accessibility_action(id, Increment)
    3 => window.perform_accessibility_action(id, Decrement)
    4 =>
      window.perform_accessibility_action(
        id,
        SetValue,
        data=NumericValue(number),
      )
    5 => window.perform_accessibility_action(id, SetValue, data=Value(text))
    6 => window.perform_accessibility_action(id, ShowContextMenu)
    // AXCancel：先找最上层可关闭的弹层；没有就当成对节点自己的关闭
    7 => window.dismiss_accessibility()
    8 => window.perform_accessibility_action(id, ScrollIntoView)
    9 => window.perform_accessibility_action(id, Expand)
    10 => window.perform_accessibility_action(id, Collapse)
    // 自定义动作：`number` 是动作编号
    11 =>
      window.perform_accessibility_action(
        id,
        CustomAction,
        data=CustomAction(number.to_int()),
      )
    _ => false
  }
}
