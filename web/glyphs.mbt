// 系统字形提供者：随页面发布的字体没有的字素簇（中日韩文字、emoji 等）由浏览器量宽、
// 光栅化（`runtime/glyphs.js`），结果由 `text` 缓存。

///|
/// 量 `cluster` 的前进宽度（em）。`lang` 决定系统字体里汉字用哪个地区的写法。
extern "wasm" fn js_text_measure(
  cluster : String,
  weight : Int32,
  italic : Int32,
  lang : String,
) -> Double = "moonbow" "text_measure"

///|
/// 按设备像素字号 `size` 画出 `cluster`：前 5 个码元是宽、高、左偏移加 0x8000、顶边到
/// 基线的距离加 0x8000、是否彩色，之后是 `@jsbridge.pack_bytes` 打包的像素。空串表示
/// 没有墨迹。
extern "wasm" fn js_text_raster(
  cluster : String,
  weight : Int32,
  italic : Int32,
  size : Double,
  lang : String,
) -> String = "moonbow" "text_raster"

///|
fn decode_glyph(data : String) -> @text.GlyphImage? {
  guard data.length() >= 5 else { return None }
  let width = data.code_unit_at(0).to_int()
  let height = data.code_unit_at(1).to_int()
  let color = data.code_unit_at(4).to_int() != 0
  let length = width * height * (if color { 4 } else { 1 })
  Some({
    left: data.code_unit_at(2).to_int() - 0x8000,
    top: data.code_unit_at(3).to_int() - 0x8000,
    width,
    height,
    color,
    pixels: @jsbridge.unpack_bytes(data, length, start=5),
  })
}

///|
fn install_glyph_provider(text : @text.TextSystem) -> Unit {
  text.set_glyph_provider(
    (cluster, weight, italic, lang) => {
      js_text_measure(cluster, weight, if italic { 1 } else { 0 }, lang)
    },
    (cluster, weight, italic, size, lang) => {
      decode_glyph(
        js_text_raster(
          cluster,
          weight,
          if italic {
            1
          } else {
            0
          },
          size.to_double(),
          lang,
        ),
      )
    },
  )
}
