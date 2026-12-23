// 停靠面板布局模型的确定性测试，移植自 gpui-component `dock/layout/{edit,normalize,tree}.rs`
// 和 `dock/state*.rs` 的单元测试：规整（丢空组、单孩子拆分换成孩子并保留编号、同方向并入并按
// 份额折算占比、当前页钳住）、编辑（插入、移除、拆分、跨组移动、no-op 不报变化）、序列化往返。
// 落点判定（`dock_drop_zone`）和尺寸调整是本实现自己的，也在这里。

///|
fn tabs(panels : Array[String]) -> @kit.DockSpec {
  @kit.dock_tabs(panels)
}

///|
/// 中心区放一棵树，返回模型。
fn dock_model(spec : @kit.DockSpec) -> @kit.DockModel {
  let model = @kit.DockModel::new()
  model.set_center(spec)
  model
}

///|
fn root_of(model : @kit.DockModel) -> @kit.PaneNode {
  model.center().root()
}

///|
fn close_all(a : Array[Double], b : Array[Double]) -> Bool {
  a.length() == b.length() &&
  (
    a.length() == 0 ||
    ({
      let mut ok = true
      for i in 0..<a.length() {
        if (a[i] - b[i]).abs() > 1.0e-9 {
          ok = false
        }
      }
      ok
    })
  )
}

// ---- 规整 ----

///|
test "规整：空的 Tab 组被丢掉，只剩一个孩子的拆分换成那个孩子" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs([]), tabs([])]),
  )
  let root = root_of(model)
  assert_false(root.is_split())
  assert_eq(root.panels(), ["a"])
}

///|
test "规整：根节点哪怕是空的也保留，是一个空 Tab 组" {
  let model = dock_model(tabs([]))
  assert_false(root_of(model).is_split())
  assert_eq(root_of(model).panels(), [])
  assert_eq(model.all_panels(), [])
  let nested = dock_model(@kit.dock_split(Vertical, [tabs([]), tabs([])]))
  assert_false(root_of(nested).is_split())
}

///|
test "规整：单孩子的拆分换成孩子后，孩子保留自己的编号" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])]),
  )
  let kept = root_of(model).children()[1].id
  model.remove_panel("a") |> ignore
  let root = root_of(model)
  assert_false(root.is_split())
  assert_eq(root.id, kept)
  assert_eq(root.panels(), ["b"])
}

///|
test "规整：同方向的嵌套并进父拆分，占比按父槽位的份额折算（移植自上游 same_axis_splice）" {
  let model = dock_model(
    @kit.dock_split(
      Horizontal,
      [
        @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])], sizes=[0.5, 0.5]),
        tabs(["c"]),
      ],
      sizes=[0.6, 0.4],
    ),
  )
  let root = root_of(model)
  assert_true(root.is_split())
  assert_eq(root.children().length(), 3)
  assert_true(close_all(root.sizes(), [0.3, 0.3, 0.4]))
  // 不同方向的嵌套保留
  let mixed = dock_model(
    @kit.dock_split(Horizontal, [
      @kit.dock_split(Vertical, [tabs(["a"]), tabs(["b"])]),
      tabs(["c"]),
    ]),
  )
  assert_eq(root_of(mixed).children().length(), 2)
  assert_true(root_of(mixed).children()[0].is_split())
}

///|
test "规整：当前页钳在范围里；占比不合法时均分，给了就按总和归一" {
  let model = dock_model(@kit.dock_tabs(["a", "b"], active=9))
  assert_eq(root_of(model).active(), 1)
  assert_eq(root_of(model).active_panel(), Some("b"))
  let negative = dock_model(@kit.dock_tabs(["a", "b"], active=-3))
  assert_eq(root_of(negative).active(), 0)
  let even = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])], sizes=[0.0, 3.0]),
  )
  assert_true(close_all(root_of(even).sizes(), [0.5, 0.5]))
  let scaled = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])], sizes=[1.0, 3.0]),
  )
  assert_true(close_all(root_of(scaled).sizes(), [0.25, 0.75]))
  let mismatched = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])], sizes=[1.0]),
  )
  assert_true(close_all(root_of(mismatched).sizes(), [0.5, 0.5]))
}

// ---- 编辑 ----

///|
test "插入面板：追加到组末尾并切过去，可以指定位置；背景插入不改当前页" {
  let model = dock_model(tabs(["a", "b"]))
  let group = root_of(model).id
  assert_true(model.insert_panel("c", group))
  assert_eq(root_of(model).panels(), ["a", "b", "c"])
  assert_eq(root_of(model).active_panel(), Some("c"))
  assert_true(model.insert_panel("x", group, index=0, activate=false))
  assert_eq(root_of(model).panels(), ["x", "a", "b", "c"])
  // 当前页还是 c，序号跟着往后挪
  assert_eq(root_of(model).active_panel(), Some("c"))
  assert_true(model.insert_panel("y", group, index=99))
  assert_eq(root_of(model).panels(), ["x", "a", "b", "c", "y"])
}

///|
test "插入面板：面板已经在布局里、目标组不存在都不改动" {
  let model = dock_model(tabs(["a", "b"]))
  let group = root_of(model).id
  assert_false(model.insert_panel("a", group))
  assert_false(model.insert_panel("z", 999))
  assert_eq(root_of(model).panels(), ["a", "b"])
  // 拆分节点不是 Tab 组，放不进去
  let split = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])]),
  )
  assert_false(split.insert_panel("c", root_of(split).id))
}

///|
test "移除面板：最后一个面板移走后组被规整掉并报告（移植自上游 removing_the_last_panel…）" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b", "c"])]),
  )
  assert_true(model.remove_panel("a"))
  // 拆分只剩一个孩子，换成它
  assert_false(root_of(model).is_split())
  assert_eq(root_of(model).panels(), ["b", "c"])
  assert_false(model.remove_panel("a"))
  // 移掉当前页：当前页往前挪一格；移掉前面的页：当前页跟着它的面板走
  let tabs3 = dock_model(@kit.dock_tabs(["a", "b", "c"], active=2))
  tabs3.remove_panel("a") |> ignore
  assert_eq(root_of(tabs3).active_panel(), Some("c"))
  tabs3.remove_panel("c") |> ignore
  assert_eq(root_of(tabs3).active_panel(), Some("b"))
}

///|
test "切页：activate 报告有没有变化" {
  let model = dock_model(tabs(["a", "b"]))
  assert_true(model.activate("b"))
  assert_false(model.activate("b"))
  assert_false(model.activate("nope"))
  assert_eq(root_of(model).active_panel(), Some("b"))
}

///|
test "拆分：拖到边上在那一边拆出新组，新组占一半，目标组保留编号（移植自上游 splitting_*）" {
  let model = dock_model(tabs(["a", "b"]))
  let group = root_of(model).id
  assert_true(model.move_panel("b", group, SplitAt(EdgeRight)))
  let root = root_of(model)
  assert_true(root.is_split())
  assert_eq(root.axis(), Some(Horizontal))
  assert_eq(root.children()[0].panels(), ["a"])
  assert_eq(root.children()[1].panels(), ["b"])
  assert_eq(root.children()[0].id, group)
  assert_true(close_all(root.sizes(), [0.5, 0.5]))
  // 往左：新组排在前面
  let left = dock_model(tabs(["a", "b"]))
  assert_true(left.move_panel("b", root_of(left).id, SplitAt(EdgeLeft)))
  assert_eq(root_of(left).children()[0].panels(), ["b"])
  // 上下：竖向拆分
  let top = dock_model(tabs(["a", "b"]))
  assert_true(top.move_panel("a", root_of(top).id, SplitAt(EdgeTop)))
  assert_eq(root_of(top).axis(), Some(Vertical))
  assert_eq(root_of(top).children()[0].panels(), ["a"])
  let bottom = dock_model(tabs(["a", "b"]))
  assert_true(bottom.move_panel("a", root_of(bottom).id, SplitAt(EdgeBottom)))
  assert_eq(root_of(bottom).children()[1].panels(), ["a"])
}

///|
test "拆分：父拆分同方向时新组作为兄弟插进来，把这个槽位的份额一分为二；方向不同时嵌套" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a", "x"]), tabs(["b"])], sizes=[
      0.6, 0.4,
    ]),
  )
  let first = root_of(model).children()[0].id
  assert_true(model.move_panel("x", first, SplitAt(EdgeRight)))
  let root = root_of(model)
  assert_eq(root.children().length(), 3)
  assert_true(close_all(root.sizes(), [0.3, 0.3, 0.4]))
  assert_eq(root.children()[1].panels(), ["x"])
  // 横向拆分里往上拆：嵌一个竖向拆分，原来的组换到里面但保留编号
  let nested = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a", "x"]), tabs(["b"])]),
  )
  let g = root_of(nested).children()[0].id
  assert_true(nested.move_panel("x", g, SplitAt(EdgeTop)))
  let inner = root_of(nested).children()[0]
  assert_eq(inner.axis(), Some(Vertical))
  assert_eq(inner.children()[0].panels(), ["x"])
  assert_eq(inner.children()[1].id, g)
}

///|
test "拆分：组里只有它自己时往自己所在组的边上拆没有意义，不改动（移植自上游 a_lone_panel_cannot_split…）" {
  let model = dock_model(tabs(["a"]))
  assert_false(model.move_panel("a", root_of(model).id, SplitAt(EdgeLeft)))
  assert_eq(root_of(model).panels(), ["a"])
  assert_false(root_of(model).is_split())
}

///|
test "移动：在组内重排（落点序号按放下前的下标算），原地不动报告没有变化" {
  let model = dock_model(tabs(["a", "b", "c", "d"]))
  let group = root_of(model).id
  // 把 a 放到 c 前面（插在序号 2 的位置）：b、a、c、d
  assert_true(model.move_panel("a", group, InsertAt(2)))
  assert_eq(root_of(model).panels(), ["b", "a", "c", "d"])
  assert_eq(root_of(model).active_panel(), Some("a"))
  // 放回自己前面或后面都是原地
  assert_false(model.move_panel("a", group, InsertAt(1)))
  assert_false(model.move_panel("a", group, InsertAt(2)))
  // 移到最后
  assert_true(model.move_panel("b", group, InsertAt(99)))
  assert_eq(root_of(model).panels(), ["a", "c", "d", "b"])
}

///|
test "移动：跨组保持身份，原来的组空了就被规整掉（移植自上游 moving_a_panel_between_groups…）" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b", "c"])]),
  )
  let target = root_of(model).children()[1].id
  assert_true(model.move_panel("a", target, InsertAt(1)))
  // 左边的组空了：拆分规整成一个组，目标组编号不变
  let root = root_of(model)
  assert_false(root.is_split())
  assert_eq(root.id, target)
  assert_eq(root.panels(), ["b", "a", "c"])
  assert_eq(root.active_panel(), Some("a"))
}

///|
test "移动：目标组或面板不存在、目标是拆分节点都不改动" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"])]),
  )
  let before = model.to_json()
  assert_false(model.move_panel("zzz", 0, InsertAt(0)))
  assert_false(model.move_panel("a", 999, InsertAt(0)))
  assert_false(model.move_panel("a", root_of(model).id, InsertAt(0)))
  assert_eq(model.to_json(), before)
}

///|
test "移动：可以跨停靠区，从左边的停靠区移到中心" {
  let model = @kit.DockModel::new()
  model.set_center(tabs(["editor"]))
  model.set_dock(Left, tabs(["files", "outline"]), size=200.0)
  let center_group = root_of(model).id
  assert_true(model.move_panel("outline", center_group, InsertAt(1)))
  assert_eq(root_of(model).panels(), ["editor", "outline"])
  match model.pane(Left) {
    Some(left) => assert_eq(left.root().panels(), ["files"])
    None => fail("没有左边的停靠区")
  }
  // 左边的停靠区拿空之后根还在，只是空
  assert_true(model.move_panel("files", center_group, InsertAt(0)))
  match model.pane(Left) {
    Some(left) => assert_eq(left.root().panels(), [])
    None => fail("没有左边的停靠区")
  }
}

///|
test "每次编辑之后树都是规整的：编辑后再规整（移除不存在的面板）不改变布局" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [
      tabs(["a", "b"]),
      @kit.dock_split(Vertical, [tabs(["c"]), tabs(["d"])]),
    ]),
  )
  model.move_panel(
    "a",
    root_of(model).children()[1].children()[0].id,
    SplitAt(EdgeLeft),
  )
  |> ignore
  model.move_panel("d", root_of(model).children()[0].id, InsertAt(0)) |> ignore
  let before = model.to_json()
  assert_false(model.remove_panel("not-there"))
  assert_eq(model.to_json(), before)
}

// ---- 尺寸 ----

///|
test "调整拆分：相邻两个孩子分摊它们的总占比，每个至少留最小占比" {
  let model = dock_model(
    @kit.dock_split(Horizontal, [tabs(["a"]), tabs(["b"]), tabs(["c"])], sizes=[
      0.2, 0.3, 0.5,
    ]),
  )
  let id = root_of(model).id
  // 把第 0、1 个孩子之间的分隔条移到 0.3 处：a 0.3、b 0.2
  assert_true(model.resize_split(id, 0, 0.3))
  assert_true(close_all(root_of(model).sizes(), [0.3, 0.2, 0.5]))
  // 第 1、2 个之间：边界是从整个拆分的起点量起的比例
  assert_true(model.resize_split(id, 1, 0.8))
  assert_true(close_all(root_of(model).sizes(), [0.3, 0.5, 0.2]))
  // 拖过头：钳在最小占比上
  assert_true(model.resize_split(id, 0, 5.0))
  let sizes = root_of(model).sizes()
  assert_true((sizes[1] - 0.05).abs() < 1.0e-9)
  assert_true((sizes[0] + sizes[1] - 0.8).abs() < 1.0e-9)
  // 没有变化不报告；序号不合法、不是拆分节点都不改
  assert_false(model.resize_split(id, 0, 5.0))
  assert_false(model.resize_split(id, 2, 0.5))
  assert_false(model.resize_split(id, -1, 0.5))
  assert_false(model.resize_split(999, 0, 0.5))
  let single = dock_model(tabs(["a"]))
  assert_false(single.resize_split(root_of(single).id, 0, 0.5))
}

///|
test "停靠区：尺寸和折叠状态；中心没有这两样" {
  let model = @kit.DockModel::new()
  model.set_center(tabs(["a"]))
  model.set_dock(Left, tabs(["f"]), size=200.0)
  model.set_dock(Bottom, tabs(["t"]), size=120.0, open=false)
  assert_true(model.resize_dock(Left, 260.0))
  assert_false(model.resize_dock(Left, 260.0))
  assert_eq(model.pane(Left).unwrap().size(), 260.0)
  assert_false(model.resize_dock(Right, 100.0))
  assert_false(model.resize_dock(Center, 100.0))
  assert_true(model.set_open(Bottom, true))
  assert_false(model.set_open(Bottom, true))
  assert_true(model.pane(Bottom).unwrap().is_open())
  assert_false(model.set_open(Center, false))
  assert_true(model.pane(Right) is None)
}

// ---- 落点 ----

///|
fn dock_bar_tabs() -> Array[@scene.Bounds] {
  // 三个标签：x 为 0、100、200，宽 100，标签栏高 36
  [
    @scene.Bounds::new(0.0, 0.0, 100.0, 36.0),
    @scene.Bounds::new(100.0, 0.0, 100.0, 36.0),
    @scene.Bounds::new(200.0, 0.0, 100.0, 36.0),
  ]
}

///|
test "落点：标签栏里按各标签的中点分，越过中点就在它后面" {
  let group = @scene.Bounds::new(0.0, 0.0, 400.0, 300.0)
  let tabs = dock_bar_tabs()
  assert_eq(@kit.dock_drop_zone(group, 36.0, tabs, 10.0, 10.0), InsertAt(0))
  assert_eq(@kit.dock_drop_zone(group, 36.0, tabs, 60.0, 10.0), InsertAt(1))
  assert_eq(@kit.dock_drop_zone(group, 36.0, tabs, 160.0, 10.0), InsertAt(2))
  assert_eq(@kit.dock_drop_zone(group, 36.0, tabs, 390.0, 10.0), InsertAt(3))
  // 从右往左：标签从右往左排，判定反过来
  let rtl = [
    @scene.Bounds::new(300.0, 0.0, 100.0, 36.0),
    @scene.Bounds::new(200.0, 0.0, 100.0, 36.0),
    @scene.Bounds::new(100.0, 0.0, 100.0, 36.0),
  ]
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, rtl, 390.0, 10.0, rtl=true),
    InsertAt(0),
  )
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, rtl, 5.0, 10.0, rtl=true),
    InsertAt(3),
  )
}

///|
test "落点：内容区边缘 1/4 范围里在那一边拆分，中间追加到组末尾" {
  let group = @scene.Bounds::new(0.0, 0.0, 400.0, 336.0)
  let tabs = dock_bar_tabs()
  // 内容区是 y 从 36 到 336（高 300）
  assert_eq(@kit.dock_drop_zone(group, 36.0, tabs, 200.0, 186.0), InsertAt(3))
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 40.0, 186.0),
    SplitAt(EdgeLeft),
  )
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 360.0, 186.0),
    SplitAt(EdgeRight),
  )
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 200.0, 60.0),
    SplitAt(EdgeTop),
  )
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 200.0, 320.0),
    SplitAt(EdgeBottom),
  )
  // 四个角：离哪条边近归哪条
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 10.0, 50.0),
    SplitAt(EdgeLeft),
  )
  assert_eq(
    @kit.dock_drop_zone(group, 36.0, tabs, 190.0, 40.0),
    SplitAt(EdgeTop),
  )
}

// ---- 序列化 ----

///|
fn dock_full_model() -> @kit.DockModel {
  let model = @kit.DockModel::new()
  model.set_center(
    @kit.dock_split(
      Horizontal,
      [tabs(["editor-a", "editor-b"]), @kit.dock_tabs(["preview"], active=0)],
      sizes=[0.7, 0.3],
    ),
  )
  model.set_dock(
    Left,
    @kit.dock_tabs(["files", "outline"], active=1),
    size=220.0,
  )
  model.set_dock(Bottom, tabs(["console"]), size=150.5, open=false)
  model
}

///|
test "序列化：结构、占比、当前页、尺寸、折叠状态都写进 JSON，没有的停靠区不写" {
  let json = dock_full_model().to_json()
  assert_eq(
    json, "{\"version\":1,\"center\":{\"split\":\"h\",\"sizes\":[0.7,0.3],\"children\":[{\"tabs\":[\"editor-a\",\"editor-b\"],\"active\":0},{\"tabs\":[\"preview\"],\"active\":0}]},\"left\":{\"open\":true,\"size\":220,\"node\":{\"tabs\":[\"files\",\"outline\"],\"active\":1}},\"bottom\":{\"open\":false,\"size\":150.5,\"node\":{\"tabs\":[\"console\"],\"active\":0}}}",
  )
  assert_false(json.contains("\"right\""))
}

///|
test "序列化：往返不变，恢复后的布局和原来一样（移植自上游 a_tree_survives_a_round_trip_exactly）" {
  let model = dock_full_model()
  let json = model.to_json()
  let restored = @kit.DockModel::from_json(json)
  assert_eq(restored.to_json(), json)
  assert_eq(restored.all_panels(), model.all_panels())
  assert_true(restored.pane(Left).unwrap().is_open())
  assert_false(restored.pane(Bottom).unwrap().is_open())
  assert_eq(restored.pane(Bottom).unwrap().size(), 150.5)
  assert_true(restored.pane(Right) is None)
  // 编辑之后再往返也一样
  restored.move_panel(
    "outline",
    root_of(restored).children()[0].id,
    InsertAt(0),
  )
  |> ignore
  let again = @kit.DockModel::from_json(restored.to_json())
  assert_eq(again.to_json(), restored.to_json())
}

///|
test "序列化：恢复时没登记的面板被丢掉，空组随之规整" {
  let json = dock_full_model().to_json()
  let restored = @kit.DockModel::from_json(json, known=id => {
    id != "preview" && id != "console"
  })
  // 中心拆分里 preview 没了：拆分规整成一个组
  assert_false(root_of(restored).is_split())
  assert_eq(root_of(restored).panels(), ["editor-a", "editor-b"])
  // 下面的停靠区整个空了，但还在（折叠状态保留）
  assert_eq(restored.pane(Bottom).unwrap().root().panels(), [])
  assert_false(restored.pane(Bottom).unwrap().is_open())
}

///|
test "序列化：缺省值、重复的面板、占比对不上都能容错" {
  let model = @kit.DockModel::from_json(
    "{\"center\":{\"split\":\"v\",\"children\":[{\"tabs\":[\"a\",\"a\",\"b\"]},{\"tabs\":[\"c\"],\"active\":5}]},\"right\":{\"node\":{\"tabs\":[\"r\"]}}}",
  )
  assert_eq(root_of(model).axis(), Some(Vertical))
  assert_eq(root_of(model).children()[0].panels(), ["a", "b"])
  assert_true(close_all(root_of(model).sizes(), [0.5, 0.5]))
  assert_eq(root_of(model).children()[1].active(), 0)
  let right = model.pane(Right).unwrap()
  assert_eq(right.size(), 240.0)
  assert_true(right.is_open())
}

///|
test "序列化：JSON 不合法或结构不对抛 DockLayoutError，字符串里的引号和反斜杠往返不丢" {
  for
    bad in [
      "", "{", "[]", "{\"version\":1}", "{\"center\":5}", "{\"center\":{\"tabs\":[1]}}",
      "{\"center\":{\"split\":\"x\",\"children\":[]}}", "{\"center\":{\"tabs\":[]}} extra",
      "{\"center\":{\"tabs\":[\"a\"]},\"left\":{}}",
    ] {
    let failed = Ref(false)
    ignore(@kit.DockModel::from_json(bad)) catch {
      Invalid(_) => failed.val = true
    }
    assert_true(failed.val)
  }
  let model = @kit.DockModel::new()
  model.set_center(tabs(["a\"b", "c\\d"]))
  let restored = @kit.DockModel::from_json(model.to_json())
  assert_eq(root_of(restored).panels(), ["a\"b", "c\\d"])
}

///|
test "序列化：同一份布局总是写出同一个字符串" {
  assert_eq(dock_full_model().to_json(), dock_full_model().to_json())
}
