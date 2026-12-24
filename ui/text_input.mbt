// 文字输入框：光标、选区、按字形簇移动、剪贴板和输入法预编辑；可以是单行，
// 也可以是多行（按宽度折行、随内容增高）。
//
// 预编辑文字直接写进内容并记成预编辑区（与 GPUI / macOS 的 marked text 一致），
// 输入法提交时用提交的文字替换它。偏移都是 UTF-16。

///|
pub let input_backspace : Action = action("input::backspace")

///|
pub let input_delete : Action = action("input::delete")

///|
pub let input_left : Action = action("input::left")

///|
pub let input_right : Action = action("input::right")

///|
pub let input_select_left : Action = action("input::select_left")

///|
pub let input_select_right : Action = action("input::select_right")

///|
pub let input_home : Action = action("input::home")

///|
pub let input_end : Action = action("input::end")

///|
pub let input_select_home : Action = action("input::select_home")

///|
pub let input_select_end : Action = action("input::select_end")

///|
pub let input_select_all : Action = action("input::select_all")

///|
pub let input_copy : Action = action("input::copy")

///|
pub let input_cut : Action = action("input::cut")

///|
pub let input_paste : Action = action("input::paste")

///|
pub let input_word_left : Action = action("input::word_left")

///|
pub let input_word_right : Action = action("input::word_right")

///|
pub let input_select_word_left : Action = action("input::select_word_left")

///|
pub let input_select_word_right : Action = action("input::select_word_right")

///|
pub let input_delete_word_left : Action = action("input::delete_word_left")

///|
pub let input_delete_word_right : Action = action("input::delete_word_right")

///|
pub let input_delete_to_start : Action = action("input::delete_to_start")

///|
pub let input_undo : Action = action("input::undo")

///|
pub let input_redo : Action = action("input::redo")

///|
/// 光标上移一行（多行输入框）。
pub let input_up : Action = action("input::up")

///|
pub let input_down : Action = action("input::down")

///|
pub let input_select_up : Action = action("input::select_up")

///|
pub let input_select_down : Action = action("input::select_down")

///|
/// 插入换行（多行输入框）。
pub let input_newline : Action = action("input::newline")

///|
/// 光标移到全文开头。
pub let input_doc_start : Action = action("input::doc_start")

///|
/// 光标移到全文末尾。
pub let input_doc_end : Action = action("input::doc_end")

///|
/// Escape：输入法正在组字时收起预编辑区，然后继续交给外层（对话框、菜单、
/// 弹出框要靠它关闭）。
pub let input_escape : Action = action("input::escape")

///|
/// 输入框默认按键。应用之后登记的同名绑定优先。
fn text_input_bindings() -> Array[KeyBinding] {
  let context = "TextInput"
  let keys = [
    ("backspace", input_backspace),
    ("delete", input_delete),
    ("left", input_left),
    ("right", input_right),
    ("shift-left", input_select_left),
    ("shift-right", input_select_right),
    ("home", input_home),
    ("cmd-left", input_home),
    ("end", input_end),
    ("cmd-right", input_end),
    ("shift-home", input_select_home),
    ("cmd-shift-left", input_select_home),
    ("shift-end", input_select_end),
    ("cmd-shift-right", input_select_end),
    ("cmd-a", input_select_all),
    ("cmd-c", input_copy),
    ("cmd-x", input_cut),
    ("cmd-v", input_paste),
    ("alt-left", input_word_left),
    ("alt-right", input_word_right),
    ("alt-shift-left", input_select_word_left),
    ("alt-shift-right", input_select_word_right),
    ("alt-backspace", input_delete_word_left),
    ("alt-delete", input_delete_word_right),
    ("cmd-backspace", input_delete_to_start),
    ("cmd-z", input_undo),
    ("cmd-shift-z", input_redo),
    ("up", input_up),
    ("down", input_down),
    ("shift-up", input_select_up),
    ("shift-down", input_select_down),
    ("shift-enter", input_newline),
    ("alt-enter", input_newline),
    ("cmd-up", input_doc_start),
    ("cmd-down", input_doc_end),
    ("escape", input_escape),
  ]
  if !@host.command_is_platform() {
    keys.append([
      ("ctrl-a", input_select_all),
      ("ctrl-c", input_copy),
      ("ctrl-x", input_cut),
      ("ctrl-v", input_paste),
      ("ctrl-z", input_undo),
      ("ctrl-y", input_redo),
      ("ctrl-shift-z", input_redo),
      ("ctrl-home", input_doc_start),
      ("ctrl-end", input_doc_end),
      ("ctrl-left", input_word_left),
      ("ctrl-right", input_word_right),
      ("ctrl-shift-left", input_select_word_left),
      ("ctrl-shift-right", input_select_word_right),
      ("ctrl-backspace", input_delete_word_left),
      ("ctrl-delete", input_delete_word_right),
    ])
  }
  keys.map(entry => KeyBinding::new(entry.0, entry.1, context~))
}

///|
/// 输入框的外观。尺寸单位是逻辑像素；`text_color` 为 `None` 时继承祖先元素的
/// 文字颜色。字号和行高跟随祖先元素的文字样式。
#derive(Eq, Debug)
pub(all) struct TextInputStyle {
  padding_x : Float
  padding_y : Float
  corner_radius : Float
  border_width : Float
  border_color : @scene.Rgba
  focus_border_color : @scene.Rgba
  background : @scene.Rgba
  text_color : @scene.Rgba?
  placeholder_color : @scene.Rgba
  selection_color : @scene.Rgba
  caret_color : @scene.Rgba
}

///|
/// 默认外观：白底、浅灰描边，获得焦点时描边变蓝。
pub fn TextInputStyle::default() -> TextInputStyle {
  {
    padding_x: 10.0,
    padding_y: 6.0,
    corner_radius: 8.0,
    border_width: 1.0,
    border_color: @scene.rgb(0xCBD5E1U),
    focus_border_color: @scene.rgb(0x2563EBU),
    background: @scene.rgb(0xFFFFFFU),
    text_color: None,
    placeholder_color: @scene.rgb(0x94A3B8U),
    selection_color: @scene.rgba(0x2563EB40U),
    caret_color: @scene.rgb(0x2563EBU),
  }
}

///|
/// 输入框的状态。用 `App::new_entity(cx => TextInput::new(cx))` 创建，作为子元素
/// 放进元素树；宽度占满父元素，高度为一行文字（多行时为折行后的行数，有上限）
/// 加内边距。
struct TextInput {
  mut content : String
  mut mask : PasswordMask?
  mut placeholder : String
  mut style : TextInputStyle
  /// 每次渲染时取外观的函数，见 `TextInput::set_style_fn`
  mut style_fn : (() -> TextInputStyle)?
  /// 选区，起点不大于终点；为空时就是光标位置
  mut selected : (Int32, Int32)
  /// 光标在选区起点（向左扩选）
  mut reversed : Bool
  /// 输入法预编辑区
  mut marked : (Int32, Int32)?
  /// 这次组字开始之前的内容，组字结束时格式化用
  mut composing : InputValue?
  /// 每次编辑之后依次执行的格式，见 `input_format.mbt`
  mut formatters : Array[InputFormatter]
  focus : FocusHandle
  /// 多行：Shift+Enter 换行，按宽度折行，高度随行数增加
  multiline : Bool
  auto_line_height : Bool
  align_placeholder_baseline : Bool
  keyboard : KeyboardOptions
  /// 代码输入框：源码在任何布局方向下都是从左往右，左右方向键不随布局方向镜像
  code_editor : Bool
  /// 显式预留的空编辑区。未指定时按占位符本身布局。
  min_lines : Int32?
  /// 多行时最多显示几行，再多就在框内滚动
  max_lines : Int32
  /// 拥有者加的按键上下文，见 `TextInput::set_key_context`
  mut extra_context : String
  /// 读屏读出的名字（`TextInput::set_a11y_label`）
  mut a11y_label : String?
  /// 给输入框命名的元素编号（`TextInput::set_a11y_labelled_by`）
  mut a11y_labelled_by : Array[String]
  /// 连续上下移动光标时保持的列（相对文字区域左边缘）
  mut goal_x : Float?
  /// 按下鼠标后拖动选择中
  mut selecting : Bool
  // ---- 上一帧的排版结果，鼠标定位和候选框位置用 ----
  /// 内容的排版；内容为空（显示占位文字）时为 `None`
  mut layout : @text.TextLayout?
  /// 文字区域在窗口中的位置
  mut bounds : @scene.Bounds
  /// 单行正文相对编辑区左边的位移。短文本按对齐方式右移，长文本随光标向左滚动。
  mut offset_x : Float
  /// 多行时内容比输入框高，向上滚动的距离
  mut scroll_y : Float
  mut max_scroll_y : Float
  /// `scroll_y` 是在多大的文字倍数下的，见 `Window::text_scale`
  mut text_scale : Float
  /// 下一帧把光标滚到可见范围（编辑、移动光标后）；滚轮滚动不设置
  mut autoscroll : Bool
  /// 单行输入或内容为空时的光标高度。
  mut line_height : Float
  // ---- 光标闪烁 ----
  /// 闪烁的起点：最近一次编辑、移动光标或获得焦点的时间，之后先亮半个周期
  mut blink_epoch : Double
  mut edit_revision : Int32
  mut was_focused : Bool
  // ---- 撤销 / 重做 ----
  undo_stack : Array[EditSnapshot]
  redo_stack : Array[EditSnapshot]
  /// 上一次可合并的编辑：种类、编辑后的光标、时间
  mut last_edit : (EditKind, Int32, Double)?
}

///|
/// 只缓存圆点和每个字素的 UTF-16 边界，排版系统不接触密码原文。
priv struct PasswordMask {
  text : String
  offsets : Array[Int32]
}

///|
/// 撤销栈里保存的状态。
priv struct EditSnapshot {
  content : String
  selected : (Int32, Int32)
  reversed : Bool
}

///|
/// 连续的同类编辑合并成一步撤销（macOS 习惯：连续输入、连续删除各算一步）。
#derive(Eq)
priv enum EditKind {
  Typing
  Deleting
}

///|
/// 两次编辑相隔超过这个时间（毫秒）就不再合并。
let edit_coalesce_interval : Double = 1000.0

///|
let max_undo : Int32 = 200

///|
/// 光标亮、灭各持续的时间（毫秒）。
let caret_blink_interval : Double = 500.0

///|
/// `multiline` 为真时是多行输入框：Shift+Enter（或 Option+Enter）换行，按宽度
/// 折行，高度随行数增加，超过 `max_lines` 行后在框内滚动，上下方向键在行间
/// 移动光标。默认回车交给外层元素；`return_key=Newline` 时回车直接换行。
/// 多行时可设 `auto_line_height=true`，让正文和占位符按各行实际字体增高。
/// `min_lines` 按样式行高预留编辑区，最多 `max_lines` 行。占位符撑高输入框时，
/// 预留编辑区垂直居中，占位符与空光标共用首行起点。
/// 多行时可设 `align_placeholder_baseline=true`，让占位符按空编辑区的首行基线
/// 对齐。输入后仍保留占位符首行参与高度计算，避免切换字体时文字跳动。
/// `keyboard_type` 可用 `Email`、`Url`、`Number` 和 `Decimal` 请求对应键盘。
/// `Password` 始终单行，按字素遮罩，
/// 禁止复制和剪切，不保留撤销历史，不启用一次性码提示。`text()` 仍可读取原文。
/// `return_key=Next` 和 `Done` 分别请求下一项和完成键。`one_time_code=true` 提示一次性码。
/// `style` 是固定的外观；外观要跟着主题变时改用 `style_fn`，见 `TextInput::set_style_fn`。
/// `formatters` 限制和改写输入的内容（最大长度、手机号分组、金额等），见 `InputFormatter`。
pub fn TextInput::new(
  cx : Context[TextInput],
  placeholder~ : String = "",
  style~ : TextInputStyle = TextInputStyle::default(),
  style_fn? : () -> TextInputStyle,
  multiline~ : Bool = false,
  min_lines? : Int32,
  max_lines~ : Int32 = 8,
  auto_line_height~ : Bool = false,
  align_placeholder_baseline~ : Bool = false,
  code_editor~ : Bool = false,
  keyboard_type~ : KeyboardType = Text,
  return_key~ : ReturnKey = Default,
  one_time_code~ : Bool = false,
  formatters~ : Array[InputFormatter] = [],
) -> TextInput {
  let max_lines = max_lines.max(1)
  let multiline = multiline && keyboard_type != Password
  let return_key = if return_key is Newline && !multiline {
    Default
  } else {
    return_key
  }
  let one_time_code = one_time_code && keyboard_type != Password
  {
    content: "",
    mask: None,
    placeholder,
    style,
    style_fn,
    code_editor,
    selected: (0, 0),
    reversed: false,
    marked: None,
    composing: None,
    formatters,
    focus: cx.focus_handle().tab_stop(true),
    multiline,
    auto_line_height: multiline && auto_line_height,
    align_placeholder_baseline: multiline && align_placeholder_baseline,
    keyboard: { keyboard_type, return_key, one_time_code, },
    min_lines: min_lines.map(n => n.clamp(min=1, max=max_lines)),
    max_lines,
    extra_context: "",
    a11y_label: None,
    a11y_labelled_by: [],
    goal_x: None,
    selecting: false,
    layout: None,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    offset_x: 0.0,
    scroll_y: 0.0,
    max_scroll_y: 0.0,
    text_scale: 1.0,
    autoscroll: false,
    line_height: 0.0,
    blink_epoch: 0.0,
    edit_revision: 0,
    was_focused: false,
    undo_stack: [],
    redo_stack: [],
    last_edit: None,
  }
}

///|
pub fn TextInput::text(self : TextInput) -> String {
  self.content
}

///|
/// 现在的外观。
pub fn TextInput::style(self : TextInput) -> TextInputStyle {
  match self.style_fn {
    Some(style) => style()
    None => self.style
  }
}

///|
/// 换成固定的外观并重绘，之前用 `set_style_fn` 设的函数不再起作用。
pub fn TextInput::set_style(
  self : TextInput,
  style : TextInputStyle,
  cx : Context[TextInput],
) -> Unit {
  self.style = style
  self.style_fn = None
  cx.notify()
}

///|
/// 每次渲染时调用 `style` 取外观并重绘。外观由全局状态（主题）决定时用它：主题变了、窗口
/// 重画，输入框就跟着变，不用逐个 `set_style`。
pub fn TextInput::set_style_fn(
  self : TextInput,
  style : () -> TextInputStyle,
  cx : Context[TextInput],
) -> Unit {
  self.style_fn = Some(style)
  cx.notify()
}

///|
/// 内容为空时显示的占位文字。
pub fn TextInput::placeholder(self : TextInput) -> String {
  self.placeholder
}

///|
/// 换掉占位文字并重绘（多行输入框的高度按占位文字重新折行）；和现在的一样时
/// 什么也不做。
pub fn TextInput::set_placeholder(
  self : TextInput,
  placeholder : String,
  cx : Context[TextInput],
) -> Unit {
  if self.placeholder != placeholder {
    self.placeholder = placeholder
    cx.notify()
  }
}

///|
/// 替换全部内容，光标移到末尾。和键入一样经过 `formatters`。
pub fn TextInput::set_text(
  self : TextInput,
  text : String,
  cx : Context[TextInput],
) -> Unit {
  self.record_edit(None, 0, 0, cx.app().now())
  let text = self.normalize(text)
  let end = text.length()
  self.set_value(self.formatted(self.value(), { text, selected: (end, end), }))
  self.reversed = false
  self.end_composition()
  self.changed(cx)
}

///|
/// 换掉格式，并马上按新的格式改写现有的内容。正在组字时等组字结束再改写。
pub fn TextInput::set_formatters(
  self : TextInput,
  formatters : Array[InputFormatter],
  cx : Context[TextInput],
) -> Unit {
  self.formatters = formatters
  guard self.marked is None else { return }
  let value = self.value()
  let next = self.formatted(value, value)
  if next != value {
    self.record_edit(None, 0, 0, cx.app().now())
    self.last_edit = None
    self.set_value(next)
    self.changed(cx)
  }
}

///|
fn TextInput::value(self : TextInput) -> InputValue {
  { text: self.content, selected: self.selected, }
}

///|
fn TextInput::set_value(self : TextInput, value : InputValue) -> Unit {
  self.set_content(value.text)
  self.selected = value.selected
}

///|
/// 依次执行 `formatters`。自定义的格式可能返回换行和越界的选区，收回到合法的范围。
fn TextInput::formatted(
  self : TextInput,
  before : InputValue,
  after : InputValue,
) -> InputValue {
  guard !self.formatters.is_empty() else { return after }
  let mut value = after
  for formatter in self.formatters {
    value = (formatter.format)(before, value)
  }
  let text = self.normalize(value.text)
  let length = text.length()
  let start = value.selected.0.clamp(min=0, max=length)
  { text, selected: (start, value.selected.1.clamp(min=start, max=length)), }
}

///|
/// 忘掉预编辑区。内容又回到组字之前时，去掉组字开始时记的那一步撤销。
fn TextInput::end_composition(self : TextInput) -> Unit {
  self.marked = None
  if self.composing is Some(before) {
    self.composing = None
    if before.text == self.content &&
      self.undo_stack.last() is Some(step) &&
      step.content == before.text {
      self.undo_stack.pop() |> ignore
    }
  }
}

///|
/// 组字结束，预编辑文字留在内容里（失去焦点、点击别处、Escape），这时才格式化。
fn TextInput::accept_composition(
  self : TextInput,
  cx : Context[TextInput],
) -> Unit {
  guard self.marked is Some((_, end)) else { return }
  let selected = self.selected
  if self.composing is Some(before) && !self.formatters.is_empty() {
    let next = self.formatted(before, {
      text: self.content,
      selected: (end, end),
    })
    if next.text != self.content {
      self.set_value(next)
      self.reversed = false
      // 旧的排版对不上新的内容，鼠标定位等下一帧
      self.layout = None
      self.changed(cx)
    } else {
      self.selected = selected
    }
  }
  self.end_composition()
}

///|
/// 额外的按键上下文，和 `TextInput` 挂在同一个元素上（见 `Div::key_context`）。
/// 拥有者借它在某些状态下接管输入框的按键：比如补全菜单打开时加上 `Menu`，
/// 之后登记的、绑定在 `Menu` 上的上下键就先于输入框自己的。传空字符串去掉。
pub fn TextInput::set_key_context(
  self : TextInput,
  context : String,
  cx : Context[TextInput],
) -> Unit {
  if self.extra_context != context {
    self.extra_context = context
    cx.notify()
  }
}

///|
/// 读屏读出的名字（“邮箱”）。输入框没有可见的标签文字时用它；有标签元素时用
/// `set_a11y_labelled_by`。传 `None` 去掉。
pub fn TextInput::set_a11y_label(
  self : TextInput,
  label : String?,
  cx : Context[TextInput],
) -> Unit {
  if self.a11y_label != label {
    self.a11y_label = label
    cx.notify()
  }
}

///|
/// 给输入框命名的元素（`Div::id`）：读屏读出那些元素的文字。同名的取编号路径和
/// 输入框重合最长的那个（见 `Div::a11y_labelled_by`）。传空数组去掉。
pub fn TextInput::set_a11y_labelled_by(
  self : TextInput,
  ids : Array[String],
  cx : Context[TextInput],
) -> Unit {
  if self.a11y_labelled_by != ids {
    self.a11y_labelled_by = ids
    cx.notify()
  }
}

///|
fn TextInput::set_content(self : TextInput, text : String) -> Unit {
  self.content = text
  if self.keyboard.keyboard_type is Password {
    self.mask = if text.is_empty() {
      None
    } else {
      let offsets = grapheme_boundaries(text)
      Some({ text: "•".repeat(offsets.length() - 1), offsets, })
    }
  }
}

///|
/// 每个圆点占一个 UTF-16 单元。组字区或系统选区落在字素内部时，起点向左取整。
fn TextInput::display_index(
  self : TextInput,
  index : Int32,
  start~ : Bool = false,
) -> Int32 {
  guard self.mask is Some(mask) else { return index }
  if mask.text.length() == self.content.length() {
    return index
  }
  match mask.offsets.binary_search(index) {
    Ok(i) => i
    Err(i) => if start { i - 1 } else { i }
  }
}

///|
/// 写进内容的文字：单行时换行换成空格，多行时统一成 `\n`。
fn TextInput::normalize(self : TextInput, text : String) -> String {
  if self.multiline {
    normalize_newlines(text)
  } else {
    single_line(text)
  }
}

///|
pub fn TextInput::focus_handle(self : TextInput) -> FocusHandle {
  self.focus
}

///|
pub fn TextInput::selected_range(self : TextInput) -> (Int32, Int32) {
  self.selected
}

///|
pub fn TextInput::marked_range(self : TextInput) -> (Int32, Int32)? {
  self.marked
}

///|
/// 输入框的编辑序号和窗口的焦点序号。即使光标、焦点或前台状态恢复原样，
/// 先前发起的异步编辑也能识别出等待期间的变动。
pub fn TextInput::edit_revision(
  self : TextInput,
  window : Window,
) -> (Int32, Int32) {
  (self.edit_revision, window.focus_revision)
}

///|
/// 状态有变化：光标重新开始闪烁（先亮），并通知重绘。
fn TextInput::changed(self : TextInput, cx : Context[TextInput]) -> Unit {
  self.edit_revision += 1
  self.blink_epoch = cx.app().now()
  // 光标回到可见范围；上下移动时的目标列由调用方重新设置
  self.autoscroll = true
  self.goal_x = None
  cx.notify()
}

///|
fn TextInput::snapshot(self : TextInput) -> EditSnapshot {
  { content: self.content, selected: self.selected, reversed: self.reversed, }
}

///|
/// 编辑 [`start`, `end`) 之前调用：需要时把当前状态压进撤销栈。`kind` 相同、
/// 紧接着上一次编辑的位置、且间隔不长时合并进上一步。
fn TextInput::record_edit(
  self : TextInput,
  kind : EditKind?,
  start : Int32,
  end : Int32,
  now : Double,
) -> Unit {
  if self.keyboard.keyboard_type is Password {
    return
  }
  let coalesce = match (kind, self.last_edit) {
    (Some(k), Some((last, at, time))) =>
      k == last &&
      now - time <= edit_coalesce_interval &&
      (match k {
        Typing => start == at
        Deleting => end == at || start == at
      })
    _ => false
  }
  if !coalesce {
    self.undo_stack.push(self.snapshot())
    if self.undo_stack.length() > max_undo {
      self.undo_stack.remove(0) |> ignore
    }
  }
  self.redo_stack.clear()
}

///|
fn TextInput::restore(
  self : TextInput,
  snapshot : EditSnapshot,
  cx : Context[TextInput],
) -> Unit {
  self.set_content(snapshot.content)
  self.selected = snapshot.selected
  self.reversed = snapshot.reversed
  self.marked = None
  self.composing = None
  self.last_edit = None
  self.changed(cx)
}

///|
/// 撤销上一步编辑；没有可撤销的编辑时不做任何事。
pub fn TextInput::undo(self : TextInput, cx : Context[TextInput]) -> Unit {
  guard self.undo_stack.pop() is Some(snapshot) else { return }
  self.redo_stack.push(self.snapshot())
  self.restore(snapshot, cx)
}

///|
/// 重做上一步被撤销的编辑。
pub fn TextInput::redo(self : TextInput, cx : Context[TextInput]) -> Unit {
  guard self.redo_stack.pop() is Some(snapshot) else { return }
  self.undo_stack.push(self.snapshot())
  self.restore(snapshot, cx)
}

///|
fn TextInput::cursor_offset(self : TextInput) -> Int32 {
  if self.reversed {
    self.selected.0
  } else {
    self.selected.1
  }
}

///|
fn TextInput::move_to(
  self : TextInput,
  offset : Int32,
  cx : Context[TextInput],
) -> Unit {
  self.selected = (offset, offset)
  self.reversed = false
  self.changed(cx)
}

///|
/// 光标移到 `offset`，选区另一端不动。
fn TextInput::select_to(
  self : TextInput,
  offset : Int32,
  cx : Context[TextInput],
) -> Unit {
  let before = (self.selected, self.reversed)
  if self.reversed {
    self.selected = (offset, self.selected.1)
  } else {
    self.selected = (self.selected.0, offset)
  }
  if self.selected.0 > self.selected.1 {
    self.selected = (self.selected.1, self.selected.0)
    self.reversed = !self.reversed
  }
  if (self.selected, self.reversed) != before {
    self.changed(cx)
  }
}

///|
/// 编辑的目标范围：给定的范围，否则预编辑区，否则选区。
fn TextInput::target_range(
  self : TextInput,
  range : (Int32, Int32)?,
) -> (Int32, Int32) {
  match (range, self.marked) {
    (Some(r), _) | (None, Some(r)) => self.clamp_range(r)
    (None, None) => self.selected
  }
}

///|
fn TextInput::clamp_range(
  self : TextInput,
  range : (Int32, Int32),
) -> (Int32, Int32) {
  let len = self.content.length()
  let start = range.0.clamp(min=0, max=len)
  (start, range.1.clamp(min=start, max=len))
}

///|
/// 输入处理器的 `replace_text`：省略范围时替换预编辑区，没有预编辑区时替换选区。
pub fn TextInput::replace_text_in_range(
  self : TextInput,
  range : (Int32, Int32)?,
  text : String,
  cx : Context[TextInput],
) -> Unit {
  let text = self.normalize(text)
  let (start, end) = self.target_range(range)
  let now = cx.app().now()
  let cursor = start + text.length()
  let (sel_start, sel_end) = self.selected
  let (selected, reversed) = if end <= sel_start {
    // 编辑在选区前面（退格、输入法删除光标前的文字）：选区整体平移
    let delta = text.length() - (end - start)
    ((sel_start + delta, sel_end + delta), self.reversed)
  } else if start < sel_end {
    // 编辑和选区重叠：光标放到插入文字之后
    ((cursor, cursor), false)
  } else {
    // 编辑在选区后面：选区不动
    (self.selected, self.reversed)
  }
  let value = self.value()
  let edited = { text: splice(self.content, start, end, text), selected, }
  let next = self.formatted(self.composing.unwrap_or(value), edited)
  // 预编辑区里的修改属于同一次输入法组字，组字开始时已经记过一步
  let kind : EditKind? = if self.marked is Some(_) {
    None
  } else {
    if next == value && !self.formatters.is_empty() {
      // 输入的都被格式去掉了，不算编辑。原生编辑器里的内容要改回来，所以仍然重画
      cx.notify()
      return
    }
    let kind : EditKind? = if start == end && !text.is_empty() {
      Some(Typing)
    } else if start != end && text.is_empty() {
      Some(Deleting)
    } else {
      None
    }
    self.record_edit(kind, start, end, now)
    kind
  }
  self.set_value(next)
  self.reversed = reversed
  self.end_composition()
  let at = if next == edited { cursor } else { next.selected.1 }
  self.last_edit = kind.map(k => (k, at, now))
  self.changed(cx)
}

///|
/// 输入处理器的 `replace_and_mark_text`：替换后把新文字标成预编辑区。
pub fn TextInput::replace_and_mark_text_in_range(
  self : TextInput,
  range : (Int32, Int32)?,
  text : String,
  selected : (Int32, Int32)?,
  cx : Context[TextInput],
) -> Unit {
  let text = self.normalize(text)
  // 没有预编辑区时的空预编辑（输入法取消、平台重置）什么都不做，不能删选区
  if text.is_empty() && self.marked is None {
    return
  }
  let (start, end) = self.target_range(range)
  if self.marked is None {
    // 组字开始：整段组字结果作为一步撤销
    self.record_edit(None, start, end, cx.app().now())
    self.last_edit = None
    self.composing = Some(self.value())
  }
  self.set_content(splice(self.content, start, end, text))
  let len = text.length()
  self.marked = if len == 0 { None } else { Some((start, start + len)) }
  self.selected = match selected {
    Some((a, b)) => {
      let a = a.clamp(min=0, max=len)
      (start + a, start + b.clamp(min=a, max=len))
    }
    None => (start + len, start + len)
  }
  self.reversed = false
  if self.marked is None {
    // 组字取消：开始时替换掉的选区已经没了，剩下的内容要重新格式化
    if self.composing is Some(before) {
      self.set_value(self.formatted(before, self.value()))
    }
    self.end_composition()
  }
  self.changed(cx)
}

///|
fn TextInput::left(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  if self.arrows_mirrored(cx) {
    self.move_forward(window, cx)
  } else {
    self.move_backward(window, cx)
  }
}

///|
fn TextInput::right(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  if self.arrows_mirrored(cx) {
    self.move_backward(window, cx)
  } else {
    self.move_forward(window, cx)
  }
}

///|
/// 左右方向键要不要镜像（与 gpui-kit 的 `arrows_mirrored` 相同）：从右往左的段落
/// 从右边读起，右键朝开头走。代码输入框里的源码在任何布局方向下都是从左往右。
fn TextInput::arrows_mirrored(
  self : TextInput,
  cx : Context[TextInput],
) -> Bool {
  LayoutDirection::global(cx.app()).is_rtl() && !self.code_editor
}

///|
/// 光标往文字的开头走一个字形簇；有选区时收到选区起点。光标已经在最开头、没有
/// 选区时无处可走：按键交给外层（比如可以层层返回的命令面板），与 gpui-kit 相同。
fn TextInput::move_backward(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  let (start, end) = self.selected
  if start == end && start == 0 {
    window.propagate()
    return
  }
  if start == end {
    self.move_to(previous_boundary(self.content, start), cx)
  } else {
    self.move_to(start, cx)
  }
}

///|
/// 光标往文字的末尾走一个字形簇；有选区时收到选区终点。光标已经在最末尾、没有
/// 选区时同样把按键交给外层。
fn TextInput::move_forward(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  let (start, end) = self.selected
  if start == end && end == self.content.length() {
    window.propagate()
    return
  }
  if start == end {
    self.move_to(next_boundary(self.content, end), cx)
  } else {
    self.move_to(end, cx)
  }
}

///|
/// 扩选往开头走一个字形簇。
fn TextInput::select_backward(
  self : TextInput,
  cx : Context[TextInput],
) -> Unit {
  self.select_to(previous_boundary(self.content, self.cursor_offset()), cx)
}

///|
/// 扩选往末尾走一个字形簇。
fn TextInput::select_forward(self : TextInput, cx : Context[TextInput]) -> Unit {
  self.select_to(next_boundary(self.content, self.cursor_offset()), cx)
}

///|
/// 光标往开头走到上一个词的起点；有选区时收到选区起点。
fn TextInput::word_backward(self : TextInput, cx : Context[TextInput]) -> Unit {
  let (start, end) = self.selected
  if start == end {
    self.move_to(word_start_before(self.content, start), cx)
  } else {
    self.move_to(start, cx)
  }
}

///|
/// 光标往末尾走到下一个词的终点；有选区时收到选区终点。
fn TextInput::word_forward(self : TextInput, cx : Context[TextInput]) -> Unit {
  let (start, end) = self.selected
  if start == end {
    self.move_to(word_end_after(self.content, end), cx)
  } else {
    self.move_to(end, cx)
  }
}

///|
/// 上下移动光标的目标：同一列（连续上下移动时保持最初的列）的上一行或下一行；
/// 已经在第一行时到开头，在最后一行时到末尾（macOS 习惯）。返回目标和列。
fn TextInput::vertical_target(
  self : TextInput,
  delta : Int32,
) -> (Int32, Float) {
  let cursor = self.cursor_offset()
  guard self.layout is Some(layout) else {
    return (if delta < 0 { 0 } else { self.content.length() }, 0.0)
  }
  let (x, y) = layout.position_for_index(cursor)
  let goal = self.goal_x.unwrap_or(x)
  let row = layout.line_at(y + layout.line_height() / 2.0) + delta
  let target = if row < 0 {
    0
  } else if row >= layout.line_count() {
    self.content.length()
  } else {
    let (top, height) = layout.line_metrics(row)
    layout.index_for_position(goal, top + height / 2.0)
  }
  (target, goal)
}

///|
fn TextInput::vertical(
  self : TextInput,
  delta : Int32,
  select : Bool,
  cx : Context[TextInput],
) -> Unit {
  let (target, goal) = self.vertical_target(delta)
  if select {
    self.select_to(target, cx)
  } else {
    self.move_to(target, cx)
  }
  self.goal_x = Some(goal)
}

///|
/// 光标所在行的开头：多行时是这一段（换行符之间）的开头，单行时是 0。
fn TextInput::line_start(self : TextInput) -> Int32 {
  guard self.multiline else { return 0 }
  let mut i = self.cursor_offset()
  while i > 0 && self.content.code_unit_at(i - 1) != '\n' {
    i -= 1
  }
  i
}

///|
/// 光标所在行的末尾（换行符前）。
fn TextInput::line_end(self : TextInput) -> Int32 {
  let len = self.content.length()
  guard self.multiline else { return len }
  let mut i = self.cursor_offset()
  while i < len && self.content.code_unit_at(i) != '\n' {
    i += 1
  }
  i
}

///|
fn TextInput::backspace(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  // 光标在最开头、没有选区：没有东西可删，退格交给外层（比如命令面板退一层）
  let (start, end) = self.selected
  if start == end && start == 0 {
    window.propagate()
    return
  }
  self.delete_to(previous_boundary(self.content, self.cursor_offset()), cx)
}

///|
fn TextInput::delete(self : TextInput, cx : Context[TextInput]) -> Unit {
  self.delete_to(next_boundary(self.content, self.cursor_offset()), cx)
}

///|
fn TextInput::select_all(self : TextInput, cx : Context[TextInput]) -> Unit {
  self.selected = (0, self.content.length())
  self.reversed = false
  self.changed(cx)
}

///|
fn TextInput::selected_text(self : TextInput) -> String {
  let (start, end) = self.selected
  self.content.clamped_view(start~, end~).to_owned()
}

///|
fn TextInput::copy(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  if self.keyboard.keyboard_type is Password {
    return
  }
  if self.selected.0 != self.selected.1 {
    cx.app().write_clipboard(self.selected_text())
  } else {
    // 这里没有选中的文字：交给外层（比如复制窗口里选中的文字）
    window.propagate()
  }
}

///|
/// Escape：输入法正在组字时先收起预编辑区（文字留下），不管收没收，按键都继续交给
/// 外层，对话框、菜单、弹出框靠它关闭。
fn TextInput::escape(
  self : TextInput,
  window : Window,
  cx : Context[TextInput],
) -> Unit {
  if self.marked is Some(_) {
    self.accept_composition(cx)
    cx.notify()
  }
  window.propagate()
}

///|
fn TextInput::cut(self : TextInput, cx : Context[TextInput]) -> Unit {
  if self.keyboard.keyboard_type is Password {
    return
  }
  if self.selected.0 != self.selected.1 {
    cx.app().write_clipboard(self.selected_text())
    self.replace_text_in_range(Some(self.selected), "", cx)
  }
}

///|
fn TextInput::paste(self : TextInput, cx : Context[TextInput]) -> Unit {
  let app = cx.app()
  if app.read_clipboard() is Some(text) {
    self.paste_text(text, cx)
  } else if app.paste_request is Some(request) &&
    app.clipboard_has_text() &&
    app.active_window() is Some(window) {
    request(window, cx.entity())
  }
}

///|
/// 粘贴已由平台授权并交付的文本，不再读取系统剪贴板。粘贴单独算一步撤销。
pub fn TextInput::paste_text(
  self : TextInput,
  text : String,
  cx : Context[TextInput],
) -> Unit {
  guard !text.is_empty() else { return }
  self.last_edit = None
  self.replace_text_in_range(None, text, cx)
  self.last_edit = None
}

///|
/// 删除光标到 `target` 之间的文字（有选区时删除选区）。直接按范围删除、不先
/// 改选区，撤销时恢复的是删除前的光标位置。
fn TextInput::delete_to(
  self : TextInput,
  target : Int32,
  cx : Context[TextInput],
) -> Unit {
  let (start, end) = self.selected
  let range = if start != end {
    (start, end)
  } else if target < start {
    (target, start)
  } else {
    (start, target)
  }
  if range.0 != range.1 {
    self.replace_text_in_range(Some(range), "", cx)
  }
}

///|
/// 选中 `offset` 处的词（双击）；在空白或标点上时选中那一段。
fn TextInput::select_word_at(
  self : TextInput,
  offset : Int32,
  cx : Context[TextInput],
) -> Unit {
  let (start, end) = word_range_at(self.content, offset)
  self.selected = (start, end)
  self.reversed = false
  self.changed(cx)
}

///|
/// 行尾给光标留出宽度，空光标和占位符按同一可用宽度对齐。
fn TextInput::visible_width(self : TextInput) -> Float {
  (self.bounds.width - cursor_width).max(0.0)
}

///|
fn TextInput::single_line_offset(
  self : TextInput,
  layout : @text.TextLayout,
  caret : Float,
  align : TextAlign,
) -> Float {
  let visible = self.visible_width()
  let mut left = 0.0F
  let mut right = layout.width()
  // 排版宽度不计行尾空白。编辑时要保留这些位置，包括从右往左的行末。
  let end = self.content.length()
  if self.mask is None &&
    self.content.get_char(end - 1) is Some(ch) &&
    ch.is_whitespace() {
    let tail = if self.cursor_offset() == end {
      caret
    } else {
      layout.position_for_index(end).0
    }
    left = left.min(tail)
    right = right.max(tail)
  }
  if right - left <= visible {
    @text.line_align_offset(right - left, visible, align) - left
  } else {
    // 保留上次滚动位置，先消除两端留白，再让光标留在可见范围。
    self.offset_x
    .clamp(min=visible - right, max=-left)
    .clamp(min=-caret, max=visible - caret)
  }
}

///|
/// 鼠标位置（窗口坐标）对应的文本偏移。
fn TextInput::index_for_mouse(self : TextInput, position : Point) -> Int32 {
  match self.layout {
    Some(layout) => {
      let index = layout.index_for_position(
        position.x - (self.bounds.x + self.offset_x),
        position.y - self.bounds.y + self.scroll_y,
      )
      // 同一帧内可能先收到删除，再收到拖动，上一帧的排版包含已删掉的字符。
      match self.mask {
        Some(mask) => mask.offsets[index.min(mask.text.length())]
        None => index.min(self.content.length())
      }
    }
    None => 0
  }
}

///|
/// 光标和输入法候选框使用同一行的几何信息。占位符不能被选中。
fn TextInput::caret_bounds(self : TextInput, index : Int32) -> @scene.Bounds {
  let (x, y, height) = match self.layout {
    Some(layout) => {
      let (x, y) = layout.position_for_index(self.display_index(index))
      (x, y, layout.line_metrics(layout.line_at(y)).1)
    }
    None => (0.0, 0.0, self.line_height)
  }
  // 行首左边有空位时把光标放在首字形之前，不能盖住笔画或越过裁剪区。
  let offset = if self.layout is Some(_) && x == 0.0 && self.offset_x > 0.0 {
    (self.offset_x - cursor_width).max(0.0)
  } else {
    self.offset_x
  }
  @scene.Bounds::new(
    self.bounds.x + offset + x,
    self.bounds.y - self.scroll_y + y,
    cursor_width,
    height,
  )
}

///|
/// 光标（有预编辑时为预编辑区起点）在窗口中的矩形。
fn TextInput::cursor_bounds(self : TextInput) -> @scene.Bounds {
  let index = match self.marked {
    Some((start, _)) => start
    None => self.cursor_offset()
  }
  self.caret_bounds(index)
}

///|
let cursor_width : Float = 2.0

///|
pub impl Render for TextInput with fn render(self, window, cx) {
  // 布局和绘制读 `self.style`，这里取一次，保证同一帧用的是同一份
  let style = self.style()
  self.style = style
  let root = div()
    .w_full()
    .px(style.padding_x)
    .py(style.padding_y)
    .rounded(style.corner_radius)
    .border(style.border_width)
    .border_color(style.border_color)
    .bg(style.background)
    .focus(s => s.border_color(style.focus_border_color))
  if style.text_color is Some(color) {
    root.text_color(color) |> ignore
  }
  root
  .cursor(Text)
  .track_focus(self.focus)
  .key_context(
    if self.extra_context.is_empty() {
      "TextInput"
    } else {
      "TextInput \{self.extra_context}"
    },
  )
  .on_action(
    input_backspace,
    cx.handler((this, window, cx) => this.backspace(window, cx)),
  )
  .on_action(input_delete, cx.handler((this, _, cx) => this.delete(cx)))
  .on_action(
    input_left,
    cx.handler((this, window, cx) => this.left(window, cx)),
  )
  .on_action(
    input_right,
    cx.handler((this, window, cx) => this.right(window, cx)),
  )
  .on_action(
    input_select_left,
    cx.handler((this, _, cx) => {
      if this.arrows_mirrored(cx) {
        this.select_forward(cx)
      } else {
        this.select_backward(cx)
      }
    }),
  )
  .on_action(
    input_select_right,
    cx.handler((this, _, cx) => {
      if this.arrows_mirrored(cx) {
        this.select_backward(cx)
      } else {
        this.select_forward(cx)
      }
    }),
  )
  .on_action(
    input_home,
    cx.handler((this, _, cx) => this.move_to(this.line_start(), cx)),
  )
  .on_action(
    input_end,
    cx.handler((this, _, cx) => this.move_to(this.line_end(), cx)),
  )
  .on_action(
    input_select_home,
    cx.handler((this, _, cx) => this.select_to(this.line_start(), cx)),
  )
  .on_action(
    input_select_end,
    cx.handler((this, _, cx) => this.select_to(this.line_end(), cx)),
  )
  .on_action(input_select_all, cx.handler((this, _, cx) => this.select_all(cx)))
  .on_action(
    input_word_left,
    cx.handler((this, _, cx) => {
      if this.arrows_mirrored(cx) {
        this.word_forward(cx)
      } else {
        this.word_backward(cx)
      }
    }),
  )
  .on_action(
    input_word_right,
    cx.handler((this, _, cx) => {
      if this.arrows_mirrored(cx) {
        this.word_backward(cx)
      } else {
        this.word_forward(cx)
      }
    }),
  )
  .on_action(
    input_select_word_left,
    cx.handler((this, _, cx) => {
      let target = if this.arrows_mirrored(cx) {
        word_end_after(this.content, this.cursor_offset())
      } else {
        word_start_before(this.content, this.cursor_offset())
      }
      this.select_to(target, cx)
    }),
  )
  .on_action(
    input_select_word_right,
    cx.handler((this, _, cx) => {
      let target = if this.arrows_mirrored(cx) {
        word_start_before(this.content, this.cursor_offset())
      } else {
        word_end_after(this.content, this.cursor_offset())
      }
      this.select_to(target, cx)
    }),
  )
  .on_action(
    input_delete_word_left,
    cx.handler((this, _, cx) => {
      this.delete_to(word_start_before(this.content, this.cursor_offset()), cx)
    }),
  )
  .on_action(
    input_delete_word_right,
    cx.handler((this, _, cx) => {
      this.delete_to(word_end_after(this.content, this.cursor_offset()), cx)
    }),
  )
  .on_action(
    input_delete_to_start,
    cx.handler((this, _, cx) => this.delete_to(this.line_start(), cx)),
  )
  .on_action(
    input_undo,
    cx.handler((this, window, cx) => {
      // 没有可撤销的：交给外层（包着输入框的视图可能有自己的撤销）
      if this.undo_stack.is_empty() {
        window.propagate()
      } else {
        this.undo(cx)
      }
    }),
  )
  .on_action(
    input_redo,
    cx.handler((this, window, cx) => {
      if this.redo_stack.is_empty() {
        window.propagate()
      } else {
        this.redo(cx)
      }
    }),
  )
  .on_action(
    input_copy,
    cx.handler((this, window, cx) => this.copy(window, cx)),
  )
  .on_action(
    input_escape,
    cx.handler((this, window, cx) => this.escape(window, cx)),
  )
  .on_action(input_cut, cx.handler((this, _, cx) => this.cut(cx)))
  .on_action(input_paste, cx.handler((this, _, cx) => this.paste(cx)))
  .on_action(input_doc_start, cx.handler((this, _, cx) => this.move_to(0, cx)))
  .on_action(
    input_doc_end,
    cx.handler((this, _, cx) => this.move_to(this.content.length(), cx)),
  )
  |> ignore
  // 单行时不处理上下键和换行，按键交给外层
  if self.multiline {
    root
    .on_action(
      input_up,
      cx.handler((this, _, cx) => this.vertical(-1, false, cx)),
    )
    .on_action(
      input_down,
      cx.handler((this, _, cx) => this.vertical(1, false, cx)),
    )
    .on_action(
      input_select_up,
      cx.handler((this, _, cx) => this.vertical(-1, true, cx)),
    )
    .on_action(
      input_select_down,
      cx.handler((this, _, cx) => this.vertical(1, true, cx)),
    )
    .on_action(
      input_newline,
      cx.handler((this, _, cx) => this.replace_text_in_range(None, "\n", cx)),
    )
    |> ignore
  }
  if window.a11y_on {
    self.describe_for_accessibility(root, cx)
  }
  root
  .child(
    AnyElement::new(TextInputElement::{
      input: cx.entity(),
      text_style: default_text,
      display: None,
      placeholder_bounds: None,
      hitbox: None,
    }),
  )
  .into_any()
}

///|
/// 输入框里的文字区域：宽度占满父元素，单行时一行高，多行时按折行后的行数；
/// 绘制选区、文字、预编辑下划线和光标，获得焦点时登记输入处理器。
priv struct TextInputElement {
  input : Entity[TextInput]
  mut text_style : ResolvedText
  /// 本帧要画的排版（内容或占位文字）
  mut display : @text.TextLayout?
  mut placeholder_bounds : @scene.Bounds?
  mut hitbox : HitboxId?
}

///|
/// 两块文字的首行基线重合时，基线上下各取两者需要的较大空间。
priv struct AlignedLines {
  editor : @text.TextLayout
  hint : @text.TextLayout
  editor_height : Float
  hint_height : Float
}

///|
fn AlignedLines::baseline_delta(self : AlignedLines, rounded : Bool) -> Float {
  match
    (
      self.editor.first_baseline(round_baseline=rounded),
      self.hint.first_baseline(round_baseline=rounded),
    ) {
    (Some(editor), Some(hint)) => editor - hint
    _ => 0.0
  }
}

///|
fn AlignedLines::height(self : AlignedLines) -> Float {
  let delta = self.baseline_delta(false)
  self.editor_height.max(self.hint_height + delta) - delta.min(0.0)
}

///|
fn TextInput::aligned_lines(
  self : TextInput,
  system : @text.TextSystem,
  style : @text.TextStyle,
  display : @text.TextLayout,
  wrap_width : Float?,
) -> AlignedLines {
  let empty = self.content.is_empty()
  let hint = if empty {
    display
  } else {
    system.layout(
      self.placeholder,
      style,
      wrap_width?,
      auto_line_height=self.auto_line_height,
    )
  }
  // 空行没有字形。用同一样式的空格取得主字体基线，空行仍按样式行高计。
  let editor = if empty || display.first_baseline() is None {
    system.layout(" ", style)
  } else {
    display
  }
  let reserved = Float::from_int(self.min_lines.unwrap_or(1)) *
    style.line_height
  {
    editor,
    hint,
    editor_height: if empty {
      reserved
    } else {
      display.line_metrics(self.max_lines).0.max(reserved)
    },
    hint_height: hint.line_metrics(if empty { self.max_lines } else { 1 }).0,
  }
}

///|
/// 保留编辑区的可滚动高度。占位符可以借用内边距，不能画出输入框。
fn TextInputElement::align_lines(
  self : TextInputElement,
  state : TextInput,
  window : Window,
  display : @text.TextLayout,
  wrap_width : Float?,
) -> Unit {
  let lines = state.aligned_lines(
    window.text_system(),
    self.text_style.style,
    display,
    wrap_width,
  )
  let bounds = state.bounds
  let extra = (lines.height().min(bounds.height) - lines.editor_height).max(0.0)
  // 内边距不足时一起移动编辑区和占位符，优先保留共同基线。
  let padding = state.style.padding_y
  let delta = lines.baseline_delta(false)
  let min_y = (-padding - delta).max(0.0).min(extra)
  let max_y = (bounds.height + padding - lines.hint_height - delta)
    .min(extra)
    .max(min_y)
  let dy = (extra * 0.5).clamp(min=min_y, max=max_y)
  state.bounds = { ..bounds, y: bounds.y + dy, height: bounds.height - extra, }
  if state.content.is_empty() {
    let height = lines.hint_height.min(bounds.height)
    let offset = dy + lines.baseline_delta(window.round_text_baseline)
    self.placeholder_bounds = Some({
      ..bounds,
      y: bounds.y +
      offset.clamp(min=-padding, max=bounds.height - height + padding),
      height,
    })
  }
}

///|
impl Element for TextInputElement with fn request_layout(self, window) {
  self.text_style = window.text_style()
  let state = self.input.read(window.app())
  let style = self.text_style.style
  guard state.multiline else {
    return window.request_layout(
      { ..Style::new(), width: Fraction(1.0), height: Px(style.line_height), },
      [],
    )
  }
  // 给行尾的光标留出宽度，只测量前 max_lines 个视觉行的总高度。
  let text_system = window.text_system()
  let text = if state.content.is_empty() {
    state.placeholder
  } else {
    state.content
  }
  let max_lines = state.max_lines
  let min_lines = state.min_lines.unwrap_or(1)
  let min_height = Float::from_int(min_lines) * style.line_height
  let auto_line_height = state.auto_line_height
  let rounding = window.layout_state.rounding
  let align = state.align_placeholder_baseline && !state.placeholder.is_empty()
  // 隐藏的占位符首行也影响测量。区分空态与内容恰好等于占位符的情况。
  let hint_key = if !align {
    ""
  } else if state.content.is_empty() {
    "empty"
  } else {
    "\{state.placeholder.length()}\u{2}\{state.placeholder}"
  }
  window.request_measured_layout(
    { ..Style::new(), width: Fraction(1.0), },
    (known_width, _, available_width, _) => {
      // 和文字元素一样：宽度不确定（最小内容、最大内容）时不折行，见
      // `text_available_width`
      let wrap = text_available_width(known_width, available_width)
      let wrap_width = wrap.map(w => (w - cursor_width).max(0.0))
      let layout = text_system.layout(
        text,
        style,
        auto_line_height~,
        wrap_width?,
      )
      let height = if align {
        state.aligned_lines(text_system, style, layout, wrap_width).height()
      } else {
        layout.line_metrics(max_lines).0.max(min_height)
      }
      (
        wrap.unwrap_or(text_extent(layout.width(), rounding) + cursor_width),
        height,
      )
    },
    key="\{min_lines}\u{2}\{max_lines}\u{2}\{auto_line_height}\u{2}\{hint_key}\u{2}" +
      text_measure_key(text, style),
  )
}

///|
impl Element for TextInputElement with fn prepaint(self, bounds, window) {
  let state = self.input.read(window.app())
  let text_system = window.text_system()
  let style = self.text_style.style
  state.bounds = bounds
  state.line_height = style.line_height
  self.placeholder_bounds = None
  let wrap_width : Float? = if state.multiline {
    Some(state.visible_width())
  } else {
    None
  }
  let auto_line_height = state.auto_line_height
  if state.content.is_empty() {
    state.layout = None
    state.offset_x = if state.multiline {
      0.0
    } else {
      @text.line_align_offset(0.0, state.visible_width(), self.text_style.align)
    }
    state.scroll_y = 0.0
    state.max_scroll_y = 0.0
    self.display = if state.placeholder.is_empty() {
      None
    } else {
      let layout = text_system.layout(
        state.placeholder,
        style,
        wrap_width?,
        auto_line_height~,
      )
      if state.align_placeholder_baseline {
        self.align_lines(state, window, layout, wrap_width)
      } else {
        state.line_height = layout.line_metrics(0).1
        if state.multiline && state.min_lines is Some(reserved) {
          // 空编辑区按正文行高居中。首行对齐时一并移动裁剪区，最多使用下内边距，
          // 避免裁掉末行的下伸部分，也不让占位文字越过输入框的边界。
          let empty_height = Float::from_int(reserved) * style.line_height
          let extra = layout.line_metrics(state.max_lines).0.min(bounds.height) -
            empty_height
          if extra > 0.0 {
            let dy = (extra * 0.5).min(state.style.padding_y)
            state.bounds = { ..bounds, y: bounds.y + dy, }
          }
        }
      }
      Some(layout)
    }
  } else {
    let layout = text_system.layout(
      match state.mask {
        Some(mask) => mask.text
        None => state.content
      },
      style,
      wrap_width?,
      auto_line_height~,
    )
    state.layout = Some(layout)
    self.display = Some(layout)
    let (x, y) = layout.position_for_index(
      state.display_index(state.cursor_offset()),
    )
    if state.multiline {
      if state.align_placeholder_baseline && !state.placeholder.is_empty() {
        self.align_lines(state, window, layout, wrap_width)
      }
      let bounds = state.bounds
      // 文字倍数变了：滚动位置按比例换算，看着的行不动；正在输入的还要露出光标
      let scale = self.text_style.scale
      if state.text_scale != scale {
        state.scroll_y *= scale / state.text_scale
        state.text_scale = scale
        state.autoscroll = state.autoscroll || state.focus.is_focused(window)
      }
      // 编辑或移动光标后让光标所在行露出来；滚轮滚过的位置不动
      state.max_scroll_y = (layout.height() - bounds.height).max(0.0)
      let mut scroll = state.scroll_y
      if state.autoscroll {
        if y < scroll {
          scroll = y
        }
        let bottom = y + layout.line_metrics(layout.line_at(y)).1
        if bottom > scroll + bounds.height {
          scroll = bottom - bounds.height
        }
      }
      state.scroll_y = scroll.clamp(min=0.0, max=state.max_scroll_y)
    } else {
      state.offset_x = state.single_line_offset(
        layout,
        x,
        self.text_style.align,
      )
    }
  }
  state.autoscroll = false
  self.hitbox = Some(
    window.insert_hitbox(
      if state.align_placeholder_baseline {
        bounds
      } else {
        state.bounds
      },
      cursor=Text,
    ),
  )
  if window.inspecting {
    let index = window.inspect_record(
      Input,
      bounds,
      text=match state.mask {
        Some(mask) => mask.text
        None => state.content
      },
      color=self.text_style.color,
      focus=state.focus.id,
      hitbox?=self.hitbox,
      clickable=true,
      enter=true,
    )
    if state.content.is_empty() && !state.placeholder.is_empty() {
      window.inspect_record(
        Text,
        self.placeholder_bounds.unwrap_or(state.bounds),
        text=state.placeholder,
        color=state.style.placeholder_color,
      )
      |> ignore
    }
    window.inspect_exit(index)
  }
}

///|
impl Element for TextInputElement with fn paint(self, _bounds, window) {
  let app = window.app()
  let input = self.input
  let state = input.read(app)
  let bounds = state.bounds
  let focused = state.focus.is_focused(window)
  if state.content.is_empty() && self.display is Some(layout) {
    let hint = self.placeholder_bounds.unwrap_or(bounds)
    let x = if state.multiline {
      hint.x
    } else {
      hint.x +
      layout.align_offset(0, state.visible_width(), self.text_style.align)
    }
    window.with_content_mask(hint, () => {
      window.paint_text(layout, x, hint.y, state.style.placeholder_color)
    })
  }
  window.with_content_mask(bounds, () => {
    let (start, end) = state.selected
    let origin_x = bounds.x + state.offset_x
    let origin_y = bounds.y - state.scroll_y
    if focused && start != end && state.layout is Some(layout) {
      for
        rect in layout.range_bounds(
          state.display_index(start, start=true),
          state.display_index(end),
        ) {
        window.paint_quad(
          @scene.Bounds::new(
            origin_x + rect.x,
            origin_y + rect.y,
            rect.width,
            rect.height,
          ),
          background=state.style.selection_color,
        )
      }
    }
    if !state.content.is_empty() && self.display is Some(layout) {
      window.paint_text(layout, origin_x, origin_y, self.text_style.color)
    }
    if state.marked is Some((m0, m1)) && state.layout is Some(layout) {
      for
        rect in layout.range_bounds(
          state.display_index(m0, start=true),
          state.display_index(m1),
        ) {
        window.paint_quad(
          @scene.Bounds::new(
            origin_x + rect.x,
            origin_y + rect.bottom() - 1.0,
            rect.width,
            1.0,
          ),
          background=self.text_style.color,
        )
      }
    }
    if focused && start == end {
      // 编辑或移动光标后先亮半个周期，之后亮灭交替；到下一次切换时重绘
      let now = app.now()
      if !state.was_focused {
        state.blink_epoch = now
      }
      let phase = if app.caret_blink {
        ((now - state.blink_epoch) / caret_blink_interval).floor()
      } else {
        0.0
      }
      if phase.to_int() % 2 == 0 {
        window.paint_quad(
          state.caret_bounds(state.cursor_offset()),
          background=state.style.caret_color,
        )
      }
      if app.caret_blink {
        window.request_frame_at(
          state.blink_epoch + (phase + 1.0) * caret_blink_interval,
        )
      }
    }
  })
  // 组字时失去焦点：按原样接受预编辑文字，平台层关输入法时会丢掉组字
  if !focused && state.marked is Some(_) {
    input.update(app, (this, cx) => this.accept_composition(cx))
  }
  state.was_focused = focused
  window.handle_input(
    state.focus,
    {
      replace_text: (range, text) => {
        input.update(app, (this, cx) => {
          this.replace_text_in_range(range, text, cx)
        })
      },
      replace_and_mark_text: (range, text, selected) => {
        input.update(app, (this, cx) => {
          this.replace_and_mark_text_in_range(range, text, selected, cx)
        })
      },
      cursor_bounds: () => Some(input.read(app).cursor_bounds()),
      text: () => input.read(app).content,
      selected_range: () => input.read(app).selected,
    },
    keyboard=state.keyboard,
    set_selection=range => {
      input.update(app, (this, cx) => {
        let selection = this.clamp_range(range)
        if selection != this.selected {
          this.selected = selection
          this.reversed = false
          this.last_edit = None
          this.changed(cx)
        }
      })
    },
  )
  // 触屏选择激活时，登记操作选区的接口（手柄、菜单、放大镜都靠它）
  if focused && window.touch_selection_key() == Some(state.touch_key()) {
    window.register_selection_owner(TextInput::touch_owner(input, window, app))
  }
  guard self.hitbox is Some(hitbox) else { return }
  // 按下定位光标（按住 Shift 时扩选），拖动时扩选；松开结束拖动，不论鼠标在哪
  window.on_mouse_event((event, phase, window, app) => {
    guard phase is Bubble else { return }
    match event {
      // 手指长按：选词并显示手柄和菜单，不是鼠标右键的上下文菜单
      Down(e) if e.button is Right &&
        window.touch_input() &&
        window.is_hovered(hitbox) =>
        input.update(app, (this, cx) => {
          this.touch_select(window, input, Some(e.position), cx)
        })
      Down(e) if e.button is Left && window.is_hovered(hitbox) =>
        input.update(app, (this, cx) => {
          window.end_touch_selection()
          // 组字时点击输入框：按原样接受预编辑文字，并让输入法结束这次组字
          let index = this.index_for_mouse(e.position)
          if this.marked is Some(_) {
            this.accept_composition(cx)
            this.last_edit = None
            window.reset_ime()
          }
          let index = index.min(this.content.length())
          match window.click_count() {
            // 双击选词，三击全选
            2 => {
              this.select_word_at(index, cx)
              if window.touch_input() {
                // 触屏双击选词：和长按一样显示手柄和菜单
                this.touch_select(window, input, None, cx)
              }
            }
            n if n >= 3 => this.select_all(cx)
            _ => {
              this.selecting = true
              if e.modifiers.shift {
                this.select_to(index, cx)
              } else {
                this.move_to(index, cx)
              }
            }
          }
        })
      Move(e) if input.read(app).selecting =>
        input.update(app, (this, cx) => {
          this.select_to(this.index_for_mouse(e.position), cx)
        })
      Up(e) if e.button is Left => input.read(app).selecting = false
      _ => ()
    }
  })
  if state.multiline {
    window.register_content_scroll(Editor(input.id()), hitbox, Bubble, (
      e,
      _,
      window,
      app,
    ) => {
      let this = input.read(app)
      let before = this.scroll_y
      this.scroll_y = (before - e.delta_y).clamp(min=0.0, max=this.max_scroll_y)
      if this.scroll_y != before {
        input.notify(app)
        window.stop_propagation()
      }
    })
  }
}

///|
/// 把 `text` 的 [`start`, `end`) 换成 `insert`。
fn splice(text : String, start : Int32, end : Int32, insert : String) -> String {
  let builder = StringBuilder()
  builder.write_view(text.clamped_view(start=0, end=start))
  builder.write_string(insert)
  builder.write_view(text.clamped_view(start=end, end=text.length()))
  builder.to_string()
}

///|
/// 单行输入框不接受换行，粘贴进来的换行换成空格。
fn single_line(text : String) -> String {
  if text.contains_char('\n') || text.contains_char('\r') {
    text
    .replace_all(old="\r\n", new=" ")
    .replace_all(old="\n", new=" ")
    .replace_all(old="\r", new=" ")
  } else {
    text
  }
}

///|
/// 多行输入框里的换行统一成 `\n`。
fn normalize_newlines(text : String) -> String {
  if text.contains_char('\r') {
    text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
  } else {
    text
  }
}

///|
/// 字形簇边界（UTF-16 偏移），含 0 和文本长度。
fn grapheme_boundaries(text : String) -> Array[Int32] {
  let boundaries = [0]
  let mut offset = 0
  for g in @segmentation.graphemes(text[:]).iter() {
    offset += g.length()
    boundaries.push(offset)
  }
  boundaries
}

///|
/// `offset` 之前最近的字形簇边界。
fn previous_boundary(text : String, offset : Int32) -> Int32 {
  let mut previous = 0
  for b in grapheme_boundaries(text) {
    if b >= offset {
      break
    }
    previous = b
  }
  previous
}

///|
/// `offset` 之后最近的字形簇边界。
fn next_boundary(text : String, offset : Int32) -> Int32 {
  for b in grapheme_boundaries(text) {
    if b > offset {
      return b
    }
  }
  text.length()
}

///|
/// 词段：(起点, 终点, 是否是词)。按 UAX #29 切分，其中连续的汉字（UAX #29 把每个汉字
/// 切成一段）再按词典合并成词，见 `cjk_words.mbt`。只含空白或标点的段不算词。
fn word_segments(text : String) -> Array[(Int32, Int32, Bool)] {
  let raw = []
  let mut offset = 0
  for segment in @segmentation.word_segments(text[:]).iter() {
    let end = offset + segment.length()
    let mut han : Char? = None
    for c in segment {
      if is_han(c) {
        han = Some(c)
      }
      break
    }
    raw.push((offset, end, segment.iter().any(is_word_char), han))
    offset = end
  }
  refine_cjk_segments(raw)
}

///|
/// 不是空白、也不是 ASCII 或常见全角 / CJK 标点的字符。
fn is_word_char(c : Char) -> Bool {
  if c.is_whitespace() || c.is_ascii_punctuation() || c.is_control() {
    return false
  }
  let code = c.to_int()
  !((code >= 0x2000 && code <= 0x206F) ||
  (code >= 0x3000 && code <= 0x303F) ||
  (code >= 0xFF00 && code <= 0xFF0F) ||
  (code >= 0xFF1A && code <= 0xFF20) ||
  (code >= 0xFF3B && code <= 0xFF40) ||
  (code >= 0xFF5B && code <= 0xFF65))
}

///|
/// `offset` 之前最近的词的起点（Option-左方向键）；前面没有词时为 0。
fn word_start_before(text : String, offset : Int32) -> Int32 {
  let mut result = 0
  for segment in word_segments(text) {
    let (start, _, is_word) = segment
    if start >= offset {
      break
    }
    if is_word {
      result = start
    }
  }
  result
}

///|
/// `offset` 之后最近的词的终点（Option-右方向键）；后面没有词时为文本长度。
fn word_end_after(text : String, offset : Int32) -> Int32 {
  for segment in word_segments(text) {
    let (_, end, is_word) = segment
    if is_word && end > offset {
      return end
    }
  }
  text.length()
}

///|
/// `offset` 所在的词段；在文本末尾时取最后一段。
fn word_range_at(text : String, offset : Int32) -> (Int32, Int32) {
  let segments = word_segments(text)
  for segment in segments {
    let (start, end, _) = segment
    if offset >= start && offset < end {
      return (start, end)
    }
  }
  match segments.last() {
    Some((start, end, _)) => (start, end)
    None => (0, 0)
  }
}
