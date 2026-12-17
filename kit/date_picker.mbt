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
/// 自定义星期标题和单元格装饰，可用于显示节假日或日程标记。
pub fn DatePicker::render(
  self : DatePicker,
  width : Float,
  row_height : Float,
  selected? : Int32,
  today? : Int32,
  adjacent~ : Bool = true,
  outline_today~ : Bool = false,
  weekday~ : (Int32) -> String = i => ["M", "T", "W", "T", "F", "S", "S"][i],
  decorate? : (Int32, @ui.Div) -> Unit,
  foreground~ : @scene.Rgba = Theme::global().colors.foreground,
  muted~ : @scene.Rgba = Theme::global().colors.muted_foreground,
  accent~ : @scene.Rgba = Theme::global().colors.ring,
  hover~ : @scene.Rgba = Theme::global().colors.input,
) -> @ui.Div {
  let cw = width / 7
  let rh = row_height
  let grid = @ui.div().w(width).h(7 * rh).flex_none()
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
    grid.child(
      cell(i)
      .text_color(muted)
      .text_size(10)
      .font_weight(600)
      .child(weekday((self.week_start + i) % 7)),
    )
    |> ignore
  }
  let side = (rh - 2).min(cw - 2).min(26).max(0)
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
    let n = @ui.div()
      .flex_row()
      .items_center()
      .justify_center()
      .size(side)
      .rounded(side)
      .text_size(if rh < 20 { 10 } else { 12 })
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
