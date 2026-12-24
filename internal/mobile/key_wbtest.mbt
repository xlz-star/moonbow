///|
test "外接键盘的键码换成物理键位" {
  let name = (usage : Int32) => @ui.physical_key_name(usage).unwrap_or("")
  assert_eq(
    [1, 2, 11, 16, 30, 44, 50, 53, 57, 59, 68, 87, 88, 102, 103, 105, 108, 111].map(code => {
        name(evdev_usage(code))
      },
    ),
    [
      "Escape", "Digit1", "Digit0", "KeyQ", "KeyA", "KeyZ", "KeyM", "Slash", "Space",
      "F1", "F10", "F11", "F12", "Home", "ArrowUp", "ArrowLeft", "ArrowDown", "Delete",
    ],
  )
  // 修饰键和超出范围的没有键位
  assert_eq([0, 29, 42, 56, 400, -1].map(evdev_usage), [0, 0, 0, 0, 0, 0])
  assert_eq(
    [2000, 2001, 2009, 2012, 2017, 2042, 2055, 2071, 2090, 2101, 2119].map(code => {
      name(ohos_usage(code))
    }),
    [
      "Digit0", "Digit1", "Digit9", "ArrowUp", "KeyA", "KeyZ", "Backspace", "Delete",
      "F1", "F12", "NumpadEnter",
    ],
  )
  assert_eq([2047, 2072].map(ohos_usage), [0, 0])
}

///|
test "外接键盘按下、重复、松开分开送，软键盘按下后马上松开" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let handle = app.focus_handle()
  let log = []
  let root = () => {
    @ui.div()
    .track_focus(handle)
    .on_key_down((e, _, _) => {
      log.push("\{e.keystroke.key} \{e.is_held} \{e.keystroke.modifiers.shift}")
    })
    .on_key_up((e, _, _) => log.push("\{e.keystroke.key} up"))
    .into_any()
  }
  window.draw(root(), 100.0, 100.0, 1.0)
  window.focus(handle.id())
  dispatch_key(window, "a", 4 | 64 | (4 << 8)) |> ignore
  dispatch_key(window, "a", 4 | 16 | 64 | (4 << 8)) |> ignore
  dispatch_key(window, "a", 32 | 64 | (4 << 8)) |> ignore
  assert_eq(log, ["a false true", "a true true", "a up"])
  log.clear()
  dispatch_key(window, "backspace", 0) |> ignore
  assert_eq(log, ["backspace false false", "backspace up"])
}
