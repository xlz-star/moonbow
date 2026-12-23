// 列表的行为测试：键盘、鼠标、事件、虚拟化、搜索、加载中。窗口里有一个 300x200 的
// 列表，行高、分区头高度都写死，位置可以直接算出来。

///|
priv struct ListProbe {
  /// 各分区的行数
  mut counts : Array[Int32]
  mut rendered : Int32
  /// `set_selected_index` 收到的位置，按顺序
  selected : Array[@kit.IndexPath?]
  /// 确认：(位置, 是否次要)
  confirmed : Array[(@kit.IndexPath?, Bool)]
  mut cancelled : Int32
  right_clicked : Array[@kit.IndexPath?]
  queries : Array[String]
  mut loading : Bool
  mut has_more : Bool
  mut load_mores : Int32
  mut initial : Bool
  /// 当前选中的位置（`set_selected_index` 记下的最后一个）
  mut cursor : @kit.IndexPath?
}

///|
fn list_probe(counts : Array[Int32]) -> ListProbe {
  {
    counts,
    rendered: 0,
    selected: [],
    confirmed: [],
    cancelled: 0,
    right_clicked: [],
    queries: [],
    loading: false,
    has_more: false,
    load_mores: 0,
    initial: false,
    cursor: None,
  }
}

///|
impl @kit.ListDelegate for ListProbe with fn sections_count(self, _) {
  self.counts.length()
}

///|
impl @kit.ListDelegate for ListProbe with fn items_count(self, section, _) {
  self.counts[section]
}

///|
impl @kit.ListDelegate for ListProbe with fn render_item(self, ix, _, _) {
  self.rendered += 1
  Some(
    @kit.ListRow::new(
      @kit.ListItem::new("row")
      .refine(d => d.h(30.0))
      .child("行 \{ix.section}-\{ix.row}"),
    ),
  )
}

///|
impl @kit.ListDelegate for ListProbe with fn render_section_header(
  self,
  section,
  _,
  _,
) {
  ignore(self)
  Some(@ui.div().h(20.0).child("分区 \{section}").into_any())
}

///|
impl @kit.ListDelegate for ListProbe with fn set_selected_index(self, ix, _, _) {
  self.selected.push(ix)
  self.cursor = ix
}

///|
impl @kit.ListDelegate for ListProbe with fn set_right_clicked_index(
  self,
  ix,
  _,
  _,
) {
  self.right_clicked.push(ix)
}

///|
impl @kit.ListDelegate for ListProbe with fn confirm(self, secondary, _, _) {
  self.confirmed.push((self.cursor, secondary))
}

///|
impl @kit.ListDelegate for ListProbe with fn cancel(self, _, _) {
  self.cancelled += 1
}

///|
impl @kit.ListDelegate for ListProbe with fn perform_search(self, query, _, _) {
  self.queries.push(query)
  // 搜索：行数跟着搜索词的长度变，方便看结果
  self.counts = [(5 - query.length()).max(0)]
}

///|
impl @kit.ListDelegate for ListProbe with fn loading(self, _) {
  self.loading
}

///|
impl @kit.ListDelegate for ListProbe with fn has_more(self, _) {
  self.has_more
}

///|
impl @kit.ListDelegate for ListProbe with fn load_more(self, _, _) {
  self.load_mores += 1
}

///|
impl @kit.ListDelegate for ListProbe with fn render_initial(self, _, _) {
  if self.initial {
    Some(
      @ui.div().h(50.0).bg(list_initial_color).child("最近搜索").into_any(),
    )
  } else {
    None
  }
}

///|
priv struct ListHost {
  list : @ui.Entity[@kit.ListState[ListProbe]]
}

///|
impl @ui.Render for ListHost with fn render(self, _window, _cx) {
  @ui.div().w(300.0).h(200.0).child(@kit.List::new(self.list)).into_any()
}

///|
fn list_rig(
  t : @testing.Tester,
  probe : ListProbe,
  searchable~ : Bool = false,
) -> (@ui.App, @ui.Window, @ui.Entity[@kit.ListState[ListProbe]]) {
  let app = t.app()
  let window = t.window()
  let list = app.new_entity(cx => @kit.ListState::new(probe, window, cx))
  if searchable {
    t.update(list, (state, cx) => state.set_searchable(true, cx))
  }
  t.mount(_ => ListHost::{ list, }) |> ignore
  t.read(list).focus(window, app)
  t.pump()
  (app, window, list)
}

///|
/// 列表的第 `row` 行（下标从 0 起，跨分区连着数）。
fn list_row(row : Int32) -> @testing.Finder {
  @testing.by_id("row").at(row)
}

///|
fn list_path(section : Int32, row : Int32) -> @kit.IndexPath {
  { section, row, column: 0, }
}

///|
test "列表：上下方向键在行之间移动，跳过分区头和分区尾，头尾回绕；回车确认选中的行" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([2, 0, 2]))
    let events : Array[String] = []
    list
    .read(app)
    .events()
    .subscribe((event, _) => {
      match event {
        Select(ix) => events.push("select \{ix.section}-\{ix.row}")
        Confirm(ix) => events.push("confirm \{ix.section}-\{ix.row}")
        Cancel => events.push("cancel")
      }
    })
    |> ignore
    // 还没有选中项：下移是第一行
    t.press("down")
    t.pump()
    t.press("down")
    t.pump()
    // 空分区 1 整个跳过
    t.press("down")
    t.pump()
    t.press("down")
    t.pump()
    // 最后一行再往下回到第一行
    t.press("down")
    t.pump()
    t.press("up")
    t.pump()
    t.press("up")
    t.pump()
    t.press("enter")
    assert_eq(list.read(app).selected_index(), Some(list_path(2, 0)))
    assert_eq(events, [
      "select 0-0", "select 0-1", "select 2-0", "select 2-1", "select 0-0", "select 2-1",
      "select 2-0", "confirm 2-0",
    ])
    let probe = list.read(app).delegate()
    assert_eq(probe.confirmed, [(Some(list_path(2, 0)), false)])
  })
}

///|
test "列表：Cmd 或 Ctrl 加回车是次要确认；没有选中项时回车什么也不做；Esc 清掉选中项、通知委托、发出 Cancel" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([3]))
    let probe = list.read(app).delegate()
    let cancels = Ref(0)
    list
    .read(app)
    .events()
    .subscribe((event, _) => if event is Cancel { cancels.val += 1 })
    |> ignore
    t.press("enter")
    assert_eq(probe.confirmed.length(), 0)
    t.press("down")
    t.pump()
    t.press(if @host.MACOS { "cmd-enter" } else { "ctrl-enter" })
    assert_eq(probe.confirmed, [(Some(list_path(0, 0)), true)])
    t.press("escape")
    assert_eq(probe.cancelled, 1)
    assert_eq(cancels.val, 1)
    assert_eq(list.read(app).selected_index(), None)
    assert_eq(probe.cursor, None)
  })
}

///|
test "列表：点某一行确认它；按住 Cmd 或 Ctrl 点是次要确认；右键标记那一行，点列表外面取消标记" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window, list) = list_rig(t, list_probe([3]))
    let probe = list.read(app).delegate()
    // 分区头 20 高，每行 30：第二行在 y = 50..80
    t.tap(list_row(1))
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 1)))
    assert_eq(probe.confirmed, [(Some(list_path(0, 1)), false)])
    let modifiers = {
      ..@ui.Modifiers::none(),
      platform: @host.MACOS,
      control: !@host.MACOS,
    }
    t.tap(list_row(1), modifiers~)
    assert_eq(probe.confirmed[1], (Some(list_path(0, 1)), true))
    // 右键只按下不松开
    window.dispatch_mouse_event(
      Down({
        button: Right,
        position: t.center(list_row(2)),
        modifiers: @ui.Modifiers::none(),
      }),
    )
    assert_eq(list.read(app).right_clicked_index(), Some(list_path(0, 2)))
    // 两次左键确认都会先清除右键标记。
    assert_eq(probe.right_clicked, [None, None, Some(list_path(0, 2))])
    t.pump()
    // 点列表里行下面的空白，再在窗口外面按下：右键标记取消
    t.tap_at({ x: 100.0, y: 190.0, })
    let outside = t.start_gesture({ x: 5.0, y: 300.0, })
    assert_eq(list.read(app).right_clicked_index(), None)
    outside.cancel()
  })
}

///|
test "列表：不可选中时点击和键盘都不改变选中项" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([3]))
    list.update(app, (state, cx) => state.set_selectable(false, cx))
    t.pump()
    t.press("down")
    t.tap(list_row(0))
    assert_eq(list.read(app).selected_index(), None)
    assert_eq(list.read(app).delegate().confirmed.length(), 0)
  })
}

///|
test "列表：虚拟化：一万行只构建看得见的，滚轮滚动后构建的范围跟着走，滚到底露出最后一行" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([10000]))
    let probe = list.read(app).delegate()
    let (start, end) = list.read(app).scroll_handle().built_range()
    assert_eq(start, 0)
    // 窗口 200 高：构建的行数远小于一万
    assert_true(end < 60)
    assert_true(probe.rendered < 200)
    t.scroll_at({ x: 100.0, y: 100.0, }, dy=6000.0)
    t.pump()
    let (start, end) = list.read(app).scroll_handle().built_range()
    assert_true(start > 100)
    assert_true(end - start < 60)
    assert_true(list.read(app).scroll_handle().offset() > 3000.0)
    // 键盘上移：没有选中项时回绕到最后一行，滚过去
    t.press("up")
    t.pump()
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 9999)))
    let (_, end) = list.read(app).scroll_handle().built_range()
    assert_true(end >= 10000)
    let handle = list.read(app).scroll_handle()
    assert_true(handle.offset() >= handle.max_offset() - 1.0)
  })
}

///|
test "列表：键盘移动光标时只在行滑出可视区域才滚动，滚进来后行完整可见" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([50]))
    let handle = list.read(app).scroll_handle()
    // 可视 200 高：分区头 20 + 6 行 = 200，第 7 行（下标 6）在下面
    for _ in 0..<5 {
      t.press("down")
      t.pump()
    }
    assert_eq(handle.offset(), 0.0)
    for _ in 0..<2 {
      t.press("down")
      t.pump()
    }
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 6)))
    // 第 7 行底边在 20 + 7 * 30 = 230，可视高度 200：滚到刚好露出
    assert_true((handle.offset() - 30.0).abs() < 1.0)
    // 再回到第一行：直接回到顶部
    for _ in 0..<6 {
      t.press("up")
      t.pump()
    }
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 0)))
    assert_eq(handle.offset(), 0.0)
  })
}

///|
test "列表：scroll_to_item 滚到指定行；第一行直接回到顶部" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list) = list_rig(t, list_probe([100]))
    let handle = list.read(app).scroll_handle()
    list.update(app, (state, cx) => {
      state.scroll_to_item(list_path(0, 40), Top, cx)
    })
    t.pump()
    // 第 40 行顶边在 20 + 40 * 30 = 1220，底边 1250：贴着可视区域底边
    assert_true((handle.offset() - 1050.0).abs() < 1.0)
    list.update(app, (state, cx) => {
      state.scroll_to_item(list_path(0, 0), Top, cx)
    })
    t.pump()
    assert_eq(handle.offset(), 0.0)
    list.update(app, (state, cx) => {
      state.scroll_to_item(list_path(0, 40), Center, cx)
    })
    t.pump()
    assert_true((handle.offset() - (1235.0 - 100.0)).abs() < 1.0)
  })
}

///|
test "列表：加载中显示骨架屏，不构建行，键盘不起作用" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window, list) = list_rig(t, list_probe([5]))
    let probe = list.read(app).delegate()
    let before = probe.rendered
    probe.loading = true
    list.update(app, (_, cx) => cx.notify())
    t.pump()
    t.press("down")
    assert_eq(list.read(app).selected_index(), None)
    // 骨架屏里是三个骨架行
    let skeleton = @kit.Theme::global().colors.skeleton
    let blocks = window
      .scene()
      .quads()
      .iter()
      .filter(q => {
        q.background == Solid(skeleton) ||
        (match q.background {
          Solid(c) =>
            c.r == skeleton.r && c.g == skeleton.g && c.b == skeleton.b
          _ => false
        })
      })
      .count()
    assert_true(blocks >= 6)
    probe.loading = false
    list.update(app, (_, cx) => cx.notify())
    t.pump()
    assert_true(probe.rendered > before)
  })
}

///|
test "列表：没有行时显示委托的空状态" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (_, window, _) = list_rig(t, list_probe([0]))
    // 空状态：收件箱图标，没有任何行的快照里没有行高 30 的元素
    let tall = window
      .scene()
      .quads()
      .iter()
      .filter(q => q.bounds.height == 30.0)
      .count()
    assert_eq(tall, 0)
  })
}

///|
test "列表：搜索：set_query 把搜索词交给委托、高亮第一行、滚回顶部；转圈保持 100 毫秒；Esc 之外的清空" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let list = app.new_entity(cx => {
      @kit.ListState::new(list_probe([5]), window, cx)
    })
    list.update(app, (state, cx) => state.set_searchable(true, cx))
    t.mount(_ => ListHost::{ list, }) |> ignore
    let probe = list.read(app).delegate()
    list.update(app, (state, cx) => state.set_query("  ab ", cx))
    // 搜索词去掉首尾空白后交给委托
    assert_eq(probe.queries, ["ab"])
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 0)))
    assert_true(list.read(app).is_searching())
    t.pump()
    t.pump(ms=99.0)
    assert_true(list.read(app).is_searching())
    t.pump(ms=1.0)
    assert_false(list.read(app).is_searching())
    // 搜索框里输入文字也会触发搜索
    list.read(app).focus(window, app)
    t.pump()
    window.dispatch_ime_commit("x")
    t.pump()
    assert_eq(probe.queries.last(), Some("ab x"))
    // 没有结果：没有选中项
    list.update(app, (state, cx) => state.set_query("abcdef", cx))
    assert_eq(list.read(app).selected_index(), None)
    assert_false(list.read(app).has_items(app))
    t.pump_and_settle()
  })
}

///|
/// 初始内容的背景色。
let list_initial_color : @scene.Rgba = @scene.rgb(0x5a6b7cU)

///|
test "列表：搜索框没有文字时显示初始内容，有文字就换成搜索结果" {
  let probe = list_probe([5])
  probe.initial = true
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window, list) = list_rig(t, probe, searchable=true)
    let initial = () => {
      window
      .scene()
      .quads()
      .iter()
      .any(q => q.background == Solid(list_initial_color))
    }
    // 初始内容代替行：一行也没有构建
    assert_true(initial())
    assert_eq(list.read(app).scroll_handle().built_range(), (0, 0))
    list.update(app, (state, cx) => state.set_query("a", cx))
    t.pump()
    assert_false(initial())
    let (start, end) = list.read(app).scroll_handle().built_range()
    assert_true(end > start)
    t.pump_and_settle()
  })
}

///|
test "列表：滚到接近底部且还有更多时请委托加载，到点才调用，没有更多就不调用" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let probe = list_probe([8])
    probe.has_more = true
    let list = app.new_entity(cx => @kit.ListState::new(probe, window, cx))
    t.mount(_ => ListHost::{ list, }) |> ignore
    // 一共 10 项（分区头、8 行、分区尾），阈值默认 20：一开始就在阈值内
    assert_eq(probe.load_mores, 0)
    t.pump(ms=1.0)
    assert_eq(probe.load_mores, 1)
    probe.has_more = false
    list.update(app, (_, cx) => cx.notify())
    t.pump()
    t.pump(ms=1.0)
    assert_eq(probe.load_mores, 1)
  })
}

///|
test "列表项：禁用和分隔行不响应鼠标，也不画选中；确认过的行显示对勾" {
  let log : Array[String] = []
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let root = () => {
      @kit.v_flex()
      .w(200.0)
      .child(
        @kit.ListItem::new("a")
        .child("可点")
        .on_click((_, _, _) => log.push("a")),
      )
      .child(
        @kit.ListItem::new("b")
        .disabled(true)
        .child("禁用")
        .on_click((_, _, _) => log.push("b")),
      )
      .child(
        @kit.ListItem::new("c")
        .separator()
        .child("分隔")
        .on_click((_, _, _) => log.push("c")),
      )
      .child(@kit.ListSeparatorItem::new().child("分组"))
      .child(
        @kit.ListItem::new("d")
        .confirmed(true)
        .check_icon(Check)
        .child("已确认"),
      )
    }
    t.mount_element(() => root().into_any())
    t.tap(@testing.by_id("a"))
    t.tap(@testing.by_id("b"))
    t.tap(@testing.by_id("c"))
    assert_eq(log, ["a"])
    assert_false(@kit.Selectable::is_selected(@kit.ListItem::new("x")))
    assert_true(
      @kit.Selectable::is_selected(@kit.ListItem::new("x").selected(true)),
    )
    assert_false(
      @kit.Selectable::is_selected(
        @kit.Selectable::selected(@kit.ListSeparatorItem::new(), true),
      ),
    )
  })
}

///|
test "全局列表设置：选中行默认用 list_active 底色，关掉 active_highlight 后用 accent 底色" {
  let settings = @kit.ListSettings::global()
  assert_true(settings.active_highlight)
  let theme = @kit.Theme::global()
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let selected_bg = () => {
      t.mount_element(() => {
        @kit.v_flex()
        .w(200.0)
        .child(@kit.ListItem::new("a").selected(true).child("选中"))
        .into_any()
      })
      let mut found : @scene.Background? = None
      for q in window.scene().quads() {
        if q.bounds.width == 200.0 && q.bounds.height > 20.0 {
          found = Some(q.background)
        }
      }
      found
    }
    assert_eq(selected_bg(), Some(theme.tokens.list_active.background))
    settings.active_highlight = false
    defer {
      settings.active_highlight = true
    }
    assert_eq(selected_bg(), Some(theme.tokens.accent.background))
  })
}

///|
priv struct ListEscHost {
  list : @ui.Entity[@kit.ListState[ListProbe]]
  parent_cancels : Ref[Int32]
  placeholder : Ref[String?]
}

///|
impl @ui.Render for ListEscHost with fn render(self, _window, _cx) {
  let list = @kit.List::new(self.list)
  if self.placeholder.val is Some(placeholder) {
    list.search_placeholder(placeholder) |> ignore
  }
  @ui.div()
  .w(300.0)
  .h(200.0)
  .on_action(@kit.cancel, (_, _) => self.parent_cancels.val += 1)
  .child(list)
  .into_any()
}

///|
fn list_esc_rig(
  t : @testing.Tester,
  searchable~ : Bool = false,
) -> (@ui.App, @ui.Window, @ui.Entity[@kit.ListState[ListProbe]], ListEscHost) {
  let window = t.window()
  let app = t.app()
  let list = app.new_entity(cx => {
    @kit.ListState::new(list_probe([3]), window, cx)
  })
  if searchable {
    list.update(app, (state, cx) => state.set_searchable(true, cx))
  }
  let host = ListEscHost::{
    list,
    parent_cancels: Ref(0),
    placeholder: Ref(None),
  }
  t.mount(_ => host) |> ignore
  list.read(app).focus(window, app)
  t.pump()
  (app, window, list, host)
}

///|
test "列表：Esc 自己处理完（清选中、通知委托、发 Cancel）后继续交给外层" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, _, list, host) = list_esc_rig(t)
    t.press("down")
    t.pump()
    assert_eq(list.read(app).selected_index(), Some(list_path(0, 0)))
    t.press("escape")
    assert_eq(list.read(app).delegate().cancelled, 1)
    assert_eq(list.read(app).selected_index(), None)
    assert_eq(host.parent_cancels.val, 1)
  })
}

///|
test "列表：搜索框的提示文字是输入框自己的占位文字，随 search_placeholder 改变" {
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let (app, window, list, host) = list_esc_rig(t, searchable=true)
    let input = list.read(app).query_input()
    // 默认的提示文字跟随界面语言
    assert_eq(input.read(app).placeholder(), "Search")
    app.set_locale(@i18n.Locale::of("zh"))
    t.pump()
    assert_eq(input.read(app).placeholder(), "搜索")
    host.placeholder.val = Some("找一找")
    window.refresh()
    t.pump()
    assert_eq(input.read(app).placeholder(), "找一找")
    host.placeholder.val = None
    window.refresh()
    t.pump()
    assert_eq(input.read(app).placeholder(), "搜索")
  })
}

///|
/// 一页（300 x 200）能滚动：上面 50 高的空白，中间是 300 宽、150 高的列表（回弹按
/// `bounce` 设置），下面还有 300 高的空白。鼠标在 (100, 120) 落在列表上。
priv struct ListInPage {
  list : @ui.Entity[@kit.ListState[ListProbe]]
  outer : @ui.ScrollHandle
  bounce : Ref[Bool]
}

///|
impl @ui.Render for ListInPage with fn render(self, _window, _cx) {
  @ui.div()
  .w(300.0)
  .h(200.0)
  .overflow_y_scroll(self.outer)
  .child(@ui.div().w(300.0).h(50.0))
  .child(
    @ui.div()
    .w(300.0)
    .h(150.0)
    .child(@kit.List::new(self.list).scroll_bounce(self.bounce.val)),
  )
  .child(@ui.div().w(300.0).h(300.0))
  .into_any()
}

///|
fn list_gesture(
  t : @testing.Tester,
  dy : Float,
  phase : @ui.TouchPhase,
) -> Unit {
  t
  .window()
  .dispatch_mouse_event(
    ScrollWheel({
      position: { x: 100.0, y: 120.0, },
      delta_x: 0.0,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: phase,
    }),
  )
  t.pump()
}

///|
test "列表：拖过顶边时行跟着出来，反向拖动先把拉出来的收回来；关掉 scroll_bounce 以后到底把滚轮交给外层" {
  let bounce = Ref(true)
  kit_run(width=300.0, height=200.0, motion=true, fonts=Empty, t => {
    let window = t.window()
    let app = window.app()
    let list = app.new_entity(cx => {
      @kit.ListState::new(list_probe([10000]), window, cx)
    })
    let outer = @ui.ScrollHandle::new()
    t.mount(_ => ListInPage::{ list, outer, bounce, }) |> ignore
    let offset = () => list.read(app).scroll_handle().offset()
    // 往上拖 50：顶上没有可滚的，拉出约 3.6 像素，滚动位置不动
    list_gesture(t, 0.0, Started)
    list_gesture(t, 50.0, Moved)
    assert_eq(offset(), 0.0)
    // 往回拖 60：先收回拖过顶边的 50（折成约 3.6 像素），其余的 10 才滚动
    list_gesture(t, -60.0, Moved)
    assert_eq(offset(), 10.0)
    list_gesture(t, 0.0, Ended)
    // 滚到底再拖：默认回弹，列表拿下整个手势，页面不滚
    list_gesture(t, -1000000.0, Started)
    list_gesture(t, -50.0, Moved)
    assert_eq(outer.offset(), 0.0)
    list_gesture(t, 0.0, Ended)
    // 关掉回弹：到底以后滚轮交给页面
    bounce.val = false
    window.refresh()
    t.pump()
    list_gesture(t, 0.0, Started)
    list_gesture(t, -50.0, Moved)
    assert_eq(outer.offset(), 50.0)
  })
}
