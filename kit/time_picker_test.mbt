// 时间输入与选择的测试：编辑规则移植自 gpui-kit `time_field.rs` 的单元测试（不开窗口），
// 界面部分走真实的键盘、点击输入：整个输入框是一个 Tab 停靠点，一次选中一段，
// 数字、上下键、`a`/`p`、退格编辑当前段，Tab 走完各段才离开，点时钟按钮弹出面板点选。

///|
fn hms(h : Int32, m : Int32, s : Int32) -> @time.PlainTime {
  @time.PlainTime::of(h, m, s, 0) catch {
    _ => abort("时间不合法")
  }
}

///|
fn time_editor(
  precision : @kit.TimePrecision,
  hour_cycle : @kit.HourCycle,
) -> @kit.TimeEditor {
  let editor = @kit.TimeEditor::new()
  editor.set_precision(precision)
  editor.set_hour_cycle(hour_cycle)
  editor
}

///|
/// 依次输入：`a`、`p` 设上午下午，其余是数字。
fn type_keys(editor : @kit.TimeEditor, keys : String) -> Unit {
  for c in keys {
    match c {
      'a' => editor.input_period(false) |> ignore
      'p' => editor.input_period(true) |> ignore
      _ => editor.input_digit(c.to_int() - 48) |> ignore
    }
  }
}

///|
test "编辑器：输入数字填满各段并自动前进，最后一段写满后仍停在那一段" {
  let editor = time_editor(Second, H23)
  type_keys(editor, "093015")
  assert_eq(editor.time(), hms(9, 30, 15))
  assert_eq(editor.selected_segment(), Second)
}

///|
test "编辑器：开不了第二位的数字直接写满这一段" {
  let editor = time_editor(Minute, H23)
  type_keys(editor, "7")
  assert_eq(editor.time(), hms(7, 0, 0))
  assert_eq(editor.selected_segment(), Minute)
  type_keys(editor, "8")
  assert_eq(editor.time(), hms(7, 8, 0))
}

///|
test "编辑器：凑不成合法值的两位数，第二位重新开始" {
  let editor = time_editor(Minute, H23)
  // 2 再 5 凑不成 25 点：5 重新开始，并且写满
  type_keys(editor, "25")
  assert_eq(editor.time(), hms(5, 0, 0))
  assert_eq(editor.selected_segment(), Minute)
}

///|
test "编辑器：上下键在段内循环，不向前进位" {
  let editor = time_editor(Minute, H23)
  editor.set_time(hms(23, 59, 0)) |> ignore
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(0, 59, 0))
  editor.select_segment(Minute) |> ignore
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(0, 0, 0))
  editor.step(-1) |> ignore
  assert_eq(editor.time(), hms(0, 59, 0))
}

///|
test "编辑器：段之间移动在两端停住，没显示的段选不了" {
  let editor = time_editor(Minute, H23)
  assert_false(editor.move_segment(-1))
  assert_true(editor.move_segment(1))
  assert_false(editor.move_segment(1))
  assert_false(editor.select_segment(Second))
  assert_false(editor.select_segment(Period))
}

///|
test "编辑器：精确度改成分钟时秒清零，选中的秒段退回到时" {
  let editor = time_editor(Second, H23)
  editor.set_time(hms(9, 30, 15)) |> ignore
  editor.select_segment(Second) |> ignore
  editor.set_precision(Minute)
  assert_eq(editor.time(), hms(9, 30, 0))
  assert_eq(editor.selected_segment(), Hour)
}

///|
test "编辑器：退格只还原选中的那一段" {
  let editor = time_editor(Minute, H23)
  editor.set_time(hms(9, 30, 0)) |> ignore
  editor.select_segment(Minute) |> ignore
  assert_true(editor.clear_segment())
  assert_eq(editor.time(), hms(9, 0, 0))
}

///|
test "编辑器：12 小时制把午夜和正午都显示成 12" {
  let editor = time_editor(Minute, H12)
  for
    entry in [
      (0, "12", "AM"),
      (9, "09", "AM"),
      (12, "12", "PM"),
      (23, "11", "PM"),
    ] {
    let (hour, label, period) = entry
    editor.set_time(hms(hour, 0, 0)) |> ignore
    assert_eq(editor.label(Hour), label)
    assert_eq(editor.label(Period), period)
  }
}

///|
test "编辑器：12 小时制输入时上午下午保持不变，直到输入 a 或 p" {
  let editor = time_editor(Minute, H12)
  // 1 可能是 10 到 12 的开头，先等；再输 2 是 12，上午的 12 点是午夜
  type_keys(editor, "12")
  assert_eq(editor.time(), hms(0, 0, 0))
  type_keys(editor, "30p")
  assert_eq(editor.time(), hms(12, 30, 0))
  assert_eq(editor.selected_segment(), Period)
  editor.select_segment(Hour) |> ignore
  type_keys(editor, "9")
  assert_eq(editor.time(), hms(21, 30, 0))
  // 12 小时制里 “00” 不是小时：停在这一段
  editor.select_segment(Hour) |> ignore
  type_keys(editor, "00")
  assert_eq(editor.selected_segment(), Hour)
}

///|
test "编辑器：12 小时制的小时越过 12 进入另一半天，上下午段上数字键无效" {
  let editor = time_editor(Minute, H12)
  editor.set_time(hms(11, 0, 0)) |> ignore
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(12, 0, 0))
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(13, 0, 0))
  editor.step(-1) |> ignore
  assert_eq(editor.time(), hms(12, 0, 0))
  editor.step(-1) |> ignore
  assert_eq(editor.time(), hms(11, 0, 0))
  editor.set_time(hms(23, 0, 0)) |> ignore
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(0, 0, 0))
  editor.step(-1) |> ignore
  assert_eq(editor.time(), hms(23, 0, 0))
  editor.set_time(hms(12, 0, 0)) |> ignore
  editor.select_segment(Period) |> ignore
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(0, 0, 0))
  editor.step(1) |> ignore
  assert_eq(editor.time(), hms(12, 0, 0))
  assert_false(editor.input_digit(1))
}

///|
test "编辑器：外面给同一个时间时保留写了一半的数字，不同时覆盖" {
  let editor = time_editor(Minute, H23)
  type_keys(editor, "1")
  assert_eq(editor.pending_digit(), Some(1))
  assert_false(editor.set_time(hms(1, 0, 0)))
  assert_eq(editor.pending_digit(), Some(1))
  assert_true(editor.set_time(hms(5, 5, 0)))
  assert_eq(editor.pending_digit(), None)
}

///|
test "编辑器：点选一段的值：选中那一段再设，范围外和没显示的段无效" {
  let editor = time_editor(Minute, H12)
  editor.set_time(hms(15, 20, 0)) |> ignore
  assert_true(editor.set_segment_value(Hour, 9))
  assert_eq(editor.time(), hms(21, 20, 0))
  assert_true(editor.set_segment_value(Period, 0))
  assert_eq(editor.time(), hms(9, 20, 0))
  assert_false(editor.set_segment_value(Hour, 0))
  assert_false(editor.set_segment_value(Minute, 60))
  assert_false(editor.set_segment_value(Second, 5))
  assert_eq(editor.time(), hms(9, 20, 0))
}

///|
fn field_demo(
  log : Array[@time.PlainTime],
  value~ : @time.PlainTime = hms(0, 0, 0),
  precision~ : @kit.TimePrecision = Minute,
  cycle~ : @kit.HourCycle = H23,
  disabled~ : Bool = false,
) -> @ui.Div {
  @ui.div()
  .w(260.0)
  .child(
    @kit.TimeField::new("tf")
    .value(value)
    .precision(precision)
    .hour_cycle(cycle)
    .disabled(disabled)
    .on_change((time, _, _) => log.push(time)),
  )
}

///|
test "时间输入框：Tab 聚焦后输入数字逐段填，每次改动调用 on_change" {
  kit_run(t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => field_demo(log).into_any())
    t.press("tab")
    t.press("0 9 3 0")
    assert_eq(log.last(), Some(hms(9, 30, 0)))
    t.expect_one(@testing.by_text("09"))
    t.expect_one(@testing.by_text("30"))
  })
}

///|
test "时间输入框：上下键加减当前段，左右键换段" {
  kit_run(t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => field_demo(log, value=hms(9, 30, 0)).into_any())
    t.press("tab up up")
    assert_eq(log.last(), Some(hms(11, 30, 0)))
    t.press("right down")
    assert_eq(log.last(), Some(hms(11, 29, 0)))
    t.press("left down")
    assert_eq(log.last(), Some(hms(10, 29, 0)))
    // 退格还原当前段
    t.press("backspace")
    assert_eq(log.last(), Some(hms(0, 29, 0)))
  })
}

///|
test "时间输入框：Tab 先走各段，走完最后一段才把焦点交给后面的控件，Shift-Tab 反过来" {
  kit_run(t => {
    t.mount_element(() => {
      @kit.h_flex()
      .gap(8.0)
      .child(field_demo([]))
      .child(@kit.Button::new("next").label("下一个"))
      .into_any()
    })
    t.press("tab")
    let seg_focused = (id : String) => {
      t.one(@testing.by_id("tf")).node.focused || t.exists(@testing.by_id(id))
    }
    assert_true(seg_focused("tf-hour"))
    // 第一个 Tab 到“分”，第二个离开输入框
    t.press("tab")
    assert_true(t.one(@testing.by_id("tf")).node.focused)
    t.press("tab")
    assert_true(t.one(@testing.by_id("next")).node.focused)
    // Shift-Tab 回到输入框：焦点落在输入框上
    t.press("shift-tab")
    assert_true(t.one(@testing.by_id("tf")).node.focused)
  })
}

///|
test "时间输入框：12 小时制 a、p 设上午下午，显示 AM、PM" {
  kit_run(t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => {
      field_demo(log, value=hms(9, 5, 0), cycle=H12).into_any()
    })
    t.expect_one(@testing.by_text("09"))
    t.expect_one(@testing.by_text("AM"))
    t.press("tab right right p")
    assert_eq(log.last(), Some(hms(21, 5, 0)))
    t.expect_one(@testing.by_text("PM"))
    t.press("a")
    assert_eq(log.last(), Some(hms(9, 5, 0)))
  })
}

///|
test "时间输入框：点哪一段就选中哪一段，点空白处选中第一段；精确到秒时多一段" {
  kit_run(t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => {
      field_demo(log, value=hms(1, 2, 3), precision=Second).into_any()
    })
    t.tap(@testing.by_id("tf-second"))
    t.press("up")
    assert_eq(log.last(), Some(hms(1, 2, 4)))
    t.tap(@testing.by_id("tf-minute"))
    t.press("up")
    assert_eq(log.last(), Some(hms(1, 3, 4)))
    // 点空白处：回到第一段
    t.tap(@testing.by_id("tf-blank"))
    t.press("up")
    assert_eq(log.last(), Some(hms(2, 3, 4)))
  })
}

///|
test "时间输入框：外面给的值变了就覆盖，没变时保留写了一半的数字" {
  kit_run(t => {
    let external = Ref(hms(0, 0, 0))
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => field_demo(log, value=external.val).into_any())
    t.press("tab 1")
    // 写了一半：重画（外面还是原值）不丢掉它；再输 2 凑成 12
    t.pump()
    t.press("2")
    assert_eq(log.last(), Some(hms(12, 0, 0)))
    external.val = hms(7, 45, 0)
    t.redraw()
    t.expect_one(@testing.by_text("07"))
    t.expect_one(@testing.by_text("45"))
  })
}

///|
test "时间输入框：禁用后不进 Tab 顺序，按键无效" {
  kit_run(t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => field_demo(log, disabled=true).into_any())
    t.press("tab")
    assert_false(t.exists(@testing.focused()))
    t.press("1 up")
    t.tap(@testing.by_id("tf-hour"))
    t.press("up")
    assert_eq(log, [])
  })
}

///|
test "时间输入框：从右往左的布局里“时”在最右边，左键走向后一段" {
  kit_run(direction=Rtl, t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => field_demo(log, value=hms(9, 30, 0)).into_any())
    let hour = t.one(@testing.by_id("tf-hour")).node.bounds
    let minute = t.one(@testing.by_id("tf-minute")).node.bounds
    assert_true(hour.x > minute.x)
    t.press("tab left up")
    assert_eq(log.last(), Some(hms(9, 31, 0)))
  })
}

///|
fn picker_demo(
  log : Array[@time.PlainTime],
  cycle~ : @kit.HourCycle = H23,
) -> @ui.AnyElement {
  @ui.div()
  .w(280.0)
  .child(
    @kit.TimePicker::new("tp")
    .value(hms(9, 30, 0))
    .hour_cycle(cycle)
    .on_change((time, _, _) => log.push(time)),
  )
  .into_any()
}

///|
test "时间选择：点时钟按钮弹出面板，点格子设那一段的值，面板不关；点完成关闭" {
  kit_run(width=320.0, height=300.0, t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => picker_demo(log))
    t.expect_none(@testing.by_id("tp-hour-11"))
    t.tap(@testing.by_id("tp-open"))
    t.pump()
    t.expect_one(@testing.by_id("tp-hour-11"))
    t.tap(@testing.by_id("tp-hour-11"))
    assert_eq(log.last(), Some(hms(11, 30, 0)))
    t.tap(@testing.by_id("tp-minute-32"))
    assert_eq(log.last(), Some(hms(11, 32, 0)))
    // 输入框同步显示
    t.expect_one(
      @testing.by_text("11").descendant(of=@testing.by_id("tp-hour")),
    )
    t.expect_one(@testing.by_id("tp-done"))
    t.tap(@testing.by_id("tp-done"))
    t.pump_and_settle()
    t.expect_none(@testing.by_id("tp-hour-11"))
  })
}

///|
test "时间选择：12 小时制的面板有上午下午一列，点“PM”把时间移到下午" {
  kit_run(width=320.0, height=300.0, t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => picker_demo(log, cycle=H12))
    t.tap(@testing.by_id("tp-open"))
    t.pump()
    t.tap(@testing.by_id("tp-period-1"))
    assert_eq(log.last(), Some(hms(21, 30, 0)))
    // 小时列是 1 到 12
    t.expect_one(@testing.by_id("tp-hour-12"))
    t.expect_none(@testing.by_id("tp-hour-0"))
  })
}

///|
test "时间选择：触屏上点时钟按钮、点格子同样可用" {
  kit_run(width=320.0, height=300.0, input=Touch, t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => picker_demo(log))
    t.tap(@testing.by_id("tp-open"))
    t.pump()
    t.tap(@testing.by_id("tp-minute-32"))
    assert_eq(log.last(), Some(hms(9, 32, 0)))
  })
}

///|
test "时间选择：面板打开时选中的值已经滚进列表里；滚动列表能选到更远的值" {
  kit_run(width=320.0, height=300.0, t => {
    let log : Array[@time.PlainTime] = []
    t.mount_element(() => picker_demo(log))
    t.tap(@testing.by_id("tp-open"))
    t.pump()
    // 选中的 9 点和 30 分都在可见范围内，23 点要滚才看得到
    t.expect_one(@testing.by_id("tp-hour-9").visible())
    t.expect_one(@testing.by_id("tp-minute-30").visible())
    assert_false(t.exists(@testing.by_id("tp-hour-23").visible()))
    t.scroll(@testing.by_id("tp-hour-list"), dy=400.0)
    t.tap(@testing.by_id("tp-hour-23"))
    assert_eq(log.last(), Some(hms(23, 30, 0)))
  })
}
