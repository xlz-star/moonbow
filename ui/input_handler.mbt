///|
/// 文字输入元素交给窗口的输入处理器，平台的输入法和键入的字符经由它修改文本。
/// 范围都是元素文本里的 UTF-16 偏移 `(起点, 终点)`。
pub(all) struct InputHandler {
  /// 用 `text` 替换 `range`，结束预编辑。`range` 省略时替换预编辑区，
  /// 没有预编辑区时替换选区。
  replace_text : ((Int32, Int32)?, String) -> Unit
  /// 用 `text` 替换 `range`（省略时规则同上），并把它标成预编辑区；
  /// `selected` 是预编辑文字内的选区（相对 `text`），省略时光标放在末尾。
  /// `text` 为空表示取消预编辑。
  replace_and_mark_text : ((Int32, Int32)?, String, (Int32, Int32)?) -> Unit
  /// 光标（有预编辑时为预编辑区起点）在窗口中的矩形，逻辑像素；输入法据此摆放候选框。
  cursor_bounds : () -> @scene.Bounds?
  /// 元素的全部文本。
  text : () -> String
  /// 当前选区；为空时就是光标位置。
  selected_range : () -> (Int32, Int32)
}

///|
/// 移动端软键盘布局。键盘类型不限制粘贴、自动填充或硬件键盘输入。
#derive(Eq, Debug)
pub(all) enum KeyboardType {
  Text
  Number
  Email
  /// 单行密码。TextInput 按字素遮罩，禁用复制、剪切和撤销历史。
  Password
  Url
  /// 带小数分隔符的数字键盘，分隔符由系统区域设置决定。
  Decimal
}

///|
#derive(Eq, Debug)
pub(all) enum ReturnKey {
  Default
  /// 先向焦点路径发送 Enter，未被处理时结束编辑。
  Done
  /// 先向焦点路径发送 Enter，未被处理时按 Tab 顺序前进。
  Next
  /// 多行框直接插入换行，避免触发表单提交。
  Newline
}

///|
/// 系统输入法提示。一次性码提示与数字键盘可以独立使用。
#derive(Eq, Debug)
pub(all) struct KeyboardOptions {
  keyboard_type : KeyboardType
  return_key : ReturnKey
  one_time_code : Bool
}

///|
priv struct RegisteredInput {
  focus : Int32
  handler : InputHandler
  keyboard : KeyboardOptions
  set_selection : (((Int32, Int32)) -> Unit)?
  /// 外层的滚动容器，从外到内，见 `Window::reveal_input`
  scrollers : Array[ScrollFrame]
}

///|
/// 在绘制阶段登记输入处理器：`focus` 获得焦点时，后续的键入字符和输入法事件交给它。
pub fn Window::handle_input(
  self : Window,
  focus : FocusHandle,
  handler : InputHandler,
  set_selection? : ((Int32, Int32)) -> Unit,
  keyboard~ : KeyboardOptions = {
    keyboard_type: Text,
    return_key: Default,
    one_time_code: false,
  },
) -> Unit {
  if focus.is_focused(self) {
    let handler = if self.transform.is_identity() {
      handler
    } else {
      // 输入法要窗口坐标：光标矩形换成变换后的包围盒
      let transform = self.transform
      {
        ..handler,
        cursor_bounds: () => {
          (handler.cursor_bounds)().map(b => transform.map_bounds(b))
        },
      }
    }
    self.next_input_handler = Some({
      focus: focus.id,
      handler,
      keyboard,
      set_selection,
      scrollers: self.scroll_frames.copy(),
    })
  }
}

///|
/// 上一帧登记的输入处理器；登记它的元素之后失去焦点时不再生效，窗口被模态子窗口挡住时也
/// 没有。
pub fn Window::active_input_handler(self : Window) -> InputHandler? {
  match self.input_handler {
    Some(input) if self.focused == Some(input.focus) && !self.is_blocked() =>
      Some(input.handler)
    _ => None
  }
}

///|
/// 当前获得焦点的编辑器的键盘提示，失焦后立即失效。
pub fn Window::keyboard_options(self : Window) -> KeyboardOptions? {
  match self.input_handler {
    Some(input) if self.focused == Some(input.focus) => Some(input.keyboard)
    _ => None
  }
}

///|
/// 系统输入法移动光标或改变选区，范围为绝对 UTF-16 偏移。
pub fn Window::dispatch_ime_selection(
  self : Window,
  range : (Int32, Int32),
) -> Unit {
  if self.input_handler is Some(input) &&
    self.focused == Some(input.focus) &&
    input.set_selection is Some(set_selection) {
    self.app.update(() => set_selection(range))
  }
}

///|
/// 窗口坐标 `position` 是不是点在正在输入的控件上：跟踪这个焦点的元素（含内边距和边框），
/// 或者它的选择手柄、框架自绘的编辑菜单。被上层挡住的不算，没有正在输入的控件时是 `false`。
/// 基于最近一帧；软键盘由宿主控制去留时，点在别处据此收起。
pub fn Window::text_input_contains(self : Window, position : Point) -> Bool {
  guard self.input_handler is Some(input) && self.focused == Some(input.focus) else {
    return false
  }
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let hitbox = self.hitboxes[i]
    if hitbox.contains(position) {
      if hitbox.focus == input.focus {
        return true
      }
      if hitbox.occlude {
        return false
      }
    }
  }
  false
}

///|
/// 窗口坐标 `position` 处有没有能点的元素：声明了点击的，或者处理按下并指定了指针形状的
/// （滑块、分隔条、标签）。只是能聚焦的、可选中的静态文字、只拦截按下的容器不算，被上层
/// 挡住的不算。基于最近一帧；软键盘由宿主控制去留时，点这些元素键盘保持原状。
pub fn Window::clickable_contains(self : Window, position : Point) -> Bool {
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let hitbox = self.hitboxes[i]
    if hitbox.contains(position) {
      if hitbox.clickable {
        return true
      }
      if hitbox.occlude {
        return false
      }
    }
  }
  false
}

///|
/// 当前是否有获得焦点的文字输入元素；平台层据此开关输入法。
pub fn Window::accepts_text_input(self : Window) -> Bool {
  self.active_input_handler() is Some(_)
}

///|
/// 输入法的预编辑文字变化：`text` 为空表示预编辑结束；`selected` 是预编辑文字内
/// 的选区（UTF-16 偏移）。没有获得焦点的输入元素时忽略。
pub fn Window::dispatch_ime_preedit(
  self : Window,
  text : String,
  selected : (Int32, Int32)?,
) -> Unit {
  if self.active_input_handler() is Some(handler) {
    self.input_reveal.typed = true
    self.app.update(() => (handler.replace_and_mark_text)(None, text, selected))
  }
}

///|
/// 输入法提交文字：替换预编辑区（没有时替换选区）。
pub fn Window::dispatch_ime_commit(self : Window, text : String) -> Unit {
  if self.active_input_handler() is Some(handler) {
    self.input_reveal.typed = true
    self.app.update(() => (handler.replace_text)(None, text))
  }
}

///|
/// 请求平台层结束输入法当前的组字（元素已经按原样接受了预编辑文字）。
pub fn Window::reset_ime(self : Window) -> Unit {
  self.ime_reset = true
}

///|
/// 取走结束组字的请求；平台层在处理完事件后调用。
pub fn Window::take_ime_reset(self : Window) -> Bool {
  let requested = self.ime_reset
  self.ime_reset = false
  requested
}

///|
/// 输入法要求删掉光标（或选区）前 `before`、后 `after` 个 UTF-8 字节的文字，
/// 选区本身保留。字节数落在字符中间时按整个字符删除。
pub fn Window::dispatch_ime_delete_surrounding(
  self : Window,
  before : Int32,
  after : Int32,
) -> Unit {
  guard self.active_input_handler() is Some(handler) else { return }
  let text = (handler.text)()
  let (start, end) = (handler.selected_range)()
  // 光标后面：从 end 向后数够 after 个字节
  let mut stop = end
  let mut bytes = 0
  while bytes < after && stop < text.length() {
    let (next, size) = utf8_step_forward(text, stop)
    stop = next
    bytes += size
  }
  // 光标前面：从 start 向前数够 before 个字节
  let mut from = start
  bytes = 0
  while bytes < before && from > 0 {
    let (previous, size) = utf8_step_backward(text, from)
    from = previous
    bytes += size
  }
  self.app.update(() => {
    // 没有选区时两头一起删：分两次的话，前一次的格式化可能让后一次的偏移对不上
    if start == end {
      if stop > from {
        (handler.replace_text)(Some((from, stop)), "")
      }
      return
    }
    if stop > end {
      (handler.replace_text)(Some((end, stop)), "")
    }
    if from < start {
      (handler.replace_text)(Some((from, start)), "")
    }
  })
}

///|
/// UTF-16 偏移 `offset` 处的字符：返回下一个字符的偏移和它的 UTF-8 字节数。
fn utf8_step_forward(text : String, offset : Int32) -> (Int32, Int32) {
  let unit = text.code_unit_at(offset).to_int()
  if unit >= 0xD800 && unit <= 0xDBFF && offset + 1 < text.length() {
    (offset + 2, 4)
  } else {
    (offset + 1, utf8_size(unit))
  }
}

///|
/// `offset` 之前的字符：返回它的起点和 UTF-8 字节数。
fn utf8_step_backward(text : String, offset : Int32) -> (Int32, Int32) {
  let unit = text.code_unit_at(offset - 1).to_int()
  if unit >= 0xDC00 && unit <= 0xDFFF && offset >= 2 {
    (offset - 2, 4)
  } else {
    (offset - 1, utf8_size(unit))
  }
}

///|
fn utf8_size(code : Int32) -> Int32 {
  if code < 0x80 {
    1
  } else if code < 0x800 {
    2
  } else {
    3
  }
}

///|
/// 获得焦点的输入元素的光标矩形（逻辑像素），用于摆放输入法候选框。
pub fn Window::ime_cursor_bounds(self : Window) -> @scene.Bounds? {
  match self.active_input_handler() {
    Some(handler) => (handler.cursor_bounds)()
    None => None
  }
}

///|
/// 键入的字符能否直接插入文本：排除控制字符（退格、回车、方向键产生的私有区字符等）。
fn is_printable(text : String) -> Bool {
  !text.is_empty() &&
  text
  .iter()
  .all(c => {
    let code = c.to_int()
    code >= 0x20 && code != 0x7F && !(code >= 0xF700 && code <= 0xF8FF)
  })
}
