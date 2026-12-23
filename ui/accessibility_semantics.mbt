// 无障碍语义：元素显式声明的角色、标签、状态和动作。
//
// 数据模型直接用 `Milky2018/moon_accesskit` 的 `Role`、`Node`、`Action`、
// `TreeUpdate`（AccessKit 的 Rust 原版移植），这里重新导出，使用方不用再引入
// 那个包。AccessKit 的 `Action` 和本包按键绑定用的 `Action`（见 `action`）
// 重名，所以前者在这里叫 `AccessAction`。
//
// 元素的语义在 `Div` 上用 `a11y_` 开头的链式方法声明，没声明的部分框架按元素的
// 行为推导（见 `accessibility_frame.mbt`）：显式声明永远优先于推导。

///|
pub using @accesskit {
  type Role,
  type Node,
  type NodeId,
  type TreeUpdate,
  type ActionRequest,
  type ActionData,
  type Toggled,
  type Live,
  type Orientation,
  type HasPopup,
  type SortDirection,
  type CustomAction,
  type ScrollUnit,
  type ScrollHint,
  type TextSelection,
  type TextPosition,
  type Rect,
  type AriaCurrent,
}

///|
/// AccessKit 的动作（点击、聚焦、增减、设值、滚动……）。和按键绑定用的
/// `Action` 不同，宿主和读屏软件发来的就是它。
pub type AccessAction = @accesskit.Action

///|
/// 动作处理函数：参数是读屏发来的完整请求（`ActionRequest::data` 带着设值的
/// 新值、滚动的单位等），和 `on_click` 一样在 `App::update` 里执行。
pub type AccessActionHandler = (ActionRequest, Window, App) -> Unit

///|
/// 框架自带的“关闭”自定义动作的编号：弹层、对话框、菜单声明
/// `Div::a11y_on_dismiss` 后，节点带着这个自定义动作，宿主把平台的关闭手势
/// （macOS 的 AXCancel、iOS 的 `accessibilityPerformEscape`、Android 的
/// `ACTION_DISMISS`）映射成它，或者直接调用 `Window::dismiss_accessibility`。
pub let access_dismiss_action_id : Int32 = 0x4D42_0001

///|
/// 文本框的内容：读屏读到的是 `text`（密码框里是圆点，原文永远不进语义树），
/// 选区是 `text` 里的 UTF-16 偏移。
#derive(Eq)
priv struct A11yTextState {
  text : String
  anchor : Int32
  focus : Int32
}

///|
/// 元素显式声明的语义数据。只含可比较的值：跨帧比较它决定节点有没有变化。
#derive(Eq)
priv struct SemanticsProps {
  mut role : Role?
  mut label : String?
  mut value : String?
  mut description : String?
  mut hint : String?
  mut placeholder : String?
  mut url : String?
  mut toggled : Toggled?
  mut selected : Bool?
  mut expanded : Bool?
  mut disabled : Bool
  mut read_only : Bool
  /// 列表框、树、表格可以多选（`Div::a11y_multiselectable`）
  mut multiselectable : Bool
  mut required : Bool
  mut hidden : Bool
  mut busy : Bool
  mut modal : Bool
  mut invalid : Bool
  mut has_popup : HasPopup?
  mut current : AriaCurrent?
  mut numeric_value : Double?
  mut numeric_min : Double?
  mut numeric_max : Double?
  mut numeric_step : Double?
  mut numeric_jump : Double?
  mut live : Live?
  mut live_atomic : Bool
  mut labelled_by : Array[String]
  mut described_by : Array[String]
  mut controls : Array[String]
  mut level : Int32?
  mut orientation : Orientation?
  mut position_in_set : Int32?
  mut size_of_set : Int32?
  mut row_count : Int32?
  mut column_count : Int32?
  mut row_index : Int32?
  mut column_index : Int32?
  mut row_span : Int32?
  mut column_span : Int32?
  mut sort : SortDirection?
  mut text : A11yTextState?
  mut dismissable : Bool
  /// 不进语义树，连同整棵子树（`Div::a11y_exclude`）
  mut exclude : Bool
  /// 子树合并成一个节点（`Div::a11y_merge_descendants`）
  mut merge : Bool
  /// 本元素的 `on_click` 不对读屏开放（`Div::a11y_ignore_click`）
  mut ignore_click : Bool
  /// 表单字段的外框：名字和校验状态交给里面的控件（`Div::a11y_field`）
  mut field : Bool
}

///|
fn SemanticsProps::new() -> SemanticsProps {
  {
    role: None,
    label: None,
    value: None,
    description: None,
    hint: None,
    placeholder: None,
    url: None,
    toggled: None,
    selected: None,
    expanded: None,
    disabled: false,
    read_only: false,
    multiselectable: false,
    required: false,
    hidden: false,
    busy: false,
    modal: false,
    invalid: false,
    has_popup: None,
    current: None,
    numeric_value: None,
    numeric_min: None,
    numeric_max: None,
    numeric_step: None,
    numeric_jump: None,
    live: None,
    live_atomic: false,
    labelled_by: [],
    described_by: [],
    controls: [],
    level: None,
    orientation: None,
    position_in_set: None,
    size_of_set: None,
    row_count: None,
    column_count: None,
    row_index: None,
    column_index: None,
    row_span: None,
    column_span: None,
    sort: None,
    text: None,
    dismissable: false,
    exclude: false,
    merge: false,
    ignore_click: false,
    field: false,
  }
}

///|
/// 元素的语义：数据加动作处理。动作处理是闭包，不参与比较。
priv struct Semantics {
  props : SemanticsProps
  mut actions : Array[(AccessAction, AccessActionHandler)]
  /// 自定义动作的处理，按 `CustomAction` 的编号
  mut custom : Array[(Int32, AccessActionHandler)]
  mut custom_actions : Array[CustomAction]
}

///|
fn Semantics::new() -> Semantics {
  { props: SemanticsProps::new(), actions: [], custom: [], custom_actions: [], }
}

///|
fn Div::semantics(self : Div) -> Semantics {
  let ia = self.ia()
  match ia.semantics {
    Some(s) => s
    None => {
      let s = Semantics::new()
      ia.semantics = Some(s)
      s
    }
  }
}

// ---- 角色、名称和描述 ----

///|
/// 元素的角色（按钮、复选框、滑块、对话框……）。不设时框架按行为推导：有
/// `on_click` 的是按钮，能滚动的是滚动视图，文字元素是静态文字。
pub fn Div::a11y_role(self : Div, role : Role) -> Div {
  self.semantics().props.role = Some(role)
  self
}

///|
/// 读屏读出的名字。不设时按钮、链接、标题、复选框这类“名字来自内容”的角色
/// 取里面文字元素的内容。
pub fn Div::a11y_label(self : Div, label : String) -> Div {
  self.semantics().props.label = Some(label)
  self
}

///|
/// 当前值的文字（滑块的“50%”、选择框当前的选项、文本框的内容）。
pub fn Div::a11y_value(self : Div, value : String) -> Div {
  self.semantics().props.value = Some(value)
  self
}

///|
/// 比名字更长的说明。
pub fn Div::a11y_description(self : Div, description : String) -> Div {
  self.semantics().props.description = Some(description)
  self
}

///|
/// 操作提示（“双击打开”）。对应 AccessKit 的 `tooltip`，宿主映射到
/// `AXHelp`、`accessibilityHint`、Android 的 `hintText`、UIA 的 `HelpText`。
pub fn Div::a11y_hint(self : Div, hint : String) -> Div {
  self.semantics().props.hint = Some(hint)
  self
}

///|
/// 文本框没内容时显示的占位文字。
pub fn Div::a11y_placeholder(self : Div, placeholder : String) -> Div {
  self.semantics().props.placeholder = Some(placeholder)
  self
}

///|
/// 链接的目标地址。
pub fn Div::a11y_url(self : Div, url : String) -> Div {
  self.semantics().props.url = Some(url)
  self
}

///|
/// 标题：角色是标题，`level` 是 1 到 6 的级别。
pub fn Div::a11y_heading(self : Div, level : Int32) -> Div {
  let props = self.semantics().props
  props.role = Some(Heading)
  props.level = Some(level)
  self
}

// ---- 状态 ----

///|
/// 勾选状态：复选框、开关、单选按钮、可切换的按钮。
pub fn Div::a11y_toggled(self : Div, toggled : Toggled) -> Div {
  self.semantics().props.toggled = Some(toggled)
  self
}

///|
/// 勾选（`true`）或没勾选（`false`）；三态用 `a11y_toggled(Mixed)`。
pub fn Div::a11y_checked(self : Div, checked : Bool) -> Div {
  self.a11y_toggled(if checked { True } else { False })
}

///|
/// 在列表、标签页、表格里是否被选中。
pub fn Div::a11y_selected(self : Div, selected : Bool) -> Div {
  self.semantics().props.selected = Some(selected)
  self
}

///|
/// 展开（`true`）或折叠（`false`）。
pub fn Div::a11y_expanded(self : Div, expanded : Bool) -> Div {
  self.semantics().props.expanded = Some(expanded)
  self
}

///|
/// 禁用：读屏仍读得到，但不能操作。
pub fn Div::a11y_disabled(self : Div) -> Div {
  self.semantics().props.disabled = true
  self
}

///|
pub fn Div::a11y_read_only(self : Div) -> Div {
  self.semantics().props.read_only = true
  self
}

///|
/// 列表框、树、表格可以同时选中多项：选中的项各自报 `selected`，容器报这个标记。
pub fn Div::a11y_multiselectable(self : Div) -> Div {
  self.semantics().props.multiselectable = true
  self
}

///|
pub fn Div::a11y_required(self : Div) -> Div {
  self.semantics().props.required = true
  self
}

///|
/// 内容校验没通过。
pub fn Div::a11y_invalid(self : Div) -> Div {
  self.semantics().props.invalid = true
  self
}

///|
/// 正在加载或更新，读屏等它稳定后再读。
pub fn Div::a11y_busy(self : Div) -> Div {
  self.semantics().props.busy = true
  self
}

///|
/// 节点带着“隐藏”标记留在语义树里，连同整棵子树读屏都跳过它。和
/// `a11y_exclude` 不同：节点还在，测试和宿主查得到它。
pub fn Div::a11y_hidden(self : Div) -> Div {
  self.semantics().props.hidden = true
  self
}

///|
/// 模态：读屏只能在这个节点里面走。绘制顺序在它下面的节点（不含它的祖先）
/// 都标成隐藏；在它上面画的（再弹出的菜单、提示）仍可达。对话框、弹出的
/// 全屏层声明它。
pub fn Div::a11y_modal(self : Div) -> Div {
  self.semantics().props.modal = true
  self
}

///|
/// 点出弹层的元素声明弹层的种类。
pub fn Div::a11y_has_popup(self : Div, popup : HasPopup) -> Div {
  self.semantics().props.has_popup = Some(popup)
  self
}

///|
/// “当前项”：面包屑的当前页、分页的当前页码、步骤条的当前步骤（等价于 ARIA 的
/// `aria-current`）。`False` 表示不是当前项。
pub fn Div::a11y_current(self : Div, current : AriaCurrent) -> Div {
  self.semantics().props.current = Some(current)
  self
}

// ---- 数值范围 ----

///|
/// 数值范围：滑块、进度条、步进器。`step` 是增减一次的幅度（`Increment` 和
/// `Decrement` 动作按它走），`jump` 是翻页的幅度。
pub fn Div::a11y_range(
  self : Div,
  value : Double,
  min~ : Double = 0.0,
  max~ : Double = 100.0,
  step? : Double,
  jump? : Double,
) -> Div {
  let props = self.semantics().props
  props.numeric_value = Some(value)
  props.numeric_min = Some(min)
  props.numeric_max = Some(max)
  props.numeric_step = step
  props.numeric_jump = jump
  self
}

// ---- 动态内容 ----

///|
/// 实时区域：内容变化时读屏自动播报。`Polite` 等当前朗读完，`Assertive` 立刻
/// 打断。不能原生支持实时区域的宿主（iOS）可以让框架把变化转成公告，见
/// `Window::set_announce_live_regions`。
pub fn Div::a11y_live(self : Div, live : Live) -> Div {
  self.semantics().props.live = Some(live)
  self
}

///|
/// 实时区域变化时整块重读，而不只读变化的部分。
pub fn Div::a11y_live_atomic(self : Div) -> Div {
  self.semantics().props.live_atomic = true
  self
}

// ---- 关系 ----

///|
/// 由哪些元素给出名字。参数是那些元素的 `Div::id`：同一棵子树里找，同名的取
/// 离本元素最近的那个。
pub fn Div::a11y_labelled_by(self : Div, ids : Array[String]) -> Div {
  self.semantics().props.labelled_by = ids
  self
}

///|
/// 由哪些元素给出说明，规则同 `a11y_labelled_by`。
pub fn Div::a11y_described_by(self : Div, ids : Array[String]) -> Div {
  self.semantics().props.described_by = ids
  self
}

///|
/// 控制着哪些元素（标签页控制它的面板、下拉按钮控制弹出的列表），规则同
/// `a11y_labelled_by`。目标没画出来时不要声明，否则会指到别处同名的元素上。
pub fn Div::a11y_controls(self : Div, ids : Array[String]) -> Div {
  self.semantics().props.controls = ids
  self
}

///|
/// 表单字段的外框，里面放着标签、控件和说明。读屏停在控件上时要听到整个字段的情况，所以
/// 写在外框上的必填、无效和说明（`a11y_required`、`a11y_invalid`、`a11y_description`、
/// `a11y_described_by`）由里面的控件报，外框自己不再报。控件没有自己的名字时用外框的名字
/// （`a11y_label`、`a11y_labelled_by`）；唯一的控件用了它，外框就只是普通容器，名字不会读
/// 两遍。里面没有控件时都留在外框上。
///
/// 控件是输入框、下拉框、列表框、复选框、开关、单选组、滑块和步进器；复合控件只算最外层。
pub fn Div::a11y_field(self : Div) -> Div {
  self.semantics().props.field = true
  self
}

// ---- 结构 ----

///|
/// 标题级别（标题以外的“层级”也用，比如树节点的深度）。
pub fn Div::a11y_level(self : Div, level : Int32) -> Div {
  self.semantics().props.level = Some(level)
  self
}

///|
/// 滑块、滚动条、分隔条、标签栏的方向。
pub fn Div::a11y_orientation(self : Div, orientation : Orientation) -> Div {
  self.semantics().props.orientation = Some(orientation)
  self
}

///|
/// 在一组同类元素里的位置，从 1 数起：“第 3 项，共 10 项”。
pub fn Div::a11y_position(self : Div, position : Int32, size : Int32) -> Div {
  let props = self.semantics().props
  props.position_in_set = Some(position)
  props.size_of_set = Some(size)
  self
}

///|
/// 表格的行数和列数（实际渲染的可以比它少，例如虚拟列表）。
pub fn Div::a11y_table_size(self : Div, rows : Int32, columns : Int32) -> Div {
  let props = self.semantics().props
  props.row_count = Some(rows)
  props.column_count = Some(columns)
  self
}

///|
/// 只声明表格的行数（含没画出来的行）。列数不知道时用，其余同 `a11y_table_size`。
pub fn Div::a11y_row_count(self : Div, rows : Int32) -> Div {
  self.semantics().props.row_count = Some(rows)
  self
}

///|
/// 只声明表格的列数。
pub fn Div::a11y_column_count(self : Div, columns : Int32) -> Div {
  self.semantics().props.column_count = Some(columns)
  self
}

///|
/// 单元格在表格里的列号，从 0 数起（单元格不知道自己在第几行时用）。
pub fn Div::a11y_column_index(self : Div, column : Int32) -> Div {
  self.semantics().props.column_index = Some(column)
  self
}

///|
/// 单元格（或行）在表格里的位置，从 0 数起。
pub fn Div::a11y_cell(self : Div, row : Int32, column : Int32) -> Div {
  let props = self.semantics().props
  props.row_index = Some(row)
  props.column_index = Some(column)
  self
}

///|
/// 行在表格里的位置，从 0 数起。
pub fn Div::a11y_row_index(self : Div, row : Int32) -> Div {
  self.semantics().props.row_index = Some(row)
  self
}

///|
/// 单元格跨的行数和列数。
pub fn Div::a11y_span(self : Div, rows : Int32, columns : Int32) -> Div {
  let props = self.semantics().props
  props.row_span = Some(rows)
  props.column_span = Some(columns)
  self
}

///|
/// 表头的排序方向。
pub fn Div::a11y_sort(self : Div, direction : SortDirection) -> Div {
  self.semantics().props.sort = Some(direction)
  self
}

// ---- 子树 ----

///|
/// 本元素和它的整棵子树不进语义树（纯装饰的分隔线、背景图案、重复的内容），
/// 与 Flutter 的 `ExcludeSemantics` 相同。推迟绘制的弹层不受祖先的这个设置影响。
pub fn Div::a11y_exclude(self : Div) -> Div {
  self.semantics().props.exclude = true
  self
}

///|
/// 把子树合成一个节点（Flutter 的 `MergeSemantics`）：里面所有文字和名字按顺序
/// 连成本节点的名字，里面的节点不再单独出现，里面第一个能点击的元素的点击
/// 动作交给本节点。一张“标题 + 副标题 + 价格”的卡片合成一个可点的节点。焦点在里面时
/// 算在本节点上，读屏聚焦本节点就聚焦里面第一个能用 Tab 停靠的元素。
pub fn Div::a11y_merge_descendants(self : Div) -> Div {
  self.semantics().props.merge = true
  self
}

///|
/// 本元素的 `on_click` 只用来收冒泡上来的点击（按钮组汇总里面哪一个被点了），读屏里
/// 本元素不可点：节点不带 `Click` 动作，这份处理也不会被合并子树的祖先接过去。里面
/// 能点的元素不受影响。
pub fn Div::a11y_ignore_click(self : Div) -> Div {
  self.semantics().props.ignore_click = true
  self
}

// ---- 动作 ----

///|
/// 登记动作 `action` 的处理。动作处理和鼠标、键盘触发的回调一样在
/// `App::update` 里执行，处理里照常改状态、`cx.notify()`。
///
/// 点击和聚焦不用登记：`on_click` 的处理就是点击动作，`track_focus` 的句柄
/// 就是聚焦动作。
pub fn Div::a11y_on_action(
  self : Div,
  action : AccessAction,
  handler : AccessActionHandler,
) -> Div {
  let s = self.semantics()
  s.actions = list_with(s.actions, (action, handler))
  self
}

///|
/// 登记自定义动作：读屏的“操作”菜单里出现 `description`，选中时调用 `handler`。
/// `id` 在同一个元素上唯一。
pub fn Div::a11y_on_custom_action(
  self : Div,
  id : Int32,
  description : String,
  handler : AccessActionHandler,
) -> Div {
  let s = self.semantics()
  s.custom = list_with(s.custom, (id, handler))
  s.custom_actions = list_with(s.custom_actions, CustomAction(id, description))
  self
}

///|
/// 读屏要把数值调大一档（滑块、步进器）。
pub fn Div::a11y_on_increment(
  self : Div,
  handler : (Window, App) -> Unit,
) -> Div {
  self.a11y_on_action(Increment, (_, window, app) => handler(window, app))
}

///|
/// 读屏要把数值调小一档。
pub fn Div::a11y_on_decrement(
  self : Div,
  handler : (Window, App) -> Unit,
) -> Div {
  self.a11y_on_action(Decrement, (_, window, app) => handler(window, app))
}

///|
/// 读屏要展开（下拉框、树节点、折叠面板）。
pub fn Div::a11y_on_expand(self : Div, handler : (Window, App) -> Unit) -> Div {
  self.a11y_on_action(Expand, (_, window, app) => handler(window, app))
}

///|
/// 读屏要折叠。
pub fn Div::a11y_on_collapse(
  self : Div,
  handler : (Window, App) -> Unit,
) -> Div {
  self.a11y_on_action(Collapse, (_, window, app) => handler(window, app))
}

///|
/// 读屏直接给控件设新的文字值（文本框、选择框的搜索输入）。
pub fn Div::a11y_on_set_value(
  self : Div,
  handler : (String, Window, App) -> Unit,
) -> Div {
  self.a11y_on_action(SetValue, (request, window, app) => {
    if request.data() is Some(Value(text)) {
      handler(text, window, app)
    }
  })
}

///|
/// 读屏直接给控件设新的数值（滑块）。
pub fn Div::a11y_on_set_numeric_value(
  self : Div,
  handler : (Double, Window, App) -> Unit,
) -> Div {
  self.a11y_on_action(SetValue, (request, window, app) => {
    if request.data() is Some(NumericValue(value)) {
      handler(value, window, app)
    }
  })
}

///|
/// 读屏要关闭本元素（对话框、弹出菜单、提示）：节点带上“关闭”自定义动作
/// （`access_dismiss_action_id`），`Window::dismiss_accessibility` 也会找到它。
pub fn Div::a11y_on_dismiss(self : Div, handler : (Window, App) -> Unit) -> Div {
  self.semantics().props.dismissable = true
  self.a11y_on_custom_action(access_dismiss_action_id, "关闭", (
    _,
    window,
    app,
  ) => handler(window, app))
}
