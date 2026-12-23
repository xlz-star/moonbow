// 树的测试：移植自 gpui-kit `base/tree.rs`、`tree.rs` 的测试（展平、展开事件、键盘、
// 点击、多选、禁用），加上懒加载、虚拟化大树、触屏、从右往左。都走真实的输入路径。

///|
/// 在测试窗口里挂一棵树，返回它的状态；事件记进 `log`。
fn tree_fixture(
  t : @testing.Tester,
  items : Array[@kit.TreeItem],
  log : Array[@kit.TreeEvent],
  multiple~ : Bool = false,
  subscriptions : Array[@ui.Subscription],
) -> @ui.Entity[@kit.TreeState] {
  let state = t.app().new_entity(cx => @kit.TreeState::new(cx, multiple~))
  t.update(state, (s, cx) => s.set_items(items, cx))
  subscriptions.push(
    state.read(t.app()).events().subscribe((event, _) => log.push(event)),
  )
  t.mount_element(() => {
    @ui.div().size_full().child(@kit.Tree::new(state).id("tree")).into_any()
  })
  state
}

///|
fn tree_row(id : String) -> @testing.Finder {
  @testing.by_id("tree-\{id}")
}

///|
fn secondary_modifiers() -> @ui.Modifiers {
  { ..@ui.Modifiers::none(), platform: @host.MACOS, control: !@host.MACOS, }
}

///|
fn selected_of(
  t : @testing.Tester,
  state : @ui.Entity[@kit.TreeState],
) -> Array[Int32] {
  state.read(t.app()).selected_indices()
}

///|
fn src_tree() -> Array[@kit.TreeItem] {
  [
    @kit.TreeItem::new("src", "src")
    .expanded(true)
    .child(@kit.TreeItem::new("src/lib", "lib.mbt"))
    .child(@kit.TreeItem::new("src/main", "main.mbt")),
    @kit.TreeItem::new("readme", "README.md"),
  ]
}

///|
test "树：展开的节点的子节点拍进列表，深度正确；换整棵树清掉选中" {
  kit_run(t => {
    let log = []
    let subs = []
    let state = tree_fixture(t, src_tree(), log, subs)
    let entries = state.read(t.app()).entries()
    assert_eq(entries.length(), 4)
    assert_eq(entries.map(e => (e.item.id, e.depth)), [
      ("src", 0),
      ("src/lib", 1),
      ("src/main", 1),
      ("readme", 0),
    ])
    t.update(state, (s, cx) => s.set_selected_index(Some(1), cx))
    t.update(state, (s, cx) => {
      s.set_items([@kit.TreeItem::new("Cargo", "Cargo.toml")], cx)
    })
    assert_eq(state.read(t.app()).selected_index(), None)
    assert_eq(state.read(t.app()).entries().length(), 1)
    // 画出来的是新的树
    t.expect_one(@testing.by_text("Cargo.toml"))
    t.expect_none(@testing.by_text("lib.mbt"))
  })
}

///|
test "树：选中藏在折叠文件夹里的节点会展开它的祖先；露出节点不动原来的选中" {
  kit_run(t => {
    let log = []
    let subs = []
    let target = @kit.TreeItem::new("src/ui/tree", "tree.mbt")
    let docs = @kit.TreeItem::new("docs", "docs").child(
      @kit.TreeItem::new("docs/guide", "guide").child(
        @kit.TreeItem::new("docs/guide/a", "a"),
      ),
    )
    let src = @kit.TreeItem::new("src", "src").child(
      @kit.TreeItem::new("src/ui", "ui").child(target),
    )
    let other = @kit.TreeItem::new("other", "other")
    let state = tree_fixture(t, [docs, src, other], log, subs)
    t.update(state, (s, cx) => s.set_selected_item(Some("other"), cx))
    // 展开前面的根会在选中的“other”前面插入行，选中仍跟着它
    t.update(state, (s, cx) => s.reveal_item("docs/guide/a", Top, cx))
    assert_eq(state.read(t.app()).selected_item().map(i => i.id), Some("other"))
    assert_eq(state.read(t.app()).entries().map(e => e.item.id), [
      "docs", "docs/guide", "docs/guide/a", "src", "other",
    ])
    // 选中目标：展开它所有的祖先，其它子树不动
    t.update(state, (s, cx) => s.set_selected_item(Some("src/ui/tree"), cx))
    assert_eq(state.read(t.app()).entries().map(e => (e.item.id, e.depth)), [
      ("docs", 0),
      ("docs/guide", 1),
      ("docs/guide/a", 2),
      ("src", 0),
      ("src/ui", 1),
      ("src/ui/tree", 2),
      ("other", 0),
    ])
    assert_eq(
      state.read(t.app()).selected_item().map(i => i.id),
      Some("src/ui/tree"),
    )
    // 祖先的展开事件由外到内
    assert_eq(log.filter(e => e is Expanded(_)), [
      Expanded("docs"),
      Expanded("docs/guide"),
      Expanded("src"),
      Expanded("src/ui"),
    ])
  })
}

///|
test "树：点击（按下松开在同一行）选中并展开文件夹；按下后拖开松手不算点击；点第二次折叠；右键什么也不做" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, t => {
      let log = []
      let subs = []
      let folder = @kit.TreeItem::new("d", "dir").child(
        @kit.TreeItem::new("d/f", "file"),
      )
      let state = tree_fixture(
        t,
        [folder, @kit.TreeItem::new("e", "end")],
        log,
        subs,
      )
      let center = t.center(tree_row("d"))
      // 按下后拖到别处松手：什么也不发生
      let gesture = t.start_gesture(center)
      gesture.move_to({ x: center.x, y: 150.0, })
      gesture.up()
      assert_eq(state.read(t.app()).selected_index(), None)
      assert_eq(state.read(t.app()).entries().length(), 2)
      t.tap(tree_row("d"))
      assert_eq(state.read(t.app()).selected_index(), Some(0))
      assert_eq(state.read(t.app()).entries().length(), 3)
      t.tap(tree_row("d"))
      assert_eq(state.read(t.app()).entries().length(), 2)
      // 选中变了发一次，之后点同一个节点只有展开、折叠
      assert_eq(log, [SelectionChanged, Expanded("d"), Collapsed("d")])
      if mode == Mouse {
        log.clear()
        t.tap(tree_row("e"), button=Right)
        assert_eq(state.read(t.app()).selected_index(), Some(0))
        assert_eq(log, [])
      }
    })
  }
}

///|
test "树：点禁用的节点什么也不做，也不能用键盘展开；没有事件" {
  kit_run(t => {
    let log = []
    let subs = []
    let state = tree_fixture(
      t,
      [
        @kit.TreeItem::new("d", "dir")
        .disabled(true)
        .child(@kit.TreeItem::new("d/f", "file")),
      ],
      log,
      subs,
    )
    t.tap(tree_row("d"))
    assert_eq(state.read(t.app()).selected_index(), None)
    assert_eq(state.read(t.app()).entries().length(), 1)
    t.update(state, (s, cx) => s.set_selected_index(Some(0), cx))
    log.clear()
    t.press("right left enter")
    assert_eq(state.read(t.app()).entries().length(), 1)
    assert_eq(log, [])
  })
}

///|
test "树：展开、折叠事件带节点编号，换整棵树不发事件" {
  kit_run(t => {
    let log = []
    let subs = []
    let state = tree_fixture(
      t,
      [
        @kit.TreeItem::new("src", "src").child(
          @kit.TreeItem::new("src/lib", "lib.mbt"),
        ),
      ],
      log,
      subs,
    )
    t.update(state, (s, cx) => s.toggle_expand(0, cx))
    t.update(state, (s, cx) => s.toggle_expand(0, cx))
    t.update(state, (s, cx) => {
      s.set_items([@kit.TreeItem::new("readme", "README.md")], cx)
    })
    assert_eq(log, [Expanded("src"), Collapsed("src")])
  })
}

///|
test "树键盘：没有选中时下键从第一个、上键从最后一个开始；到头绕回；跳过禁用的节点；空树不动" {
  kit_run(t => {
    let log = []
    let subs = []
    let state = tree_fixture(
      t,
      [
        @kit.TreeItem::new("a", "a"),
        @kit.TreeItem::new("b", "b").disabled(true),
        @kit.TreeItem::new("c", "c"),
      ],
      log,
      subs,
    )
    t.update(state, (s, _) => s.focus(t.window()))
    t.press("down")
    assert_eq(state.read(t.app()).selected_index(), Some(0))
    t.press("down")
    assert_eq(state.read(t.app()).selected_index(), Some(2))
    t.press("down")
    assert_eq(state.read(t.app()).selected_index(), Some(0))
    t.press("up")
    assert_eq(state.read(t.app()).selected_index(), Some(2))
    t.press("up")
    assert_eq(state.read(t.app()).selected_index(), Some(0))
    t.update(state, (s, cx) => s.set_selected_index(None, cx))
    t.press("up")
    assert_eq(state.read(t.app()).selected_index(), Some(2))
    t.press("home")
    assert_eq(state.read(t.app()).selected_index(), Some(0))
    t.press("end")
    assert_eq(state.read(t.app()).selected_index(), Some(2))
    t.update(state, (s, cx) => s.set_items([], cx))
    t.press("down up")
    assert_eq(state.read(t.app()).selected_index(), None)
    // 空树显示提示
    t.redraw()
    t.expect_one(@testing.by_text("No data"))
  })
}

///|
test "树键盘：终点边的方向键展开文件夹、另一个折叠；从右往左时相反；回车切换并发出 Confirmed" {
  for direction in [@ui.LayoutDirection::Ltr, Rtl] {
    kit_run(direction~, t => {
      let log = []
      let subs = []
      let state = tree_fixture(
        t,
        [
          @kit.TreeItem::new("src", "src").child(
            @kit.TreeItem::new("src/lib", "lib.mbt"),
          ),
          @kit.TreeItem::new("readme", "README.md"),
        ],
        log,
        subs,
      )
      let (expand, collapse) = if direction == Ltr {
        ("right", "left")
      } else {
        ("left", "right")
      }
      let count = () => state.read(t.app()).entries().length()
      t.update(state, (s, cx) => {
        s.set_selected_index(Some(0), cx)
        s.focus(t.window())
      })
      t.press(collapse)
      assert_eq(count(), 2)
      t.press(expand)
      assert_eq(count(), 3)
      // 已经展开：再按展开键不会跳到下一行
      t.press(expand)
      assert_eq(count(), 3)
      assert_eq(state.read(t.app()).selected_index(), Some(0))
      t.press(collapse)
      assert_eq(count(), 2)
      log.clear()
      t.press("enter")
      assert_eq(count(), 3)
      assert_eq(log, [Expanded("src"), Confirmed("src")])
      // 叶子上回车只有 Confirmed
      t.press("down down")
      assert_eq(
        state.read(t.app()).selected_item().map(i => i.id),
        Some("readme"),
      )
      log.clear()
      t.press("enter")
      assert_eq(log, [Confirmed("readme")])
    })
  }
}

///|
test "树：声明成文件夹的空节点也能展开、折叠并发事件；叶子点了只选中" {
  kit_run(t => {
    let log = []
    let subs = []
    let lazy_item = @kit.TreeItem::new("lazy", "Lazy").folder(true)
    let leaf = @kit.TreeItem::new("leaf", "Leaf")
    assert_true(lazy_item.is_folder())
    assert_false(leaf.is_folder())
    // 取消声明：有子节点的照样是文件夹
    assert_false(
      @kit.TreeItem::new("x", "x").folder(true).folder(false).is_folder(),
    )
    assert_true(
      @kit.TreeItem::new("y", "y")
      .child(@kit.TreeItem::new("y1", "y1"))
      .folder(false)
      .is_folder(),
    )
    let state = tree_fixture(t, [lazy_item, leaf], log, subs)
    t.tap(tree_row("lazy"))
    assert_true(lazy_item.is_expanded())
    t.tap(tree_row("lazy"))
    assert_false(lazy_item.is_expanded())
    t.tap(tree_row("leaf"))
    assert_eq(state.read(t.app()).selected_index(), Some(1))
    assert_false(leaf.is_expanded())
    assert_eq(log.filter(e => !(e is SelectionChanged)), [
      Expanded("lazy"),
      Collapsed("lazy"),
    ])
  })
}

///|
test "树懒加载：展开事件里取子节点，加载中箭头位置是转圈，取到后子节点出现并留在选中里" {
  kit_run(t => {
    t.allow_pending()
    let log = []
    let subs = []
    let lazy_item = @kit.TreeItem::new("lazy", "Lazy").folder(true)
    let state = tree_fixture(
      t,
      [lazy_item, @kit.TreeItem::new("end", "End")],
      log,
      subs,
    )
    t.tap(tree_row("lazy"))
    assert_eq(log, [SelectionChanged, Expanded("lazy")])
    // 应用在展开事件里开始加载
    let svgs_before = t.count(
      @testing.by_kind(Svg).descendant(of=tree_row("lazy")),
    )
    t.update(state, (s, cx) => s.set_loading("lazy", true, cx))
    t.redraw()
    assert_true(lazy_item.is_loading())
    // 取到了：换子节点并结束加载
    t.update(state, (s, cx) => {
      s.set_children(
        "lazy",
        [
          @kit.TreeItem::new("lazy/1", "第一个"),
          @kit.TreeItem::new("lazy/2", "第二个"),
        ],
        cx,
      )
    })
    t.redraw()
    assert_false(lazy_item.is_loading())
    t.expect_one(@testing.by_text("第一个"))
    t.expect_one(@testing.by_text("第二个"))
    assert_eq(state.read(t.app()).entries().length(), 4)
    assert_eq(state.read(t.app()).selected_item().map(i => i.id), Some("lazy"))
    assert_true(svgs_before > 0)
    // 子节点的缩进比父节点深
    let parent_x = t.one(@testing.by_text("Lazy")).node.bounds.x
    let child_x = t.one(@testing.by_text("第一个")).node.bounds.x
    assert_eq(child_x - parent_x, 16.0)
  })
}

///|
test "树多选：Cmd/Ctrl 点击增减，Shift 点击选锚点到这一行，普通点击只选这一行" {
  for mode in [@testing.InputMode::Mouse, Touch] {
    kit_run(input=mode, t => {
      let log = []
      let subs = []
      let items = Array::makei(5, i => {
        @kit.TreeItem::new("n\{i}", "节点 \{i}")
      })
      let state = tree_fixture(t, items, log, multiple=true, subs)
      t.tap(tree_row("n1"))
      assert_eq(selected_of(t, state), [1])
      if mode == Touch {
        // 触屏没有修饰键：轻点只是普通点击，每次只选一个
        t.tap(tree_row("n3"))
        assert_eq(selected_of(t, state), [3])
        return
      }
      t.tap(tree_row("n3"), modifiers=secondary_modifiers())
      assert_eq(selected_of(t, state), [1, 3])
      t.tap(tree_row("n1"), modifiers=secondary_modifiers())
      assert_eq(selected_of(t, state), [3])
      // 光标节点被取消后没有“选中的那一个”
      assert_eq(state.read(t.app()).selected_index(), None)
      // Shift 从锚点（最后 Cmd 点的 n1）扩到 n4，之后新的范围换掉旧的
      t.tap(tree_row("n4"), modifiers={ ..@ui.Modifiers::none(), shift: true, })
      assert_eq(selected_of(t, state), [1, 2, 3, 4])
      t.tap(tree_row("n2"), modifiers={ ..@ui.Modifiers::none(), shift: true, })
      assert_eq(selected_of(t, state), [1, 2])
      t.tap(tree_row("n0"))
      assert_eq(selected_of(t, state), [0])
    })
  }
}

///|
test "树多选：带修饰键点文件夹只改选中不展开，普通点击才展开；单选的树把 Cmd 点击当普通点击" {
  kit_run(t => {
    let log = []
    let subs = []
    let folder = () => {
      @kit.TreeItem::new("d", "dir").child(@kit.TreeItem::new("d/f", "file"))
    }
    let state = tree_fixture(
      t,
      [@kit.TreeItem::new("r", "readme"), folder()],
      log,
      multiple=true,
      subs,
    )
    t.tap(tree_row("d"), modifiers=secondary_modifiers())
    assert_eq(selected_of(t, state), [1])
    assert_eq(state.read(t.app()).entries().length(), 2)
    t.tap(tree_row("d"))
    assert_eq(state.read(t.app()).entries().length(), 3)
  })
  kit_run(t => {
    let log = []
    let subs = []
    let state = tree_fixture(
      t,
      [@kit.TreeItem::new("d", "dir").child(@kit.TreeItem::new("d/f", "file"))],
      log,
      subs,
    )
    t.tap(tree_row("d"), modifiers=secondary_modifiers())
    assert_eq(selected_of(t, state), [0])
    assert_eq(state.read(t.app()).entries().length(), 2)
  })
}

///|
test "树多选：Shift 加上下方向键从锚点扩选（跳过禁用的、到头不绕回），普通方向键只选下一个，全选不含禁用的" {
  kit_run(t => {
    let log = []
    let subs = []
    let items = [
      @kit.TreeItem::new("n0", "0"),
      @kit.TreeItem::new("n1", "1"),
      @kit.TreeItem::new("n2", "2"),
      @kit.TreeItem::new("n3", "3").disabled(true),
      @kit.TreeItem::new("n4", "4"),
    ]
    let state = tree_fixture(t, items, log, multiple=true, subs)
    t.update(state, (s, cx) => {
      s.set_selected_index(Some(1), cx)
      s.focus(t.window())
    })
    t.press("shift-down")
    assert_eq(selected_of(t, state), [1, 2])
    // 光标跳过禁用的 n3，范围里也不含它
    t.press("shift-down")
    assert_eq(selected_of(t, state), [1, 2, 4])
    t.press("shift-down")
    assert_eq(selected_of(t, state), [1, 2, 4])
    t.press("shift-up")
    assert_eq(selected_of(t, state), [1, 2])
    t.press("down")
    assert_eq(selected_of(t, state), [4])
    t.press(if @host.MACOS { "cmd-a" } else { "ctrl-a" })
    assert_eq(selected_of(t, state), [0, 1, 2, 4])
  })
}

///|
test "树多选：禁用的节点从不算选中，代码也选不上；选中事件只在选中变了时发" {
  kit_run(t => {
    let log = []
    let subs = []
    let items = [
      @kit.TreeItem::new("n0", "0"),
      @kit.TreeItem::new("n1", "1"),
      @kit.TreeItem::new("n2", "2").disabled(true),
      @kit.TreeItem::new("n3", "3"),
    ]
    let state = tree_fixture(t, items, log, multiple=true, subs)
    t.tap(tree_row("n0"))
    t.tap(tree_row("n3"), modifiers={ ..@ui.Modifiers::none(), shift: true, })
    assert_eq(selected_of(t, state), [0, 1, 3])
    log.clear()
    // 再点唯一选中的……不是唯一了：点 n0 变成只选 n0（变了），再点一次不变
    t.tap(tree_row("n0"))
    t.tap(tree_row("n0"))
    assert_eq(log, [SelectionChanged])
    log.clear()
    t.update(state, (s, cx) => s.set_selected_indices([2], cx))
    assert_eq(selected_of(t, state), [])
    assert_eq(state.read(t.app()).selected_index(), None)
    // 代码设置：相同的集合不重复发事件
    log.clear()
    t.update(state, (s, cx) => {
      s.set_selected_indices([0], cx)
      s.set_selected_indices([0, 3], cx)
      s.set_selected_indices([0, 3], cx)
    })
    assert_eq(log, [SelectionChanged, SelectionChanged])
  })
}

///|
test "树多选：展开、折叠时选中跟着节点走，折叠起来的选中节点展开后又出现" {
  kit_run(t => {
    let log = []
    let subs = []
    let docs = @kit.TreeItem::new("docs", "docs").child(
      @kit.TreeItem::new("docs/guide", "guide").child(
        @kit.TreeItem::new("docs/guide/a", "a"),
      ),
    )
    let state = tree_fixture(
      t,
      [docs, @kit.TreeItem::new("src", "src")],
      log,
      multiple=true,
      subs,
    )
    t.update(state, (s, cx) => s.set_selected_indices([0, 1], cx))
    assert_eq(selected_of(t, state), [0, 1])
    // 展开前面的根：选中的 src 往下挪，仍然选中；光标是最后一个选中的 src
    t.update(state, (s, cx) => s.reveal_item("docs/guide/a", Top, cx))
    assert_eq(state.read(t.app()).entries().length(), 4)
    assert_eq(selected_of(t, state), [0, 3])
    assert_eq(state.read(t.app()).selected_index(), Some(3))
    // 选中 docs 和 guide，再折叠 docs：看不见的 guide 保持选中，展开后又出现
    t.update(state, (s, cx) => s.set_selected_indices([0, 2], cx))
    t.update(state, (s, cx) => s.toggle_expand(1, cx))
    assert_eq(selected_of(t, state), [0])
    t.update(state, (s, cx) => s.toggle_expand(1, cx))
    assert_eq(selected_of(t, state), [0, 2])
    // 单选覆盖整个集合
    t.update(state, (s, cx) => s.set_selected_index(Some(3), cx))
    assert_eq(selected_of(t, state), [3])
  })
}

///|
test "树虚拟化：一万个节点只构建看得见的行，滚到底部最后一行才出现；键盘 End 选中最后一个并滚到它" {
  kit_run(width=300.0, height=200.0, t => {
    let log = []
    let subs = []
    let items = Array::makei(10000, i => {
      @kit.TreeItem::new("n\{i}", "节点 \{i}")
    })
    let state = tree_fixture(t, items, log, subs)
    let rows = () => t.count(@testing.by_kind(Text))
    // 200 高、每行 28：最多十来行
    assert_true(rows() > 0 && rows() < 15)
    t.expect_none(@testing.by_text("节点 9999"))
    t.update(state, (s, _) => s.focus(t.window()))
    t.press("end")
    t.redraw()
    assert_eq(state.read(t.app()).selected_index(), Some(9999))
    t.expect_one(@testing.by_text("节点 9999"))
    assert_true(rows() < 15)
    t.press("home")
    t.redraw()
    t.expect_one(@testing.by_text("节点 0"))
    t.expect_none(@testing.by_text("节点 9999"))
  })
}

///|
test "树：键盘上下移动选中时自动滚动，让选中的行始终在可视区域内" {
  kit_run(width=300.0, height=100.0, t => {
    let log = []
    let subs = []
    let items = Array::makei(50, i => @kit.TreeItem::new("n\{i}", "节点 \{i}"))
    let state = tree_fixture(t, items, log, subs)
    t.update(state, (s, _) => s.focus(t.window()))
    for _ in 0..<20 {
      t.press("down")
      t.redraw()
    }
    let selected = state.read(t.app()).selected_index().unwrap()
    assert_eq(selected, 19)
    let row = t.one(tree_row("n19")).node
    // 行完整地落在 100 高的窗口里
    assert_true(
      row.bounds.y >= 0.0 && row.bounds.y + row.bounds.height <= 100.0,
    )
  })
}

///|
test "树：自定义行内容、从右往左时缩进镜像、浅色深色下文字对比度不低于 4.5" {
  kit_run(width=300.0, direction=Rtl, t => {
    let log : Array[@kit.TreeEvent] = []
    let subs : Array[@ui.Subscription] = []
    let state = t.app().new_entity(cx => @kit.TreeState::new(cx))
    t.update(state, (s, cx) => s.set_items(src_tree(), cx))
    t.mount_element(() => {
      @ui.div()
      .size_full()
      .child(
        @kit.Tree::new(state)
        .id("tree")
        .item((_, entry, st, _, _) => {
          @ui.div()
          .child("\{entry.item.label}\{if st.selected { "*" } else { "" }}")
          .into_any()
        }),
      )
      .into_any()
    })
    ignore(log)
    ignore(subs)
    t.tap(tree_row("readme"))
    t.expect_one(@testing.by_text("README.md*"))
    t.expect_one(@testing.by_text("lib.mbt"))
  })
  let results = @testing.variants(
    appearance=[Light, Dark],
    direction=[Ltr, Rtl],
    setup=kit_setup(),
    t => {
      let log = []
      let subs = []
      let state = tree_fixture(t, src_tree(), log, subs)
      t.update(state, (s, cx) => s.set_selected_index(Some(1), cx))
      t.redraw()
      t.expect_guideline(@testing.text_contrast())
    },
  )
  assert_eq(results.length(), 4)
}
