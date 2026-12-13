///|
/// 颜色，分量取值 0~1。
///
/// 约定：RGB 是 sRGB 编码值（和 CSS、设计稿里的十六进制色一致），alpha 为非预乘；
/// 渲染时在 sRGB 空间直接混合，与浏览器和 GPUI 的观感一致。
#derive(Eq, Debug)
pub(all) struct Rgba {
  r : Float
  g : Float
  b : Float
  a : Float
}

///|
/// 完全透明。
pub let transparent : Rgba = { r: 0.0, g: 0.0, b: 0.0, a: 0.0, }

///|
fn channel(hex : UInt32, shift : Int32) -> Float {
  Float::from_uint((hex >> shift) & 0xFFU) / 255.0
}

///|
/// 由 `0xRRGGBB` 构造不透明颜色。
pub fn rgb(hex : UInt32) -> Rgba {
  { r: channel(hex, 16), g: channel(hex, 8), b: channel(hex, 0), a: 1.0, }
}

///|
/// 由 `0xRRGGBBAA` 构造颜色。
pub fn rgba(hex : UInt32) -> Rgba {
  {
    r: channel(hex, 24),
    g: channel(hex, 16),
    b: channel(hex, 8),
    a: channel(hex, 0),
  }
}

///|
/// 把 alpha 乘以 `factor`。
pub fn Rgba::opacity(self : Rgba, factor : Float) -> Rgba {
  { ..self, a: self.a * factor, }
}

///|
/// 对非预乘 RGBA 施加的 4×5 矩阵。每行依次为 R、G、B、A 系数和偏移，
/// 偏移以 255 为单位，与 Flutter ColorFilter.matrix 的第五列相同。
#derive(Eq, Debug)
pub(all) struct ColorMatrix {
  r : (Float, Float, Float, Float, Float)
  g : (Float, Float, Float, Float, Float)
  b : (Float, Float, Float, Float, Float)
  a : (Float, Float, Float, Float, Float)
}
