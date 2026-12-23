// iOS 读屏：语义节点到 UIKit 无障碍属性的映射，输出 `ios/accessibility.c` 读取的 JSON。
// 放在这里而不是 `ios` 包：`ios` 在桌面目标上链接不了，这里能在 macOS 上测。行为见
// `docs/host-ios.md`，对照表见 `docs/accessibility.md`。
//
// 节点编号是 64 位整数，JSON 里一律用十进制字符串，避免 NSJSONSerialization 的精度问题。

///|
/// `accessibilityTraits` 的位，和 `accessibility.c` 的 `GPUIA11yTrait` 一一对应。
const IOS_BUTTON : Int32 = 1

///|
const IOS_LINK : Int32 = 2

///|
const IOS_HEADER : Int32 = 4

///|
const IOS_IMAGE : Int32 = 8

///|
const IOS_STATIC : Int32 = 16

///|
const IOS_ADJUSTABLE : Int32 = 32

///|
const IOS_FREQUENT : Int32 = 64

///|
const IOS_SEARCH : Int32 = 128

///|
const IOS_TABBAR : Int32 = 256

///|
const IOS_SELECTED : Int32 = 512

///|
const IOS_NOT_ENABLED : Int32 = 1024

///|
/// `ToggleButton`（iOS 17 起）：值是 `"1"` / `"0"`。
const IOS_TOGGLE : Int32 = 2048

///|
/// 动作编号，和 `accessibility.c` 的 `GPUIA11yAction`、`ios/accessibility.mbt` 一一对应。
const IOS_ACT_CUSTOM : Int32 = 8

///|
const IOS_ACT_SHOW_CONTEXT_MENU : Int32 = 9

///|
const IOS_ACT_EXPAND : Int32 = 10

///|
const IOS_ACT_COLLAPSE : Int32 = 11

///|
/// 本身就是读屏焦点的角色：名字来自内容，子节点（如果还有）作为后面的兄弟元素。
fn ios_is_leaf(role : @ui.Role) -> Bool {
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
    | ListBoxOption
    | TreeItem
    | Slider
    | SpinButton
    | ScrollBar
    | ComboBox
    | EditableComboBox
    | Label
    | Image
    | Heading
    | ProgressIndicator
    | Meter
    | DisclosureTriangle
    | Cell
    | GridCell
    | ColumnHeader
    | RowHeader
    | Tooltip
    | Status
    | Alert
    | Caption
    | Legend
    | ColorWell
    | Splitter
    | Timer
    | Log
    | Marquee
    | Math
    | SvgRoot => true
    _ => @a11y.is_text_input(role)
  }
}

///|
/// 有子节点时是容器元素的角色：读屏进入时读分组名、列表项数。
fn ios_is_group(role : @ui.Role) -> Bool {
  match role {
    List
    | ListBox
    | ListItem
    | Table
    | Grid
    | Tree
    | TreeGrid
    | Row
    | RowGroup
    | Menu
    | MenuBar
    | TabList
    | RadioGroup
    | Toolbar
    | Group
    | Form
    | Dialog
    | AlertDialog
    | ScrollView
    | Navigation
    | Main
    | Region
    | Article
    | Feed
    | Document
    | Application
    | Banner
    | ContentInfo
    | Complementary
    | Search
    | Section
    | SectionHeader
    | SectionFooter
    | Header
    | Footer
    | TitleBar
    | MenuListPopup
    | TabPanel => true
    _ => false
  }
}

///|
fn ios_is_static(role : @ui.Role) -> Bool {
  role is (Label | Status | Alert | Caption | Legend | Tooltip | Timer | Log)
}

///|
fn ios_role_traits(role : @ui.Role) -> Int32 {
  match role {
    Button
    | DefaultButton
    | MenuItem
    | MenuItemCheckBox
    | MenuItemRadio
    | MenuListOption
    | ListBoxOption
    | TreeItem
    | DisclosureTriangle
    | ColorWell
    | ComboBox
    | CheckBox
    | RadioButton
    | Tab
    | Switch => IOS_BUTTON
    Link => IOS_LINK
    Heading => IOS_HEADER
    Image | SvgRoot => IOS_IMAGE
    Slider | SpinButton | ScrollBar => IOS_ADJUSTABLE
    ProgressIndicator | Meter => IOS_FREQUENT
    SearchInput => IOS_SEARCH
    TabList => IOS_TABBAR
    _ => if ios_is_static(role) { IOS_STATIC } else { 0 }
  }
}

///|
/// 数值控件没有自己的值文字时：滑块、进度读成百分比；步进器（字号 13）读数本身，百分比
/// 对它没有意义。范围退化时也读数本身。
fn ios_range_value(role : @ui.Role, node : @ui.Node) -> String? {
  guard node.numeric_value() is Some(current) else { return None }
  let low = node.min_numeric_value().unwrap_or(0.0)
  let high = node.max_numeric_value().unwrap_or(100.0)
  if high > low && !(role is SpinButton) {
    Some("\{((current - low) / (high - low) * 100.0).round().to_int()}%")
  } else if current == current.floor() {
    Some(current.to_int().to_string())
  } else {
    Some(current.to_string())
  }
}

///|
/// 非空的部分用逗号连起来。
fn ios_join(parts : Array[String?], more : Array[String]) -> String? {
  let out = []
  for part in parts {
    if part is Some(part) && !part.is_empty() {
      out.push(part)
    }
  }
  out.append(more)
  if out.is_empty() {
    None
  } else {
    Some(out.join(", "))
  }
}

///|
fn ios_ids(ids : Array[@ui.NodeId]) -> Json {
  Json::array(ids.map(id => Json::string(id.0.to_string())))
}

///|
fn ios_node_json(words : @a11y.Words, id : @ui.NodeId, node : @ui.Node) -> Json {
  let item : Map[String, Json] = Map([])
  item["id"] = Json::string(id.0.to_string())
  let role = node.role()
  // 文字输入框里的 TextRun 只是选区的载体，文字已经在输入框的值里
  if node.is_hidden() || role is TextRun {
    item["hidden"] = Json::boolean(true)
    return Json::object(item)
  }
  let children = node.children()
  if !children.is_empty() {
    item["children"] = ios_ids(children)
  }
  if node.bounds() is Some(bounds) {
    item["bounds"] = Json::array([
      Json::number(bounds.x0),
      Json::number(bounds.y0),
      Json::number(bounds.x1 - bounds.x0),
      Json::number(bounds.y1 - bounds.y0),
    ])
  }
  // 滚动容器等裁掉的部分不在 `bounds` 里收缩，由宿主按祖先的这个标记处理
  if node.clips_children() {
    item["clips"] = Json::boolean(true)
  }

  // 元素的种类：分组容器、读屏元素。有增减动作的分组自己要能聚焦调节，不做容器
  let adjustable = @a11y.adjustable(node)
  let container = ios_is_group(role) && !children.is_empty() && !adjustable
  let labelled = node.labelled_by()
  let named = !node.label().unwrap_or("").is_empty() ||
    !node.value().unwrap_or("").is_empty() ||
    !node.placeholder().unwrap_or("").is_empty() ||
    !labelled.is_empty()
  if container {
    let kind = match role {
      List | ListBox => 1
      Table | Grid | TreeGrid if node.row_count() is Some(_) &&
        node.column_count() is Some(_) => 3
      _ => 2
    }
    item["group"] = Json::number(kind.to_double())
  } else if ios_is_leaf(role) ||
    named ||
    adjustable ||
    node.supports_action(Click) ||
    node.supports_action(Focus) {
    item["leaf"] = Json::boolean(true)
  }

  let mut traits = ios_role_traits(role)
  if adjustable {
    traits = traits | IOS_ADJUSTABLE
  }
  if node.is_selected() is Some(true) {
    traits = traits | IOS_SELECTED
  }
  if node.is_disabled() {
    traits = traits | IOS_NOT_ENABLED
  }
  if node.is_busy() {
    traits = traits | IOS_FREQUENT
  }

  let states = @a11y.state_words(node, words, state => {
    match state {
      Current
      | Busy
      | Invalid
      | Required
      | ReadOnly
      | Sort
      | Popup
      | Multiselectable => true
      Level => !(role is Heading)
      // `TabBar` 特征的容器里读屏自己念“标签页 1/3”
      Position => !(role is Tab)
      Mixed => true
      // 复选框没勾选时只靠按钮特征听不出来
      Checked => role is CheckBox && node.toggled() is Some(False)
      Expanded => false
    }
  })
  if node.state_description() is Some(state) && !state.is_empty() {
    states.insert(0, state)
  }

  // 名字和值
  let mut name = node.label()
  let mut value = node.value()
  if ios_is_static(role) && name is None && labelled.is_empty() {
    name = value
    value = None
  }
  if @a11y.is_text_input(role) || role is EditableComboBox {
    if name is None && labelled.is_empty() {
      name = node.placeholder()
    } else if value is None || value is Some("") {
      value = node.placeholder()
    }
  }
  if value is None {
    value = ios_range_value(role, node)
  }

  // 开关和可切换按钮：值是 "1" / "0" 读屏才认；还有别的状态词时只能整句念
  match node.toggled() {
    Some(toggled) if !(toggled is Mixed) &&
      role is (Switch | Button | DefaultButton) => {
      let on = toggled is True
      let word = @a11y.toggle_word(role, on, words)
      if states.is_empty() && value is None {
        traits = traits | IOS_TOGGLE
        value = Some(if on { "1" } else { "0" })
        item["toggleWord"] = Json::string(word)
      } else {
        states.insert(0, word)
      }
    }
    Some(True) => traits = traits | IOS_SELECTED
    _ => ()
  }

  if container {
    if ios_join([], states) is Some(suffix) {
      item["suffix"] = Json::string(suffix)
    }
  } else {
    value = ios_join([value], states)
  }
  // 表格的行：名字是各单元格文字的合并，单元格自己就会逐个读出来，行不再重复念一遍
  if container && role is (Row | RowGroup) {
    name = None
  }
  if name is Some(name) && !name.is_empty() {
    item["name"] = Json::string(name)
  }
  if value is Some(value) && !value.is_empty() {
    item["value"] = Json::string(value)
  }
  if ios_join([@a11y.description_without(node, states), node.tooltip()], [])
    is Some(hint) {
    item["hint"] = Json::string(hint)
  }
  if traits != 0 {
    item["traits"] = Json::number(traits.to_double())
  }
  if role is Heading && node.level() is Some(level) {
    item["level"] = Json::number(level.to_double())
  }
  if node.is_expanded() is Some(expanded) {
    item["expanded"] = Json::boolean(expanded)
    item["expandedWord"] = Json::string(
      if expanded {
        words.expanded
      } else {
        words.collapsed
      },
    )
  }

  // 表格
  if node.row_count() is Some(rows) && node.column_count() is Some(columns) {
    item["table"] = Json::array([
      Json::number(rows.to_double()),
      Json::number(columns.to_double()),
    ])
  }
  if node.row_index() is Some(row) && node.column_index() is Some(column) {
    item["cell"] = Json::array(
      [
        row,
        column,
        node.row_span().unwrap_or(1),
        node.column_span().unwrap_or(1),
      ].map(n => Json::number(n.to_double())),
    )
  }
  match role {
    ColumnHeader => item["header"] = Json::number(1.0)
    RowHeader => item["header"] = Json::number(2.0)
    _ => ()
  }

  // 名字、说明来自的节点在宿主里解析；分组的说明本来就是里面的子元素
  if !labelled.is_empty() {
    item["lb"] = ios_ids(labelled)
  }
  let described = node.described_by()
  if !described.is_empty() && !@a11y.is_container(role) {
    item["db"] = ios_ids(described)
  }

  let actions = @ui.node_actions(node)
  if !actions.is_empty() {
    item["actions"] = Json::array(
      actions.map(action => {
        match action.to_json() {
          String(tag) => Json::string(tag)
          other => other
        }
      }),
    )
  }
  // 自定义动作：[动作编号, 参数, 名字]
  let custom : Array[Json] = []
  fn add(code : Int32, arg : Int32, name : String) -> Unit {
    custom.push(
      Json::array([
        Json::number(code.to_double()),
        Json::number(arg.to_double()),
        Json::string(name),
      ]),
    )
  }

  for action in node.custom_actions() {
    let name = if action.id == @ui.access_dismiss_action_id {
      words.close
    } else {
      action.description
    }
    add(IOS_ACT_CUSTOM, action.id, name)
  }
  if node.supports_action(ShowContextMenu) {
    add(IOS_ACT_SHOW_CONTEXT_MENU, 0, words.show_menu)
  }
  // 能点、能聚焦的节点双击做点击、聚焦，展开和收起另给动作
  if node.supports_action(Click) || node.supports_action(Focus) {
    if node.supports_action(Expand) && node.is_expanded() != Some(true) {
      add(IOS_ACT_EXPAND, 0, words.expand)
    }
    if node.supports_action(Collapse) && node.is_expanded() != Some(false) {
      add(IOS_ACT_COLLAPSE, 0, words.collapse)
    }
  }
  if !custom.is_empty() {
    item["custom"] = Json::array(custom)
  }
  Json::object(item)
}

///|
/// 一次树更新：`full` 为真时是整棵树（丢掉宿主已有的节点再建），否则只含变化的节点。状态词
/// 用窗口当前语言。
pub fn ios_accessibility_json(update : @ui.TreeUpdate) -> String {
  let words = accessibility_words()
  Json::object({
    "full": Json::boolean(update.tree() is Some(_)),
    "focus": Json::string(update.focus().0.to_string()),
    "nodes": Json::array(
      update.nodes().map(u => ios_node_json(words, u.id(), u.node())),
    ),
  }).stringify()
}
