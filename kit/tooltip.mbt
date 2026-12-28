// 提示气泡，移植自 gpui-kit 的 `tooltip.rs`（base 和 component 两层，Apache-2.0）。
//
// - `Tooltip`：气泡本身，文字（纯文字或 Markdown）或自定义内容，可以显示动作
//   绑定的快捷键。
// - `with_tooltip` 等：给元素挂上提示。鼠标在元素上停留 `show_delay`（默认
//   500 毫秒）后显示；从一个带提示的元素移到另一个时，前一个的提示在离开后
//   还保留 `grace_period`（默认 300 毫秒），这段时间里进入另一个元素，它的提示
//   不用等延迟、直接接替，气泡从前一个的位置滑过去并变成新的大小（`move_transition`）。
//   按下鼠标收起提示，直到鼠标离开再回来。
// - `TooltipDefaults`：这三个默认值，应用里装一次。
//
// gpui-kit 的提示由窗口根上的一个覆盖层统一显示；这里每个元素自己画自己的提示
// （放在元素里面、用 `deferred` 置顶，位置锚在元素上），窗口里共用一份状态
// 记着当前谁在显示，所以接替、延迟、宽限期的行为相同。窗口根上没有地方放
// 覆盖层，也就不需要它。

///|
/// 提示的全局默认值，应用里用 `TooltipDefaults::install` 装一次，已经打开的
/// 窗口也立刻生效。时间都是毫秒。
pub struct TooltipDefaults {
  priv show_delay : Double
  priv grace_period : Double
  priv move_transition : Bool
}

///|
/// gpui-kit 的默认值：停留 500 毫秒后显示，离开后保留 300 毫秒，接替时有移动过渡。
pub fn TooltipDefaults::new() -> TooltipDefaults {
  { show_delay: 500.0, grace_period: 300.0, move_transition: true, }
}

///|
/// 鼠标要在元素上停多久，提示才显示。
pub fn TooltipDefaults::with_show_delay(
  self : TooltipDefaults,
  delay : Double,
) -> TooltipDefaults {
  { ..self, show_delay: delay, }
}

///|
/// 鼠标离开元素后提示保留多久。这段时间里进入另一个带提示的元素，那个提示
/// 不等延迟直接接替。
pub fn TooltipDefaults::with_grace_period(
  self : TooltipDefaults,
  period : Double,
) -> TooltipDefaults {
  { ..self, grace_period: period, }
}

///|
/// 接替别的提示时，气泡是从前一个的位置移过来、变成新的大小，还是直接出现在
/// 自己的位置。单独出现的提示仍然有淡入。
pub fn TooltipDefaults::with_move_transition(
  self : TooltipDefaults,
  enabled : Bool,
) -> TooltipDefaults {
  { ..self, move_transition: enabled, }
}

///|
pub fn TooltipDefaults::show_delay(self : TooltipDefaults) -> Double {
  self.show_delay
}

///|
pub fn TooltipDefaults::grace_period(self : TooltipDefaults) -> Double {
  self.grace_period
}

///|
pub fn TooltipDefaults::move_transition(self : TooltipDefaults) -> Bool {
  self.move_transition
}

///|
let installed_tooltip_defaults : Ref[TooltipDefaults?] = Ref(None)

///|
/// 装成整个应用的默认值，并让窗口重画。
pub fn TooltipDefaults::install(self : TooltipDefaults, app : @ui.App) -> Unit {
  installed_tooltip_defaults.val = Some(self)
  app.refresh_windows()
}

///|
/// 现在生效的默认值：装过就是装的，没装过是 `TooltipDefaults::new()`。
pub fn TooltipDefaults::global() -> TooltipDefaults {
  match installed_tooltip_defaults.val {
    Some(defaults) => defaults
    None => TooltipDefaults::new()
  }
}

///|
priv enum TooltipBody {
  Text(RichText)
  Element((@ui.Window, @ui.App) -> @ui.AnyElement)
}

///|
/// 提示气泡：一段文字（纯文字或 Markdown）或者自定义内容，右边可以带快捷键。
///
/// 本身只是一个元素，可以直接放在界面里；挂到别的元素上用 `with_tooltip_content`。
pub struct Tooltip {
  priv body : TooltipBody
  priv mut key_binding : Kbd?
  priv mut action : (@ui.Action, String?)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 文字提示。
pub fn Tooltip::new(text : String) -> Tooltip {
  { body: Text(Plain(text)), key_binding: None, action: None, refine: None, }
}

///|
/// 文字提示，文字可以是 Markdown。
pub fn Tooltip::rich(text : RichText) -> Tooltip {
  { body: Text(text), key_binding: None, action: None, refine: None, }
}

///|
/// 自定义内容，每次画气泡时调用。
pub fn Tooltip::element(
  builder : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Tooltip {
  { body: Element(builder), key_binding: None, action: None, refine: None, }
}

///|
/// 在右边显示动作 `action` 现在绑定的快捷键，没有绑定时不显示。`context` 是
/// 按键上下文，不给时按焦点现在的位置找；写法见 `Kbd::binding_for_action`。
pub fn Tooltip::action(
  self : Tooltip,
  action : @ui.Action,
  context? : String,
) -> Tooltip {
  self.action = Some((action, context))
  self
}

///|
/// 直接给定要显示的快捷键。给了它就不再按动作查。
pub fn Tooltip::key_binding(self : Tooltip, key_binding : Kbd?) -> Tooltip {
  self.key_binding = key_binding
  self
}

///|
/// 在气泡自己的样式之后再追加样式（比如最大宽度）。
pub fn Tooltip::refine(self : Tooltip, f : (@ui.Div) -> @ui.Div) -> Tooltip {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Tooltip with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Tooltip with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let key_binding = match self.key_binding {
    Some(kbd) => Some(kbd)
    None =>
      match self.action {
        Some((action, context)) =>
          Kbd::binding_for_action(action, window, context?)
        None => None
      }
  }
  let text_size = rem(0.875)
  let line_height = rem(1.25)
  // 气泡四周的外边距把它和触发元素隔开（gpui-kit 的 `m_3`）
  let margin = rem(0.75)
  let viewport_width = window.safe_bounds().width
  // 气泡能超出窗口时，窄窗口里不必挤成很多行
  let viewport_width = if window.app().popup_windows() {
    viewport_width.max(rem(24.0))
  } else {
    viewport_width
  }
  // 和 gpui-kit 一样：横排的容器，文字在左、快捷键在右，两端对齐，中间留 `gap_3`；
  // 文字容器 `min_w_0`，窗口放不下时在它里面换行，快捷键 `flex_shrink_0` 不被压缩
  let bubble = h_flex()
    .m(margin)
    .bg(theme.tokens.popover)
    .text_color(c.popover_foreground)
    .border(1.0)
    .border_color(c.border)
    .shadow_md()
    .rounded(theme.radius)
    .justify_between()
    .py(rem(0.125))
    .px(rem(0.5))
    .text_size(text_size)
    .line_height(line_height)
    .gap(rem(0.75))
    // 窗口放不下就换行，不超出窗口（再扣掉窗口边距）
    .max_w((viewport_width - margin * 2.0 - 8.0).max(rem(4.0)))
  if theme.font_family != "" {
    bubble.font_family(theme.font_family) |> ignore
  }
  let content = @ui.div().min_w(0.0).overflow_hidden()
  match self.body {
    Text(text) =>
      content.child(
        text.render(
          window,
          "tooltip-text",
          c.popover_foreground,
          text_size,
          line_height,
          rem(0.5),
        ),
      )
      |> ignore
    Element(builder) => content.child(builder(window, app)) |> ignore
  }
  bubble.child(content) |> ignore
  if key_binding is Some(kbd) {
    bubble.child(
      @ui.div()
      .text_size(rem(0.75))
      .line_height(rem(1.0))
      .flex_none()
      .text_color(c.muted_foreground)
      .child(kbd.appearance(false)),
    )
    |> ignore
  }
  if window.accessibility_recording() {
    // 提示气泡：名字取里面的文字；读屏的关闭手势收起它
    bubble
    .a11y_role(Tooltip)
    .a11y_on_dismiss((window, _) => hide_tooltip(window))
    |> ignore
  }
  match self.refine {
    Some(f) => f(bubble).into_any()
    None => bubble.into_any()
  }
}

// ---- 挂在元素上的提示 ----

///|
/// 气泡淡入的时长，毫秒。
let tooltip_enter_duration : Double = 150.0

///|
/// 气泡接替别的气泡时，移动、变大小的时长，毫秒。
let tooltip_slide_duration : Double = 200.0

///|
/// 气泡淡入时从触发元素那边滑出来的距离。
let tooltip_enter_distance : Float = 4.0

///|
/// 提示放在窗口边上时留的边距。
let tooltip_window_margin : Float = 4.0

///|
/// 提示的叠放优先级，在弹出框、菜单、下拉（200）之上。
pub let tooltip_priority : Int32 = 300

///|
/// 一个触发元素的状态，按元素跨帧保存。
priv struct TooltipTrigger {
  /// 窗口里唯一的名字：元素路径加 id
  key : String
  mut hovered : Bool
  /// 排队等显示时 `TooltipHub::cancel_epoch` 的值：之后有人收起了所有提示（按下、
  /// `hide_tooltip`），排着的显示就作废
  mut pending_epoch : Int32
  /// 等待显示：到了这个时间还停在元素上就显示
  mut show_at : Double?
  /// 上一帧画出来的元素范围
  mut bounds : @scene.Bounds
  /// 上一次定位时气泡在元素的哪一侧：淡入的滑动方向要在定位之前定，取上一帧的
  mut side : @ui.Placement?
}

///|
let tooltip_triggers : @ui.KeyedState[TooltipTrigger] = @ui.KeyedState::new()

///|
/// 气泡接替另一个气泡时的移动。
priv struct TooltipSwitch {
  /// 第几次显示，和气泡动画的编号一致
  epoch : Int32
  /// 起点：前一个触发元素中心相对这一个的水平位移
  dx : Float
  /// 前一个气泡的大小
  from_size : (Float, Float)
  /// 两个触发元素在同一行（纵向相差不到 10）时才移动、变大小
  same_row : Bool
  /// 这个气泡自然的大小，画出来后才量得到
  mut natural : (Float, Float)?
}

///|
/// 一个窗口里所有提示共用的状态：现在是谁的气泡在显示。
priv struct TooltipHub {
  mut owner : String?
  /// 触发元素已经离开，气泡保留到这个时间；元素还在鼠标下时为 `None`
  mut deadline : Double?
  /// 每次有触发元素开始显示就加一
  mut epoch : Int32
  /// 当前气泡的触发元素范围和气泡大小，接替时给下一个用
  mut anchor : @scene.Bounds?
  mut size : (Float, Float)?
  mut switch : TooltipSwitch?
  /// 按下鼠标收起提示的那个触发元素的范围：鼠标移出它之前，落在同一范围的触发元素
  /// 都不再显示。放在窗口级而不是元素上，因为被移走或换掉的元素不会再报告
  /// 鼠标离开
  mut pressed : @scene.Bounds?
  /// 每次收起所有提示加一
  mut cancel_epoch : Int32
}

///|
let tooltip_hubs : Array[(@ui.Window, TooltipHub)] = []

///|
fn tooltip_hub(window : @ui.Window) -> TooltipHub {
  for entry in tooltip_hubs {
    if physical_equal(entry.0, window) {
      return entry.1
    }
  }
  let hub : TooltipHub = {
    owner: None,
    deadline: None,
    epoch: 0,
    anchor: None,
    size: None,
    switch: None,
    pressed: None,
    cancel_epoch: 0,
  }
  tooltip_hubs.push((window, hub))
  hub
}

///|
/// 现在有没有气泡在显示（或者刚离开、还在宽限期里）。
fn TooltipHub::is_active(self : TooltipHub, now : Double) -> Bool {
  if self.owner is None {
    return false
  }
  match self.deadline {
    None => true
    Some(deadline) => now < deadline
  }
}

///|
/// 触发元素 `trigger` 开始显示它的气泡。别的气泡还在显示或在宽限期里时是接替。
fn TooltipHub::claim(
  self : TooltipHub,
  trigger : TooltipTrigger,
  now : Double,
) -> Unit {
  let switching = self.is_active(now) && self.owner != Some(trigger.key)
  let previous = self.anchor
  let previous_size = self.size
  self.epoch += 1
  self.owner = Some(trigger.key)
  self.deadline = None
  self.switch = match (switching, previous, previous_size) {
    (true, Some(from), Some(from_size)) => {
      let to = trigger.bounds
      Some({
        epoch: self.epoch,
        dx: from.x + from.width / 2.0 - (to.x + to.width / 2.0),
        from_size,
        same_row: (to.y - from.y).abs() < 10.0,
        natural: None,
      })
    }
    _ => None
  }
}

///|
/// 收起气泡，不留宽限期。
fn TooltipHub::release(self : TooltipHub) -> Unit {
  self.owner = None
  self.deadline = None
  self.anchor = None
  self.size = None
  self.switch = None
}

///|
/// 收起所有提示，也取消还在排队等显示的：不留宽限期（gpui-kit 的 `hide`）。
fn TooltipHub::hide(self : TooltipHub) -> Unit {
  self.release()
  self.cancel_epoch += 1
}

///|
/// 这一帧这个触发元素要不要显示气泡，顺带推进状态：宽限期过了收起，等待的
/// 延迟到了开始显示。还要等时请求到点重画。
fn tooltip_visible(
  trigger : TooltipTrigger,
  hub : TooltipHub,
  window : @ui.Window,
  now : Double,
) -> Bool {
  if hub.owner == Some(trigger.key) {
    if hub.is_active(now) {
      match hub.deadline {
        Some(deadline) => window.request_frame_at(deadline)
        None => ()
      }
      return true
    }
    hub.release()
  }
  if trigger.hovered &&
    trigger.pending_epoch == hub.cancel_epoch &&
    trigger.show_at is Some(at) {
    if now >= at {
      trigger.show_at = None
      hub.claim(trigger, now)
      return true
    }
    window.request_frame_at(at)
  }
  false
}

///|
/// 画出气泡：定位在触发元素（父元素）一侧，放不下时翻到对侧、收进窗口；淡入时
/// 从触发元素那边滑出来，接替别的气泡时从它的位置移过来并变成新的大小。
fn tooltip_overlay(
  hub : TooltipHub,
  trigger : TooltipTrigger,
  placement : @ui.Placement?,
  content : @ui.AnyElement,
) -> @ui.AnyElement {
  let epoch = hub.epoch
  let switch = match hub.switch {
    Some(s) if s.epoch == epoch => Some(s)
    _ => None
  }
  let positioner = @ui.Positioner::side()
    .margin(tooltip_window_margin)
    .popup_window(
      on_dismiss=(window, _) => hide_tooltip(window),
      interactive=false,
    )
    .on_position(resolved => {
      trigger.side = Some(resolved.side())
      hub.anchor = Some(resolved.anchor)
      hub.size = Some((resolved.bounds.width, resolved.bounds.height))
    })
  if placement is Some(placement) {
    positioner.placement(placement) |> ignore
  }
  let defaults = TooltipDefaults::global()
  let animated = match switch {
    Some(s) if s.same_row && defaults.move_transition => {
      // 内层按自己的大小排，外层的大小从前一个气泡渐变到它，超出的部分裁掉
      let inner = @ui.div()
        .flex_none()
        .child(content)
        .child(
          @ui.div()
          .absolute()
          .top(0.0)
          .left(0.0)
          .size_full()
          .flex()
          .child(
            @ui.canvas((bounds, _) => {
              s.natural = Some((bounds.width, bounds.height))
            }).flex_1(),
          ),
        )
      @ui.with_animation(
        @ui.div().flex().flex_row().items_start().overflow_hidden().child(inner),
        @ui.Animation::new(tooltip_slide_duration).with_easing(
          @ui.ease_in_out_cubic,
        ),
        (outer, t) => {
          outer.translate(s.dx * (1.0 - t), 0.0) |> ignore
          match s.natural {
            Some((width, height)) if t < 1.0 && (width, height) != s.from_size => {
              let (from_width, from_height) = s.from_size
              outer
              .w(from_width + (width - from_width) * t)
              .h(from_height + (height - from_height) * t)
            }
            Some(_) => outer
            None => outer.w(s.from_size.0).h(s.from_size.1)
          }
        },
        id="tooltip-slide-\{epoch}",
      )
    }
    Some(_) => content
    None =>
      @ui.with_animation(
        @ui.div().child(content),
        @ui.Animation::new(tooltip_enter_duration).with_easing(
          @ui.ease_out_cubic,
        ),
        (wrapper, t) => {
          let (dx, dy) = slide_in_offset(
            trigger.side,
            tooltip_enter_distance * (1.0 - t),
          )
          wrapper.opacity(t).translate(dx, dy)
        },
        id="tooltip-enter-\{epoch}",
      )
  }
  @ui.AnyElement::new(
    @ui.deferred(positioner.child(animated)).with_priority(tooltip_priority),
  )
}

///|
/// 给元素挂上提示，内容由 `build` 每次显示时构造（一般是一个 `Tooltip`，也可以是
/// 任何元素）。`id` 在同一个父元素下要唯一，状态按它跨帧保存。要在 `render`
/// 里调用（需要 `window`）。
///
/// - `placement`：偏好放在元素的哪一侧，放不下时翻到对侧；不给时偏好上方。
/// - `show_delay`：这一个元素的显示延迟（毫秒），不给时用
///   `TooltipDefaults::show_delay`；0 表示鼠标一进来就显示。
pub fn with_managed_tooltip(
  element : @ui.Div,
  id : String,
  window : @ui.Window,
  build : (@ui.Window, @ui.App) -> @ui.AnyElement,
  placement? : @ui.Placement,
  show_delay? : Double,
) -> @ui.Div {
  let trigger = window.use_keyed_state(tooltip_triggers, id + "#tooltip", () => {
    key: "\{window.global_element_id()}/\{id}",
    hovered: false,
    pending_epoch: 0,
    show_at: None,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    side: None,
  })
  let hub = tooltip_hub(window)
  element
  .on_hover((hovered, window, app) => {
    let now = app.now()
    if hovered {
      // 按下收起提示之后，鼠标没移出这个范围就不再显示（包括按下期间悬停状态
      // 变了、松开后又算进入的那一下）
      if hub.pressed == Some(trigger.bounds) {
        return
      }
      trigger.hovered = true
      let defaults = TooltipDefaults::global()
      let delay = show_delay.unwrap_or(defaults.show_delay())
      if hub.is_active(now) || delay <= 0.0 {
        trigger.show_at = None
        if hub.owner != Some(trigger.key) || !hub.is_active(now) {
          hub.claim(trigger, now)
        } else {
          hub.deadline = None
        }
      } else {
        trigger.pending_epoch = hub.cancel_epoch
        trigger.show_at = Some(now + delay)
      }
    } else {
      trigger.hovered = false
      trigger.show_at = None
      if hub.owner == Some(trigger.key) && hub.deadline is None {
        hub.deadline = Some(now + TooltipDefaults::global().grace_period())
      }
    }
    window.refresh()
  })
  .on_mouse_down(Left, (_, window, _) => {
    // 左键按在触发元素上：收起所有提示，到鼠标移出这个元素为止不再显示
    hub.pressed = Some(trigger.bounds)
    trigger.show_at = None
    hub.hide()
    window.refresh()
  })
  // 记下元素的范围：接替别的气泡时，要知道它们差多远
  .child(
    @ui.div()
    .absolute()
    .top(0.0)
    .left(0.0)
    .size_full()
    .flex()
    .child(
      @ui.canvas((bounds, window) => {
        trigger.bounds = bounds
        // 按下的状态在鼠标第一次移出元素时结束（窗口级的监听，元素被移走了
        // 也照样结束）
        if hub.pressed is Some(pressed) {
          window.on_mouse_event((event, phase, window, _) => {
            if phase is Capture &&
              event is Move(move_event) &&
              !pressed.contains(move_event.position.x, move_event.position.y) &&
              hub.pressed == Some(pressed) {
              hub.pressed = None
              window.refresh()
            }
          })
        }
      }).flex_1(),
    ),
  )
  |> ignore
  if tooltip_visible(trigger, hub, window, window.app().now()) {
    element.child(
      tooltip_overlay(hub, trigger, placement, build(window, window.app())),
    )
    |> ignore
  }
  element
}

///|
/// 给元素挂上一个 `Tooltip`（文字、Markdown、快捷键、自定义内容），参数见
/// `with_managed_tooltip`。
pub fn with_tooltip_content(
  element : @ui.Div,
  id : String,
  tooltip : Tooltip,
  window : @ui.Window,
  placement? : @ui.Placement,
  show_delay? : Double,
) -> @ui.Div {
  with_managed_tooltip(
    element,
    id,
    window,
    (_, _) => @ui.component(tooltip),
    placement?,
    show_delay?,
  )
}

///|
/// 给元素加提示文字。`id` 在同一个父元素下要唯一，用来跨帧记住鼠标什么时候
/// 进入的。要在 `render` 里调用（需要 `window`）。要快捷键、Markdown、自定义
/// 内容、位置和延迟用 `with_tooltip_content`。
pub fn with_tooltip(
  element : @ui.Div,
  id : String,
  text : String,
  window : @ui.Window,
) -> @ui.Div {
  with_tooltip_content(element, id, Tooltip::new(text), window)
}

///|
/// 收起这个窗口里所有的提示（正在显示的、宽限期里的、排队等着显示的），不留
/// 宽限期；鼠标还停在原来的元素上时不会再显示，要等鼠标离开再进入。右键菜单、
/// 弹出的菜单打开时调用它（gpui-kit 的 `ContextMenu` 打开时收起提示）。
pub fn hide_tooltip(window : @ui.Window) -> Unit {
  tooltip_hub(window).hide()
  window.refresh()
}
