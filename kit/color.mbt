// 颜色运算和解析，移植自 gpui-kit 的 `theme/color.rs` 和 GPUI 的 `Hsla`
// （Apache-2.0）。颜色一律用 `@scene.Rgba`（sRGB、非预乘），需要按色相、
// 饱和度、亮度运算时临时换成 HSL。

///|
/// 由 HSL 构造颜色：色相、饱和度、亮度和不透明度都是 0 到 1。
pub fn hsla(h : Float, s : Float, l : Float, a : Float) -> @scene.Rgba {
  let (r, g, b) = hsl_to_rgb(h.to_double(), s.to_double(), l.to_double())
  {
    r: Float::from_double(r),
    g: Float::from_double(g),
    b: Float::from_double(b),
    a,
  }
}

///|
/// 颜色的 HSL 分量（色相、饱和度、亮度都是 0 到 1）。
pub fn to_hsl(color : @scene.Rgba) -> (Float, Float, Float) {
  let (h, s, l) = rgb_to_hsl(
    color.r.to_double(),
    color.g.to_double(),
    color.b.to_double(),
  )
  (Float::from_double(h), Float::from_double(s), Float::from_double(l))
}

///|
fn rgb_to_hsl(r : Double, g : Double, b : Double) -> (Double, Double, Double) {
  let max = r.max(g).max(b)
  let min = r.min(g).min(b)
  let l = (max + min) / 2.0
  if max == min {
    return (0.0, 0.0, l)
  }
  let d = max - min
  let s = if l > 0.5 { d / (2.0 - max - min) } else { d / (max + min) }
  let h = if max == r {
    (g - b) / d + (if g < b { 6.0 } else { 0.0 })
  } else if max == g {
    (b - r) / d + 2.0
  } else {
    (r - g) / d + 4.0
  }
  (h / 6.0, s, l)
}

///|
fn hsl_to_rgb(h : Double, s : Double, l : Double) -> (Double, Double, Double) {
  if s == 0.0 {
    return (l, l, l)
  }
  let q = if l < 0.5 { l * (1.0 + s) } else { l + s - l * s }
  let p = 2.0 * l - q
  let channel = (t : Double) => {
    let t = if t < 0.0 { t + 1.0 } else if t > 1.0 { t - 1.0 } else { t }
    if t < 1.0 / 6.0 {
      p + (q - p) * 6.0 * t
    } else if t < 0.5 {
      q
    } else if t < 2.0 / 3.0 {
      p + (q - p) * (2.0 / 3.0 - t) * 6.0
    } else {
      p
    }
  }
  (channel(h + 1.0 / 3.0), channel(h), channel(h - 1.0 / 3.0))
}

///|
fn with_lightness(color : @scene.Rgba, f : (Double) -> Double) -> @scene.Rgba {
  let (h, s, l) = rgb_to_hsl(
    color.r.to_double(),
    color.g.to_double(),
    color.b.to_double(),
  )
  let (r, g, b) = hsl_to_rgb(h, s, f(l))
  {
    r: Float::from_double(r),
    g: Float::from_double(g),
    b: Float::from_double(b),
    a: color.a,
  }
}

///|
/// 亮度乘以 `1 - factor`（`factor` 钳到 0 到 1）。
pub fn darken(color : @scene.Rgba, factor : Float) -> @scene.Rgba {
  let f = factor.max(0.0).min(1.0).to_double()
  with_lightness(color, l => l * (1.0 - f))
}

///|
/// 亮度乘以 `1 + factor`（`factor` 钳到 0 到 1）。
pub fn lighten(color : @scene.Rgba, factor : Float) -> @scene.Rgba {
  let f = factor.max(0.0).min(1.0).to_double()
  with_lightness(color, l => (l * (1.0 + f)).min(1.0))
}

///|
/// 把 `above` 按它的不透明度叠在 `below` 上，结果的不透明度沿用 `below` 的
/// （与 GPUI 的 `Hsla::blend` 相同）。
pub fn blend(below : @scene.Rgba, above : @scene.Rgba) -> @scene.Rgba {
  let a = above.a
  if a >= 1.0 {
    return above
  }
  if a <= 0.0 {
    return below
  }
  {
    r: below.r * (1.0 - a) + above.r * a,
    g: below.g * (1.0 - a) + above.g * a,
    b: below.b * (1.0 - a) + above.b * a,
    a: below.a,
  }
}

///|
/// 用强调色、次要色写小字时的颜色：朝前景色混一点，让默认浅色、深色主题下对页面底色、
/// 弱化底色的对比度都不低于 4.5（原色在默认浅色主题里只有 3.8、4.35）。只给文字用，
/// 图标、边框、按钮仍用主题原色。
fn text_tint(color : @scene.Rgba) -> @scene.Rgba {
  mix_oklab(color, Theme::global().colors.foreground, 0.85)
}

///|
/// 在 Oklab 空间里按预乘不透明度混合，`factor` 是 `color` 的份额（与 CSS 的
/// `color-mix(in oklab, ...)` 相同）。
pub fn mix_oklab(
  color : @scene.Rgba,
  other : @scene.Rgba,
  factor : Float,
) -> @scene.Rgba {
  let f = factor.max(0.0).min(1.0).to_double()
  let inv = 1.0 - f
  let alpha1 = color.a.to_double()
  let alpha2 = other.a.to_double()
  let alpha = alpha1 * f + alpha2 * inv
  if alpha == 0.0 {
    return @scene.transparent
  }
  let (l1, a1, b1) = rgb_to_oklab(color)
  let (l2, a2, b2) = rgb_to_oklab(other)
  let l = (l1 * alpha1 * f + l2 * alpha2 * inv) / alpha
  let a = (a1 * alpha1 * f + a2 * alpha2 * inv) / alpha
  let b = (b1 * alpha1 * f + b2 * alpha2 * inv) / alpha
  let rgb = oklab_to_rgb(l, a, b)
  { ..rgb, a: Float::from_double(alpha), }
}

///|
fn to_linear(c : Double) -> Double {
  if c <= 0.04045 {
    c / 12.92
  } else {
    @math.pow((c + 0.055) / 1.055, 2.4)
  }
}

///|
fn from_linear(c : Double) -> Double {
  if c <= 0.0031308 {
    c * 12.92
  } else {
    1.055 * @math.pow(c, 1.0 / 2.4) - 0.055
  }
}

///|
fn rgb_to_oklab(color : @scene.Rgba) -> (Double, Double, Double) {
  let lr = to_linear(color.r.to_double())
  let lg = to_linear(color.g.to_double())
  let lb = to_linear(color.b.to_double())
  let l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb
  let m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb
  let s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb
  let l_ = @math.cbrt(l)
  let m_ = @math.cbrt(m)
  let s_ = @math.cbrt(s)
  (
    0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
    1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
    0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
  )
}

///|
fn oklab_to_rgb(l : Double, a : Double, b : Double) -> @scene.Rgba {
  let l_ = l + 0.3963377774 * a + 0.2158037573 * b
  let m_ = l - 0.1055613458 * a - 0.0638541728 * b
  let s_ = l - 0.0894841775 * a - 1.2914855480 * b
  let l = l_ * l_ * l_
  let m = m_ * m_ * m_
  let s = s_ * s_ * s_
  let lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
  let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
  let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
  let channel = (c : Double) => {
    Float::from_double(from_linear(c).max(0.0).min(1.0))
  }
  { r: channel(lr), g: channel(lg), b: channel(lb), a: 1.0, }
}

///|
/// 不透明度钳到不超过 `max`。
fn clamp_alpha(color : @scene.Rgba, max : Float) -> @scene.Rgba {
  { ..color, a: color.a.min(max), }
}

///|
/// 解析主题里的颜色写法：`#rgb`、`#rgba`、`#rrggbb`、`#rrggbbaa`，Tailwind
/// 色名（`neutral-200`，省略色阶时取 500），`white`、`black`、`transparent`，
/// 以及在色名后加 `/不透明度百分比`（`neutral-200/60`）。不认识时为 `None`。
pub fn parse_color(value : String) -> @scene.Rgba? {
  let value = value.trim().to_owned()
  if value.has_prefix("#") {
    return parse_hex(value)
  }
  if value == "transparent" {
    return Some(@scene.transparent)
  }
  // 色名-色阶/不透明度
  let name = StringBuilder()
  let scale = StringBuilder()
  let opacity = StringBuilder()
  let mut state = 0
  for c in value {
    match c {
      '-' if state == 0 => state = 1
      '/' if state <= 1 => state = 2
      _ =>
        match state {
          0 => name.write_char(c)
          1 => scale.write_char(c)
          _ => opacity.write_char(c)
        }
    }
  }
  let name = name.to_string()
  let scale = scale.to_string()
  let opacity = opacity.to_string()
  let base : @scene.Rgba = match name {
    "white" => @scene.rgb(0xFFFFFFU)
    "black" => @scene.rgb(0x000000U)
    _ => {
      guard palette_row(name) is Some(row) else { return None }
      let scale = if scale.is_empty() {
        500
      } else {
        @string.parse_int(scale) catch {
          _ => return None
        }
      }
      guard palette_scales.search(scale) is Some(index) else { return None }
      @scene.rgb(row[index])
    }
  }
  if state < 2 {
    return Some(base)
  }
  let percent = @string.parse_double(opacity) catch { _ => return None }
  if percent < 0.0 || percent > 100.0 {
    return None
  }
  Some(base.opacity(Float::from_double(percent / 100.0)))
}

///|
fn parse_hex(value : String) -> @scene.Rgba? {
  let digits = value.clamped_view(start=1, end=value.length())
  let nibbles : Array[UInt32] = []
  for c in digits {
    let v = match c {
      '0'..<='9' => c.to_int() - '0'.to_int()
      'a'..<='f' => c.to_int() - 'a'.to_int() + 10
      'A'..<='F' => c.to_int() - 'A'.to_int() + 10
      _ => return None
    }
    nibbles.push(v.reinterpret_as_uint())
  }
  let channel = (hi : UInt32, lo : UInt32) => {
    Float::from_uint(hi * 16U + lo) / 255.0
  }
  match nibbles.length() {
    3 | 4 => {
      let a = if nibbles.length() == 4 {
        channel(nibbles[3], nibbles[3])
      } else {
        1.0
      }
      Some({
        r: channel(nibbles[0], nibbles[0]),
        g: channel(nibbles[1], nibbles[1]),
        b: channel(nibbles[2], nibbles[2]),
        a,
      })
    }
    6 | 8 => {
      let a = if nibbles.length() == 8 {
        channel(nibbles[6], nibbles[7])
      } else {
        1.0
      }
      Some({
        r: channel(nibbles[0], nibbles[1]),
        g: channel(nibbles[2], nibbles[3]),
        b: channel(nibbles[4], nibbles[5]),
        a,
      })
    }
    _ => None
  }
}

// ---- 背景：纯色或渐变 ----
//
// 移植自 gpui-kit 的 `try_parse_background`、`try_parse_background_clamped`、
// `try_parse_theme_color` 和渐变解析。主题文件里的底色可以写成两个色标的 CSS
// 风格 `linear-gradient(...)`。

///|
/// 解析好的渐变：`linear-gradient(角度, 起点色 [位置], 终点色 [位置])`。
priv struct ParsedLinearGradient {
  angle : Float
  from : @scene.LinearColorStop
  to : @scene.LinearColorStop
}

///|
/// 主题里底色的写法：`parse_color` 认识的写法，或者两个色标的
/// `linear-gradient(...)`。
///
/// 渐变的第一项可以省略角度（默认 180 度，自上向下），也可以是 `135deg` 这样
/// 的角度（对 360 取模）或 `to right`、`to top left` 这样的方向（只认上、右、
/// 下、左和四个对角）。每个色标是颜色加可选的百分比，起点色标省略位置时为
/// 0，终点色标省略时为 100%；位置钳到 0 到 100%。不认识的写法为 `None`。
pub fn parse_background(value : String) -> @scene.Background? {
  if parse_color(value) is Some(color) {
    return Some(Solid(color))
  }
  guard parse_linear_gradient(value) is Some(gradient) else { return None }
  Some(@scene.linear_gradient(gradient.angle, gradient.from, gradient.to))
}

///|
/// 同 `parse_background`，但每个颜色的 alpha 各自钳到不超过 `max`：渐变的每个
/// 色标分别钳，所以过亮的终点色标（或透明的起点色标）不会把画出来的高亮顶过
/// `max`。和 `Background::opacity` 不同，后者给所有色标乘同一个系数。
pub fn parse_background_clamped(
  value : String,
  max : Float,
) -> @scene.Background? {
  if parse_color(value) is Some(color) {
    return Some(Solid(clamp_alpha(color, max)))
  }
  guard parse_linear_gradient(value) is Some(gradient) else { return None }
  let clamp = (stop : @scene.LinearColorStop) => {
    @scene.linear_color_stop(clamp_alpha(stop.color, max), stop.percentage)
  }
  Some(
    @scene.linear_gradient(
      gradient.angle,
      clamp(gradient.from),
      clamp(gradient.to),
    ),
  )
}

///|
/// 主题底色的代表色：纯色就是它自己，渐变取起点色标的颜色。
pub fn parse_theme_color(value : String) -> @scene.Rgba? {
  if parse_color(value) is Some(color) {
    return Some(color)
  }
  guard parse_linear_gradient(value) is Some(gradient) else { return None }
  Some(gradient.from.color)
}

///|
fn is_space(c : Char) -> Bool {
  c == ' ' ||
  c == '\t' ||
  c == '\n' ||
  c == '\r' ||
  c == '\u{0B}' ||
  c == '\u{0C}'
}

///|
/// 按空白切分，丢掉空段。
fn split_whitespace(value : String) -> Array[String] {
  let parts : Array[String] = []
  let word = StringBuilder()
  let mut in_word = false
  for c in value {
    if is_space(c) {
      if in_word {
        parts.push(word.to_string())
        word.reset()
        in_word = false
      }
    } else {
      word.write_char(c)
      in_word = true
    }
  }
  if in_word {
    parts.push(word.to_string())
  }
  parts
}

///|
/// 按最外层的逗号切分，括号里的逗号不算，每段去掉首尾空白。
fn split_top_level_commas(value : String) -> Array[String] {
  let parts : Array[String] = []
  let part = StringBuilder()
  let mut depth = 0
  for c in value {
    match c {
      '(' => {
        depth += 1
        part.write_char(c)
      }
      ')' => {
        depth = (depth - 1).max(0)
        part.write_char(c)
      }
      ',' if depth == 0 => {
        parts.push(part.to_string().trim().to_owned())
        part.reset()
      }
      _ => part.write_char(c)
    }
  }
  parts.push(part.to_string().trim().to_owned())
  parts
}

///|
fn parse_linear_gradient(value : String) -> ParsedLinearGradient? {
  let value = value.trim().to_owned()
  let prefix = "linear-gradient("
  guard value.to_lower().has_prefix(prefix) && value.has_suffix(")") else {
    return None
  }
  let inner = value
    .exact_view(start=prefix.length(), end=value.length() - 1)
    .to_owned()
  let parts = split_top_level_commas(inner)
  match parts.length() {
    2 => {
      guard parse_linear_color_stop(parts[0], 0.0) is Some(from) else {
        return None
      }
      guard parse_linear_color_stop(parts[1], 1.0) is Some(to) else {
        return None
      }
      Some({ angle: 180.0, from, to, })
    }
    3 => {
      guard parse_linear_gradient_angle(parts[0]) is Some(angle) else {
        return None
      }
      guard parse_linear_color_stop(parts[1], 0.0) is Some(from) else {
        return None
      }
      guard parse_linear_color_stop(parts[2], 1.0) is Some(to) else {
        return None
      }
      Some({ angle, from, to, })
    }
    _ => None
  }
}

///|
/// `135deg`（对 360 取模，负数折回正数）或 `to right` 这样的方向。
fn parse_linear_gradient_angle(angle : String) -> Float? {
  let angle = angle.trim().to_owned().to_lower()
  if angle.strip_suffix("deg") is Some(degrees) {
    guard parse_float(degrees.trim().to_owned()) is Some(degrees) else {
      return None
    }
    return Some(rem_euclid(degrees, 360.0))
  }
  if angle.strip_prefix("to ") is Some(direction) {
    return parse_linear_gradient_direction(direction.to_owned())
  }
  None
}

///|
fn rem_euclid(value : Float, modulus : Float) -> Float {
  let rem = value.to_double() % modulus.to_double()
  Float::from_double(if rem < 0.0 { rem + modulus.to_double() } else { rem })
}

///|
fn parse_linear_gradient_direction(direction : String) -> Float? {
  let mut top = false
  let mut right = false
  let mut bottom = false
  let mut left = false
  for part in split_whitespace(direction) {
    match part {
      "top" => top = true
      "right" => right = true
      "bottom" => bottom = true
      "left" => left = true
      _ => return None
    }
  }
  match (top, right, bottom, left) {
    (true, false, false, false) => Some(0.0)
    (false, true, false, false) => Some(90.0)
    (false, false, true, false) => Some(180.0)
    (false, false, false, true) => Some(270.0)
    (true, true, false, false) => Some(45.0)
    (false, true, true, false) => Some(135.0)
    (false, false, true, true) => Some(225.0)
    (true, false, false, true) => Some(315.0)
    _ => None
  }
}

///|
fn parse_float(value : String) -> Float? {
  let parsed = @string.parse_double(value) catch { _ => return None }
  if parsed.is_nan() || parsed.is_inf() {
    return None
  }
  Some(Float::from_double(parsed))
}

///|
/// 色标：颜色加可选的百分比（`red-500 25%`）。百分比写错（带 `%` 但不是数）
/// 或者没有颜色都不认。
fn parse_linear_color_stop(
  stop : String,
  default_percentage : Float,
) -> @scene.LinearColorStop? {
  let stop = stop.trim().to_owned()
  let parts = split_whitespace(stop)
  let mut percentage = default_percentage
  if parts.last() is Some(last) && last.strip_suffix("%") is Some(number) {
    guard parse_float(number.to_owned()) is Some(value) else { return None }
    percentage = value / 100.0
  }
  if stop.has_suffix("%") {
    let _ = parts.pop()
  }
  let color = parts.join(" ")
  if color.is_empty() {
    return None
  }
  guard parse_color(color) is Some(color) else { return None }
  Some(@scene.linear_color_stop(color, percentage.max(0.0).min(1.0)))
}
