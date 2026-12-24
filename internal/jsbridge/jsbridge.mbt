// wasm-gc 的 `Bytes`、`FixedArray` 是 JS 看不见内部的 GC 数组，逐个元素跨边界调用
// 太慢。大块数据（顶点实例、图片像素、字体文件）打成 JS 字符串传递：每个 UTF-16
// 码元装 16 位，JS 一侧用 `charCodeAt` 在紧凑的循环里读写，一次导入调用传完。
// 码元可以是任意值（包括单独的代理项），字符串在 wasm 与 JS 之间原样传递。
//
// 这里只有纯 MoonBit 代码，在所有后端上都能编译；真正的导入声明在使用它的包里。

///|
/// 把 `data` 里的字节打成字符串：每两个字节一个码元，低字节在前，奇数长度的
/// 最后一个码元高字节补 0。字节数由调用方另外传给 JS。
pub fn pack_bytes(data : BytesView) -> String {
  let length = data.length()
  let buf = StringBuilder(capacity=(length + 1) / 2)
  let mut i = 0
  while i + 1 < length {
    let unit = data[i].to_int() | (data[i + 1].to_int() << 8)
    buf.write_char(unit.unsafe_to_char())
    i += 2
  }
  if i < length {
    buf.write_char(data[i].to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
/// `pack_bytes` 的逆过程：从 `text` 的第 `start` 个码元起取出 `length` 个字节。码元
/// 不够时剩下的字节为 0。用 `start` 跳过头部，不要切片：码元可能是单独的代理项。
pub fn unpack_bytes(text : String, length : Int32, start~ : Int32 = 0) -> Bytes {
  let out : FixedArray[Byte] = FixedArray::make(length, b'\x00')
  let units = text.length()
  let mut i = 0
  let mut u = start
  while i < length && u < units {
    let unit = text.code_unit_at(u).to_int()
    out[i] = (unit & 0xFF).to_byte()
    if i + 1 < length {
      out[i + 1] = ((unit >> 8) & 0xFF).to_byte()
    }
    i += 2
    u += 1
  }
  Bytes::from_array(out)
}

///|
/// 同 `unpack_bytes`，写进 `out` 从 `at` 起的 `length` 个字节，用来分块解开大块数据。
/// 码元要够。
pub fn unpack_into(
  text : String,
  out : FixedArray[Byte],
  at : Int32,
  length : Int32,
  start~ : Int32 = 0,
) -> Unit {
  let end = at + length
  let mut i = at
  let mut u = start
  while i + 1 < end {
    let unit = text.code_unit_at(u).to_int()
    out[i] = (unit & 0xFF).to_byte()
    out[i + 1] = (unit >> 8).to_byte()
    i += 2
    u += 1
  }
  if i < end {
    out[i] = (text.code_unit_at(u).to_int() & 0xFF).to_byte()
  }
}

///|
/// 把 `data` 的前 `count` 个单精度浮点数打成字符串：每个数两个码元，低 16 位在前。
/// JS 一侧把码元写进 `Uint16Array`，再用同一块内存当 `Float32Array`。
pub fn pack_floats(data : FixedArray[Float], count : Int32) -> String {
  let buf = StringBuilder(capacity=count * 2)
  for i in 0..<count {
    let bits = data[i].reinterpret_as_int()
    buf.write_char((bits & 0xFFFF).unsafe_to_char())
    buf.write_char(((bits >> 16) & 0xFFFF).unsafe_to_char())
  }
  buf.to_string()
}
