// 背景：纯色、两个色标的线性渐变（语义与 GPUI 的 `Background`、`linear_gradient`、
// `linear_color_stop` 相同，Apache-2.0），以及多色标的线性、径向和扫描渐变。

///|
/// 渐变在哪个颜色空间里插值。
#derive(Eq, Debug)
pub(all) enum ColorSpace {
  /// 直接在 sRGB 编码值上插值，与 CSS 渐变的默认行为一致
  Srgb
  /// 转到 Oklab 里插值：中间色在感知上更均匀，不会像 sRGB 插值那样发灰
  Oklab
}

///|
/// 渐变的一个色标：`percentage` 是色标在渐变线上的位置，0 是起点、1 是终点。径向渐变
/// 里 0 是中心、1 是半径处，扫描渐变里 0 到 1 是一整圈。
#derive(Eq, Debug)
pub(all) struct LinearColorStop {
  color : Rgba
  percentage : Float
}

///|
pub fn linear_color_stop(color : Rgba, percentage : Float) -> LinearColorStop {
  { color, percentage, }
}

///|
/// 填充的背景。
///
/// 渐变角度的约定与 CSS 一致：0 度自下向上，90 度自左向右，180 度自上向下，
/// 顺时针增大。渐变线上的位置 t 按 GPUI 的方式算：把方向向量里较短的那一维
/// 按框的宽高比缩小，沿缩小后的方向投影，再除以方向更靠近的那条边的边长
/// （方向偏水平取宽，否则取高），所以对非正方形的框，对角方向的渐变不是
/// CSS 那种角到角。`from.percentage` 之前是起点色，`to.percentage` 之后是
/// 终点色；两者相等时是一条硬边。
///
/// `Gradient` 是其余的渐变：超过两个色标的线性渐变、径向渐变、扫描渐变，用
/// `linear_gradient_stops`、`radial_gradient`、`sweep_gradient` 构造。
#derive(Eq, Debug)
pub(all) enum Background {
  Solid(Rgba)
  LinearGradient(
    angle~ : Float,
    from~ : LinearColorStop,
    to~ : LinearColorStop,
    color_space~ : ColorSpace,
  )
  Gradient(Gradient)
}

///|
/// 径向渐变的半径，都按渐变所在的框的尺寸算，框变大渐变跟着变大。
#derive(Eq, Debug)
pub(all) enum GradientRadius {
  /// 圆，半径是框的短边的多少倍
  Circle(Float)
  /// 椭圆，横、纵半径各是框的宽、高的多少倍
  Ellipse(Float, Float)
}

///|
/// 渐变的形状。中心是框里的相对位置：(0, 0) 是左上角，(1, 1) 是右下角，可以在框外。
#derive(Eq, Debug)
pub(all) enum GradientShape {
  /// 沿一个方向，角度的约定见 `Background`
  Linear(angle~ : Float)
  /// 从中心向外
  Radial(center_x~ : Float, center_y~ : Float, radius~ : GradientRadius)
  /// 绕中心转一圈，从 `angle` 度（0 度朝上）开始顺时针
  Sweep(center_x~ : Float, center_y~ : Float, angle~ : Float)
}

///|
/// 多色标渐变。色标按顺序排好，位置只增不减，相邻两个位置相同时是一条硬边；第一个
/// 色标之前是它的颜色，最后一个之后也是它的颜色。
///
/// 几个图元共用同一份色标时（例如一行字）只上传一次，所以改不透明度不复制色标。
#derive(Eq, Debug)
pub struct Gradient {
  shape : GradientShape
  stops : Array[LinearColorStop]
  color_space : ColorSpace
  /// 乘到每个色标 alpha 上的系数
  opacity : Float
}

///|
/// 一个渐变最多用这么多个色标，多出来的忽略。
pub const MAX_GRADIENT_STOPS : Int32 = 256

///|
/// 可以当作背景使用的值，让 `Div::bg`、`Window::paint_quad` 这类接口既收
/// 纯色（`Rgba`）也收渐变（`Background`）。
pub(open) trait IntoBackground {
  fn into_background(Self) -> Background
}

///|
pub impl IntoBackground for Rgba with fn into_background(self) {
  Solid(self)
}

///|
pub impl IntoBackground for Background with fn into_background(self) {
  self
}

///|
/// 在 sRGB 空间里插值的线性渐变；`angle` 是角度（度），见 `Background`。
/// 要换颜色空间用 `Background::color_space`。
pub fn linear_gradient(
  angle : Float,
  from : LinearColorStop,
  to : LinearColorStop,
) -> Background {
  LinearGradient(angle~, from~, to~, color_space=Srgb)
}

///|
/// 色标的位置要只增不减：比前一个小的抬到和前一个相同（与 CSS 一样）。没有色标时是
/// 透明，只有一个时是纯色。
fn gradient(
  shape : GradientShape,
  stops : ArrayView[LinearColorStop],
) -> Background {
  guard stops.length() > 0 else { return Solid(transparent) }
  if stops.length() == 1 {
    return Solid(stops[0].color)
  }
  let ordered = Array(capacity=stops.length().min(MAX_GRADIENT_STOPS))
  let mut last = stops[0].percentage
  for stop in stops {
    if ordered.length() == MAX_GRADIENT_STOPS {
      break
    }
    last = last.max(stop.percentage)
    ordered.push({ ..stop, percentage: last, })
  }
  match shape {
    Linear(angle~) if ordered.length() == 2 =>
      LinearGradient(angle~, from=ordered[0], to=ordered[1], color_space=Srgb)
    _ => Gradient({ shape, stops: ordered, color_space: Srgb, opacity: 1.0, })
  }
}

///|
/// 多个色标的线性渐变，在 sRGB 空间里插值；`angle` 同 `linear_gradient`。
///
/// 色标按顺序给，位置不能倒退：比前一个小的按前一个的位置算，相同位置的两个色标是
/// 一条硬边。最多 `MAX_GRADIENT_STOPS` 个。
pub fn linear_gradient_stops(
  angle : Float,
  stops : ArrayView[LinearColorStop],
) -> Background {
  gradient(Linear(angle~), stops)
}

///|
/// 径向渐变：从中心向外，色标位置 0 在中心、1 在半径处，半径以外是最后一个色标的
/// 颜色。默认是中心在正中、碰到四边的椭圆。色标的规则同 `linear_gradient_stops`。
pub fn radial_gradient(
  stops : ArrayView[LinearColorStop],
  center_x~ : Float = 0.5,
  center_y~ : Float = 0.5,
  radius~ : GradientRadius = Ellipse(0.5, 0.5),
) -> Background {
  gradient(Radial(center_x~, center_y~, radius~), stops)
}

///|
/// 扫描渐变（CSS 的 `conic-gradient`）：绕中心顺时针转一圈，色标位置 0 在 `angle`
/// 度的方向上（0 度朝上），1 转回原处。首尾颜色不同时接缝是一条硬边。色标的规则同
/// `linear_gradient_stops`。
pub fn sweep_gradient(
  stops : ArrayView[LinearColorStop],
  center_x~ : Float = 0.5,
  center_y~ : Float = 0.5,
  angle~ : Float = 0.0,
) -> Background {
  gradient(Sweep(center_x~, center_y~, angle~), stops)
}

///|
/// 换渐变的插值颜色空间；纯色不受影响。
pub fn Background::color_space(
  self : Background,
  color_space : ColorSpace,
) -> Background {
  match self {
    Solid(_) => self
    LinearGradient(angle~, from~, to~, ..) =>
      LinearGradient(angle~, from~, to~, color_space~)
    Gradient(gradient) => Gradient({ ..gradient, color_space, })
  }
}

///|
/// 每个颜色的不透明度都乘以 `factor`（渐变的每个色标各乘一次）。
pub fn Background::opacity(self : Background, factor : Float) -> Background {
  match self {
    Solid(color) => Solid(color.opacity(factor))
    LinearGradient(angle~, from~, to~, color_space~) =>
      LinearGradient(
        angle~,
        from={ ..from, color: from.color.opacity(factor), },
        to={ ..to, color: to.color.opacity(factor), },
        color_space~,
      )
    Gradient(gradient) =>
      Gradient({ ..gradient, opacity: gradient.opacity * factor, })
  }
}

///|
/// 对每个颜色调用 `f`，渐变的走向和色标位置不变。
pub fn Background::map_colors(
  self : Background,
  f : (Rgba) -> Rgba,
) -> Background {
  match self {
    Solid(color) => Solid(f(color))
    LinearGradient(angle~, from~, to~, color_space~) =>
      LinearGradient(
        angle~,
        from={ ..from, color: f(from.color), },
        to={ ..to, color: f(to.color), },
        color_space~,
      )
    Gradient(gradient) =>
      Gradient({
        ..gradient,
        opacity: 1.0,
        stops: gradient.stops.map(stop => {
          ..stop,
          color: f(stop.color.opacity(gradient.opacity)),
        }),
      })
  }
}

///|
/// 最不透明的地方的 alpha：纯色就是它的 alpha，渐变取各个色标里最大的。
pub fn Background::max_alpha(self : Background) -> Float {
  match self {
    Solid(color) => color.a
    LinearGradient(from~, to~, ..) => from.color.a.max(to.color.a)
    Gradient(gradient) => {
      let mut alpha : Float = 0.0
      for stop in gradient.stops {
        alpha = alpha.max(stop.color.a)
      }
      alpha * gradient.opacity
    }
  }
}

///|
/// 是不是完全透明：纯色的 alpha 为 0，或者渐变的每个色标都是。
pub fn Background::is_transparent(self : Background) -> Bool {
  self.max_alpha() <= 0.0
}
