// 时间输入的编辑规则，移植自 gpui-kit 的 `time_field.rs`（base 层的 `SegmentEditor`，
// Apache-2.0），不带界面，可以不开窗口直接测试。一个时间分成几段（时、分、可选的
// 秒、12 小时制的上午/下午），每次选中一段：上下键给这一段加一减一（只在段内
// 循环，不进位），数字键在这一段里输入（两位的缓冲，写满或者再也写不下第二位时跳
// 到下一段），`a`、`p` 设上午、下午，退格、删除把这一段还原。
//
// 与 gpui-kit 的不同：时间用 `@time.PlainTime`（和 `DatePicker` 用的日期同一个
// 库），不带纳秒；内部按时、分、秒三个整数存。

///|
/// 一天的小时怎么数。名字取自 Unicode 的 `hourCycle`。
#derive(Eq, Debug)
pub(all) enum HourCycle {
  /// 24 小时制，`00` 到 `23`
  H23
  /// 12 小时制，`12`、`01` 到 `11`，后面跟上午/下午
  H12
}

///|
/// 最小编辑到哪一位。
#derive(Eq, Debug)
pub(all) enum TimePrecision {
  /// 时和分，例如 `09:30`
  Minute
  /// 时、分和秒，例如 `09:30:15`
  Second
}

///|
/// 时间输入里可以单独编辑的一段。
#derive(Eq, Debug)
pub(all) enum TimeSegment {
  Hour
  Minute
  Second
  /// 上午（0）、下午（1），12 小时制才有
  Period
}

///|
fn TimeSegment::name(self : TimeSegment) -> String {
  match self {
    Hour => "hour"
    Minute => "minute"
    Second => "second"
    Period => "period"
  }
}

///|
/// 时间输入的编辑器：当前时间、选中的段、两位数字输入的缓冲。
pub struct TimeEditor {
  priv mut hour : Int32
  priv mut minute : Int32
  priv mut second : Int32
  priv mut precision : TimePrecision
  priv mut hour_cycle : HourCycle
  priv mut segment : TimeSegment
  /// 选中的段里已经输入、等第二位的数字
  priv mut pending_digit : Int32?
}

///|
/// 新编辑器：`00:00`，24 小时制，精确到分，选中“时”。
pub fn TimeEditor::new() -> TimeEditor {
  {
    hour: 0,
    minute: 0,
    second: 0,
    precision: Minute,
    hour_cycle: H23,
    segment: Hour,
    pending_digit: None,
  }
}

///|
pub fn TimeEditor::precision(self : TimeEditor) -> TimePrecision {
  self.precision
}

///|
pub fn TimeEditor::hour_cycle(self : TimeEditor) -> HourCycle {
  self.hour_cycle
}

///|
/// 选中的段，键盘编辑作用在它上面。
pub fn TimeEditor::selected_segment(self : TimeEditor) -> TimeSegment {
  self.segment
}

///|
/// 输入了第一位、还在等第二位的数字。
pub fn TimeEditor::pending_digit(self : TimeEditor) -> Int32? {
  self.pending_digit
}

///|
/// 当前时间。
pub fn TimeEditor::time(self : TimeEditor) -> @time.PlainTime {
  try! @time.PlainTime::of(self.hour, self.minute, self.second, 0)
}

///|
/// 现在显示的各段，按阅读顺序。
pub fn TimeEditor::segments(self : TimeEditor) -> Array[TimeSegment] {
  match (self.precision, self.hour_cycle) {
    (Minute, H23) => [Hour, Minute]
    (Second, H23) => [Hour, Minute, Second]
    (Minute, H12) => [Hour, Minute, Period]
    (Second, H12) => [Hour, Minute, Second, Period]
  }
}

///|
/// 一段显示的值能取的闭区间。
pub fn TimeEditor::bounds(
  self : TimeEditor,
  segment : TimeSegment,
) -> (Int32, Int32) {
  match (segment, self.hour_cycle) {
    (Hour, H23) => (0, 23)
    (Hour, H12) => (1, 12)
    (Minute, _) | (Second, _) => (0, 59)
    (Period, _) => (0, 1)
  }
}

///|
/// 一段显示的值：12 小时制的小时是 `12`、`1` 到 `11`，上下午是 0（上午）、1（下午）。
pub fn TimeEditor::value(self : TimeEditor, segment : TimeSegment) -> Int32 {
  match (segment, self.hour_cycle) {
    (Hour, H23) => self.hour
    (Hour, H12) => (self.hour + 11) % 12 + 1
    (Minute, _) => self.minute
    (Second, _) => self.second
    (Period, _) => self.hour / 12
  }
}

///|
/// 一段的写法：两位数字，或者 `AM`、`PM`。界面上的上午/下午按语言写（`KitStrings::am_pm`）。
pub fn TimeEditor::label(self : TimeEditor, segment : TimeSegment) -> String {
  match segment {
    Period => if self.value(segment) == 0 { "AM" } else { "PM" }
    _ => time_two_digits(self.value(segment))
  }
}

///|
/// 补成两位的数字。
pub fn time_two_digits(value : Int32) -> String {
  if value < 10 {
    "0\{value}"
  } else {
    "\{value}"
  }
}

///|
/// 把一段改成 `value`（显示的值）后的 (时, 分, 秒)。12 点上午是午夜，12 点下午是正午。
fn TimeEditor::with_value(
  self : TimeEditor,
  segment : TimeSegment,
  value : Int32,
) -> (Int32, Int32, Int32) {
  let pm_offset = self.hour / 12 * 12
  match (segment, self.hour_cycle) {
    (Hour, H23) => (value, self.minute, self.second)
    (Hour, H12) => (value % 12 + pm_offset, self.minute, self.second)
    (Period, _) => (self.hour % 12 + value * 12, self.minute, self.second)
    (Minute, _) => (self.hour, value, self.second)
    (Second, _) => (self.hour, self.minute, value)
  }
}

///|
fn TimeEditor::replace_segment(self : TimeEditor, value : Int32) -> Bool {
  let (hour, minute, second) = self.with_value(self.segment, value)
  if hour < 0 ||
    hour > 23 ||
    minute < 0 ||
    minute > 59 ||
    second < 0 ||
    second > 59 {
    return false
  }
  let changed = hour != self.hour ||
    minute != self.minute ||
    second != self.second
  self.hour = hour
  self.minute = minute
  self.second = second
  changed
}

///|
fn TimeEditor::reset_segment(self : TimeEditor) -> Unit {
  if !self.segments().contains(self.segment) {
    self.segment = Hour
  }
  self.pending_digit = None
}

///|
/// 改精确度，比它细的位清零。
pub fn TimeEditor::set_precision(
  self : TimeEditor,
  precision : TimePrecision,
) -> Unit {
  self.precision = precision
  if precision is Minute {
    self.second = 0
  }
  self.reset_segment()
}

///|
pub fn TimeEditor::set_hour_cycle(
  self : TimeEditor,
  hour_cycle : HourCycle,
) -> Unit {
  self.hour_cycle = hour_cycle
  self.reset_segment()
}

///|
/// 换成别的时间（外面给的值），不算用户编辑。时间没变时保留写了一半的数字；返回
/// 时间有没有变。
pub fn TimeEditor::set_time(self : TimeEditor, time : @time.PlainTime) -> Bool {
  let second = if self.precision is Minute { 0 } else { time.second() }
  if time.hour() == self.hour &&
    time.minute() == self.minute &&
    second == self.second {
    return false
  }
  self.hour = time.hour()
  self.minute = time.minute()
  self.second = second
  self.pending_digit = None
  true
}

///|
/// 选中某一段；这一段没有显示时什么也不做，返回 `false`。
pub fn TimeEditor::select_segment(
  self : TimeEditor,
  segment : TimeSegment,
) -> Bool {
  if !self.segments().contains(segment) {
    return false
  }
  self.segment = segment
  self.pending_digit = None
  true
}

///|
/// 选中的段前移（负）或后移（正）`offset` 段；到头了返回 `false`。
pub fn TimeEditor::move_segment(self : TimeEditor, offset : Int32) -> Bool {
  let segments = self.segments()
  let mut at = 0
  for i, segment in segments {
    if segment == self.segment {
      at = i
    }
  }
  let next = at + offset.to_int()
  if next < 0 || next >= segments.length() {
    return false
  }
  self.select_segment(segments[next])
}

///|
fn rem_euclid_int(value : Int32, modulus : Int32) -> Int32 {
  (value % modulus + modulus) % modulus
}

///|
/// 给选中的段加 `delta`，在段内循环。12 小时制的小时越过 12 进入另一半天：
/// 上午 11 点加一是下午 12 点，下午 11 点加一是上午 12 点。返回有没有变。
pub fn TimeEditor::step(self : TimeEditor, delta : Int32) -> Bool {
  self.pending_digit = None
  if self.segment is Hour && self.hour_cycle is H12 {
    let hour = rem_euclid_int(self.hour + delta, 24)
    let changed = hour != self.hour
    self.hour = hour
    return changed
  }
  let (min, max) = self.bounds(self.segment)
  let span = max - min + 1
  let value = rem_euclid_int(self.value(self.segment) - min + delta, span)
  self.replace_segment(value + min)
}

///|
/// 在选中的段里输入一位数字：和上一位凑成合法的值就是这个值并跳到下一段，凑不成
/// 就从这一位重新开始；这一位乘十已经超过上限（再也写不下第二位）也直接跳。
/// 上午/下午这一段不收数字。
pub fn TimeEditor::input_digit(self : TimeEditor, digit : Int32) -> Bool {
  if self.segment is Period {
    return false
  }
  let (min, max) = self.bounds(self.segment)
  let (value, complete) = match self.pending_digit {
    Some(first) if first * 10 + digit >= min && first * 10 + digit <= max =>
      (first * 10 + digit, true)
    _ => (digit, digit * 10 > max)
  }
  self.pending_digit = if complete { None } else { Some(digit) }
  let changed = self.replace_segment(value)
  if complete {
    self.move_segment(1) |> ignore
  }
  changed
}

///|
/// 在上午/下午这一段输入 `a`（`pm` 为假）或 `p`；别的段不收。
pub fn TimeEditor::input_period(self : TimeEditor, pm : Bool) -> Bool {
  if !(self.segment is Period) {
    return false
  }
  self.replace_segment(if pm { 1 } else { 0 })
}

///|
/// 把选中的段还原成它的第一个值：0，12 小时制的小时是 12、上下午是上午。
pub fn TimeEditor::clear_segment(self : TimeEditor) -> Bool {
  self.pending_digit = None
  self.replace_segment(0)
}

///|
/// 把 `segment` 这一段设成显示的值 `value`（面板里点选用）：先选中这一段，再设值，
/// 值在这一段的范围外或者这一段没有显示时什么也不做。返回时间有没有变。
pub fn TimeEditor::set_segment_value(
  self : TimeEditor,
  segment : TimeSegment,
  value : Int32,
) -> Bool {
  let (min, max) = self.bounds(segment)
  if value < min || value > max || !self.select_segment(segment) {
    return false
  }
  self.replace_segment(value)
}
