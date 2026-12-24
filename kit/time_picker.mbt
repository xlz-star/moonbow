// 时间选择，移植自 gpui-kit 的 `time/time_field.rs`（Apache-2.0）并补上弹出的选择面板。
//
// - `TimeField`：分段的时间输入框（`09:30`、`09:30:15`、`09:30 PM`），整个输入框是
//   一个 Tab 停靠点，里面一次选中一段。键盘：上下键加减当前段（段内循环，不进位）；
//   左右键、Tab、Shift-Tab 在段之间移动（Tab 走完最后一段才离开输入框）；数字键输入
//   当前段（两位，写满跳到下一段）；`a`、`p` 设上午/下午；退格、删除还原当前段。编辑
//   规则见 `TimeEditor`（不带界面，可单独测试）。
// - `TimePicker`：`TimeField` 加右边的时钟按钮，点开弹出面板：时、分、（秒）、（上午/
//   下午）各一列可滚动的数字，点哪个设哪个，触屏上不用打字也能选。
//
// 与 gpui-kit 的不同：
//
// - gpui-kit 只有 `TimeField`（状态在 `TimeFieldState` 实体里，用事件订阅变化）；这里
//   和 kit 里其它受控组件一致：值由调用方给，变了调用 `on_change`；外面给的值变了就
//   覆盖输入框里的，没变时保留写了一半的数字；
// - 弹出的选择面板是补充，gpui-kit 的时间选择只嵌在日期选择里；
// - 左右键按视觉方向：从右往左的布局里“时”在最右边，按左键走向后一段；
// - 时间用 `@time.PlainTime`，不带纳秒；
// - 读屏：输入框是一个 `Group`（名字默认“时间”，`a11y_label` 可改），各段是 `SpinButton`
//   （“小时”“分钟”“秒”“上午/下午”，值是显示的两位数字或 AM/PM），增、减动作给这一段加减
//   一档（段内循环，和上下键一样），设值动作把这一段设成给的数；面板里每列是一个
//   `ListBox`，格子是 `ListBoxOption`，当前值是选中。

///|
/// 一个时间输入框跨帧保存的状态：编辑器和上一次外面给的值。
priv struct TimeFieldState {
  editor : TimeEditor
  /// 上一次外面给的值：和这次不同说明外面改了，要覆盖编辑器里的。用户编辑后
  /// 外面不一定回传（不受控的用法），所以它只记外面给过什么，不跟着编辑走
  mut last_value : @time.PlainTime
}

///|
let time_field_states : @ui.KeyedState[TimeFieldState] = @ui.KeyedState::new()

///|
/// 取（没有就建）输入框 `id` 的状态，并把外面给的精度、小时制、值同步进去：值和上一次
/// 外面给的不同才覆盖编辑器里的。`TimeField` 和 `TimePicker`（面板里的编辑器和
/// 输入框共用同一个）都用它。
fn time_field_state_of(
  window : @ui.Window,
  id : String,
  precision : TimePrecision,
  hour_cycle : HourCycle,
  value : @time.PlainTime,
) -> TimeFieldState {
  let state = window.use_keyed_state(time_field_states, id, () => {
    let editor = TimeEditor::new()
    editor.set_precision(precision)
    editor.set_hour_cycle(hour_cycle)
    editor.set_time(value) |> ignore
    { editor, last_value: value, }
  })
  let editor = state.editor
  if editor.precision() != precision {
    editor.set_precision(precision)
  }
  if editor.hour_cycle() != hour_cycle {
    editor.set_hour_cycle(hour_cycle)
  }
  if state.last_value != value {
    state.last_value = value
    editor.set_time(value) |> ignore
  }
  state
}

///|
pub struct TimeField {
  priv id : String
  priv mut value : @time.PlainTime
  priv mut precision : TimePrecision
  priv mut hour_cycle : HourCycle
  priv mut size : Size
  priv mut disabled : Bool
  priv mut invalid : Bool
  priv mut width : Float?
  priv mut suffix : @ui.AnyElement?
  priv mut on_change : ((@time.PlainTime, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 新建时间输入框：`00:00`、24 小时制、精确到分、中号。`id` 在同一个父元素下要
/// 唯一；输入框是 `<id>`，各段是 `<id>-hour`、`<id>-minute`、`<id>-second`、
/// `<id>-period`。
pub fn TimeField::new(id : String) -> TimeField {
  {
    id,
    value: try! @time.PlainTime::of(0, 0, 0, 0),
    precision: Minute,
    hour_cycle: H23,
    size: Medium,
    disabled: false,
    invalid: false,
    width: None,
    suffix: None,
    on_change: None,
    a11y_label: None,
  }
}

///|
pub fn TimeField::value(self : TimeField, value : @time.PlainTime) -> TimeField {
  self.value = value
  self
}

///|
pub fn TimeField::precision(
  self : TimeField,
  precision : TimePrecision,
) -> TimeField {
  self.precision = precision
  self
}

///|
pub fn TimeField::hour_cycle(
  self : TimeField,
  hour_cycle : HourCycle,
) -> TimeField {
  self.hour_cycle = hour_cycle
  self
}

///|
pub fn TimeField::with_size(self : TimeField, size : Size) -> TimeField {
  self.size = size
  self
}

///|
pub fn TimeField::small(self : TimeField) -> TimeField {
  self.with_size(Small)
}

///|
pub fn TimeField::large(self : TimeField) -> TimeField {
  self.with_size(Large)
}

///|
pub fn TimeField::disabled(self : TimeField, disabled : Bool) -> TimeField {
  self.disabled = disabled
  self
}

///|
/// 显示调用方的校验结果（边框变成危险色），不会拦住编辑。
pub fn TimeField::invalid(self : TimeField, invalid : Bool) -> TimeField {
  self.invalid = invalid
  self
}

///|
pub fn TimeField::w(self : TimeField, width : Float) -> TimeField {
  self.width = Some(width)
  self
}

///|
/// 输入框尾部的元素（`TimePicker` 放时钟按钮）。
pub fn[E : @ui.IntoElement] TimeField::suffix(
  self : TimeField,
  suffix : E,
) -> TimeField {
  self.suffix = Some(suffix.into_any())
  self
}

///|
/// 用户编辑后调用，参数是新的时间。
pub fn TimeField::on_change(
  self : TimeField,
  handler : (@time.PlainTime, @ui.Window, @ui.App) -> Unit,
) -> TimeField {
  self.on_change = Some(handler)
  self
}

///|
/// 读屏读出的名字，默认“时间”。
pub fn TimeField::a11y_label(self : TimeField, label : String) -> TimeField {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for TimeField with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend TimeField with @ui.IntoElement::{into_any}

///|
/// 按下的键对应的编辑，返回编辑有没有改动时间；不是编辑用的键返回 `None`。
fn time_field_key(
  editor : TimeEditor,
  keystroke : @ui.Keystroke,
  rtl : Bool,
) -> Bool? {
  let m = keystroke.modifiers
  if m.control || m.alt || m.platform {
    return None
  }
  let key = keystroke.key
  if m.shift && key != "tab" {
    return None
  }
  // 视觉上向左：从左往右时是前一段，从右往左时是后一段
  let forward = if rtl { -1 } else { 1 }
  match key {
    "up" => Some(editor.step(1))
    "down" => Some(editor.step(-1))
    "left" => {
      editor.move_segment(-forward) |> ignore
      Some(false)
    }
    "right" => {
      editor.move_segment(forward) |> ignore
      Some(false)
    }
    "backspace" | "delete" => Some(editor.clear_segment())
    "a" | "A" => Some(editor.input_period(false))
    "p" | "P" => Some(editor.input_period(true))
    _ =>
      if key.length() == 1 && key >= "0" && key <= "9" {
        Some(editor.input_digit(key.code_unit_at(0).to_int() - 48))
      } else {
        None
      }
  }
}

///|
pub impl @ui.RenderOnce for TimeField with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let state = time_field_state_of(
    window,
    self.id,
    self.precision,
    self.hour_cycle,
    self.value,
  )
  let editor = state.editor
  let enabled = !self.disabled
  let focus = window.use_focus_handle("\{self.id}#focus").tab_stop(enabled)
  let focused = focus.is_focused(window)
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let emit = (window : @ui.Window, app : @ui.App) => {
    let time = editor.time()
    if self.on_change is Some(handler) {
      handler(time, window, app)
    }
  }
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  // 读屏的增减、设值：先选中那一段，改了才调 `on_change`
  let adjust = (
    segment : TimeSegment,
    delta : Int32,
    window : @ui.Window,
    app : @ui.App,
  ) => {
    let before = editor.time()
    editor.select_segment(segment) |> ignore
    editor.step(delta) |> ignore
    window.refresh()
    if editor.time() != before {
      emit(window, app)
    }
  }
  let set_to = (
    segment : TimeSegment,
    value : Double,
    window : @ui.Window,
    app : @ui.App,
  ) => {
    let before = editor.time()
    editor.set_segment_value(segment, value.round().to_int()) |> ignore
    window.refresh()
    if editor.time() != before {
      emit(window, app)
    }
  }
  let text_size = self.size.input_text_size()
  let radius = theme.radius
  let frame = @ui.div()
    .id(self.id)
    .flex()
    .flex_row_dir(app)
    .items_center()
    .flex_none()
    .bg(theme.input_background())
    .text_color(c.foreground)
    .border(1.0)
    .border_color(if self.invalid { c.danger } else { c.input })
    .rounded(radius)
    .h(self.size.fit_input_height(window))
    .text_size(text_size)
    .px(4.0)
  if self.width is Some(width) {
    frame.w(width) |> ignore
  }
  if self.disabled {
    frame.opacity(0.5) |> ignore
  }
  if text is Some(text) {
    frame.a11y_role(Group).a11y_label(self.a11y_label.unwrap_or(text.time))
    |> ignore
    if self.disabled {
      frame.a11y_disabled() |> ignore
    }
    if self.invalid {
      frame.a11y_invalid() |> ignore
    }
  }
  let segments = editor.segments()
  for i, segment in segments {
    let selected = focused && enabled && editor.selected_segment() == segment
    let cell = @ui.div()
      .id("\{self.id}-\{segment.name()}")
      .px(2.0)
      .rounded(radius / 2.0)
    if selected {
      cell.bg(c.selection) |> ignore
    }
    if segment is Period {
      cell.ms(4.0, app) |> ignore
    }
    // 上午/下午按语言写；数字段用编辑器的两位写法
    let shown = if segment is Period {
      KitStrings::of(window).am_pm[editor.value(segment)]
    } else {
      editor.label(segment)
    }
    if enabled {
      cell
      .cursor_pointer()
      .on_mouse_down(Left, (_, window, _) => {
        // 按在某一段上：选中它，不要让外面的“按在空白处”再选第一段
        editor.select_segment(segment) |> ignore
        focus.focus(window)
        window.stop_propagation()
        window.refresh()
      })
      |> ignore
    }
    if text is Some(text) {
      let (min, max) = editor.bounds(segment)
      cell
      .a11y_role(SpinButton)
      .a11y_label(segment.a11y_name(text))
      .a11y_value(shown)
      .a11y_range(
        editor.value(segment).to_double(),
        min=min.to_double(),
        max=max.to_double(),
        step=1.0,
      )
      |> ignore
      if enabled {
        cell
        .a11y_on_increment((window, app) => adjust(segment, 1, window, app))
        .a11y_on_decrement((window, app) => adjust(segment, -1, window, app))
        .a11y_on_set_numeric_value((value, window, app) => {
          set_to(segment, value, window, app)
        })
        |> ignore
      } else {
        cell.a11y_disabled() |> ignore
      }
      // 显示的文字已经是这一段的值，不再单独出现
      cell.child(@ui.div().a11y_exclude().child(shown)) |> ignore
    } else {
      cell.child(shown) |> ignore
    }
    frame.child(cell) |> ignore
    // 段之间的冒号
    let next_is_colon = i + 1 < segments.length() &&
      !(segments[i + 1] is Period)
    if next_is_colon {
      let colon = @ui.div().child(":")
      if text is Some(_) {
        colon.a11y_exclude() |> ignore
      }
      frame.child(colon) |> ignore
    }
  }
  // 空白处：撑满剩下的宽度，按下选中第一段
  frame.child(@ui.div().id("\{self.id}-blank").flex_1().h_full().min_w(2.0))
  |> ignore
  if self.suffix is Some(suffix) {
    frame.child(suffix) |> ignore
  }
  if enabled {
    frame
    .track_focus(focus)
    .on_mouse_down(Left, (_, window, _) => {
      editor.select_segment(Hour) |> ignore
      focus.focus(window)
      window.refresh()
    })
    .on_key_down((event, window, app) => {
      // 弹出的面板在键盘分发树里还挂在输入框下面：焦点在面板里时按键归面板
      if !focus.is_focused(window) {
        return
      }
      let before = editor.time()
      let key = event.keystroke.key
      let is_tab = key == "tab"
      if is_tab {
        let m = event.keystroke.modifiers
        if m.control || m.alt || m.platform {
          return
        }
        // Tab 先走各段，走完最后一段才离开输入框
        if editor.move_segment(if m.shift { -1 } else { 1 }) {
          window.stop_propagation()
          window.refresh()
        }
        return
      }
      guard time_field_key(editor, event.keystroke, rtl) is Some(_) else {
        return
      }
      window.stop_propagation()
      window.refresh()
      if editor.time() != before {
        emit(window, app)
      }
    })
    |> ignore
    if focused {
      focus_ring(frame, radius~, border=1.0) |> ignore
    }
  }
  frame.into_any()
}

// ---- 弹出的选择面板 ----

///|
/// 面板里一列的一格高度，文字放大时跟着长。
fn time_picker_row_height(window : @ui.Window) -> Float {
  fit_text_height(window, 28.0, rem(0.875) * 1.4)
}

///|
/// 一列能看到几格。
let time_picker_visible_rows : Float = 6.0

///|
priv struct TimePickerState {
  /// 打开后是否已经把各列滚到选中的值
  mut scrolled : Bool
  /// 已经试着滚了几帧：第一帧还没排版，滚动范围是 0，滚不动，要等排版之后再试
  mut attempts : Int32
}

///|
let time_picker_states : @ui.KeyedState[TimePickerState] = @ui.KeyedState::new()

///|
let time_picker_scrolls : @ui.KeyedState[@ui.ScrollHandle] = @ui.KeyedState::new()

///|
pub struct TimePicker {
  priv id : String
  priv mut value : @time.PlainTime
  priv mut precision : TimePrecision
  priv mut hour_cycle : HourCycle
  priv mut size : Size
  priv mut disabled : Bool
  priv mut invalid : Bool
  priv mut width : Float?
  priv mut on_change : ((@time.PlainTime, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 新建时间选择：输入框加时钟按钮。`id` 在同一个父元素下要唯一；输入框是
/// `<id>`（段见 `TimeField::new`），时钟按钮是 `<id>-open`，面板里的格子是
/// `<id>-<hour|minute|second|period>-<显示的值>`。
pub fn TimePicker::new(id : String) -> TimePicker {
  {
    id,
    value: try! @time.PlainTime::of(0, 0, 0, 0),
    precision: Minute,
    hour_cycle: H23,
    size: Medium,
    disabled: false,
    invalid: false,
    width: None,
    on_change: None,
    a11y_label: None,
  }
}

///|
pub fn TimePicker::value(
  self : TimePicker,
  value : @time.PlainTime,
) -> TimePicker {
  self.value = value
  self
}

///|
pub fn TimePicker::precision(
  self : TimePicker,
  precision : TimePrecision,
) -> TimePicker {
  self.precision = precision
  self
}

///|
pub fn TimePicker::hour_cycle(
  self : TimePicker,
  hour_cycle : HourCycle,
) -> TimePicker {
  self.hour_cycle = hour_cycle
  self
}

///|
pub fn TimePicker::with_size(self : TimePicker, size : Size) -> TimePicker {
  self.size = size
  self
}

///|
pub fn TimePicker::disabled(self : TimePicker, disabled : Bool) -> TimePicker {
  self.disabled = disabled
  self
}

///|
pub fn TimePicker::invalid(self : TimePicker, invalid : Bool) -> TimePicker {
  self.invalid = invalid
  self
}

///|
pub fn TimePicker::w(self : TimePicker, width : Float) -> TimePicker {
  self.width = Some(width)
  self
}

///|
/// 用户在输入框里编辑，或者在面板里点选后调用，参数是新的时间。
pub fn TimePicker::on_change(
  self : TimePicker,
  handler : (@time.PlainTime, @ui.Window, @ui.App) -> Unit,
) -> TimePicker {
  self.on_change = Some(handler)
  self
}

///|
/// 读屏读出的名字，默认“时间”。
pub fn TimePicker::a11y_label(self : TimePicker, label : String) -> TimePicker {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for TimePicker with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend TimePicker with @ui.IntoElement::{into_any}

///|
/// 一列：标题下面一排可点的格子，选中的那格是主色。
fn time_picker_column(
  picker : TimePicker,
  editor : TimeEditor,
  segment : TimeSegment,
  scroll : @ui.ScrollHandle,
  apply : (TimeSegment, Int32, @ui.Window, @ui.App) -> Unit,
  am_pm : Array[String],
  text : KitStrings?,
  window : @ui.Window,
) -> @ui.Div {
  let theme = Theme::global()
  let c = theme.colors
  let (min, max) = editor.bounds(segment)
  let current = editor.value(segment)
  let row_height = time_picker_row_height(window)
  let mut list_height = row_height * time_picker_visible_rows
  if window.text_scale() > 1.0 {
    // 格子变高后少露几格，面板不超出窗口
    let room = window.overlay_area(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0)).height *
      0.6
    list_height = list_height.min(room.max(row_height * 2.0))
  }
  let list = v_flex()
    .id("\{picker.id}-\{segment.name()}-list")
    .h(list_height)
    .overflow_y_scroll(scroll)
    .p(2.0)
    .gap(2.0)
  if text is Some(text) {
    list.a11y_role(ListBox).a11y_label(segment.a11y_name(text)) |> ignore
  }
  for value in min..<=max {
    let label = if segment is Period {
      am_pm[value]
    } else {
      time_two_digits(value)
    }
    let cell = h_flex()
      .id("\{picker.id}-\{segment.name()}-\{value}")
      .h(row_height - 2.0)
      .w(44.0 + text_growth(window, 28.0))
      .flex_none()
      .justify_center()
      .rounded(theme.radius)
      .cursor_pointer()
      .text_size(rem(0.875))
      .on_click((_, window, app) => apply(segment, value, window, app))
    if value == current {
      cell.bg(theme.tokens.primary).text_color(c.primary_foreground) |> ignore
    } else {
      cell
      .hover(s => s.bg(theme.tokens.accent))
      .active(s => s.bg(theme.tokens.secondary_active))
      |> ignore
    }
    if text is Some(_) {
      cell.a11y_role(ListBoxOption).a11y_selected(value == current) |> ignore
    }
    list.child(cell.child(label)) |> ignore
  }
  list
}

///|
pub impl @ui.RenderOnce for TimePicker with fn render(self, window, app) {
  let theme = Theme::global()
  // 面板里的编辑器和输入框共用同一个状态（同一个 id）
  let fstate = time_field_state_of(
    window,
    self.id,
    self.precision,
    self.hour_cycle,
    self.value,
  )
  let editor = fstate.editor
  let pstate = window.use_keyed_state(time_picker_states, self.id, () => {
    scrolled: false,
    attempts: 0,
  })
  let apply = (
    segment : TimeSegment,
    value : Int32,
    window : @ui.Window,
    app : @ui.App,
  ) => {
    if editor.set_segment_value(segment, value) {
      if self.on_change is Some(handler) {
        handler(editor.time(), window, app)
      }
    }
    window.refresh()
  }
  let segments = editor.segments()
  let open_button = Button::new("\{self.id}-open")
    .icon(Clock)
    .ghost()
    .small()
    .disabled(self.disabled)
    .tooltip(KitStrings::of(window).choose_time)
  if window.accessibility_recording() {
    open_button.a11y_label(KitStrings::of(window).choose_time) |> ignore
  }
  let popover = Popover::new("\{self.id}-popover")
    .anchor(TopRight)
    .trigger(open_button)
    .on_open_change((open, _, _) => if !open { pstate.scrolled = false })
    .content_with_state((state, window, _) => {
      let text = if window.accessibility_recording() {
        Some(KitStrings::of(window))
      } else {
        None
      }
      let row = h_flex().gap(4.0)
      for segment in segments {
        let scroll = window.use_keyed_state(
          time_picker_scrolls,
          "\{self.id}-\{segment.name()}",
          () => @ui.ScrollHandle::new(),
        )
        if !pstate.scrolled {
          // 打开后：把选中的值滚到靠上第三格。第一帧还没排版，滚动范围是 0，
          // 要等排版出来再滚；列比窗口矮（上午/下午）永远滚不动，试两帧就放弃
          let (min, _) = editor.bounds(segment)
          let at = Float::from_int((editor.value(segment) - min).to_int())
          if scroll.max_offset() > 0.0 {
            scroll.scroll_to(
              (at - 2.0).max(0.0) * time_picker_row_height(window),
            )
          }
        }
        row.child(
          time_picker_column(
            self,
            editor,
            segment,
            scroll,
            apply,
            KitStrings::of(window).am_pm,
            text,
            window,
          ),
        )
        |> ignore
      }
      if !pstate.scrolled {
        pstate.attempts += 1
        if pstate.attempts >= 2 {
          pstate.scrolled = true
        } else {
          window.refresh()
        }
      }
      v_flex()
      .gap(8.0)
      .child(row)
      .child(
        h_flex()
        .justify_end()
        .child(
          Button::new("\{self.id}-done")
          .label(KitStrings::of(window).done)
          .primary()
          .small()
          .on_click((window, _) => state.dismiss(window)),
        ),
      )
      .into_any()
    })
  let field = TimeField::new(self.id)
    .value(self.value)
    .precision(self.precision)
    .hour_cycle(self.hour_cycle)
    .with_size(self.size)
    .disabled(self.disabled)
    .invalid(self.invalid)
    .suffix(popover)
  if self.width is Some(width) {
    field.w(width) |> ignore
  }
  if self.a11y_label is Some(label) {
    field.a11y_label(label) |> ignore
  }
  if self.on_change is Some(handler) {
    field.on_change(handler) |> ignore
  }
  @ui.component(field)
}

///|
/// 一段在读屏里的名字（“小时”“分钟”“秒”“上午/下午”）。
fn TimeSegment::a11y_name(self : TimeSegment, text : KitStrings) -> String {
  match self {
    Hour => text.hours
    Minute => text.minutes
    Second => text.seconds
    Period => text.period
  }
}
