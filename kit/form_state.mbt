// 表单的值、校验和提交。`FormState` 放在实体里，保存各字段的当前值、校验规则（`FormRule`）、
// 错误和“碰过没有”；`Form`、`FormField`（`form.mbt`）负责排版，`FormState::field` 把两者
// 接起来。gpui-kit 没有这一层（它的 `Form` 只管排版，错误要调用方自己传），这是为这个仓库
// 新加的，行为参照常见的表单库：
//
// - 值都是字符串；复选框、开关用 `"true"`、`"false"`（`set_bool`、`value_bool`）；
// - 错误什么时候显示：字段失去焦点（碰过）之后，或提交过之后；在这之前输入不会提前报错；
//   碰过的字段每次值变了都重新校验，所以改对了错误立刻消失；
// - 规则按顺序检查，第一条不通过的给出错误；除 `required`、`accepted` 之外，值是空的
//   一律通过（空值由 `required` 管）；
// - 提交（`submit`）先校验全部字段，有错就不提交：发 `Invalid`、焦点移到第一个绑定了输入框
//   的无效字段；全部通过发 `Submitted`；
// - `bind_input` 把 `@ui.TextInput` 和字段连起来（输入框改了，字段值跟着改；失去焦点时
//   标记碰过）；`new_input` 直接创建一个带主题外观的输入框并连好。

///|
/// 字段没通过的那条规则。内置规则只记种类和参数，文字在显示时按所在位置的语言取，
/// 切换语言后已经显示的错误跟着换。
#derive(Eq, Debug)
pub(all) enum FormError {
  /// 必填项是空的，或者“必须同意”没勾上
  Required
  /// 字符数少于这个下限
  MinLength(Int32)
  /// 字符数超过这个上限
  MaxLength(Int32)
  InvalidEmail
  InvalidFormat
  NotANumber
  /// 数值小于这个下限
  MinValue(Double)
  /// 数值超过这个上限
  MaxValue(Double)
  /// 应用给的文字（规则的 `message`、自定义规则），原样显示
  Message(String)
}

///|
/// 这条错误在某个语言下的文字（内置规则取自 `KitStrings`，数字按语言格式化）。
pub fn FormError::text(self : FormError, locale : @i18n.Locale) -> String {
  let strings = KitStrings::for_locale(locale)
  match self {
    Required => strings.form_required
    MinLength(min) =>
      kit_format(strings.plural(strings.form_min_length, min), [
        kit_integer(locale, min),
      ])
    MaxLength(max) =>
      kit_format(strings.plural(strings.form_max_length, max), [
        kit_integer(locale, max),
      ])
    InvalidEmail => strings.form_invalid_email
    InvalidFormat => strings.form_invalid_format
    NotANumber => strings.form_not_a_number
    MinValue(min) =>
      kit_format(strings.form_min_value, [kit_number(locale, min)])
    MaxValue(max) =>
      kit_format(strings.form_max_value, [kit_number(locale, max)])
    Message(message) => message
  }
}

///|
/// 一条校验规则：收到字段的值，通过返回 `None`，不通过给出错误。
pub struct FormRule {
  priv check : (String, (String) -> String) -> FormError?
}

///|
/// 自定义规则：`check` 收到字段的值，通过返回 `None`，不通过返回错误文字。
pub fn FormRule::custom(check : (String) -> String?) -> FormRule {
  { check: (value, _) => check(value).map(message => Message(message)), }
}

///|
/// 跨字段的自定义规则：除了字段的值，还能读别的字段的值（比如“确认密码”要和“密码”相同）。
pub fn FormRule::custom_with(
  check : (String, (String) -> String) -> String?,
) -> FormRule {
  {
    check: (value, read) => check(value, read).map(message => Message(message)),
  }
}

///|
/// 内置规则：`fails` 判定没通过时给 `error`，应用给了 `message` 时改给它。
fn FormRule::built_in(
  error : FormError,
  message : String?,
  fails : (String) -> Bool,
) -> FormRule {
  let error = match message {
    Some(message) => Message(message)
    None => error
  }
  { check: (value, _) => if fails(value) { Some(error) } else { None }, }
}

///|
/// 必填：去掉首尾空白后不能是空的。
pub fn FormRule::required(message? : String) -> FormRule {
  FormRule::built_in(Required, message, value => value.trim().is_empty())
}

///|
/// 必须是 `"true"`（复选框“同意条款”）。
pub fn FormRule::accepted(message? : String) -> FormRule {
  FormRule::built_in(Required, message, value => value != "true")
}

///|
/// 至少 `min` 个字符（按字符数，不是字节数）。
pub fn FormRule::min_length(min : Int32, message? : String) -> FormRule {
  FormRule::built_in(MinLength(min), message, value => {
    !value.is_empty() && value.char_length() < min
  })
}

///|
/// 最多 `max` 个字符。
pub fn FormRule::max_length(max : Int32, message? : String) -> FormRule {
  FormRule::built_in(MaxLength(max), message, value => value.char_length() > max)
}

///|
/// 邮箱格式：一个 `@`，前后都有内容，域名里有点且不以点开头、结尾，没有空白。
pub fn FormRule::email(message? : String) -> FormRule {
  FormRule::built_in(InvalidEmail, message, value => {
    !(value.is_empty() || form_is_email(value))
  })
}

///|
fn form_is_email(value : String) -> Bool {
  let mut at : Int32? = None
  for i in 0..<value.length() {
    let unit = value.code_unit_at(i)
    if unit == '@' {
      if at is Some(_) {
        return false
      }
      at = Some(i)
    } else if unit == ' ' || unit == '\t' || unit == '\n' {
      return false
    }
  }
  guard at is Some(index) else { return false }
  if index == 0 || index == value.length() - 1 {
    return false
  }
  let domain = value[index + 1:].to_owned()
  domain.contains(".") && !domain.has_prefix(".") && !domain.has_suffix(".")
}

///|
/// 自己写判断：`valid` 返回假就报 `message`。值是空的通过。
pub fn FormRule::matches(
  valid : (String) -> Bool,
  message? : String,
) -> FormRule {
  FormRule::built_in(InvalidFormat, message, value => {
    !(value.is_empty() || valid(value))
  })
}

///|
/// 必须是数字。
pub fn FormRule::number(message? : String) -> FormRule {
  FormRule::built_in(NotANumber, message, value => {
    !(value.is_empty() || form_parse_number(value) is Some(_))
  })
}

///|
/// 数值不小于 `min`；不是数字、空值通过（数字格式由 `number` 管）。
pub fn FormRule::min_value(min : Double, message? : String) -> FormRule {
  FormRule::built_in(MinValue(min), message, value => {
    form_parse_number(value) is Some(number) && number < min
  })
}

///|
/// 数值不大于 `max`。
pub fn FormRule::max_value(max : Double, message? : String) -> FormRule {
  FormRule::built_in(MaxValue(max), message, value => {
    form_parse_number(value) is Some(number) && number > max
  })
}

///|
fn form_parse_number(value : String) -> Double? {
  let text = value.trim().to_owned()
  if text.is_empty() {
    return None
  }
  Some(@string.parse_double(text)) catch {
    _ => None
  }
}

///|
/// 表单发出的事件。
#derive(Eq, Debug)
pub(all) enum FormEvent {
  /// 某个字段的值变了（参数是字段名）
  Changed(String)
  /// 提交时所有字段都通过了校验
  Submitted
  /// 提交时有字段没通过校验（参数是没通过的字段名，按注册顺序）
  Invalid(Array[String])
}

///|
priv struct FormFieldState {
  name : String
  rules : Array[FormRule]
  initial : String
  mut value : String
  /// 当前值没通过的第一条规则的错误
  mut error : FormError?
  /// 失去过焦点（或者被主动标记）
  mut touched : Bool
  mut input : @ui.Entity[@ui.TextInput]?
}

///|
/// 表单状态：各字段的值、规则、错误。用 `cx.new_entity(cx => FormState::new(cx).with_field(...))`
/// 在实体里创建。
pub struct FormState {
  priv fields : Array[FormFieldState]
  priv mut submitted : Bool
  priv events : @ui.EventEmitter[FormEvent]
}

///|
pub fn FormState::new(_cx : @ui.Context[FormState]) -> FormState {
  { fields: [], submitted: false, events: @ui.EventEmitter::new(), }
}

///|
pub fn FormState::events(self : FormState) -> @ui.EventEmitter[FormEvent] {
  self.events
}

///|
/// 注册一个字段：名字（要唯一）、初始值、规则。可以链式调用。
pub fn FormState::with_field(
  self : FormState,
  name : String,
  value~ : String = "",
  rules~ : Array[FormRule] = [],
) -> FormState {
  self.fields.push({
    name,
    rules,
    initial: value,
    value,
    error: None,
    touched: false,
    input: None,
  })
  self
}

///|
fn FormState::find(self : FormState, name : String) -> FormFieldState? {
  for field in self.fields {
    if field.name == name {
      return Some(field)
    }
  }
  None
}

///|
fn FormState::get(self : FormState, name : String) -> FormFieldState {
  match self.find(name) {
    Some(field) => field
    None => abort("FormState：没有注册字段 \{name}")
  }
}

///|
/// 字段的当前值。
pub fn FormState::value(self : FormState, name : String) -> String {
  self.get(name).value
}

///|
/// 字段的值是不是 `"true"`。
pub fn FormState::value_bool(self : FormState, name : String) -> Bool {
  self.get(name).value == "true"
}

///|
/// 所有字段的当前值，按注册顺序。
pub fn FormState::values(self : FormState) -> Array[(String, String)] {
  self.fields.map(field => (field.name, field.value))
}

///|
/// 跑一个字段的规则，更新它的错误。
fn FormState::run_rules(self : FormState, field : FormFieldState) -> Unit {
  let lookup = (other : String) => {
    match self.find(other) {
      Some(f) => f.value
      None => ""
    }
  }
  field.error = None
  for rule in field.rules {
    if (rule.check)(field.value, lookup) is Some(error) {
      field.error = Some(error)
      break
    }
  }
}

///|
/// 设字段的值。绑定了输入框时输入框的文字一起换。字段碰过或表单提交过时重新校验。
/// 值没变什么也不做。
pub fn FormState::set_value(
  self : FormState,
  name : String,
  value : String,
  cx : @ui.Context[FormState],
) -> Unit {
  let field = self.get(name)
  if field.value == value {
    return
  }
  field.value = value
  if field.input is Some(input) && input.read(cx.app()).text() != value {
    input.update(cx.app(), (text, icx) => text.set_text(value, icx))
  }
  if field.touched || self.submitted {
    self.run_rules(field)
    // 依赖这个字段的别的字段（确认密码）也要重新看
    for other in self.fields {
      if other.name != name && (other.touched || self.submitted) {
        self.run_rules(other)
      }
    }
  }
  cx.emit(self.events, Changed(name))
  cx.notify()
}

///|
/// 设布尔字段的值（复选框、开关）。
pub fn FormState::set_bool(
  self : FormState,
  name : String,
  value : Bool,
  cx : @ui.Context[FormState],
) -> Unit {
  self.set_value(name, if value { "true" } else { "false" }, cx)
}

///|
/// 标记字段碰过（失去了焦点）并校验它，错误随之可以显示。
pub fn FormState::touch(
  self : FormState,
  name : String,
  cx : @ui.Context[FormState],
) -> Unit {
  let field = self.get(name)
  if !field.touched {
    field.touched = true
    self.run_rules(field)
    cx.notify()
  }
}

///|
/// 可以显示给用户的错误：字段碰过或表单提交过、并且当前值没通过规则。要文字用
/// `FormError::text(window.locale())`。
pub fn FormState::error(self : FormState, name : String) -> FormError? {
  let field = self.get(name)
  if field.touched || self.submitted {
    field.error
  } else {
    None
  }
}

///|
/// 当前所有字段都通过规则（不管碰没碰过）。
pub fn FormState::is_valid(self : FormState) -> Bool {
  for field in self.fields {
    self.run_rules(field)
  }
  self.fields.all(field => field.error is None)
}

///|
/// 有字段的值和初始值不同。
pub fn FormState::is_dirty(self : FormState) -> Bool {
  self.fields.any(field => field.value != field.initial)
}

///|
/// 是否提交过（提交后所有字段都显示错误）。
pub fn FormState::is_submitted(self : FormState) -> Bool {
  self.submitted
}

///|
/// 校验全部字段，并让所有错误可见；返回是不是全部通过。
pub fn FormState::validate(
  self : FormState,
  cx : @ui.Context[FormState],
) -> Bool {
  self.submitted = true
  let mut valid = true
  for field in self.fields {
    self.run_rules(field)
    field.touched = true
    if field.error is Some(_) {
      valid = false
    }
  }
  cx.notify()
  valid
}

///|
/// 提交：先校验全部字段。有字段没通过时发 `Invalid`，焦点移到第一个绑定了输入框的无效字段，
/// 返回 `false`；全部通过发 `Submitted`，返回 `true`。
pub fn FormState::submit(
  self : FormState,
  window : @ui.Window,
  cx : @ui.Context[FormState],
) -> Bool {
  if self.validate(cx) {
    cx.emit(self.events, Submitted)
    return true
  }
  let invalid = self.fields.filter(field => field.error is Some(_))
  for field in invalid {
    if field.input is Some(input) {
      input.read(cx.app()).focus_handle().focus(window)
      break
    }
  }
  if window.accessibility_active() && invalid[0].error is Some(first) {
    // 读屏：提交没通过，公告出错的字段数和第一条错误（焦点同时移到第一个出错的输入框）
    let strings = KitStrings::of(window)
    let locale = window.locale()
    window.announce(
      kit_format(
        strings.plural(strings.form_invalid_submission, invalid.length()),
        [kit_integer(locale, invalid.length()), first.text(locale)],
      ),
      politeness=Assertive,
    )
  }
  cx.emit(self.events, Invalid(invalid.map(field => field.name)))
  false
}

///|
/// 恢复初始值，清掉错误、碰过和提交过的标记，输入框的文字一起恢复。
pub fn FormState::reset(self : FormState, cx : @ui.Context[FormState]) -> Unit {
  self.submitted = false
  for field in self.fields {
    field.value = field.initial
    field.error = None
    field.touched = false
    if field.input is Some(input) &&
      input.read(cx.app()).text() != field.initial {
      input.update(cx.app(), (text, icx) => text.set_text(field.initial, icx))
    }
  }
  cx.notify()
}

///|
/// 把输入框接到字段上：输入框的文字改了，字段值跟着改；输入框失去焦点时字段标记为碰过。
/// 输入框现有的文字作为字段的当前值（初始值不变）。
pub fn FormState::bind_input(
  self : FormState,
  name : String,
  input : @ui.Entity[@ui.TextInput],
  window : @ui.Window,
  cx : @ui.Context[FormState],
) -> Unit {
  let field = self.get(name)
  field.input = Some(input)
  let current = input.read(cx.app()).text()
  if current.is_empty() && !field.value.is_empty() {
    input.update(cx.app(), (text, icx) => text.set_text(field.value, icx))
  } else if current != field.value {
    field.value = current
  }
  // 订阅随表单状态一起释放
  cx.observe(input, (this, input, cx) => {
    this.set_value(name, input.read(cx.app()).text(), cx)
  })
  |> ignore
  cx.on_blur(input.read(cx.app()).focus_handle(), window, (this, _, cx) => {
    this.touch(name, cx)
  })
  |> ignore
}

///|
/// 新建一个带主题外观的输入框并接到字段上。`multiline` 为真时是多行输入框。
pub fn FormState::new_input(
  self : FormState,
  name : String,
  window : @ui.Window,
  cx : @ui.Context[FormState],
  placeholder? : String,
  multiline~ : Bool = false,
) -> @ui.Entity[@ui.TextInput] {
  let input = cx.new_entity(icx => {
    @ui.TextInput::new(
      icx,
      placeholder?,
      style_fn=() => input_style(),
      multiline~,
    )
  })
  self.bind_input(name, input, window, cx)
  input
}

///|
/// 用字段当前的状态创建 `FormField`：编号是字段名；有 `required` 规则时带星号；有可以
/// 显示的错误时带上错误。再接着设标签、说明和控件。
pub fn FormState::field(self : FormState, name : String) -> FormField {
  let field = self.get(name)
  let required = field.rules.length() > 0 && self.has_required(field)
  let form_field = FormField::new(name).required(required)
  form_field.error = self.error(name)
  form_field
}

///|
/// 字段的规则里有没有必填：拿空值试一下，报错的就是必填（或必须同意）。
fn FormState::has_required(self : FormState, field : FormFieldState) -> Bool {
  let lookup = (other : String) => {
    match self.find(other) {
      Some(f) => f.value
      None => ""
    }
  }
  for rule in field.rules {
    if (rule.check)("", lookup) is Some(_) {
      return true
    }
  }
  false
}
