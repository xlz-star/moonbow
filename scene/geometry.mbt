///|
/// 轴对齐矩形，单位是设备像素（已乘缩放系数），原点在左上角。
#derive(Eq, Debug)
pub(all) struct Bounds {
  x : Float
  y : Float
  width : Float
  height : Float
}

///|
/// 不做裁剪时使用的内容遮罩，足以覆盖任何窗口。
pub let unbounded : Bounds = {
  x: -1.0e9,
  y: -1.0e9,
  width: 2.0e9,
  height: 2.0e9,
}

///|
pub fn Bounds::new(
  x : Float,
  y : Float,
  width : Float,
  height : Float,
) -> Bounds {
  { x, y, width, height, }
}

///|
pub fn Bounds::right(self : Bounds) -> Float {
  self.x + self.width
}

///|
pub fn Bounds::bottom(self : Bounds) -> Float {
  self.y + self.height
}

///|
/// 宽或高不大于 0 时视为空。
pub fn Bounds::is_empty(self : Bounds) -> Bool {
  self.width <= 0.0 || self.height <= 0.0
}

///|
/// 点是否在矩形内（含左上边，不含右下边）。
pub fn Bounds::contains(self : Bounds, x : Float, y : Float) -> Bool {
  x >= self.x && x < self.right() && y >= self.y && y < self.bottom()
}

///|
/// 两个矩形的交集；不相交时宽或高为 0。
pub fn Bounds::intersect(self : Bounds, other : Bounds) -> Bounds {
  let x = self.x.max(other.x)
  let y = self.y.max(other.y)
  let right = self.right().min(other.right())
  let bottom = self.bottom().min(other.bottom())
  { x, y, width: (right - x).max(0.0), height: (bottom - y).max(0.0), }
}

///|
/// 四边各向外扩 `amount`。
pub fn Bounds::dilate(self : Bounds, amount : Float) -> Bounds {
  {
    x: self.x - amount,
    y: self.y - amount,
    width: self.width + amount * 2.0,
    height: self.height + amount * 2.0,
  }
}

///|
/// Circular 为圆弧，Continuous 为与直边平滑衔接的圆角超椭圆。
#derive(Eq, Debug)
pub(all) enum CornerShape {
  Circular
  Continuous
}

///|
/// 四个角的圆角半径。
#derive(Eq, Debug)
pub(all) struct Corners {
  top_left : Float
  top_right : Float
  bottom_right : Float
  bottom_left : Float
}

///|
pub fn Corners::all(radius : Float) -> Corners {
  {
    top_left: radius,
    top_right: radius,
    bottom_right: radius,
    bottom_left: radius,
  }
}

///|
/// 把每个圆角限制在 `bounds` 短边的一半以内（与 CSS、GPUI 相同）：给很大的
/// 半径（例如 9999）就得到正圆或胶囊。没有超出时返回自己。
pub fn Corners::clamp_to(self : Corners, bounds : Bounds) -> Corners {
  let max = bounds.width.min(bounds.height).max(0.0) / 2.0
  if self.top_left >= 0.0 &&
    self.top_left <= max &&
    self.top_right >= 0.0 &&
    self.top_right <= max &&
    self.bottom_right >= 0.0 &&
    self.bottom_right <= max &&
    self.bottom_left >= 0.0 &&
    self.bottom_left <= max {
    return self
  }
  {
    top_left: self.top_left.max(0.0).min(max),
    top_right: self.top_right.max(0.0).min(max),
    bottom_right: self.bottom_right.max(0.0).min(max),
    bottom_left: self.bottom_left.max(0.0).min(max),
  }
}

///|
/// 四条边的宽度（边框等）。
#derive(Eq, Debug)
pub(all) struct Edges {
  top : Float
  right : Float
  bottom : Float
  left : Float
}

///|
pub fn Edges::all(width : Float) -> Edges {
  { top: width, right: width, bottom: width, left: width, }
}

///|
/// 内容遮罩：只有落在这个圆角矩形内的像素会被绘制，边缘做半像素抗锯齿。
#derive(Eq, Debug)
pub(all) struct ContentMask {
  bounds : Bounds
  corner_radii : Corners
  /// 相交时每个角可能来自不同的遮罩。低四位从左上起按顺时针标记连续角。
  continuous_corners : Int32
}

///|
pub fn ContentMask::new(
  bounds : Bounds,
  corner_radii~ : Corners = Corners::all(0.0),
  corner_shape~ : CornerShape = Circular,
) -> ContentMask {
  {
    bounds,
    corner_radii: corner_radii.clamp_to(bounds),
    continuous_corners: if corner_shape is Continuous {
      15
    } else {
      0
    },
  }
}

///|
/// 不做裁剪时使用的内容遮罩。
pub let unmasked : ContentMask = {
  bounds: unbounded,
  corner_radii: Corners::all(0.0),
  continuous_corners: 0,
}

///|
/// 两个遮罩的交集。矩形部分精确求交；圆角只沿用与交集的角重合的那个遮罩的
/// 角（两个都重合时取较大的半径）。外层圆角卡片里放一个更小的矩形遮罩时，
/// 没碰到卡片角的部分就是直角，这在常见布局里是精确的。
pub fn ContentMask::intersect(
  self : ContentMask,
  other : ContentMask,
) -> ContentMask {
  if physical_equal(self, unmasked) {
    return other
  }
  if physical_equal(other, unmasked) {
    return self
  }
  let bounds = self.bounds.intersect(other.bounds)
  let a = self.bounds
  let b = other.bounds
  let ar = self.corner_radii
  let br = other.corner_radii
  let near = (u : Float, v : Float) => (u - v).abs() < 0.01
  let mut continuous = 0
  let corner = (
    bit : Int32,
    a_hit : Bool,
    a_radius : Float,
    b_hit : Bool,
    b_radius : Float,
  ) => {
    let from_a : Float = if a_hit { a_radius } else { 0.0 }
    let from_b : Float = if b_hit { b_radius } else { 0.0 }
    if (
        from_a >= from_b && from_a > 0.0 && (self.continuous_corners & bit) != 0
      ) ||
      (
        from_b >= from_a &&
        from_b > 0.0 &&
        (other.continuous_corners & bit) != 0
      ) {
      continuous = continuous | bit
    }
    from_a.max(from_b)
  }
  let left = bounds.x
  let top = bounds.y
  let right = bounds.right()
  let bottom = bounds.bottom()
  let radii : Corners = {
    top_left: corner(
      1,
      near(a.x, left) && near(a.y, top),
      ar.top_left,
      near(b.x, left) && near(b.y, top),
      br.top_left,
    ),
    top_right: corner(
      2,
      near(a.right(), right) && near(a.y, top),
      ar.top_right,
      near(b.right(), right) && near(b.y, top),
      br.top_right,
    ),
    bottom_right: corner(
      4,
      near(a.right(), right) && near(a.bottom(), bottom),
      ar.bottom_right,
      near(b.right(), right) && near(b.bottom(), bottom),
      br.bottom_right,
    ),
    bottom_left: corner(
      8,
      near(a.x, left) && near(a.bottom(), bottom),
      ar.bottom_left,
      near(b.x, left) && near(b.bottom(), bottom),
      br.bottom_left,
    ),
  }
  {
    bounds,
    corner_radii: radii.clamp_to(bounds),
    continuous_corners: continuous,
  }
}

///|
/// 坐标和半径都乘以 `factor`（逻辑像素换成设备像素）。
pub fn ContentMask::scale(self : ContentMask, factor : Float) -> ContentMask {
  let b = self.bounds
  let c = self.corner_radii
  {
    continuous_corners: self.continuous_corners,
    bounds: {
      x: b.x * factor,
      y: b.y * factor,
      width: b.width * factor,
      height: b.height * factor,
    },
    corner_radii: {
      top_left: c.top_left * factor,
      top_right: c.top_right * factor,
      bottom_right: c.bottom_right * factor,
      bottom_left: c.bottom_left * factor,
    },
  }
}

///|
/// 二维仿射变换，与 CSS `matrix(a, b, c, d, tx, ty)` 相同：
/// x' = a·x + c·y + tx，y' = b·x + d·y + ty。
#derive(Eq, Debug)
pub(all) struct Transform {
  a : Float
  b : Float
  c : Float
  d : Float
  tx : Float
  ty : Float
}

///|
let identity_transform : Transform = {
  a: 1.0,
  b: 0.0,
  c: 0.0,
  d: 1.0,
  tx: 0.0,
  ty: 0.0,
}

///|
/// 不做任何变换。
pub fn Transform::identity() -> Transform {
  identity_transform
}

///|
pub fn Transform::translate(x : Float, y : Float) -> Transform {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: x, ty: y, }
}

///|
/// 以原点为中心缩放。
pub fn Transform::scale(sx : Float, sy : Float) -> Transform {
  { a: sx, b: 0.0, c: 0.0, d: sy, tx: 0.0, ty: 0.0, }
}

///|
/// 以原点为中心顺时针旋转 `radians` 弧度（y 轴朝下）。
pub fn Transform::rotate(radians : Float) -> Transform {
  let r = radians.to_double()
  let cos = Float::from_double(@math.cos(r))
  let sin = Float::from_double(@math.sin(r))
  { a: cos, b: sin, c: -sin, d: cos, tx: 0.0, ty: 0.0, }
}

///|
/// 先做 `self` 再做 `next` 的变换。
pub fn Transform::then(self : Transform, next : Transform) -> Transform {
  {
    a: next.a * self.a + next.c * self.b,
    b: next.b * self.a + next.d * self.b,
    c: next.a * self.c + next.c * self.d,
    d: next.b * self.c + next.d * self.d,
    tx: next.a * self.tx + next.c * self.ty + next.tx,
    ty: next.b * self.tx + next.d * self.ty + next.ty,
  }
}

///|
/// 变换一个点。
pub fn Transform::apply(
  self : Transform,
  x : Float,
  y : Float,
) -> (Float, Float) {
  (self.a * x + self.c * y + self.tx, self.b * x + self.d * y + self.ty)
}

///|
/// 逆变换；退化（某个方向缩放为 0）时为 `None`。
pub fn Transform::inverse(self : Transform) -> Transform? {
  let det = self.a * self.d - self.b * self.c
  if det.abs() < 1.0e-12 {
    return None
  }
  let a = self.d / det
  let b = -self.b / det
  let c = -self.c / det
  let d = self.a / det
  Some({
    a,
    b,
    c,
    d,
    tx: -(a * self.tx + c * self.ty),
    ty: -(b * self.tx + d * self.ty),
  })
}

///|
pub fn Transform::is_identity(self : Transform) -> Bool {
  self.a == 1.0 &&
  self.b == 0.0 &&
  self.c == 0.0 &&
  self.d == 1.0 &&
  self.tx == 0.0 &&
  self.ty == 0.0
}

///|
/// 只有平移和缩放（矩形变换后仍是轴对齐的矩形）。
pub fn Transform::is_axis_aligned(self : Transform) -> Bool {
  self.b == 0.0 && self.c == 0.0
}

///|
/// 平移部分乘以 `factor`：逻辑像素下的变换换成设备像素下的。
pub fn Transform::scale_translation(
  self : Transform,
  factor : Float,
) -> Transform {
  { ..self, tx: self.tx * factor, ty: self.ty * factor, }
}

///|
/// 矩形变换后的轴对齐包围盒。
pub fn Transform::map_bounds(self : Transform, bounds : Bounds) -> Bounds {
  let (x0, y0) = self.apply(bounds.x, bounds.y)
  let (x1, y1) = self.apply(bounds.right(), bounds.y)
  let (x2, y2) = self.apply(bounds.x, bounds.bottom())
  let (x3, y3) = self.apply(bounds.right(), bounds.bottom())
  let left = x0.min(x1).min(x2).min(x3)
  let top = y0.min(y1).min(y2).min(y3)
  let right = x0.max(x1).max(x2).max(x3)
  let bottom = y0.max(y1).max(y2).max(y3)
  { x: left, y: top, width: right - left, height: bottom - top, }
}

///|
/// 遮罩变换后的遮罩。只有平移和缩放时是精确的（圆角按较小的缩放比例算）；
/// 有旋转或错切时取包围盒，丢掉圆角。
pub fn Transform::map_mask(self : Transform, mask : ContentMask) -> ContentMask {
  let bounds = self.map_bounds(mask.bounds)
  if !self.is_axis_aligned() {
    return ContentMask::new(bounds)
  }
  let factor = self.a.abs().min(self.d.abs())
  let c = mask.corner_radii
  {
    bounds,
    continuous_corners: mask.continuous_corners,
    corner_radii: {
      top_left: c.top_left * factor,
      top_right: c.top_right * factor,
      bottom_right: c.bottom_right * factor,
      bottom_left: c.bottom_left * factor,
    },
  }
}
