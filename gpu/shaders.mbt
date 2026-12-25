///|
/// Quad、Shadow 和单色精灵的 WGSL 着色器。
///
/// 圆角矩形 SDF、边框混合和阴影的高斯积分近似参考了 Zed GPUI 的
/// `platform/blade/shaders.wgsl`（Apache-2.0）。
///
/// 每个图元一个实例，用 4 个顶点的三角形条带画出包围矩形；
/// 实例数据放在只读 storage buffer 里，布局见 `encode.mbt`。
///
/// 图元的位置、圆角和内容遮罩都在局部坐标里，顶点经实例的仿射变换
/// （`transform` 是 (a, b, c, d)，`translation.xy` 是平移）落到窗口坐标；
/// 片元在局部坐标里算距离场和遮罩，再按窗口坐标的 `clip` 裁剪。没有变换时
/// 局部坐标就是窗口坐标。
let shaders_wgsl : String =
  #|struct Globals {
  #|  viewport_size: vec2<f32>,
  #|  pad: vec2<f32>,
  #|}
  #|
  #|@group(0) @binding(0) var<uniform> globals: Globals;
  #|
  #|// bounds / content_mask / clip: (x, y, width, height)
  #|// corner_radii / mask_radii / clip_radii: (top_left, top_right, bottom_right, bottom_left)
  #|// border_widths: (top, right, bottom, left)
  #|struct Quad {
  #|  bounds: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  // 纯色，或渐变的起点色（sRGB 编码、非预乘）
  #|  background: vec4<f32>,
  #|  // 渐变的终点色；纯色时不用
  #|  gradient_to: vec4<f32>,
  #|  // x: 渐变角度（度）, y: 起点色标位置, z: 终点色标位置,
  #|  // w: 种类（0 纯色, 1 在 sRGB 里插值的渐变, 2 在 Oklab 里插值的渐变）
  #|  gradient: vec4<f32>,
  #|  border_color: vec4<f32>,
  #|  corner_radii: vec4<f32>,
  #|  border_widths: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|struct Shadow {
  #|  bounds: vec4<f32>,
  #|  corner_radii: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  color: vec4<f32>,
  #|  // x: blur_radius（sigma）
  #|  params: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|// tile: 图集中的 (x, y, width, height)，单位是纹素
  #|struct Sprite {
  #|  bounds: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  color: vec4<f32>,
  #|  tile: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|// 路径精灵：从图集取覆盖率，用背景着色。background / gradient_to / gradient 的含义
  #|// 同 Quad；bounds 是图块的位置，渐变相对 gradient_bounds（路径几何的精确包围盒）
  #|// 计算，两者不一定重合。
  #|struct PathSprite {
  #|  bounds: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  background: vec4<f32>,
  #|  gradient_to: vec4<f32>,
  #|  gradient: vec4<f32>,
  #|  gradient_bounds: vec4<f32>,
  #|  tile: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|struct PolySprite {
  #|  bounds: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  tile: vec4<f32>,
  #|  // x: 不透明度
  #|  params: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|struct ImageSprite {
  #|  bounds: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  // x: 不透明度
  #|  params: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|}
  #|
  #|struct Backdrop {
  #|  region: vec4<f32>,
  #|  // xy 是有效源区域的右下角，zw 是卷积方向
  #|  limits: vec4<f32>,
  #|  // x 是缩小后的 sigma，y 是合成不透明度（负值表示中间步骤或呈现）
  #|  // z 为正时逐像素合成同尺寸图层，值为整层不透明度，呈现帧时为 1
  #|  // w 为 1 时逐像素变换，为 2 时先变换再对 2×2 像素取均值
  #|  // w 为 -1 时合成玻璃，color_r/g/b 分别存折射参数、光源坐标和表面色
  #|  params: vec4<f32>,
  #|  bounds: vec4<f32>,
  #|  corner_radii: vec4<f32>,
  #|  content_mask: vec4<f32>,
  #|  mask_radii: vec4<f32>,
  #|  transform: vec4<f32>,
  #|  translation: vec4<f32>,
  #|  clip: vec4<f32>,
  #|  clip_radii: vec4<f32>,
  #|  color_r: vec4<f32>,
  #|  color_g: vec4<f32>,
  #|  color_b: vec4<f32>,
  #|  color_a: vec4<f32>,
  #|  bias: vec4<f32>,
  #|}
  #|
  #|// 多色标、径向和扫描渐变的图元。色标个数不定，实例缓冲由等长的槽组成：一个图元槽，前面是
  #|// 它的色标槽（相邻图元可以共用），排法见 `internal/gpu_encode/gradient.mbt`。
  #|//
  #|// 图元槽（v[15].w 是 1，色标槽和补齐用的空槽是 0）：
  #|//   0 bounds, 1 content_mask, 2 mask_radii,
  #|//   矩形：3 border_color, 4 corner_radii, 5 border_widths；精灵：3 tile
  #|//   6 (中心 x, 中心 y, a, b), 7 (形状, 插值空间, 不透明度, 扫描的起始方向),
  #|//   8 (色标槽相对本槽的位置, 色标个数), 9 transform, 10 translation, 11 clip, 12 clip_radii
  #|// 色标槽放 8 个色标，每个是换到插值空间的颜色和 (位置, 和前一个色标间距的倒数)。
  #|struct GradientSlot {
  #|  v: array<vec4<f32>, 16>,
  #|}
  #|
  #|// 矢量路径的实例缓冲也由等长的槽组成：图元头后面跟着它的格子，排法见
  #|// `internal/gpu_encode/path.mbt`。只有格子槽的 v[7].w 是 1。
  #|//
  #|// 图元头：0 (原点 x, 原点 y, 像素最大算多大, 1 是奇偶规则), 1 content_mask, 2 mask_radii,
  #|//   3 transform, 4 (平移 x, 平移 y, 1 是渐变, 纯色的 alpha), 5 clip, 6 clip_radii, 7 纯色的 rgb
  #|//   渐变接着一个槽，0 到 2 同 GradientSlot 的 6 到 8；再后面是色标槽，一槽 4 个色标
  #|// 格子槽：0 矩形，1 到 6 先是线段 (起点, 终点)，再是轮廓和格子左边界的交点，一条两个
  #|//   (y, 从这里往下绕数变多少)，7 (图元头相对本槽的位置, 线段数 + 交点条数 * 512, 绕数, 1)
  #|//   超过 6 条时接着溢出槽，一槽 7 条。坐标都相对路径原点
  #|struct PathSlot {
  #|  v: array<vec4<f32>, 8>,
  #|}
  #|
  #|@group(0) @binding(1) var<storage, read> b_quads: array<Quad>;
  #|@group(0) @binding(2) var<storage, read> b_shadows: array<Shadow>;
  #|@group(0) @binding(3) var<storage, read> b_sprites: array<Sprite>;
  #|@group(0) @binding(4) var<storage, read> b_poly_sprites: array<PolySprite>;
  #|@group(0) @binding(5) var<storage, read> b_images: array<ImageSprite>;
  #|@group(0) @binding(6) var<storage, read> b_path_sprites: array<PathSprite>;
  #|@group(0) @binding(7) var<storage, read> b_backdrops: array<Backdrop>;
  #|@group(0) @binding(8) var<storage, read> b_gradient_quads: array<GradientSlot>;
  #|@group(0) @binding(9) var<storage, read> b_gradient_sprites: array<GradientSlot>;
  #|@group(0) @binding(10) var<storage, read> b_paths: array<PathSlot>;
  #|
  #|// 精灵的图集页：单色精灵用单通道覆盖率纹理，彩色精灵用 RGBA 纹理（sRGB 编码、
  #|// 非预乘）。精灵与纹素 1:1 对齐，用 textureLoad 直接取值；有变换时双线性采样。
  #|// 图片也绑在这里：每张图片一张带 mipmap 的 RGBA 纹理（预乘 alpha），按缩放
  #|// 用三线性采样器采样
  #|@group(1) @binding(0) var t_atlas: texture_2d<f32>;
  #|@group(1) @binding(1) var s_image: sampler;
  #|
  #|const PI: f32 = 3.1415926;
  #|
  #|fn unit_vertex(vertex_id: u32) -> vec2<f32> {
  #|  return vec2<f32>(f32(vertex_id & 1u), 0.5 * f32(vertex_id & 2u));
  #|}
  #|
  #|fn is_identity(transform: vec4<f32>, translation: vec4<f32>) -> bool {
  #|  return all(transform == vec4<f32>(1.0, 0.0, 0.0, 1.0)) && all(translation.xy == vec2<f32>(0.0));
  #|}
  #|
  #|fn transform_point(point: vec2<f32>, transform: vec4<f32>, translation: vec4<f32>) -> vec2<f32> {
  #|  return vec2<f32>(
  #|    transform.x * point.x + transform.z * point.y + translation.x,
  #|    transform.y * point.x + transform.w * point.y + translation.y,
  #|  );
  #|}
  #|
  #|fn to_ndc(position: vec2<f32>) -> vec4<f32> {
  #|  let ndc = position / globals.viewport_size * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0);
  #|  return vec4<f32>(ndc, 0.0, 1.0);
  #|}
  #|
  #|fn pick_corner_radius(center_to_point: vec2<f32>, radii: vec4<f32>) -> f32 {
  #|  if (center_to_point.x < 0.0) {
  #|    return select(radii.x, radii.w, center_to_point.y >= 0.0);
  #|  }
  #|  return select(radii.y, radii.z, center_to_point.y >= 0.0);
  #|}
  #|
  #|// 连续圆角。拟合参数来自 Flutter Impeller 的 round_superellipse_param.cc，
  #|// Copyright 2013 The Flutter Authors. All rights reserved. 见 gpu/LICENSE.flutter。
  #|// 每条边按相邻半径分段。a 为该角沿边的长度，返回超椭圆指数和接点离角的距离。
  #|const RSE_FIT = array<vec2<f32>, 11>(
  #|  vec2<f32>(2.0, 1.13276676), vec2<f32>(2.18349805, 1.20311921),
  #|  vec2<f32>(2.33888662, 1.28698796), vec2<f32>(2.48660575, 1.36351941),
  #|  vec2<f32>(2.62226596, 1.44717976), vec2<f32>(2.75148990, 1.53385819),
  #|  vec2<f32>(3.36298265, 1.98288283), vec2<f32>(4.08649929, 2.23811846),
  #|  vec2<f32>(4.85481134, 2.47563463), vec2<f32>(5.62945551, 2.72948597),
  #|  vec2<f32>(6.43023796, 2.98020421));
  #|const RSE_GAP: f32 = 0.29289321881;
  #|
  #|fn octant_fit(a: f32, radius: f32) -> vec2<f32> {
  #|  let ratio = max(2.0, 2.0 * a / radius);
  #|  var fit: vec2<f32>;
  #|  if (ratio >= 5.0) {
  #|    fit = RSE_FIT[10] + (ratio - 5.0) * vec2<f32>(1.559599389, 0.522807185);
  #|  } else {
  #|    let step = select((ratio - 2.0) * 10.0, 2.0 * ratio, ratio >= 2.5);
  #|    let i = min(u32(step), 9u);
  #|    fit = mix(RSE_FIT[i], RSE_FIT[i + 1u], step - f32(i));
  #|  }
  #|  return vec2<f32>(fit.x, a / fit.y);
  #|}
  #|
  #|// 以角为原点，坐标沿边向内。超椭圆 x^n + y^n = a^n 在交换两轴后不变。
  #|fn super_inset(u: f32, a: f32, n: f32) -> f32 {
  #|  let base = saturate(1.0 - u / a);
  #|  return a * (1.0 - pow(max(0.0, 1.0 - pow(base, n)), 1.0 / n));
  #|}
  #|
  #|// 用接点切线确定弧半径，再用接点和对角线上的中点求圆心。w 为接点法向距离。
  #|fn octant_arc(a: f32, radius: f32, fit: vec2<f32>) -> vec4<f32> {
  #|  let u = fit.y;
  #|  let v = super_inset(u, a, fit.x);
  #|  let slope = pow((a - u) / (a - v), fit.x - 1.0);
  #|  let mid = radius * RSE_GAP;
  #|  let r = ((u - slope * v) / (1.0 - slope) - mid) * 1.41421356;
  #|  let chord = vec2<f32>(u - mid, mid - v);
  #|  let factor = sqrt(max(0.0, r * r / dot(chord, chord) - 0.25));
  #|  let center = 0.5 * (vec2<f32>(u, v) + vec2<f32>(mid)) + chord.yx * factor;
  #|  return vec4<f32>(center, r, v);
  #|}
  #|
  #|fn continuous_distance(p: vec2<f32>, half_size: vec2<f32>, radii: vec4<f32>) -> f32 {
  #|  let gap = half_size - abs(p);
  #|  let horizontal = gap.y <= gap.x;
  #|  let vertical_pair = select(radii.xw, radii.yz, p.x >= 0.0);
  #|  let horizontal_pair = select(radii.xy, radii.wz, p.y >= 0.0);
  #|  let pair = select(vertical_pair, horizontal_pair, horizontal);
  #|  let half_edge = select(half_size.y, half_size.x, horizontal);
  #|  let coord = select(p.y, p.x, horizontal);
  #|  let v = min(gap.x, gap.y);
  #|  let sum = abs(pair.x) + abs(pair.y);
  #|  if (sum == 0.0) { return -v; }
  #|  let split = 2.0 * half_edge * abs(pair.x) / sum;
  #|  let first = coord + half_edge <= split;
  #|  let u = select(half_edge - coord, half_edge + coord, first);
  #|  let radius = select(pair.y, pair.x, first);
  #|  if (radius >= 0.0) {
  #|    if (u >= radius) { return -v; }
  #|    return length(vec2<f32>(radius - u, radius - v)) - radius;
  #|  }
  #|  let a = select(2.0 * half_edge - split, split, first);
  #|  let fit = octant_fit(a, -radius);
  #|  if (u >= fit.y) {
  #|    let inset = super_inset(u, a, fit.x);
  #|    let slope = pow(max(0.0, a - u) / (a - inset), fit.x - 1.0);
  #|    return (inset - v) * inverseSqrt(1.0 + slope * slope);
  #|  }
  #|  let arc = octant_arc(a, -radius, fit);
  #|  return length(vec2<f32>(u, v) - arc.xy) - arc.z;
  #|}
  #|
  #|// 圆角矩形的有符号距离（内部为负）；bounds 为 (x, y, width, height)。
  #|fn rounded_rect_sdf(point: vec2<f32>, bounds: vec4<f32>, radii: vec4<f32>) -> f32 {
  #|  let half_size = bounds.zw * 0.5;
  #|  let center_to_point = point - (bounds.xy + half_size);
  #|  if (any(radii < vec4<f32>(0.0))) {
  #|    return continuous_distance(center_to_point, half_size, radii);
  #|  }
  #|  let corner_radius = pick_corner_radius(center_to_point, radii);
  #|  let rounded_edge_to_point = abs(center_to_point) - half_size + corner_radius;
  #|  return length(max(vec2<f32>(0.0), rounded_edge_to_point))
  #|    + min(0.0, max(rounded_edge_to_point.x, rounded_edge_to_point.y))
  #|    - corner_radius;
  #|}
  #|
  #|// 像素落在内容遮罩里的比例：遮罩是圆角矩形，边缘按半像素抗锯齿。`aa` 是每个
  #|// 坐标单位对应的屏幕像素数，局部坐标被缩放时抗锯齿带仍是一个屏幕像素宽。
  #|// 遮罩边界对齐整像素、没有圆角时与按像素中心裁剪的结果相同。
  #|fn mask_coverage(point: vec2<f32>, mask: vec4<f32>, radii: vec4<f32>, aa: f32) -> f32 {
  #|  return saturate(0.5 - rounded_rect_sdf(point, mask, radii) * aa);
  #|}
  #|
  #|// 每个局部像素对应多少屏幕像素。求导要在任何分支之前调用（统一控制流）。
  #|fn pixels_per_local(local: vec2<f32>) -> f32 {
  #|  let size = 0.5 * (length(dpdx(local)) + length(dpdy(local)));
  #|  return 1.0 / max(size, 1.0e-6);
  #|}
  #|
  #|// 局部坐标下的内容遮罩乘上窗口坐标下的裁剪。
  #|fn coverage(local: vec2<f32>, mask: vec4<f32>, mask_radii: vec4<f32>, aa: f32,
  #|            screen: vec2<f32>, clip: vec4<f32>, clip_radii: vec4<f32>) -> f32 {
  #|  return mask_coverage(local, mask, mask_radii, aa) * mask_coverage(screen, clip, clip_radii, 1.0);
  #|}
  #|
  #|// 有变换时图元的光栅化范围向外扩一个屏幕像素（换成局部单位）：变换后边缘的
  #|// 抗锯齿带要落在光栅化范围里。没有变换时不扩。
  #|fn edge_margin(transform: vec4<f32>, translation: vec4<f32>) -> f32 {
  #|  if (is_identity(transform, translation)) {
  #|    return 0.0;
  #|  }
  #|  let scale = sqrt(abs(transform.x * transform.w - transform.y * transform.z));
  #|  return 1.0 / max(scale, 1.0e-3);
  #|}
  #|
  #|// 非预乘颜色的 over 混合。
  #|fn over(below: vec4<f32>, above: vec4<f32>) -> vec4<f32> {
  #|  let alpha = above.a + below.a * (1.0 - above.a);
  #|  if (alpha <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let color = (above.rgb * above.a + below.rgb * below.a * (1.0 - above.a)) / alpha;
  #|  return vec4<f32>(color, alpha);
  #|}
  #|
  #|// ---- 渐变的颜色空间 ----
  #|// 颜色都是 sRGB 编码值。渐变在 sRGB 空间插值时直接对编码值插值；在 Oklab 空间
  #|// 插值时先解码成线性 sRGB 再转 Oklab，插值后转回线性 sRGB、重新编码。输出
  #|// 仍然是 sRGB 编码值，和纯色一致。Oklab 的矩阵取自 Björn Ottosson 的原文
  #|// （https://bottosson.github.io/posts/oklab/），与 GPUI 一致。
  #|
  #|fn srgb_to_linear(c: vec3<f32>) -> vec3<f32> {
  #|  let low = c / 12.92;
  #|  let high = pow((c + vec3<f32>(0.055)) / 1.055, vec3<f32>(2.4));
  #|  return select(high, low, c <= vec3<f32>(0.04045));
  #|}
  #|
  #|// 超出 0 到 1 的分量（Oklab 插值可能越出色域）先夹回去，pow 的底数不能为负。
  #|fn linear_to_srgb(c: vec3<f32>) -> vec3<f32> {
  #|  let v = saturate(c);
  #|  let low = v * 12.92;
  #|  let high = 1.055 * pow(v, vec3<f32>(1.0 / 2.4)) - vec3<f32>(0.055);
  #|  return select(high, low, v <= vec3<f32>(0.0031308));
  #|}
  #|
  #|// 线性 sRGB 转 Oklab，alpha 原样带着。
  #|fn linear_srgb_to_oklab(color: vec4<f32>) -> vec4<f32> {
  #|  let l = 0.4122214708 * color.r + 0.5363325363 * color.g + 0.0514459929 * color.b;
  #|  let m = 0.2119034982 * color.r + 0.6806995451 * color.g + 0.1073969566 * color.b;
  #|  let s = 0.0883024619 * color.r + 0.2817188376 * color.g + 0.6299787005 * color.b;
  #|  let l_ = pow(l, 1.0 / 3.0);
  #|  let m_ = pow(m, 1.0 / 3.0);
  #|  let s_ = pow(s, 1.0 / 3.0);
  #|  return vec4<f32>(
  #|    0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
  #|    1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
  #|    0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
  #|    color.a
  #|  );
  #|}
  #|
  #|// Oklab 转线性 sRGB，alpha 原样带着。
  #|fn oklab_to_linear_srgb(color: vec4<f32>) -> vec4<f32> {
  #|  let l_ = color.r + 0.3963377774 * color.g + 0.2158037573 * color.b;
  #|  let m_ = color.r - 0.1055613458 * color.g - 0.0638541728 * color.b;
  #|  let s_ = color.r - 0.0894841775 * color.g - 1.2914855480 * color.b;
  #|  let l = l_ * l_ * l_;
  #|  let m = m_ * m_ * m_;
  #|  let s = s_ * s_ * s_;
  #|  return vec4<f32>(
  #|    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
  #|    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
  #|    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  #|    color.a
  #|  );
  #|}
  #|
  #|// 渐变的端点色换到插值空间。每个实例只在顶点着色器里换一次，片元着色器直接插值。
  #|fn to_gradient_space(color: vec4<f32>, kind: u32) -> vec4<f32> {
  #|  if (kind == 2u) {
  #|    return linear_srgb_to_oklab(vec4<f32>(srgb_to_linear(color.rgb), color.a));
  #|  }
  #|  return color;
  #|}
  #|
  #|// 4x4 Bayer 有序抖动的阈值，取值在 (-1, 1) 内。渐变是 8 位输出，缓变处会出
  #|// 色带；按像素位置加不到 1 个量化级的抖动把色带打散。纯函数，没有随机数，
  #|// 同一像素每帧结果一致。
  #|fn dither_offset(position: vec2<f32>) -> f32 {
  #|  let cell = vec2<u32>(position) & vec2<u32>(3u);
  #|  let z = cell.x ^ cell.y;
  #|  let threshold = ((z & 1u) << 3u)
  #|    | ((cell.y & 1u) << 2u)
  #|    | (z & 2u)
  #|    | ((cell.y & 2u) >> 1u);
  #|  return (f32(threshold) + 0.5) * (1.0 / 8.0) - 1.0;
  #|}
  #|
  #|// 线性渐变在 `point`（局部坐标）处的颜色，与 GPUI 的 `gradient_color` 相同。
  #|// `color0`、`color1` 是已经换到插值空间的端点色；`params` 是实例的 `gradient`；
  #|// `bounds` 是图元的包围矩形；`position` 是帧缓冲里的像素坐标（只用来抖动）。
  #|fn gradient_color(kind: u32, color0: vec4<f32>, color1: vec4<f32>, params: vec4<f32>,
  #|                  bounds: vec4<f32>, point: vec2<f32>, position: vec2<f32>) -> vec4<f32> {
  #|  // 减 90 度，让 0 度指向上方、90 度指向右方，与 CSS 的渐变角一致
  #|  let radians = (params.x % 360.0 - 90.0) * PI / 180.0;
  #|  var direction = vec2<f32>(cos(radians), sin(radians));
  #|  let size = bounds.zw;
  #|  // 方向向量里较短的那一维按宽高比缩小
  #|  if (size.x > size.y) {
  #|    direction.y *= size.y / size.x;
  #|  } else {
  #|    direction.x *= size.x / size.y;
  #|  }
  #|  let extent = select(size.y, size.x, abs(direction.x) > abs(direction.y));
  #|  let direction_length = length(direction);
  #|  let span = params.z - params.y;
  #|  // 框的半个边长（在 extent 里归一化后恰为 0.5）减去起点色标
  #|  let offset = 0.5 - params.y;
  #|  // t = dot(point - center, gradient.xy) + gradient.z
  #|  var gradient = vec3<f32>(0.0);
  #|  if (direction_length != 0.0 && extent != 0.0) {
  #|    if (span == 0.0) {
  #|      // 两个色标重合：用一个很大的斜率得到硬边
  #|      let step = 1.0e30;
  #|      gradient = vec3<f32>(direction / (direction_length * extent) * step, offset * step);
  #|    } else {
  #|      gradient = vec3<f32>(direction / (direction_length * extent * span), offset / span);
  #|    }
  #|  }
  #|  let center = bounds.xy + size * 0.5;
  #|  let t = saturate(dot(point - center, gradient.xy) + gradient.z);
  #|  var color = mix(color0, color1, t);
  #|  if (kind == 2u) {
  #|    let linear_rgb = oklab_to_linear_srgb(color);
  #|    color = vec4<f32>(linear_to_srgb(linear_rgb.rgb), linear_rgb.a);
  #|  }
  #|  let dither = dither_offset(position);
  #|  return vec4<f32>(color.rgb + vec3<f32>(dither / 255.0), saturate(color.a + dither * 1.5 / 255.0));
  #|}
  #|
  #|// ---- 多色标、径向和扫描渐变 ----
  #|
  #|// `point`（局部坐标）在渐变线上的位置。`geometry`、`params` 是图元槽的第 6、7 个 vec4。
  #|fn gradient_position(point: vec2<f32>, geometry: vec4<f32>, params: vec4<f32>) -> f32 {
  #|  let p = point - geometry.xy;
  #|  if (params.x == 1.0) {
  #|    return dot(p, geometry.zw) + 0.5;
  #|  }
  #|  if (params.x == 2.0) {
  #|    return length(p * geometry.zw);
  #|  }
  #|  // 0 度朝上、顺时针。正中心没有方向，atan2(0, 0) 各平台的结果不一样
  #|  if (all(p == vec2<f32>(0.0))) {
  #|    return 0.0;
  #|  }
  #|  // 不写 -p.y：和中心同高时它是负零，Metal 和有的 GLES 驱动会把方向算反，画出一条横线
  #|  return fract(atan2(p.x, geometry.y - point.y) / (2.0 * PI) - params.w);
  #|}
  #|
  #|// 插值后的颜色换回 sRGB 编码值，乘上不透明度，抖动和两个色标的渐变相同。
  #|fn gradient_output(color: vec4<f32>, params: vec4<f32>, position: vec2<f32>) -> vec4<f32> {
  #|  var rgb = color.rgb;
  #|  if (params.y == 2.0) {
  #|    rgb = linear_to_srgb(oklab_to_linear_srgb(color).rgb);
  #|  }
  #|  let dither = dither_offset(position);
  #|  return vec4<f32>(rgb + vec3<f32>(dither / 255.0), saturate(color.a * params.z + dither * 1.5 / 255.0));
  #|}
  #|
  #|// 各类图元的缓冲不能当参数传，查色标的循环各写一份。取第一个位置大于 t 的色标，和它前
  #|// 一个插值，都不大于 t 时是最后一个的颜色；位置相同的两个色标之间没有像素，就是硬边。
  #|fn gradient_quad_color(id: u32, point: vec2<f32>, position: vec2<f32>) -> vec4<f32> {
  #|  let params = b_gradient_quads[id].v[7];
  #|  let t = gradient_position(point, b_gradient_quads[id].v[6], params);
  #|  let info = b_gradient_quads[id].v[8];
  #|  let base = u32(i32(id) + i32(info.x));
  #|  let count = u32(info.y);
  #|  for (var i = 1u; i < count; i += 1u) {
  #|    let stop = b_gradient_quads[base + i / 8u].v[(i % 8u) * 2u + 1u];
  #|    if (t < stop.x) {
  #|      let j = i - 1u;
  #|      let start = b_gradient_quads[base + j / 8u].v[(j % 8u) * 2u + 1u].x;
  #|      return gradient_output(mix(b_gradient_quads[base + j / 8u].v[(j % 8u) * 2u],
  #|                                 b_gradient_quads[base + i / 8u].v[(i % 8u) * 2u],
  #|                                 saturate((t - start) * stop.y)), params, position);
  #|    }
  #|  }
  #|  let last = count - 1u;
  #|  return gradient_output(b_gradient_quads[base + last / 8u].v[(last % 8u) * 2u], params, position);
  #|}
  #|
  #|fn gradient_sprite_color(id: u32, point: vec2<f32>, position: vec2<f32>) -> vec4<f32> {
  #|  let params = b_gradient_sprites[id].v[7];
  #|  let t = gradient_position(point, b_gradient_sprites[id].v[6], params);
  #|  let info = b_gradient_sprites[id].v[8];
  #|  let base = u32(i32(id) + i32(info.x));
  #|  let count = u32(info.y);
  #|  for (var i = 1u; i < count; i += 1u) {
  #|    let stop = b_gradient_sprites[base + i / 8u].v[(i % 8u) * 2u + 1u];
  #|    if (t < stop.x) {
  #|      let j = i - 1u;
  #|      let start = b_gradient_sprites[base + j / 8u].v[(j % 8u) * 2u + 1u].x;
  #|      return gradient_output(mix(b_gradient_sprites[base + j / 8u].v[(j % 8u) * 2u],
  #|                                 b_gradient_sprites[base + i / 8u].v[(i % 8u) * 2u],
  #|                                 saturate((t - start) * stop.y)), params, position);
  #|    }
  #|  }
  #|  let last = count - 1u;
  #|  return gradient_output(b_gradient_sprites[base + last / 8u].v[(last % 8u) * 2u], params, position);
  #|}
  #|
  #|// ---- Quad ----
  #|
  #|struct QuadVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) quad_id: u32,
  #|  // 当前像素的局部坐标
  #|  @location(1) local: vec2<f32>,
  #|  // 纯色，或渐变换到插值空间后的起点色、终点色
  #|  @location(2) @interpolate(flat) fill_from: vec4<f32>,
  #|  @location(3) @interpolate(flat) fill_to: vec4<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_quad(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> QuadVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let quad = b_quads[instance_id];
  #|  // 圆角和边框的覆盖率在几何边界外还有半像素。普通直角填充保留像素中心规则。
  #|  let has_edge = any(quad.corner_radii != vec4<f32>(0.0)) || any(quad.border_widths > vec4<f32>(0.0));
  #|  let margin = max(edge_margin(quad.transform, quad.translation), select(0.0, 0.5, has_edge));
  #|  let bounds = vec4<f32>(quad.bounds.xy - vec2<f32>(margin), quad.bounds.zw + vec2<f32>(2.0 * margin));
  #|  let local = bounds.xy + unit * bounds.zw;
  #|  let kind = u32(quad.gradient.w);
  #|  var out: QuadVarying;
  #|  out.position = to_ndc(transform_point(local, quad.transform, quad.translation));
  #|  out.quad_id = instance_id;
  #|  out.local = local;
  #|  out.fill_from = to_gradient_space(quad.background, kind);
  #|  out.fill_to = to_gradient_space(quad.gradient_to, kind);
  #|  return out;
  #|}
  #|
  #|// 填充色 `background` 叠上边框、按圆角和遮罩覆盖率裁剪后的颜色。
  #|fn quad_surface(background: vec4<f32>, point: vec2<f32>, aa: f32, mask: f32, identity: bool,
  #|                bounds: vec4<f32>, radii: vec4<f32>, widths: vec4<f32>,
  #|                border_color: vec4<f32>) -> vec4<f32> {
  #|  // 无变换、无圆角无边框时直接输出背景色。
  #|  if (identity && all(radii == vec4<f32>(0.0)) && all(widths == vec4<f32>(0.0))) {
  #|    return background * vec4<f32>(1.0, 1.0, 1.0, mask);
  #|  }
  #|
  #|  let distance = rounded_rect_sdf(point, bounds, radii);
  #|
  #|  var color = background;
  #|  if (any(widths > vec4<f32>(0.0))) { // (top, right, bottom, left)
  #|    // 边框 = 外圆角矩形减去按四边宽度内缩后的内圆角矩形。
  #|    // 内角半径 = 外角半径减去相邻两边中较宽的那条，最小为 0。
  #|    let inner_size = bounds.zw - vec2<f32>(widths.w + widths.y, widths.x + widths.z);
  #|    var border_coverage = 1.0;
  #|    if (inner_size.x > 0.0 && inner_size.y > 0.0) {
  #|      // 宽度为 0 的边，内沿外推一个屏幕像素：内外沿重合时两条抗锯齿带相交，会多画出一条线。
  #|      let inset = select(widths, vec4<f32>(-1.0 / aa), widths == vec4<f32>(0.0));
  #|      let inner_bounds = vec4<f32>(bounds.xy + inset.wx, bounds.zw - inset.wx - inset.yz);
  #|      let inner_radii = sign(radii) * max(vec4<f32>(0.0), abs(radii) - vec4<f32>(
  #|        max(widths.x, widths.w),
  #|        max(widths.x, widths.y),
  #|        max(widths.z, widths.y),
  #|        max(widths.z, widths.w),
  #|      ));
  #|      let inner_distance = rounded_rect_sdf(point, inner_bounds, inner_radii);
  #|      border_coverage = saturate(0.5 + inner_distance * aa);
  #|    }
  #|    // 覆盖率只作用于边框的 alpha：颜色没有预乘，和透明底直接插值会混进黑色。
  #|    color = over(background, vec4<f32>(border_color.rgb, border_color.a * border_coverage));
  #|  }
  #|  return color * vec4<f32>(1.0, 1.0, 1.0, saturate(0.5 - distance * aa) * mask);
  #|}
  #|
  #|@fragment
  #|fn fs_quad(input: QuadVarying) -> @location(0) vec4<f32> {
  #|  let quad = b_quads[input.quad_id];
  #|  let point = input.local;
  #|  let aa = pixels_per_local(point);
  #|  let mask = coverage(point, quad.content_mask, quad.mask_radii, aa,
  #|                      input.position.xy, quad.clip, quad.clip_radii);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  // 背景：纯色直接取，渐变按像素位置算。
  #|  let kind = u32(quad.gradient.w);
  #|  var background = input.fill_from;
  #|  if (kind != 0u) {
  #|    background = gradient_color(kind, input.fill_from, input.fill_to, quad.gradient,
  #|                               quad.bounds, point, input.position.xy);
  #|  }
  #|  return quad_surface(background, point, aa, mask, is_identity(quad.transform, quad.translation),
  #|                      quad.bounds, quad.corner_radii, quad.border_widths, quad.border_color);
  #|}
  #|
  #|// ---- Gradient quad ----
  #|
  #|struct GradientQuadVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) id: u32,
  #|  @location(1) local: vec2<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_gradient_quad(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> GradientQuadVarying {
  #|  var out: GradientQuadVarying;
  #|  out.id = instance_id;
  #|  // 色标槽和空槽折叠成一个点，不产生片元
  #|  out.position = vec4<f32>(0.0, 0.0, 0.0, 1.0);
  #|  out.local = vec2<f32>(0.0);
  #|  if (b_gradient_quads[instance_id].v[15].w == 1.0) {
  #|    let rect = b_gradient_quads[instance_id].v[0];
  #|    let transform = b_gradient_quads[instance_id].v[9];
  #|    let translation = b_gradient_quads[instance_id].v[10];
  #|    let has_edge = any(b_gradient_quads[instance_id].v[4] != vec4<f32>(0.0))
  #|      || any(b_gradient_quads[instance_id].v[5] > vec4<f32>(0.0));
  #|    let margin = max(edge_margin(transform, translation), select(0.0, 0.5, has_edge));
  #|    out.local = rect.xy - vec2<f32>(margin) + unit_vertex(vertex_id) * (rect.zw + vec2<f32>(2.0 * margin));
  #|    out.position = to_ndc(transform_point(out.local, transform, translation));
  #|  }
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_gradient_quad(input: GradientQuadVarying) -> @location(0) vec4<f32> {
  #|  let id = input.id;
  #|  let point = input.local;
  #|  let aa = pixels_per_local(point);
  #|  let mask = coverage(point, b_gradient_quads[id].v[1], b_gradient_quads[id].v[2], aa,
  #|                      input.position.xy, b_gradient_quads[id].v[11], b_gradient_quads[id].v[12]);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  return quad_surface(gradient_quad_color(id, point, input.position.xy), point, aa, mask,
  #|                      is_identity(b_gradient_quads[id].v[9], b_gradient_quads[id].v[10]),
  #|                      b_gradient_quads[id].v[0], b_gradient_quads[id].v[4],
  #|                      b_gradient_quads[id].v[5], b_gradient_quads[id].v[3]);
  #|}
  #|
  #|// ---- Shadow ----
  #|
  #|struct ShadowVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) shadow_id: u32,
  #|  @location(1) local: vec2<f32>,
  #|}
  #|
  #|// 阴影在直边处用高斯累积分布精确积分，圆角处再细分。
  #|// 误差函数的多项式近似。
  #|fn erf(v: vec2<f32>) -> vec2<f32> {
  #|  let s = sign(v);
  #|  let a = abs(v);
  #|  let r1 = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
  #|  let r2 = r1 * r1;
  #|  return s - s / (r2 * r2);
  #|}
  #|
  #|// 圆角矩形在第 y 行沿 x 方向的高斯模糊积分。
  #|fn inset_at_y(y: f32, half_height: f32, radius: f32) -> f32 {
  #|  let delta = max(abs(y) - (half_height - radius), 0.0);
  #|  return radius - sqrt(max(0.0, radius * radius - delta * delta));
  #|}
  #|
  #|// 阴影沿 x 积分需要边界的横坐标。接近顶边时反解水平段，否则使用垂直段。
  #|fn continuous_inset(y: f32, half_size: vec2<f32>, side: vec2<f32>, across: vec2<f32>) -> f32 {
  #|  let sum = side.x + side.y;
  #|  if (sum == 0.0) { return 0.0; }
  #|  let top = y + half_size.y <= 2.0 * half_size.y * side.x / sum;
  #|  let r = select(side.y, side.x, top);
  #|  if (r == 0.0) { return 0.0; }
  #|  let d = select(half_size.y - y, half_size.y + y, top);
  #|  let inverse = d < r * RSE_GAP;
  #|  var a = 2.0 * half_size.y * r / sum;
  #|  if (inverse) { a = 2.0 * half_size.x * r / (r + select(across.y, across.x, top)); }
  #|  let fit = octant_fit(a, r);
  #|  if (d >= fit.y) { return super_inset(d, a, fit.x); }
  #|  let arc = octant_arc(a, r, fit);
  #|  if (inverse && d <= arc.w) { return super_inset(d, a, fit.x); }
  #|  let center = select(arc.xy, arc.yx, inverse);
  #|  let delta = center.x - d;
  #|  return center.y - sqrt(max(0.0, arc.z * arc.z - delta * delta));
  #|}
  #|
  #|fn blur_along_x(x: f32, y: f32, k: f32, radii: vec4<f32>, half_size: vec2<f32>) -> f32 {
  #|  var left: f32;
  #|  var right: f32;
  #|  if (any(radii < vec4<f32>(0.0))) {
  #|    left = continuous_inset(y, half_size, -radii.xw, -radii.yz) - half_size.x;
  #|    right = half_size.x - continuous_inset(y, half_size, -radii.yz, -radii.xw);
  #|  } else {
  #|    let corners = select(radii.xy, radii.wz, y >= 0.0);
  #|    left = inset_at_y(y, half_size.y, corners.x) - half_size.x;
  #|    right = half_size.x - inset_at_y(y, half_size.y, corners.y);
  #|  }
  #|  let integral = erf((vec2<f32>(left, right) - vec2<f32>(x)) * k);
  #|  return 0.5 * (integral.y - integral.x);
  #|}
  #|
  #|@vertex
  #|fn vs_shadow(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> ShadowVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let shadow = b_shadows[instance_id];
  #|  // 模糊在 3 sigma 外可以忽略，绘制范围向外扩 3 sigma；有变换时再多扩 1 个像素
  #|  let margin = max(0.5, 3.0 * shadow.params.x) + edge_margin(shadow.transform, shadow.translation);
  #|  let bounds = vec4<f32>(shadow.bounds.xy - vec2<f32>(margin), shadow.bounds.zw + vec2<f32>(2.0 * margin));
  #|  let local = bounds.xy + unit * bounds.zw;
  #|  var out: ShadowVarying;
  #|  out.position = to_ndc(transform_point(local, shadow.transform, shadow.translation));
  #|  out.shadow_id = instance_id;
  #|  out.local = local;
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_shadow(input: ShadowVarying) -> @location(0) vec4<f32> {
  #|  let shadow = b_shadows[input.shadow_id];
  #|  let point = input.local;
  #|  let aa = pixels_per_local(point);
  #|  let mask = coverage(point, shadow.content_mask, shadow.mask_radii, aa,
  #|                      input.position.xy, shadow.clip, shadow.clip_radii);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let sigma = shadow.params.x;
  #|  let half_size = shadow.bounds.zw * 0.5;
  #|  let center = shadow.bounds.xy + half_size;
  #|  let center_to_point = point - center;
  #|
  #|  // 不模糊时退化为实心圆角矩形。
  #|  if (sigma <= 0.0) {
  #|    let distance = rounded_rect_sdf(point, shadow.bounds, shadow.corner_radii);
  #|    return shadow.color * vec4<f32>(1.0, 1.0, 1.0, saturate(0.5 - distance * aa) * mask);
  #|  }
  #|
  #|  let k = sqrt(0.5) / sigma;
  #|  let low = center_to_point.y - half_size.y;
  #|  let high = center_to_point.y + half_size.y;
  #|  let start = clamp(-3.0 * sigma, low, high);
  #|  let end = clamp(3.0 * sigma, low, high);
  #|  let r = shadow.corner_radii;
  #|  let straight = all(r >= vec4<f32>(0.0)) && center_to_point.y - end >= max(r.x, r.y) - half_size.y
  #|              && center_to_point.y - start <= half_size.y - max(r.z, r.w);
  #|  let n = select(8, 1, straight);
  #|  let step = (end - start) / f32(n);
  #|  var alpha = 0.0;
  #|  for (var i = 0; i < n; i += 1) {
  #|    let y = start + step * f32(i);
  #|    let weight = erf(vec2<f32>(y, y + step) * k);
  #|    let blur = blur_along_x(center_to_point.x, center_to_point.y - y - step * 0.5, k, r, half_size);
  #|    alpha += blur * 0.5 * (weight.y - weight.x);
  #|  }
  #|  return shadow.color * vec4<f32>(1.0, 1.0, 1.0, alpha * mask);
  #|}
  #|
  #|// ---- Monochrome sprite ----
  #|
  #|struct SpriteVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) sprite_id: u32,
  #|  // 当前像素在图集中的纹素坐标
  #|  @location(1) texel: vec2<f32>,
  #|  @location(2) local: vec2<f32>,
  #|}
  #|
  #|// 图集里坐标为 `p`（夹在纹理范围内）的纹素，颜色预乘 alpha。
  #|fn load_premultiplied(p: vec2<i32>, size: vec2<i32>) -> vec4<f32> {
  #|  let c = textureLoad(t_atlas, clamp(p, vec2<i32>(0), size - vec2<i32>(1)), 0);
  #|  return vec4<f32>(c.rgb * c.a, c.a);
  #|}
  #|
  #|// 精灵在图集里的取值：没有变换时按纹素 1:1 取；有变换时双线性插值。图集是
  #|// 非预乘颜色，先预乘再插值、最后还原，透明纹素的颜色不会把边缘染暗。单通道页
  #|// 读出的 alpha 恒为 1，结果的 r 就是插值后的覆盖率。
  #|fn sample_atlas(texel: vec2<f32>, identity: bool) -> vec4<f32> {
  #|  if (identity) {
  #|    return textureLoad(t_atlas, vec2<i32>(floor(texel)), 0);
  #|  }
  #|  let size = vec2<i32>(textureDimensions(t_atlas));
  #|  let p = texel - vec2<f32>(0.5);
  #|  let base = floor(p);
  #|  let f = p - base;
  #|  let i = vec2<i32>(base);
  #|  let top = mix(load_premultiplied(i, size), load_premultiplied(i + vec2<i32>(1, 0), size), f.x);
  #|  let bottom = mix(load_premultiplied(i + vec2<i32>(0, 1), size), load_premultiplied(i + vec2<i32>(1, 1), size), f.x);
  #|  let c = mix(top, bottom, f.y);
  #|  if (c.a <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  return vec4<f32>(c.rgb / c.a, c.a);
  #|}
  #|
  #|@vertex
  #|fn vs_sprite(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> SpriteVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let sprite = b_sprites[instance_id];
  #|  let local = sprite.bounds.xy + unit * sprite.bounds.zw;
  #|  var out: SpriteVarying;
  #|  out.position = to_ndc(transform_point(local, sprite.transform, sprite.translation));
  #|  out.sprite_id = instance_id;
  #|  out.texel = sprite.tile.xy + unit * sprite.tile.zw;
  #|  out.local = local;
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_sprite(input: SpriteVarying) -> @location(0) vec4<f32> {
  #|  let sprite = b_sprites[input.sprite_id];
  #|  let aa = pixels_per_local(input.local);
  #|  let mask = coverage(input.local, sprite.content_mask, sprite.mask_radii, aa,
  #|                      input.position.xy, sprite.clip, sprite.clip_radii);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let identity = is_identity(sprite.transform, sprite.translation);
  #|  let value = sample_atlas(input.texel, identity).r;
  #|  return vec4<f32>(sprite.color.rgb, sprite.color.a * value * mask);
  #|}
  #|
  #|// ---- Path sprite ----
  #|
  #|struct PathSpriteVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) sprite_id: u32,
  #|  @location(1) texel: vec2<f32>,
  #|  @location(2) local: vec2<f32>,
  #|  // 纯色，或渐变换到插值空间后的起点色、终点色
  #|  @location(3) @interpolate(flat) fill_from: vec4<f32>,
  #|  @location(4) @interpolate(flat) fill_to: vec4<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_path_sprite(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> PathSpriteVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let sprite = b_path_sprites[instance_id];
  #|  let local = sprite.bounds.xy + unit * sprite.bounds.zw;
  #|  let kind = u32(sprite.gradient.w);
  #|  var out: PathSpriteVarying;
  #|  out.position = to_ndc(transform_point(local, sprite.transform, sprite.translation));
  #|  out.sprite_id = instance_id;
  #|  out.texel = sprite.tile.xy + unit * sprite.tile.zw;
  #|  out.local = local;
  #|  out.fill_from = to_gradient_space(sprite.background, kind);
  #|  out.fill_to = to_gradient_space(sprite.gradient_to, kind);
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_path_sprite(input: PathSpriteVarying) -> @location(0) vec4<f32> {
  #|  let sprite = b_path_sprites[input.sprite_id];
  #|  let aa = pixels_per_local(input.local);
  #|  let mask = coverage(input.local, sprite.content_mask, sprite.mask_radii, aa,
  #|                      input.position.xy, sprite.clip, sprite.clip_radii);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let identity = is_identity(sprite.transform, sprite.translation);
  #|  let value = sample_atlas(input.texel, identity).r;
  #|  // 背景：纯色直接取，渐变按像素位置、相对路径几何的包围盒计算（与 Quad 相同）
  #|  let kind = u32(sprite.gradient.w);
  #|  var fill = input.fill_from;
  #|  if (kind != 0u) {
  #|    fill = gradient_color(kind, input.fill_from, input.fill_to, sprite.gradient,
  #|                          sprite.gradient_bounds, input.local, input.position.xy);
  #|  }
  #|  return vec4<f32>(fill.rgb, fill.a * value * mask);
  #|}
  #|
  #|// ---- Gradient sprite ----
  #|
  #|@vertex
  #|fn vs_gradient_sprite(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> SpriteVarying {
  #|  var out: SpriteVarying;
  #|  out.sprite_id = instance_id;
  #|  out.position = vec4<f32>(0.0, 0.0, 0.0, 1.0);
  #|  out.texel = vec2<f32>(0.0);
  #|  out.local = vec2<f32>(0.0);
  #|  if (b_gradient_sprites[instance_id].v[15].w == 1.0) {
  #|    let unit = unit_vertex(vertex_id);
  #|    let rect = b_gradient_sprites[instance_id].v[0];
  #|    let tile = b_gradient_sprites[instance_id].v[3];
  #|    out.local = rect.xy + unit * rect.zw;
  #|    out.texel = tile.xy + unit * tile.zw;
  #|    out.position = to_ndc(transform_point(out.local, b_gradient_sprites[instance_id].v[9],
  #|                                          b_gradient_sprites[instance_id].v[10]));
  #|  }
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_gradient_sprite(input: SpriteVarying) -> @location(0) vec4<f32> {
  #|  let id = input.sprite_id;
  #|  let aa = pixels_per_local(input.local);
  #|  let mask = coverage(input.local, b_gradient_sprites[id].v[1], b_gradient_sprites[id].v[2], aa,
  #|                      input.position.xy, b_gradient_sprites[id].v[11], b_gradient_sprites[id].v[12]);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let identity = is_identity(b_gradient_sprites[id].v[9], b_gradient_sprites[id].v[10]);
  #|  let value = sample_atlas(input.texel, identity).r;
  #|  let fill = gradient_sprite_color(id, input.local, input.position.xy);
  #|  return vec4<f32>(fill.rgb, fill.a * value * mask);
  #|}
  #|
  #|// ---- Path ----
  #|
  #|struct PathVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) id: u32,
  #|  @location(1) @interpolate(flat) head: u32,
  #|  // 一个屏幕像素在路径坐标里的宽和高
  #|  @location(2) @interpolate(flat) pixel: vec2<f32>,
  #|  // 相对路径原点的坐标
  #|  @location(3) point: vec2<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_path(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> PathVarying {
  #|  var out: PathVarying;
  #|  out.id = instance_id;
  #|  out.head = 0u;
  #|  out.pixel = vec2<f32>(1.0);
  #|  out.point = vec2<f32>(0.0);
  #|  out.position = vec4<f32>(0.0, 0.0, 0.0, 1.0);
  #|  let info = b_paths[instance_id].v[7];
  #|  if (info.w == 1.0) {
  #|    let head = u32(i32(instance_id) + i32(info.x));
  #|    let place = b_paths[head].v[0];
  #|    let m = b_paths[head].v[3];
  #|    let rect = b_paths[instance_id].v[0];
  #|    out.head = head;
  #|    out.point = rect.xy + unit_vertex(vertex_id) * rect.zw;
  #|    out.position = to_ndc(transform_point(place.xy + out.point, m, b_paths[head].v[4]));
  #|    let det = max(abs(m.x * m.w - m.y * m.z), 1.0e-6);
  #|    out.pixel = min(vec2<f32>(length(m.zw), length(m.xy)) / det, vec2<f32>(place.z));
  #|  }
  #|  return out;
  #|}
  #|
  #|// 边长为 1 的像素里，线段 ab 右边的面积；往下走为正，往上走为负。只算线段那一段高度。
  #|fn area_right_of(a: vec2<f32>, b: vec2<f32>) -> f32 {
  #|  let y = clamp(vec2<f32>(a.y, b.y), vec2<f32>(0.0), vec2<f32>(1.0));
  #|  let height = y.y - y.x;
  #|  if (height == 0.0) {
  #|    return 0.0;
  #|  }
  #|  let t = clamp((y - vec2<f32>(a.y)) / (b.y - a.y), vec2<f32>(0.0), vec2<f32>(1.0));
  #|  let x = vec2<f32>(a.x) + t * (b.x - a.x);
  #|  let low = min(x.x, x.y);
  #|  let high = max(x.x, x.y);
  #|  // 接近竖直时下面的除法不准，取中点
  #|  if (high - low < 1.0e-3) {
  #|    return height * saturate(1.0 - 0.5 * (low + high));
  #|  }
  #|  // saturate(1 - x) 从 low 到 high 的平均值
  #|  let e = min(vec2<f32>(low, high), vec2<f32>(1.0));
  #|  let c = max(e, vec2<f32>(0.0));
  #|  let f = e - 0.5 * c * c;
  #|  return height * (f.y - f.x) / (high - low);
  #|}
  #|
  #|fn path_color(head: u32, point: vec2<f32>, position: vec2<f32>) -> vec4<f32> {
  #|  let info = b_paths[head].v[4];
  #|  if (info.z == 0.0) {
  #|    return vec4<f32>(b_paths[head].v[7].xyz, info.w);
  #|  }
  #|  let params = b_paths[head + 1u].v[1];
  #|  let t = gradient_position(point, b_paths[head + 1u].v[0], params);
  #|  let base = head + 2u;
  #|  let count = u32(b_paths[head + 1u].v[2].y);
  #|  for (var i = 1u; i < count; i += 1u) {
  #|    let stop = b_paths[base + i / 4u].v[(i % 4u) * 2u + 1u];
  #|    if (t < stop.x) {
  #|      let j = i - 1u;
  #|      let start = b_paths[base + j / 4u].v[(j % 4u) * 2u + 1u].x;
  #|      return gradient_output(mix(b_paths[base + j / 4u].v[(j % 4u) * 2u],
  #|                                 b_paths[base + i / 4u].v[(i % 4u) * 2u],
  #|                                 saturate((t - start) * stop.y)), params, position);
  #|    }
  #|  }
  #|  let last = count - 1u;
  #|  return gradient_output(b_paths[base + last / 4u].v[(last % 4u) * 2u], params, position);
  #|}
  #|
  #|// 格子 `id` 的第 `i` 条
  #|fn path_item(id: u32, i: u32) -> vec4<f32> {
  #|  if (i < 6u) {
  #|    return b_paths[id].v[i + 1u];
  #|  }
  #|  return b_paths[id + 1u + (i - 6u) / 7u].v[(i - 6u) % 7u];
  #|}
  #|
  #|@fragment
  #|fn fs_path(input: PathVarying) -> @location(0) vec4<f32> {
  #|  let id = input.id;
  #|  let head = input.head;
  #|  let aa = pixels_per_local(input.point);
  #|  let place = b_paths[head].v[0];
  #|  let local = place.xy + input.point;
  #|  let mask = coverage(local, b_paths[head].v[1], b_paths[head].v[2], aa,
  #|                      input.position.xy, b_paths[head].v[5], b_paths[head].v[6]);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  // 换到以像素左上角为原点、像素边长为 1 的坐标
  #|  let scale = vec4<f32>(1.0 / input.pixel, 1.0 / input.pixel);
  #|  let corner = input.point - 0.5 * input.pixel;
  #|  let origin = vec4<f32>(corner, corner);
  #|  let info = b_paths[id].v[7];
  #|  let lines = u32(info.y) % 512u;
  #|  let count = lines + u32(info.y) / 512u;
  #|  var winding = info.z;
  #|  for (var i = 0u; i < lines; i += 1u) {
  #|    let line = (path_item(id, i) - origin) * scale;
  #|    winding += area_right_of(line.xy, line.zw);
  #|  }
  #|  for (var i = lines; i < count; i += 1u) {
  #|    let cut = path_item(id, i);
  #|    // 像素里在交点以下的部分
  #|    let below = saturate(vec2<f32>(1.0) - (cut.xz - vec2<f32>(corner.y)) * scale.y);
  #|    winding += dot(below, cut.yw);
  #|  }
  #|  var value = min(abs(winding), 1.0);
  #|  if (place.w == 1.0) {
  #|    value = abs(winding - 2.0 * floor(0.5 * winding + 0.5));
  #|  }
  #|  if (value <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let fill = path_color(head, local, input.position.xy);
  #|  return vec4<f32>(fill.rgb, fill.a * value * mask);
  #|}
  #|
  #|// ---- Polychrome sprite ----
  #|
  #|@vertex
  #|fn vs_poly_sprite(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> SpriteVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let sprite = b_poly_sprites[instance_id];
  #|  let local = sprite.bounds.xy + unit * sprite.bounds.zw;
  #|  var out: SpriteVarying;
  #|  out.position = to_ndc(transform_point(local, sprite.transform, sprite.translation));
  #|  out.sprite_id = instance_id;
  #|  out.texel = sprite.tile.xy + unit * sprite.tile.zw;
  #|  out.local = local;
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_poly_sprite(input: SpriteVarying) -> @location(0) vec4<f32> {
  #|  let sprite = b_poly_sprites[input.sprite_id];
  #|  let aa = pixels_per_local(input.local);
  #|  let mask = coverage(input.local, sprite.content_mask, sprite.mask_radii, aa,
  #|                      input.position.xy, sprite.clip, sprite.clip_radii);
  #|  if (mask <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  let color = sample_atlas(input.texel, is_identity(sprite.transform, sprite.translation));
  #|  return vec4<f32>(color.rgb, color.a * mask * sprite.params.x);
  #|}
  #|
  #|// ---- Image ----
  #|
  #|struct ImageVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) image_id: u32,
  #|  @location(1) uv: vec2<f32>,
  #|  @location(2) local: vec2<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_image(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> ImageVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let image = b_images[instance_id];
  #|  let local = image.bounds.xy + unit * image.bounds.zw;
  #|  var out: ImageVarying;
  #|  out.position = to_ndc(transform_point(local, image.transform, image.translation));
  #|  out.image_id = instance_id;
  #|  out.uv = unit;
  #|  out.local = local;
  #|  return out;
  #|}
  #|
  #|@fragment
  #|fn fs_image(input: ImageVarying) -> @location(0) vec4<f32> {
  #|  // 隐式求导选 mip 层，采样必须在任何分支之前（统一控制流）
  #|  let color = textureSample(t_atlas, s_image, input.uv);
  #|  let image = b_images[input.image_id];
  #|  let aa = pixels_per_local(input.local);
  #|  let mask = coverage(input.local, image.content_mask, image.mask_radii, aa,
  #|                      input.position.xy, image.clip, image.clip_radii);
  #|  if (mask <= 0.0 || color.a <= 0.0) {
  #|    return vec4<f32>(0.0);
  #|  }
  #|  // 纹理是预乘的，混合方式按非预乘设置：还原颜色再输出
  #|  return vec4<f32>(color.rgb / color.a, color.a * mask * image.params.x);
  #|}
  #|
  #|// ---- Backdrop ----
  #|const FLIP_BACKDROP: bool = false;
  #|
  #|struct BackdropVarying {
  #|  @builtin(position) position: vec4<f32>,
  #|  @location(0) @interpolate(flat) id: u32,
  #|  @location(1) texel: vec2<f32>,
  #|  @location(2) local: vec2<f32>,
  #|}
  #|
  #|@vertex
  #|fn vs_backdrop(@builtin(vertex_index) vertex_id: u32, @builtin(instance_index) instance_id: u32) -> BackdropVarying {
  #|  let unit = unit_vertex(vertex_id);
  #|  let b = b_backdrops[instance_id];
  #|  var out: BackdropVarying;
  #|  out.id = instance_id;
  #|  if (b.params.y < 0.0) {
  #|    out.position = vec4<f32>(unit * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0), 0.0, 1.0);
  #|    out.texel = b.region.xy + unit * b.region.zw;
  #|    out.local = unit;
  #|  } else {
  #|    let margin = max(0.5, edge_margin(b.transform, b.translation));
  #|    let local = b.bounds.xy + unit * b.bounds.zw + (unit * 2.0 - vec2<f32>(1.0)) * margin;
  #|    let screen = transform_point(local, b.transform, b.translation);
  #|    out.position = to_ndc(screen);
  #|    out.texel = (screen - b.region.xy) * b.region.zw;
  #|    out.local = local;
  #|  }
  #|  return out;
  #|}
  #|
  #|fn backdrop_sample(p: vec2<f32>, limit: vec2<f32>, inv: vec2<f32>) -> vec4<f32> {
  #|  var uv = clamp(p, vec2<f32>(0.5), limit - vec2<f32>(0.5)) * inv;
  #|  if (FLIP_BACKDROP) { uv.y = 1.0 - uv.y; }
  #|  return textureSampleLevel(t_atlas, s_image, uv, 0.0);
  #|}
  #|
  #|// 矩阵作用于非预乘 sRGB。逐个源像素截断，再预乘后参与降采样和高斯卷积。
  #|fn filtered_texel(pos: vec2<i32>, b: Backdrop) -> vec4<f32> {
  #|  let size = vec2<i32>(b.limits.xy);
  #|  var p = clamp(pos, vec2<i32>(0), size - vec2<i32>(1));
  #|  if (FLIP_BACKDROP) { p.y = size.y - 1 - p.y; }
  #|  let pixel = textureLoad(t_atlas, p, 0);
  #|  let c = vec4<f32>(pixel.rgb / max(pixel.a, 1.0e-7), pixel.a);
  #|  let result = saturate(vec4<f32>(dot(b.color_r, c), dot(b.color_g, c),
  #|                                  dot(b.color_b, c), dot(b.color_a, c)) + b.bias);
  #|  return vec4<f32>(result.rgb * result.a, result.a);
  #|}
  #|
  #|// 在圆角等距线上沿内法线取景。采样位移在边缘最大，平滑衰减到平坦的中心。
  #|fn liquid_glass(b: Backdrop, input: BackdropVarying, distance: f32, aa: f32, inv: vec2<f32>) -> vec4<f32> {
  #|  let p = input.local;
  #|  let depth = min(b.color_r.y, 0.5 * min(b.bounds.z, b.bounds.w));
  #|  let light = (p - b.bounds.xy) / b.bounds.zw - b.color_g.xy;
  #|  let spot = exp(-7.0 * dot(light, light));
  #|  var texel = input.texel;
  #|  var shine = 0.08 * spot;
  #|  if (depth > 0.0 && distance > -depth) {
  #|    // 使用与裁剪相同的 SDF，连续圆角和不等半径也能得到一致的法线。
  #|    let gradient = vec2<f32>(
  #|      rounded_rect_sdf(p + vec2<f32>(0.25, 0.0), b.bounds, b.corner_radii),
  #|      rounded_rect_sdf(p + vec2<f32>(0.0, 0.25), b.bounds, b.corner_radii)) - vec2<f32>(distance);
  #|    let normal = gradient / max(length(gradient), 1.0e-5);
  #|    let bevel = smoothstep(-depth, 0.0, distance);
  #|    let offset = normal * (b.color_r.x * bevel);
  #|    texel -= transform_point(offset, b.transform, vec4<f32>(0.0)) * b.region.zw;
  #|    let rim = exp(1.1 * min(distance, 0.0) * aa);
  #|    let facing = saturate(dot(normal, b.color_g.xy * 2.0 - vec2<f32>(1.0)));
  #|    shine += bevel * (0.10 + 0.55 * spot + 0.35 * facing) * (0.30 + 1.35 * rim);
  #|  }
  #|  let sample = backdrop_sample(texel, b.limits.xy, inv);
  #|  let base = vec4<f32>(sample.rgb / max(sample.a, 1.0e-7), sample.a);
  #|  return over(over(base, b.color_b), vec4<f32>(vec3<f32>(1.0), saturate(shine * b.color_r.z)));
  #|}
  #|
  #|@fragment
  #|fn fs_backdrop(input: BackdropVarying) -> @location(0) vec4<f32> {
  #|  let b = b_backdrops[input.id];
  #|  let aa = pixels_per_local(input.local);
  #|  if (b.params.z > 0.0) {
  #|    // 屏幕和整帧附件的原点相同，包括 GLES。直接读纹素，避免线性采样改变字形边缘。
  #|    let pixel = vec2<i32>(i32(input.position.x), i32(input.position.y));
  #|    let frame = textureLoad(t_atlas, pixel, 0);
  #|    return vec4<f32>(frame.rgb / max(frame.a, 1.0e-7), frame.a * b.params.z);
  #|  }
  #|  if (b.params.w > 0.0) {
  #|    let shrink = b.params.w > 1.0;
  #|    let p = vec2<i32>(floor(input.texel - vec2<f32>(select(0.0, 0.5, shrink))));
  #|    var c = filtered_texel(p, b);
  #|    if (shrink) {
  #|      c = 0.25 * (c + filtered_texel(p + vec2<i32>(1, 0), b)
  #|                    + filtered_texel(p + vec2<i32>(0, 1), b)
  #|                    + filtered_texel(p + vec2<i32>(1, 1), b));
  #|    }
  #|    return vec4<f32>(c.rgb / max(c.a, 1.0e-7), c.a);
  #|  }
  #|  var alpha = 1.0;
  #|  let inv = vec2<f32>(1.0) / vec2<f32>(textureDimensions(t_atlas, 0));
  #|  if (b.params.y >= 0.0) {
  #|    let mask = coverage(input.local, b.content_mask, b.mask_radii, aa, input.position.xy, b.clip, b.clip_radii);
  #|    let distance = rounded_rect_sdf(input.local, b.bounds, b.corner_radii);
  #|    alpha = b.params.y * mask * saturate(0.5 - distance * aa);
  #|    if (alpha <= 0.0) { return vec4<f32>(0.0); }
  #|    if (b.params.w < 0.0) {
  #|      let glass = liquid_glass(b, input, distance, aa, inv);
  #|      return vec4<f32>(glass.rgb, glass.a * alpha);
  #|    }
  #|  }
  #|  let limit = b.limits.xy;
  #|  var color = backdrop_sample(input.texel, limit, inv);
  #|  let sigma = b.params.x;
  #|  if (sigma > 0.0) {
  #|    // 合并相邻两个权重为一次双线性采样。降采样后半径最多 12 个纹素。
  #|    let k = -0.5 / (sigma * sigma);
  #|    var total = 1.0;
  #|    for (var i = 1.0; i <= ceil(3.0 * sigma); i += 2.0) {
  #|      let pair = vec2<f32>(i, i + 1.0);
  #|      let weight = exp(pair * pair * k);
  #|      let sum = weight.x + weight.y;
  #|      let delta = b.limits.zw * (i + weight.y / max(sum, 1.0e-20));
  #|      color += sum * (backdrop_sample(input.texel - delta, limit, inv)
  #|                    + backdrop_sample(input.texel + delta, limit, inv));
  #|      total += 2.0 * sum;
  #|    }
  #|    color /= total;
  #|  }
  #|  // 颜色附件已预乘，管线混合时会再乘源 alpha。
  #|  return vec4<f32>(color.rgb / max(color.a, 1.0e-7), color.a * alpha);
  #|}
