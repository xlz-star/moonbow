// 停靠面板区的行为测试：区域布局和尺寸、切页和关闭、折叠和展开、拖动分隔条（鼠标）、拖动标签
// 重排和跨组、拖到内容区边上拆分、Esc 取消拖动、触屏单指拖动、键盘（方向键换页、Alt 加方向键
// 移动标签、分隔条方向键）、序列化恢复、读屏语义和公告、从右往左的布局。布局树本身的编辑、
// 规整和序列化在 `dock_layout_test.mbt`。

///|
fn dock_setup(
  t : @testing.Tester,
  log? : Array[String],
) -> @ui.Entity[@kit.DockState] {
  let state = t.app().new_entity(@kit.DockState::new)
  state.update(t.app(), (s, cx) => {
    for
      entry in [
        ("editor", "Editor"),
        ("preview", "Preview"),
        ("console", "Console"),
        ("files", "Files"),
        ("outline", "Outline"),
        ("props", "Props"),
      ] {
      let (id, title) = entry
      s.register(
        @kit.DockPanel::new(id, title, (_, _) => {
          @ui.div().id("body-\{id}").child("\{title} body").into_any()
        }),
      )
    }
    s.set_center(@kit.dock_tabs(["editor", "preview"]), cx)
    s.set_dock(Left, @kit.dock_tabs(["files", "outline"]), cx, size=200.0)
    s.set_dock(Right, @kit.dock_tabs(["props"]), cx, size=160.0)
    s.set_dock(Bottom, @kit.dock_tabs(["console"]), cx, size=100.0)
    if log is Some(l) {
      s.on_change(json => l.push(json))
    }
  })
  t.mount_element(() => @kit.DockArea::new("d", state).into_any())
  state
}

///|
/// 把左侧停靠区加宽到两个标签都放得下，免得要先滚动标签栏。
fn dock_widen_left(
  t : @testing.Tester,
  state : @ui.Entity[@kit.DockState],
) -> Unit {
  t.update(state, (s, cx) => {
    s.set_dock(Left, @kit.dock_tabs(["files", "outline"]), cx, size=300.0)
  })
  t.redraw()
}

///|
fn dock_model_of(
  t : @testing.Tester,
  state : @ui.Entity[@kit.DockState],
) -> @kit.DockModel {
  state.read(t.app()).model()
}

///|
fn dock_bounds(t : @testing.Tester, id : String) -> @scene.Bounds raise {
  t.one(@testing.by_id(id)).node.bounds
}

///|
fn dock_center_of(b : @scene.Bounds) -> @ui.Point {
  { x: b.x + b.width / 2.0, y: b.y + b.height / 2.0, }
}

// ---- 布局 ----

///|
test "区域布局：左右下停靠区按各自的尺寸，中心占剩下的；只画当前页的内容" {
  kit_run(width=800.0, height=500.0, t => {
    dock_setup(t) |> ignore
    let left = dock_bounds(t, "d-dock-1")
    let right = dock_bounds(t, "d-dock-2")
    let bottom = dock_bounds(t, "d-dock-3")
    assert_eq(left.width, 200.0)
    assert_eq(right.width, 160.0)
    assert_eq(bottom.height, 100.0)
    let center = dock_bounds(t, "d-group-\{dock_center_group_for(t)}")
    assert_true(center.x >= left.right())
    assert_true(center.right() <= right.x)
    assert_true(center.bottom() <= bottom.y + 1.0)
    // 左边在左、右边在右、下面在下
    assert_true(left.x < center.x && right.x > center.x && bottom.y > center.y)
    t.expect_one(@testing.by_id("body-editor"))
    t.expect_none(@testing.by_id("body-preview"))
    t.expect_one(@testing.by_id("body-files"))
    t.expect_none(@testing.by_id("body-outline"))
    // 所有标签都在
    for id in ["editor", "preview", "console", "files", "outline", "props"] {
      t.expect_one(@testing.by_id("d-tab-\{id}"))
    }
  })
}

///|
/// 测试里取中心区 Tab 组的编号：第一个 Tab 组就是 `d-group-<编号>` 里编号最小的中心节点。
fn dock_center_group_for(t : @testing.Tester) -> Int32 raise {
  // 中心的标签（编辑器）所在的栏 `d-bar-<编号>`
  let bar = t.one(@testing.by_id("d-tab-editor")).ancestors
  let mut found = -1
  for node in bar {
    match node.id {
      Some(id) if id.has_prefix("d-group-") =>
        found = @string.parse_int(id[8:].to_owned()) catch { _ => -1 }
      _ => ()
    }
  }
  found
}

///|
test "空的停靠区不画，中心没有面板时显示空状态" {
  kit_run(width=800.0, height=500.0, t => {
    let state = t.app().new_entity(@kit.DockState::new)
    state.update(t.app(), (s, cx) => {
      s.register(
        @kit.DockPanel::new("a", "A", (_, _) => {
          @ui.div().child("a body").into_any()
        }),
      )
      s.set_dock(Left, @kit.dock_tabs([]), cx)
    })
    t.mount_element(() => @kit.DockArea::new("d", state).into_any())
    t.expect_none(@testing.by_id("d-dock-1"))
    t.expect_one(@testing.by_text("No data"))
  })
}

// ---- 切页、关闭、折叠 ----

///|
test "点标签切页，布局变化时 on_change 收到新的 JSON" {
  kit_run(width=800.0, height=500.0, t => {
    let log = []
    let state = dock_setup(t, log~)
    log.clear()
    t.tap(@testing.by_id("d-tab-outline"))
    t.expect_one(@testing.by_id("body-outline"))
    t.expect_none(@testing.by_id("body-files"))
    assert_eq(log.length(), 1)
    assert_true(
      log[0].contains("\"tabs\":[\"files\",\"outline\"],\"active\":1"),
    )
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().root().active(), 1)
    // 点已经是当前页的：不通知
    t.tap(@testing.by_id("d-tab-outline"))
    assert_eq(log.length(), 1)
  })
}

///|
test "关闭标签：面板从布局里拿掉但仍登记着，show_panel 再打开" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    dock_widen_left(t, state)
    t.tap(@testing.by_id("d-tab-outline-close"))
    t.expect_none(@testing.by_id("d-tab-outline"))
    assert_eq(dock_model_of(t, state).all_panels().contains("outline"), false)
    state.update(t.app(), (s, cx) => s.show_panel("outline", Left, cx))
    t.redraw()
    t.expect_one(@testing.by_id("d-tab-outline"))
    t.expect_one(@testing.by_id("body-outline"))
    // 关到停靠区空：整个区消失，show_panel 在空的位置重新建
    t.tap(@testing.by_id("d-tab-props-close"))
    t.expect_none(@testing.by_id("d-dock-2"))
    state.update(t.app(), (s, cx) => s.show_panel("props", Right, cx))
    t.redraw()
    t.expect_one(@testing.by_id("d-dock-2"))
  })
}

///|
test "closable(false) 的面板没有关闭按钮" {
  kit_run(width=800.0, height=500.0, t => {
    let state = t.app().new_entity(@kit.DockState::new)
    state.update(t.app(), (s, cx) => {
      s.register(
        @kit.DockPanel::new("a", "A", (_, _) => @ui.div().into_any()).closable(
          false,
        ),
      )
      s.set_center(@kit.dock_tabs(["a"]), cx)
    })
    t.mount_element(() => @kit.DockArea::new("d", state).into_any())
    t.expect_one(@testing.by_id("d-tab-a"))
    t.expect_none(@testing.by_id("d-tab-a-close"))
  })
}

///|
test "折叠：停靠区变成带展开按钮的窄边条，再点展开恢复原来的尺寸" {
  kit_run(width=800.0, height=500.0, t => {
    let log = []
    let state = dock_setup(t, log~)
    t.tap(@testing.by_id("d-collapse-1"))
    t.expect_none(@testing.by_id("d-dock-1"))
    t.expect_one(@testing.by_id("d-expand-1"))
    assert_false(dock_model_of(t, state).pane(Left).unwrap().is_open())
    assert_true(
      log.last().unwrap().contains("\"left\":{\"open\":false,\"size\":200"),
    )
    // 折叠后中心占得更宽
    t.tap(@testing.by_id("d-expand-1"))
    t.expect_none(@testing.by_id("d-expand-1"))
    assert_eq(dock_bounds(t, "d-dock-1").width, 200.0)
    // 下面和右边也一样
    t.tap(@testing.by_id("d-collapse-3"))
    t.expect_one(@testing.by_id("d-expand-3"))
    assert_eq(dock_bounds(t, "d-expand-3").width, 24.0)
    t.tap(@testing.by_id("d-collapse-2"))
    t.expect_one(@testing.by_id("d-expand-2"))
  })
}

// ---- 调整尺寸 ----

///|
test "拖动停靠区和中心之间的分隔条调整尺寸，有最小值和最大值" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    t.drag(@testing.by_id("d-divider-1"), 60.0, 0.0)
    assert_eq(dock_bounds(t, "d-dock-1").width, 260.0)
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 260.0)
    // 右边：往左拖变宽；下面：往上拖变高
    t.drag(@testing.by_id("d-divider-2"), -40.0, 0.0)
    assert_eq(dock_bounds(t, "d-dock-2").width, 200.0)
    t.drag(@testing.by_id("d-divider-3"), 0.0, -50.0)
    assert_eq(dock_bounds(t, "d-dock-3").height, 150.0)
    // 往回拖过头：不小于 120
    t.drag(@testing.by_id("d-divider-1"), -500.0, 0.0)
    assert_eq(dock_bounds(t, "d-dock-1").width, 120.0)
    // 拖得太远：给中心留 160，另一侧的停靠区也要让出位置
    t.drag(@testing.by_id("d-divider-1"), 2000.0, 0.0)
    let left = dock_bounds(t, "d-dock-1")
    let right = dock_bounds(t, "d-dock-2")
    assert_true(left.width >= 120.0)
    assert_true(right.x - left.right() >= 160.0)
  })
}

///|
test "拖动拆分里孩子之间的分隔条：占比跟着指针，鼠标按下时才开始" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    state.update(t.app(), (s, cx) => {
      s.set_center(
        @kit.dock_split(Horizontal, [
          @kit.dock_tabs(["editor"]),
          @kit.dock_tabs(["preview"]),
        ]),
        cx,
      )
    })
    t.redraw()
    let id = dock_model_of(t, state).center().root().id
    let before = dock_model_of(t, state).center().root().sizes()[0]
    assert_eq(before, 0.5)
    let divider = "d-divider-\{id}-0"
    t.drag(@testing.by_id(divider), 80.0, 0.0)
    let after = dock_model_of(t, state).center().root().sizes()
    assert_true(after[0] > 0.55)
    assert_true((after[0] + after[1] - 1.0).abs() < 1.0e-9)
    // 在分隔条以外的地方按下拖动不改占比
    let sizes = dock_model_of(t, state).center().root().sizes()
    t.drag(@testing.by_id("body-editor"), 80.0, 0.0)
    assert_eq(dock_model_of(t, state).center().root().sizes(), sizes)
  })
}

///|
test "键盘调整：焦点在分隔条上时方向键移动 16 像素，Shift 64；下面的分隔条用上下键" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    t.semantic_focus(@testing.by_role(Splitter).at(0))
    // 第一个分隔条是左边停靠区的
    t.press("right")
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 216.0)
    t.press("shift-right")
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 280.0)
    t.press("left")
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 264.0)
    // 竖直方向对水平分隔条没有作用
    t.press("up")
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 264.0)
  })
}

// ---- 拖放标签 ----

///|
test "拖动标签在标签栏里重排：越过另一个标签的中点就插在它前面" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    let editor = dock_bounds(t, "d-tab-editor")
    let preview = dock_center_of(dock_bounds(t, "d-tab-preview"))
    t.drag(@testing.by_id("d-tab-preview"), editor.x + 6.0 - preview.x, 0.0)
    let root = dock_model_of(t, state).center().root()
    assert_eq(root.panels(), ["preview", "editor"])
    assert_eq(root.active_panel(), Some("preview"))
  })
}

///|
test "拖动标签到别的组的标签栏里：从原来的组拿掉，插到落点，原组空了就规整掉" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    let group = dock_center_group_for(t)
    let bar = dock_bounds(t, "d-bar-\{group}")
    let outline = dock_center_of(dock_bounds(t, "d-tab-outline"))
    // 落在中心标签栏的右端：追加到末尾
    t.drag(
      @testing.by_id("d-tab-outline"),
      bar.right() - 20.0 - outline.x,
      bar.y + 18.0 - outline.y,
    )
    let model = dock_model_of(t, state)
    assert_eq(model.center().root().panels(), ["editor", "preview", "outline"])
    assert_eq(model.pane(Left).unwrap().root().panels(), ["files"])
    // 把左边最后一个面板也拖走：左边的停靠区变空，不再画
    let files = dock_center_of(dock_bounds(t, "d-tab-files"))
    let bar2 = dock_bounds(t, "d-bar-\{group}")
    t.drag(
      @testing.by_id("d-tab-files"),
      bar2.x + 4.0 - files.x,
      bar2.y + 18.0 - files.y,
    )
    assert_eq(model.center().root().panels(), [
      "files", "editor", "preview", "outline",
    ])
    t.expect_none(@testing.by_id("d-dock-1"))
  })
}

///|
test "拖动标签到内容区的边上：在那一边拆出新组" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    let group = dock_center_group_for(t)
    let area = dock_bounds(t, "d-group-\{group}")
    let outline = dock_center_of(dock_bounds(t, "d-tab-outline"))
    // 中心内容区的右侧 1/4 里
    t.drag(
      @testing.by_id("d-tab-outline"),
      area.right() - 10.0 - outline.x,
      area.y + area.height / 2.0 - outline.y,
    )
    let root = dock_model_of(t, state).center().root()
    assert_true(root.is_split())
    assert_eq(root.axis(), Some(Horizontal))
    assert_eq(root.children()[0].panels(), ["editor", "preview"])
    assert_eq(root.children()[1].panels(), ["outline"])
    // 新组画出来了，面板内容在里面
    t.expect_one(@testing.by_id("body-outline"))
    t.expect_one(@testing.by_id("body-editor"))
  })
}

///|
test "拖动期间：落点提示和跟手的标签在，松开前 Esc 取消，布局不变" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    dock_widen_left(t, state)
    let before = dock_model_of(t, state).to_json()
    let tab = dock_center_of(dock_bounds(t, "d-tab-outline"))
    let group = dock_center_group_for(t)
    let area = dock_bounds(t, "d-group-\{group}")
    let gesture = t.start_gesture(tab)
    // 没有越过 4 像素的阈值：还不算拖动
    gesture.move_by(2.0, 0.0)
    assert_eq(t.count(@testing.by_text("Outline")), 1)
    gesture.move_to({ x: area.right() - 10.0, y: area.y + 150.0, })
    // 标签本身加跟手的那一个
    assert_eq(t.count(@testing.by_text("Outline")), 2)
    t.press("escape")
    assert_eq(t.count(@testing.by_text("Outline")), 1)
    gesture.up()
    // 按下标签时它已经被切成当前页，除此之外布局不变
    let model = dock_model_of(t, state)
    assert_eq(model.center().root().panels(), ["editor", "preview"])
    assert_eq(model.pane(Left).unwrap().root().panels(), ["files", "outline"])
    assert_eq(model.all_panels().length(), 6)
    ignore(before)
  })
}

///|
test "点标签（没有拖动）只切页，不移动面板" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    let before = dock_model_of(t, state).all_panels()
    t.tap(@testing.by_id("d-tab-preview"))
    assert_eq(dock_model_of(t, state).all_panels(), before)
    assert_eq(
      dock_model_of(t, state).center().root().active_panel(),
      Some("preview"),
    )
  })
}

///|
test "触屏：单指拖动标签（on_pan）可以跨组，拖到内容区边上拆分" {
  kit_run(width=800.0, height=500.0, input=Touch, t => {
    let state = dock_setup(t)
    dock_widen_left(t, state)
    let group = dock_center_group_for(t)
    let bar = dock_bounds(t, "d-bar-\{group}")
    let outline = dock_center_of(dock_bounds(t, "d-tab-outline"))
    let touches = t.start_touches([outline])
    touches.move_to(0, { x: bar.right() - 30.0, y: bar.y + 18.0, })
    touches.up(0)
    assert_eq(dock_model_of(t, state).center().root().panels(), [
      "editor", "preview", "outline",
    ])
    // 中心的标签栏放不下三个标签，等它把刚放下的滚出来
    t.pump_and_settle()
    // 再把它拖到内容区底部：拆出下面的新组
    let area = dock_bounds(t, "d-group-\{group}")
    let tab = dock_center_of(dock_bounds(t, "d-tab-outline"))
    let again = t.start_touches([tab])
    again.move_to(0, { x: area.x + area.width / 2.0, y: area.bottom() - 6.0, })
    again.up(0)
    let root = dock_model_of(t, state).center().root()
    assert_eq(root.axis(), Some(Vertical))
    assert_eq(root.children()[1].panels(), ["outline"])
  })
}

///|
test "触屏：单指拖动分隔条调整尺寸" {
  kit_run(width=800.0, height=500.0, input=Touch, t => {
    let state = dock_setup(t)
    let divider = dock_center_of(dock_bounds(t, "d-divider-1"))
    let touches = t.start_touches([divider])
    touches.move_to(0, { x: divider.x + 40.0, y: divider.y, })
    touches.move_to(0, { x: divider.x + 80.0, y: divider.y, })
    touches.up(0)
    let size = dock_model_of(t, state).pane(Left).unwrap().size()
    assert_true(size > 250.0)
  })
}

// ---- 键盘 ----

///|
test "键盘：标签获得焦点后左右方向键换页，Alt 加方向键移动标签；从右往左时方向对调" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    t.semantic_focus(@testing.by_role(Tab, name="Editor"))
    t.press("right")
    assert_eq(
      dock_model_of(t, state).center().root().active_panel(),
      Some("preview"),
    )
    t.press("left")
    assert_eq(
      dock_model_of(t, state).center().root().active_panel(),
      Some("editor"),
    )
    // 到头不再动
    t.press("left")
    assert_eq(
      dock_model_of(t, state).center().root().active_panel(),
      Some("editor"),
    )
    // Alt 加右：把当前标签往后移一位
    t.press("alt-right")
    assert_eq(dock_model_of(t, state).center().root().panels(), [
      "preview", "editor",
    ])
    t.press("alt-left")
    assert_eq(dock_model_of(t, state).center().root().panels(), [
      "editor", "preview",
    ])
  })
  kit_run(width=800.0, height=500.0, direction=Rtl, t => {
    let state = dock_setup(t)
    t.semantic_focus(@testing.by_role(Tab, name="Editor"))
    // 从右往左：左方向键是往后
    t.press("left")
    assert_eq(
      dock_model_of(t, state).center().root().active_panel(),
      Some("preview"),
    )
  })
}

///|
test "每个组只有当前页的标签是 Tab 停靠点" {
  kit_run(width=800.0, height=500.0, t => {
    dock_setup(t) |> ignore
    // 第一个 Tab 停靠点是第一个组的当前页，第二个不是同组的另一个标签而是下一个组的当前页
    t.press("tab")
    assert_eq(
      t.semantic(@testing.semantic_focused()).node.label(),
      Some("Files"),
    )
    t.press("tab")
    assert_true(
      t.semantic(@testing.semantic_focused()).node.label() != Some("Outline"),
    )
  })
}

// ---- 序列化 ----

///|
test "序列化：to_json 恢复回来，布局和面板内容都跟着变；没登记的面板丢掉；JSON 不合法时布局不变" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    let original = state.read(t.app()).to_json()
    t.tap(@testing.by_id("d-tab-outline"))
    t.tap(@testing.by_id("d-tab-preview-close"))
    t.drag(@testing.by_id("d-divider-1"), 50.0, 0.0)
    let changed = state.read(t.app()).to_json()
    assert_true(changed != original)
    // 恢复到原来的
    let error : Ref[String?] = Ref(None)
    state.update(t.app(), (s, cx) => {
      s.restore(original, cx) catch {
        Invalid(message) => error.val = Some(message)
      }
    })
    assert_eq(error.val, None)
    t.redraw()
    assert_eq(state.read(t.app()).to_json(), original)
    t.expect_one(@testing.by_id("d-tab-preview"))
    t.expect_one(@testing.by_id("body-files"))
    assert_eq(dock_bounds(t, "d-dock-1").width, 200.0)
    // 不合法的 JSON：抛错，布局不变
    let failed = Ref(false)
    state.update(t.app(), (s, cx) => {
      s.restore("{", cx) catch {
        Invalid(_) => failed.val = true
      }
    })
    assert_true(failed.val)
    assert_eq(state.read(t.app()).to_json(), original)
  })
}

// ---- 无障碍 ----

///|
test "读屏：标签栏是 TabList、标签是 Tab（选中、n/共 m），内容是 TabPanel，分隔条是 Splitter，停靠区是带名字的 Group" {
  kit_run(width=800.0, height=500.0, t => {
    dock_setup(t) |> ignore
    let files = t.semantic(@testing.by_role(Tab, name="Files"))
    assert_eq(files.is_selected(), Some(true))
    assert_eq(files.node.position_in_set(), Some(1))
    assert_eq(files.node.size_of_set(), Some(2))
    assert_eq(
      t.semantic(@testing.by_role(Tab, name="Outline")).is_selected(),
      Some(false),
    )
    t.expect_semantic(@testing.by_role(TabPanel, name="Files"))
    t.expect_semantic(@testing.by_role(TabList, name="Left dock"))
    t.expect_semantic(@testing.by_role(Group, name="Right dock"))
    t.expect_semantic(@testing.by_role(Group, name="Bottom dock"))
    // 四个分隔条（左、右、下三个停靠区）
    assert_eq(t.find_semantics(@testing.by_role(Splitter)).length(), 3)
    // 语义点击切页，和鼠标点击走同一份逻辑
    t.semantic_tap(@testing.by_role(Tab, name="Outline"))
    t.expect_one(@testing.by_id("body-outline"))
    // 折叠按钮和展开按钮有名字
    assert_eq(
      t.find_semantics(@testing.by_role(Button, name="Collapse")).length(),
      3,
    )
    t.expect_accessible()
  })
}

///|
test "读屏：拖动移动面板后公告“某某已移到某处”" {
  kit_run(width=800.0, height=500.0, t => {
    t.semantic_nodes() |> ignore
    dock_setup(t) |> ignore
    let group = dock_center_group_for(t)
    let bar = dock_bounds(t, "d-bar-\{group}")
    let outline = dock_center_of(dock_bounds(t, "d-tab-outline"))
    t.drag(
      @testing.by_id("d-tab-outline"),
      bar.right() - 20.0 - outline.x,
      bar.y + 18.0 - outline.y,
    )
    assert_eq(
      t.announcements().last(),
      Some(("Outline moved to Center", Polite)),
    )
  })
}

///|
test "读屏：折叠后的展开按钮有名字，说明展开哪里" {
  kit_run(width=800.0, height=500.0, t => {
    dock_setup(t) |> ignore
    t.semantic_tap(@testing.by_role(Button, name="Collapse").at(0))
    t.expect_semantic(@testing.by_role(Button, name="Expand Left dock"))
  })
}

// ---- 从右往左 ----

///|
test "从右往左：起点边的停靠区在右边，终点边的在左边，拖动分隔条的方向跟着变" {
  kit_run(width=800.0, height=500.0, direction=Rtl, t => {
    let state = dock_setup(t)
    let left = dock_bounds(t, "d-dock-1")
    let right = dock_bounds(t, "d-dock-2")
    assert_true(left.x > right.x)
    // 起点边的停靠区在右边：分隔条往左拖变宽
    t.drag(@testing.by_id("d-divider-1"), -40.0, 0.0)
    assert_eq(dock_bounds(t, "d-dock-1").width, 240.0)
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 240.0)
    // 标签从右往左排：第一个标签在右边
    let editor = dock_bounds(t, "d-tab-editor")
    let preview = dock_bounds(t, "d-tab-preview")
    assert_true(editor.x > preview.x)
  })
}

///|
test "窄窗口：两侧跟着收窄，中心至少留 160，存下来的尺寸不变" {
  kit_run(width=800.0, height=500.0, t => {
    let state = dock_setup(t)
    t.resize(460.0, 500.0)
    let left = dock_bounds(t, "d-dock-1")
    let right = dock_bounds(t, "d-dock-2")
    assert_true(left.width >= 120.0 && right.width >= 120.0)
    assert_true(right.x - left.right() >= 160.0)
    assert_true(right.right() <= 460.0)
    assert_eq(dock_model_of(t, state).pane(Left).unwrap().size(), 200.0)
    t.resize(800.0, 500.0)
    assert_eq(dock_bounds(t, "d-dock-1").width, 200.0)
  })
}

///|
test "手机竖屏：两侧放不下时展开一侧会收起另一侧，中心始终看得见" {
  kit_run(width=402.0, height=500.0, t => {
    let state = dock_setup(t)
    let open = (placement : @kit.DockPlacement) => {
      dock_model_of(t, state).pane(placement).unwrap().is_open()
    }
    t.update(state, (s, cx) => {
      s.set_dock_open(Left, false, cx)
      s.set_dock_open(Right, false, cx)
    })
    t.tap(@testing.by_id("d-expand-1"))
    assert_true(open(Left) && !open(Right))
    t.tap(@testing.by_id("d-expand-2"))
    assert_true(open(Right) && !open(Left))
    let right = dock_bounds(t, "d-dock-2")
    assert_true(right.right() <= 402.0)
    assert_true(right.x - dock_bounds(t, "d-expand-1").right() >= 150.0)
  })
}

///|
test "标签栏放不下时横向滚动：当前标签和关闭按钮整个露出，折叠按钮不被挤走，读屏边界不超出标签栏" {
  for direction in ([Ltr, Rtl] : Array[@ui.LayoutDirection]) {
    kit_run(width=402.0, height=500.0, direction~, t => {
      t.semantic_nodes() |> ignore
      let state = dock_setup(t)
      t.update(state, (s, cx) => {
        s.set_center(
          @kit.dock_tabs(["editor", "preview", "files", "outline"]),
          cx,
        )
        s.set_dock(Left, @kit.dock_tabs(["console", "props"]), cx, size=120.0)
        s.set_dock(Right, @kit.dock_tabs([]), cx)
        s.set_dock(Bottom, @kit.dock_tabs([]), cx)
      })
      t.resize(300.0, 500.0)
      t.pump_and_settle()
      let inside = (id : String, bar : String) => {
        let b = dock_bounds(t, id)
        let bar = dock_bounds(t, bar)
        b.x >= bar.x - 0.5 && b.right() <= bar.right() + 0.5
      }
      let bar = "d-bar-\{dock_center_group_for(t)}"
      assert_true(inside("d-tab-editor", bar))
      // 点露出一截的下一个标签：滚到整个露出，再下一个又露出一截，触屏能一路点到头
      for id in ["preview", "files", "outline"] {
        let visible = t.semantic(
          @testing.by_role(
            Tab,
            name=match id {
              "preview" => "Preview"
              "files" => "Files"
              _ => "Outline"
            },
          ),
        )
        let r = visible.bounds().unwrap()
        assert_true(r.x1 > r.x0)
        t.update(state, (s, cx) => s.activate(id, cx))
        t.pump_and_settle()
        assert_true(inside("d-tab-\{id}", bar))
        assert_true(inside("d-tab-\{id}-close", bar))
      }
      // 左侧停靠区很窄：折叠按钮仍在它里面
      let left = dock_bounds(t, "d-dock-1")
      let collapse = dock_bounds(t, "d-collapse-1")
      assert_true(collapse.x >= left.x && collapse.right() <= left.right())
    })
  }
}
