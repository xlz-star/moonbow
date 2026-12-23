// 无障碍语义树：自动推导、显式语义、增量更新、缓存视图、遮挡和模态、动作。

///|
fn a11y_draw(window : @ui.Window, root : @ui.Div) -> Unit {
  window.draw(root.into_any(), 400.0, 300.0, 1.0)
}

///|
/// 订阅期间收到的事件。
struct A11yLog {
  updates : Array[@ui.TreeUpdate]
  announcements : Array[(String, @ui.Politeness)]
}

///|
fn a11y_observe(window : @ui.Window) -> (A11yLog, @ui.Subscription) {
  let log : A11yLog = { updates: [], announcements: [], }
  let sub = window.observe_accessibility(event => {
    match event {
      Tree(update) => log.updates.push(update)
      Announcement(text, politeness) =>
        log.announcements.push((text, politeness))
    }
  })
  (log, sub)
}

///|
/// 窗口最近一帧里角色是 `role`、名字是 `name` 的节点。
fn a11y_find(
  window : @ui.Window,
  role : @ui.Role,
  name : String,
) -> (@ui.NodeId, @ui.Node)? {
  for entry in window.accessibility_nodes() {
    let (id, node) = entry
    if node.role() == role &&
      (node.label() == Some(name) || node.value() == Some(name)) &&
      window.accessibility_is_reachable(id) {
      return Some(entry)
    }
  }
  None
}

///|
fn a11y_ids(update : @ui.TreeUpdate) -> Array[@ui.NodeId] {
  update.nodes().map(n => n.id())
}

///|
test "没有订阅时不生成语义：计数保持为零，订阅后才开始" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = Ref(0)
  let build = () => {
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("save")
      .on_click((_, _, _) => clicks.val += 1)
      .child("保存"),
    )
    .child("说明")
  }
  for _ in 0..<3 {
    window.refresh()
    a11y_draw(window, build())
  }
  assert_eq(window.accessibility_stats(), {
    frames: 0,
    recorded: 0,
    nodes_built: 0,
    updates: 0,
  })
  assert_false(window.accessibility_active())
  assert_eq(window.accessibility_nodes().length(), 0)
  let (log, sub) = a11y_observe(window)
  assert_true(window.accessibility_active())
  a11y_draw(window, build())
  let stats = window.accessibility_stats()
  assert_true(stats.frames == 1 && stats.recorded > 0 && stats.nodes_built > 0)
  assert_eq(log.updates.length(), 1)
  // 取消订阅后语义数据释放，之后的帧不再生成
  sub.unsubscribe()
  assert_false(window.accessibility_active())
  assert_eq(window.accessibility_nodes().length(), 0)
  for _ in 0..<3 {
    window.refresh()
    a11y_draw(window, build())
  }
  assert_eq(window.accessibility_stats(), stats)
  assert_eq(log.updates.length(), 1)
}

///|
test "自动推导：on_click 加 id 的元素是按钮，名字取里面的文字" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = Ref(0)
  let (log, _) = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("save")
      .w(80.0)
      .h(30.0)
      .on_click((_, _, _) => clicks.val += 1)
      .child("保存"),
    )
    .child(@ui.div().child("普通说明")),
  )
  guard a11y_find(window, Button, "保存") is Some((_, button)) else {
    fail("没有找到名为“保存”的按钮")
  }
  assert_true(button.supports_action(@ui.AccessAction::Click))
  assert_false(button.supports_action(@ui.AccessAction::Focus))
  // 按钮里的文字并进了名字，不再单独出现；按钮外的文字是静态文字
  let labels = window
    .accessibility_nodes()
    .filter(e => e.1.role() == Label)
    .map(e => e.1.value())
  assert_eq(labels, [Some("普通说明")])
  // 没有语义的容器不出现：根节点下是按钮和文字
  assert_eq(window.accessibility_nodes().length(), 3)
  // 树更新里带着树信息，根是窗口
  assert_true(log.updates[0].tree() is Some(_))
  let root = window.accessibility_node(window.accessibility_root()).unwrap()
  assert_eq(root.role(), Window)
  assert_eq(root.children().length(), 2)
}

///|
test "track_focus 的元素有聚焦动作，焦点出现在树更新里" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let handle = app.focus_handle().tab_stop(true)
  let (log, _) = a11y_observe(window)
  let build = () => {
    @ui.div()
    .size_full()
    .child(
      @ui.div().id("name").size(50.0).track_focus(handle).a11y_role(TextInput),
    )
  }
  a11y_draw(window, build())
  let (id, node) = a11y_find(window, TextInput, "").unwrap_or_else(() => {
    let nodes = window
      .accessibility_nodes()
      .filter(e => e.1.role() == TextInput)
    nodes[0]
  })
  assert_true(node.supports_action(@ui.AccessAction::Focus))
  assert_eq(window.accessibility_focus(), window.accessibility_root())
  // 读屏发来聚焦：走焦点句柄，下一帧的更新里焦点是这个节点
  assert_true(window.perform_accessibility_action(id, @ui.AccessAction::Focus))
  assert_eq(window.focused_id(), Some(handle.id()))
  a11y_draw(window, build())
  assert_eq(window.accessibility_focus(), id)
  assert_eq(log.updates[log.updates.length() - 1].focus(), id)
  // 键盘把焦点移走（失去焦点）后，下一帧的更新里焦点回到根节点
  window.blur()
  a11y_draw(window, build())
  assert_eq(window.accessibility_focus(), window.accessibility_root())
}

///|
test "显式语义：角色、名称、值、状态和范围都进节点" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("volume")
      .size(100.0)
      .a11y_role(Slider)
      .a11y_label("音量")
      .a11y_value("30%")
      .a11y_range(30.0, min=0.0, max=100.0, step=10.0)
      .a11y_orientation(Horizontal)
      .a11y_hint("左右滑动调节"),
    )
    .child(
      @ui.div()
      .id("notify")
      .size(40.0)
      .a11y_role(Switch)
      .a11y_label("通知")
      .a11y_checked(true)
      .a11y_disabled()
      .a11y_description("接收新消息提醒"),
    )
    .child(@ui.div().size(20.0).a11y_heading(2).a11y_label("设置"))
    .child(
      @ui.div()
      .id("status")
      .size(20.0)
      .a11y_role(Status)
      .a11y_label("已保存")
      .a11y_live(Polite)
      .a11y_busy(),
    ),
  )
  guard a11y_find(window, Slider, "音量") is Some((_, slider)) else {
    fail("没有滑块")
  }
  assert_eq(slider.value(), Some("30%"))
  assert_eq(slider.numeric_value(), Some(30.0))
  assert_eq(slider.min_numeric_value(), Some(0.0))
  assert_eq(slider.max_numeric_value(), Some(100.0))
  assert_eq(slider.numeric_value_step(), Some(10.0))
  assert_eq(slider.tooltip(), Some("左右滑动调节"))
  assert_eq(slider.orientation(), Some(Horizontal))
  guard a11y_find(window, Switch, "通知") is Some((_, switch_)) else {
    fail("没有开关")
  }
  assert_eq(switch_.toggled(), Some(True))
  assert_true(switch_.is_disabled())
  assert_eq(switch_.description(), Some("接收新消息提醒"))
  guard a11y_find(window, Heading, "设置") is Some((_, heading)) else {
    fail("没有标题")
  }
  assert_eq(heading.level(), Some(2))
  guard a11y_find(window, Status, "已保存") is Some((_, status)) else {
    fail("没有状态")
  }
  assert_eq(status.live(), Some(Polite))
  assert_true(status.is_busy())
}

///|
test "增量更新：没变化的帧不回调，只发变化的节点" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (log, _) = a11y_observe(window)
  let title = Ref("一")
  let build = () => {
    @ui.div()
    .size_full()
    .child(@ui.div().id("a").size(50.0).a11y_role(Group).a11y_label(title.val))
    .child(@ui.div().id("b").size(50.0).a11y_role(Group).a11y_label("固定"))
  }
  a11y_draw(window, build())
  assert_eq(log.updates.length(), 1)
  // 3 个节点：根、a、b
  assert_eq(log.updates[0].nodes().length(), 3)
  // 画同样的内容：没有变化，不回调
  window.refresh()
  a11y_draw(window, build())
  assert_eq(log.updates.length(), 1)
  // 只改 a 的名字：更新里只有 a，且没有树信息
  let (a, _) = a11y_find(window, Group, "一").unwrap()
  title.val = "二"
  a11y_draw(window, build())
  assert_eq(log.updates.length(), 2)
  assert_eq(a11y_ids(log.updates[1]), [a])
  assert_true(log.updates[1].tree() is None)
  // 新增一个节点：新节点和它的父节点（子节点列表变了）在更新里
  a11y_draw(
    window,
    build().child(
      @ui.div().id("c").size(50.0).a11y_role(Group).a11y_label("新"),
    ),
  )
  assert_eq(log.updates.length(), 3)
  let (c, _) = a11y_find(window, Group, "新").unwrap()
  let ids = a11y_ids(log.updates[2])
  assert_eq(ids.length(), 2)
  assert_true(ids.contains(c) && ids.contains(window.accessibility_root()))
  // 节点编号跨帧稳定：同一个元素编号总是同一个节点
  assert_eq(a11y_find(window, Group, "二").map(e => e.0), Some(a))
}

///|
test "没有 id 的元素也有稳定的编号，同一路径下按出现顺序区分" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let build = (extra : Bool) => {
    let root = @ui.div().size_full().id("list")
    for i in 0..<3 {
      root.child(@ui.div().size(10.0).a11y_role(ListItem).a11y_label("项\{i}"))
      |> ignore
    }
    if extra {
      root.child(
        @ui.div().size(10.0).a11y_role(Button).a11y_label("多出来的"),
      )
      |> ignore
    }
    root
  }
  a11y_draw(window, build(false))
  let before = [0, 1, 2].map(i => {
    a11y_find(window, ListItem, "项\{i}").unwrap().0
  })
  assert_eq(before.length(), 3)
  assert_true(before[0] != before[1] && before[1] != before[2])
  // 末尾多一个不同角色的节点：原来的节点编号不变
  window.refresh()
  a11y_draw(window, build(true))
  let after = [0, 1, 2].map(i => {
    a11y_find(window, ListItem, "项\{i}").unwrap().0
  })
  assert_eq(after, before)
}

///|
test "名字来自内容：按钮、标题、链接合并文字，容器里的文字单独成节点" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("buy")
      .size(100.0)
      .on_click((_, _, _) => ())
      .child(@ui.div().child("立即"))
      .child("购买"),
    )
    .child(
      @ui.div()
      .a11y_role(Group)
      .a11y_label("卡片")
      .size(50.0)
      .child("标题")
      .child("正文"),
    ),
  )
  assert_true(a11y_find(window, Button, "立即 购买") is Some(_))
  // 分组不是“名字来自内容”的角色：里面的文字保持独立
  guard a11y_find(window, Group, "卡片") is Some((_, group)) else {
    fail("没有分组")
  }
  assert_eq(group.children().length(), 2)
}

///|
test "合并子树：一张卡片合成一个可点的节点，排除的子树不出现" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let clicks = Ref(0)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("card")
      .size(100.0)
      .a11y_role(Group)
      .a11y_merge_descendants()
      .child("标题")
      .child("副标题")
      .child(
        @ui.div().id("buy").size(20.0).on_click((_, _, _) => clicks.val += 1),
      ),
    )
    .child(
      @ui.div()
      .id("deco")
      .size(40.0)
      .a11y_exclude()
      .child(@ui.div().id("inner").size(10.0).on_click((_, _, _) => ())),
    ),
  )
  guard a11y_find(window, Group, "标题 副标题") is Some((card, node)) else {
    fail("没有合并后的卡片")
  }
  assert_eq(node.children().length(), 0)
  // 里面的点击动作交给了合并后的节点
  assert_true(node.supports_action(@ui.AccessAction::Click))
  assert_true(
    window.perform_accessibility_action(card, @ui.AccessAction::Click),
  )
  assert_eq(clicks.val, 1)
  // 排除的子树里的按钮不在树里：根节点下只有卡片
  let root = window.accessibility_node(window.accessibility_root()).unwrap()
  assert_eq(root.children(), [card])
}

///|
test "合并子树：里面获得焦点时树的焦点是合并后的节点，读屏聚焦它就聚焦里面第一个能停靠的元素" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let anchor = app.focus_handle()
  let first = app.focus_handle().tab_stop(true)
  let second = app.focus_handle().tab_stop(true)
  let _ = a11y_observe(window)
  let draw = () => {
    window.refresh()
    a11y_draw(
      window,
      @ui.div()
      .size_full()
      .child(
        @ui.div()
        .id("trigger")
        .size(100.0)
        .a11y_role(Button)
        .a11y_merge_descendants()
        .child("更多")
        .child(@ui.div().size(1.0).track_focus(anchor))
        .child(@ui.div().size(20.0).track_focus(first))
        .child(@ui.div().size(20.0).track_focus(second)),
      ),
    )
  }
  draw()
  guard a11y_find(window, Button, "更多") is Some((id, node)) else {
    fail("没有合并后的按钮")
  }
  assert_true(node.supports_action(@ui.AccessAction::Focus))
  assert_true(window.perform_accessibility_action(id, @ui.AccessAction::Focus))
  assert_true(first.is_focused(window))
  for handle in [first, second, anchor] {
    handle.focus(window)
    draw()
    assert_eq(window.accessibility_focus(), id)
  }
}

///|
test "labelled_by 在同一棵子树里按元素编号找最近的同名元素" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let field = (name : String) => {
    @ui.div()
    .id("field-" + name)
    .child(@ui.div().id("caption").a11y_role(Label).size(10.0).child(name))
    .child(
      @ui.div()
      .id("input")
      .size(10.0)
      .a11y_role(TextInput)
      .a11y_labelled_by(["caption"]),
    )
  }
  a11y_draw(
    window,
    @ui.div().size_full().child(field("邮箱")).child(field("电话")),
  )
  let inputs = window.accessibility_nodes().filter(e => e.1.role() == TextInput)
  assert_eq(inputs.length(), 2)
  let caption_of = (node : @ui.Node) => {
    let target = node.labelled_by()[0]
    window.accessibility_node(target).unwrap().value()
  }
  assert_eq(caption_of(inputs[0].1), Some("邮箱"))
  assert_eq(caption_of(inputs[1].1), Some("电话"))
}

///|
/// 一个必填、校验没通过的字段：标签“邮箱”、说明“格式不对”，中间是 `controls`。
fn invalid_field(controls : Array[@ui.Div]) -> @ui.Div {
  @ui.div()
  .size_full()
  .child(
    @ui.div()
    .id("field")
    .a11y_role(Group)
    .a11y_field()
    .a11y_labelled_by(["caption"])
    .a11y_described_by(["note"])
    .a11y_required()
    .a11y_invalid()
    .child(@ui.div().id("caption").a11y_role(Label).child("邮箱"))
    .children(controls)
    .child(@ui.div().id("note").a11y_role(Label).child("格式不对")),
  )
}

///|
/// 引用的节点的文字。
fn a11y_texts(window : @ui.Window, ids : Array[@ui.NodeId]) -> Array[String] {
  ids.map(id => window.accessibility_node(id).unwrap().value().unwrap_or(""))
}

///|
/// `invalid_field(controls)` 画一帧后的节点。
fn field_nodes(controls : Array[@ui.Div]) -> (@ui.Window, Array[@ui.Node]) {
  let window = @ui.Window::new(@ui.App::new())
  let _ = a11y_observe(window)
  a11y_draw(window, invalid_field(controls))
  (window, window.accessibility_nodes().map(e => e.1))
}

///|
test "字段：唯一的输入框没有名字时，名字、必填、无效和说明都由它报，外框不再重复" {
  let control = @ui.div().id("input").a11y_role(EmailInput)
  let (window, nodes) = field_nodes([control])
  let input = nodes.filter(n => n.role() == EmailInput)[0]
  assert_eq(a11y_texts(window, input.labelled_by()), ["邮箱"])
  assert_eq(a11y_texts(window, input.described_by()), ["格式不对"])
  assert_true(input.is_required())
  assert_eq(input.invalid(), Some(True))
  assert_true(nodes.iter().all(n => n.role() != Group))
  assert_eq(nodes.iter().filter(n => n.is_required()).count(), 1)
  assert_eq(nodes.iter().filter(n => n.invalid() is Some(_)).count(), 1)
}

///|
test "字段：控件自己引用了同一个标签、自己有说明时，名字不读两遍，两条说明都在" {
  let (window, nodes) = field_nodes([
    @ui.div().id("hint").a11y_role(Label).child("工作邮箱"),
    @ui.div()
    .id("input")
    .a11y_role(TextInput)
    .a11y_labelled_by(["caption"])
    .a11y_described_by(["hint"]),
  ])
  let input = nodes.filter(n => n.role() == TextInput)[0]
  assert_eq(a11y_texts(window, input.labelled_by()), ["邮箱"])
  assert_eq(a11y_texts(window, input.described_by()), [
    "工作邮箱", "格式不对",
  ])
  assert_true(nodes.iter().all(n => n.role() != Group))
}

///|
test "字段：复选框有自己的文字时保留自己的名字，外框仍是以标签命名的组，状态只由复选框报" {
  let (window, nodes) = field_nodes([
    @ui.div().id("agree").a11y_role(CheckBox).child("我同意"),
  ])
  let box = nodes.filter(n => n.role() == CheckBox)[0]
  assert_eq(box.label(), Some("我同意"))
  assert_eq(box.labelled_by().length(), 0)
  assert_eq(a11y_texts(window, box.described_by()), ["格式不对"])
  assert_true(box.is_required() && box.invalid() is Some(True))
  let group = nodes.filter(n => n.role() == Group)[0]
  assert_eq(a11y_texts(window, group.labelled_by()), ["邮箱"])
  assert_false(group.is_required())
  assert_eq(group.invalid(), None)
  assert_eq(group.described_by().length(), 0)
}

///|
test "字段：多个控件各自报状态，单选组只算最外层，里面嵌套的字段不受影响" {
  let (window, nodes) = field_nodes([
    @ui.div().id("area").a11y_role(TextInput).a11y_label("区号"),
    @ui.div().id("number").a11y_role(TextInput),
    @ui.div()
    .id("kind")
    .a11y_role(RadioGroup)
    .a11y_label("类型")
    .child(@ui.div().id("home").a11y_role(RadioButton).child("住宅")),
    @ui.div()
    .id("inner")
    .a11y_field()
    .a11y_label("备注")
    .child(@ui.div().id("memo").a11y_role(MultilineTextInput)),
  ])
  let inputs = nodes.filter(n => n.role() == TextInput)
  assert_eq(inputs[0].label(), Some("区号"))
  assert_eq(inputs[0].labelled_by().length(), 0)
  assert_eq(a11y_texts(window, inputs[1].labelled_by()), ["邮箱"])
  let kind = nodes.filter(n => n.role() == RadioGroup)[0]
  for control in [..inputs, kind] {
    assert_true(control.is_required() && control.invalid() is Some(True))
  }
  let home = nodes.filter(n => n.role() == RadioButton)[0]
  assert_false(home.is_required())
  let memo = nodes.filter(n => n.role() == MultilineTextInput)[0]
  assert_eq(memo.label(), Some("备注"))
  assert_false(memo.is_required())
  let group = nodes.filter(n => n.role() == Group)[0]
  assert_eq(a11y_texts(window, group.labelled_by()), ["邮箱"])
}

///|
test "字段：里面没有控件时，名字、状态和说明都留在外框上" {
  let (window, nodes) = field_nodes([@ui.div().id("pick").child("自绘内容")])
  let group = nodes.filter(n => n.role() == Group)[0]
  assert_eq(a11y_texts(window, group.labelled_by()), ["邮箱"])
  assert_eq(a11y_texts(window, group.described_by()), ["格式不对"])
  assert_true(group.is_required() && group.invalid() is Some(True))
}

///|
/// 字段里的控件在缓存视图里，字段的校验结果由外层决定。
struct CachedField {
  invalid : Ref[Bool]
  control : @ui.Entity[CachedControl]
}

///|
struct CachedControl {
  renders : Ref[Int32]
}

///|
impl @ui.Render for CachedControl with fn render(self, _window, _cx) {
  self.renders.val += 1
  @ui.div().id("input").size_full().a11y_role(TextInput).into_any()
}

///|
impl @ui.Render for CachedField with fn render(self, _window, _cx) {
  let field = @ui.div().id("field").a11y_field().a11y_label("邮箱")
  if self.invalid.val {
    field.a11y_invalid() |> ignore
  }
  field
  .size_full()
  .child(@ui.cached_view(self.control, @ui.div().w(200.0).h(100.0).style()))
  .into_any()
}

///|
test "字段：控件在缓存视图里没有重画，字段的校验结果变了它的状态也跟着变" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let renders = Ref(0)
  let invalid = Ref(false)
  let control = app.new_entity(_ => CachedControl::{ renders, })
  let root = app.new_entity(_ => CachedField::{ invalid, control, })
  window.set_root(root)
  let (log, _) = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let state = () => {
    a11y_find(window, TextInput, "邮箱").map(e => e.1.invalid())
  }
  assert_eq(state(), Some(None))
  let updates = log.updates.length()
  invalid.val = true
  root.notify(app)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 1)
  assert_eq(state(), Some(Some(True)))
  assert_eq(log.updates.length(), updates + 1)
}

///|
test "变换后的边界：节点的边界是窗口逻辑坐标里的包围盒" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("plain")
      .absolute()
      .left(10.0)
      .top(20.0)
      .size(100.0)
      .a11y_role(Group)
      .a11y_label("平移前"),
    )
    .child(
      @ui.div()
      .id("moved")
      .absolute()
      .left(200.0)
      .top(100.0)
      .w(100.0)
      .h(50.0)
      .scale(2.0)
      .a11y_role(Group)
      .a11y_label("放大后")
      .child(
        @ui.div().id("child").size(10.0).a11y_role(Button).a11y_label("里面"),
      ),
    ),
  )
  guard a11y_find(window, Group, "平移前") is Some((_, plain)) else {
    fail("没有平移前")
  }
  assert_eq(plain.bounds(), Some(@ui.Rect(10.0, 20.0, 110.0, 120.0)))
  // 以中心 (250, 125) 放大两倍：宽 200，高 100
  guard a11y_find(window, Group, "放大后") is Some((_, scaled)) else {
    fail("没有放大后")
  }
  assert_eq(scaled.bounds(), Some(@ui.Rect(150.0, 75.0, 350.0, 175.0)))
  // 子元素跟着祖先的变换
  guard a11y_find(window, Button, "里面") is Some((_, inner)) else {
    fail("没有里面")
  }
  let r = inner.bounds().unwrap()
  assert_eq(r.x1 - r.x0, 20.0)
  assert_eq(r.y1 - r.y0, 20.0)
}

///|
test "遮挡：occlude 的上层完整盖住的节点读屏够不着，露出一部分的仍可达" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let build = (covered : Bool) => {
    let root = @ui.div().size_full()
    root
    .child(
      @ui.div()
      .id("under")
      .absolute()
      .left(10.0)
      .top(10.0)
      .size(50.0)
      .a11y_role(Button)
      .a11y_label("下面"),
    )
    .child(
      @ui.div()
      .id("edge")
      .absolute()
      .left(190.0)
      .top(10.0)
      .size(50.0)
      .a11y_role(Button)
      .a11y_label("边上"),
    )
    |> ignore
    if covered {
      root.child(
        @ui.div()
        .id("scrim")
        .absolute()
        .left(0.0)
        .top(0.0)
        .w(200.0)
        .h(100.0)
        .occlude()
        .child(
          @ui.div().id("top").size(30.0).a11y_role(Button).a11y_label("上面"),
        ),
      )
      |> ignore
    }
    root
  }
  a11y_draw(window, build(false))
  let (under, _) = a11y_find(window, Button, "下面").unwrap()
  assert_true(window.accessibility_is_reachable(under))
  a11y_draw(window, build(true))
  // “下面”被完整盖住；“边上”只被盖了一半；“上面”在遮挡层里面
  assert_true(a11y_find(window, Button, "下面") is None)
  assert_false(window.accessibility_is_reachable(under))
  assert_true(a11y_find(window, Button, "边上") is Some(_))
  assert_true(a11y_find(window, Button, "上面") is Some(_))
  // 被盖住的节点带着隐藏标记留在树里，动作也不能执行
  assert_true(window.accessibility_node(under).unwrap().is_hidden())
  assert_false(
    window.perform_accessibility_action(under, @ui.AccessAction::Click),
  )
}

///|
test "模态层：推迟绘制的对话框盖住的节点都隐藏，更上层的弹层仍可达" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let dismissed = Ref(0)
  let build = (dialog : Bool) => {
    let root = @ui.div()
      .size_full()
      .child(
        @ui.div()
        .id("main")
        .size(60.0)
        .a11y_role(Button)
        .a11y_label("主界面"),
      )
    if dialog {
      root
      .child(
        @ui.deferred(
          @ui.div()
          .id("dialog")
          .absolute()
          .left(100.0)
          .top(50.0)
          .size(100.0)
          .a11y_role(Dialog)
          .a11y_label("确认")
          .a11y_modal()
          .a11y_on_dismiss((_, _) => dismissed.val += 1)
          .child(
            @ui.div().id("ok").size(30.0).a11y_role(Button).a11y_label("好"),
          ),
        ),
      )
      .child(
        @ui.deferred(
          @ui.div()
          .id("tip")
          .absolute()
          .left(300.0)
          .top(10.0)
          .size(20.0)
          .a11y_role(Tooltip)
          .a11y_label("提示"),
        ).with_priority(5),
      )
      |> ignore
    }
    root
  }
  a11y_draw(window, build(false))
  assert_true(a11y_find(window, Button, "主界面") is Some(_))
  a11y_draw(window, build(true))
  assert_true(a11y_find(window, Button, "主界面") is None)
  assert_true(a11y_find(window, Dialog, "确认") is Some(_))
  assert_true(a11y_find(window, Button, "好") is Some(_))
  assert_true(a11y_find(window, Tooltip, "提示") is Some(_))
  // 弹层按绘制顺序排在根节点的后面：主界面、对话框、提示
  let root = window.accessibility_node(window.accessibility_root()).unwrap()
  let labels = root
    .children()
    .map(id => window.accessibility_node(id).unwrap().label())
  assert_eq(labels, [Some("主界面"), Some("确认"), Some("提示")])
  // 对话框声明了关闭：窗口级的“关闭”找到它
  assert_true(window.dismiss_accessibility())
  assert_eq(dismissed.val, 1)
}

///|
test "缓存视图：没变化时沿用语义，里面状态变了才更新" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let renders = Ref(0)
  let label = Ref("计数 0")
  let cached = app.new_entity(_ => CachedPanel::{ renders, label, })
  let root = app.new_entity(_ => CachedHost::{ cached, })
  window.set_root(root)
  let (log, _) = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 1)
  assert_true(a11y_find(window, Button, "计数 0") is Some(_))
  let first = log.updates.length()
  // 根视图重画，缓存视图沿用：不再 render，语义树照旧，没有新的更新
  root.notify(app)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 1)
  assert_true(a11y_find(window, Button, "计数 0") is Some(_))
  assert_eq(log.updates.length(), first)
  // 缓存视图自己变了：重画，名字更新，更新里只有那个按钮
  label.val = "计数 1"
  cached.notify(app)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 2)
  assert_true(a11y_find(window, Button, "计数 1") is Some(_))
  assert_eq(log.updates.length(), first + 1)
  assert_eq(log.updates[first].nodes().length(), 1)
}

///|
struct CachedPanel {
  renders : Ref[Int32]
  label : Ref[String]
}

///|
impl @ui.Render for CachedPanel with fn render(self, _window, _cx) {
  self.renders.val += 1
  @ui.div()
  .size_full()
  .child(
    @ui.div()
    .id("counter")
    .size(80.0)
    .on_click((_, _, _) => ())
    .child(self.label.val),
  )
  .into_any()
}

///|
struct CachedHost {
  cached : @ui.Entity[CachedPanel]
}

///|
impl @ui.Render for CachedHost with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .child(@ui.cached_view(self.cached, @ui.div().w(200.0).h(100.0).style()))
  .into_any()
}

///|
test "缓存视图重放：节点编号和上一次重画时相同，缓存视图外的节点序号不被打乱" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let renders = Ref(0)
  let label = Ref("甲")
  let cached = app.new_entity(_ => CachedPanel::{ renders, label, })
  let root = app.new_entity(_ => CachedSiblings::{ cached, })
  window.set_root(root)
  let _ = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let ids = window.accessibility_nodes().map(e => e.0)
  root.notify(app)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 1)
  assert_eq(window.accessibility_nodes().map(e => e.0), ids)
  // 整窗刷新（缓存全部失效）重画出同一棵树
  window.refresh()
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(renders.val, 2)
  assert_eq(window.accessibility_nodes().map(e => e.0), ids)
}

///|
struct CachedSiblings {
  cached : @ui.Entity[CachedPanel]
}

///|
impl @ui.Render for CachedSiblings with fn render(self, _window, _cx) {
  @ui.div()
  .size_full()
  .child(@ui.div().size(10.0).a11y_role(Group).a11y_label("前"))
  .child(@ui.cached_view(self.cached, @ui.div().w(200.0).h(100.0).style()))
  .child(@ui.div().size(10.0).a11y_role(Group).a11y_label("后"))
  .into_any()
}

///|
test "动作走元素登记的回调：点击、增减、设值、展开、自定义动作" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let log : Array[String] = []
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("btn")
      .absolute()
      .left(20.0)
      .top(40.0)
      .w(100.0)
      .h(30.0)
      .on_click((e, _, _) => log.push("click@\{e.position.x},\{e.position.y}"))
      .child("提交"),
    )
    .child(
      @ui.div()
      .id("slider")
      .size(10.0)
      .a11y_role(Slider)
      .a11y_label("音量")
      .a11y_on_increment((_, _) => log.push("inc"))
      .a11y_on_decrement((_, _) => log.push("dec"))
      .a11y_on_set_numeric_value((v, _, _) => log.push("set \{v}")),
    )
    .child(
      @ui.div()
      .id("menu")
      .size(10.0)
      .a11y_role(Button)
      .a11y_label("更多")
      .a11y_expanded(false)
      .a11y_on_expand((_, _) => log.push("expand"))
      .a11y_on_custom_action(7, "归档", (_, _, _) => log.push("archive")),
    ),
  )
  let (button, _) = a11y_find(window, Button, "提交").unwrap()
  let (slider, node) = a11y_find(window, Slider, "音量").unwrap()
  let (menu, menu_node) = a11y_find(window, Button, "更多").unwrap()
  assert_true(
    window.perform_accessibility_action(button, @ui.AccessAction::Click),
  )
  // 点击落在元素中心
  assert_eq(log, ["click@70,55"])
  assert_true(node.supports_action(@ui.AccessAction::Increment))
  assert_true(
    window.perform_accessibility_action(slider, @ui.AccessAction::Increment),
  )
  assert_true(
    window.perform_accessibility_action(slider, @ui.AccessAction::Decrement),
  )
  assert_true(
    window.perform_accessibility_action(
      slider,
      @ui.AccessAction::SetValue,
      data=NumericValue(42.0),
    ),
  )
  assert_true(
    window.perform_accessibility_action(menu, @ui.AccessAction::Expand),
  )
  assert_true(menu_node.supports_action(@ui.AccessAction::CustomAction))
  assert_eq(menu_node.custom_actions().map(a => a.description), ["归档"])
  assert_true(
    window.perform_accessibility_action(
      menu,
      @ui.AccessAction::CustomAction,
      data=CustomAction(7),
    ),
  )
  assert_eq(log, ["click@70,55", "inc", "dec", "set 42", "expand", "archive"])
  // 没有登记的动作：不处理
  assert_false(
    window.perform_accessibility_action(slider, @ui.AccessAction::Expand),
  )
  assert_false(
    window.perform_accessibility_action(menu, @ui.AccessAction::Increment),
  )
  // 不存在的节点
  assert_false(
    window.perform_accessibility_action(
      @ui.NodeId::from_u64(12345UL),
      @ui.AccessAction::Click,
    ),
  )
}

///|
test "动作改了视图的状态后窗口照常重绘，下一帧的名字是新的" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let counter = app.new_entity(_ => A11yCounter::{ count: 0, })
  window.set_root(counter)
  let (log, _) = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let (button, _) = a11y_find(window, Button, "加一").unwrap()
  let (_, text) = a11y_find(window, Label, "0").unwrap()
  assert_eq(text.role(), Label)
  assert_true(
    window.perform_accessibility_action(button, @ui.AccessAction::Click),
  )
  assert_true(window.is_dirty())
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_eq(counter.read(app).count, 1)
  assert_true(a11y_find(window, Label, "1") is Some(_))
  // 节点编号不变：同一个按钮
  assert_eq(a11y_find(window, Button, "加一").map(e => e.0), Some(button))
  assert_eq(log.updates.length(), 2)
  // 第二个更新只有计数文字的节点
  assert_eq(log.updates[1].nodes().length(), 1)
}

///|
struct A11yCounter {
  mut count : Int32
}

///|
impl @ui.Render for A11yCounter with fn render(self, _window, cx) {
  @ui.div()
  .size_full()
  .child("\{self.count}")
  .child(
    @ui.div()
    .id("inc")
    .size(60.0)
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.count += 1
        cx.notify()
      }),
    )
    .child("加一"),
  )
  .into_any()
}

///|
test "滚动容器报告范围和滚动动作，滚动到可见改的是滚动句柄" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let scroll = @ui.ScrollHandle::new()
  let _ = a11y_observe(window)
  let build = () => {
    let list = @ui.div().id("list").w(200.0).h(100.0).overflow_y_scroll(scroll)
    for i in 0..<10 {
      list.child(
        @ui.div()
        .id("row-\{i}")
        .h(40.0)
        .a11y_role(ListItem)
        .a11y_label("行\{i}"),
      )
      |> ignore
    }
    @ui.div().size_full().child(list)
  }
  a11y_draw(window, build())
  a11y_draw(window, build())
  let view = window.accessibility_nodes().filter(e => e.1.role() == ScrollView)
  assert_eq(view.length(), 1)
  let (view_id, view_node) = view[0]
  assert_eq(view_node.scroll_y(), Some(0.0))
  assert_eq(view_node.scroll_y_max(), Some(300.0))
  assert_true(view_node.supports_action(@ui.AccessAction::ScrollDown))
  assert_false(view_node.supports_action(@ui.AccessAction::ScrollUp))
  assert_true(view_node.clips_children())
  // 滚一页：滚动句柄跟着动，下一帧节点的偏移更新
  assert_true(
    window.perform_accessibility_action(
      view_id,
      @ui.AccessAction::ScrollDown,
      data=ScrollUnit(Page),
    ),
  )
  assert_eq(scroll.offset(), 90.0)
  a11y_draw(window, build())
  let view_node = window.accessibility_node(view_id).unwrap()
  assert_eq(view_node.scroll_y(), Some(90.0))
  assert_true(view_node.supports_action(@ui.AccessAction::ScrollUp))
  // 滚动到可见：最后一行本来在窗口外，读屏要它可见
  let (last, last_node) = a11y_find(window, ListItem, "行9").unwrap()
  assert_true(last_node.supports_action(@ui.AccessAction::ScrollIntoView))
  assert_true(
    window.perform_accessibility_action(last, @ui.AccessAction::ScrollIntoView),
  )
  a11y_draw(window, build())
  assert_eq(scroll.offset(), 300.0)
  let rect = window.accessibility_node(last).unwrap().bounds().unwrap()
  assert_true(rect.y1 <= 100.0 && rect.y0 >= 0.0)
}

///|
test "文本框：值和选区进树，设值、改选区走输入框自己的编辑路径" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => @ui.TextInput::new(cx, placeholder="姓名"))
  window.set_root(app.new_entity(_ => A11yForm::{ input, }))
  let _ = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let nodes = window.accessibility_nodes().filter(e => e.1.role() == TextInput)
  assert_eq(nodes.length(), 1)
  let (id, node) = nodes[0]
  assert_eq(node.value(), Some(""))
  assert_eq(node.placeholder(), Some("姓名"))
  assert_true(node.supports_action(@ui.AccessAction::SetValue))
  assert_true(node.supports_action(@ui.AccessAction::Focus))
  // 读屏设值，选区在末尾
  assert_true(
    window.perform_accessibility_action(
      id,
      @ui.AccessAction::SetValue,
      data=Value("张三丰"),
    ),
  )
  assert_eq(input.read(app).text(), "张三丰")
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let node = window.accessibility_node(id).unwrap()
  assert_eq(node.value(), Some("张三丰"))
  assert_eq(node.placeholder(), None)
  let selection = node.text_selection().unwrap()
  assert_eq(selection.anchor.character_index, 3)
  assert_eq(selection.focus.character_index, 3)
  // 文字在 TextRun 子节点里，每个字三个字节
  let run = window.accessibility_node(node.children()[0]).unwrap()
  assert_eq(run.role(), TextRun)
  assert_eq(run.value(), Some("张三丰"))
  assert_eq(run.character_lengths(), [3, 3, 3])
  // 读屏把选区改成前两个字
  assert_true(
    window.perform_accessibility_action(
      id,
      @ui.AccessAction::SetTextSelection,
      data=SetTextSelection(
        @ui.TextSelection(
          @ui.TextPosition(node.children()[0], 0),
          @ui.TextPosition(node.children()[0], 2),
        ),
      ),
    ),
  )
  assert_eq(input.read(app).selected_range(), (0, 2))
}

///|
struct A11yForm {
  input : @ui.Entity[@ui.TextInput]
}

///|
impl @ui.Render for A11yForm with fn render(self, _window, _cx) {
  @ui.div().w(300.0).child(self.input).into_any()
}

///|
test "密码框：原文不进语义树的任何节点属性" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let input = app.new_entity(cx => {
    @ui.TextInput::new(cx, placeholder="密码", keyboard_type=Password)
  })
  window.set_root(app.new_entity(_ => A11yForm::{ input, }))
  let (log, _) = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let (id, _) = window
    .accessibility_nodes()
    .filter(e => e.1.role() == PasswordInput)[0]
  assert_true(
    window.perform_accessibility_action(
      id,
      @ui.AccessAction::SetValue,
      data=Value("hunter2密码"),
    ),
  )
  assert_eq(input.read(app).text(), "hunter2密码")
  window.render_root(400.0, 300.0, 1.0) |> ignore
  let node = window.accessibility_node(id).unwrap()
  assert_eq(node.role(), PasswordInput)
  assert_eq(node.value(), Some("•••••••••"))
  // 整棵树、每次更新、节点的全部属性里都没有原文
  for update in log.updates {
    let json = update.to_json().stringify()
    assert_false(json.contains("hunter"))
  }
  for entry in window.accessibility_nodes() {
    assert_false(entry.1.debug().contains("hunter2"))
  }
  assert_false(
    window.accessibility_tree().to_json().stringify().contains("hunter2"),
  )
  // 选区的坐标是圆点个数
  let selection = node.text_selection().unwrap()
  assert_eq(selection.focus.character_index, 9)
}

///|
test "公告：只有人要语义时才发出，急迫程度随调用" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  window.announce("没人听")
  let (log, sub) = a11y_observe(window)
  window.announce("已保存")
  window.announce("连接断开", politeness=Assertive)
  assert_eq(log.announcements, [
    ("已保存", Polite),
    ("连接断开", Assertive),
  ])
  sub.unsubscribe()
  window.announce("取消订阅之后")
  assert_eq(log.announcements.length(), 2)
}

///|
test "实时区域：打开转公告后，内容变化发出公告，第一帧不发" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  window.set_announce_live_regions(true)
  let (log, _) = a11y_observe(window)
  let message = Ref("")
  let build = () => {
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("toast")
      .size(10.0)
      .a11y_role(Status)
      .a11y_live(Assertive)
      .child(message.val),
    )
  }
  a11y_draw(window, build())
  assert_eq(log.announcements.length(), 0)
  message.val = "上传完成"
  a11y_draw(window, build())
  assert_eq(log.announcements, [("上传完成", Assertive)])
  // 没变的帧不重复公告
  window.refresh()
  a11y_draw(window, build())
  assert_eq(log.announcements.length(), 1)
}

///|
test "占用语义：只查询不订阅，释放后不再生成" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let hold = window.retain_accessibility()
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(@ui.div().size(10.0).a11y_role(Button).a11y_label("按")),
  )
  assert_true(a11y_find(window, Button, "按") is Some(_))
  assert_eq(window.accessibility_tree().nodes().length(), 2)
  assert_eq(window.accessibility_stats().updates, 1)
  hold.unsubscribe()
  assert_eq(window.accessibility_nodes().length(), 0)
}

///|
test "后来订阅的宿主立刻收到一份完整的树" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(@ui.div().size(10.0).a11y_role(Button).a11y_label("按")),
  )
  let (late, _) = a11y_observe(window)
  assert_eq(late.updates.length(), 1)
  assert_true(late.updates[0].tree() is Some(_))
  assert_eq(late.updates[0].nodes().length(), 2)
}

///|
test "图片和图标：描述并进按钮的名字，装饰的不出现，没描述的独立成节点" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let icon = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\"><rect width=\"1\" height=\"1\"/></svg>"
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(
      @ui.div()
      .id("close")
      .size(30.0)
      .on_click((_, _, _) => ())
      .child(@ui.svg(icon).size(16.0).alt("关闭")),
    )
    .child(@ui.svg(icon).size(16.0).decorative())
    .child(@ui.svg(icon).size(16.0)),
  )
  assert_true(a11y_find(window, Button, "关闭") is Some(_))
  let images = window.accessibility_nodes().filter(e => e.1.role() == Image)
  // 只剩没有描述的那个
  assert_eq(images.length(), 1)
  assert_eq(images[0].1.label(), None)
}

///|
test "窗口标题成为根节点的名字，改标题后根节点更新" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (log, _) = a11y_observe(window)
  window.set_title("笔记")
  a11y_draw(window, @ui.div().size_full())
  let root = window.accessibility_node(window.accessibility_root()).unwrap()
  assert_eq(root.label(), Some("笔记"))
  window.set_title("笔记 — 已修改")
  window.refresh()
  a11y_draw(window, @ui.div().size_full())
  assert_eq(
    window.accessibility_node(window.accessibility_root()).unwrap().label(),
    Some("笔记 — 已修改"),
  )
  assert_eq(log.updates.length(), 2)
  assert_eq(a11y_ids(log.updates[1]), [window.accessibility_root()])
}

///|
test "inert 的子树（转场页）不登记语义" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let page = window.inert_element(() => {
    @ui.div()
    .size(50.0)
    .a11y_role(Button)
    .a11y_label("录制中的页面")
    .into_any()
  })
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(page)
    .child(@ui.div().size(50.0).a11y_role(Button).a11y_label("当前页面")),
  )
  assert_true(a11y_find(window, Button, "当前页面") is Some(_))
  assert_true(a11y_find(window, Button, "录制中的页面") is None)
}

///|
test "模态层不隐藏自己的祖先，只隐藏绘制顺序在它下面的兄弟" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .id("page")
    .size_full()
    .a11y_role(Group)
    .a11y_label("页面")
    .child(
      @ui.div().id("behind").size(50.0).a11y_role(Button).a11y_label("底下"),
    )
    .child(
      @ui.div()
      .id("sheet")
      .absolute()
      .size(100.0)
      .a11y_role(Dialog)
      .a11y_label("面板")
      .a11y_modal()
      .child(
        @ui.div().id("in").size(20.0).a11y_role(Button).a11y_label("里面"),
      ),
    )
    .child(
      @ui.div().id("front").size(10.0).a11y_role(Button).a11y_label("上面"),
    ),
  )
  assert_true(a11y_find(window, Group, "页面") is Some(_))
  assert_true(a11y_find(window, Dialog, "面板") is Some(_))
  assert_true(a11y_find(window, Button, "里面") is Some(_))
  // 绘制顺序在模态层后面的兄弟（画在它上面）仍然可达
  assert_true(a11y_find(window, Button, "上面") is Some(_))
  assert_true(a11y_find(window, Button, "底下") is None)
}

///|
struct RecordingProbe {
  seen : Ref[Bool]
}

///|
impl @ui.Render for RecordingProbe with fn render(self, window, _cx) {
  self.seen.val = window.accessibility_recording()
  @ui.div().size_full().into_any()
}

///|
test "accessibility_recording：帧内且有人要时为真，帧外为假" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let seen = Ref(true)
  window.set_root(app.new_entity(_ => RecordingProbe::{ seen, }))
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_false(seen.val)
  let (_, sub) = a11y_observe(window)
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_true(seen.val)
  assert_false(window.accessibility_recording())
  sub.unsubscribe()
  window.refresh()
  window.render_root(400.0, 300.0, 1.0) |> ignore
  assert_false(seen.val)
}

///|
test "销毁窗口：订阅被清掉，语义数据释放" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let (log, _) = a11y_observe(window)
  a11y_draw(
    window,
    @ui.div()
    .size_full()
    .child(@ui.div().size(10.0).a11y_role(Button).a11y_label("按")),
  )
  assert_true(window.accessibility_nodes().length() > 0)
  window.dispose()
  assert_false(window.accessibility_active())
  assert_eq(window.accessibility_nodes().length(), 0)
  assert_eq(log.updates.length(), 1)
}

///|
test "两个同名按钮用 labelled_by 引用时各取最近的说明" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let row = (name : String) => {
    @ui.div()
    .id("row-" + name)
    .child(@ui.div().id("name").a11y_role(Label).size(10.0).child(name))
    .child(
      @ui.div()
      .id("delete")
      .size(10.0)
      .on_click((_, _, _) => ())
      .a11y_labelled_by(["name"])
      .a11y_hint("删除"),
    )
  }
  a11y_draw(window, @ui.div().size_full().child(row("甲")).child(row("乙")))
  let buttons = window.accessibility_nodes().filter(e => e.1.role() == Button)
  assert_eq(buttons.length(), 2)
  let names = buttons.map(e => {
    window.accessibility_node(e.1.labelled_by()[0]).unwrap().value()
  })
  assert_eq(names, [Some("甲"), Some("乙")])
}

///|
test "没有语义的裁剪容器：里面节点的边界收缩到看得见的部分；滚动容器里滚出去的保持原位" {
  let app = @ui.App::new()
  let window = @ui.Window::new(app)
  let _ = a11y_observe(window)
  let scroll = @ui.ScrollHandle::new()
  let button = (name : String) => {
    @ui.div().flex_none().w(80.0).h(20.0).a11y_role(Button).a11y_label(name)
  }
  let build = () => {
    let list = @ui.div().id("list").w(300.0).h(40.0).overflow_y_scroll(scroll)
    for i in 0..<4 {
      list.child(button("行\{i}").w(300.0)) |> ignore
    }
    @ui.div()
    .size_full()
    // 裁剪容器自己不进树，中间隔着一个不裁剪的分组
    .child(
      @ui.div()
      .w(120.0)
      .h(20.0)
      .overflow_hidden()
      .child(
        @ui.div()
        .flex()
        .flex_row()
        .w_full()
        .a11y_role(Group)
        .a11y_label("组")
        .child(button("甲"))
        .child(button("乙"))
        .child(button("丙")),
      ),
    )
    .child(@ui.div().w(200.0).h(40.0).overflow_hidden().child(list))
    .child(button("外面"))
  }
  let rect = (role : @ui.Role, name : String) => {
    let r = a11y_find(window, role, name).unwrap().1.bounds().unwrap()
    (r.x0, r.y0, r.x1, r.y1)
  }
  a11y_draw(window, build())
  a11y_draw(window, build())
  assert_eq(rect(Button, "甲"), (0.0, 0.0, 80.0, 20.0))
  assert_eq(rect(Button, "乙"), (80.0, 0.0, 120.0, 20.0))
  // 整个被裁掉：贴着裁剪边的空矩形
  assert_eq(rect(Button, "丙"), (120.0, 0.0, 120.0, 20.0))
  // 滚动容器收缩到外层的裁剪；里面的行由滚动容器自己裁，读屏还要靠原位置滚过去
  let view = window.accessibility_nodes().filter(e => e.1.role() == ScrollView)[0].1
    .bounds()
    .unwrap()
  assert_eq((view.x0, view.x1), (0.0, 200.0))
  assert_eq(rect(Button, "行3"), (0.0, 80.0, 300.0, 100.0))
  // 裁剪只管自己的子树
  assert_eq(rect(Button, "外面"), (0.0, 60.0, 80.0, 80.0))
}
