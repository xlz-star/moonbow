// 对话框的行为层，移植自 gpui-kit `crates/base` 的 `dialog.rs`、
// `alert_dialog.rs`（Apache-2.0）：不带样式的模态宿主，管焦点、键盘动作、
// 关闭方式和回调的先后顺序；样式层 `Dialog`、`AlertDialog` 在它上面画表面。
// 宿主推迟到整棵树之后绘制（优先级 100），所以盖住所有元素，不受祖先裁剪。

///|
/// 对话框的开关状态因为什么变了。
#derive(Eq, Debug)
pub(all) enum DialogChangeReason {
  /// 点了触发元素
  TriggerPress
  /// 点了背景
  BackdropPress
  /// 取消（Escape、取消按钮、关闭按钮）
  Cancel
  /// 确认（回车、确定按钮）
  Confirm
  /// 应用调用了 `DialogHandle::open` / `close`
  Imperative
}

///|
/// 开关状态变化的回调：参数是新的开关状态和变化原因。
pub type DialogOpenChange = (Bool, DialogChangeReason, @ui.Window, @ui.App) -> Unit

///|
/// 对话框开关状态的句柄：触发元素和宿主共用它，应用也可以拿着它打开、关闭。
/// 同一个句柄传给几处，它们看到的是同一个状态。
pub struct DialogHandle {
  priv open : Ref[Bool]
  priv on_open_change : Ref[DialogOpenChange?]
}

///|
pub fn DialogHandle::new(open : Bool) -> DialogHandle {
  { open: Ref(open), on_open_change: Ref(None), }
}

///|
pub fn DialogHandle::is_open(self : DialogHandle) -> Bool {
  self.open.val
}

///|
/// 打开，变化原因是 `Imperative`。
pub fn DialogHandle::open(
  self : DialogHandle,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  self.set_open(true, Imperative, window, app)
}

///|
/// 关闭，变化原因是 `Imperative`。
pub fn DialogHandle::close(
  self : DialogHandle,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  self.set_open(false, Imperative, window, app)
}

///|
/// 设置开关并通知回调；状态没变时什么也不做。
fn DialogHandle::set_open(
  self : DialogHandle,
  open : Bool,
  reason : DialogChangeReason,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  if self.open.val == open {
    return
  }
  self.open.val = open
  if self.on_open_change.val is Some(callback) {
    callback(open, reason, window, app)
  }
  window.refresh()
}

///|
/// 有句柄时开关交给句柄，否则交给回调。
fn request_open_change(
  handle : DialogHandle?,
  callback : DialogOpenChange?,
  open : Bool,
  reason : DialogChangeReason,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  if handle is Some(handle) {
    handle.set_open(open, reason, window, app)
  } else if callback is Some(callback) {
    callback(open, reason, window, app)
  }
}

///|
/// 键盘触发的取消、确认没有鼠标位置，回调拿到的是这个空事件。
fn no_click() -> @ui.ClickEvent {
  { position: { x: 0.0, y: 0.0, }, modifiers: @ui.Modifiers::none(), }
}

///|
/// 确认、取消的决定：返回 `true` 才继续关闭。
pub type DialogDecision = (@ui.ClickEvent, @ui.Window, @ui.App) -> Bool

///|
/// 对话框关闭之后的回调。
pub type DialogClosed = (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit

///|
/// 请求关闭宿主：参数为 `true` 表示是确认引起的（关闭可以延后到退场结束，
/// 见 `Root`），`false` 是取消引起的。
pub type DialogCloseRequest = (Bool, @ui.Window, @ui.App) -> Unit

///|
/// 不带样式的模态宿主：焦点陷阱、Escape 和回车的动作、点背景关闭、回调的
/// 先后顺序。表面（弹出内容）用 `popup` 给，背景用 `backdrop` 给。
///
/// 回调的顺序：取消（Escape、背景、取消按钮）先问 `on_cancel`，确认先问
/// `on_ok`；返回 `true` 才依次通知开关变化（句柄或 `on_open_change`）、请求
/// 关闭（`request_close`）、调用 `on_close`。返回 `false` 对话框保持打开，
/// 应用可以稍后再关（异步确认）。
pub struct BaseDialog {
  priv mut keyboard : Bool
  priv mut overlay_closable : Bool
  priv mut topmost : Bool
  priv mut dismiss_below_y : Float
  priv mut backdrop : @ui.AnyElement?
  priv mut popup : @ui.AnyElement?
  priv children : Array[@ui.AnyElement]
  priv mut on_ok : DialogDecision
  priv mut on_cancel : DialogDecision
  priv mut on_close : DialogClosed
  priv mut request_close : DialogCloseRequest
  priv mut handle : DialogHandle?
  priv mut open : Bool
  priv mut on_open_change : DialogOpenChange?
  priv mut focus : @ui.FocusHandle
  priv mut initial_focus : @ui.FocusHandle?
  priv mut trap : Bool
  priv mut restore_focus : Bool
  priv mut auto_focus : Bool
  priv mut occlude : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  /// 读屏里是警示对话框（要求回应的）
  priv mut alert : Bool
  /// 给对话框起名字、写说明的元素的 `id`（标题、描述），读屏里是它的名字和说明
  priv mut labelled_by : Array[String]
  priv mut described_by : Array[String]
  /// 正在退场：不接受输入，读屏里也够不着
  priv mut a11y_hidden : Bool
}

///|
pub fn BaseDialog::new(app : @ui.App) -> BaseDialog {
  {
    keyboard: true,
    overlay_closable: true,
    topmost: true,
    dismiss_below_y: 0.0,
    backdrop: None,
    popup: None,
    children: [],
    on_ok: (_, _, _) => true,
    on_cancel: (_, _, _) => true,
    on_close: (_, _, _) => (),
    request_close: (_, _, _) => (),
    handle: None,
    open: true,
    on_open_change: None,
    focus: app.focus_handle(),
    initial_focus: None,
    trap: true,
    restore_focus: true,
    auto_focus: true,
    occlude: true,
    refine: None,
    alert: false,
    labelled_by: [],
    described_by: [],
    a11y_hidden: false,
  }
}

///|
/// 是否打开，没有句柄时用它（默认打开）。有句柄时以句柄为准。
pub fn BaseDialog::open(self : BaseDialog, open : Bool) -> BaseDialog {
  self.open = open
  self
}

///|
/// 开关交给句柄；之前给过的 `on_open_change` 登记到句柄上。
pub fn BaseDialog::handle(
  self : BaseDialog,
  handle : DialogHandle,
) -> BaseDialog {
  if self.on_open_change is Some(callback) {
    handle.on_open_change.val = Some(callback)
  }
  self.handle = Some(handle)
  self
}

///|
/// 开关变化的回调，同时登记到已经给了的句柄上。
pub fn BaseDialog::on_open_change(
  self : BaseDialog,
  handler : DialogOpenChange,
) -> BaseDialog {
  if self.handle is Some(handle) {
    handle.on_open_change.val = Some(handler)
  }
  self.on_open_change = Some(handler)
  self
}

///|
/// 背景：铺满整个窗口，点它（左键）就是取消；一般是半透明的遮罩。
pub fn[E : @ui.IntoElement] BaseDialog::backdrop(
  self : BaseDialog,
  element : E,
) -> BaseDialog {
  self.backdrop = Some(element.into_any())
  self
}

///|
/// 弹出的内容，一般是一个 `Positioner`。
pub fn[E : @ui.IntoElement] BaseDialog::popup(
  self : BaseDialog,
  element : E,
) -> BaseDialog {
  self.popup = Some(element.into_any())
  self
}

///|
pub fn[E : @ui.IntoElement] BaseDialog::child(
  self : BaseDialog,
  element : E,
) -> BaseDialog {
  self.children.push(element.into_any())
  self
}

///|
/// 是否响应 Escape 和回车（登记 `Dialog` 按键上下文），默认响应。
pub fn BaseDialog::close_on_escape(
  self : BaseDialog,
  value : Bool,
) -> BaseDialog {
  self.keyboard = value
  self
}

///|
/// 点背景是否关闭，默认关闭。只有最上面的对话框响应背景。
pub fn BaseDialog::close_on_backdrop_press(
  self : BaseDialog,
  value : Bool,
) -> BaseDialog {
  self.overlay_closable = value
  self
}

///|
/// 窗口顶部这么高的区域里的按下不算点背景（给标题栏留着拖动窗口）。
pub fn BaseDialog::dismiss_below_y(
  self : BaseDialog,
  value : Float,
) -> BaseDialog {
  self.dismiss_below_y = value
  self
}

///|
/// 这个宿主在第几层、是不是最上面一层。
pub fn BaseDialog::layer(self : BaseDialog, topmost : Bool) -> BaseDialog {
  self.topmost = topmost
  self
}

///|
/// 宿主的焦点句柄：焦点陷阱的容器，跨帧要保持不变。
pub fn BaseDialog::focus_handle(
  self : BaseDialog,
  value : @ui.FocusHandle,
) -> BaseDialog {
  self.focus = value
  self
}

///|
/// 打开时优先获得焦点的句柄，默认是里面第一个停靠点。
pub fn BaseDialog::initial_focus(
  self : BaseDialog,
  value : @ui.FocusHandle,
) -> BaseDialog {
  self.initial_focus = Some(value)
  self
}

///|
/// 是否做焦点陷阱，默认是。退场中的对话框不再拦截 Tab，只留着焦点节点。
pub fn BaseDialog::focus_trap(self : BaseDialog, value : Bool) -> BaseDialog {
  self.trap = value
  self
}

///|
/// 焦点陷阱消失时是否把焦点还给出现时持有焦点的元素，默认还。`Root` 自己管
/// 焦点的去向，把它关掉。
pub fn BaseDialog::restore_focus(self : BaseDialog, value : Bool) -> BaseDialog {
  self.restore_focus = value
  self
}

///|
/// 焦点陷阱出现时是否把焦点移进里面，默认移（`initial_focus` 或第一个停靠点）。
/// `Root` 自己在对话框第一帧画完时挪焦点，把它关掉。
pub fn BaseDialog::auto_focus(self : BaseDialog, value : Bool) -> BaseDialog {
  self.auto_focus = value
  self
}

///|
/// 宿主是否挡住下面的鼠标（悬停、点击、滚轮），默认挡。退场中的对话框不挡，
/// 下面已经可以用了。
pub fn BaseDialog::occlude(self : BaseDialog, value : Bool) -> BaseDialog {
  self.occlude = value
  self
}

///|
/// 确认的决定：回车、确定按钮。返回 `true` 才关闭。
pub fn BaseDialog::on_ok(
  self : BaseDialog,
  handler : DialogDecision,
) -> BaseDialog {
  self.on_ok = handler
  self
}

///|
/// 取消的决定：Escape、背景、取消按钮。返回 `true` 才关闭。
pub fn BaseDialog::on_cancel(
  self : BaseDialog,
  handler : DialogDecision,
) -> BaseDialog {
  self.on_cancel = handler
  self
}

///|
/// 关闭之后的回调，在 `on_ok` / `on_cancel` 同意之后调用。
pub fn BaseDialog::on_close(
  self : BaseDialog,
  handler : DialogClosed,
) -> BaseDialog {
  self.on_close = handler
  self
}

///|
/// 同意关闭后真正关闭宿主的动作（`Root` 用它摘掉对话框）。
pub fn BaseDialog::request_close(
  self : BaseDialog,
  handler : DialogCloseRequest,
) -> BaseDialog {
  self.request_close = handler
  self
}

///|
/// 调整宿主自己的样式，比如不用默认的居中。
pub fn BaseDialog::refine(
  self : BaseDialog,
  f : (@ui.Div) -> @ui.Div,
) -> BaseDialog {
  let previous = self.refine
  self.refine = Some(div => {
    let div = match previous {
      Some(previous) => previous(div)
      None => div
    }
    f(div)
  })
  self
}

///|
pub impl @ui.IntoElement for BaseDialog with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for BaseDialog with fn render(self, window, _app) {
  let open = match self.handle {
    Some(handle) => handle.is_open()
    None => self.open
  }
  guard open else { return @ui.div().into_any() }
  let request_close = self.request_close
  let on_cancel = self.on_cancel
  let on_ok = self.on_ok
  let on_close = self.on_close
  let overlay_closable = self.overlay_closable && self.topmost
  let dismiss_below_y = self.dismiss_below_y
  let handle = self.handle
  let on_open_change = self.on_open_change
  let (width, height) = window.viewport_size()
  let covered = window.insets().effective()
  let host = @ui.div()
    .id("dialog-host")
    .absolute()
    .top(0.0)
    .left(0.0)
    .w(width)
    .h(height)
    // 表面落在没被系统栏和软键盘盖住的部分中间，遮罩仍然铺满窗口；样式层用 `Positioner`
    // 自己定位时用不上
    .pt(covered.top)
    .pr(covered.right)
    .pb(covered.bottom)
    .pl(covered.left)
    .flex()
    .items_center()
    .justify_center()
  if self.trap {
    host.focus_trap(
      self.focus,
      initial_focus?=self.initial_focus,
      restore_focus=self.restore_focus,
      auto_focus=self.auto_focus,
    )
    |> ignore
  } else {
    host.track_focus(self.focus) |> ignore
  }
  if self.occlude {
    host.occlude() |> ignore
  }
  if self.keyboard {
    host.key_context("Dialog") |> ignore
  }
  // 取消、确认的动作不管有没有 `Dialog` 按键上下文都登记：关闭按钮、对话框
  // 里的按钮靠它们触发
  let cancel_pipeline = (window : @ui.Window, app : @ui.App) => {
    let event = no_click()
    if on_cancel(event, window, app) {
      request_open_change(handle, on_open_change, false, Cancel, window, app)
      request_close(false, window, app)
      on_close(event, window, app)
    }
  }
  let confirm_pipeline = (window : @ui.Window, app : @ui.App) => {
    let event = no_click()
    if on_ok(event, window, app) {
      request_open_change(handle, on_open_change, false, Confirm, window, app)
      request_close(true, window, app)
      on_close(event, window, app)
    }
  }
  host
  .on_action(cancel, cancel_pipeline)
  .on_action(confirm, confirm_pipeline)
  .on_action(confirm_secondary, confirm_pipeline)
  |> ignore
  if window.accessibility_recording() {
    // 模态：读屏只能在对话框里走；关闭手势和 Escape 一样走取消的流程。退场中的
    // 对话框不接受输入，读屏也不该再够到它
    host
    .a11y_role(if self.alert { AlertDialog } else { Dialog })
    .a11y_labelled_by(self.labelled_by)
    .a11y_described_by(self.described_by)
    |> ignore
    if self.a11y_hidden {
      host.a11y_hidden() |> ignore
    } else {
      host.a11y_modal() |> ignore
      if self.keyboard {
        host.a11y_on_dismiss(cancel_pipeline) |> ignore
      }
    }
  }
  if self.backdrop is Some(backdrop) {
    // 背景的按下：不管哪个键都不能漏到下面去，左键才算点背景
    let on_press = (
      button : @ui.MouseButton,
      event : @ui.MouseDownEvent,
      window : @ui.Window,
      app : @ui.App,
    ) => {
      if event.position.y < dismiss_below_y {
        return
      }
      window.stop_propagation()
      let click = no_click()
      if button == Left && overlay_closable && on_cancel(click, window, app) {
        request_open_change(
          handle,
          on_open_change,
          false,
          BackdropPress,
          window,
          app,
        )
        request_close(false, window, app)
        on_close(click, window, app)
      }
    }
    // 铺满宿主，调用方给的绝对定位的遮罩才有框可以铺
    host.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .w(width)
      .h(height)
      .on_mouse_down(Left, (e, window, app) => on_press(Left, e, window, app))
      .on_mouse_down(Right, (e, window, app) => on_press(Right, e, window, app))
      .on_mouse_down(Middle, (e, window, app) => {
        on_press(Middle, e, window, app)
      })
      .on_mouse_down(Other, (e, window, app) => on_press(Other, e, window, app))
      .child(backdrop),
    )
    |> ignore
  }
  if self.popup is Some(popup) {
    host.child(popup) |> ignore
  }
  host.children(self.children) |> ignore
  if self.refine is Some(refine) {
    refine(host) |> ignore
  }
  @ui.AnyElement::new(@ui.deferred(host).with_priority(dialog_priority))
}

///|
/// 对话框层在置顶绘制里的优先级：弹出框、菜单、下拉列表（200）和提示（300）
/// 画在它上面。几个对话框叠着时，后打开的按登记顺序画在上面。
let dialog_priority : Int32 = 100

///|
/// 不带样式的触发元素：按下鼠标就打开对话框，不让按下继续传给下面的元素。
pub struct DialogTrigger {
  priv trigger : @ui.AnyElement
  priv mut open : (@ui.Window, @ui.App) -> Unit
  priv mut handle : DialogHandle?
}

///|
pub fn[E : @ui.IntoElement] DialogTrigger::new(trigger : E) -> DialogTrigger {
  { trigger: trigger.into_any(), open: (_, _) => (), handle: None, }
}

///|
pub fn DialogTrigger::handle(
  self : DialogTrigger,
  handle : DialogHandle,
) -> DialogTrigger {
  self.handle = Some(handle)
  self
}

///|
/// 按下时要做的事，一般是 `open_dialog`。
pub fn DialogTrigger::on_open(
  self : DialogTrigger,
  open : (@ui.Window, @ui.App) -> Unit,
) -> DialogTrigger {
  self.open = open
  self
}

///|
pub impl @ui.IntoElement for DialogTrigger with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogTrigger with fn render(self, window, _app) {
  let handle = self.handle
  let open = self.open
  let trigger_open = (window : @ui.Window, app : @ui.App) => {
    if handle is Some(handle) {
      handle.set_open(true, TriggerPress, window, app)
    }
    open(window, app)
  }
  let root = @ui.div()
    .on_mouse_down(Left, (_, window, app) => {
      trigger_open(window, app)
      window.stop_propagation()
    })
    .child(self.trigger)
  if window.accessibility_recording() {
    // 触发元素合成一个“会弹出对话框的按钮”，读屏点它就打开
    root
    .a11y_role(Button)
    .a11y_merge_descendants()
    .a11y_has_popup(Dialog)
    .a11y_on_action(Click, (_, window, app) => trigger_open(window, app))
    |> ignore
  }
  root.into_any()
}

///|
/// 对话框的按键绑定：在 `Dialog` 上下文里 Escape 取消、回车确认。焦点在对话框
/// 里的按钮、输入框上时，它们自己的绑定离焦点更近，优先于这两个。
fn dialog_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("escape", cancel, context="Dialog"),
    @ui.KeyBinding::new("enter", confirm, context="Dialog"),
  ]
}
