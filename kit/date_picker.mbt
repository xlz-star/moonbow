///|
/// 受控月历。日期用 Unix 日序表示，周一为 0。选中项和显示月份可分别更新。
pub struct DatePicker {
  priv id : String
  priv first : Int32
  priv start : Int32
  priv end : Int32
  priv week_start : Int32
  priv select : (Int32, @ui.Window, @ui.App) -> Unit
}

///|
pub fn DatePicker::new(
  id : String,
  day : Int32,
  select : (Int32, @ui.Window, @ui.App) -> Unit,
  week_start~ : Int32 = 0,
) -> DatePicker {
  let day = day.clamp(min=-719162, max=2932896)
  let base = try! @time.PlainDate::from_unix_day(day.to_int64())
  let first = day - base.day() + 1
  let week_start = week_start.clamp(min=0, max=6)
  let start = first - ((first + 3 - week_start) % 7 + 7) % 7
  { id, first, start, end: first + base.days_in_month(), week_start, select, }
}

///|
/// 当月的标题，按语言写：`March 2024`、`2024年3月`、`март 2024 г.`。月份名取自 `@i18n`
/// 的数据包（`yMMMM` 骨架），传 `window.locale()` 就跟着界面语言。
pub fn DatePicker::title(self : DatePicker, locale : @i18n.Locale) -> String {
  let first_day = @i18n.DateTime::from_unix_millis(
    self.first.to_int64() * 86400000L,
  )
  try! @i18n.format_skeleton(locale, first_day, "yMMMM")
}

///|
/// 渲染月历。星期表头默认取 `window` 当前位置的语言对应的字符串表，`strings` 换成别的表，
/// `weekday` 自定义表头文字（参数 0 是周一）；单元格装饰可用于显示节假日或日程标记。
/// `row_height` 是标准字号下的行高，文字放大时每行再加上文字多占的高度，见
/// `fit_text_height`；`width` 不变，一列放不下的文字不再放大。
pub fn DatePicker::render(
  self : DatePicker,
  width : Float,
  row_height : Float,
  selected? : Int32,
  today? : Int32,
  adjacent~ : Bool = true,
  outline_today~ : Bool = false,
  weekday? : (Int32) -> String,
  strings? : KitStrings,
  window~ : @ui.Window,
  decorate? : (Int32, @ui.Div) -> Unit,
  foreground~ : @scene.Rgba = Theme::global().colors.foreground,
  muted~ : @scene.Rgba = Theme::global().colors.muted_foreground,
  accent~ : @scene.Rgba = Theme::global().colors.ring,
  hover~ : @scene.Rgba = Theme::global().colors.input,
) -> @ui.Div {
  let labels = match strings {
    Some(strings) => strings
    None => KitStrings::of(window)
  }
  let weekday = match weekday {
    Some(f) => f
    // 字符串表里的星期周日在前，表头参数 0 是周一
    None => i => labels.weekdays[(i + 1) % 7]
  }
  let cw = width / 7
  let growth = text_growth(window, 12 * 1.4)
  let rh = row_height + growth
  // 列宽由调用方定：文字最多放大到 `room` 放得下为止，不小于标准大小
  let fit = (text : String, size : Float, weight : Int32, room : Float) => {
    if window.text_scale() <= 1 {
      return window.text_scale()
    }
    let style = {
      ..window.text_style().style,
      font_size: size,
      line_height: size,
      weight,
    }
    let width = window.text_system().layout(text, style).width()
    (room / width.max(1)).max(1)
  }
  let grid = @ui.div().w(width).h(7 * rh).flex_none()
  // 读屏要知道界面语言（日期的读法、“今天”）
  let a11y : (@i18n.Locale, String)? = if window.accessibility_recording() {
    Some((window.locale(), KitStrings::of(window).today))
  } else {
    None
  }
  if a11y is Some((locale, _)) {
    // 行数含星期表头一行；日期格子报在网格里的行列，表头在第 0 行
    grid.a11y_role(Grid).a11y_label(self.title(locale)).a11y_table_size(7, 7)
    |> ignore
  }
  let cell = (i : Int32) => {
    @ui.div()
    .absolute()
    .left(Float::from_int(i % 7) * cw)
    .top(Float::from_int(i / 7) * rh)
    .w(cw)
    .h(rh)
    .flex_row()
    .items_center()
    .justify_center()
  }
  for i in 0..<7 {
    let label = weekday((self.week_start + i) % 7)
    let head = cell(i)
      .text_color(muted)
      .text_size(10)
      .max_text_scale(fit(label, 10, 600, cw))
      .font_weight(600)
      .child(label)
    if a11y is Some(_) {
      head.a11y_role(ColumnHeader).a11y_cell(0, i) |> ignore
    }
    grid.child(head) |> ignore
  }
  let day_size : Float = if row_height < 20 { 10 } else { 12 }
  let side = (rh - 2).min(cw - 2).min(26 + growth).max(0)
  for j in 0..<42 {
    let day = self.start + j
    let outside = day < self.first || day >= self.end
    if day < -719162 || day > 2932896 || (outside && !adjacent) {
      continue
    }
    let current = today == Some(day)
    let b = cell(j + 7)
      .id("\{self.id}-\{day}")
      .cursor_pointer()
      .rounded(8)
      .hover(s => s.bg(hover))
      .active(s => s.bg(muted.opacity(0.25)))
      .on_click((_, w, app) => (self.select)(day, w, app))
    if a11y is Some((locale, today_text)) {
      b
      .a11y_role(GridCell)
      .a11y_label(date_label(locale, day))
      .a11y_cell(j / 7 + 1, j % 7)
      .a11y_selected(selected == Some(day))
      |> ignore
      if current {
        b.a11y_description(today_text) |> ignore
      }
    }
    let n = @ui.div()
      .flex_row()
      .items_center()
      .justify_center()
      .size(side)
      .rounded(side)
      .text_size(day_size)
      .max_text_scale(fit("30", day_size, 650, side - 2))
      .font_weight(if current { 650 } else { 450 })
      .text_color(
        if current {
          @scene.rgb(0xffffffU)
        } else if outside {
          muted
        } else {
          foreground
        },
      )
    if current {
      n.bg(accent) |> ignore
    }
    if selected == Some(day) && (!current || outline_today) {
      n.border(1.5).border_color(if current { foreground } else { accent })
      |> ignore
    }
    let number = if outside {
      (try! @time.PlainDate::from_unix_day(day.to_int64())).day()
    } else {
      day - self.first + 1
    }
    b.child(n.child(number.to_string())) |> ignore
    if decorate is Some(f) {
      f(day, b)
    }
    grid.child(b) |> ignore
  }
  grid
}

///|
/// 读屏读出的日期（`March 5, 2024`、`2024年3月5日`），按界面语言；数据包里没有这个
/// 语言的格式时退回 `2024-03-05`。
fn date_label(locale : @i18n.Locale, day : Int32) -> String {
  let date = @i18n.DateTime::from_unix_millis(day.to_int64() * 86400000L)
  @i18n.format_skeleton(locale, date, "yMMMMd") catch {
    _ => {
      let plain = try! @time.PlainDate::from_unix_day(day.to_int64())
      "\{plain.year()}-\{plain.month()}-\{plain.day()}"
    }
  }
}

///|
/// 上个月按钮的读屏名字，按界面语言。日期选择只画月历，翻月的按钮由使用方画：
/// 图标按钮用 `Button::a11y_label(DatePicker::previous_month_label(window))`。
pub fn DatePicker::previous_month_label(window : @ui.Window) -> String {
  KitStrings::of(window).previous_month
}

///|
/// 下个月按钮的读屏名字，见 `DatePicker::previous_month_label`。
pub fn DatePicker::next_month_label(window : @ui.Window) -> String {
  KitStrings::of(window).next_month
}
