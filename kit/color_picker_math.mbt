// 取色器用到的颜色换算：HSV（色相、饱和度、明度）和 RGB 互转、十六进制写法。不带界面，
// 可以直接测试。色相的单位是度（0 到 360，360 等同 0），其余分量 0 到 1。

///|
/// 色相、饱和度、明度加不透明度。`ColorPicker` 内部用它存当前颜色：只存 RGB 的话，
/// 饱和度或明度拖到 0 时色相丢了，再拖回来就回不到原来的色相。
#derive(Eq, Debug)
pub(all) struct Hsva {
  /// 色相，度，`[0, 360)`
  h : Float
  /// 饱和度，`[0, 1]`
  s : Float
  /// 明度，`[0, 1]`
  v : Float
  /// 不透明度，`[0, 1]`
  a : Float
}

///|
/// 新建，各分量钳在自己的范围里（色相按 360 取模）。
pub fn Hsva::new(h : Float, s : Float, v : Float, a : Float) -> Hsva {
  {
    h: color_wrap_hue(h),
    s: s.clamp(min=0.0, max=1.0),
    v: v.clamp(min=0.0, max=1.0),
    a: a.clamp(min=0.0, max=1.0),
  }
}

///|
/// 把色相取到 `[0, 360)`。
fn color_wrap_hue(h : Float) -> Float {
  if h.is_nan() {
    return 0.0
  }
  let r = h - (h / 360.0).floor() * 360.0
  if r >= 360.0 {
    0.0
  } else {
    r
  }
}

///|
/// 转成 RGB 颜色。
pub fn Hsva::to_rgba(self : Hsva) -> @scene.Rgba {
  let c = self.v * self.s
  let sector = self.h / 60.0
  let x = c * (1.0 - (sector - (sector / 2.0).floor() * 2.0 - 1.0).abs())
  let m = self.v - c
  let (r, g, b) : (Float, Float, Float) = if sector < 1.0 {
    (c, x, 0.0)
  } else if sector < 2.0 {
    (x, c, 0.0)
  } else if sector < 3.0 {
    (0.0, c, x)
  } else if sector < 4.0 {
    (0.0, x, c)
  } else if sector < 5.0 {
    (x, 0.0, c)
  } else {
    (c, 0.0, x)
  }
  { r: r + m, g: g + m, b: b + m, a: self.a, }
}

///|
/// 由 RGB 颜色换算。灰色（饱和度为 0）和黑色（明度为 0）没有色相，沿用 `hue`
/// （不给就是 0）。
pub fn Hsva::from_rgba(color : @scene.Rgba, hue~ : Float = 0.0) -> Hsva {
  let max = color.r.max(color.g).max(color.b)
  let min = color.r.min(color.g).min(color.b)
  let delta = max - min
  let v = max
  let s : Float = if max <= 0.0 { 0.0 } else { delta / max }
  let h = if delta <= 0.00001 {
    hue
  } else if max == color.r {
    60.0 * (color.g - color.b) / delta
  } else if max == color.g {
    60.0 * ((color.b - color.r) / delta + 2.0)
  } else {
    60.0 * ((color.r - color.g) / delta + 4.0)
  }
  Hsva::new(h, s, v, color.a)
}

///|
fn color_hex_digit(n : Int32) -> String {
  let digits = "0123456789abcdef"
  digits.get_char(n.to_int()).map(c => c.to_string()).unwrap_or("0")
}

///|
fn color_channel_byte(value : Float) -> Int32 {
  (value.clamp(min=0.0, max=1.0) * 255.0 + 0.5).to_int()
}

///|
fn color_hex_byte(value : Float) -> String {
  let byte = color_channel_byte(value)
  color_hex_digit(byte / 16) + color_hex_digit(byte % 16)
}

///|
/// 十六进制写法：`#rrggbb`，`alpha` 为真且颜色不完全不透明时是 `#rrggbbaa`。
/// 字母小写。
pub fn color_to_hex(color : @scene.Rgba, alpha~ : Bool = true) -> String {
  let base = "#" +
    color_hex_byte(color.r) +
    color_hex_byte(color.g) +
    color_hex_byte(color.b)
  if alpha && color_channel_byte(color.a) < 255 {
    base + color_hex_byte(color.a)
  } else {
    base
  }
}

///|
/// 从十六进制写法解析颜色：`#` 可省，`rgb`、`rgba`、`rrggbb`、`rrggbbaa` 都认，
/// 大小写不论。不是合法写法时是 `None`。
pub fn color_from_hex(text : String) -> @scene.Rgba? {
  let text = text.trim().to_owned()
  let digits = match text.strip_prefix("#") {
    Some(rest) => rest.to_owned()
    None => text
  }
  let n = digits.length()
  if n != 3 && n != 6 && n != 8 {
    return None
  }
  for c in digits {
    let ok = (c >= '0' && c <= '9') ||
      (c >= 'a' && c <= 'f') ||
      (c >= 'A' && c <= 'F')
    if !ok {
      return None
    }
  }
  parse_color("#" + digits)
}
