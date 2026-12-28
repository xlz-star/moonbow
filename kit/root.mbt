// 窗口根层，对应 gpui-kit 的 `root.rs`（`crates/base` 与 `crates/component`，
// Apache-2.0）：托管对话框的窗口级图层。它包着应用自己的根视图，把对话框
// 画在它上面：
//
// - 对话框栈：`open_dialog` 把构建函数交给根层，它每帧调用构建函数，把栈里
//   的对话框一层层画出来，叠着的向下错开 16 像素，背景遮罩只画一层
// - 焦点：打开时记下焦点所在，关闭时还回去；对话框里的焦点陷阱让 Tab 出不去；
//   焦点丢了（控件被拿掉）就落到离它最近、还在树里的祖先，没有就落回最上面的
//   对话框（`restore_modal_focus`），Escape 才不会失灵
// - 动作的落点：对话框里的按钮从自己的焦点节点向外派发动作，找得到自己所在
//   的那个对话框，见 `DialogAnchor`
// - 退场：关闭的对话框留在栈里播完退场动画再摘掉，期间不接受输入
//
// 用法：
//
// ```
// let app_view = app.new_entity(MyApp::new)
// window.set_root(app.new_entity(_ => @kit.Root::from_view(app_view)))
// // 之后在任何事件回调里
// @kit.open_dialog(window, (dialog, _, _) => dialog.title("你好"))
// ```
//
// gpui-kit 的根层还托管通知、侧边栏和提示气泡，它们是另外的组件，不在这里；
// 根层按“应用内容 + 若干叠在上面的图层”组织，加图层只需要往 `Root::render`
// 的末尾多挂一层。

///|
/// 栈里的一个对话框。
priv struct ActiveDialog {
  /// 窗口里唯一，和它在栈里的位置无关
  id : Int32
  /// 焦点陷阱的容器，跨帧保持不变
  focus : @ui.FocusHandle
  /// 打开它之前持有焦点的元素，关闭时还回去
  mut previous : Int32?
  builder : (Dialog, @ui.Window, @ui.App) -> Dialog
  /// 关闭时有没有退场动画要播：每帧按它的入场方式和主题刷新。`None`、减少
  /// 动态效果、主题时长为 0 时一帧关完
  mut exit_enabled : Bool
  /// 已经关闭，留在栈里等退场播完
  mut closing : Bool
  /// 第一帧之前焦点要挪进里面的一次性安排：0 还没画过，1 第一帧已经安排好，
  /// 2 已经办完或作废（参考实现的 `initial_focus_pending`）
  mut initial_focus_state : Int32
  /// 第一帧画完时才投递的“焦点移进容器”订阅，办完或作废时取消
  mut initial_focus_sub : @ui.Subscription?
}

///|
/// 窗口和它的根层：窗口对象没法存自定义的状态，根层在第一次渲染时登记自己。
priv struct WindowRoot {
  window : @ui.Window
  mut root : @ui.Entity[Root]
}

///|
let window_roots : Array[WindowRoot] = []

///|
fn register_root(window : @ui.Window, root : @ui.Entity[Root]) -> Unit {
  for entry in window_roots {
    if physical_equal(entry.window, window) {
      entry.root = root
      return
    }
  }
  window_roots.push({ window, root, })
}

///|
fn find_root(window : @ui.Window) -> @ui.Entity[Root]? {
  for entry in window_roots {
    if physical_equal(entry.window, window) {
      return Some(entry.root)
    }
  }
  None
}

///|
fn[R] with_root(window : @ui.Window, f : (Root, @ui.Context[Root]) -> R) -> R {
  match find_root(window) {
    Some(entity) => entity.update(window.app(), f)
    None =>
      abort(
        "窗口里没有根层：用 `Root::new` 或 `Root::from_view` 包住应用的根视图再 `Window::set_root`，画出第一帧之后才能打开对话框",
      )
  }
}

///|
/// 托管对话框的窗口根层。
pub struct Root {
  /// 应用自己的内容，每帧生成一次
  priv content : () -> @ui.AnyElement
  priv dialogs : Array[ActiveDialog]
  priv mut next_dialog_id : Int32
  /// 确认关闭的对话框的退场还没播完时，退场结束后要把焦点还给的元素；期间焦点
  /// 丢了不去管它（`restore_modal_focus`），又打开对话框时由新对话框接过
  priv mut pending_focus_restore : Int32?
  /// 丢失焦点的订阅，第一次渲染时登记
  priv mut focus_lost : @ui.Subscription?
}

///|
/// 包住 `content`（每帧调用它得到应用的元素树）。
pub fn Root::new(content : () -> @ui.AnyElement) -> Root {
  {
    content,
    dialogs: [],
    next_dialog_id: 0,
    pending_focus_restore: None,
    focus_lost: None,
  }
}

///|
/// 包住应用的根视图。
pub fn[V : @ui.Render] Root::from_view(entity : @ui.Entity[V]) -> Root {
  Root::new(() => @ui.view(entity))
}

///|
/// 打开一个对话框并返回它的编号。`build` 每帧调用一次得到要画的对话框：它
/// 要便宜，输入框实体这类持久的东西在打开前建好，不要在里面建。想在打开时
/// 把焦点放到某个控件上，在里面只做一次：
///
/// ```
/// let first = Ref(true)
/// open_dialog(window, (dialog, window, _) => {
///   if first.val { first.val = false; input_focus.focus(window) }
///   dialog.title("导入").child(...)
/// })
/// ```
pub fn open_dialog(
  window : @ui.Window,
  build : (Dialog, @ui.Window, @ui.App) -> Dialog,
) -> DialogId {
  with_root(window, (root, cx) => {
    // 确认关闭的退场还没播完就又开了一个：焦点链要接上那个对话框的触发元素，
    // 此刻窗口里的焦点已经因为退场中的对话框取消了
    let mut previous = window.focused_id()
    if root.pending_focus_restore is Some(pending) {
      previous = Some(pending)
      root.pending_focus_restore = None
    }
    let id = root.next_dialog_id
    root.next_dialog_id = id + 1
    let focus = window.app().focus_handle()
    // 参考实现一打开就让容器拿焦点：里面的控件要等第一帧画出来才存在，所以
    // 先落在容器上，第一帧画完再挪进去（`Root::step_initial_focus`）
    focus.focus(window)
    root.dialogs.push({
      id,
      focus,
      previous,
      builder: build,
      exit_enabled: false,
      closing: false,
      initial_focus_state: 0,
      initial_focus_sub: None,
    })
    cx.notify()
    DialogId(id)
  })
}

///|
/// 打开一个警示对话框，见 `AlertDialog`。`build` 的约定同 `open_dialog`。
pub fn open_alert_dialog(
  window : @ui.Window,
  build : (AlertDialog, @ui.Window, @ui.App) -> AlertDialog,
) -> DialogId {
  open_dialog(window, (_, window, app) => {
    build(AlertDialog::new(app), window, app).build_surface(window, app)
  })
}

///|
/// 有没有打开着的对话框。正在退场的不算：它不接受输入，播完就摘掉。
pub fn has_active_dialog(window : @ui.Window) -> Bool {
  with_root(window, (root, _) => root.dialogs.any(d => !d.closing))
}

///|
/// 关闭最上面的、还没有关闭的对话框；没有时什么也不做。焦点还给打开它之前
/// 持有焦点的元素。
pub fn close_dialog(window : @ui.Window) -> Unit {
  with_root(window, (root, cx) => {
    if root.top_index() is Some(index) &&
      root.close_at(window, index) is Some(previous) {
      window.focus(previous)
    }
    cx.notify()
  })
}

///|
/// 关闭 `open_dialog` 返回的那个对话框，上面叠着别的对话框也行。已经关闭或在
/// 退场时什么也不做。关的是最上面的那个时和 `close_dialog` 一样；关的是埋在
/// 下面的，焦点留在原处（用户也许正在上面那个里输入），它上面的对话框接过
/// “关闭后焦点还给谁”，以后关它时焦点链仍然有效。
pub fn close_dialog_by_id(window : @ui.Window, id : DialogId) -> Unit {
  with_root(window, (root, cx) => {
    guard root.dialogs.search_by(d => !d.closing && d.id == id.0) is Some(index) else {
      return
    }
    if root.top_index() == Some(index) {
      if root.close_at(window, index) is Some(previous) {
        window.focus(previous)
      }
    } else {
      let previous = root.dialogs[index].previous
      if root.dialogs[index + 1:].iter().find_first(d => !d.closing)
        is Some(above) {
        above.previous = previous
      }
      root.close_at(window, index) |> ignore
    }
    cx.notify()
  })
}

///|
/// 确认引起的关闭（回车、确定按钮）：关掉最上面的对话框，但焦点要等退场播完
/// 才还给打开它的元素。确认的回调可能刚打开了别的对话框、挪了焦点，所以期间
/// 又打开了对话框、或者应用把焦点给了别处，就不再还。打开它的元素没有了
/// （确认的是“删除这一行”）时，焦点给下面还开着的对话框，Escape 才继续有效。
fn defer_close_dialog(window : @ui.Window) -> Unit {
  with_root(window, (root, cx) => {
    if root.top_index() is Some(index) &&
      root.close_at(window, index) is Some(previous) {
      // 退场中的对话框还留在栈里，按还开着的数
      let open = root.open_count()
      // 退场期间又开一个对话框时，由它接过
      root.pending_focus_restore = Some(previous)
      cx.after(dialog_animation_duration, (root, cx) => {
        if root.open_count() == open && window.focused_id() is None {
          if window.is_focus_rendered(previous) {
            window.focus(previous)
          } else if root.modal_focus_container() is Some(container) {
            container.focus(window)
          } else {
            window.focus(previous)
          }
        }
        root.pending_focus_restore = None
        cx.notify()
      })
      |> ignore
    }
    cx.notify()
  })
}

///|
/// 关闭所有对话框：有退场动画的播完再摘，没有的立刻摘。焦点还给最底下那个
/// 对话框打开之前持有焦点的元素。
pub fn close_all_dialogs(window : @ui.Window) -> Unit {
  with_root(window, (root, cx) => {
    let previous = match root.dialogs.get(0) {
      Some(first) => first.previous
      None => None
    }
    let holds_focus = root.dialogs.any(d => d.focus.contains_focused(window))
    root.dialogs.retain(d => d.closing || d.exit_enabled)
    for dialog in root.dialogs {
      begin_exit(dialog, window)
    }
    if previous is Some(id) {
      window.focus(id)
    } else if holds_focus {
      // 焦点停在被摘掉或退场的对话框里，没有地方可还：取消，免得停在已经消失的元素上
      window.blur()
    }
    cx.notify()
  })
}

///|
/// 开始退场：标记成关闭中、留在栈里。焦点在它里面时先取消，退场中的输入框
/// 不该再接着接收文字。
fn begin_exit(dialog : ActiveDialog, window : @ui.Window) -> Unit {
  if dialog.closing {
    return
  }
  dialog.closing = true
  if dialog.focus.contains_focused(window) {
    window.blur()
  }
}

///|
/// 栈里最上面的、还没有关闭的对话框的位置。
fn Root::top_index(self : Root) -> Int32? {
  let mut index = self.dialogs.length() - 1
  while index >= 0 {
    if !self.dialogs[index].closing {
      return Some(index)
    }
    index -= 1
  }
  None
}

///|
/// 还开着的对话框数；退场中的不算。
fn Root::open_count(self : Root) -> Int32 {
  self.dialogs.iter().filter(d => !d.closing).count()
}

///|
/// 开始关闭栈里第 `index` 个对话框（有退场动画就播，没有就立刻摘掉），返回
/// 它打开之前持有焦点的元素；焦点还不还由调用的人定。
fn Root::close_at(self : Root, window : @ui.Window, index : Int32) -> Int32? {
  let dialog = self.dialogs[index]
  if dialog.exit_enabled {
    begin_exit(dialog, window)
  } else {
    self.dialogs.remove(index) |> ignore
    // 参考实现里对话框的焦点句柄随对话框一起释放，焦点在里面的话窗口随即没有
    // 焦点；这里的焦点编号不会失效，要主动取消
    if dialog.focus.contains_focused(window) {
      window.blur()
    }
  }
  dialog.previous
}

///|
/// 最上面的、还没有关闭的对话框的焦点句柄：模态打开时焦点必须待在里面。参考
/// 实现里没有对话框而侧边栏开着时是侧边栏的；侧边栏是另外的组件，接上时接在
/// 这后面。
fn Root::modal_focus_container(self : Root) -> @ui.FocusHandle? {
  match self.top_index() {
    Some(index) => Some(self.dialogs[index].focus)
    None => None
  }
}

///|
/// 焦点丢了（获得焦点的控件被拿出元素树，例如换了分区、列表重建了行）时，焦点
/// 落到离它最近、还在最上面那个对话框里的祖先，没有就落到对话框自己，它的
/// 按键绑定（Escape）才继续到得了。
///
/// 对话框通过退场关闭时故意把焦点取消，退场播完再还给打开它的元素：这段时间
/// （`pending_focus_restore`）不去管焦点。
fn Root::restore_modal_focus(self : Root, window : @ui.Window) -> Unit {
  if self.pending_focus_restore is Some(_) {
    return
  }
  guard self.modal_focus_container() is Some(container) else { return }
  let target = match window.focus_lost_restore_target() {
    Some(target) if container.contains(target, window) => target
    _ => container
  }
  target.focus(window)
}

///|
/// 每帧一次，在所有对话框画完之后：退场中的对话框不接受焦点，焦点在里面时按
/// Tab 的方向挪出去（参考实现在图层的 `on_prepaint` 里做），绕一圈都出不去就
/// 取消。
fn Root::leave_closing_scopes(self : Root, window : @ui.Window) -> Unit {
  let closing = self.dialogs.filter(d => d.closing)
  if closing.is_empty() {
    return
  }
  let visited : Array[Int32?] = []
  while closing.any(d => d.focus.contains_focused(window)) {
    let current = window.focused_id()
    if visited.contains(current) {
      window.blur()
      break
    }
    visited.push(current)
    window.focus_next(reverse=window.modifiers().shift)
  }
}

///|
/// Tab 经过退场中的对话框时跳过它：它的控件还在 Tab 顺序里，但已经不接受输入。
fn Root::skip_closing(self : Root, window : @ui.Window, reverse : Bool) -> Unit {
  let closing = self.dialogs.filter(d => d.closing)
  if closing.is_empty() {
    return
  }
  window.focus_next(reverse~)
  let visited : Array[Int32?] = []
  while closing.any(d => d.focus.contains_focused(window)) {
    let current = window.focused_id()
    if visited.contains(current) {
      window.blur()
      break
    }
    visited.push(current)
    window.focus_next(reverse~)
  }
  window.stop_propagation()
}

///|
/// 对话框第一帧画完时，焦点还在容器上就挪进它里面：`initial_focus` 在里面时
/// 用它，否则是第一个停靠点，一个都没有就留在容器上（参考实现的
/// `schedule_initial_focus`）。应用自己在打开时、或在构建对话框时给了焦点的
/// 控件，焦点已经不在容器上，保持不动。
///
/// 参考实现靠“这一帧画完后”的延迟回调，这里用焦点事件：焦点移进容器的事件在
/// 那一帧画完时投递，此时分发树已经是含这个对话框的那一棵。事件只在第一帧
/// 有效，下一帧重画时订阅作废，以后容器因为别的原因重新拿到焦点（丢了焦点
/// 落回来）不会再往里挪。
fn Root::step_initial_focus(
  _self : Root,
  window : @ui.Window,
  active : ActiveDialog,
  initial : @ui.FocusHandle?,
) -> Unit {
  match active.initial_focus_state {
    0 => {
      active.initial_focus_state = 1
      let container = active.focus
      active.initial_focus_sub = Some(
        window.on_focus_in(container, (_, window, _) => {
          finish_initial_focus(active)
          if container.is_focused(window) {
            focus_first_inside(window, container, initial)
          }
        }),
      )
    }
    1 => finish_initial_focus(active)
    _ => ()
  }
}

///|
fn finish_initial_focus(active : ActiveDialog) -> Unit {
  active.initial_focus_state = 2
  if active.initial_focus_sub is Some(sub) {
    sub.unsubscribe()
    active.initial_focus_sub = None
  }
}

///|
/// 把焦点从容器挪到它里面：`initial` 在里面就用它，否则是 Tab 顺序里的第一站。
/// 容器排在它的子孙前面，往下一站走一步通常就进去了；`tab_index` 把外面的
/// 排在前面时接着走，绕回来还没进去（里面没有可达的东西）就留在容器上。
fn focus_first_inside(
  window : @ui.Window,
  container : @ui.FocusHandle,
  initial : @ui.FocusHandle?,
) -> Unit {
  if initial is Some(handle) && container.contains(handle, window) {
    handle.focus(window)
    return
  }
  let visited : Array[Int32?] = []
  window.focus_next()
  while !container.contains_focused(window) {
    let focused = window.focused_id()
    if visited.contains(focused) {
      container.focus(window)
      break
    }
    visited.push(focused)
    window.focus_next()
  }
}

///|
/// 把栈里的对话框画成一层：每帧调用构建函数，采样入场进度，摘掉退场播完的，
/// 决定谁画遮罩。
fn Root::dialog_layer(
  self : Root,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement? {
  if self.dialogs.is_empty() {
    return None
  }
  let top = match self.dialogs.rev_iter().find_first(d => !d.closing) {
    Some(dialog) => Some(dialog.id)
    None => None
  }
  let rendered : Array[Dialog] = []
  let finished : Array[Int32] = []
  let mut stack_depth = 0
  for active in self.dialogs {
    let dialog = (active.builder)(Dialog::new(app), window, app)
    dialog.focus = active.focus
    dialog.id = active.id
    dialog.topmost = top == Some(active.id)
    // 正在退场的对话框不让下一个往下错开
    dialog.stack_depth = stack_depth
    if !active.closing {
      stack_depth += 1
    }
    // 每帧刷新，关闭时一步就能决定要不要播退场
    let entrance = dialog.props.entrance
    active.exit_enabled = entrance.duration(app) > 0.0
    if !active.closing {
      self.step_initial_focus(window, active, dialog.initial_focus)
    }
    let sample = @ui.Presence::new(
        !active.closing,
        id="dialog-presence-\{active.id}",
      )
      .with_transition(entrance.transition(app))
      .sample(window)
    if active.closing && !sample.should_render() {
      finished.push(active.id)
      continue
    }
    dialog.motion = Some({
      visibility: sample.progress,
      closing: active.closing,
    })
    rendered.push(dialog)
  }
  if !finished.is_empty() {
    self.dialogs.retain(d => !finished.contains(d.id))
  }
  if rendered.is_empty() {
    return None
  }
  // 遮罩属于最新的、还开着的那个对话框；都在退场时，最新的退场对话框留着
  // 遮罩，背景随表面一起淡掉，而不是一下子关掉。退场的对话框下面如果有开着
  // 的遮罩，它自己不画：下面那层一直暗着，交接时不会闪
  let mut overlay_slot : Int32? = None
  for slot, dialog in rendered {
    if dialog.has_overlay() && dialog.motion is Some({ closing: false, .. }) {
      overlay_slot = Some(slot)
    }
  }
  if overlay_slot is None {
    for slot, dialog in rendered {
      if dialog.has_overlay() {
        overlay_slot = Some(slot)
      }
    }
  }
  if overlay_slot is Some(slot) {
    rendered[slot].props.overlay_visible = true
  }
  let layer = @ui.div()
    .id("dialog-layer")
    .absolute()
    .top(0.0)
    .left(0.0)
    .w_full()
    .h_full()
  let (width, height) = window.viewport_size()
  for dialog in rendered {
    layer.child(
      @ui.div()
      .id("dialog-instance-\{dialog.id}")
      .absolute()
      .top(0.0)
      .left(0.0)
      .w(width)
      .h(height)
      .child(dialog),
    )
    |> ignore
  }
  // 探针：所有对话框画完之后检查焦点。它没有大小，不参与布局和命中
  layer.child(
    @ui.deferred(
      @ui.canvas((_, window) => self.leave_closing_scopes(window)).size(0.0),
    ).with_priority(1000),
  )
  |> ignore
  Some(layer.into_any())
}

///|
pub impl @ui.Render for Root with fn render(self, window, cx) {
  register_root(window, cx.entity())
  if self.focus_lost is None {
    self.focus_lost = Some(
      cx.on_focus_lost(window, (root, window, _) => {
        root.restore_modal_focus(window)
      }),
    )
  }
  let app = cx.app()
  let layer = self.dialog_layer(window, app)
  // 根层给应用内容定下底色、文字颜色和字体（gpui-kit 的根层样式）：应用自己
  // 另外设的样式覆盖它们
  let theme = Theme::global()
  let root = @ui.div()
    .id("kit-root")
    .size_full()
    .bg(theme.tokens.background)
    .text_color(theme.colors.foreground)
    .on_key_down((event, window, _) => {
      let modifiers = event.keystroke.modifiers
      if event.keystroke.key == "tab" &&
        !modifiers.control &&
        !modifiers.alt &&
        !modifiers.platform {
        self.skip_closing(window, modifiers.shift)
      }
    })
    .child((self.content)())
  if theme.font_family != "" {
    root.font_family(theme.font_family) |> ignore
  }
  // 从右往左的界面里文字从右边起；自己设了对齐的元素不受影响
  if @ui.LayoutDirection::global(app).is_rtl() {
    root.text_right() |> ignore
  }
  if layer is Some(layer) {
    root.child(layer) |> ignore
  }
  root.into_any()
}
