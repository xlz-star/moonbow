///|
fn tag(i : UInt32) -> @scene.Rgba {
  @scene.rgb(0x200000U + i)
}

///|
fn block(i : UInt32) -> @ui.Div {
  @ui.div().bg(tag(i))
}

///|
/// 同一窗口连续绘制的几种结构：插入、删除、换父节点、调换顺序、加深嵌套。
fn variant(n : Int32) -> @ui.Div {
  match n {
    0 =>
      @ui.div()
      .size_full()
      .flex_row()
      .gap(4.0)
      .child(block(1).w(50.0))
      .child(
        block(2)
        .flex_col()
        .child("第一行文字")
        .child(block(3).h(20.0))
        .child(block(4).h(30.0)),
      )
      .child(block(5).flex_1().child("右侧说明 Notes"))
    1 =>
      @ui.div()
      .size_full()
      .flex_row()
      .gap(4.0)
      .child(block(6).w(20.0))
      .child(block(1).w(50.0))
      .child(
        block(5)
        .flex_1()
        .p(5.0)
        .child(block(3).h(20.0))
        .child("换行到这里"),
      )
    2 =>
      @ui.div()
      .size_full()
      .flex_col()
      .child(
        block(5)
        .flex_row()
        .child(block(4).w(30.0).h(10.0))
        .child(
          block(2)
          .flex_1()
          .child("顶部")
          .child(block(3).h(40.0))
          .child(block(1).h(5.0)),
        ),
      )
    3 => @ui.div()
    _ => variant(0)
  }
}

///|
/// 各窗口按首次绘制的顺序分配图块。比较绘制属性和每行覆盖率，
/// 同一字形在不同图集里的存放位置可以不同。
fn assert_same_sprites(a : @ui.Window, b : @ui.Window) -> Unit raise {
  let left = a.scene().sprites()
  let right = b.scene().sprites()
  assert_eq(left.length(), right.length())
  let pages = (atlas : @scene.Atlas) => {
    Array::makei(atlas.page_count(), i => {
      let (pixels, _) = atlas.upload_pixels(i, color=false)
      pixels
    })
  }
  let a_pages = pages(a.atlas())
  let b_pages = pages(b.atlas())
  for i, sprite in left {
    let x = sprite.tile
    let y = right[i].tile
    assert_eq((x.width, x.height), (y.width, y.height))
    assert_eq({ ..sprite, tile: y, }, right[i])
    for row in 0..<x.height {
      let p = (x.y + row) * a.atlas().page_size() + x.x
      let q = (y.y + row) * b.atlas().page_size() + y.x
      assert_eq(a_pages[x.page][p:p + x.width], b_pages[y.page][q:q + y.width])
    }
  }
}

///|
fn assert_same_as_fresh(
  window : @ui.Window,
  root : () -> @ui.Div,
  width : Float,
) -> Unit raise {
  window.draw(root().into_any(), width, 300.0, 1.0)
  let fresh = @ui.Window::new(window.app())
  fresh.draw(root().into_any(), width, 300.0, 1.0)
  assert_eq(window.scene().quads(), fresh.scene().quads())
  assert_same_sprites(window, fresh)
}

///|
test "保留布局树：切换取整模式时更新小数行高和单像素分隔线" {
  let window = @ui.Window::new(fonts())
  let scale = 2.625F
  let render = () => {
    window.draw(
      @ui.div()
      .flex_col()
      .line_height(19.25)
      .child(block(1).child("一行"))
      .child(block(2).h(1.0 / scale))
      .child(block(3).child(@ui.styled_text("下一行")))
      .into_any(),
      200.0,
      100.0,
      scale,
    )
  }
  render()
  assert_eq(bounds_of(window, tag(1)).height, 20.0 * scale)
  window.set_layout_rounding(false)
  for _ in 0..<2 {
    render()
    assert_eq(bounds_of(window, tag(1)).height, 19.25 * scale)
    assert_true((bounds_of(window, tag(2)).height - 1.0).abs() < 0.001)
    assert_eq(bounds_of(window, tag(3)).height, 19.25 * scale)
  }
  window.set_layout_rounding(true)
  render()
  assert_eq(bounds_of(window, tag(3)).height, 20.0 * scale)
}

///|
test "切换行内基线取整会刷新文字缓存，保留小数行顶和行距" {
  let window = @ui.Window::new(fonts())
  window.set_layout_rounding(false)
  // 字号和字形相同。行高相差 1 时，默认基线相差半个逻辑像素，
  // 开启取整后相差 0 或 1。用四倍缩放把这三种情况分开。
  let draw_rows = () => {
    window.draw(
      @ui.div()
      .pt(0.25)
      .flex_col()
      .child(block(1).line_height(20.25).child("A\nA"))
      .child(block(2).line_height(21.25).child("A"))
      .child(block(3).line_height(20.25).child(@ui.styled_text("A")))
      .into_any(),
      120.0,
      120.0,
      4.0,
    )
    let glyphs = window.scene().sprites()
    let y = (i : Int32, id : UInt32) => {
      glyphs[i].bounds.y - bounds_of(window, tag(id)).y
    }
    assert_eq(bounds_of(window, tag(1)).y, 1.0)
    assert_eq(bounds_of(window, tag(2)).y, 163.0)
    assert_eq(y(1, 1) - y(0, 1), 81.0)
    assert_eq(y(3, 3), y(0, 1))
    y(2, 2) - y(0, 1)
  }
  for _ in 0..<3 {
    assert_eq(draw_rows(), 2.0)
  }
  window.set_text_baseline_rounding(true)
  for _ in 0..<3 {
    let delta = draw_rows()
    assert_true(delta == 0.0 || delta == 4.0)
  }
  window.set_text_baseline_rounding(false)
  assert_eq(draw_rows(), 2.0)
}

///|
test "保留布局树：只改变继承的字距也要更新普通文字和富文本宽度" {
  let window = @ui.Window::new(fonts())
  let render = (spacing : Float) => {
    window.draw(
      @ui.div()
      .flex_row()
      .letter_spacing(spacing)
      .child(block(1).child("ABCD"))
      .child(block(2).child(@ui.styled_text("ABCD")))
      .into_any(),
      400.0,
      100.0,
      1.0,
    )
    (bounds_of(window, tag(1)).width, bounds_of(window, tag(2)).width)
  }
  let (plain, styled) = render(0.0)
  assert_eq(render(2.0), (plain + 8.0, styled + 8.0))
  assert_eq(render(0.0), (plain, styled))
}

///|
test "关闭取整时混排标签的宽度不逐项进位，重新启用时恢复默认" {
  let window = @ui.Window::new(fonts())
  let style = {
    ..@ui.default_text.style,
    letter_spacing: Some(-0.41),
    line_height: 24.6,
  }
  let label = "设备 DNS 12"
  let layout = window.text_system().layout(label, style)
  for rounded in [true, false, false, true] {
    window.set_layout_rounding(rounded)
    let row = @ui.div()
      .flex_row()
      .items_start()
      .letter_spacing(-0.41)
      .line_height(24.6)
    for i in 0..<8 {
      let cell = block(i.reinterpret_as_uint())
      if i % 2 == 0 {
        cell.child(label) |> ignore
      } else {
        cell.child(@ui.styled_text(label)) |> ignore
      }
      row.child(cell) |> ignore
    }
    window.draw(row.into_any(), 1600.0, 100.0, 3.0)
    let last = bounds_of(window, tag(7))
    let w = if rounded { layout.width().ceil() } else { layout.width() }
    assert_true(
      (last.right() - w * 8.0 * 3.0).abs() < 0.002,
      msg="\{last.right()} vs \{w * 24.0}",
    )
    assert_true(
      (last.height - (if rounded { 25.0F } else { 24.6F }) * 3.0).abs() < 0.001,
    )
  }
}

///|
test "保留布局树：连续几帧结构变化后，布局和新窗口一致" {
  let window = @ui.Window::new(fonts())
  for n in [0, 1, 2, 3, 4, 2, 0, 1] {
    assert_same_as_fresh(window, () => variant(n), 400.0)
  }
  // 结构不变只改窗口宽度
  assert_same_as_fresh(window, () => variant(1), 250.0)
  assert_same_as_fresh(window, () => variant(1), 400.0)
}

///|
/// 测量叶子：宽度取 `width`，记录测量函数被调用的次数。
struct Probe {
  key : String?
  width : Float
  calls : Ref[Int32]
}

///|
impl @ui.Element for Probe with fn request_layout(self, window) {
  window.request_measured_layout(
    @ui.Style::new(),
    (_, _, _, _) => {
      self.calls.val += 1
      (self.width, 10.0)
    },
    key?=self.key,
  )
}

///|
impl @ui.Element for Probe with fn prepaint(_self, _bounds, _window) {

}

///|
impl @ui.Element for Probe with fn paint(_self, bounds, window) {
  window.paint_quad(bounds, background=tag(9))
}

///|
test "保留布局树：测量键不变时沿用上一帧的测量结果，键变了或没有键时重新测量" {
  let window = @ui.Window::new(@ui.App::new())
  let calls = Ref(0)
  let frame = (key : String?, width : Float, background : UInt32) => {
    let before = calls.val
    window.draw(
      @ui.div()
      .size_full()
      .flex_row()
      .items_start()
      .bg(tag(background))
      .child(@ui.AnyElement::new(Probe::{ key, width, calls, }))
      .into_any(),
      400.0,
      300.0,
      1.0,
    )
    let probe = window
      .scene()
      .quads()
      .filter(q => q.background == Solid(tag(9)))
    (calls.val - before, probe[0].bounds.width)
  }
  let (measured, width) = frame(Some("a"), 40.0, 1)
  assert_true(measured > 0)
  assert_eq(width, 40.0)
  // 键相同、只改了父元素颜色：不重新测量
  assert_eq(frame(Some("a"), 40.0, 2), (0, 40.0))
  // 键变了：重新测量，用新尺寸
  let (measured, width) = frame(Some("b"), 70.0, 2)
  assert_true(measured > 0)
  assert_eq(width, 70.0)
  // 没有键：每帧都重新测量
  assert_true(frame(None, 70.0, 2).0 > 0)
  assert_true(frame(None, 70.0, 2).0 > 0)
}

///|
test "保留布局树：有编号的子树移位后，重新测量使用本帧对应的回调" {
  let window = @ui.Window::new(@ui.App::new())
  let row = (id : String, width : Float) => {
    @ui.div()
    .id(id)
    .flex_row()
    .child(@ui.AnyElement::new(Probe::{ key: None, width, calls: Ref(0), }))
  }
  let draw = (first : @ui.Div, second : @ui.Div) => {
    window.draw(
      @ui.div().flex_col().child(first).child(second).into_any(),
      300.0,
      100.0,
      1.0,
    )
    window.scene().quads().map(q => q.bounds.width)
  }
  assert_eq(draw(row("a", 10.0), row("b", 20.0)), [10.0, 20.0])
  assert_eq(draw(row("b", 30.0), row("a", 40.0)), [30.0, 40.0])
}

///|
test "保留布局树：文字连续重绘后改变颜色、透明度、对齐、裁剪、变换和缩放" {
  let window = @ui.Window::new(fonts())
  let root = (mode : Int32) => {
    let node = @ui.div().w(180.0).h(24.0).child("Hello 世界")
    if mode != 7 {
      node.underline() |> ignore
    }
    match mode {
      1 => node.text_color(tag(3))
      2 => node.opacity(0.4)
      3 => node.text_right()
      4 => node.overflow_hidden().rounded(6.0)
      5 => node.translate(12.0, 3.0)
      8 => node.w(35.0)
      _ => node
    }
  }
  for mode in 1..<9 {
    for _ in 0..<3 {
      assert_same_as_fresh(window, () => root(0), 300.0)
    }
    assert_true(!window.scene().sprites().is_empty())
    let scale : Float = if mode == 6 { 2.0 } else { 1.0 }
    let fresh = @ui.Window::new(window.app())
    window.draw(root(mode).into_any(), 300.0, 300.0, scale)
    fresh.draw(root(mode).into_any(), 300.0, 300.0, scale)
    assert_same_sprites(window, fresh)
    assert_eq(window.scene().quads(), fresh.scene().quads())
    assert_eq(window.scene().batches(), fresh.scene().batches())
  }
}

///|
test "固有尺寸的文字和通用测量路径在变宽、溢出、切换对齐时布局相同" {
  let window = @ui.Window::new(fonts())
  let reference = @ui.Window::new(window.app())
  for content in ["短标签", "word  ", "多行\nsecond", "", "אבג"] {
    for width in [138.5F, 13.0F, 120.0F] {
      for align in 0..<4 {
        let frame = (child : @ui.AnyElement) => {
          let cell = block(1).flex_row().p(2.5).w(width).h(27.5).child(child)
          let cell = match align {
            0 => cell.items_start().justify_start()
            1 => cell.items_center().justify_center()
            2 => cell.items_end().justify_end()
            _ => cell.items_stretch()
          }
          @ui.div()
          .flex_col()
          .items_start()
          .child(cell)
          .child(block(2).size(12.0))
          .into_any()
        }
        window.draw(frame(@ui.text(content).into_any()), 300.0, 120.0, 2.0)
        reference.draw(
          frame(@ui.styled_text(content).into_any()),
          300.0,
          120.0,
          2.0,
        )
        assert_eq(window.scene().quads(), reference.scene().quads())
        assert_same_sprites(window, reference)
      }
    }
  }
}

///|
test "纵向收缩时单行取最高子项的外部高度，改成折行或自动高度后重新测量" {
  let window = @ui.Window::new(fonts())
  for mode in [0, 1, 2, 0] {
    let row = block(1).flex_row().w(80.0).h(90.0)
    let a = block(2).w(60.0).h(16.0)
    let b = block(3).w(60.0).my(2.0)
    if mode == 1 {
      row.flex_wrap() |> ignore
    }
    if mode == 2 {
      b.flex_col().child(block(4).h(30.0)) |> ignore
    } else {
      b.h(24.0) |> ignore
    }
    let root = @ui.div().flex_col().size_full().child(row.child(a).child(b))
    window.draw(root.into_any(), 80.0, 10.0, 1.0)
    let expected : Float = match mode {
      1 => 44.0
      2 => 34.0
      _ => 28.0
    }
    assert_eq(bounds_of(window, tag(1)).height, expected)
  }
}

///|
test "标签改字后刷新字形，改宽、折行和截断后的相邻元素位置与新窗口一致" {
  let window = @ui.Window::new(fonts())
  for
    (label, mode) in [
      ("甲乙", 0),
      ("甲乙", 0),
      ("甲乙", 0),
      ("丙丁", 0),
      ("丙丁甲乙", 0),
      ("丙丁甲乙", 1),
      ("甲乙丙丁", 1),
      ("hi word end", 1),
      ("word hi end", 1),
      ("word hi end", 2),
      ("a long label", 2),
      ("甲乙", 0),
      ("丙丁", 0),
    ] {
    assert_same_as_fresh(
      window,
      () => {
        let cell = block(1)
        let cell = match mode {
          0 => cell.flex_row().items_center()
          1 => cell.w(36.0)
          _ => cell.w(36.0).text_ellipsis()
        }
        @ui.div()
        .flex_col()
        .items_start()
        .child(cell.child(label))
        .child(block(2).size(12.0))
      },
      240.0,
    )
  }
}

///|
test "横向伸缩的标签：改宽、溢出和切换约束时与常规测量一致" {
  let window = @ui.Window::new(fonts())
  let reference = @ui.Window::new(window.app())
  for width in [350.5F, 63.0F, 220.0F, 350.5F] {
    for mode in [0, 1, 2, 3, 4, 0] {
      let frame = (plain : Bool) => {
        let row = block(1).flex_row().w(width).h(48.0).gap(2.5)
        for i, label in ["左侧", "world", "短"] {
          let cell = block(i.reinterpret_as_uint() + 2U).flex_row()
          if mode != 4 {
            cell.flex_1().h(26.0) |> ignore
          }
          let cell = match i {
            0 => cell.items_start().justify_start()
            1 => cell.items_center().justify_center()
            _ => cell.items_end().justify_end()
          }
          let cell = match mode {
            1 => cell.min_h(30.0)
            2 => cell.p(3.0)
            3 => cell.overflow_hidden().text_ellipsis()
            _ => cell
          }
          row.child(
            cell.child(
              if plain {
                @ui.text(label).into_any()
              } else {
                @ui.styled_text(label).into_any()
              },
            ),
          )
          |> ignore
        }
        row.into_any()
      }
      window.draw(frame(true), 400.0, 90.0, 1.25)
      reference.draw(frame(false), 400.0, 90.0, 1.25)
      assert_eq(window.scene().quads(), reference.scene().quads())
      assert_same_sprites(window, reference)
    }
  }
}

///|
test "保留文字排版后跨过折行阈值，行高和下方元素跟随更新" {
  let window = @ui.Window::new(fonts())
  for
    content in [
      "布局 layout engine", "尾部空白   ", "אבג abc", "一行\n第二行",
    ] {
    for width in [260.0F, 238.0F, 48.0F, 39.0F, 275.0F] {
      assert_same_as_fresh(
        window,
        () => {
          @ui.div()
          .flex_col()
          .items_start()
          .child(block(1).w(width).child(content))
          .child(block(2).size(12.0))
        },
        300.0,
      )
    }
  }
}

///|
test "保留布局树：换到别的汉字地区时重新测量，同一地区沿用" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let calls = Ref(0)
  let frame = () => {
    window.draw(
      @ui.div()
      .child(
        @ui.AnyElement::new(Probe::{ key: Some("probe"), width: 40.0, calls, }),
      )
      .into_any(),
      400.0,
      300.0,
      1.0,
    )
  }
  frame()
  let first = calls.val
  assert_true(first > 0)
  // 英文换法文：汉字字形不变，测量结果照用
  app.set_locale(@i18n.Locale::of("fr"))
  frame()
  assert_eq(calls.val, first)
  app.set_locale(@i18n.Locale::of("ja"))
  frame()
  assert_true(calls.val > first)
}
