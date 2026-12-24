// 下拉框的行为测试：先是根元素（`SelectRoot`，对应 gpui-kit 的 base select）的测试，
// 再是下拉框、可搜索列表的测试。

// ---------------------------------------------------------------------------
// SelectRoot
// ---------------------------------------------------------------------------

///|
priv struct RootHarness {
  mut open : Bool
  disabled : Bool
  focus : @ui.FocusHandle
  mut content : @ui.FocusHandle
  mut input : @ui.Entity[@ui.TextInput]?
  changes : Array[Bool]
  /// 每一步关闭按发生的顺序
  closing : Array[String]
  mut confirmations : Int32
  mut parent_confirms : Int32
  mut parent_cancels : Int32
  mut parent_downs : Int32
}

///|
impl @ui.Render for RootHarness with fn render(self, _window, cx) {
  let entity = cx.entity()
  let root = @kit.SelectRoot::new("select")
    .open(self.open)
    .disabled(self.disabled)
    .focus_handle(self.focus)
    .content_focus_handle(self.content)
    .on_open_change((open, _, app) => {
      self.changes.push(open)
      self.closing.push(if open { "open" } else { "close" })
      entity.update(app, (this, cx) => {
        this.open = open
        cx.notify()
      })
    })
    .on_dismiss((_, _) => self.closing.push("dismiss"))
    .on_confirm((_, _) => {
      self.closing.push("confirm")
      self.confirmations += 1
    })
  match self.input {
    Some(input) => root.child(input) |> ignore
    None => root.child(@ui.div().track_focus(self.content).size(20.0)) |> ignore
  }
  @ui.div()
  .on_action(@kit.confirm, (_, _) => self.parent_confirms += 1)
  .on_action(@kit.cancel, (_, _) => self.parent_cancels += 1)
  .on_action(@kit.select_down, (_, _) => self.parent_downs += 1)
  .child(root)
  .into_any()
}

///|
/// 挂上根元素的测试视图，把焦点给触发框。
fn root_rig(
  t : @testing.Tester,
  disabled : Bool,
) -> (@ui.App, @ui.Window, @ui.Entity[RootHarness]) {
  let app = t.app()
  let window = t.window()
  let harness = t.mount(cx => RootHarness::{
    open: false,
    disabled,
    focus: cx.focus_handle(),
    content: cx.focus_handle(),
    input: None,
    changes: [],
    closing: [],
    confirmations: 0,
    parent_confirms: 0,
    parent_cancels: 0,
    parent_downs: 0,
  })
  t.read(harness).focus.focus(window)
  t.pump()
  (app, window, harness)
}

///|
test "根元素：方向键打开并把焦点交给弹出内容" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, false)
    t.press("down")
    assert_true(harness.read(app).open)
    assert_true(harness.read(app).content.is_focused(window))
    assert_eq(harness.read(app).changes, [true])
  })
}

///|
test "根元素：确认键打开没打开的下拉框" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, false)
    t.press("enter")
    assert_true(harness.read(app).open)
    assert_true(harness.read(app).content.is_focused(window))
  })
}

///|
test "根元素：没有搜索框时空格先打开、再确认" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, false)
    t.press("space")
    assert_true(harness.read(app).open)
    assert_true(harness.read(app).content.is_focused(window))
    t.redraw()
    t.press("space")
    assert_eq(harness.read(app).closing, ["open", "confirm"])
  })
}

///|
fn root_type(window : @ui.Window, text : String) -> Unit {
  for c in text {
    let s = c.to_string()
    window.dispatch_key_down({
      keystroke: {
        modifiers: @ui.Modifiers::none(),
        key: if c == ' ' {
          "space"
        } else {
          s
        },
        key_char: Some(s),
        code: None,
      },
      is_held: false,
    })
    |> ignore
  }
}

///|
test "根元素：搜索框里的空格是文字，不是确认" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, false)
    let input = app.new_entity(cx => @ui.TextInput::new(cx))
    harness.update(app, (this, cx) => {
      this.content = input.read(app).focus_handle()
      this.input = Some(input)
      cx.notify()
    })
    t.redraw()
    // 焦点在触发框上时空格打开，打开后焦点在搜索框里
    t.press("space")
    assert_true(harness.read(app).open)
    assert_true(input.read(app).focus_handle().is_focused(window))
    t.redraw()
    root_type(window, "two words")
    assert_eq(input.read(app).text(), "two words")
    assert_eq(harness.read(app).closing, ["open"])
    assert_true(harness.read(app).open)
  })
}

///|
test "根元素：Esc 关闭并把焦点还给触发框" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, false)
    t.press("down")
    t.redraw()
    t.press("escape")
    assert_false(harness.read(app).open)
    assert_true(harness.read(app).focus.is_focused(window))
    assert_eq(harness.read(app).changes, [true, false])
  })
}

///|
test "根元素：不论怎么关，都先通知 on_dismiss 再请求关闭" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, _, harness) = root_rig(t, false)
    t.press("down")
    t.redraw()
    t.press("escape")
    assert_eq(harness.read(app).closing, ["open", "dismiss", "close"])
  })
}

///|
test "根元素：禁用后键盘不起作用，也不进 Tab 顺序" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, _, harness) = root_rig(t, true)
    t.press("down")
    t.press("enter")
    t.press("space")
    assert_false(harness.read(app).open)
    assert_true(harness.read(app).changes.is_empty())
  })
}

///|
test "根元素：确认键打开时和打开后确认时都由它处理，不再交给外层" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, _, harness) = root_rig(t, false)
    t.press("enter")
    t.redraw()
    t.press("enter")
    assert_true(harness.read(app).open)
    assert_eq(harness.read(app).confirmations, 1)
    assert_eq(harness.read(app).parent_confirms, 0)
  })
}

///|
test "根元素：Esc 没打开时交给外层，打开着就由它关闭、不再往外传；方向键处理完还会交给外层" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, _, harness) = root_rig(t, false)
    t.press("escape")
    assert_eq(harness.read(app).parent_cancels, 1)
    assert_eq(harness.read(app).changes, [])
    t.press("down")
    assert_true(harness.read(app).open)
    assert_eq(harness.read(app).parent_downs, 1)
    t.redraw()
    t.press("escape")
    assert_false(harness.read(app).open)
    assert_eq(harness.read(app).parent_cancels, 1)
  })
}

///|
test "根元素：禁用时焦点在里面的元素上，确认键、方向键、Esc 都交给外层，自己什么也不做" {
  kit_run(width=300.0, height=200.0, t => {
    let (app, window, harness) = root_rig(t, true)
    harness.read(app).content.focus(window)
    t.redraw()
    t.press("enter")
    t.press("down")
    t.press("escape")
    let state = harness.read(app)
    assert_eq(state.parent_confirms, 1)
    assert_eq(state.parent_downs, 1)
    assert_eq(state.parent_cancels, 1)
    assert_false(state.open)
    assert_eq(state.changes, [])
    assert_eq(state.closing, [])
  })
}

// ---------------------------------------------------------------------------
// Select
// ---------------------------------------------------------------------------

///|
priv struct SelRig {
  t : @testing.Tester
  app : @ui.App
  window : @ui.Window
  select : @ui.Entity[@kit.SelectState[String]]
  events : Array[String]
  /// 下拉框外层的元素收到的 Esc 次数
  parent_cancels : Ref[Int32]
}

///|
/// 窗口 300x400；下拉框 200 宽，左上角在 (20, top)。
fn sel_rig(
  t : @testing.Tester,
  delegate : @kit.SearchableListDelegate[String],
  selected~ : @kit.IndexPath? = None,
  searchable~ : Bool = false,
  cleanable~ : Bool = false,
  disabled~ : Bool = false,
  top~ : Float = 20.0,
  configure~ : (@kit.Select[String]) -> @kit.Select[String] = s => s,
) -> SelRig {
  let window = t.window()
  let app = t.app()
  let select = app.new_entity(cx => {
    @kit.SelectState::new(delegate, selected, window, cx).searchable(searchable)
  })
  let events : Array[String] = []
  let parent_cancels = Ref(0)
  t
  .read(select)
  .events()
  .subscribe((event, _) => {
    match event {
      Confirm(Some(value)) => events.push("confirm \{value}")
      Confirm(None) => events.push("clear")
    }
  })
  |> ignore
  t.read(select).dismiss_events().subscribe((_, _) => events.push("dismiss"))
  |> ignore
  t.mount_element(() => {
    @ui.div()
    .on_action(@kit.cancel, (_, _) => parent_cancels.val += 1)
    .w(300.0)
    .h(400.0)
    .px(20.0)
    .pt(top)
    .child(
      configure(
        @kit.Select::new(select)
        .w(200.0)
        .cleanable(cleanable)
        .disabled(disabled)
        .placeholder("选一个"),
      ),
    )
    .into_any()
  })
  { t, app, window, select, events, parent_cancels, }
}

///|
fn sel_draw(rig : SelRig) -> Unit {
  rig.t.pump()
}

///|
/// 过了入场动画以后重画。
fn sel_settle(rig : SelRig) -> Unit {
  rig.t.pump(ms=400.0)
  rig.t.redraw()
}

///|
/// 弹出面板的位置：和触发框一样宽、底色是 popover 色的最大的那块。
fn sel_panel(rig : SelRig) -> @scene.Bounds? {
  let popover = @kit.Theme::global().colors.popover
  let mut found : @scene.Bounds? = None
  for q in rig.window.scene().quads() {
    let same = match q.background {
      Solid(c) =>
        c.r == popover.r && c.g == popover.g && c.b == popover.b && c.a > 0.99
      _ => false
    }
    if same && q.bounds.width == 200.0 && q.bounds.height > 40.0 {
      found = Some(q.bounds)
    }
  }
  found
}

///|
/// 取出一定要有的值，没有就让这个测试失败（而不是让整个测试程序崩溃）。
fn[T] sel_must(value : T?, what : String) -> T raise {
  match value {
    Some(v) => v
    None => fail("没有 \{what}")
  }
}

///|
/// 触发框的位置。
fn sel_trigger(top : Float) -> @scene.Bounds {
  @scene.Bounds::new(20.0, top, 200.0, 32.0)
}

///|
/// 触发框（标题和右边的按钮所在的一行）。
let sel_trigger_finder : @testing.Finder = @testing.by_id("inner")

///|
fn sel_items(titles : Array[String]) -> @kit.SearchableListDelegate[String] {
  @kit.SearchableVec::new(@kit.SearchableItem::of_strings(titles)).delegate()
}

///|
fn sel_value(rig : SelRig) -> String? {
  rig.select.read(rig.app).selected_value()
}

///|
fn sel_open(rig : SelRig) -> Bool {
  rig.select.read(rig.app).is_open()
}

///|
fn sel_type(window : @ui.Window, text : String) -> Unit {
  root_type(window, text)
}

///|
fn sel_path(section : Int32, row : Int32) -> @kit.IndexPath {
  { section, row, column: 0, }
}

///|
test "下拉框：点触发框打开，再点它关闭；打开后点外面关闭，选中的值不变" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go", "C++"]))
    assert_false(sel_open(rig))
    assert_true(sel_panel(rig) is None)
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    assert_true(sel_open(rig))
    sel_settle(rig)
    let panel = sel_must(sel_panel(rig), "弹出面板")
    // 面板贴在触发框下面，和它一样宽；三行加上下各 4 的内边距
    assert_eq(panel.x, 20.0)
    assert_true(panel.y > 52.0 && panel.y < 60.0)
    assert_true(panel.height > 8.0 + 3.0 * 20.0)
    // 再点触发框：这一下按在面板外面，关闭
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    assert_false(sel_open(rig))
    sel_settle(rig)
    assert_true(sel_panel(rig) is None)
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    assert_true(sel_open(rig))
    rig.t.tap_at({ x: 280.0, y: 380.0, })
    sel_draw(rig)
    assert_false(sel_open(rig))
    assert_eq(sel_value(rig), None)
    assert_true(rig.events.contains("dismiss"))
  })
}

///|
test "下拉框：键盘：Tab 聚焦，方向键打开，上下移动光标，回车选中并关闭，焦点回到触发框" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go", "C++"]))
    rig.t.press("tab")
    sel_draw(rig)
    assert_true(
      rig.select
      .read(rig.app)
      .list_state()
      .focus_handle()
      .is_focused(rig.window),
    )
    rig.t.press("down")
    sel_draw(rig)
    assert_true(sel_open(rig))
    // 打开后焦点在列表里
    assert_true(
      rig.select
      .read(rig.app)
      .list()
      .read(rig.app)
      .focus_handle(rig.app)
      .is_focused(rig.window),
    )
    // 没有选中项时下移是第一行
    rig.t.press("down")
    sel_draw(rig)
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 0)),
    )
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("up")
    sel_draw(rig)
    // 光标在“Go”上，触发框显示它，但还没有提交
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 1)),
    )
    assert_eq(sel_value(rig), None)
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("Go"))
    assert_false(sel_open(rig))
    assert_eq(rig.events, ["confirm Go", "dismiss"])
    assert_true(
      rig.select
      .read(rig.app)
      .list_state()
      .focus_handle()
      .is_focused(rig.window),
    )
  })
}

///|
test "下拉框：回车、空格、向上键都能在聚焦的触发框上打开；Esc 关闭并把光标还给已选的值" {
  for opener in ["enter", "space", "up", "down"] {
    kit_run(width=300.0, height=400.0, motion=true, t => {
      let rig = sel_rig(
        t,
        sel_items(["Rust", "Go", "C++"]),
        selected=Some(sel_path(0, 2)),
      )
      rig.t.press("tab")
      sel_draw(rig)
      rig.t.press(opener)
      sel_draw(rig)
      assert_true(sel_open(rig))
      // 光标移走再按 Esc：回到已选的 C++，不提交
      rig.t.press("up")
      sel_draw(rig)
      assert_eq(
        rig.select.read(rig.app).selected_index(rig.app),
        Some(sel_path(0, 1)),
      )
      rig.t.press("escape")
      sel_draw(rig)
      assert_false(sel_open(rig))
      assert_eq(
        rig.select.read(rig.app).selected_index(rig.app),
        Some(sel_path(0, 2)),
      )
      assert_eq(sel_value(rig), Some("C++"))
      assert_true(
        rig.select
        .read(rig.app)
        .list_state()
        .focus_handle()
        .is_focused(rig.window),
      )
    })
  }
}

///|
test "下拉框：用鼠标点一行选中它并关闭；已选的值显示对勾" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["Rust", "Go", "C++"]),
      selected=Some(sel_path(0, 0)),
    )
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    let panel = sel_must(sel_panel(rig), "弹出面板")
    // 三行等高，排在 4 像素内边距后面：点第三行
    let row = (panel.height - 8.0) / 3.0
    rig.t.tap_at({ x: 100.0, y: panel.y + 4.0 + row * 2.5, })
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("C++"))
    assert_false(sel_open(rig))
    assert_eq(rig.events, ["confirm C++", "dismiss"])
    // 已选的行的对勾：快照里只有它
    let snapshot = rig.select
      .read(rig.app)
      .list()
      .read(rig.app)
      .delegate()
      .selection_snapshot()
    assert_eq(snapshot.map(entry => entry.1.value), ["C++"])
  })
}

///|
test "下拉框：不能点禁用的项：点它没有反应，用键盘也确认不了" {
  let items = @kit.SearchableVec::new([
    @kit.SearchableItem::of("甲"),
    @kit.SearchableItem::of("乙").disabled(true),
    @kit.SearchableItem::of("丙"),
  ])
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, items.delegate())
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    let panel = sel_must(sel_panel(rig), "弹出面板")
    let row = (panel.height - 8.0) / 3.0
    rig.t.tap_at({ x: 100.0, y: panel.y + 4.0 + row * 1.5, })
    sel_draw(rig)
    assert_true(sel_open(rig))
    assert_eq(sel_value(rig), None)
    // 点禁用的行只是把光标放上去，回车也确认不了
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 1)),
    )
    rig.t.press("enter")
    sel_draw(rig)
    assert_true(sel_open(rig))
    assert_eq(sel_value(rig), None)
    // 光标走到可用的那一项，回车才确认
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("丙"))
  })
}

///|
test "下拉框：禁用时点击、键盘都打不开" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go"]), disabled=true)
    rig.t.tap(sel_trigger_finder)
    rig.t.press("tab")
    rig.t.press("down")
    rig.t.press("enter")
    sel_draw(rig)
    assert_false(sel_open(rig))
  })
}

///|
test "下拉框：可搜索：打开后焦点在搜索框，输入文字筛选，第一行高亮，回车选中，搜索词清掉" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["Rust", "Ruby", "Go", "Java", "C++"]),
      searchable=true,
    )
    rig.t.press("tab")
    rig.t.press("down")
    sel_draw(rig)
    assert_true(sel_open(rig))
    let list = rig.select.read(rig.app).list()
    let input = list.read(rig.app).query_input()
    assert_true(input.read(rig.app).focus_handle().is_focused(rig.window))
    // 空格是搜索框里的文字，不会确认
    sel_type(rig.window, "ru")
    sel_draw(rig)
    assert_eq(input.read(rig.app).text(), "ru")
    let delegate = list.read(rig.app).delegate().delegate
    assert_eq((delegate.items_count)(0), 2)
    assert_eq(list.read(rig.app).selected_index(), Some(sel_path(0, 0)))
    rig.t.press("down")
    sel_draw(rig)
    assert_eq(list.read(rig.app).selected_index(), Some(sel_path(0, 1)))
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("Ruby"))
    assert_false(sel_open(rig))
    assert_eq(input.read(rig.app).text(), "")
    // 搜索词清掉后列表恢复完整，光标在 Ruby 在完整列表里的位置
    assert_eq((delegate.items_count)(0), 5)
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 1)),
    )
    t.pump_and_settle()
  })
}

///|
test "下拉框：搜索没有结果时显示空状态，Esc 取消搜索并关闭" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go"]), searchable=true)
    rig.t.press("tab")
    rig.t.press("down")
    sel_draw(rig)
    sel_type(rig.window, "zzz")
    sel_draw(rig)
    let list = rig.select.read(rig.app).list()
    assert_false(list.read(rig.app).has_items(rig.app))
    // 回车没有行可以确认
    rig.t.press("enter")
    sel_draw(rig)
    assert_true(sel_open(rig))
    rig.t.press("escape")
    sel_draw(rig)
    assert_false(sel_open(rig))
    assert_eq(list.read(rig.app).query_input().read(rig.app).text(), "")
    assert_true(list.read(rig.app).has_items(rig.app))
    t.pump_and_settle()
  })
}

///|
test "下拉框：分组：分区头不能选，方向键在组之间移动，选中的值按组里的位置记" {
  let groups = @kit.SearchableGroups::new([
    @kit.SearchableGroup::new("水果").with_items(
      @kit.SearchableItem::of_strings(["苹果", "香蕉"]),
    ),
    @kit.SearchableGroup::new("蔬菜").with_items(
      @kit.SearchableItem::of_strings(["白菜", "土豆", "番茄"]),
    ),
  ])
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, groups.delegate())
    rig.t.press("tab")
    rig.t.press("down")
    sel_draw(rig)
    for _ in 0..<3 {
      rig.t.press("down")
      sel_draw(rig)
    }
    // 苹果、香蕉、白菜：光标在第二组的第一行
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(1, 0)),
    )
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("土豆"))
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(1, 1)),
    )
    // 搜索：标题匹配的组保留，只留匹配的行
    let delegate = groups.delegate()
    (delegate.perform_search)("菜", rig.window, rig.app)
    assert_eq((delegate.sections_count)(rig.app), 1)
    assert_eq((delegate.items_count)(0), 1)
    assert_eq(
      (delegate.item)(sel_path(0, 0)).map(item => item.title),
      Some("白菜"),
    )
  })
}

///|
test "下拉框：虚拟化：一万项只构建看得见的行，滚到底露出最后一项" {
  let built = Ref(0)
  let items : Array[@kit.SearchableItem[String]] = Array::makei(10000, i => {
    @kit.SearchableItem::of("项目 \{i}").with_render((_, _) => {
      built.val += 1
      @ui.text("项目 \{i}").into_any()
    })
  })
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, @kit.SearchableVec::new(items).delegate())
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    let list = rig.select.read(rig.app).list()
    let (start, end) = list.read(rig.app).scroll_handle().built_range()
    assert_eq(start, 0)
    assert_true(end < 60)
    assert_true(built.val < 400)
    // 菜单最高 20 rem = 320：面板高度停在上限（加上下内边距）
    let panel = sel_must(sel_panel(rig), "弹出面板")
    assert_true(panel.height <= 320.0 + 1.0)
    rig.t.press("up")
    sel_draw(rig)
    sel_settle(rig)
    assert_eq(list.read(rig.app).selected_index(), Some(sel_path(0, 9999)))
    let (_, end) = list.read(rig.app).scroll_handle().built_range()
    // 分区头、一万行、分区尾，一共 10002 项
    assert_eq(end, 10002)
  })
}

///|
test "下拉框：清除按钮：选中后出现，点它清空并发出 Confirm(None)，不会同时打开菜单" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["Rust", "Go"]),
      selected=Some(sel_path(0, 1)),
      cleanable=true,
    )
    assert_eq(sel_value(rig), Some("Go"))
    // 清除按钮是触发框右边的小方块（xsmall 图标按钮，20x20）
    let clean = rig.t.center(@testing.by_id("clean"))
    rig.t.tap(@testing.by_id("clean"))
    sel_draw(rig)
    assert_eq(sel_value(rig), None)
    assert_eq(rig.events, ["clear"])
    assert_false(sel_open(rig))
    assert_eq(rig.select.read(rig.app).selected_index(rig.app), None)
    // 没有选中项就没有清除按钮：同一位置再点是打开菜单
    rig.t.tap_at(clean)
    sel_draw(rig)
    assert_true(sel_open(rig))
    t.pump_and_settle()
  })
}

///|
test "下拉框：靠近窗口底边时菜单翻到触发框上面，关闭后忘掉这一侧" {
  // 触发框在窗口底部（窗口高 400）：下面放不下，翻到上面
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(Array::makei(30, i => "项目 \{i}")),
      searchable=true,
      top=350.0,
      configure=s => s.menu_max_h(200.0),
    )
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    let state = rig.select.read(rig.app).list_state()
    assert_true(state.menu_side.is_above())
    let trigger = sel_trigger(350.0)
    let mut above = false
    for q in rig.window.scene().quads() {
      if q.bounds.width == 200.0 &&
        q.bounds.height > 100.0 &&
        q.bounds.bottom() <= trigger.y {
        above = true
      }
    }
    assert_true(above)
    rig.t.press("escape")
    sel_draw(rig)
    assert_false(sel_open(rig))
    assert_false(state.menu_side.is_above())
    // 触发框在窗口上部：菜单在下面
    let rig = sel_rig(
      t,
      sel_items(Array::makei(30, i => "项目 \{i}")),
      searchable=true,
      configure=s => s.menu_max_h(200.0),
    )
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    assert_false(rig.select.read(rig.app).list_state().menu_side.is_above())
  })
}

///|
test "下拉框：初始选中项把光标放在它上面，触发框读得到" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["Rust", "Go", "C++"]),
      selected=Some(sel_path(0, 1)),
    )
    let state = rig.select.read(rig.app)
    assert_eq(state.selected_index(rig.app), Some(sel_path(0, 1)))
    assert_eq(state.selected_value(), Some("Go"))
    assert_eq(state.accessibility_value(), "Go")
  })
}

///|
test "下拉框：分组时初始选中项在组里的位置" {
  let groups = @kit.SearchableGroups::new([
    @kit.SearchableGroup::new("A").with_items(
      @kit.SearchableItem::of_strings(["Apple", "Avocado"]),
    ),
    @kit.SearchableGroup::new("B").with_items(
      @kit.SearchableItem::of_strings(["Banana", "Blueberry", "Blackberry"]),
    ),
  ])
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, groups.delegate(), selected=Some(sel_path(1, 1)))
    let state = rig.select.read(rig.app)
    assert_eq(state.selected_index(rig.app), Some(sel_path(1, 1)))
    assert_eq(state.selected_value(), Some("Blueberry"))
  })
}

///|
test "下拉框：按值设置选中项会先清掉搜索词，拿到完整列表里的位置" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go", "C++"]), searchable=true)
    let state = rig.select.read(rig.app)
    let list = state.list()
    list.update(rig.app, (l, cx) => l.set_query("Rust", cx))
    assert_eq((list.read(rig.app).delegate().delegate.items_count)(0), 1)
    rig.select.update(rig.app, (this, cx) => this.set_selected_value("Go", cx))
    assert_eq(state.selected_value(), Some("Go"))
    assert_eq(state.selected_index(rig.app), Some(sel_path(0, 1)))
    assert_eq(list.read(rig.app).query(rig.app), "")
    // 找不到的值：清空
    rig.select.update(rig.app, (this, cx) => this.set_selected_value("Zig", cx))
    assert_eq(state.selected_value(), None)
    assert_eq(state.selected_index(rig.app), None)
    t.pump_and_settle()
  })
}

///|
test "下拉框：分组时按值设置选中项也会清掉搜索词" {
  let groups = @kit.SearchableGroups::new([
    @kit.SearchableGroup::new("A").with_items(
      @kit.SearchableItem::of_strings(["Apple", "Avocado"]),
    ),
    @kit.SearchableGroup::new("B").with_items(
      @kit.SearchableItem::of_strings(["Banana", "Blueberry"]),
    ),
  ])
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, groups.delegate(), searchable=true)
    let state = rig.select.read(rig.app)
    state.list().update(rig.app, (l, cx) => l.set_query("Blue", cx))
    rig.select.update(rig.app, (this, cx) => {
      this.set_selected_value("Banana", cx)
    })
    assert_eq(state.selected_value(), Some("Banana"))
    assert_eq(state.selected_index(rig.app), Some(sel_path(1, 0)))
    t.pump_and_settle()
  })
}

///|
test "下拉框：已确认的值的文字：没选时是占位文字，选了是标题（带前缀），搜索不改变它" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go"]), searchable=true, configure=s => {
      s.title_prefix("语言：").placeholder("请选一种语言")
    })
    let state = rig.select.read(rig.app)
    assert_eq(state.accessibility_value(), "请选一种语言")
    rig.select.update(rig.app, (this, cx) => this.set_selected_value("Rust", cx))
    // 前缀是 Select 元素的选项，画一帧以后才写进状态
    sel_draw(rig)
    assert_eq(state.accessibility_value(), "语言：Rust")
    state.list().update(rig.app, (l, cx) => l.set_query("Go", cx))
    assert_eq(state.accessibility_value(), "语言：Rust")
    rig.select.update(rig.app, (this, cx) => this.set_selected_index(None, cx))
    assert_eq(state.accessibility_value(), "请选一种语言")
    t.pump_and_settle()
  })
}

///|
test "下拉框：换掉数据后光标和选中项按值重新找位置，新数据里没有的值丢掉" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["main", "topic", "release"]),
      selected=Some(sel_path(0, 0)),
    )
    let state = rig.select.read(rig.app)
    let list = state.list()
    list.update(rig.app, (l, cx) => {
      l.set_selected_index(Some(sel_path(0, 1)), cx)
    })
    rig.select.update(rig.app, (this, cx) => {
      this.set_items(sel_items(["release", "main", "topic"]), cx)
    })
    // 光标原来在 topic，现在在第三个；选中的 main 现在是第二个
    assert_eq(state.selected_index(rig.app), Some(sel_path(0, 2)))
    assert_eq(state.selected_value(), Some("main"))
    assert_eq(state.list_state().selection[0].0, sel_path(0, 1))
    assert_eq(
      list.read(rig.app).delegate().selection_snapshot()[0].0,
      sel_path(0, 1),
    )
    rig.select.update(rig.app, (this, cx) => {
      this.set_items(sel_items(["main", "replacement"]), cx)
    })
    // 光标指的 topic 没有了，选中的 main 还在
    assert_eq(state.selected_index(rig.app), None)
    assert_eq(state.selected_value(), Some("main"))
    rig.select.update(rig.app, (this, cx) => {
      this.set_items(sel_items(["replacement", "other"]), cx)
    })
    assert_eq(state.selected_value(), None)
    assert_true(state.list_state().selection.is_empty())
    assert_true(list.read(rig.app).delegate().selection_snapshot().is_empty())
  })
}

///|
test "下拉框：委托的 on_will_change 可以改选中，on_confirm 收到最终选中" {
  let confirmed : Array[String] = []
  let items = @kit.SearchableItem::of_strings(["A", "B", "C"])
  let delegate = @kit.SearchableListDelegate::new(
    items_count=_ => items.length(),
    item=ix => if ix.row < items.length() { Some(items[ix.row]) } else { None },
    position=value => {
      items.search_by(item => item.value == value).map(row => sel_path(0, row))
    },
    // 否决：选 B 时改成选 C
    on_will_change=(selection, changes) => {
      selection.clear()
      for change in changes {
        match change {
          Select(index~) => {
            let row = if index.row == 1 { 2 } else { index.row }
            selection.push((sel_path(0, row), items[row]))
          }
          Deselect(_) => ()
        }
      }
    },
    on_confirm=selection => {
      for entry in selection {
        confirmed.push(entry.1.value)
      }
    },
  )
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, delegate)
    rig.t.press("tab")
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("down")
    rig.t.press("down")
    sel_draw(rig)
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("C"))
    assert_eq(confirmed, ["C"])
  })
}

///|
test "下拉框：自定义标题、行内容和筛选；高亮匹配的部分" {
  let items = [
    @kit.SearchableItem::new(1, "苹果").with_display_title(() => {
      @ui.text("🍎 苹果").into_any()
    }),
    @kit.SearchableItem::new(2, "香蕉").with_matches(query => {
      query == "yellow"
    }),
  ]
  let vec = @kit.SearchableVec::new(items)
  vec.search("yellow")
  assert_eq(vec.len(), 1)
  assert_eq(vec.get(0).map(item => item.value), Some(2))
  vec.search("苹")
  assert_eq(vec.len(), 1)
  assert_eq(vec.get(0).map(item => item.title), Some("苹果"))
  // 默认匹配：标题含搜索词，不分大小写
  let plain = @kit.SearchableItem::of("Rust")
  assert_true(plain.matches("RU"))
  assert_false(plain.matches("go"))
}

///|
test "下拉框：宽度、占位文字、图标、最大高度这些选项" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(Array::makei(40, i => "第 \{i} 项")), configure=s => {
      s.menu_width(260.0).menu_max_h(120.0).icon(Search)
    })
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    let popover = @kit.Theme::global().colors.popover
    let mut panel : @scene.Bounds? = None
    for q in rig.window.scene().quads() {
      if q.bounds.width == 260.0 &&
        q.bounds.height > 40.0 &&
        q.background == Solid(popover) {
        panel = Some(q.bounds)
      }
    }
    // 菜单宽 260，高度停在 max_h（加上下内边距，各 4）
    let panel = sel_must(panel, "弹出面板")
    assert_true(panel.height <= 120.0 + 1.0)
  })
}

///|
test "下拉框：委托的 confirm 对禁用项不起作用，对可用项关闭菜单（不经过键盘）" {
  for unavailable in [true, false] {
    let items = @kit.SearchableVec::new([
      @kit.SearchableItem::of("Main").disabled(unavailable),
    ])
    kit_run(width=300.0, height=400.0, motion=true, t => {
      let rig = sel_rig(t, items.delegate(), selected=Some(sel_path(0, 0)))
      rig.t.tap(sel_trigger_finder)
      sel_draw(rig)
      assert_true(sel_open(rig))
      let list = rig.select.read(rig.app).list()
      list.update(rig.app, (state, cx) => {
        @kit.ListDelegate::confirm(state.delegate(), false, rig.window, cx)
      })
      sel_draw(rig)
      assert_eq(sel_open(rig), unavailable)
      t.pump_and_settle()
    })
  }
}

///|
/// 面板的底色透明度：入场动画里从 0 渐变到 1。
fn sel_panel_alpha(rig : SelRig) -> Float? {
  let popover = @kit.Theme::global().colors.popover
  let mut alpha : Float? = None
  for q in rig.window.scene().quads() {
    if q.bounds.width == 200.0 && q.bounds.height > 40.0 && q.bounds.y > 40.0 {
      match q.background {
        Solid(c) =>
          if c.r == popover.r &&
            c.g == popover.g &&
            c.b == popover.b &&
            c.a < 1.0 + 0.0001 {
            alpha = Some(c.a)
          }
        _ => ()
      }
    }
  }
  alpha
}

///|
test "下拉框：每次打开入场动画都从头播：先透明，150 毫秒后不透明" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go", "C++"]))
    for _ in 0..<2 {
      rig.t.tap(sel_trigger_finder)
      sel_draw(rig)
      // 动画刚开始时完全透明，面板不画出来
      let start = sel_panel_alpha(rig).unwrap_or(0.0)
      assert_true(start < 0.5)
      sel_settle(rig)
      assert_eq(sel_must(sel_panel_alpha(rig), "面板"), 1.0)
      // 点触发框关闭
      rig.t.tap(sel_trigger_finder)
      sel_draw(rig)
      assert_false(sel_open(rig))
    }
  })
}

///|
test "下拉框：打开着时焦点离开触发框和列表就关闭（对应 on_blur），搜索词清掉" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Ruby", "Go"]), searchable=true)
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_type(rig.window, "ru")
    sel_draw(rig)
    assert_true(sel_open(rig))
    // 焦点被取走
    rig.window.blur()
    rig.window.refresh()
    sel_draw(rig)
    assert_false(sel_open(rig))
    let list = rig.select.read(rig.app).list()
    assert_eq(list.read(rig.app).query(rig.app), "")
    t.pump_and_settle()
  })
}

///|
test "下拉框：可搜索的下拉框打开时光标留在已选的项上，没有输入过就不会触发搜索" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(
      t,
      sel_items(["Rust", "Go", "C++"]),
      selected=Some(sel_path(0, 1)),
      searchable=true,
    )
    rig.t.tap(sel_trigger_finder)
    sel_draw(rig)
    sel_settle(rig)
    assert_true(sel_open(rig))
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 1)),
    )
    // 方向键从已选的项继续走
    rig.t.press("down")
    sel_draw(rig)
    assert_eq(
      rig.select.read(rig.app).selected_index(rig.app),
      Some(sel_path(0, 2)),
    )
    rig.t.press("enter")
    sel_draw(rig)
    assert_eq(sel_value(rig), Some("C++"))
  })
}

///|
test "下拉框：打开着按 Esc 由列表交给根元素关闭，不再传给外层；没打开时 Esc 传给外层" {
  kit_run(width=300.0, height=400.0, motion=true, t => {
    let rig = sel_rig(t, sel_items(["Rust", "Go", "C++"]), searchable=true)
    rig.t.press("tab")
    sel_draw(rig)
    assert_false(sel_open(rig))
    rig.t.press("escape")
    assert_eq(rig.parent_cancels.val, 1)
    rig.t.press("down")
    sel_draw(rig)
    assert_true(sel_open(rig))
    rig.t.press("escape")
    sel_draw(rig)
    assert_false(sel_open(rig))
    assert_eq(rig.parent_cancels.val, 1)
    // 关闭后焦点回到触发框，同一次 Esc 只关一次、不发确认
    assert_true(
      rig.select
      .read(rig.app)
      .list_state()
      .focus_handle()
      .is_focused(rig.window),
    )
    assert_eq(rig.events, ["dismiss"])
  })
}
