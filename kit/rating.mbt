// 评分，移植自 gpui-kit 的 `rating.rs`（Apache-2.0）：一排星星，点哪颗评到哪颗，
// 再点当前评分的那颗减一（点 3 星评分里的第 3 颗回到 2 星，点 1 星评分里的第 1
// 颗回到 0 星）。每颗星都是一个 Tab 停靠点，获得焦点后回车、空格等同点击；
// 鼠标悬停时星星先染上评分色预览，离开后还原；禁用时不能点、不进 Tab 顺序。
//
// 与 gpui-kit 的不同：
//
// - 值不是 `usize` 而是 `Int32`（MoonBit 里的常用整数），范围钳在 `0..=max`；
// - 星星是 SVG 图标（Lucide 的 `star`，填充时是实心）；
// - 读屏：整个评分是一个 `RadioGroup`（名字默认“评分”，`Rating::a11y_label` 可改，值是
//   “3 / 5”），每颗星是带位置的 `RadioButton`（“第 N 星”，评到的那颗是选中），点星评分；
//   图标是装饰。组上没有增减动作：移动端的读屏会把能增减的组当成一个调节控件，和里面的
//   星星重复；
// - 外部给的 `value` 变了就重置内部评分，和 gpui-kit 一样，值不变时用户点出来的评分
//   保存在窗口里；
// - 从右往左的布局里第一颗星在右边。

///|
/// 评分跨帧保存的状态。
priv struct RatingState {
  /// 上一次外部给的值，和这次不同说明外部改了，要重置
  mut default_value : Int32
  mut value : Int32
  /// 鼠标悬停在第几颗星上，0 是没有
  mut hovered : Int32
}

///|
let rating_states : @ui.KeyedState[RatingState] = @ui.KeyedState::new()

///|
pub struct Rating {
  priv id : String
  priv mut value : Int32
  priv mut max : Int32
  priv mut size : Size
  priv mut disabled : Bool
  priv mut color : @scene.Rgba?
  priv mut on_click : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 新建评分：5 颗星、评分 0、中号。`id` 在同一个父元素下要唯一，每颗星的 id 是
/// `<id>-<第几颗>`（从 1 起）。
pub fn Rating::new(id : String) -> Rating {
  {
    id,
    value: 0,
    max: 5,
    size: Medium,
    disabled: false,
    color: None,
    on_click: None,
    a11y_label: None,
  }
}

///|
/// 评分，`0..=max`。比 `max` 大时显示成 `max`，和先设哪个无关。
pub fn Rating::value(self : Rating, value : Int32) -> Rating {
  self.value = value
  self
}

///|
/// 星星的个数，默认 5。
pub fn Rating::max(self : Rating, max : Int32) -> Rating {
  self.max = max
  self
}

///|
pub fn Rating::with_size(self : Rating, size : Size) -> Rating {
  self.size = size
  self
}

///|
pub fn Rating::small(self : Rating) -> Rating {
  self.with_size(Small)
}

///|
pub fn Rating::large(self : Rating) -> Rating {
  self.with_size(Large)
}

///|
pub fn Rating::disabled(self : Rating, disabled : Bool) -> Rating {
  self.disabled = disabled
  self
}

///|
/// 星星的颜色，默认是主题的 `yellow`。
pub fn Rating::color(self : Rating, color : @scene.Rgba) -> Rating {
  self.color = Some(color)
  self
}

///|
/// 评分变了：参数是新的评分。点中当前评分的那颗星时是减一后的值。
pub fn Rating::on_click(
  self : Rating,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> Rating {
  self.on_click = Some(handler)
  self
}

///|
/// 读屏读出的名字，默认“评分”。
pub fn Rating::a11y_label(self : Rating, label : String) -> Rating {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for Rating with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend Rating with @ui.IntoElement::{into_any}

///|
/// 点第 `index` 颗星之后的评分：点在当前评分里的星（含最后一颗）回到它的前一颗。
fn rating_next_value(value : Int32, index : Int32) -> Int32 {
  if value >= index {
    index - 1
  } else {
    index
  }
}

///|
pub impl @ui.RenderOnce for Rating with fn render(self, window, app) {
  let theme = Theme::global()
  let max = self.max.max(0)
  // 钳在这里而不是 builder 里，`.value(7).max(10)` 才是 7
  let default_value = self.value.clamp(min=0, max~)
  let state = window.use_keyed_state(rating_states, self.id, () => {
    default_value,
    value: default_value,
    hovered: 0,
  })
  // 外部给的值变了：重置内部评分
  if state.default_value != default_value {
    state.default_value = default_value
    state.value = default_value
  }
  let value = state.value.clamp(min=0, max~)
  let active = self.color.unwrap_or(theme.colors.yellow)
  let icon_size = self.size.icon_size()
  let root = @ui.div().id(self.id).flex().flex_row_dir(app).items_center()
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  // 评分变了
  let set_value = (next : Int32, window : @ui.Window, app : @ui.App) => {
    state.value = next
    window.refresh()
    if self.on_click is Some(handler) {
      handler(next, window, app)
    }
  }
  if text is Some(text) {
    root
    .a11y_role(RadioGroup)
    .a11y_label(self.a11y_label.unwrap_or(text.rating))
    .a11y_value(
      kit_format(text.rating_value, [
        kit_integer(window.locale(), value),
        kit_integer(window.locale(), max),
      ]),
    )
    |> ignore
    if self.disabled {
      root.a11y_disabled() |> ignore
    }
  }
  if !self.disabled {
    root.on_hover((hovered, window, _) => {
      if !hovered && state.hovered != 0 {
        state.hovered = 0
        window.refresh()
      }
    })
    |> ignore
  }
  for index in 1..<=max {
    let filled = index <= value
    let preview = state.hovered >= index
    let star = @ui.div()
      .flex_none()
      .p(2.0)
      .text_color(
        if filled || preview {
          active
        } else {
          theme.colors.muted_foreground
        },
      )
      .child(
        cb_icon(if filled { StarFilled } else { Star }, size=icon_size).decorative(),
      )
    let star_id = "\{self.id}-\{index}"
    if self.disabled {
      star.id(star_id) |> ignore
    } else {
      cb_activatable(star, star_id, window, radius=theme.radius, (
        _,
        window,
        app,
        // 当前评分以内的星减一，以外的评到它
      ) => set_value(rating_next_value(state.value, index), window, app)).on_mouse_move((
          _,
          window,
          _,
        ) => {
          if state.hovered != index {
            state.hovered = index
            window.refresh()
          }
        },
      )
      |> ignore
    }
    if text is Some(text) {
      star
      .a11y_role(RadioButton)
      .a11y_label(
        kit_format(text.rating_star, [kit_integer(window.locale(), index)]),
      )
      .a11y_toggled(if index == value { True } else { False })
      .a11y_position(index, max)
      |> ignore
      if self.disabled {
        star.a11y_disabled() |> ignore
      }
    }
    root.child(star) |> ignore
  }
  root.into_any()
}
