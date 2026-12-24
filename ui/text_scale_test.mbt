// 文字缩放倍数（`App::text_scale`）：字号和行高各乘一次、`Div::max_text_scale` 的上限、
// 运行中改倍数后重新布局，以及输入框的光标、点击和行数限制。

///|
let scale_cases : Array[Float] = [0.85, 1.3, 2.0, 3.1]

///|
fn scale_close(a : Float, b : Float) -> Bool {
  (a - b).abs() < 0.01
}

///|
/// 探针记下的 (字号, 行高, 倍数)。
fn scale_seen(probe : Ref[@ui.ResolvedText?]) -> (Float, Float, Float) {
  guard probe.val is Some(text) else { abort("探针没有画出来") }
  (text.style.font_size, text.style.line_height, text.scale)
}

///|
/// 内容是 `content` 的文字元素的位置。
fn scale_text_bounds(window : @ui.Window, content : String) -> @scene.Bounds {
  fn find(node : @ui.InspectNode) -> @scene.Bounds? {
    if node.text == Some(content) {
      return Some(node.bounds)
    }
    for child in node.children {
      if find(child) is Some(bounds) {
        return Some(bounds)
      }
    }
    None
  }

  guard find(window.inspect()) is Some(bounds) else {
    abort("没有画出文字 \{content}")
  }
  bounds
}

///|
/// 场景里所有矩形和字形的位置。
fn scale_geometry(window : @ui.Window) -> Array[@scene.Bounds] {
  let scene = window.scene()
  [
    ..scene.quads().iter().map(q => q.bounds),
    ..scene.sprites().iter().map(s => s.bounds),
  ]
}

///|
/// `build` 按参数里的倍数写字号和行高：倍数设给应用、`build(1)` 画出来的，必须和应用不缩放、
/// 直接写成放大后的值画出来的完全一样。
fn scale_equivalent(
  build : (@ui.App, @ui.Window, Float) -> () -> @ui.Div,
) -> Unit raise {
  for scale in scale_cases {
    let shot = (app_scale : Float, written : Float) => {
      let app = fonts()
      app.set_text_scale(app_scale)
      let window = @ui.Window::new(app)
      let root = build(app, window, written)
      // 焦点在第一帧之后才生效，光标第二帧才画
      frame(window, root())
      frame(window, root())
      scale_geometry(window)
    }
    let scaled = shot(scale, 1.0)
    assert_true(scaled.length() > 0)
    assert_eq(scaled, shot(1.0, scale))
  }
}

///|
test "文字倍数：字号和行高各乘一次，嵌套、只设字号、只设行高都一样；字间距和 px 尺寸不变" {
  for scale in scale_cases {
    let app = @ui.App::new()
    app.set_text_scale(scale)
    let window = @ui.Window::new(app)
    let probes : Array[Ref[@ui.ResolvedText?]] = Array::makei(6, _ => Ref(None))
    let inside = Ref(0.0F)
    frame(
      window,
      @ui.div()
      .child(ts_probe(probes[0]))
      .child(
        @ui.div()
        .w(50.0)
        .h(40.0)
        .bg(color(1))
        .text_size(20.0)
        .letter_spacing(2.0)
        .child(ts_probe(probes[1]))
        // 中间隔一层没有文字样式的元素，再继承、再覆盖
        .child(@ui.div().child(ts_probe(probes[2])))
        .child(@ui.div().text_size(10.0).child(ts_probe(probes[3]))),
      )
      .child(@ui.div().line_height(30.0).child(ts_probe(probes[4])))
      .child(
        @ui.div().text_size(20.0).line_height(24.0).child(ts_probe(probes[5])),
      )
      .child(
        @ui.canvas((_, window) => inside.val = window.text_scale())
        .w(1.0)
        .h(1.0),
      ),
    )
    let base = @ui.default_text.style
    for
      i, expected in [
        (base.font_size, base.line_height),
        (20.0F, 28.0F),
        (20.0F, 28.0F),
        (10.0F, 14.0F),
        (base.font_size, 30.0F),
        (20.0F, 24.0F),
      ] {
      let (font_size, line_height, seen) = scale_seen(probes[i])
      assert_true(scale_close(font_size, expected.0 * scale))
      assert_true(scale_close(line_height, expected.1 * scale))
      assert_eq(seen, scale)
    }
    assert_eq(probes[3].val.unwrap().style.letter_spacing, Some(2.0))
    let box = bounds_of(window, color(1))
    assert_eq((box.width, box.height), (50.0, 40.0))
    assert_eq(inside.val, scale)
    assert_eq(window.text_scale(), scale)
  }
}

///|
test "文字倍数上限：嵌套时取更小的，不影响外面；只压低不抬高，不大于 0 的忽略" {
  let probes : Array[Ref[@ui.ResolvedText?]] = Array::makei(6, _ => Ref(None))
  let root = () => {
    @ui.div()
    .text_size(10.0)
    .child(
      @ui.div()
      .max_text_scale(1.5)
      .child(ts_probe(probes[0]))
      .child(@ui.div().max_text_scale(3.0).child(ts_probe(probes[1])))
      .child(
        @ui.div().max_text_scale(1.0).text_size(20.0).child(ts_probe(probes[2])),
      )
      // 推迟绘制的内容沿用原位置的上限
      .child(
        @ui.deferred(@ui.div().absolute().top(50.0).child(ts_probe(probes[3]))),
      ),
    )
    .child(ts_probe(probes[4]))
    .child(@ui.div().max_text_scale(0.0).child(ts_probe(probes[5])))
  }
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  app.set_text_scale(2.0)
  frame(window, root())
  assert_eq(probes.map(scale_seen), [
    (15.0, 21.0, 1.5),
    (15.0, 21.0, 1.5),
    (20.0, 28.0, 1.0),
    (15.0, 21.0, 1.5),
    (20.0, 28.0, 2.0),
    (20.0, 28.0, 2.0),
  ])
  // 倍数比上限小：上限不起作用
  app.set_text_scale(0.5)
  frame(window, root())
  for i, probe in probes {
    let size : Float = if i == 2 { 10.0 } else { 5.0 }
    assert_eq(scale_seen(probe), (size, size * 1.4, 0.5))
  }
}

///|
test "文字倍数：文字、富文本、可选文字和直接写放大后的字号画出来一样" {
  scale_equivalent((_, _, written) => {
    () => {
      @ui.div()
      .w(200.0)
      .p(8.0)
      .text_size(10.0 * written)
      .line_height(15.0 * written)
      .child("The quick brown fox jumps over the lazy dog")
      .child(
        @ui.div()
        .text_size(13.0 * written)
        .line_height(18.0 * written)
        .text_right()
        .child(
          @ui.styled_text("bold and plain").highlight(
            0,
            4,
            @ui.HighlightStyle::new(weight=700),
          ),
        ),
      )
      .child(
        @ui.div()
        .whitespace_nowrap()
        .text_ellipsis()
        .child("a very long line that does not fit in the box at all"),
      )
    }
  })
}

///|
test "文字倍数：输入框的内容、占位文字、光标、选区和自动行高与直接写放大后的字号一样" {
  let field = (
    app : @ui.App,
    window : @ui.Window,
    written : Float,
    input : @ui.Entity[@ui.TextInput],
  ) => {
    input.read(app).focus_handle().focus(window)
    () => {
      @ui.div()
      .w(300.0)
      .text_size(11.0 * written)
      .line_height(16.0 * written)
      .child(input)
    }
  }
  // 单行：全选
  scale_equivalent((app, window, written) => {
    let input = app.new_entity(cx => @ui.TextInput::new(cx))
    let root = field(app, window, written, input)
    input.update(app, (input, cx) => input.set_text("hello world", cx))
    frame(window, root())
    press_keys(window, "cmd-a")
    root
  })
  // 单行：占位文字
  scale_equivalent((app, window, written) => {
    let input = app.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="placeholder")
    })
    field(app, window, written, input)
  })
  // 多行：自动行高，占位文字和正文的首行基线对齐
  for text in ["", "one\n中文\n\nfour"] {
    scale_equivalent((app, window, written) => {
      let input = app.new_entity(cx => {
        @ui.TextInput::new(
          cx,
          multiline=true,
          min_lines=2,
          max_lines=3,
          auto_line_height=true,
          align_placeholder_baseline=true,
          placeholder="请输入 hint",
        )
      })
      input.update(app, (input, cx) => input.set_text(text, cx))
      field(app, window, written, input)
    })
  }
}

///|
test "文字倍数：输入框的光标落在放大后的字形之间，点击按放大后的位置定位" {
  for scale in scale_cases {
    let app = fonts()
    // 每次点击隔一秒，不算连击
    let now = Ref(0.0)
    app.set_clock(() => now.val)
    app.set_text_scale(scale)
    let window = @ui.Window::new(app)
    let input = app.new_entity(cx => @ui.TextInput::new(cx))
    let redraw = () => {
      frame(
        window,
        @ui.div().w(300.0).text_size(10.0).line_height(16.0).child(input),
      )
    }
    input.read(app).focus_handle().focus(window)
    redraw()
    type_text(window, "hello")
    redraw()
    let layout = app
      .text_system()
      .layout("hello", {
        ..@ui.default_text.style,
        font_size: 10.0 * scale,
        line_height: 16.0 * scale,
      })
    // 文字区域从 (11, 7) 开始
    let caret = window.ime_cursor_bounds().unwrap()
    assert_true((caret.x - 11.0 - layout.width()).abs() < 1.0)
    assert_true((caret.height - 16.0 * scale).abs() < 1.0)
    assert_true((area_height(window) - 14.0 - 16.0 * scale).abs() < 1.0)
    for index in 0..<5 {
      let (x, _) = layout.position_for_index(index)
      let y = caret.bottom() - 2.0
      now.val += 1000.0
      press_at(window, 11.0 + x + 0.5, y)
      release_at(window, 11.0 + x + 0.5, y)
      assert_eq(input.read(app).selected_range(), (index, index))
    }
  }
}

///|
test "文字倍数：多行输入框的最少、最多行数按放大后的行高算，运行中改倍数光标仍看得见" {
  let app = fonts()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, multiline=true, min_lines=2, max_lines=4)
  })
  let redraw = () => {
    frame(
      window,
      @ui.div().w(300.0).text_size(10.0).line_height(16.0).child(input),
    )
  }
  input.read(app).focus_handle().focus(window)
  for scale in [1.0F, ..scale_cases] {
    app.set_text_scale(scale)
    for case in [("", 2), ("a\nb\nc", 3), ("a\nb\nc\nd\ne\nf", 4)] {
      let (text, lines) = case
      input.update(app, (input, cx) => input.set_text(text, cx))
      redraw()
      let expected = Float::from_int(lines) * 16.0 * scale + 14.0
      assert_true((area_height(window) - expected).abs() < 1.0)
    }
  }
  // 停在 3.1 倍、滚到末尾，再换回 1 倍和 2 倍：没有新的输入，光标也留在框里
  for scale in [1.0F, 2.0] {
    app.set_text_scale(scale)
    redraw()
    let height = area_height(window)
    assert_true((height - 64.0 * scale - 14.0).abs() < 1.0)
    let caret = window.ime_cursor_bounds().unwrap()
    assert_true((caret.height - 16.0 * scale).abs() < 1.0)
    assert_true(caret.y >= 0.0 && caret.bottom() <= height)
  }
}

///|
test "文字倍数：运行中改了以后重新布局，缓存视图重画，上限变了也一样" {
  let app = fonts()
  let window = @ui.Window::new(app)
  window.set_inspect(true)
  let capped = Ref(false)
  let (cached, renders) = panel(app, (_, _) => {
    @ui.div().text_size(10.0).line_height(20.0).child("cached")
  })
  let (root, _) = host(app, window, () => {
    let slot = @ui.div()
    if capped.val {
      slot.max_text_scale(1.0) |> ignore
    }
    @ui.div()
    .text_size(10.0)
    .line_height(20.0)
    .child("above")
    .child(slot.child(@ui.cached_view(cached, box100())))
  })
  let heights = () => {
    render(window)
    (
      scale_text_bounds(window, "above").height,
      scale_text_bounds(window, "cached").y,
      scale_text_bounds(window, "cached").height,
    )
  }
  assert_eq(heights(), (20.0, 20.0, 20.0))
  app.set_text_scale(2.0)
  assert_eq(heights(), (40.0, 40.0, 40.0))
  assert_eq(renders.val, 2)
  // 没有变化：沿用缓存
  app.set_text_scale(2.0)
  assert_eq(heights(), (40.0, 40.0, 40.0))
  assert_eq(renders.val, 2)
  // 只有祖先的上限变了：继承到的样式不同，缓存的视图也要重画
  capped.val = true
  root.notify(app)
  assert_eq(heights(), (40.0, 40.0, 20.0))
  assert_eq(renders.val, 3)
  app.set_text_scale(1.0)
  assert_eq(heights(), (20.0, 20.0, 20.0))
}

///|
test "文字倍数：行高不一的虚拟列表改倍数后重新测量，顶上的那一项不动" {
  let app = fonts()
  let window = @ui.Window::new(app)
  window.set_inspect(true)
  let state = @ui.ListState::new(50)
  let redraw = () => {
    frame(
      window,
      @ui.div()
      .size_full()
      .text_size(10.0)
      .line_height(20.0)
      .child(
        @ui.list(state, @ui.div().w(300.0).h(200.0).style(), i => {
          @ui.div().child("row \{i}")
        }),
      ),
    )
  }
  redraw()
  state.scroll_to_item(20)
  redraw()
  assert_eq(scale_text_bounds(window, "row 20").y, 0.0)
  assert_eq(scale_text_bounds(window, "row 21").y, 20.0)
  app.set_text_scale(2.0)
  redraw()
  assert_eq(scale_text_bounds(window, "row 20").y, 0.0)
  assert_eq(scale_text_bounds(window, "row 21").y, 40.0)
  // 往回滚到按 1 倍量过的项：按新的高度排
  state.scroll_to_item(5)
  redraw()
  assert_eq(scale_text_bounds(window, "row 5").y, 0.0)
  assert_eq(scale_text_bounds(window, "row 6").y, 40.0)
}

///|
test "文字倍数：默认跟随系统；应用自己设过以后系统再变也不跟" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  app.set_system_text_scale(1.3)
  assert_eq(window.text_scale(), 1.3)
  app.set_text_scale(1.0)
  app.set_system_text_scale(2.0)
  assert_eq(window.text_scale(), 1.0)
}
