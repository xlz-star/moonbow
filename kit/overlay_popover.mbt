// 弹出框组件（component 层，移植自 gpui-kit 的 `popover.rs`），建在 `popover.mbt`
// 的 `PopoverState` 和 `Popup` 上：外观、入场退场动画、箭头，受控和自己记着
// 状态两种用法。

///|
/// 弹出框箭头的长度（gpui-kit 的 `0.375rem`）。
let popover_arrow_depth : Float = 0.375

///|
/// 弹出框、菜单、下拉的外圈描边色，和 `popover_shadow` 里的 1 像素环同色。
fn popover_ring() -> @scene.Rgba {
  with_alpha(Theme::global().colors.foreground, 0.1)
}

///|
/// 弹出框：点触发元素打开，内容画在所有元素上面，点外面、按 Esc 或再点触发
/// 元素关闭。
///
/// - 打开状态：自己记着（`default_open` 给初始值），或者受控（`open` 每次渲染给
///   当前值，用户操作通过 `on_open_change` 报告，由调用方改状态）。
/// - 焦点：打开时移进内容，关闭时还给打开前有焦点的元素。
/// - 键盘：触发元素上回车、空格切换；内容里回车、空格留给里面的控件，Esc 关闭。
///   要在 `setup` 里登记按键。
/// - 位置：用 `anchor` 指定弹出框自己的锚角贴在触发元素的哪个角（默认 `TopLeft`：
///   在下方、左边对齐），放不下时翻到对侧、收进窗口。
/// - 动画：淡入加缩放加从触发元素的边缘滑出，退场时淡出，减少动态效果时没有。
/// - 容器：块级元素（和 gpui-kit 相同），放在纵向容器里时占满一行，触发元素也
///   跟着占满；要触发元素按内容定宽，把它放进 `flex_row()` 的容器里。
///
/// ```mbt nocheck
/// Popover::new("menu")
///   .trigger(Button::new("open").label("打开"))
///   .content((_, _) => div().child("内容").into_any())
/// ```
pub struct Popover {
  priv id : String
  priv mut anchor : @ui.Anchor
  priv mut offset : Float?
  priv mut boundary : @scene.Bounds?
  priv mut arrow : Bool
  priv mut default_open : Bool
  priv mut open : Bool?
  priv mut tracked : @ui.FocusHandle?
  priv mut trigger : ((Bool, @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut content : ((PopoverState, @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv children : Array[@ui.AnyElement]
  priv mut trigger_style : ((@ui.Div) -> @ui.Div)?
  priv mut mouse_button : @ui.MouseButton
  priv mut appearance : Bool
  priv mut overlay_closable : Bool
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut flip : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建弹出框。`id` 在同一个父元素下要唯一，打开状态和焦点按它保存。
pub fn Popover::new(id : String) -> Popover {
  {
    id,
    anchor: TopLeft,
    offset: None,
    boundary: None,
    arrow: false,
    default_open: false,
    open: None,
    tracked: None,
    trigger: None,
    content: None,
    children: [],
    trigger_style: None,
    mouse_button: Left,
    appearance: true,
    overlay_closable: true,
    on_open_change: None,
    flip: true,
    refine: None,
  }
}

///|
/// 弹出框自己的锚角，默认 `TopLeft`。这说的是弹出框的哪个角贴在触发元素上，
/// 不是触发元素的哪个角：`TopLeft` 在触发元素下方、左边对齐；`BottomRight` 在
/// 上方、右边对齐；`LeftCenter` 在右边、垂直居中。
pub fn Popover::anchor(self : Popover, anchor : @ui.Anchor) -> Popover {
  self.anchor = anchor
  self
}

///|
/// 弹出框（有箭头时是箭头尖）和触发元素的间距，默认 0.25rem。
pub fn Popover::offset(self : Popover, offset : Float) -> Popover {
  self.offset = Some(offset)
  self
}

///|
/// 让弹出框收进 `boundary`（窗口坐标）而不是整个窗口，比如触发元素所在的
/// 分栏。和窗口一样留 8 像素边距。
pub fn Popover::boundary(self : Popover, boundary : @scene.Bounds) -> Popover {
  self.boundary = Some(boundary)
  self
}

///|
/// 显示指向触发元素的箭头，默认没有。箭头跟着锚角对准触发元素上对应的点，
/// 底边避开圆角；用弹出框自己的底色（`refine` 里设了纯色底就用它）。
pub fn Popover::arrow(self : Popover, arrow : Bool) -> Popover {
  self.arrow = arrow
  self
}

///|
/// 放不下时是不是先翻到触发元素的对侧再平移收进窗口，默认翻。关掉就和
/// gpui-kit 一样只平移，弹出框会盖住触发元素。
pub fn Popover::flip(self : Popover, flip : Bool) -> Popover {
  self.flip = flip
  self
}

///|
/// 用哪个鼠标键切换，默认左键。
pub fn Popover::mouse_button(
  self : Popover,
  button : @ui.MouseButton,
) -> Popover {
  self.mouse_button = button
  self
}

///|
/// 触发元素，一般是一个按钮（不用给它设 `on_click`）。
pub fn[E : @ui.IntoElement] Popover::trigger(
  self : Popover,
  trigger : E,
) -> Popover {
  let element = trigger.into_any()
  self.trigger = Some((_, _, _) => element)
  self
}

///|
/// 触发元素由回调构造，第一个参数是弹出框现在是否打开，用来让触发元素显示
/// 打开时的样子（比如 `Button::selected(open)`）。
pub fn Popover::trigger_with(
  self : Popover,
  trigger : (Bool, @ui.Window, @ui.App) -> @ui.AnyElement,
) -> Popover {
  self.trigger = Some(trigger)
  self
}

///|
/// 初始是否打开，只在状态第一次建立时用。给了 `open` 就用不上它。
pub fn Popover::default_open(self : Popover, open : Bool) -> Popover {
  self.default_open = open
  self
}

///|
/// 受控：由调用方决定是否打开。要配合 `on_open_change` 处理用户的操作，
/// 不改状态的话下一次渲染会被拉回去。
pub fn Popover::open(self : Popover, open : Bool) -> Popover {
  self.open = Some(open)
  self
}

///|
/// 打开状态变化时调用，参数是新的状态。只有用户的操作（点击、按键、点外面、
/// `PopoverState::dismiss`）会调用，受控的 `open` 同步进来时不调用。
pub fn Popover::on_open_change(
  self : Popover,
  callback : (Bool, @ui.Window, @ui.App) -> Unit,
) -> Popover {
  self.on_open_change = Some(callback)
  self
}

///|
/// 在触发元素的容器上追加样式。容器是排进父元素布局、弹出框锚定的那个元素，
/// 想让触发元素撑满它所在的位置，`w_full`、`flex_1` 要加在这里。
pub fn Popover::trigger_style(
  self : Popover,
  f : (@ui.Div) -> @ui.Div,
) -> Popover {
  self.trigger_style = Some(f)
  self
}

///|
/// 点弹出框外面是否关闭，默认关闭。
pub fn Popover::overlay_closable(self : Popover, closable : Bool) -> Popover {
  self.overlay_closable = closable
  self
}

///|
/// 打开时显示的内容，打开期间每帧调用，不要在里面新建实体。
pub fn Popover::content(
  self : Popover,
  content : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Popover {
  self.content = Some((_, window, app) => content(window, app))
  self
}

///|
/// 同 `content`，回调里拿到 `PopoverState`：可以关闭弹出框、读焦点句柄。
pub fn Popover::content_with_state(
  self : Popover,
  content : (PopoverState, @ui.Window, @ui.App) -> @ui.AnyElement,
) -> Popover {
  self.content = Some(content)
  self
}

///|
/// 内容里追加子元素，排在 `content` 的返回值后面。
pub fn[E : @ui.IntoElement] Popover::child(
  self : Popover,
  child : E,
) -> Popover {
  self.children.push(child.into_any())
  self
}

///|
pub impl @ui.ParentElement for Popover with fn add_children(self, children) {
  self.children.append(children)
}

///|
/// 是否带自己的外观（底色、阴影、圆角、内边距），默认带。不带时内容原样显示，
/// 外观自己用 `refine` 或在内容里画。
pub fn Popover::appearance(self : Popover, appearance : Bool) -> Popover {
  self.appearance = appearance
  self
}

///|
/// 打开时把焦点移到这个句柄，不给就移到弹出框内容自己上。
pub fn Popover::track_focus(
  self : Popover,
  handle : @ui.FocusHandle,
) -> Popover {
  self.tracked = Some(handle)
  self
}

///|
/// 在弹出框内容的容器上追加样式，在它自己的样式之后调用。
pub fn Popover::refine(self : Popover, f : (@ui.Div) -> @ui.Div) -> Popover {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Popover with fn into_any(self) {
  @ui.component(self)
}

///|
/// 箭头：底边贴着弹出框边缘，尖端指向触发元素。三角形用底色填上，底边的接缝
/// 补一块同色的矩形盖住描边，两条斜边用外圈描边色描出来。
fn paint_arrow(
  window : @ui.Window,
  bounds : @scene.Bounds,
  position : @ui.ResolvedPosition,
  depth : Float,
  radius : Float,
  background : @scene.Rgba,
  ring : @scene.Rgba,
  outline : Bool,
) -> Unit {
  let arrow = position.arrow(depth, radius~)
  let (a, tip, b) = arrow.points
  // 路径按弹出框左上角为原点，位置不同的弹出框共用同一份光栅化结果
  let ox = bounds.x
  let oy = bounds.y
  let triangle = @vector.Path::new()
    .move_to(a.x - ox, a.y - oy)
    .line_to(tip.x - ox, tip.y - oy)
    .line_to(b.x - ox, b.y - oy)
    .close()
  window.paint_path(triangle, ox, oy, background)
  window.paint_quad(arrow.join_bounds(1.0), background~)
  if outline {
    let slopes = @vector.Path::new()
      .move_to(a.x - ox, a.y - oy)
      .line_to(tip.x - ox, tip.y - oy)
      .line_to(b.x - ox, b.y - oy)
    window.paint_path(
      slopes,
      ox,
      oy,
      ring,
      style=@vector.PathStyle::stroke(1.0),
    )
  }
}

///|
pub impl @ui.RenderOnce for Popover with fn render(self, window, app) {
  let theme = Theme::global()
  let focus = window.use_focus_handle(self.id + "#popover-focus")
  let state = window.use_keyed_state(popover_states, self.id + "#popover", () => {
    PopoverState::new(self.default_open, focus, window)
  })
  state.focus = focus
  state.tracked = self.tracked
  state.touch()
  state.on_open_change = self.on_open_change
  if self.open is Some(open) {
    state.sync_open(open, window)
  }
  let open = state.is_open()
  // 每帧都要采样：状态按 id 记，一帧没用到就丢了
  let sample = @ui.Presence::new(open, id=self.id + "#presence")
    .with_transition(
      @ui.Transition::new(popover_motion_duration).with_easing(
        Custom(@ui.ease_out_cubic),
      ),
    )
    .sample(window)
  guard self.trigger is Some(build_trigger) else {
    return @ui.div().id("empty").into_any()
  }
  let trigger = build_trigger(open, window, app)
  let arrow_size = if self.arrow { rem(popover_arrow_depth) } else { 0.0 }
  let offset = self.offset.unwrap_or(rem(0.25)) + arrow_size
  let resolved : Ref[@ui.ResolvedPosition?] = Ref(None)
  let button = self.mouse_button
  let trigger_style = self.trigger_style
  let popup = Popup::new(self.id, trigger)
    .anchor(self.anchor)
    .offset(offset)
    .fit(if self.flip { SwitchAnchor } else { Snap })
    .on_position(position => {
      resolved.val = Some(position)
      state.side = Some(position.side())
      state.touch()
    })
    .popup_window((window, _) => state.dismiss(window))
    .refine(root => {
      root
      .key_context("Popover")
      .on_action(confirm, (window, _) => state.toggle(window))
      .on_mouse_down(button, (_, window, _) => {
        window.stop_propagation()
        // 点触发元素时，内容的“点外面关闭”先执行：已经关了就不再切换回来
        if state.is_open() == open {
          state.toggle(window)
        }
      })
      |> ignore
      if window.accessibility_recording() {
        // 触发元素合成一个“会弹出对话框的按钮”：点击、展开、收起都切换弹出框
        root
        .a11y_role(Button)
        .a11y_merge_descendants()
        .a11y_has_popup(Dialog)
        .a11y_expanded(open)
        .a11y_on_action(Click, (_, window, _) => {
          if state.is_open() == open {
            state.toggle(window)
          }
        })
        .a11y_on_expand((window, _) => state.show(window))
        .a11y_on_collapse((window, _) => state.dismiss(window))
        |> ignore
      }
      match trigger_style {
        Some(f) => f(root)
        None => root
      }
    })
  if self.boundary is Some(boundary) {
    popup.boundary(boundary) |> ignore
  }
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
  let surface = v_flex().id("content")
  if self.appearance {
    surface
    .bg(theme.colors.popover)
    .text_color(theme.colors.popover_foreground)
    .rounded(theme.radius)
    .p(rem(0.75))
    |> ignore
    // 入场时阴影跟着淡入，不让它在半透明的面板下透出来
    popover_shadow(surface, strength=progress * progress * progress) |> ignore
  }
  if self.content is Some(build) {
    surface.child(build(state, window, app)) |> ignore
  }
  surface.children(self.children) |> ignore
  let surface = match self.refine {
    Some(f) => f(surface)
    None => surface
  }
  if window.accessibility_recording() {
    // 弹出框的内容：非模态的对话框，读屏的关闭手势和 Esc 一样关闭它；退场中的不再够得着
    surface.a11y_role(Dialog) |> ignore
    if open {
      surface.a11y_on_dismiss((window, _) => state.dismiss(window)) |> ignore
    } else {
      surface.a11y_hidden() |> ignore
    }
  }
  if self.arrow {
    let background = match surface.style().background {
      Some(Solid(color)) => color
      _ => theme.colors.popover
    }
    let outline = self.appearance
    let radius = theme.radius
    let ring = popover_ring()
    surface.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size_full()
      .flex()
      .child(
        @ui.canvas((bounds, window) => {
          if resolved.val is Some(position) {
            paint_arrow(
              window, bounds, position, arrow_size, radius, background, ring, outline,
            )
          }
        }).flex_1(),
      ),
    )
    |> ignore
  }
  if open {
    surface
    .occlude()
    .key_context("PopoverContent")
    .track_focus(focus)
    .on_action(cancel, (window, _) => state.dismiss(window))
    |> ignore
    if self.overlay_closable {
      surface.on_mouse_down_out((_, window, app) => {
        if !state.has_nested_popup() {
          state.dismiss(window)
          consume_touch_dismiss(window)
        } else {
          // 里面再打开的弹层画在这个范围之外：按在它上面不是点外面，按在
          // 两者之外时它自己也会在这次按下里关掉。等这次按下处理完再看
          app.after(0.0, _ => {
            if !state.has_nested_popup() {
              state.dismiss(window)
            }
          })
          |> ignore
        }
      })
      |> ignore
    }
  } else {
    // 退场中：盖一层挡住鼠标，里面的控件不再响应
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

///|
/// 弹出框的按键（gpui-kit 的 `init`）：触发元素所在的容器里回车、空格切换，Esc
/// 关闭；内容里 Esc 关闭，回车、空格绑到 `NoAction`：内容在键盘分发树里还挂在
/// 外层容器下面，不盖住的话里面的回车、空格会触发外面的触发元素或对话框，它们
/// 留给里面的控件（输入框要打空格）。
fn overlay_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("escape", cancel, context="Popover"),
    @ui.KeyBinding::new("enter", confirm, context="Popover"),
    @ui.KeyBinding::new("space", confirm, context="Popover"),
    @ui.KeyBinding::new("escape", cancel, context="PopoverContent"),
    @ui.KeyBinding::new("enter", @ui.no_action(), context="PopoverContent"),
    @ui.KeyBinding::new("space", @ui.no_action(), context="PopoverContent"),
  ]
}
