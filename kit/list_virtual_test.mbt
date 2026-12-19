// 虚拟列表（`v_virtual_list`）的测试：项的位置、滚动范围、滚到某一项、按内容
// 定高；用计数的测量叶子看滚动时哪些节点重新测量了。

///|
/// 测量叶子：每次测量给 `counts` 里自己的键记一次，尺寸 10 x `height`。
priv struct VlCounted {
  key : String
  counts : Map[String, Int32]
  height : Float
}

///|
fn vl_counted(
  key : String,
  counts : Map[String, Int32],
  height~ : Float = 10.0,
) -> @ui.AnyElement {
  @ui.AnyElement::new(VlCounted::{ key, counts, height, })
}

///|
impl @ui.Element for VlCounted with fn request_layout(self, window) {
  window.request_measured_layout(
    @ui.Style::new(),
    (_, _, _, _) => {
      self.counts[self.key] = self.counts.get(self.key).unwrap_or(0) + 1
      (10.0, self.height)
    },
    key=self.key,
  )
}

///|
impl @ui.Element for VlCounted with fn prepaint(_self, _bounds, _window) {

}

///|
impl @ui.Element for VlCounted with fn paint(_self, _bounds, _window) {

}

///|
fn vl_copy(counts : Map[String, Int32]) -> Map[String, Int32] {
  let copy = Map([])
  for key, n in counts {
    copy[key] = n
  }
  copy
}

///|
/// `before` 之后又测量过的键，排好序（`String` 的顺序：先比长度）。
fn vl_measured(
  before : Map[String, Int32],
  counts : Map[String, Int32],
) -> Array[String] {
  let keys = []
  for key, n in counts {
    if before.get(key) != Some(n) {
      keys.push(key)
    }
  }
  keys.sort()
  keys
}

///|
/// 第 `i` 项的背景色。
fn vl_color(i : Int32) -> @scene.Rgba {
  @scene.rgb(0x200000U + i.reinterpret_as_uint())
}

///|
/// 背景是第 `i` 项颜色的矩形；没画出来时为 `None`。
fn vl_bounds(window : @ui.Window, i : Int32) -> @scene.Bounds? {
  for quad in window.scene().quads() {
    if quad.background == Solid(vl_color(i)) {
      return Some(quad.bounds)
    }
  }
  None
}

///|
/// 第 `i` 项的矩形，没画出来时中止。
fn vl_rect(window : @ui.Window, i : Int32) -> @scene.Bounds {
  guard vl_bounds(window, i) is Some(bounds) else {
    abort("第 \{i} 项没有画出来")
  }
  bounds
}

///|
fn vl_top(window : @ui.Window, i : Int32) -> Float {
  vl_rect(window, i).y
}

///|
/// 在 300x200 的窗口里挂上 `root` 画的界面，画好第一帧。
fn vl_show(t : @testing.Tester, root : () -> @ui.Div) -> Unit {
  t.mount_element(() => root().into_any())
}

///|
/// 在 (`x`, `y`) 滚一下滚轮，`delta_y` 为负时内容往上走（看到下面的项）。
fn vl_wheel(t : @testing.Tester, x : Float, y : Float, delta_y : Float) -> Unit {
  t.scroll_at({ x, y, }, dy=-delta_y)
}

///|
/// 一项：撑满自己的块，背景是这一项的颜色，里面是一个计数的测量叶子。
fn vl_item(index : Int32, counts : Map[String, Int32]) -> @ui.AnyElement {
  @ui.div()
  .h_full()
  .bg(vl_color(index))
  .child(vl_counted("item-\{index}", counts))
  .into_any()
}

///|
/// 标题（20 高）、1000 项的列表（每项 20 高，可视 90 高）和页脚，都带计数的
/// 测量叶子。
fn vl_page(
  handle : @kit.VirtualListHandle,
  counts : Map[String, Int32],
) -> @ui.Div {
  @ui.div()
  .flex()
  .flex_col()
  .child(@ui.div().h(20.0).child(vl_counted("header", counts)))
  .child(
    @kit.v_virtual_list(@ui.div().h(90.0), handle, Array::make(1000, 20.0), (
      start,
      end,
    ) => Array::makei(end - start, i => vl_item(start + i, counts))),
  )
  .child(vl_counted("footer", counts))
}

///|
test "v_virtual_list：只构建看得见的项再往后多一项，项排在各自的位置" {
  kit_run(t => {
    let counts = Map([])
    let handle = @kit.VirtualListHandle::new()
    vl_show(t, () => vl_page(handle, counts))
    let window = t.window()
    // 可视 [0, 90)：第 0~4 项，再多一项
    assert_eq(handle.built_range(), (0, 6))
    assert_eq(vl_top(window, 0), 20.0)
    assert_eq(vl_top(window, 4), 100.0)
    // 内容 20000 高，可视 90
    assert_eq(handle.max_offset(), 19910.0)
    assert_eq(handle.viewport_height(), 90.0)
  })
}

///|
test "v_virtual_list：滚动不到一项时哪里都不测量，项跟着偏移走" {
  kit_run(t => {
    let counts = Map([])
    let handle = @kit.VirtualListHandle::new()
    vl_show(t, () => vl_page(handle, counts))
    t.redraw()
    let window = t.window()
    assert_eq(vl_measured(Map([]), counts), [
      "footer", "header", "item-0", "item-1", "item-2", "item-3", "item-4", "item-5",
    ])
    let before = vl_copy(counts)
    // 往下滚 5：可视范围 [5, 95) 还是第 0~4 项
    vl_wheel(t, 50.0, 50.0, -5.0)
    assert_eq(handle.offset(), 5.0)
    t.redraw()
    assert_eq(vl_measured(before, counts), [])
    assert_eq(handle.built_range(), (0, 6))
    assert_eq(vl_top(window, 0), 15.0)
    assert_eq(vl_top(window, 1), 35.0)
    assert_eq(vl_top(window, 4), 95.0)
  })
}

///|
test "v_virtual_list：滚动正好一项时只测量新露出来的那一项" {
  kit_run(t => {
    let counts = Map([])
    let handle = @kit.VirtualListHandle::new()
    vl_show(t, () => vl_page(handle, counts))
    t.redraw()
    let window = t.window()
    let before = vl_copy(counts)
    // 往下滚 20：可视范围 [20, 110)，第 1~5 项，再多一项
    vl_wheel(t, 50.0, 50.0, -20.0)
    t.redraw()
    assert_eq(vl_measured(before, counts), ["item-6"])
    assert_eq(handle.built_range(), (1, 7))
    assert_eq(vl_top(window, 1), 20.0)
    assert_eq(vl_top(window, 5), 100.0)
    assert_true(vl_bounds(window, 0) is None)
  })
}

///|
test "v_virtual_list：各项高度不同、带间距时按累计的位置排，滚动偏移从内容顶边算" {
  kit_run(t => {
    let sizes : Array[Float] = [10.0, 30.0, 5.0, 50.0, 20.0, 40.0, 15.0, 25.0]
    let handle = @kit.VirtualListHandle::new()
    vl_show(t, () => {
      @ui.div()
      .pt(30.0)
      .child(
        @kit.v_virtual_list(
          @ui.div().h(100.0).border(1.0).p(4.0).gap_y(2.0),
          handle,
          sizes,
          (start, end) => {
            Array::makei(end - start, i => {
              let index = start + i
              @ui.div().h(sizes[index]).bg(vl_color(index)).into_any()
            })
          },
        ),
      )
    })
    let window = t.window()
    // 内容顶边 30 + 1 + 4 = 35；第 i 项在前面各项的高度加间距之后
    let expected : Array[Float] = [35.0, 47.0, 79.0, 86.0]
    for i, top in expected {
      assert_eq(vl_top(window, i), top)
      let bounds = vl_rect(window, i)
      assert_eq(bounds.x, 5.0)
      assert_eq(bounds.width, 290.0)
      assert_eq(bounds.height, sizes[i])
    }
    // 内容 195 + 7 个间距 = 209，可视 100 - 10
    assert_eq(handle.max_offset(), 119.0)
    // 滚到第 3 项的顶边：它贴着内容顶边，上面的第 2 项还在上内边距里
    handle.scroll_to(51.0)
    t.redraw()
    assert_eq(handle.built_range(), (2, 7))
    assert_eq(vl_top(window, 3), 35.0)
    assert_eq(vl_top(window, 2), 28.0)
  })
}

///|
test "v_virtual_list：scroll_to_item 按内容区（去掉内边距）放：Top 滚进来贴着最近的一边，Center 居中" {
  kit_run(t => {
    let handle = @kit.VirtualListHandle::new()
    let calls : Array[(Int32, Int32)] = []
    vl_show(t, () => {
      @ui.div().child(
        @kit.v_virtual_list(
          @ui.div().h(100.0).py(10.0),
          handle,
          Array::make(100, 20.0),
          (start, end) => {
            calls.push((start, end))
            Array::makei(end - start, i => {
              @ui.div().h_full().bg(vl_color(start + i)).into_any()
            })
          },
        ),
      )
    })
    let window = t.window()
    // 第 40 项在下面：底边贴着内容区的底边（列表底边上面 10）
    handle.scroll_to_item(40, Top)
    t.redraw()
    assert_eq(handle.offset(), 740.0)
    assert_eq(vl_top(window, 40), 70.0)
    // 已经看得见：不动
    handle.scroll_to_item(38, Top)
    t.redraw()
    assert_eq(handle.offset(), 740.0)
    // 第 10 项在上面：顶边贴着内容区的顶边
    handle.scroll_to_item(10, Top)
    t.redraw()
    assert_eq(handle.offset(), 200.0)
    assert_eq(vl_top(window, 10), 10.0)
    // 居中：第 50 项的中线在列表的中线上
    handle.scroll_to_item(50, Center)
    t.redraw()
    assert_eq(handle.offset(), 970.0)
    assert_eq(vl_top(window, 50), 40.0)
    // 最后一项居中会滚过头：收回到最大偏移，同一帧里就构建最后几项
    handle.scroll_to_item(99, Center)
    t.redraw()
    assert_eq(handle.offset(), 1920.0)
    assert_eq(calls[calls.length() - 1], (95, 100))
    assert_eq(vl_top(window, 99), 70.0)
    // 滚到最后一项
    handle.scroll_to(0.0)
    t.redraw()
    handle.scroll_to_bottom()
    t.redraw()
    assert_eq(handle.offset(), 1920.0)
  })
}

///|
test "v_virtual_list：Infer 按全部项定高，被 max_h 限住" {
  kit_run(t => {
    let handle = @kit.VirtualListHandle::new()
    let count = Ref(2)
    vl_show(t, () => {
      @ui.div()
      .flex()
      .flex_col()
      .child(
        @kit.v_virtual_list(
          @ui.div().max_h(100.0).p(4.0).bg(vl_color(5000)),
          handle,
          Array::make(count.val, 20.0),
          (start, end) => {
            Array::makei(end - start, i => {
              @ui.div().h_full().bg(vl_color(start + i)).into_any()
            })
          },
          sizing=Infer,
        ),
      )
    })
    t.redraw()
    let window = t.window()
    let panel = vl_rect(window, 5000)
    assert_eq(panel.height, 48.0)
    assert_eq(panel.width, 300.0)
    assert_eq(handle.max_offset(), 0.0)
    count.val = 50
    t.redraw()
    let panel = vl_rect(window, 5000)
    assert_eq(panel.height, 100.0)
    assert_eq(handle.max_offset(), 908.0)
  })
}

///|
test "v_virtual_list：没有项时不调用 render" {
  kit_run(t => {
    let handle = @kit.VirtualListHandle::new()
    let calls = Ref(0)
    vl_show(t, () => {
      @ui.div().child(
        @kit.v_virtual_list(@ui.div().h(100.0), handle, [], (_, _) => {
          calls.val += 1
          []
        }),
      )
    })
    assert_eq(calls.val, 0)
    assert_eq(handle.built_range(), (0, 0))
    assert_eq(handle.max_offset(), 0.0)
  })
}

///|
/// 一个分区 `count` 行的列表委托，每行 30 高，里面是计数的测量叶子。
priv struct VlRows {
  count : Int32
  counts : Map[String, Int32]
}

///|
impl @kit.ListDelegate for VlRows with fn items_count(self, _, _) {
  self.count
}

///|
impl @kit.ListDelegate for VlRows with fn render_item(self, ix, _, _) {
  Some(
    @kit.ListRow::new(
      @kit.ListItem::new("row")
      .refine(d => d.h(30.0))
      .child(vl_counted("row-\{ix.row}", self.counts)),
    ),
  )
}

///|
impl @kit.ListDelegate for VlRows with fn set_selected_index(_, _, _, _) {
  ()
}

///|
/// 上面一个计数的测量叶子，下面是 150 高的列表。
priv struct VlListHost {
  list : @ui.Entity[@kit.ListState[VlRows]]
  counts : Map[String, Int32]
}

///|
impl @ui.Render for VlListHost with fn render(self, _, _) {
  @ui.div()
  .flex()
  .flex_col()
  .size_full()
  .child(vl_counted("outer", self.counts))
  .child(@ui.div().h(150.0).child(@kit.List::new(self.list)))
  .into_any()
}

///|
test "List：滚动不到一行时哪里都不测量（样本行、外面的元素也不），滚动一行只测量新露出来的那一行" {
  kit_run(motion=true, fonts=Empty, t => {
    let counts = Map([])
    let app = t.app()
    let list = app.new_entity(cx => {
      @kit.ListState::new({ count: 100, counts, }, t.window(), cx)
    })
    // 第一帧还不知道内容宽度，样本项按 max-content 量；第二帧按内容宽度再量一次
    t.mount(_ => VlListHost::{ list, counts, }) |> ignore
    t.redraw()
    let handle = t.read(list).scroll_handle()
    // 分区头、尾是空的（0 高）：可视 [0, 150) 是第 0~4 行，再多画两项
    assert_eq(handle.built_range(), (1, 8))
    let before = vl_copy(counts)
    vl_wheel(t, 100.0, 100.0, -10.0)
    assert_eq(handle.offset(), 10.0)
    assert_eq(handle.built_range(), (1, 8))
    assert_eq(vl_measured(before, counts), [])
    let before = vl_copy(counts)
    vl_wheel(t, 100.0, 100.0, -30.0)
    assert_eq(handle.offset(), 40.0)
    assert_eq(handle.built_range(), (2, 9))
    assert_eq(vl_measured(before, counts), ["row-7"])
  })
}
