// 进度条和骨架屏，移植自 gpui-kit 的 `progress/progress.rs`、`skeleton.rs`
// （Apache-2.0）。进度变化时按主题的动画节奏过渡；`loading` 是不确定进度，
// 一段色条来回扫动。系统开了“减少动态效果”时直接跳到目标、不扫动。

///|
pub struct Progress {
  priv id : String
  priv mut value : Float
  priv mut loading : Bool
  priv mut size : Size
  priv mut color : @scene.Rgba?
  priv mut rounded : Float?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  /// 读屏读出的名字（“上传进度”）
  priv mut a11y_label : String?
}

///|
/// 新建进度条，进度 0。`id` 用来跨帧记住过渡的状态。
pub fn Progress::new(id : String) -> Progress {
  {
    id,
    value: 0.0,
    loading: false,
    size: Medium,
    color: None,
    rounded: None,
    refine: None,
    a11y_label: None,
  }
}

///|
/// 进度，0 到 100。
pub fn Progress::value(self : Progress, value : Float) -> Progress {
  self.value = value.clamp(min=0.0, max=100.0)
  self
}

///|
/// 读屏读出的名字（“上传进度”）；不设时念“进度”。
pub fn Progress::a11y_label(self : Progress, label : String) -> Progress {
  self.a11y_label = Some(label)
  self
}

///|
/// 圆角：默认是粗细的一半（胶囊形），主题没有圆角时是 0。给了就盖过它，轨道和色条
/// 用同样的圆角。
pub fn Progress::rounded(self : Progress, radius : Float) -> Progress {
  self.rounded = Some(radius)
  self
}

///|
/// 在进度条自己的样式之后再追加样式。
pub fn Progress::refine(self : Progress, f : (@ui.Div) -> @ui.Div) -> Progress {
  self.refine = Some(f)
  self
}

///|
/// 不确定进度：色条来回扫动，忽略 `value`。
pub fn Progress::loading(self : Progress, loading : Bool) -> Progress {
  self.loading = loading
  self
}

///|
/// 色条颜色，默认是主题的 `progress_bar`；轨道是它的 20% 不透明度。
pub fn Progress::color(self : Progress, color : @scene.Rgba) -> Progress {
  self.color = Some(color)
  self
}

///|
/// 粗细：四档（4、6、8、10 像素），或者直接给像素。
pub fn Progress::with_size(self : Progress, size : Size) -> Progress {
  self.size = size
  self
}

///|
pub fn Progress::small(self : Progress) -> Progress {
  self.with_size(Small)
}

///|
pub fn Progress::large(self : Progress) -> Progress {
  self.with_size(Large)
}

///|
pub impl @ui.IntoElement for Progress with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Progress with fn render(self, window, app) {
  let theme = Theme::global()
  let color : @scene.Background = match self.color {
    Some(color) => Solid(color)
    None => theme.tokens.progress_bar.background
  }
  let (height, pill) : (Float, Float) = match self.size {
    XSmall => (4.0, 2.0)
    Small => (6.0, 3.0)
    Medium => (8.0, 4.0)
    Large => (10.0, 5.0)
    Px(h) => (h, h / 2.0)
  }
  let radius : Float = match self.rounded {
    Some(r) => r
    None => if theme.radius == 0.0 { 0.0 } else { pill }
  }
  let value = window.transition(
    self.value,
    @ui.Transition::new(theme.motion.duration_normal).with_easing(
      theme.motion.easing_move,
    ),
    id=self.id + "#indicator",
  )
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  // 进度从起点边填起：从右往左时是右边
  let indicator = @ui.div()
    .absolute()
    .top(0.0)
    .inset_s(0.0, app)
    .h_full()
    .bg(color)
    .rounded(radius)
  let indicator = if self.loading && !app.reduce_motion() {
    indicator
    |> @ui.with_animation(
      @ui.Animation::new(1000.0).repeat(),
      (d, t) => {
        let start = @ui.ease_in_out(((t - 0.5) / 0.5).clamp(min=0.0, max=1.0))
        let end = @ui.ease_in_out(1.0 - t)
        // 扫动的色条：前沿（终点边）缩进 `end`，后沿（起点边）过半后缩进 `start`
        if rtl {
          if t > 0.5 {
            d.right_relative(start) |> ignore
          }
          d.left_relative(end)
        } else {
          if t > 0.5 {
            d.left_relative(start) |> ignore
          }
          d.right_relative(end)
        }
      },
      id="progress-loading",
    )
  } else if self.loading {
    // 减少动态效果：不扫动，停在中间一段
    indicator.left_relative(0.325).right_relative(0.325).into_any()
  } else {
    indicator.w_relative(value / 100.0).into_any()
  }
  let root = @ui.div().id(self.id).w_full().h(height).rounded(radius)
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if window.accessibility_recording() {
    root
    .a11y_role(ProgressIndicator)
    .a11y_label(self.a11y_label.unwrap_or(KitStrings::of(window).progress))
    |> ignore
    if self.loading {
      // 不确定进度：没有数值，只告诉读屏“正在进行”
      root.a11y_busy() |> ignore
    } else {
      root
      .a11y_range(self.value.to_double(), min=0.0, max=100.0)
      .a11y_value("\{a11y_number(self.value.to_double())}%")
      |> ignore
    }
  }
  root
  .child(
    @ui.div().absolute().size_full().bg(color.opacity(0.2)).rounded(radius),
  )
  .child(indicator)
  .into_any()
}

///|
/// 骨架屏：内容加载出来之前占位的色块，明暗缓慢起伏。默认占满宽度、高 1 rem，
/// 用 `refine` 改尺寸和圆角。
pub struct Skeleton {
  priv mut secondary : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn Skeleton::new() -> Skeleton {
  { secondary: false, refine: None, }
}

///|
/// 浅一些的颜色。
pub fn Skeleton::secondary(self : Skeleton, secondary : Bool) -> Skeleton {
  self.secondary = secondary
  self
}

///|
pub fn Skeleton::refine(self : Skeleton, f : (@ui.Div) -> @ui.Div) -> Skeleton {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Skeleton with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Skeleton with fn render(self, _window, _app) {
  let color = Theme::global().colors.skeleton
  let block = @ui.div()
    .w_full()
    .h(rem(1.0))
    .bg(if self.secondary { color.opacity(0.5) } else { color })
  let block = match self.refine {
    Some(f) => f(block)
    None => block
  }
  block
  |> @ui.with_animation(
    @ui.Animation::new(2000.0).repeat().with_easing(@ui.bounce(@ui.ease_in_out)),
    (d, t) => d.opacity(1.0 - t * 0.5),
    id="skeleton",
  )
}
