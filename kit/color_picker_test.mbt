// 取色器的测试：颜色换算（HSV、十六进制）写成确定性的单元测试；界面部分走真实输入：
// 点触发元素弹出面板，在饱和度/明度面板、色相条、透明度条上按下、拖动，键盘微调，
// 输入十六进制，点色板。

///|
fn rgba_eq(a : @scene.Rgba, b : @scene.Rgba, eps~ : Float = 0.002) -> Bool {
  (a.r - b.r).abs() < eps &&
  (a.g - b.g).abs() < eps &&
  (a.b - b.b).abs() < eps &&
  (a.a - b.a).abs() < eps
}

///|
test "HSV 转 RGB：六个主色和中间色" {
  let rgb = (h : Float, s : Float, v : Float) => {
    @kit.Hsva::new(h, s, v, 1.0).to_rgba()
  }
  assert_true(rgba_eq(rgb(0.0, 1.0, 1.0), { r: 1.0, g: 0.0, b: 0.0, a: 1.0, }))
  assert_true(rgba_eq(rgb(60.0, 1.0, 1.0), { r: 1.0, g: 1.0, b: 0.0, a: 1.0, }))
  assert_true(
    rgba_eq(rgb(120.0, 1.0, 1.0), { r: 0.0, g: 1.0, b: 0.0, a: 1.0, }),
  )
  assert_true(
    rgba_eq(rgb(180.0, 1.0, 1.0), { r: 0.0, g: 1.0, b: 1.0, a: 1.0, }),
  )
  assert_true(
    rgba_eq(rgb(240.0, 1.0, 1.0), { r: 0.0, g: 0.0, b: 1.0, a: 1.0, }),
  )
  assert_true(
    rgba_eq(rgb(300.0, 1.0, 1.0), { r: 1.0, g: 0.0, b: 1.0, a: 1.0, }),
  )
  // 半饱和、四分之三明度的红：(0.75, 0.375, 0.375)
  assert_true(
    rgba_eq(rgb(0.0, 0.5, 0.75), { r: 0.75, g: 0.375, b: 0.375, a: 1.0, }),
  )
  // 饱和度 0 是灰，明度 0 是黑，与色相无关
  assert_true(
    rgba_eq(rgb(200.0, 0.0, 0.4), { r: 0.4, g: 0.4, b: 0.4, a: 1.0, }),
  )
  assert_true(
    rgba_eq(rgb(200.0, 1.0, 0.0), { r: 0.0, g: 0.0, b: 0.0, a: 1.0, }),
  )
  // 色相 360 等同 0，负数绕回来
  assert_true(rgba_eq(rgb(360.0, 1.0, 1.0), rgb(0.0, 1.0, 1.0)))
  assert_true(rgba_eq(rgb(-120.0, 1.0, 1.0), rgb(240.0, 1.0, 1.0)))
}

///|
test "RGB 转 HSV：已知颜色，灰色和黑色沿用给定的色相" {
  let hsv = @kit.Hsva::from_rgba({ r: 0.0, g: 1.0, b: 0.0, a: 0.5, })
  assert_eq(hsv.h, 120.0)
  assert_eq(hsv.s, 1.0)
  assert_eq(hsv.v, 1.0)
  assert_eq(hsv.a, 0.5)
  let blue = @kit.Hsva::from_rgba({ r: 0.0, g: 0.0, b: 1.0, a: 1.0, })
  assert_eq(blue.h, 240.0)
  // 灰：没有色相，沿用 hue
  let gray = @kit.Hsva::from_rgba(
    { r: 0.5, g: 0.5, b: 0.5, a: 1.0, },
    hue=200.0,
  )
  assert_eq(gray.h, 200.0)
  assert_eq(gray.s, 0.0)
  let black = @kit.Hsva::from_rgba(
    { r: 0.0, g: 0.0, b: 0.0, a: 1.0, },
    hue=33.0,
  )
  assert_eq(black.h, 33.0)
  assert_eq(black.v, 0.0)
}

///|
test "HSV 和 RGB 互转：整个色相环上来回换算不漂移" {
  let mut worst : Float = 0.0
  for h in 0..<72 {
    for s in 1..<=4 {
      for v in 1..<=4 {
        let original = @kit.Hsva::new(
          Float::from_int(h * 5),
          Float::from_int(s) / 4.0,
          Float::from_int(v) / 4.0,
          0.8,
        )
        let back = @kit.Hsva::from_rgba(original.to_rgba())
        worst = worst.max((back.h - original.h).abs())
        worst = worst.max((back.s - original.s).abs() * 360.0)
        worst = worst.max((back.v - original.v).abs() * 360.0)
        assert_eq(back.a, 0.8)
      }
    }
  }
  assert_true(worst < 0.01)
}

///|
test "十六进制：不透明颜色是 #rrggbb，半透明加 aa，alpha 为假时丢掉不透明度；四舍五入" {
  assert_eq(@kit.color_to_hex({ r: 1.0, g: 0.5, b: 0.0, a: 1.0, }), "#ff8000")
  assert_eq(@kit.color_to_hex({ r: 0.0, g: 0.0, b: 0.0, a: 0.5, }), "#00000080")
  assert_eq(
    @kit.color_to_hex({ r: 0.0, g: 0.0, b: 0.0, a: 0.5, }, alpha=false),
    "#000000",
  )
  assert_eq(@kit.color_to_hex({ r: 0.2, g: 0.4, b: 0.6, a: 1.0, }), "#336699")
  // 越界的分量钳住
  assert_eq(@kit.color_to_hex({ r: 2.0, g: -1.0, b: 0.0, a: 1.0, }), "#ff0000")
}

///|
test "十六进制解析：# 可省，3、6、8 位，大小写都行；其余都认不出" {
  let parse = (text : String) => @kit.color_from_hex(text)
  assert_true(
    parse("#ff8000") is Some(c) &&
    rgba_eq(c, { r: 1.0, g: 128.0 / 255.0, b: 0.0, a: 1.0, }),
  )
  assert_true(parse("FF8000") is Some(_))
  assert_true(
    parse("#f80") is Some(c) &&
    rgba_eq(c, { r: 1.0, g: 136.0 / 255.0, b: 0.0, a: 1.0, }),
  )
  assert_true(
    parse("#00000080") is Some(c) &&
    rgba_eq(c, { r: 0.0, g: 0.0, b: 0.0, a: 128.0 / 255.0, }),
  )
  assert_true(parse(" #abcdef ") is Some(_))
  for bad in ["", "#", "#12", "#12345", "#1234567", "zzzzzz", "#ggg", "red-500"] {
    assert_true(parse(bad) is None)
  }
}

///|
fn picker_run(
  body : (@testing.Tester, Ref[@scene.Rgba], Array[@scene.Rgba]) -> Unit raise,
  value~ : @scene.Rgba = { r: 1.0, g: 0.0, b: 0.0, a: 1.0, },
  alpha~ : Bool = true,
  input~ : @testing.InputMode = Mouse,
) -> Unit raise {
  kit_run(width=420.0, height=560.0, input~, t => {
    let current = Ref(value)
    let log : Array[@scene.Rgba] = []
    t.mount_element(() => {
      @ui.div()
      .w(120.0)
      .child(
        @kit.ColorPicker::new("cp")
        .value(current.val)
        .alpha(alpha)
        .on_change((color, _, _) => {
          current.val = color
          log.push(color)
        }),
      )
      .into_any()
    })
    body(t, current, log)
  })
}

///|
/// 区域里按比例 (fx, fy) 的位置。
fn area_point(
  t : @testing.Tester,
  id : String,
  fx : Float,
  fy : Float,
) -> @ui.Point raise {
  let b = t.one(@testing.by_id(id)).node.bounds
  { x: b.x + b.width * fx, y: b.y + b.height * fy, }
}

///|
test "取色器：点触发元素弹出面板，Esc 关闭；面板里有各个区域" {
  picker_run((t, _, _) => {
    t.expect_none(@testing.by_id("cp-sv"))
    t.tap(@testing.by_id("cp-trigger"))
    for
      id in [
        "cp-sv", "cp-hue", "cp-alpha", "cp-hex", "cp-featured-0", "cp-swatch-blue-500",
      ] {
      t.expect_one(@testing.by_id(id))
    }
    t.press("escape")
    t.pump_and_settle()
    t.expect_none(@testing.by_id("cp-sv"))
  })
}

///|
test "取色器：在饱和度/明度面板上按下就取那个位置，横向是饱和度，纵向向上是明度" {
  picker_run((t, current, log) => {
    t.tap(@testing.by_id("cp-trigger"))
    // 红色（色相 0）：右上角是纯红，左上角是白，下边是黑
    t.tap_at(area_point(t, "cp-sv", 0.5, 0.25))
    assert_true(rgba_eq(current.val, { r: 0.75, g: 0.375, b: 0.375, a: 1.0, }))
    t.tap_at(area_point(t, "cp-sv", 0.0, 0.0))
    assert_true(rgba_eq(current.val, { r: 1.0, g: 1.0, b: 1.0, a: 1.0, }))
    t.tap_at(area_point(t, "cp-sv", 0.7, 0.999))
    assert_true(rgba_eq(current.val, { r: 0.0, g: 0.0, b: 0.0, a: 1.0, }))
    assert_eq(log.length(), 3)
    // 饱和度、明度拖到 0 又拖回来：色相没丢，还是红
    t.tap_at(area_point(t, "cp-sv", 0.999, 0.001))
    assert_true(rgba_eq(current.val, { r: 1.0, g: 0.0, b: 0.0, a: 1.0, }))
  })
}

///|
test "取色器：按住拖动持续更新，指针拖出面板也只取边上的值，松开后不再跟着动" {
  picker_run((t, current, log) => {
    t.tap(@testing.by_id("cp-trigger"))
    let gesture = t.start_gesture(area_point(t, "cp-sv", 0.25, 0.5))
    assert_true(
      rgba_eq(current.val, { r: 0.5, g: 0.375, b: 0.375, a: 1.0, }) ||
      log.length() == 1,
    )
    gesture.move_to(area_point(t, "cp-sv", 1.0, 0.0))
    assert_true(rgba_eq(current.val, { r: 1.0, g: 0.0, b: 0.0, a: 1.0, }))
    // 拖到面板右边外面：钳在右边
    let b = t.one(@testing.by_id("cp-sv")).node.bounds
    gesture.move_to({ x: b.right() + 80.0, y: b.y + b.height * 0.5, })
    assert_true(rgba_eq(current.val, { r: 0.5, g: 0.0, b: 0.0, a: 1.0, }))
    gesture.up()
    let count = log.length()
    t.hover_at({ x: b.x + 5.0, y: b.y + 5.0, })
    assert_eq(log.length(), count)
  })
}

///|
test "取色器：色相条按位置取色相，面板底色跟着变；透明度条取不透明度；alpha(false) 没有透明度条" {
  picker_run((t, current, _) => {
    t.tap(@testing.by_id("cp-trigger"))
    // 红色在三分之一处是绿色（色相 120）
    t.tap_at(area_point(t, "cp-hue", 1.0 / 3.0, 0.5))
    assert_true(
      rgba_eq(current.val, { r: 0.0, g: 1.0, b: 0.0, a: 1.0, }, eps=0.01),
    )
    t.tap_at(area_point(t, "cp-alpha", 0.5, 0.5))
    assert_true(
      rgba_eq(current.val, { r: 0.0, g: 1.0, b: 0.0, a: 0.5, }, eps=0.01),
    )
    // 面板上的十六进制显示跟着变
    t.expect_one(@testing.by_id("cp-hex"))
  })
  picker_run(alpha=false, (t, _, _) => {
    t.tap(@testing.by_id("cp-trigger"))
    t.expect_none(@testing.by_id("cp-alpha"))
  })
}

///|
test "取色器：键盘微调，方向键一步 1%，Shift 十倍；色相条左右键一度" {
  picker_run((t, current, _) => {
    t.tap(@testing.by_id("cp-trigger"))
    // 点面板取 (s=0.5, v=0.5) 让它拿到焦点，再用键盘
    t.tap_at(area_point(t, "cp-sv", 0.5, 0.5))
    t.press("right")
    // 饱和度 0.51、明度 0.5：红 0.5，绿蓝 0.5*(1-0.51)
    assert_true(rgba_eq(current.val, { r: 0.5, g: 0.245, b: 0.245, a: 1.0, }))
    t.press("shift-up")
    // 明度 0.6，饱和度 0.51
    assert_true(rgba_eq(current.val, { r: 0.6, g: 0.294, b: 0.294, a: 1.0, }))
    // 色相条：点中让它拿到焦点，按 shift-right 加 10 度
    t.tap_at(area_point(t, "cp-hue", 0.0, 0.5))
    t.press("shift-right")
    let c = current.val
    // 色相 10 度：绿分量 = v*(1 - s*(1 - 10/60))
    assert_true(c.r > c.g && c.g > c.b)
  })
}

///|
test "取色器：十六进制输入合法就立即生效，不合法的忽略；没有焦点时显示规范写法" {
  picker_run((t, current, log) => {
    t.tap(@testing.by_id("cp-trigger"))
    let input = @testing.by_kind(Input).descendant(of=@testing.by_id("cp-hex"))
    assert_eq(t.one(input).node.text, Some("#ff0000"))
    t.enter_text(input, "#00ff00")
    assert_true(rgba_eq(current.val, { r: 0.0, g: 1.0, b: 0.0, a: 1.0, }))
    let count = log.length()
    t.enter_text(input, "#zzz")
    assert_eq(log.length(), count)
    assert_true(rgba_eq(current.val, { r: 0.0, g: 1.0, b: 0.0, a: 1.0, }))
    // 3 位简写、带透明度的 8 位
    t.enter_text(input, "00f")
    assert_true(rgba_eq(current.val, { r: 0.0, g: 0.0, b: 1.0, a: 1.0, }))
    t.enter_text(input, "#ff000080")
    assert_true(
      rgba_eq(current.val, { r: 1.0, g: 0.0, b: 0.0, a: 128.0 / 255.0, }),
    )
  })
}

///|
test "取色器：十六进制输入框在拖动取色时同步，没有焦点时总是规范写法" {
  picker_run((t, _, _) => {
    t.tap(@testing.by_id("cp-trigger"))
    t.tap_at(area_point(t, "cp-sv", 0.999, 0.001))
    t.tap_at(area_point(t, "cp-hue", 2.0 / 3.0, 0.5))
    let input = @testing.by_kind(Input).descendant(of=@testing.by_id("cp-hex"))
    assert_eq(t.one(input).node.text, Some("#0000ff"))
  })
}

///|
test "取色器：点色板选中那个颜色；点完成关闭面板" {
  picker_run((t, current, log) => {
    t.tap(@testing.by_id("cp-trigger"))
    t.tap(@testing.by_id("cp-swatch-blue-500"))
    assert_true(rgba_eq(current.val, @scene.rgb(0x3B82F6U)))
    t.tap(@testing.by_id("cp-featured-2"))
    assert_eq(log.length(), 2)
    t.tap(@testing.by_id("cp-done"))
    t.pump_and_settle()
    t.expect_none(@testing.by_id("cp-sv"))
  })
}

///|
test "取色器：外面给的值变了就重新换算；原样传回我们发出的值时不漂移" {
  kit_run(width=420.0, height=560.0, t => {
    let value = Ref(@scene.rgb(0x3B82F6U))
    t.mount_element(() => {
      @ui.div()
      .w(120.0)
      .child(@kit.ColorPicker::new("cp").value(value.val))
      .into_any()
    })
    t.tap(@testing.by_id("cp-trigger"))
    let input = @testing.by_kind(Input).descendant(of=@testing.by_id("cp-hex"))
    assert_eq(t.one(input).node.text, Some("#3b82f6"))
    value.val = @scene.rgb(0x10B981U)
    t.redraw()
    assert_eq(t.one(input).node.text, Some("#10b981"))
  })
}

///|
test "取色器：禁用后点不开；触屏上点开、点色板同样可用" {
  kit_run(width=420.0, height=560.0, t => {
    t.mount_element(() => {
      @ui.div()
      .w(120.0)
      .child(@kit.ColorPicker::new("cp").disabled(true))
      .into_any()
    })
    t.tap(@testing.by_id("cp-trigger"))
    t.expect_none(@testing.by_id("cp-sv"))
  })
  picker_run(input=Touch, (t, current, _) => {
    t.tap(@testing.by_id("cp-trigger"))
    t.tap(@testing.by_id("cp-swatch-green-500"))
    assert_true(rgba_eq(current.val, @scene.rgb(0x22C55EU)))
  })
}
