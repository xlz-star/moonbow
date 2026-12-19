// 列表内部的白盒测试：行缓存的上下移动（移植自 gpui-kit 的 `list/cache.rs` 测试）、
// 量行高的样本行、固定行区域高度（移植自 `list/list.rs` 的测试）。

///|
/// 构造测试用的缓存：各分区的行数，拍平方式同 `prepare_if_needed`。
fn RowsCache::from_sections(sections : Array[Int32]) -> RowsCache {
  let cache = RowsCache::new()
  cache.prepare_if_needed(sections.length(), Default::default(), i => {
    sections[i]
  })
  cache
}

///|
fn wb_path(section : Int32, row : Int32) -> IndexPath {
  { section, row, column: 0, }
}

///|
test "行缓存：第一行的位置跳过分区头" {
  let cache = RowsCache::from_sections([2])
  assert_eq(cache.first_entry_position(), Some(1))
  assert_eq(cache.len(), 4)
  assert_eq(cache.items_count, 2)
}

///|
test "行缓存：上一行、下一行跨分区移动，第一行再往上回到最后一行，最后一行再往下回到第一行" {
  // 分区 0：2 行；分区 1：4 行；分区 2：3 行
  let cache = RowsCache::from_sections([2, 4, 3])
  assert_eq(cache.next(Some(wb_path(0, 0))), wb_path(0, 1))
  assert_eq(cache.next(Some(wb_path(0, 1))), wb_path(1, 0))
  assert_eq(cache.next(Some(wb_path(1, 0))), wb_path(1, 1))
  assert_eq(cache.next(Some(wb_path(1, 3))), wb_path(2, 0))
  assert_eq(cache.next(Some(wb_path(2, 0))), wb_path(2, 1))
  assert_eq(cache.next(Some(wb_path(2, 1))), wb_path(2, 2))
  assert_eq(cache.next(Some(wb_path(2, 2))), wb_path(0, 0))
  assert_eq(cache.prev(Some(wb_path(0, 0))), wb_path(2, 2))
  assert_eq(cache.prev(Some(wb_path(0, 1))), wb_path(0, 0))
  assert_eq(cache.prev(Some(wb_path(1, 0))), wb_path(0, 1))
  assert_eq(cache.prev(Some(wb_path(1, 1))), wb_path(1, 0))
  assert_eq(cache.prev(Some(wb_path(1, 3))), wb_path(1, 2))
  assert_eq(cache.prev(Some(wb_path(2, 0))), wb_path(1, 3))
  // 没有选中项：下移是第一行，上移是最后一行
  assert_eq(cache.next(None), wb_path(0, 0))
  assert_eq(cache.prev(None), wb_path(2, 2))
  // 选中的位置不在列表里（搜索把它筛掉了）：下移取第一行，上移取最后一行
  assert_eq(cache.next(Some(wb_path(9, 9))), wb_path(0, 0))
  assert_eq(cache.prev(Some(wb_path(9, 9))), wb_path(2, 2))
}

///|
test "行缓存：空分区整个跳过，上下移动不会落在空分区上" {
  // 2、0、3、0、1 行
  let cache = RowsCache::from_sections([2, 0, 3, 0, 1])
  assert_eq(cache.next(Some(wb_path(0, 0))), wb_path(0, 1))
  assert_eq(cache.next(Some(wb_path(0, 1))), wb_path(2, 0))
  assert_eq(cache.next(Some(wb_path(2, 0))), wb_path(2, 1))
  assert_eq(cache.next(Some(wb_path(2, 2))), wb_path(4, 0))
  assert_eq(cache.next(Some(wb_path(4, 0))), wb_path(0, 0))
  assert_eq(cache.prev(Some(wb_path(0, 0))), wb_path(4, 0))
  assert_eq(cache.prev(Some(wb_path(2, 0))), wb_path(0, 1))
  assert_eq(cache.prev(Some(wb_path(4, 0))), wb_path(2, 2))
  assert_eq(cache.prev(Some(wb_path(2, 1))), wb_path(2, 0))
  assert_eq(cache.prev(Some(wb_path(2, 2))), wb_path(2, 1))
  assert_eq(cache.items_count, 6)
  // 没有行的分区没有头、尾：2 + 3 + 1 行，每个分区多 2 项
  assert_eq(cache.len(), 12)
}

///|
test "行缓存：分区数、行数或量到的高度没变时不重新拍平，变了才重新拍平并换掉各项高度" {
  let cache = RowsCache::new()
  let counts = [2, 1]
  let measured : MeasuredEntrySize = {
    item: 30.0,
    section_header: 20.0,
    section_footer: 0.0,
  }
  cache.prepare_if_needed(2, measured, i => counts[i])
  let sizes = cache.entries_sizes
  assert_eq(sizes, [20.0, 30.0, 30.0, 0.0, 20.0, 30.0, 0.0])
  // 没变：还是同一个数组，虚拟列表沿用按它算好的位置
  cache.prepare_if_needed(2, measured, i => counts[i])
  assert_true(physical_equal(sizes, cache.entries_sizes))
  counts[1] = 2
  cache.prepare_if_needed(2, measured, i => counts[i])
  assert_eq(cache.entries_sizes.length(), 8)
  assert_eq(cache.items_count, 4)
  cache.prepare_if_needed(2, { ..measured, item: 40.0, }, i => counts[i])
  assert_eq(cache.entries_sizes[1], 40.0)
}

///|
priv struct WbDelegate {
  mut counts : Array[Int32]
}

///|
impl ListDelegate for WbDelegate with fn sections_count(self, _) {
  self.counts.length()
}

///|
impl ListDelegate for WbDelegate with fn items_count(self, section, _) {
  self.counts[section]
}

///|
impl ListDelegate for WbDelegate with fn render_item(self, ix, _, _) {
  if ix.row < self.counts[ix.section] {
    Some(
      ListRow::new(
        ListItem::new("row").refine(d => {
          d.h(if ix.row == 0 { 36.0 } else { 48.0 })
        }),
      ),
    )
  } else {
    None
  }
}

///|
impl ListDelegate for WbDelegate with fn set_selected_index(_, _, _, _) {
  ()
}

///|
priv struct WbListHost {
  list : @ui.Entity[ListState[WbDelegate]]
  hold : Ref[Bool]
  /// 列表外面包着的元素的高度，每帧由里面的画布记下
  height : Ref[Float]
}

///|
impl @ui.Render for WbListHost with fn render(self, _window, _cx) {
  let height = self.height
  @ui.div()
  .w(240.0)
  .child(
    @ui.div()
    .child(List::new(self.list).max_h(200.0).hold_items_height(self.hold.val))
    .child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size_full()
      .flex()
      .child(@ui.canvas((bounds, _) => height.val = bounds.height).flex_1()),
    ),
  )
  .into_any()
}

///|
/// 挂上列表和外面的宿主视图，画好第一帧。
fn wb_mount(
  t : @testing.Tester,
  counts : Array[Int32],
) -> (@ui.Entity[ListState[WbDelegate]], WbListHost) {
  let list = t
    .app()
    .new_entity(cx => ListState::new({ counts, }, t.window(), cx))
  let host = WbListHost::{ list, hold: Ref(false), height: Ref(0.0), }
  t.mount(_ => host) |> ignore
  (list, host)
}

///|
test "列表：量行高的样本行是 item_to_measure_index 那一行；那一行不存在时取第一个有行的分区的第一行" {
  kit_run(width=300.0, height=600.0, t => {
    let (list, _) = wb_mount(t, [0, 2])
    // 第一行的高度：各行都按样本行量到的高度算
    let row_height = () => {
      let cache = t.read(list).rows_cache
      guard cache.position_of(wb_path(1, 0)) is Some(position) else {
        abort("没有第一行")
      }
      cache.entries_sizes[position]
    }
    let steps : Array[(IndexPath, Float)] = [
      (IndexPath::default(), 36.0),
      (wb_path(1, 1), 48.0),
      (wb_path(1, 99), 36.0),
      (wb_path(99, 0), 36.0),
    ]
    for step in steps {
      let (requested, expected) = step
      t.update(list, (state, cx) => {
        state.set_item_to_measure_index(requested, cx)
      })
      assert_eq(row_height(), expected)
      assert_eq(t.read(list).item_to_measure_index(), requested)
    }
    t.update(list, (state, cx) => {
      state.set_item_to_measure_index(wb_path(1, 1), cx)
    })
    // 筛选把请求的行去掉，再去掉所有行，再恢复：请求的下标一直保留着
    let filters : Array[(Array[Int32], Float?)] = [
      ([0, 2], Some(48.0)),
      ([0, 1], Some(36.0)),
      ([0, 0], None),
      ([0, 2], Some(48.0)),
    ]
    for filter in filters {
      let (counts, expected) = filter
      t.update(list, (state, cx) => {
        state.delegate().counts = counts
        cx.notify()
      })
      match expected {
        Some(height) => assert_eq(row_height(), height)
        None => {
          assert_eq(t.read(list).rows_cache.items_count, 0)
          assert_true(t.read(list).rows_cache.entries_sizes.is_empty())
        }
      }
      assert_eq(t.read(list).item_to_measure_index(), wb_path(1, 1))
    }
  })
}

///|
test "列表：hold_items_height 记下第一次画出的行区域高度，行变少后保持这个高度，reset 之后松开" {
  for hold in [false, true] {
    kit_run(width=300.0, height=600.0, t => {
      let (list, host) = wb_mount(t, [40])
      // 很长的列表停在 max_h
      assert_eq(host.height.val, 200.0)
      host.hold.val = hold
      t.update(list, (state, cx) => {
        state.delegate().counts = [1]
        cx.notify()
      })
      assert_eq(host.height.val, if hold { 200.0 } else { 36.0 })
      if hold {
        t.update(list, (state, cx) => {
          state.reset_held_items_height()
          cx.notify()
        })
        assert_eq(host.height.val, 36.0)
      }
    })
  }
}
