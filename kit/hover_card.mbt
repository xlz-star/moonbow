// 悬停卡片，移植自 gpui-kit 的 `hover_card.rs`（base 与 component 两层，Apache-2.0）：
// 鼠标停在触发元素上一会儿（默认 600 毫秒）弹出一张卡片，离开后再等一会儿
// （默认 300 毫秒）收起；鼠标从触发元素移进卡片、或者从卡片移回触发元素时不收起，
// 卡片里的内容可以选、可以点。和 `Popover` 的区别是由悬停而不是点击触发。
//
// 触屏（iOS、Android、鸿蒙）上没有悬停：点触发元素切换卡片，点卡片外面收起，
// 延迟不起作用。`HoverCard::tap_to_open` 可以手动指定。
//
// 与 gpui-kit 的不同：
//
// - 键盘：触发元素（或里面的控件）获得键盘焦点时立即打开卡片，失去焦点后按关闭
//   延迟收起，Esc 立即收起；gpui-kit 的卡片只响应鼠标。要在应用启动时调用
//   `setup` 登记 Esc；
// - 延迟以毫秒的 `Double` 给，不是 `Duration`；
// - 卡片的外观（底色、阴影、圆角、淡入滑入动画）与 `Popover` 一致，尊重“减少
//   动态效果”；
// - 受控的打开状态：调用方可以通过 `HoverCardState::dismiss` 收起卡片；
// - 读屏：触发元素报“有弹出对话框”和展开状态，支持展开、收起（读屏用户不用悬停也能打开卡片）；
//   触屏上它合成一个按钮（点击切换），其余平台是一个 `Group`，里面的控件原样保留；打开的卡片
//   是非模态的 `Dialog`，读屏的关闭手势和 Esc 一样收起它，退场中的卡片不再够得着。

///|
/// 悬停卡片的按键：卡片打开时 Esc 收起。
fn hover_card_bindings() -> Array[@ui.KeyBinding] {
  [@ui.KeyBinding::new("escape", cancel, context="KitHoverCard")]
}

///|
/// 悬停卡片的状态，按 id 跨帧保存。内容构建函数里拿到它，可以 `dismiss` 自己。
pub struct HoverCardState {
  priv mut open : Bool
  priv mut hover_trigger : Bool
  priv mut hover_content : Bool
  priv mut focus_trigger : Bool
  priv mut open_delay : Double
  priv mut close_delay : Double
  priv mut timer : @ui.Timer?
  /// 上一次定位时触发元素的范围：触屏上按在它上面是触发元素自己的切换，不算点外面
  priv mut trigger_bounds : @scene.Bounds
  priv mut side : @ui.Placement?
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
}

///|
let hover_card_states : @ui.KeyedState[HoverCardState] = @ui.KeyedState::new()

///|
fn HoverCardState::new() -> HoverCardState {
  {
    open: false,
    hover_trigger: false,
    hover_content: false,
    focus_trigger: false,
    open_delay: 600.0,
    close_delay: 300.0,
    timer: None,
    trigger_bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    side: None,
    on_open_change: None,
  }
}

///|
pub fn HoverCardState::is_open(self : HoverCardState) -> Bool {
  self.open
}

///|
fn HoverCardState::cancel_timer(self : HoverCardState) -> Unit {
  if self.timer is Some(timer) {
    timer.cancel()
  }
  self.timer = None
}

///|
/// 改打开状态并通知。通知放在这里而不是元素上：延迟的定时器比携带回调的元素
/// 活得久，状态翻转时那个元素可能早就不在了，所以回调存在状态里。
fn HoverCardState::set_open(
  self : HoverCardState,
  open : Bool,
  window : @ui.Window,
) -> Unit {
  if self.open == open {
    return
  }
  self.open = open
  if !open {
    // 卡片从树里拿掉时不一定补发“鼠标离开”，别让它卡在悬停里
    self.hover_content = false
  }
  window.refresh()
  if self.on_open_change is Some(callback) {
    callback(open, window, window.app())
  }
}

///|
/// 立即收起，取消排队的延迟。
pub fn HoverCardState::dismiss(
  self : HoverCardState,
  window : @ui.Window,
) -> Unit {
  self.cancel_timer()
  self.set_open(false, window)
}

///|
/// 等 `delay` 毫秒后改成 `open`；收起时还要看鼠标是不是已经回到了触发元素或卡片上。
fn HoverCardState::schedule(
  self : HoverCardState,
  open : Bool,
  delay : Double,
  window : @ui.Window,
) -> Unit {
  self.cancel_timer()
  if delay <= 0.0 {
    self.settle(open, window)
    return
  }
  self.timer = Some(
    window
    .app()
    .after(delay, _ => {
      self.timer = None
      self.settle(open, window)
    }),
  )
}

///|
fn HoverCardState::settle(
  self : HoverCardState,
  open : Bool,
  window : @ui.Window,
) -> Unit {
  if open || !(self.hover_trigger || self.hover_content || self.focus_trigger) {
    self.set_open(open, window)
  }
}

///|
fn HoverCardState::trigger_hover(
  self : HoverCardState,
  hovering : Bool,
  window : @ui.Window,
) -> Unit {
  self.hover_trigger = hovering
  if hovering {
    self.schedule(true, self.open_delay, window)
  } else if !self.hover_content {
    self.schedule(false, self.close_delay, window)
  }
}

///|
fn HoverCardState::content_hover(
  self : HoverCardState,
  hovering : Bool,
  window : @ui.Window,
) -> Unit {
  self.hover_content = hovering
  if hovering {
    // 鼠标进了卡片：取消排队的收起
    self.cancel_timer()
  } else if !self.hover_trigger {
    self.schedule(false, self.close_delay, window)
  }
}

///|
pub struct HoverCard {
  priv id : String
  priv mut anchor : @ui.Anchor
  priv mut trigger : @ui.AnyElement?
  priv mut content : ((HoverCardState, @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv children : Array[@ui.AnyElement]
  priv mut open_delay : Double
  priv mut close_delay : Double
  priv mut appearance : Bool
  priv mut tap_to_open : Bool
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut trigger_style : ((@ui.Div) -> @ui.Div)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建悬停卡片。`id` 在同一个父元素下要唯一，状态按它保存；触发元素容器的 id
/// 是 `<id>-trigger`，卡片是 `<id>-card`。
pub fn HoverCard::new(id : String) -> HoverCard {
  {
    id,
    anchor: TopCenter,
    trigger: None,
    content: None,
    children: [],
    open_delay: 600.0,
    close_delay: 300.0,
    appearance: true,
    tap_to_open: @host.IOS || @host.ANDROID || @host.OHOS,
    on_open_change: None,
    trigger_style: None,
    refine: None,
  }
}

///|
/// 卡片自己的锚角，默认 `TopCenter`：卡片在触发元素下方、水平居中。
pub fn HoverCard::anchor(self : HoverCard, anchor : @ui.Anchor) -> HoverCard {
  self.anchor = anchor
  self
}

///|
pub fn[E : @ui.IntoElement] HoverCard::trigger(
  self : HoverCard,
  trigger : E,
) -> HoverCard {
  self.trigger = Some(trigger.into_any())
  self
}

///|
/// 卡片内容的构建函数，卡片打开期间每帧调用。
pub fn HoverCard::content(
  self : HoverCard,
  content : (HoverCardState, @ui.Window, @ui.App) -> @ui.AnyElement,
) -> HoverCard {
  self.content = Some(content)
  self
}

///|
/// 追加卡片里的子元素（排在 `content` 的内容后面）。
pub fn[E : @ui.IntoElement] HoverCard::child(
  self : HoverCard,
  child : E,
) -> HoverCard {
  self.children.push(child.into_any())
  self
}

///|
/// 打开延迟（毫秒），默认 600。
pub fn HoverCard::open_delay(self : HoverCard, delay : Double) -> HoverCard {
  self.open_delay = delay
  self
}

///|
/// 关闭延迟（毫秒），默认 300。
pub fn HoverCard::close_delay(self : HoverCard, delay : Double) -> HoverCard {
  self.close_delay = delay
  self
}

///|
/// 是不是套上默认外观（底色、圆角、阴影、内边距），默认套。
pub fn HoverCard::appearance(self : HoverCard, appearance : Bool) -> HoverCard {
  self.appearance = appearance
  self
}

///|
/// 点触发元素切换、点卡片外面收起，没有悬停。触屏平台上默认开。
pub fn HoverCard::tap_to_open(self : HoverCard, tap : Bool) -> HoverCard {
  self.tap_to_open = tap
  self
}

///|
/// 卡片打开或收起时调用，参数是新的状态。
pub fn HoverCard::on_open_change(
  self : HoverCard,
  callback : (Bool, @ui.Window, @ui.App) -> Unit,
) -> HoverCard {
  self.on_open_change = Some(callback)
  self
}

///|
/// 锚定容器的样式：容器是放进父元素里排版、卡片锚定的那个元素（`Popup` 的根），
/// 要让触发元素占满一行，`w_full`、`flex_1` 要加在这里。
pub fn HoverCard::trigger_style(
  self : HoverCard,
  f : (@ui.Div) -> @ui.Div,
) -> HoverCard {
  self.trigger_style = Some(f)
  self
}

///|
/// 在卡片自己的样式之后再追加样式。
pub fn HoverCard::refine(
  self : HoverCard,
  f : (@ui.Div) -> @ui.Div,
) -> HoverCard {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for HoverCard with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend HoverCard with @ui.IntoElement::{into_any}

///|
pub impl @ui.RenderOnce for HoverCard with fn render(self, window, app) {
  let theme = Theme::global()
  let state = window.use_keyed_state(hover_card_states, self.id, () => {
    HoverCardState::new()
  })
  state.open_delay = self.open_delay
  state.close_delay = self.close_delay
  state.on_open_change = self.on_open_change
  let tap = self.tap_to_open
  let open = state.open
  guard self.trigger is Some(trigger) else {
    return @ui.div().id("empty").into_any()
  }
  // 容器要有焦点句柄才收得到里面控件的 focus_in、focus_out；它自己不进 Tab 顺序
  let focus = window.use_focus_handle("\{self.id}#focus").tab_stop(false)
  let container = @ui.div()
    .id("\{self.id}-trigger")
    .track_focus(focus)
    .child(trigger)
  if tap {
    container.on_click((_, window, _) => {
      state.cancel_timer()
      state.set_open(!state.open, window)
    })
    |> ignore
  } else {
    container
    .on_hover((hovering, window, _) => state.trigger_hover(hovering, window))
    .on_focus_in((_, window, _) => {
      // 键盘焦点：立即打开
      state.focus_trigger = true
      state.schedule(true, 0.0, window)
    })
    .on_focus_out((_, window, _) => {
      state.focus_trigger = false
      if !state.hover_trigger && !state.hover_content {
        state.schedule(false, state.close_delay, window)
      }
    })
    |> ignore
  }
  if window.accessibility_recording() {
    container
    .a11y_role(if tap { Button } else { Group })
    .a11y_has_popup(Dialog)
    .a11y_expanded(open)
    .a11y_on_expand((window, _) => {
      state.cancel_timer()
      state.set_open(true, window)
    })
    .a11y_on_collapse((window, _) => state.dismiss(window))
    |> ignore
    if tap {
      container.a11y_merge_descendants() |> ignore
    }
  }
  let sample = @ui.Presence::new(open, id=self.id + "#presence")
    .with_transition(
      @ui.Transition::new(popover_motion_duration).with_easing(
        Custom(@ui.ease_out_cubic),
      ),
    )
    .sample(window)
  let popup = Popup::new(self.id, container)
    .anchor(self.anchor)
    .offset(rem(0.25))
    .fit(SwitchAnchor)
    .on_position(position => {
      state.trigger_bounds = position.anchor
      state.side = Some(position.side())
    })
    .popup_window((window, _) => state.dismiss(window))
    .refine(root => {
      root
      .key_context("KitHoverCard")
      .on_action(cancel, (window, _) => state.dismiss(window))
      |> ignore
      match self.trigger_style {
        Some(f) => f(root)
        None => root
      }
    })
  if !sample.should_render() {
    return @ui.component(popup)
  }
  let progress = sample.progress
  let side = match state.side {
    Some(side) => side
    None =>
      anchor_side(
        @ui.logical_anchor(self.anchor, @ui.LayoutDirection::global(app)),
      )
  }
  let surface = v_flex().id("\{self.id}-card").overflow_hidden()
  if self.appearance {
    surface
    .bg(theme.colors.popover)
    .text_color(theme.colors.popover_foreground)
    .rounded(theme.radius)
    .p(rem(1.0))
    |> ignore
    popover_shadow(surface, strength=progress * progress * progress) |> ignore
  }
  if self.content is Some(build) {
    surface.child(build(state, window, app)) |> ignore
  }
  surface.children(self.children) |> ignore
  if self.refine is Some(f) {
    f(surface) |> ignore
  }
  if window.accessibility_recording() {
    surface.a11y_role(Dialog) |> ignore
    if open {
      surface.a11y_on_dismiss((window, _) => state.dismiss(window)) |> ignore
    } else {
      surface.a11y_hidden() |> ignore
    }
  }
  if open {
    surface.occlude() |> ignore
    if tap {
      // 点卡片外面收起；按在触发元素上是它自己的切换
      surface.on_mouse_down_out((event, window, _) => {
        if !state.trigger_bounds.contains(event.position.x, event.position.y) {
          state.dismiss(window)
          consume_touch_dismiss(window)
        }
      })
      |> ignore
    } else {
      surface.on_hover((hovering, window, _) => {
        state.content_hover(hovering, window)
      })
      |> ignore
    }
  } else {
    // 退场中：挡住鼠标
    surface.child(@ui.div().absolute().top(0.0).left(0.0).size_full().occlude())
    |> ignore
  }
  if progress < 1.0 {
    let (dx, dy) = slide_in_offset(
      Some(side),
      popover_slide_distance * (1.0 - progress),
    )
    let zoom = popover_zoom_start + (1.0 - popover_zoom_start) * progress
    surface.motion_transform({
      translate_x: dx,
      translate_y: dy,
      scale_x: zoom,
      scale_y: zoom,
      rotation: 0.0,
      opacity: progress,
    })
    |> ignore
  }
  @ui.component(popup.content(surface))
}
