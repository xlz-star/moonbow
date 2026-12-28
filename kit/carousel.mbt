// 轮播，对应 gpui-kit 的 `carousel/`（Apache-2.0）：一组整页大小的条目，一次看一个，
// 横着或竖着换；上一页、下一页按钮，指示点，键盘，触屏滑动和鼠标拖动，自动播放。
//
// - 换页：按钮、指示点、方向键（`Home`、`End` 到头尾；横向时左右键在从右往左的布局里
//   对调，竖向时上下键）、滚轮（沿主轴滚动一格换一页，间隔 350 毫秒）、
//   手指或鼠标拖动。拖动时内容跟着手走，松手时按拖过的距离（超过一页的 1/4）或
//   速度（超过每秒 400 像素）决定翻到下一页、上一页还是弹回来；不循环时在两头
//   拖动有橡皮筋的阻力。
// - 循环：最后一页的下一页是第一页，内容一直往同一个方向滑，不倒着滑回去。
// - 自动播放：`autoplay(毫秒)` 每隔这么久翻一页；鼠标停在轮播上、键盘焦点在轮播里、
//   正在拖动时暂停，手动换页后重新计时；系统开了“减少动态效果”时不自动播放，换页
//   也不做滑动动画。不循环的轮播播到最后一页后回到第一页。
// - 触屏：单指拖动由 `on_pan` 识别（越过阈值后接管，宿主不再滚动页面），鼠标拖动走
//   鼠标事件，两条路径互斥，谁先开始谁接管整次拖动。
//
// 与 gpui-kit 的不同：gpui-kit 的轮播建在 `ScrollHandle` 的真实滚动上，条目是
// `CarouselItem` 子元素、状态在 `CarouselState` 实体里；这里按条目序号摆位置，状态按
// id 存在窗口里，由 `selected_index` 给初始值或外部覆盖，用户换页时调用 `on_change`。
//
// 读屏：整个轮播是一个 `Region`（名字默认“轮播”，`Carousel::a11y_label` 可改，值是“第 2 张，
//   共 5 张”），每一页是带位置的 `Group`（不是当前页的藏起来），前后按钮是有名字的 `Button`
//   （到头禁用），指示点是 `TabList` 里的 `Tab`（当前页选中），增、减动作翻页；自动播放时不是
//   实时区域（不然每翻一页读一遍），暂停（鼠标停着、焦点在里面、拖动、读屏用户暂停）后是
//   `Polite` 的实时区域，翻页时读出“第 N 张，共 M 张”；读屏的自定义动作“暂停自动播放”
//   “继续自动播放”给没法悬停的读屏用户一个暂停的办法。

///|
/// 手指（鼠标）拖过一页宽度的这个比例就翻页。
let carousel_swipe_fraction : Float = 0.25

///|
/// 松手时沿拖动方向的速度（像素每秒）超过它就翻页。
let carousel_swipe_velocity : Float = 400.0

///|
/// 指针移动超过这个距离才算拖动（逻辑像素），小的抖动仍是点击。
let carousel_drag_slop : Float = 4.0

///|
/// 不循环时在两头往外拖的阻力：内容只跟着走这个比例。
let carousel_rubber_band : Float = 0.3

///|
/// 两次滚轮换页之间的最短间隔（毫秒）。
let carousel_wheel_cooldown : Double = 350.0

///|
/// 读屏的自定义动作“暂停、继续自动播放”的编号。
let carousel_pause_action_id : Int32 = 1

///|
/// 松手后按手指移动的距离、速度决定翻页，返回要翻的页数：1 是下一页、-1 是上一页、
/// 0 是弹回原处。`offset`、`velocity` 是手指沿主轴朝“起点方向”移动的距离和速度
/// （横向从左往右时向右为正，竖向向下为正），所以正数是想看上一页；`extent` 是一页的
/// 长度。速度够快就按速度的方向，否则看距离有没有过一页的 1/4。
pub fn carousel_swipe_step(
  offset : Float,
  velocity : Float,
  extent : Float,
) -> Int32 {
  if velocity.abs() > carousel_swipe_velocity {
    return if velocity > 0.0 { -1 } else { 1 }
  }
  if extent > 0.0 && offset.abs() > extent * carousel_swipe_fraction {
    return if offset > 0.0 { -1 } else { 1 }
  }
  0
}

///|
/// 循环轮播里第 `index` 条（共 `count` 条）这一刻画在哪个“位置”：取离当前位置
/// `position` 最近的那一轮，所以条目一直往同一个方向滑，不会从最后一条倒着滑回第一条。
pub fn carousel_slot(index : Int32, position : Float, count : Int32) -> Float {
  let n = Float::from_int(count.to_int())
  let i = Float::from_int(index.to_int())
  i + n * ((position - i) / n).round()
}

///|
/// 把任意整数换成 `0..count` 里的序号。
pub fn carousel_wrap(index : Int32, count : Int32) -> Int32 {
  if count <= 0 {
    return 0
  }
  (index % count + count) % count
}

///|
/// 轮播跨帧保存的状态。
priv struct CarouselState {
  /// 当前页的“无限计数”：循环时一直加减，不取模，动画才能一直往同一个方向滑；
  /// 显示的序号是它对条目数取模（不循环时就是序号本身）
  mut virtual_index : Int32
  /// 上一次外面给的 `selected_index`：和这次不同说明外面改了
  mut last_prop : Int32
  mut dragging : Bool
  /// 谁在拖：0 没有，1 鼠标，2 触屏
  mut source : Int32
  /// 手指沿主轴朝起点方向移动的距离（逻辑像素）
  mut drag : Float
  /// 鼠标按下的位置，越过阈值才算拖动
  mut press : @ui.Point?
  /// 这次按下之后已经拖动过：松开时吞掉点击
  mut moved : Bool
  /// 上一帧视口的位置
  mut bounds : @scene.Bounds
  mut hover : Bool
  mut timer : @ui.Timer?
  mut last_wheel : Double
  /// 读屏用户暂停了自动播放（自定义动作）
  mut user_paused : Bool
}

///|
let carousel_states : @ui.KeyedState[CarouselState] = @ui.KeyedState::new()

///|
pub struct Carousel {
  priv id : String
  priv items : Array[@ui.AnyElement]
  priv mut selected : Int32
  priv mut axis : @ui.Axis
  priv mut looping : Bool
  priv mut arrows : Bool
  priv mut dots : Bool
  priv mut autoplay : Double?
  priv mut pause_on_hover : Bool
  priv mut width : Float?
  priv mut height : Float
  priv mut on_change : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 新建轮播：横向、不循环、有前后按钮和指示点、不自动播放、高 200 像素、宽度占满
/// 父元素。`id` 在同一个父元素下要唯一；视口是 `<id>`，上一页、下一页按钮是
/// `<id>-prev`、`<id>-next`，指示点是 `<id>-dot-<序号>`，条目是 `<id>-item-<序号>`。
pub fn Carousel::new(id : String) -> Carousel {
  {
    id,
    items: [],
    selected: 0,
    axis: Horizontal,
    looping: false,
    arrows: true,
    dots: true,
    autoplay: None,
    pause_on_hover: true,
    width: None,
    height: 200.0,
    on_change: None,
    a11y_label: None,
  }
}

///|
pub fn[E : @ui.IntoElement] Carousel::item(
  self : Carousel,
  item : E,
) -> Carousel {
  self.items.push(item.into_any())
  self
}

///|
pub fn Carousel::items(
  self : Carousel,
  items : Array[@ui.AnyElement],
) -> Carousel {
  for item in items {
    self.items.push(item)
  }
  self
}

///|
/// 当前页。外面给的值变了就换过去（不播动画以外的任何通知）；没变时保留用户换的页。
pub fn Carousel::selected_index(self : Carousel, index : Int32) -> Carousel {
  self.selected = index
  self
}

///|
pub fn Carousel::axis(self : Carousel, axis : @ui.Axis) -> Carousel {
  self.axis = axis
  self
}

///|
pub fn Carousel::vertical(self : Carousel) -> Carousel {
  self.axis(Vertical)
}

///|
/// 是不是循环：最后一页的下一页是第一页，反之亦然。
pub fn Carousel::looping(self : Carousel, looping : Bool) -> Carousel {
  self.looping = looping
  self
}

///|
/// 要不要上一页、下一页按钮（默认要）。不循环时在头尾那一端的按钮是禁用的。
pub fn Carousel::arrows(self : Carousel, arrows : Bool) -> Carousel {
  self.arrows = arrows
  self
}

///|
/// 要不要指示点（默认要）。
pub fn Carousel::dots(self : Carousel, dots : Bool) -> Carousel {
  self.dots = dots
  self
}

///|
/// 自动播放，每隔 `interval` 毫秒翻一页。系统开了“减少动态效果”时不播放。
pub fn Carousel::autoplay(self : Carousel, interval : Double) -> Carousel {
  self.autoplay = Some(interval)
  self
}

///|
/// 鼠标停在轮播上是不是暂停自动播放，默认暂停。
pub fn Carousel::pause_on_hover(self : Carousel, pause : Bool) -> Carousel {
  self.pause_on_hover = pause
  self
}

///|
pub fn Carousel::w(self : Carousel, width : Float) -> Carousel {
  self.width = Some(width)
  self
}

///|
pub fn Carousel::h(self : Carousel, height : Float) -> Carousel {
  self.height = height
  self
}

///|
/// 用户（按钮、指示点、键盘、拖动、滚轮）或自动播放换页后调用，参数是新的页序号。
pub fn Carousel::on_change(
  self : Carousel,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> Carousel {
  self.on_change = Some(handler)
  self
}

///|
/// 读屏读出的名字，默认“轮播”。
pub fn Carousel::a11y_label(self : Carousel, label : String) -> Carousel {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for Carousel with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend Carousel with @ui.IntoElement::{into_any}

///|
/// 当前页序号。
fn CarouselState::index(
  self : CarouselState,
  count : Int32,
  looping : Bool,
) -> Int32 {
  if count <= 0 {
    0
  } else if looping {
    carousel_wrap(self.virtual_index, count)
  } else {
    self.virtual_index.clamp(min=0, max=count - 1)
  }
}

///|
pub impl @ui.RenderOnce for Carousel with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let count = self.items.length().to_int()
  let horizontal = self.axis is Horizontal
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let state = window.use_keyed_state(carousel_states, self.id, () => {
    virtual_index: self.selected,
    last_prop: self.selected,
    dragging: false,
    source: 0,
    drag: 0.0,
    press: None,
    moved: false,
    bounds: @scene.Bounds::new(0.0, 0.0, 0.0, 0.0),
    hover: false,
    timer: None,
    last_wheel: -1000.0,
    user_paused: false,
  })
  if state.last_prop != self.selected {
    state.last_prop = self.selected
    state.virtual_index = self.selected
  }
  if count > 0 && !self.looping {
    state.virtual_index = state.virtual_index.clamp(min=0, max=count - 1)
  }
  let focus = window.use_focus_handle("\{self.id}#focus").tab_stop(count > 1)
  let selected = state.index(count, self.looping)
  let has_previous = count > 1 && (self.looping || selected > 0)
  let has_next = count > 1 && (self.looping || selected < count - 1)
  // ---- 换页 ----
  let restart_timer = () => {
    if state.timer is Some(timer) {
      timer.cancel()
    }
    state.timer = None
  }
  let emit = (before : Int32, window : @ui.Window, app : @ui.App) => {
    let after = state.index(count, self.looping)
    window.refresh()
    if after != before && self.on_change is Some(handler) {
      handler(after, window, app)
    }
  }
  /// 往后（正）或往前（负）翻 `steps` 页，到头时不循环就不动
  let step = (steps : Int32, window : @ui.Window, app : @ui.App) => {
    if count <= 1 || steps == 0 {
      return
    }
    let before = state.index(count, self.looping)
    let target = state.virtual_index + steps
    if self.looping || (target >= 0 && target < count) {
      state.virtual_index = target
      restart_timer()
      emit(before, window, app)
    }
  }
  let go_to = (index : Int32, window : @ui.Window, app : @ui.App) => {
    if count <= 1 || index < 0 || index >= count {
      return
    }
    let before = state.index(count, self.looping)
    if self.looping {
      // 走最近的方向
      let mut delta = index - before
      if delta > count / 2 {
        delta = delta - count
      } else if delta < -(count / 2) {
        delta = delta + count
      }
      state.virtual_index = state.virtual_index + delta
    } else {
      state.virtual_index = index
    }
    restart_timer()
    emit(before, window, app)
  }
  // ---- 位置：动画过的当前位置（单位是页） ----
  let extent = if horizontal { state.bounds.width } else { state.bounds.height }
  let drag_pages = if extent > 0.0 {
    let mut d = state.drag
    if !self.looping {
      // 不循环：在头上往前拖、在尾上往后拖都有阻力
      if (selected == 0 && d > 0.0) || (selected == count - 1 && d < 0.0) {
        d = d * carousel_rubber_band
      }
    }
    d / extent
  } else {
    0.0
  }
  let base = Float::from_int(state.virtual_index.to_int())
  let target = if state.dragging { base - drag_pages } else { base }
  let position = window.transition(
    target,
    if state.dragging {
      @ui.Transition::new(0.0)
    } else {
      @ui.Transition::new(theme.motion.duration_slow).with_easing(
        theme.motion.easing_move,
      )
    },
    id="\{self.id}#position",
  )
  // ---- 自动播放 ----
  let paused = state.dragging ||
    state.user_paused ||
    (self.pause_on_hover && state.hover) ||
    focus.contains_focused(window)
  match self.autoplay {
    Some(interval) if count > 1 && !app.reduce_motion() && !paused =>
      if state.timer is None {
        state.timer = Some(
          app.after(interval, app => {
            state.timer = None
            let busy = state.dragging ||
              state.user_paused ||
              (self.pause_on_hover && state.hover) ||
              focus.contains_focused(window)
            if busy {
              return
            }
            let before = state.index(count, self.looping)
            if self.looping || before < count - 1 {
              state.virtual_index = state.virtual_index + 1
            } else {
              // 不循环：播到最后一页后回到第一页
              state.virtual_index = 0
            }
            emit(before, window, app)
          }),
        )
      }
    _ => restart_timer()
  }
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  // ---- 视口和条目 ----
  let root = @ui.div()
    .id(self.id)
    .flex()
    .flex_none()
    .h(self.height)
    .overflow_hidden()
    .bg(c.background)
    .text_color(c.foreground)
  match self.width {
    Some(width) => root.w(width) |> ignore
    None => root.w_full() |> ignore
  }
  if text is Some(text) {
    let playing = self.autoplay is Some(_) && count > 1 && !paused
    root
    .a11y_role(Region)
    .a11y_label(self.a11y_label.unwrap_or(text.carousel))
    .a11y_orientation(if horizontal { Horizontal } else { Vertical })
    .a11y_live(if playing { Off } else { Polite })
    |> ignore
    if count > 0 {
      root.a11y_value(
        kit_format(text.carousel_slide_of, [
          kit_integer(window.locale(), selected + 1),
          kit_integer(window.locale(), count),
        ]),
      )
      |> ignore
    }
    if count > 1 {
      root
      .a11y_on_increment((window, app) => step(1, window, app))
      .a11y_on_decrement((window, app) => step(-1, window, app))
      |> ignore
    }
    if self.autoplay is Some(_) && count > 1 {
      root.a11y_on_custom_action(
        carousel_pause_action_id,
        if state.user_paused {
          text.carousel_play
        } else {
          text.carousel_pause
        },
        (_, window, _) => {
          state.user_paused = !state.user_paused
          if state.user_paused {
            restart_timer()
          }
          window.refresh()
        },
      )
      |> ignore
    }
  }
  for i in 0..<count {
    let slot = if self.looping {
      carousel_slot(i.to_int(), position, count)
    } else {
      Float::from_int(i)
    }
    let offset = slot - position
    // 只摆看得见的和紧邻的
    if offset > 1.01 || offset < -1.01 {
      continue
    }
    let page = @ui.div()
      .id("\{self.id}-item-\{i}")
      .absolute()
      .w_full()
      .h_full()
      .child(self.items[i.to_int()])
    if text is Some(text) {
      page
      .a11y_role(Group)
      .a11y_label(
        kit_format(text.carousel_slide_of, [
          kit_integer(window.locale(), i + 1),
          kit_integer(window.locale(), count),
        ]),
      )
      .a11y_position(i + 1, count)
      |> ignore
      if i != selected {
        page.a11y_hidden() |> ignore
      }
    }
    if horizontal {
      page.top(0.0).inset_s_relative(offset, app) |> ignore
    } else {
      page.left(0.0) |> ignore
      set_inset_top(page, offset)
    }
    root.child(page) |> ignore
  }
  // 视口位置探针 + 拖动的收尾（松开、移动都在窗口级监听，指针移出视口也继续）
  let along = (dx : Float, dy : Float) => {
    if horizontal {
      if rtl {
        -dx
      } else {
        dx
      }
    } else {
      dy
    }
  }
  let finish = (velocity : Float, window : @ui.Window, app : @ui.App) => {
    let was_moved = state.dragging
    let offset = state.drag
    state.dragging = false
    state.drag = 0.0
    state.source = 0
    state.press = None
    if was_moved {
      step(carousel_swipe_step(offset, velocity, extent), window, app)
    }
    // 弹回（或头尾翻不动）也要重画，内容才回到原位
    window.refresh()
  }
  root.child(
    fill_probe((bounds, window) => {
      state.bounds = bounds
      window.on_mouse_event((event, phase, window, app) => {
        if state.source != 1 || !(phase is Capture) {
          return
        }
        match event {
          Move(e) =>
            match state.press {
              Some(origin) => {
                let dx = e.position.x - origin.x
                let dy = e.position.y - origin.y
                let main = along(dx, dy)
                if !state.dragging && main.abs() >= carousel_drag_slop {
                  state.dragging = true
                  state.moved = true
                }
                if state.dragging {
                  state.drag = main
                  window.refresh()
                }
              }
              None => ()
            }
          Up(e) =>
            if e.button is Left {
              let moved = state.dragging
              // 没有速度信息：按距离决定
              finish(0.0, window, app)
              if moved {
                // 拖动过：吞掉这次松开，里面的元素不当成点击
                window.stop_propagation()
              }
            }
          _ => ()
        }
      })
    }),
  )
  |> ignore
  // ---- 前后按钮 ----
  let strings = KitStrings::of(window)
  let arrow = (forward : Bool) => {
    let label = if forward {
      strings.carousel_next
    } else {
      strings.carousel_previous
    }
    let enabled = if forward { has_next } else { has_previous }
    let icon : @icons.IconName = if horizontal {
      if forward == !rtl {
        ChevronRight
      } else {
        ChevronLeft
      }
    } else if forward {
      ChevronDown
    } else {
      ChevronUp
    }
    let button = Button::new(
        "\{self.id}-\{if forward { "next" } else { "prev" }}",
      )
      .icon(icon)
      .outline()
      .small()
      .disabled(!enabled)
      .tooltip(label)
      .on_click((window, app) => step(if forward { 1 } else { -1 }, window, app))
    if text is Some(_) {
      button.a11y_label(label) |> ignore
    }
    let holder = @ui.div().absolute().flex().items_center().justify_center()
    if horizontal {
      holder.top(0.0).bottom(0.0).w(40.0) |> ignore
      // 上一页在起点边，下一页在终点边
      if forward {
        holder.inset_e_relative(0.0, app) |> ignore
      } else {
        holder.inset_s_relative(0.0, app) |> ignore
      }
    } else {
      holder.left(0.0).right(0.0).h(40.0) |> ignore
      if forward {
        holder.bottom(0.0) |> ignore
      } else {
        holder.top(0.0) |> ignore
      }
    }
    holder.child(button)
  }
  if self.arrows && count > 1 {
    root.child(arrow(false)).child(arrow(true)) |> ignore
  }
  // ---- 指示点 ----
  if self.dots && count > 1 {
    let pill = @ui.div()
      .flex()
      .items_center()
      .gap(2.0)
      .p(4.0)
      .rounded(theme.radius_full())
      .bg(c.background.opacity(0.75))
    if horizontal {
      pill.flex_row_dir(app) |> ignore
    } else {
      pill.flex_col() |> ignore
    }
    if text is Some(text) {
      pill
      .a11y_role(TabList)
      .a11y_label(text.carousel_slides)
      .a11y_orientation(if horizontal { Horizontal } else { Vertical })
      |> ignore
    }
    for i in 0..<count {
      let active = i == selected
      let dot = @ui.div()
        .id("\{self.id}-dot-\{i}")
        .flex()
        .items_center()
        .justify_center()
        .size(16.0)
        .cursor_pointer()
        .on_click((_, window, app) => go_to(i, window, app))
        .child(
          @ui.div()
          .size(8.0)
          .rounded(4.0)
          .bg(if active { c.primary } else { c.foreground.opacity(0.25) }),
        )
      if text is Some(text) {
        dot
        .a11y_role(Tab)
        .a11y_label(
          kit_format(text.carousel_slide, [kit_integer(window.locale(), i + 1)]),
        )
        .a11y_selected(active)
        .a11y_position(i + 1, count)
        |> ignore
      }
      pill.child(dot) |> ignore
    }
    let holder = @ui.div().absolute().flex().justify_center()
    if horizontal {
      holder.left(0.0).right(0.0).bottom(8.0) |> ignore
    } else {
      holder.top(0.0).bottom(0.0).right(8.0).items_center() |> ignore
    }
    root.child(holder.child(pill)) |> ignore
  }
  // ---- 输入 ----
  if count > 1 {
    root
    .track_focus(focus)
    .on_hover((hovered, window, _) => {
      if state.hover != hovered {
        state.hover = hovered
        window.refresh()
      }
    })
    .on_mouse_down(Left, (event, window, _) => {
      if state.source == 0 {
        state.source = 1
        state.press = Some(event.position)
        state.moved = false
      }
      focus.focus(window)
    })
    .on_pan(
      (event, window, app) => {
        match event {
          Begin(..) =>
            if state.source == 0 {
              state.source = 2
              state.dragging = true
              state.drag = 0.0
              restart_timer()
              window.refresh()
            }
          Update(total~, ..) =>
            if state.source == 2 {
              state.drag = along(total.x, total.y)
              window.refresh()
            }
          End(velocity~, ..) =>
            if state.source == 2 {
              finish(along(velocity.x, velocity.y), window, app)
            }
          Cancel => if state.source == 2 { finish(0.0, window, app) }
        }
      },
      axis=self.axis,
    )
    .on_scroll_wheel((event, window, app) => {
      // 横向轮播只看横向滑动（竖直方向的滚动留给页面）
      let main = if horizontal {
        if rtl {
          -event.delta_x
        } else {
          event.delta_x
        }
      } else {
        event.delta_y
      }
      let now = app.now()
      if main.abs() > 8.0 && now - state.last_wheel > carousel_wheel_cooldown {
        state.last_wheel = now
        // 滚轮事件的位移是内容移动的方向：负数（内容朝起点方向走）露出下一页
        step(if main < 0.0 { 1 } else { -1 }, window, app)
        window.stop_propagation()
      }
    })
    .on_key_down((event, window, app) => {
      let k = event.keystroke
      if k.modifiers.control ||
        k.modifiers.alt ||
        k.modifiers.platform ||
        k.modifiers.shift {
        return
      }
      let forward_key = if horizontal {
        if rtl {
          "left"
        } else {
          "right"
        }
      } else {
        "down"
      }
      let backward_key = if horizontal {
        if rtl {
          "right"
        } else {
          "left"
        }
      } else {
        "up"
      }
      let key = k.key
      if key == forward_key {
        step(1, window, app)
      } else if key == backward_key {
        step(-1, window, app)
      } else if key == "home" {
        go_to(0, window, app)
      } else if key == "end" {
        go_to(count - 1, window, app)
      } else {
        return
      }
      window.stop_propagation()
    })
    |> ignore
    if focus.is_focus_visible(window) {
      focus_ring(root, radius=0.0, line=Inside(c.foreground)) |> ignore
    }
  }
  root.into_any()
}
