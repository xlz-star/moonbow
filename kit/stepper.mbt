// 步骤条，移植自 gpui-kit 的 `stepper/` 模块（Apache-2.0）：一排（或一列）步骤，
// 每步一个圆形指示点（序号或图标）加标题、说明，相邻两步之间一条连接线；
// 已经走到的步骤（序号不大于当前步）指示点用主色，走过的步骤后面的连接线也用主色。
// 点指示点（或获得焦点后按回车、空格）调用 `on_click`，参数是被点步骤的序号；
// `selected_index` 由调用方保存，点了以后调用方改状态再重画。
//
// 与 gpui-kit 的不同：
//
// - `StepperItem` 只是构建器，不单独渲染：序号、总数、方向这些由 `Stepper` 交给它；
// - 读屏：整个步骤条是一个 `List`（名字默认“步骤”，`Stepper::a11y_label` 可改），每步是带
//   位置（第几步、共几步）的 `ListItem`，里面的触发区是一个合并了文字的 `Button`（名字是序号、
//   标题和说明连起来；步骤里没有任何文字时是“第 N 步”），当前步带“当前步骤”标记
//   （`a11y_current(Step)`），禁用的步骤带禁用状态；图标和连接线是装饰；
// - 文字大小和指示点大小的对应关系与 gpui-kit 相同（特小只画点，不写序号）。
//
// 从右往左的布局里横排的步骤从右往左排，连接线朝向跟着换边；竖排的指示点列
// 也跟着换到右边。竖排时 `text_center` 不起作用。连接线画在指示点的正中线上
// （gpui-kit 的线贴着指示点中线的起点侧，差半个线宽）。

///|
pub struct StepperItem {
  priv mut icon : @icons.IconName?
  priv mut disabled : Bool
  priv children : Array[@ui.AnyElement]
}

///|
pub fn StepperItem::new() -> StepperItem {
  { icon: None, disabled: false, children: [], }
}

///|
/// 指示点里画的图标，代替序号。
pub fn StepperItem::icon(
  self : StepperItem,
  icon : @icons.IconName,
) -> StepperItem {
  self.icon = Some(icon)
  self
}

///|
/// 禁用这一步：盖过步骤条自己的禁用设置，不进 Tab 顺序，不响应点击。
pub fn StepperItem::disabled(
  self : StepperItem,
  disabled : Bool,
) -> StepperItem {
  self.disabled = disabled
  self
}

///|
/// 指示点下面（竖排时是右边）的内容。
pub fn[E : @ui.IntoElement] StepperItem::child(
  self : StepperItem,
  child : E,
) -> StepperItem {
  self.children.push(child.into_any())
  self
}

///|
/// 标题：加粗的一行字。
pub fn StepperItem::title(self : StepperItem, title : String) -> StepperItem {
  self.child(
    @ui.div()
    .font_weight(500)
    .text_color(Theme::global().colors.foreground)
    .child(title),
  )
}

///|
/// 说明：暗色的小字。
pub fn StepperItem::description(
  self : StepperItem,
  description : String,
) -> StepperItem {
  self.child(
    @ui.div()
    .text_size(rem(0.75))
    .text_color(Theme::global().colors.muted_foreground)
    .child(description),
  )
}

///|
pub struct Stepper {
  priv id : String
  priv items : Array[StepperItem]
  priv mut step : Int32
  priv mut axis : @ui.Axis
  priv mut disabled : Bool
  priv mut size : Size
  priv mut text_center : Bool
  priv mut on_click : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut a11y_label : String?
}

///|
/// 新建步骤条：横排、选中第 0 步。`id` 在同一个父元素下要唯一；每一步里：
/// `<id>-<序号>` 是触发区（可聚焦、可点击），`<id>-<序号>-dot` 是圆形指示点，
/// `<id>-<序号>-line` 是到下一步的连接线，`<id>-item-<序号>` 是整步的容器。
pub fn Stepper::new(id : String) -> Stepper {
  {
    id,
    items: [],
    step: 0,
    axis: Horizontal,
    disabled: false,
    size: Medium,
    text_center: false,
    on_click: None,
    a11y_label: None,
  }
}

///|
pub fn Stepper::item(self : Stepper, item : StepperItem) -> Stepper {
  self.items.push(item)
  self
}

///|
pub fn Stepper::items(self : Stepper, items : Array[StepperItem]) -> Stepper {
  for item in items {
    self.items.push(item)
  }
  self
}

///|
/// 当前步骤的序号（从 0 起）：序号不大于它的步骤是“已到达”的。
pub fn Stepper::selected_index(self : Stepper, index : Int32) -> Stepper {
  self.step = index
  self
}

///|
pub fn Stepper::layout(self : Stepper, axis : @ui.Axis) -> Stepper {
  self.axis = axis
  self
}

///|
pub fn Stepper::vertical(self : Stepper) -> Stepper {
  self.layout(Vertical)
}

///|
/// 文字在指示点下面居中，连接线从两个指示点之间穿过（横排）。默认文字靠起点边。
pub fn Stepper::text_center(self : Stepper, center : Bool) -> Stepper {
  self.text_center = center
  self
}

///|
pub fn Stepper::disabled(self : Stepper, disabled : Bool) -> Stepper {
  self.disabled = disabled
  self
}

///|
pub fn Stepper::with_size(self : Stepper, size : Size) -> Stepper {
  self.size = size
  self
}

///|
pub fn Stepper::small(self : Stepper) -> Stepper {
  self.with_size(Small)
}

///|
pub fn Stepper::large(self : Stepper) -> Stepper {
  self.with_size(Large)
}

///|
/// 点了某一步：参数是那一步的序号。
pub fn Stepper::on_click(
  self : Stepper,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> Stepper {
  self.on_click = Some(handler)
  self
}

///|
/// 读屏读出的步骤条名字，默认“步骤”。
pub fn Stepper::a11y_label(self : Stepper, label : String) -> Stepper {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for Stepper with fn into_any(self) {
  @ui.component(self)
}

///|
pub extend Stepper with @ui.IntoElement::{into_any}

///|
/// 指示点的直径：特小 8，小 18，大 32，其余 24。
fn stepper_indicator_size(size : Size) -> Float {
  match size {
    XSmall => 8.0
    Small => 18.0
    Large => 32.0
    Medium => 24.0
    Px(v) => v
  }
}

///|
/// 连接线的粗细：特小 1.5，大 3，其余 2。
fn stepper_separator_width(size : Size) -> Float {
  match size {
    XSmall => 1.5
    Large => 3.0
    _ => 2.0
  }
}

///|
/// 连接线和指示点、下一步之间的间隔。
let stepper_gap : Float = 4.0

///|
pub impl @ui.RenderOnce for Stepper with fn render(self, window, app) {
  let theme = Theme::global()
  let c = theme.colors
  let horizontal = self.axis is Horizontal
  let total = self.items.length()
  let base_size = stepper_indicator_size(self.size)
  // 有序号时指示点跟着文字变大；全是图标时不变
  let numbered = self.size != XSmall &&
    self.items.any(item => item.icon is None)
  let indicator_size = if numbered {
    let line = self.size.smaller().input_text_size() * 1.4
    fit_text_height(window, base_size, line)
  } else {
    base_size
  }
  let sep_width = stepper_separator_width(self.size)
  let root = @ui.div().id(self.id).w_full().flex()
  if horizontal {
    root.flex_row_dir(app).items_start() |> ignore
  } else {
    root.flex_col() |> ignore
  }
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  if text is Some(text) {
    root
    .a11y_role(List)
    .a11y_label(self.a11y_label.unwrap_or(text.stepper))
    .a11y_orientation(if horizontal { Horizontal } else { Vertical })
    |> ignore
  }
  for step, item in self.items {
    let step32 = step.to_int()
    let is_last = step + 1 == total
    let disabled = self.disabled || item.disabled
    let reached = step32 <= self.step
    let passed = step32 < self.step
    // 指示点：圆，序号或图标
    let indicator = @ui.div()
      .id("\{self.id}-\{step}-dot")
      .flex_none()
      .size(indicator_size)
      .overflow_hidden()
      .flex()
      .items_center()
      .justify_center()
      .rounded(theme.radius_full())
      .bg(theme.tokens.secondary)
      .text_color(c.secondary_foreground)
    if reached {
      indicator.bg(theme.tokens.primary).text_color(c.primary_foreground)
      |> ignore
    } else if !disabled {
      indicator
      .hover(s => s.bg(theme.tokens.secondary_hover))
      .active(s => s.bg(theme.tokens.secondary_active))
      |> ignore
    }
    if self.size != XSmall {
      indicator
      .text_size(self.size.smaller().input_text_size())
      .child(
        match item.icon {
          Some(icon) => @icons.icon(icon).decorative().into_any()
          None => @ui.div().child((step + 1).to_string()).into_any()
        },
      )
      |> ignore
    }
    // 触发区：指示点加内容。横排时内容在指示点下面，竖排时在它旁边
    let trigger = @ui.div().flex().items_start()
    if horizontal {
      trigger.flex_col().gap(4.0) |> ignore
      if self.text_center {
        trigger.items_center() |> ignore
      }
    } else {
      trigger.flex_row_dir(app).gap(8.0) |> ignore
    }
    trigger.text_size(self.size.smaller().input_text_size()).child(indicator)
    |> ignore
    if horizontal {
      for child in item.children {
        trigger.child(child) |> ignore
      }
    } else if !item.children.is_empty() {
      // 竖排：内容排成一列，放在指示点旁边
      let body = v_flex().min_w(0.0)
      for child in item.children {
        body.child(child) |> ignore
      }
      trigger.child(body) |> ignore
    }
    let trigger_id = "\{self.id}-\{step}"
    if disabled {
      trigger.id(trigger_id).opacity(0.5) |> ignore
    } else {
      cb_activatable(trigger, trigger_id, window, radius=theme.radius, (
        _,
        window,
        app,
      ) => if self.on_click is Some(handler) { handler(step32, window, app) })
      |> ignore
    }
    if text is Some(text) {
      trigger.a11y_role(Button).a11y_merge_descendants() |> ignore
      if item.children.is_empty() {
        trigger.a11y_label(
          kit_format(text.step, [kit_integer(window.locale(), step32 + 1)]),
        )
        |> ignore
      }
      if step32 == self.step {
        trigger.a11y_current(Step) |> ignore
      }
      if disabled {
        trigger.a11y_disabled() |> ignore
      }
    }
    // 一步：触发区加到下一步的连接线
    let cell = @ui.div().id("\{self.id}-item-\{step}").flex().items_start()
    if text is Some(_) {
      cell.a11y_role(ListItem).a11y_position(step + 1, total) |> ignore
    }
    if horizontal {
      cell.flex_row_dir(app) |> ignore
    } else {
      cell.flex_col() |> ignore
    }
    if !is_last {
      cell.flex_1() |> ignore
      if !horizontal {
        // 竖排：步骤之间留出连接线的长度
        cell.pb(stepper_vertical_gap) |> ignore
      }
    }
    if self.text_center && horizontal {
      cell.flex_1().justify_center() |> ignore
    }
    cell.child(trigger) |> ignore
    if !is_last {
      let line = @ui.div()
        .id("\{self.id}-\{step}-line")
        .absolute()
        .flex_1()
        .bg(
          if passed {
            theme.tokens.primary.background
          } else {
            Solid(c.border)
          },
        )
      if horizontal {
        line.h(sep_width).mt((indicator_size - sep_width) / 2.0) |> ignore
        if self.text_center {
          line
          .mx(indicator_size / 2.0 + stepper_gap)
          .inset_s_relative(0.5, app)
          .inset_e_relative(-0.5, app)
          |> ignore
        } else {
          line
          .ms(indicator_size + stepper_gap, app)
          .me(stepper_gap, app)
          .left(0.0)
          .right(0.0)
          |> ignore
        }
      } else {
        // 竖排：连接线在指示点中心线下面，从指示点底边起到下一步
        line
        .w(sep_width)
        .ms((indicator_size - sep_width) / 2.0, app)
        .mt(indicator_size + stepper_gap)
        .mb(stepper_gap)
        .top(0.0)
        .bottom(0.0)
        |> ignore
      }
      cell.child(line) |> ignore
    }
    root.child(cell) |> ignore
  }
  root.into_any()
}

///|
/// 竖排时一步的内容下面到下一步之间留的高度，连接线画在这一段里。
let stepper_vertical_gap : Float = 16.0
