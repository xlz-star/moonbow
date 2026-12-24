// 角标，移植自 gpui-kit 的 `badge.rs`（Apache-2.0）：叠在子元素右上角的
// 数字或小圆点，或者右下角的图标。

///|
#derive(Eq, Debug)
pub(all) enum BadgeVariant {
  /// 数字，为 0 时不显示，超过上限显示“上限+”
  Number
  /// 小圆点
  Dot
  /// 右下角的图标（例如在线状态）
  Icon(@icons.IconName)
}

///|
pub struct Badge {
  priv children : Array[@ui.AnyElement]
  priv mut variant : BadgeVariant
  priv mut count : Int32
  priv mut max : Int32
  priv mut size : Size
  priv mut color : @scene.Rgba?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 数字角标，默认 0（不显示）、上限 99。
pub fn Badge::new() -> Badge {
  {
    children: [],
    variant: Number,
    count: 0,
    max: 99,
    size: Medium,
    color: None,
    refine: None,
  }
}

///|
pub fn Badge::count(self : Badge, count : Int32) -> Badge {
  self.count = count
  self
}

///|
pub fn Badge::max(self : Badge, max : Int32) -> Badge {
  self.max = max
  self
}

///|
pub fn Badge::dot(self : Badge) -> Badge {
  self.variant = Dot
  self
}

///|
pub fn Badge::icon(self : Badge, icon : @icons.IconName) -> Badge {
  self.variant = Icon(icon)
  self
}

///|
/// 角标颜色，默认是主题的红色。
pub fn Badge::color(self : Badge, color : @scene.Rgba) -> Badge {
  self.color = Some(color)
  self
}

///|
pub fn Badge::with_size(self : Badge, size : Size) -> Badge {
  self.size = size
  self
}

///|
pub fn Badge::small(self : Badge) -> Badge {
  self.with_size(Small)
}

///|
pub fn Badge::large(self : Badge) -> Badge {
  self.with_size(Large)
}

///|
/// 在角标所在的容器自己的样式之后再追加样式（`Badge` 本身就是包着子元素的容器）。
pub fn Badge::refine(self : Badge, f : (@ui.Div) -> @ui.Div) -> Badge {
  self.refine = Some(f)
  self
}

///|
/// 角标叠在它上面的元素。
pub fn[E : @ui.IntoElement] Badge::child(self : Badge, child : E) -> Badge {
  self.children.push(child.into_any())
  self
}

///|
pub impl @ui.IntoElement for Badge with fn into_any(self) {
  @ui.component(self)
}

///|
/// 数字角标显示的文字。
fn Badge::count_text(self : Badge) -> String {
  if self.count > self.max {
    "\{self.max}+"
  } else {
    self.count.to_string()
  }
}

///|
pub impl @ui.RenderOnce for Badge with fn render(self, window, app) {
  let theme = Theme::global()
  let root = @ui.div()
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.children(self.children) |> ignore
  let visible = match self.variant {
    Number => self.count > 0
    Dot | Icon(_) => true
  }
  if !visible {
    return root.into_any()
  }
  let (size, text_size) : (Float, Float) = match self.size {
    Large => (24.0, 14.0)
    Medium | Px(_) => (16.0, 10.0)
    Small | XSmall => (10.0, 8.0)
  }
  let mark = h_flex()
    .absolute()
    .justify_center()
    .rounded(theme.radius_full())
    .bg(self.color.unwrap_or(theme.colors.red))
    .text_color(@scene.rgb(0xFFFFFFU))
    .text_size(text_size)
  match self.variant {
    Dot => mark.top(0.0).inset_e(0.0, app).size(6.0) |> ignore
    Number => {
      let text = self.count_text()
      let n = Float::from_int(text.length())
      let (top, inset) : (Float, Float) = match self.size {
        Large => (2.0, -n)
        Medium | Px(_) => (-3.0, -3.0 * n)
        Small | XSmall => (-4.0, -4.0 * n)
      }
      // 文字放大时角标往四周长，中心不动
      let growth = text_growth(window, 10.0)
      let padding = rem(0.125)
      let min_width = rem(0.875)
      let widened = if growth > 0.0 {
        let width = window
          .text_system()
          .layout(text, {
            ..window.text_style().style,
            font_size: 10.0,
            line_height: 10.0,
          })
          .width()
        (width * window.text_scale() + padding * 2.0).max(min_width + growth) -
        (width + padding * 2.0).max(min_width)
      } else {
        0.0
      }
      mark
      .top(top - growth / 2.0)
      .inset_e(inset - widened / 2.0, app)
      .p(padding)
      .min_w(min_width + growth)
      .text_size(10.0)
      .line_height(10.0)
      .child(text)
      |> ignore
    }
    Icon(icon) =>
      mark
      .inset_e(0.0, app)
      .bottom(0.0)
      .size(size)
      .border(1.0)
      .border_color(theme.colors.background)
      .child(@icons.icon(icon).size(text_size).decorative())
      |> ignore
  }
  root.child(mark).into_any()
}
