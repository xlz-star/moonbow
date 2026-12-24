// 弹出框，移植自 gpui-kit 的 `popover.rs`、`popup.rs`（base 和 component 两层，
// Apache-2.0）。
//
// - `PopoverState`：打开状态和焦点的生命周期：打开时把焦点移进内容、关闭时
//   还回去，关闭回调，嵌套的弹层。
// - `Popup`：不带外观的触发元素加锚定弹层，位置交给 `Positioner`。
// - `Popover`：带外观、动画、箭头的弹出框，可以受控（`open`）或自己记着状态
//   （`default_open`）。
//
// 打开状态按 id 跨帧保存在窗口里。弹层画在其它元素上面（`deferred`，优先级 200，
// 不受祖先裁剪），挡住下面的鼠标。位置按触发元素的边框盒算：默认放不下时翻到
// 对侧再平移收进窗口（`Popover::flip(false)` 改回 gpui-kit 的只平移不翻转）。

///|
/// 弹出框、菜单、下拉的叠放优先级，在对话框（100）之上、提示（300）之下。
pub let popup_priority : Int32 = 200

///|
/// 弹层和窗口边缘之间留的边距。
let popup_window_margin : Float = 8.0

///|
/// 弹出框淡入、缩放、滑入的时长，毫秒，和 shadcn/ui 的 `animate-in` 相同。
let popover_motion_duration : Double = 150.0

///|
/// 弹出框滑入的起点离开静止位置的距离：从触发元素的边缘滑出来最后 8 像素
/// （shadcn 的 `slide-in-from-top-2`，`0.5rem`）。
let popover_slide_distance : Float = 8.0

///|
/// 弹出框缩放的起点（shadcn 的 `zoom-in-95`）。
let popover_zoom_start : Float = 0.95

///|
/// 弹层放在触发元素的 `side` 一侧时，入场前所处的偏移：靠近触发元素 `distance`，
/// 也就是从触发元素的边缘滑出来。
fn slide_in_offset(side : @ui.Placement?, distance : Float) -> (Float, Float) {
  match side {
    Some(Bottom) => (0.0, -distance)
    Some(Left) => (distance, 0.0)
    Some(Right) => (-distance, 0.0)
    Some(Top) | None => (0.0, distance)
  }
}

///|
/// 角落定位时弹层挂在触发元素的哪一侧（`ResolvedPosition::side` 对角落定位的
/// 推法）：`TopLeft` 这类锚在弹层上边的，弹层在触发元素下方。
fn anchor_side(anchor : @ui.Anchor) -> @ui.Placement {
  match anchor {
    TopLeft | TopCenter | TopRight => Bottom
    BottomLeft | BottomCenter | BottomRight => Top
    LeftCenter => Right
    RightCenter => Left
  }
}

// ---- 状态 ----

///|
/// 关闭时焦点怎么办。
priv enum FocusRestore {
  /// 不动：焦点本来就不在弹出框里
  Keep
  /// 打开时没有元素有焦点，现在也不该有，否则焦点停在已经不在树里的句柄上
  Blur
  /// 还给打开前有焦点的元素
  To(Int32)
}

///|
/// 弹出框的状态和焦点：打开时把焦点移进内容（`track_focus` 给的句柄，没给就是
/// 内容自己的），关闭时如果焦点还在里面，就还给打开前有焦点的元素。
/// 按 id 跨帧保存，`Popover` 的内容回调里拿到它，可以 `dismiss` 自己。
pub struct PopoverState {
  priv mut open : Bool
  priv mut focus : @ui.FocusHandle
  priv mut tracked : @ui.FocusHandle?
  priv mut previous_focus : Int32?
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
  /// 打开期间登记着，嵌套的弹层靠它互相知道，见 `register_popup`
  priv mut registration : PopupToken?
  /// 上一次定位时弹出框落在触发元素的哪一侧：入场的滑动方向要在定位之前定，
  /// 取上一帧的结果
  priv mut side : @ui.Placement?
}

///|
let popover_states : @ui.KeyedState[PopoverState] = @ui.KeyedState::new()

///|
fn PopoverState::new(
  default_open : Bool,
  focus : @ui.FocusHandle,
  window : @ui.Window,
) -> PopoverState {
  let state = {
    open: false,
    focus,
    tracked: None,
    previous_focus: None,
    on_open_change: None,
    registration: None,
    side: None,
  }
  state.set_open(default_open, window)
  state
}

///|
pub fn PopoverState::is_open(self : PopoverState) -> Bool {
  self.open
}

///|
/// 内容自己的焦点句柄：打开时焦点移到这里（没有 `track_focus` 的话）。
pub fn PopoverState::focus_handle(self : PopoverState) -> @ui.FocusHandle {
  self.focus
}

///|
/// 打开期间每帧渲染、预绘制时调用：刷新登记里的帧号。状态被丢掉（弹出框从树里
/// 移走）以后没人再刷新，登记很快就被当成已经不在，见 `register_popup`。
fn PopoverState::touch(self : PopoverState) -> Unit {
  if self.registration is Some(token) {
    token.touch()
  }
}

///|
/// 改打开状态并登记、撤销弹层登记，不动焦点、不调回调。
fn PopoverState::set_open(
  self : PopoverState,
  open : Bool,
  window : @ui.Window,
) -> Unit {
  self.open = open
  if open {
    if self.registration is None {
      self.registration = Some(register_popup(window))
    }
  } else {
    if self.registration is Some(token) {
      token.close()
    }
    self.registration = None
  }
}

///|
/// 在它之后打开、还没关的弹层（比如里面的选择框的下拉）。
fn PopoverState::has_nested_popup(self : PopoverState) -> Bool {
  match self.registration {
    Some(token) => token.has_popup_after()
    None => false
  }
}

///|
/// 点弹层外面把它关掉时调用：触屏上这次轻点只关闭弹层，不触发下面的元素，和系统
/// 菜单一样；鼠标点击照常传下去（gpui-kit 的行为）。
fn consume_touch_dismiss(window : @ui.Window) -> Unit {
  if window.touch_input() {
    window.consume_press()
  }
}

///|
/// 打开时把焦点移进内容；关闭时按 `restore` 还焦点。
fn PopoverState::move_focus(
  self : PopoverState,
  opening : Bool,
  restore : FocusRestore,
  window : @ui.Window,
) -> Unit {
  if self.open != opening {
    return
  }
  if opening {
    self.tracked.unwrap_or(self.focus).focus(window)
    return
  }
  match restore {
    To(id) => window.focus(id)
    Blur => window.blur()
    Keep => ()
  }
}

///|
/// 打开或关闭。`announce` 为真时调用 `on_open_change`（用户操作引起的变化）；
/// 受控的 `open` 同步进来时不调用。
fn PopoverState::transition_to(
  self : PopoverState,
  opening : Bool,
  announce : Bool,
  window : @ui.Window,
) -> Unit {
  if self.open == opening {
    return
  }
  if opening {
    self.previous_focus = window.focused_id()
  }
  self.set_open(opening, window)
  // 趁上一帧的内容还在，先看焦点是不是在里面
  let restore = if self.open {
    Keep
  } else {
    let previous = self.previous_focus
    self.previous_focus = None
    if self.focus.contains_focused(window) {
      match previous {
        Some(id) => To(id)
        None => Blur
      }
    } else {
      Keep
    }
  }
  self.move_focus(opening, restore, window)
  if announce && self.on_open_change is Some(callback) {
    callback(opening, window, window.app())
  }
  window.refresh()
}

///|
/// 切换打开状态（调用 `on_open_change`）。
pub fn PopoverState::toggle(self : PopoverState, window : @ui.Window) -> Unit {
  self.transition_to(!self.open, true, window)
}

///|
/// 打开；已经打开时什么也不做。
pub fn PopoverState::show(self : PopoverState, window : @ui.Window) -> Unit {
  if !self.open {
    self.toggle(window)
  }
}

///|
/// 关闭；已经关闭时什么也不做。内容里的“关闭”按钮用它。
pub fn PopoverState::dismiss(self : PopoverState, window : @ui.Window) -> Unit {
  if self.open {
    self.toggle(window)
  }
}

///|
/// 受控的 `open` 同步进来，不调用 `on_open_change`。
fn PopoverState::sync_open(
  self : PopoverState,
  open : Bool,
  window : @ui.Window,
) -> Unit {
  self.transition_to(open, false, window)
}

// ---- 锚定的弹层 ----

///|
/// 不带外观的触发元素加锚定弹层：触发元素放在一个容器里，弹层用 `Positioner`
/// 按容器的边框盒定位，`deferred` 画在最上层（优先级 `popup_priority`），挡住
/// 下面的鼠标。打开状态、交互、外观、动画都由调用方负责。
///
/// 容器是块级元素（和 gpui-kit 相同）：放在纵向容器里时占满一行，触发元素也
/// 跟着占满；要触发元素按内容定宽，把它放进 `flex_row()` 的容器里。
pub struct Popup {
  priv id : String
  priv trigger : @ui.AnyElement
  priv mut content : @ui.AnyElement?
  priv mut anchor : @ui.Anchor
  priv mut offset : Float
  priv mut boundary : @scene.Bounds?
  priv mut fit : @ui.FitMode
  priv mut on_position : ((@ui.ResolvedPosition) -> Unit)?
  priv mut on_dismiss : ((@ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn[E : @ui.IntoElement] Popup::new(id : String, trigger : E) -> Popup {
  {
    id,
    trigger: trigger.into_any(),
    content: None,
    anchor: TopLeft,
    offset: 0.0,
    boundary: None,
    fit: Snap,
    on_position: None,
    on_dismiss: None,
    refine: None,
  }
}

///|
/// 弹层自己的锚角：`TopLeft` 表示弹层的左上角贴在触发元素的左下角，也就是
/// 在下方、左边对齐；`BottomRight` 在上方、右边对齐。默认 `TopLeft`。
pub fn Popup::anchor(self : Popup, anchor : @ui.Anchor) -> Popup {
  self.anchor = anchor
  self
}

///|
/// 弹层和触发元素的间距，沿锚角向外，默认 0。
pub fn Popup::offset(self : Popup, offset : Float) -> Popup {
  self.offset = offset
  self
}

///|
/// 让弹层收进 `boundary`（窗口坐标）而不是整个窗口，比如触发元素所在的分栏。
pub fn Popup::boundary(self : Popup, boundary : @scene.Bounds) -> Popup {
  self.boundary = Some(boundary)
  self
}

///|
/// 放不下时的适配：`Snap` 只平移收进窗口，`SwitchAnchor` 先换到对侧。默认 `Snap`。
pub fn Popup::fit(self : Popup, fit : @ui.FitMode) -> Popup {
  self.fit = fit
  self
}

///|
/// 弹层定位好、内容预绘制之前调用，参数含最终位置、选的一侧和触发元素的范围。
pub fn Popup::on_position(
  self : Popup,
  callback : (@ui.ResolvedPosition) -> Unit,
) -> Popup {
  self.on_position = Some(callback)
  self
}

///|
/// 允许弹层超出窗口（应用要打开 `App::set_popup_windows`）：放不进窗口时放进单独的弹层窗口。
/// 窗口失去激活时调用 `on_dismiss`，在里面关闭弹层。指定了 `boundary` 时不超出。
pub fn Popup::popup_window(
  self : Popup,
  on_dismiss : (@ui.Window, @ui.App) -> Unit,
) -> Popup {
  self.on_dismiss = Some(on_dismiss)
  self
}

///|
/// 弹层的内容。不给就只有触发元素：关闭的弹层不占任何位置。
pub fn[E : @ui.IntoElement] Popup::content(self : Popup, content : E) -> Popup {
  self.content = Some(content.into_any())
  self
}

///|
/// 在触发元素的容器上追加样式、交互（`key_context`、`on_action`、`on_mouse_down`
/// 等）。容器就是弹层锚定的元素。
pub fn Popup::refine(self : Popup, f : (@ui.Div) -> @ui.Div) -> Popup {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Popup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Popup with fn render(self, _window, app) {
  let root = @ui.div().id(self.id).child(self.trigger)
  if self.content is Some(content) {
    // 从右到左时锚角的左右对调，弹层从触发元素的起始边挂出来
    let positioner = @ui.Positioner::anchored(
        @ui.logical_anchor(self.anchor, @ui.LayoutDirection::global(app)),
      )
      .offset(self.offset)
      .margin(popup_window_margin)
      .fit(self.fit)
      // 弹层盖住的地方属于它：下面的元素不算悬停，收不到鼠标事件
      .occlude()
    if self.boundary is Some(boundary) {
      positioner.boundary(boundary) |> ignore
    }
    if self.on_position is Some(callback) {
      positioner.on_position(callback) |> ignore
    }
    if self.on_dismiss is Some(on_dismiss) {
      positioner.popup_window(on_dismiss~) |> ignore
    }
    root.child(
      @ui.deferred(positioner.child(content)).with_priority(popup_priority),
    )
    |> ignore
  }
  match self.refine {
    Some(f) => f(root).into_any()
    None => root.into_any()
  }
}
