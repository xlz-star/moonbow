// 第二批组件（图表、时间选择、步骤条、轮播、取色器、描述列表、悬停卡片、评分、
// 设置页、通知、停靠面板）共用的小工具。组件各自的文件里不再重复写：
//
// - `cb_activatable`：让一个元素像按钮一样获得焦点、被回车或空格激活；
// - `cb_svg`、`CbIcon`：这批组件额外用到的 Lucide 图标（`icons` 包里没有），
//   写法和 `icons` 包一致：24x24 画布、2 px 圆头描边、颜色只看 alpha；
// - `cb_*_text`：组件里用户可见的默认文字都收在各组件文件里的一个常量块，
//   这里放跨组件共用的几条。

///|
/// 触屏上正在输入。
fn typing_on_touch(window : @ui.Window) -> Bool {
  window.touch_input() && window.accepts_text_input()
}

///|
/// 触屏上正在输入时点这个控件，焦点留在输入框、软键盘不收，和系统控件一样。
fn keep_typing(control : @ui.Div) -> @ui.Div {
  control.on_mouse_down(Left, (_, window, _) => {
    if typing_on_touch(window) {
      window.prevent_default()
    }
  })
}

///|
/// 把 `element` 变成可激活的元素：有焦点句柄（Tab 能到）、用键盘切到时画焦点环、
/// 点击或获得焦点时按回车、空格都调用 `on_activate`（回车、空格走组件库登记的
/// `KitButton` 按键上下文，需要先 `setup`）。键盘激活时事件的位置是原点、没有修饰键。
fn cb_activatable(
  element : @ui.Div,
  id : String,
  window : @ui.Window,
  radius~ : Float,
  on_activate : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
  tab_stop~ : Bool = true,
  line~ : FocusLine = Outside,
) -> @ui.Div {
  let focus = window.use_focus_handle(id).tab_stop(tab_stop)
  keep_typing(element)
  .id(id)
  .track_focus(focus)
  .key_context("KitButton")
  .cursor_pointer()
  .on_click(on_activate)
  .on_action(press, (window, app) => {
    on_activate(
      { position: { x: 0.0, y: 0.0, }, modifiers: @ui.Modifiers::none(), },
      window,
      app,
    )
  })
  |> ignore
  if focus.is_focus_visible(window) {
    focus_ring(element, radius~, line~) |> ignore
  }
  element
}

///|
/// 把图标的图元拼成 Lucide 格式的 SVG，`fill` 是填充色（`none` 或 `black`）。
fn cb_svg(body : String, fill~ : String = "none") -> String {
  "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" fill=\"\{fill}\" stroke=\"black\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\">\{body}</svg>"
}

///|
/// 这批组件额外用到的图标，对应 Lucide 同名图标（ISC 许可，见 `icons/LICENSE`）。
priv enum CbIcon {
  Star
  StarFilled
  GripVertical
  PanelBottom
  Pipette
}

///|
fn CbIcon::svg(self : CbIcon) -> String {
  let star = "<path d=\"M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z\"/>"
  match self {
    Star => cb_svg(star)
    StarFilled => cb_svg(star, fill="black")
    GripVertical =>
      cb_svg(
        "<circle cx=\"9\" cy=\"12\" r=\"1\"/><circle cx=\"9\" cy=\"5\" r=\"1\"/><circle cx=\"9\" cy=\"19\" r=\"1\"/><circle cx=\"15\" cy=\"12\" r=\"1\"/><circle cx=\"15\" cy=\"5\" r=\"1\"/><circle cx=\"15\" cy=\"19\" r=\"1\"/>",
      )
    PanelBottom =>
      cb_svg(
        "<rect width=\"18\" height=\"18\" x=\"3\" y=\"3\" rx=\"2\"/><path d=\"M3 15h18\"/>",
      )
    Pipette =>
      cb_svg(
        "<path d=\"m2 22 1-1h3l9-9\"/><path d=\"M3 21v-3l9-9\"/><path d=\"m15 6 3.4-3.4a2.1 2.1 0 1 1 3 3L18 9l.4.4a2.1 2.1 0 1 1-3 3l-3.8-3.8a2.1 2.1 0 1 1 3-3l.4.4Z\"/>",
      )
  }
}

///|
/// 图标元素：默认 16 px、不随 flex 伸缩，颜色继承文字颜色。
fn cb_icon(name : CbIcon, size~ : Float = 16.0) -> @ui.Svg {
  @ui.svg(name.svg()).size(size).flex_none()
}

///|
/// 拖动取值区域跨帧保存的状态。
priv struct CbPointerState {
  /// 上一帧区域的位置
  mut bounds : @scene.Bounds
  mut dragging : Bool
}

///|
let cb_pointer_states : @ui.KeyedState[CbPointerState] = @ui.KeyedState::new()

///|
/// 把 `element` 变成“拖动取值”的区域：左键按下、按住拖动（指针移出区域也继续）、
/// 松开时，用指针在区域里的位置比例调用 `on_pointer(x, y, finished, window, app)`，
/// `x`、`y` 在 0 到 1，原点在区域左上角、y 向下，指针在区域外时钳到边上；松开时
/// `finished` 为真（位置是松开的那一点）。`id` 在窗口里要唯一，是状态的钥匙。
/// 触屏宿主越过拖动阈值后把手指当成鼠标移动交过来，同样可用。
fn cb_pointer_area(
  element : @ui.Div,
  id : String,
  window : @ui.Window,
  on_pointer : (Float, Float, Bool, @ui.Window, @ui.App) -> Unit,
) -> @ui.Div {
  let state = window.use_keyed_state(cb_pointer_states, id, () => {
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    dragging: false,
  })
  let fractions = (position : @ui.Point) => {
    let b = state.bounds
    let x = if b.width > 0.0 {
      ((position.x - b.x) / b.width).clamp(min=0.0, max=1.0)
    } else {
      0.0
    }
    let y = if b.height > 0.0 {
      ((position.y - b.y) / b.height).clamp(min=0.0, max=1.0)
    } else {
      0.0
    }
    (x, y)
  }
  element
  .on_mouse_down(Left, (event, window, app) => {
    window.stop_propagation()
    state.dragging = true
    let (x, y) = fractions(event.position)
    on_pointer(x, y, false, window, app)
  })
  .child(
    fill_probe((bounds, window) => {
      state.bounds = bounds
      window.on_mouse_event((event, phase, window, app) => {
        if !state.dragging || !(phase is Capture) {
          return
        }
        match event {
          Move(e) => {
            let (x, y) = fractions(e.position)
            on_pointer(x, y, false, window, app)
          }
          Up(e) =>
            if e.button is Left {
              state.dragging = false
              let (x, y) = fractions(e.position)
              on_pointer(x, y, true, window, app)
            }
          _ => ()
        }
      })
    }),
  )
}

///|
/// 棋盘格：表示透明度的底，白底上画浅灰方块，`cell` 是方块边长。铺满父元素。
fn cb_checker(cell : Float) -> @ui.Canvas {
  @ui.canvas((bounds, window) => {
    window.paint_quad(bounds, background=@scene.rgb(0xFFFFFFU))
    let dark = @scene.rgb(0xD4D4D4U)
    let columns = (bounds.width / cell).ceil().to_int()
    let rows = (bounds.height / cell).ceil().to_int()
    for row in 0..<rows {
      for column in 0..<columns {
        if (row + column) % 2 == 1 {
          let x = bounds.x + Float::from_int(column) * cell
          let y = bounds.y + Float::from_int(row) * cell
          let w = (bounds.right() - x).min(cell)
          let h = (bounds.bottom() - y).min(cell)
          window.paint_quad(@scene.Bounds::new(x, y, w, h), background=dark)
        }
      }
    }
  }).flex_1()
}
