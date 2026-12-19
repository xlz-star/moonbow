// 主题里的渐变：解析、令牌和纯色投影、编辑时的一致性，以及组件按令牌画出渐变。
// 测试共用全局主题，每个用到主题配置的测试结束时用 `reset_theme` 恢复默认。

///|
fn stop(color : @scene.Rgba, percentage : Float) -> @scene.LinearColorStop {
  @scene.linear_color_stop(color, percentage)
}

///|
fn gradient_config(
  colors : Array[(String, String)],
  mode~ : @kit.ThemeMode = Light,
) -> @kit.ThemeConfig {
  let map : Map[String, String] = Map([])
  for entry in colors {
    let (key, value) = entry
    map[key] = value
  }
  @kit.ThemeConfig::new("Gradient", mode, map)
}

///|
/// 恢复默认的浅色主题和圆角。
fn reset_theme() -> Unit {
  let theme = @kit.Theme::global()
  theme.apply_config(@kit.ThemeConfig::default_dark())
  theme.apply_config(@kit.ThemeConfig::default_light())
  theme.radius = 6.0
}

///|
test "渐变解析：角度、默认角度、方向关键字、色标位置，纯色照旧" {
  let from = parsed("#4F46E5")
  let to = parsed("#06B6D4")
  assert_eq(
    @kit.parse_background("linear-gradient(135deg, #4F46E5, #06B6D4)"),
    Some(@scene.linear_gradient(135.0, stop(from, 0.0), stop(to, 1.0))),
  )
  // 省略角度是 180 度（自上向下）
  assert_eq(
    @kit.parse_background("linear-gradient(#4F46E5, #06B6D4)"),
    Some(@scene.linear_gradient(180.0, stop(from, 0.0), stop(to, 1.0))),
  )
  // 方向关键字和色标位置、Tailwind 色名
  assert_eq(
    @kit.parse_background(
      "linear-gradient(to right, red-500 25%, blue-600 75%)",
    ),
    Some(
      @scene.linear_gradient(
        90.0,
        stop(parsed("red-500"), 0.25),
        stop(parsed("blue-600"), 0.75),
      ),
    ),
  )
  // 前缀不分大小写，首尾空白和段间空白不影响
  assert_eq(
    @kit.parse_background("  Linear-Gradient( 45deg ,  #4F46E5 ,#06B6D4 )  "),
    Some(@scene.linear_gradient(45.0, stop(from, 0.0), stop(to, 1.0))),
  )
  // 纯色：渐变解析之前先按颜色解析
  assert_eq(@kit.parse_background("#4F46E5"), Some(Solid(from)))
  assert_eq(
    @kit.parse_background("blue-500/50"),
    Some(Solid(parsed("blue-500/50"))),
  )
  // 代表色取起点色标的颜色
  assert_eq(
    @kit.parse_theme_color("linear-gradient(135deg, #4F46E5, #06B6D4)"),
    Some(from),
  )
  assert_eq(@kit.parse_theme_color("#06B6D4"), Some(to))
}

///|
test "渐变解析：角度取模，对角关键字，色标位置钳到 0 到 1" {
  let red = parsed("red-500")
  let blue = parsed("blue-500")
  let angle_of = (source : String) => {
    match @kit.parse_background(source) {
      Some(LinearGradient(angle~, ..)) => Some(angle)
      _ => None
    }
  }
  assert_eq(angle_of("linear-gradient(-90deg, red-500, blue-500)"), Some(270.0))
  assert_eq(angle_of("linear-gradient(450deg, red-500, blue-500)"), Some(90.0))
  assert_eq(angle_of("linear-gradient(360deg, red-500, blue-500)"), Some(0.0))
  assert_eq(angle_of("linear-gradient(12.5deg, red-500, blue-500)"), Some(12.5))
  // 数字和 deg 之间可以有空白，单位不分大小写
  assert_eq(
    angle_of("linear-gradient( 90 DEG , red-500, blue-500)"),
    Some(90.0),
  )
  assert_eq(angle_of("linear-gradient(90, red-500, blue-500)"), None)
  for
    pair in (
      [
        ("top", 0.0),
        ("right", 90.0),
        ("bottom", 180.0),
        ("left", 270.0),
        ("top right", 45.0),
        ("right top", 45.0),
        ("bottom right", 135.0),
        ("bottom left", 225.0),
        ("top left", 315.0),
      ] : Array[(String, Float)]) {
    let (direction, expected) = pair
    assert_eq(
      angle_of("linear-gradient(to \{direction}, red-500, blue-500)"),
      Some(expected),
    )
  }
  assert_eq(
    @kit.parse_background("linear-gradient(90deg, red-500 -20%, blue-500 150%)"),
    Some(@scene.linear_gradient(90.0, stop(red, 0.0), stop(blue, 1.0))),
  )
  // 只写位置的终点色标：起点默认 0
  assert_eq(
    @kit.parse_background("linear-gradient(90deg, red-500, blue-500 60%)"),
    Some(@scene.linear_gradient(90.0, stop(red, 0.0), stop(blue, 0.6))),
  )
}

///|
test "渐变解析：认不出的写法为 None" {
  for
    bad in [
      "", "linear-gradient", "linear-gradient()", "linear-gradient(red-500)",
      // 少于或多于两个色标
       "linear-gradient(90deg, red-500)", "linear-gradient(90deg, red-500, blue-500, green-500)",
      // 缺右括号、不是渐变函数
       "linear-gradient(90deg, red-500, blue-500", "radial-gradient(red-500, blue-500)",
      // 角度写法不认识
       "linear-gradient(abcdeg, red-500, blue-500)", "linear-gradient(to, red-500, blue-500)",
      "linear-gradient(to nowhere, red-500, blue-500)", "linear-gradient(to top bottom, red-500, blue-500)",
      "linear-gradient(to top right bottom, red-500, blue-500)",
      // 色标：认不出颜色、没有颜色、位置不是数
       "linear-gradient(90deg, nope-500, blue-500)", "linear-gradient(90deg, 50%, blue-500)",
      "linear-gradient(90deg, red-500 abc%, blue-500)", "linear-gradient(90deg, red-500, rgb(1, 2, 3))",
    ] {
    assert_true(@kit.parse_background(bad) is None)
    assert_true(@kit.parse_theme_color(bad) is None)
  }
  // 括号里的逗号不分段：这一项被当成一个色标，颜色认不出
  assert_true(
    @kit.parse_background("linear-gradient(90deg, rgb(1, 2, 3), #fff)") is None,
  )
}

///|
test "渐变解析：按色标逐个钳不透明度，纯色也钳" {
  let faint = parsed("#bfdbfe33")
  let blue = parsed("#3b82f6")
  assert_eq(
    @kit.parse_background_clamped("linear-gradient(#bfdbfe33, #3b82f6)", 0.2),
    Some(
      @scene.linear_gradient(
        180.0,
        stop({ ..faint, a: faint.a.min(0.2), }, 0.0),
        stop({ ..blue, a: 0.2, }, 1.0),
      ),
    ),
  )
  assert_eq(
    @kit.parse_background_clamped("#3b82f6", 0.2),
    Some(Solid({ ..blue, a: 0.2, })),
  )
  // 本来就低于上限的不动
  assert_eq(
    @kit.parse_background_clamped("#3b82f633", 0.5),
    Some(Solid(parsed("#3b82f633"))),
  )
  assert_true(@kit.parse_background_clamped("nope", 0.2) is None)
}

///|
test "主题配置：渐变进令牌，纯色投影是起点色，回退到令牌的字段沿用渐变" {
  let config = gradient_config([
    ("primary.background", "linear-gradient(135deg, #4F46E5, #06B6D4)"),
    (
      "button.primary.hover.background", "linear-gradient(to right, red-500 25%, blue-600 75%)",
    ),
  ])
  let theme = @kit.Theme::global()
  theme.apply_config(config)
  defer reset_theme()
  let from = parsed("#4F46E5")
  let to = parsed("#06B6D4")
  assert_eq(theme.colors.primary, from)
  assert_eq(theme.tokens.primary.color, from)
  assert_eq(
    theme.tokens.primary.background,
    @scene.linear_gradient(135.0, stop(from, 0.0), stop(to, 1.0)),
  )
  // 回退到 `tokens.primary` 的字段拿到同一个渐变，纯色投影是起点色
  assert_eq(
    theme.tokens.button_primary.background,
    theme.tokens.primary.background,
  )
  assert_eq(theme.colors.button_primary, from)
  assert_eq(
    theme.tokens.sidebar_primary.background,
    theme.tokens.primary.background,
  )
  assert_eq(
    theme.tokens.progress_bar.background,
    theme.tokens.primary.background,
  )
  assert_eq(
    theme.tokens.button_primary_hover.background,
    @scene.linear_gradient(
      90.0,
      stop(parsed("red-500"), 0.25),
      stop(parsed("blue-600"), 0.75),
    ),
  )
  assert_eq(theme.colors.button_primary_hover, parsed("red-500"))
  // 回退用纯色运算的字段只拿起点色：`primary_active` = primary 变暗
  assert_eq(theme.colors.primary_active, @kit.darken(from, 0.1))
  assert_eq(
    theme.tokens.primary_active,
    @kit.ThemeToken::solid(@kit.darken(from, 0.1)),
  )
  assert_eq(theme.mode, Light)
  // 没写渐变的字段仍是纯色令牌
  assert_eq(theme.tokens.border, @kit.ThemeToken::solid(theme.colors.border))
}

///|
test "主题配置：只认纯色的键写成渐变时退回默认；写错的底色退回回退值" {
  let default_border = @kit.Theme::global().colors.border
  let default_primary = @kit.Theme::global().colors.primary
  let config = gradient_config([
    ("border", "linear-gradient(135deg, #4F46E5, #06B6D4)"),
    ("primary.background", "linear-gradient(135deg, nope, #06B6D4)"),
  ])
  let theme = @kit.Theme::global()
  theme.apply_config(config)
  defer reset_theme()
  assert_eq(theme.colors.border, default_border)
  assert_eq(theme.tokens.border, @kit.ThemeToken::solid(default_border))
  // 渐变写错：按没写处理，取默认主题的 primary
  assert_eq(theme.colors.primary, default_primary)
  assert_eq(theme.tokens.primary, @kit.ThemeToken::solid(default_primary))
}

///|
test "主题配置：高亮底色逐色标钳不透明度，主题自己给的选区底色原样使用" {
  let blue = parsed("#3b82f6")
  let config = gradient_config([
    // 纯色超过上限：钳到 0.2，不重复衰减
    ("list.active.background", "#3b82f6"),
    // 起点色标很淡、终点色标不透明：终点色标要单独钳
    ("table.active.background", "linear-gradient(#bfdbfe33, #3b82f6)"),
    ("selection.background", "linear-gradient(#3b82f600, #3b82f6)"),
  ])
  let theme = @kit.Theme::global()
  theme.apply_config(config)
  defer reset_theme()
  assert_eq(theme.colors.list_active, { ..blue, a: 0.2, })
  assert_eq(theme.tokens.list_active.background, Solid({ ..blue, a: 0.2, }))
  let faint = parsed("#bfdbfe33")
  assert_eq(
    theme.tokens.table_active.background,
    @scene.linear_gradient(
      180.0,
      stop({ ..faint, a: faint.a.min(0.2), }, 0.0),
      stop({ ..blue, a: 0.2, }, 1.0),
    ),
  )
  assert_eq(
    theme.tokens.selection.background,
    @scene.linear_gradient(
      180.0,
      stop(parsed("#3b82f600"), 0.0),
      stop(blue, 1.0),
    ),
  )
  // 选区没给时，由 primary 推出来的选区保持 0.3
  let pale = parsed("#b3d4ff")
  theme.apply_config(gradient_config([("primary.background", "#b3d4ff")]))
  assert_eq(theme.colors.selection, { ..pale, a: 0.3, })
  assert_eq(theme.tokens.selection.background, Solid({ ..pale, a: 0.3, }))
  // 给了不透明的选区底色就原样用
  theme.apply_config(gradient_config([("selection.background", "#b3d4ff")]))
  assert_eq(theme.colors.selection, pale)
  assert_eq(theme.tokens.selection.background, Solid(pale))
}

///|
fn gradient_token(from : @scene.Rgba, to : @scene.Rgba) -> @kit.ThemeToken {
  @kit.ThemeToken::new(
    from,
    @scene.linear_gradient(135.0, stop(from, 0.0), stop(to, 1.0)),
  )
}

///|
test "主题更新：改 colors 会换掉对应的令牌，令牌上的渐变被纯色取代" {
  let app = @ui.App::new()
  reset_theme()
  defer reset_theme()
  let sidebar = @scene.rgb(0x123456U)
  let primary = @scene.rgb(0xABCDEFU)
  @kit.Theme::update(app, theme => {
    theme.colors.sidebar = sidebar
    theme.colors.primary = primary
    theme.radius = 0.0
  })
  let theme = @kit.Theme::global()
  assert_eq(theme.tokens.sidebar, @kit.ThemeToken::solid(sidebar))
  assert_eq(theme.tokens.primary, @kit.ThemeToken::solid(primary))
  assert_eq(theme.radius, 0.0)
  // 闭包的返回值原样给回
  assert_eq(@kit.Theme::update(app, theme => theme.radius), 0.0)
}

///|
test "主题更新：整体换调色板，所有令牌跟着重写" {
  let app = @ui.App::new()
  @kit.Theme::change(Dark, app)
  let dark = @kit.Theme::global().colors.copy()
  reset_theme()
  defer reset_theme()
  @kit.Theme::update(app, theme => theme.colors = dark)
  let theme = @kit.Theme::global()
  assert_eq(theme.tokens, @kit.ThemeTokens::from_colors(dark))
}

///|
test "主题更新：令牌上的渐变在改别的字段时保留，改它自己的颜色才换成纯色" {
  let app = @ui.App::new()
  reset_theme()
  defer reset_theme()
  let from = @scene.rgb(0x4F46E5U)
  let to = @scene.rgb(0x06B6D4U)
  let token = gradient_token(from, to)
  @kit.Theme::update(app, theme => theme.tokens.primary = token)
  let theme = @kit.Theme::global()
  // 令牌的代表色写回 colors，文字用 colors.primary 时和渐变的代表色一致
  assert_eq(theme.colors.primary, from)
  @kit.Theme::update(app, theme => {
    theme.colors.secondary = @scene.rgb(0x222222U)
  })
  assert_eq(theme.tokens.primary, token)
  // 把字段设成它原来的值算没改，渐变保留
  @kit.Theme::update(app, theme => theme.colors.primary = from)
  assert_eq(theme.tokens.primary, token)
  let solid = @scene.rgb(0x999999U)
  @kit.Theme::update(app, theme => theme.colors.primary = solid)
  assert_eq(theme.tokens.primary, @kit.ThemeToken::solid(solid))
}

///|
test "主题更新：设置模式载入那个模式的主题；闭包里安装的配置保留渐变，之后的编辑不被覆盖" {
  let app = @ui.App::new()
  reset_theme()
  defer reset_theme()
  let theme = @kit.Theme::global()
  let light_background = theme.colors.background
  @kit.Theme::update(app, theme => theme.mode = Dark)
  assert_true(theme.is_dark())
  assert_true(theme.colors.background != light_background)
  assert_eq(theme.tokens.background.color, theme.colors.background)
  // 在闭包里安装主题文件：配置把 colors 和令牌设成同一个颜色，渐变保留
  let config = gradient_config([
    ("primary.background", "linear-gradient(135deg, #4F46E5, #06B6D4)"),
  ])
  @kit.Theme::update(app, theme => theme.apply_config(config))
  assert_eq(theme.tokens.primary.color, theme.colors.primary)
  assert_true(theme.tokens.primary.background != Solid(theme.colors.primary))
  // 另一个模式的配置装进来之后，闭包里接着改的颜色和圆角不会被重新载入覆盖
  let dark_config = @kit.ThemeConfig::new(
    "Rounded Dark",
    Dark,
    { "primary.background": "#4F46E5" },
    radius=12.0,
  )
  let red = @scene.rgb(0xFF0000U)
  reset_theme()
  @kit.Theme::update(app, theme => {
    theme.apply_config(dark_config)
    theme.radius = 0.0
    theme.colors.primary = red
  })
  assert_true(theme.is_dark())
  assert_eq(theme.radius, 0.0)
  assert_eq(theme.colors.primary, red)
  assert_eq(theme.tokens.primary, @kit.ThemeToken::solid(red))
}

///|
/// 在用了 `component_gradients` 的主题下跑 `body`，结束后恢复默认主题。不加载
/// 字体：场景里的矩形只有组件自己画的。
fn gradient_run(body : (@testing.Tester) -> Unit raise) -> Unit raise {
  kit_run(motion=true, fonts=Empty, t => {
    @kit.Theme::global().apply_config(component_gradients())
    defer reset_theme()
    body(t)
  })
}

///|
/// 一套给了好几个渐变底色的配置，组件测试共用。
fn component_gradients() -> @kit.ThemeConfig {
  gradient_config([
    ("primary.background", "linear-gradient(135deg, #4F46E5, #06B6D4)"),
    (
      "primary.hover.background", "linear-gradient(to right, red-500 25%, blue-600 75%)",
    ),
    ("primary.active.background", "linear-gradient(155deg, #3730A3, #0E7490)"),
    ("switch.background", "linear-gradient(90deg, #111827, #374151)"),
    ("progress.bar.background", "linear-gradient(90deg, #22C55E, #3B82F6)"),
    ("slider.background", "linear-gradient(0deg, #F59E0B, #EF4444)"),
    ("muted.background", "linear-gradient(45deg, #E5E7EB, #D1D5DB)"),
  ])
}

///|
/// 窗口里有没有画出背景是 `background` 的矩形。
fn painted(window : @ui.Window, background : @scene.Background) -> Bool {
  window.scene().quads().iter().any(q => q.background == background)
}

///|
/// 画出 `root`。
fn gradient_show(t : @testing.Tester, root : @ui.Div) -> Unit {
  t.mount_element(() => root.into_any())
}

///|
test "按钮：主要按钮画出令牌里的渐变，悬停和按下换成各自的渐变，纯色投影不变" {
  gradient_run(t => {
    let theme = @kit.Theme::global()
    let window = t.window()
    t.mount_element(() => {
      @ui.div()
      .child(@kit.Button::new("save").primary().label("保存"))
      .into_any()
    })
    assert_eq(window.scene().quads().length(), 1)
    assert_true(window.scene().quads()[0].background is LinearGradient(_))
    assert_eq(
      window.scene().quads()[0].background,
      theme.tokens.button_primary.background,
    )
    // 纯色投影仍是纯色
    assert_eq(theme.colors.primary, parsed("#4F46E5"))
    assert_eq(theme.colors.button_primary, parsed("#4F46E5"))
    let button = @testing.by_id("save")
    t.hover(button)
    assert_eq(
      window.scene().quads()[0].background,
      theme.tokens.button_primary_hover.background,
    )
    assert_eq(
      window.scene().quads()[0].background,
      @scene.linear_gradient(
        90.0,
        stop(parsed("red-500"), 0.25),
        stop(parsed("blue-600"), 0.75),
      ),
    )
    let press = t.start_gesture(t.center(button))
    defer press.cancel()
    assert_eq(
      window.scene().quads()[0].background,
      theme.tokens.button_primary_active.background,
    )
    press.up()
  })
}

///|
test "按钮：描边的主要按钮把令牌渐变的每个色标按 10% 画出来" {
  gradient_run(t => {
    let theme = @kit.Theme::global()
    gradient_show(
      t,
      @ui.div().child(@kit.Button::new("o").primary().outline().label("描边")),
    )
    let expected = theme.tokens.primary.background.opacity(0.1)
    assert_true(expected is LinearGradient(_))
    assert_true(painted(t.window(), expected))
  })
}

///|
test "组件按令牌画渐变：开关、复选框、单选、进度条、滑块、标签、快捷键提示" {
  gradient_run(t => {
    let window = t.window()
    let tokens = @kit.Theme::global().tokens
    gradient_show(
      t,
      @ui.div()
      .child(@kit.Switch::new("sw").checked(true))
      .child(@kit.Switch::new("sw-off").checked(false)),
    )
    assert_true(painted(window, tokens.primary.background))
    assert_true(painted(window, tokens.switch.background))
    gradient_show(t, @ui.div().child(@kit.Checkbox::new("cb").checked(true)))
    assert_true(painted(window, tokens.primary.background))
    gradient_show(t, @ui.div().child(@kit.Radio::new("r").checked(true)))
    assert_true(painted(window, tokens.primary.background))
    gradient_show(t, @ui.div().child(@kit.Progress::new("p").value(40.0)))
    assert_true(painted(window, tokens.progress_bar.background))
    assert_true(painted(window, tokens.progress_bar.background.opacity(0.2)))
    gradient_show(
      t,
      @ui.div()
      .w(200.0)
      .child(@kit.Slider::new("sl").min(0.0).max(1.0).value(0.5)),
    )
    assert_true(painted(window, tokens.slider_bar.background))
    assert_true(painted(window, tokens.slider_bar.background.opacity(0.2)))
    assert_true(painted(window, tokens.slider_bar.background.opacity(0.5)))
    gradient_show(
      t,
      @ui.div().child(
        @kit.TabBar::new("tabs")
        .pill()
        .child(@kit.Tab::new("甲"))
        .child(@kit.Tab::new("乙")),
      ),
    )
    assert_true(painted(window, tokens.primary.background))
    gradient_show(t, @ui.div().child(@kit.Kbd::label("⌘K")))
    assert_true(painted(window, tokens.muted.background))
  })
}

///|
test "令牌可以直接当背景：div 画出令牌的渐变，纯色令牌画纯色" {
  gradient_run(t => {
    let tokens = @kit.Theme::global().tokens
    gradient_show(
      t,
      @ui.div()
      .child(@ui.div().size(20.0).bg(tokens.primary))
      .child(@ui.div().size(20.0).bg(tokens.border)),
    )
    let window = t.window()
    assert_eq(window.scene().quads()[0].background, tokens.primary.background)
    assert_eq(window.scene().quads()[1].background, Solid(tokens.border.color))
  })
}
