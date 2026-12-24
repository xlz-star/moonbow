///|
/// 窗口中的点，单位是逻辑像素。
#derive(Eq, Debug)
pub(all) struct Point {
  x : Float
  y : Float
}

///|
/// 修饰键状态。`platform` 在 macOS 上是 Command 键。
#derive(Eq, Hash, Debug)
pub(all) struct Modifiers {
  control : Bool
  alt : Bool
  shift : Bool
  platform : Bool
}

///|
pub fn Modifiers::none() -> Modifiers {
  { control: false, alt: false, shift: false, platform: false, }
}

///|
#derive(Eq, Debug)
pub(all) enum MouseButton {
  Left
  Right
  Middle
  Other
}

///|
#derive(Eq, Debug)
pub(all) struct MouseDownEvent {
  button : MouseButton
  position : Point
  modifiers : Modifiers
}

///|
#derive(Eq, Debug)
pub(all) struct MouseUpEvent {
  button : MouseButton
  position : Point
  modifiers : Modifiers
}

///|
#derive(Eq, Debug)
pub(all) struct MouseMoveEvent {
  position : Point
  modifiers : Modifiers
}

///|
/// 滚轮事件。`delta_y` 为正表示内容应该向下移动（向上翻），单位是逻辑像素：
/// 精确的滚动就是移动的距离，按行的滚动已经按每行的高度折算。
#derive(Eq, Debug)
pub(all) struct ScrollWheelEvent {
  position : Point
  delta_x : Float
  delta_y : Float
  modifiers : Modifiers
  /// 是不是精确的滚动（触控板、平滑滚动的鼠标）：普通鼠标滚轮按行滚动，折算成
  /// 像素以后为假。到头时要不要回弹、能不能把竖向滚动拨成横向，都看它
  precise : Bool
  /// 手势的阶段，见 `TouchPhase`
  touch_phase : TouchPhase
}

///|
/// 滚动手势的阶段（与 GPUI 的 `TouchPhase` 相同）：触控板上手指按下是 `Started`，
/// 移动是 `Moved`，抬起是 `Ended`。其余的数据包都是 `Moved`：手指离开以后的惯性
/// 滚动、鼠标滚轮，以及被系统取消的手势。
#derive(Eq, Debug)
pub(all) enum TouchPhase {
  Started
  Moved
  Ended
}

///|
/// 同一元素上先按下、再在元素内松开左键时产生。
#derive(Eq, Debug)
pub(all) struct ClickEvent {
  position : Point
  modifiers : Modifiers
}

///|
#derive(Eq, Debug)
pub(all) enum MouseEvent {
  Down(MouseDownEvent)
  Up(MouseUpEvent)
  Move(MouseMoveEvent)
  ScrollWheel(ScrollWheelEvent)
}

///|
pub fn MouseEvent::position(self : MouseEvent) -> Point {
  match self {
    Down(e) => e.position
    Up(e) => e.position
    Move(e) => e.position
    ScrollWheel(e) => e.position
  }
}

///|
/// 位置经 `inverse` 换成局部坐标的同一事件（滚动量不变）。
fn MouseEvent::to_local(
  self : MouseEvent,
  inverse : @scene.Transform,
) -> MouseEvent {
  let map = (p : Point) => {
    let (x, y) = inverse.apply(p.x, p.y)
    { x, y, }
  }
  match self {
    Down(e) => Down({ ..e, position: map(e.position), })
    Up(e) => Up({ ..e, position: map(e.position), })
    Move(e) => Move({ ..e, position: map(e.position), })
    ScrollWheel(e) => ScrollWheel({ ..e, position: map(e.position), })
  }
}

///|
/// 事件分发阶段：先从外到内捕获，再从内到外冒泡。
#derive(Eq, Debug)
pub(all) enum DispatchPhase {
  Capture
  Bubble
}

///|
/// 一次按键。`key` 是不受 Shift 影响的键名（小写字母、符号或 `enter`、`tab`、
/// `escape`、`backspace`、`delete`、`space`、`left`、`right`、`up`、`down`、
/// `home`、`end`、`pageup`、`pagedown`），按当前键盘布局取：法语键盘上美式 Q 的位置是
/// `a`。`key_char` 是这次按键实际输入的字符。
///
/// `code` 是物理键位，写法同网页的 `KeyboardEvent.code`（`KeyZ`、`BracketLeft`），和布局
/// 无关；宿主不知道时（软键盘）为 `None`。绑定里有 `code` 时按键位匹配，见
/// `Keystroke::parse`。
#derive(Eq, Debug)
pub(all) struct Keystroke {
  modifiers : Modifiers
  key : String
  key_char : String?
  code : String?
}

///|
/// 解析 `cmd-shift-a` 这样的按键描述。修饰键写法：`ctrl` / `control`、
/// `alt` / `option`、`shift`、`cmd` / `super` / `platform`。
///
/// 按键写在方括号里表示物理键位：`cmd-[KeyZ]` 是美式键盘上 Z 的位置，不管当前布局在那里
/// 是什么字符；`key` 取它在美式键盘上的键名。
///
/// 绑定是写在代码里的常量，写错属于程序缺陷，直接中止。
pub fn Keystroke::parse(source : String) -> Keystroke {
  let parts = source.split("-").map(p => p.to_owned()).to_array()
  // 按键本身是 `-` 时，末尾会拆出两个空串
  let key = if parts.length() >= 2 && parts[parts.length() - 1].is_empty() {
    parts.pop() |> ignore
    parts.pop() |> ignore
    "-"
  } else {
    parts.pop().unwrap_or("")
  }
  guard !key.is_empty() else { abort("按键描述缺少按键：\{source}") }
  let (key, code) = if key.length() > 2 &&
    key.has_prefix("[") &&
    key.has_suffix("]") {
    let code = key[1:key.length() - 1].to_owned()
    guard us_key(code) is Some(key) else {
      abort("按键描述里有不认识的物理键位 `\{code}`：\{source}")
    }
    (key, Some(code))
  } else {
    (key, None)
  }
  let mut control = false
  let mut alt = false
  let mut shift = false
  let mut platform = false
  for part in parts {
    match part {
      "ctrl" | "control" => control = true
      "alt" | "option" => alt = true
      "shift" => shift = true
      "cmd" | "super" | "platform" => platform = true
      _ =>
        abort("按键描述里有不认识的修饰键 `\{part}`：\{source}")
    }
  }
  { modifiers: { control, alt, shift, platform, }, key, key_char: None, code, }
}

///|
/// 绑定 `self` 是否匹配实际按键 `event`：键名和修饰键都相同，
/// 或者绑定写的就是输入出来的字符（如 `+`），此时忽略 Shift。绑定写的是物理键位时只比
/// 键位和修饰键；`event` 没有键位（软键盘）时退回按键名比较。
pub fn Keystroke::matches(self : Keystroke, event : Keystroke) -> Bool {
  if self.code is Some(code) && event.code is Some(pressed) {
    return code == pressed && self.modifiers == event.modifiers
  }
  if self.key == event.key && self.modifiers == event.modifiers {
    return true
  }
  // 按输入字符匹配只用于 Shift 打出来的符号（`=` 键打出 `+`），此时忽略 Shift；
  // 字符就是按键本身时（`cmd-z` 的 `z`）必须连 Shift 一起精确匹配，否则
  // `cmd-z` 会被 `cmd-shift-z` 的绑定截走。俄语等布局按着 Cmd 时 macOS 给出拉丁字母（`я` 键
  // 打出 `z`），那是字母，也要比 Shift
  match event.key_char {
    Some(ch) =>
      ch != event.key &&
      ch == self.key &&
      (!is_latin_letter(ch) || self.modifiers.shift == event.modifiers.shift) &&
      self.modifiers.control == event.modifiers.control &&
      self.modifiers.alt == event.modifiers.alt &&
      self.modifiers.platform == event.modifiers.platform
    None => false
  }
}

///|
fn is_latin_letter(key : String) -> Bool {
  key.length() == 1 && key.get_char(0) is Some('a'..<='z')
}

///|
/// 键盘布局打不出拉丁字母（俄语、希腊语、希伯来语……）时，带修饰键的按键按它在美式键盘上的
/// 位置当作哪个字母：`cmd-я` 是 `cmd-z`。只换字母键：德语的 `ö` 在美式分号的位置，但分号在
/// 德语键盘上另有按法。没按修饰键是在打字，不换；Ctrl 和 Alt 一起按可能是 AltGr，也不换。
fn Keystroke::latin_position(self : Keystroke) -> String? {
  let m = self.modifiers
  guard (m.control != m.alt || m.platform) &&
    self.code is Some(code) &&
    self.key.get_char(0) is Some(c) &&
    c.to_int() >= 0x80 else {
    return None
  }
  us_key(code).bind(key => if is_latin_letter(key) { Some(key) } else { None })
}

///|
#derive(Eq, Debug)
pub(all) struct KeyDownEvent {
  keystroke : Keystroke
  /// 按住不放产生的重复按键
  is_held : Bool
}

///|
/// 动作：按名字区分，例如 `counter::increment`。由按键绑定或代码触发，
/// 沿焦点路径从内到外交给第一个注册了该动作的元素处理。
#derive(Eq, Hash, Debug)
pub(all) struct Action {
  name : String
}

///|
pub fn action(name : String) -> Action {
  { name, }
}

///|
let no_action_name : String = "gpui::NoAction"

///|
/// 空动作（GPUI 的 `NoAction`）：绑定到它的按键什么也不触发，同时盖住这个键上优先级
/// 排在它后面的绑定——深度比它浅的（更外层的上下文的）、同一深度先登记的；
/// 排在它前面的（上下文更深的、同一深度后登记的）照常触发。深度的规则见
/// `KeyBinding`：没有上下文的绑定算在最深处，所以只有深度也是最深（栈顶上下文）
/// 的 NoAction 才盖得住它。弹出框内容用它挡住外层对话框的回车、空格绑定。
pub fn no_action() -> Action {
  { name: no_action_name, }
}

///|
/// 是不是 `no_action()`。
pub fn Action::is_no_action(self : Action) -> Bool {
  self.name == no_action_name
}

///|
/// 解析用空白隔开的按键序列，如 `cmd-k cmd-s`（按下 `cmd-k` 再按 `cmd-s`）；单个
/// 按键是长度为 1 的序列。同 `Keystroke::parse`，写错属于程序缺陷，直接中止；空序列
/// 也中止。
pub fn Keystroke::parse_sequence(source : String) -> Array[Keystroke] {
  let strokes = []
  let mut current = ""
  for c in source {
    if c.is_whitespace() {
      if !current.is_empty() {
        strokes.push(Keystroke::parse(current))
        current = ""
      }
    } else {
      current += c.to_string()
    }
  }
  if !current.is_empty() {
    strokes.push(Keystroke::parse(current))
  }
  guard !strokes.is_empty() else { abort("按键序列是空的：\{source}") }
  strokes
}

///|
/// 按键绑定：`context` 是上下文谓词（写法见 `KeyBindingContextPredicate::parse`：
/// `Editor`、`Editor && mode == full`、`Select && !Input`、`Pane > Editor`……），
/// 只有焦点路径上各层元素的 `key_context`（从外到内）满足它，绑定才生效；没有
/// `context` 的绑定在任何地方生效。
///
/// 按键可以是序列：`KeyBinding::new("cmd-k cmd-s", action)`（与 GPUI 相同）。按下
/// 前缀后窗口进入挂起状态（`Window::pending_keystrokes`），等后续按键；序列走完才
/// 触发动作，走不通时已按的键按原样重放，见 `key_sequence.mbt`。`keystroke` 是序列
/// 的第一个按键（单键绑定就是它的按键），`follow_up` 是后面的按键。
///
/// 同一个键有几个绑定时先按深度排（与 GPUI 的 `Keymap::bindings_for_input` 相同）：
/// 有上下文的取谓词生效的最深层数（`KeyBindingContextPredicate::depth_of`，从外数
/// 第几层带上下文的元素）；**没有上下文的绑定算在最深处**（层数等于路径上带上下文
/// 的元素个数），所以压过所有有上下文的。全局绑定因此会抢走输入框、列表、菜单的同
/// 一个键：这些键的绑定要放进组件自己的上下文里，全局只绑不冲突的键。同一深度再按
/// 来源（`source`，用户盖过基础键位盖过框架自带）排，来源相同后登记的优先。
#derive(Eq, Debug)
pub(all) struct KeyBinding {
  keystroke : Keystroke
  /// 第一个按键之后的按键（`cmd-k cmd-s` 里的 `cmd-s`），单键绑定为空
  follow_up : Array[Keystroke]
  action : Action
  /// 谓词的原文
  context : String?
  /// `context` 解析出来的谓词
  context_predicate : KeyBindingContextPredicate?
  /// 绑定的来源，默认 `User`
  source : KeyBindingSource
}

///|
/// 同 `KeyBinding::new`，`context` 不是合法的谓词时返回错误而不是中止。
pub fn KeyBinding::load(
  keys : String,
  action : Action,
  context? : String,
  source~ : KeyBindingSource = User,
) -> KeyBinding raise KeyContextError {
  let context_predicate = match context {
    Some(source) => Some(KeyBindingContextPredicate::parse(source))
    None => None
  }
  let strokes = Keystroke::parse_sequence(keys)
  {
    keystroke: strokes[0],
    follow_up: strokes[1:].to_owned(),
    action,
    context,
    context_predicate,
    source,
  }
}

///|
/// `context` 不是合法的谓词时中止（和 GPUI 的 `KeyBinding::new` 一样）；想自己
/// 处理错误用 `KeyBinding::load`。
pub fn KeyBinding::new(
  keys : String,
  action : Action,
  context? : String,
  source~ : KeyBindingSource = User,
) -> KeyBinding {
  KeyBinding::load(keys, action, context?, source~) catch {
    InvalidSyntax(message) =>
      abort(
        "invalid key binding context \"\{context.unwrap_or("")}\": \{message}",
      )
  }
}

///|
/// 按键序列里的全部按键，按先后顺序；单键绑定只有一个。
pub fn KeyBinding::keystrokes(self : KeyBinding) -> Array[Keystroke] {
  [self.keystroke, ..self.follow_up]
}

///|
/// 是不是多键序列（`cmd-k cmd-s`）。
pub fn KeyBinding::is_sequence(self : KeyBinding) -> Bool {
  !self.follow_up.is_empty()
}

///|
/// 换一个来源，其余不变。
pub fn KeyBinding::with_source(
  self : KeyBinding,
  source : KeyBindingSource,
) -> KeyBinding {
  { ..self, source, }
}

///|
/// 鼠标光标样式。
#derive(Eq, Debug)
pub(all) enum CursorStyle {
  Arrow
  Pointer
  Text
  /// 左右拖动改宽度（竖直分隔条）
  ResizeColumn
  /// 上下拖动改高度（水平分隔条）
  ResizeRow
}

///|
/// 从系统拖进窗口的文件，由平台层通过 `Window::dispatch_file_drop` 送入。
/// 命名和 GPUI 的 `FileDropEvent` 一致。
#derive(Eq, Debug)
pub(all) enum FileDropEvent {
  /// 拖着文件进入窗口：被拖的全部路径和当前位置
  Entered(paths~ : Array[String], position~ : Point)
  /// 文件在窗口里移动
  Pending(position~ : Point)
  /// 在窗口里松手：放下的全部路径和位置
  Submit(paths~ : Array[String], position~ : Point)
  /// 拖着文件离开窗口，或拖放被取消
  Exited
}
