// 测试字体：每个字符都是 1em 宽的实心方块（基线以上 0.8em、以下 0.2em），空格
// 是同宽的空白，与 Flutter 测试用的 Ahem 字体同一思路。字体在这里按 TrueType
// 格式直接生成，不带任何外部文件：排版只取决于字号，不受本机系统字体、平台
// 和字体版本影响。
//
// 只给空格和可打印 ASCII 建了字符映射，其余字符落到同样是方块的 .notdef 上。

///|
/// 测试字体的字体族名。
pub const TEST_FONT_FAMILY : String = "Moonbow Test"

///|
let units_per_em = 1000

///|
let ascent = 800

///|
let descent = 200

///|
priv struct FontWriter {
  buf : Buffer
}

///|
fn FontWriter::u8(self : FontWriter, v : Int32) -> Unit {
  self.buf.write_byte((v & 0xFF).to_byte())
}

///|
fn FontWriter::u16(self : FontWriter, v : Int32) -> Unit {
  self.u8(v >> 8)
  self.u8(v)
}

///|
fn FontWriter::u32(self : FontWriter, v : Int32) -> Unit {
  self.u16(v >> 16)
  self.u16(v)
}

///|
fn table(build : (FontWriter) -> Unit) -> Bytes {
  let w = { buf: Buffer(), }
  build(w)
  w.buf.to_bytes()
}

///|
/// 方块字形：一条四个点的轮廓，全部在曲线上。
fn box_glyph() -> Bytes {
  table(w => {
    w.u16(1)
    w.u16(0)
    w.u16(-descent)
    w.u16(units_per_em)
    w.u16(ascent)
    w.u16(3)
    w.u16(0)
    for _ in 0..<4 {
      w.u8(0x01)
    }
    for dx in [0, 0, units_per_em, 0] {
      w.u16(dx)
    }
    for dy in [-descent, ascent + descent, 0, -(ascent + descent)] {
      w.u16(dy)
    }
    w.u16(0)
  })
}

///|
fn utf16be(s : String) -> Bytes {
  table(w => {
    for i in 0..<s.length() {
      w.u16(s.code_unit_at(i).to_int())
    }
  })
}

///|
fn name_table() -> Bytes {
  let names = [
    (1, TEST_FONT_FAMILY),
    (2, "Regular"),
    (4, TEST_FONT_FAMILY),
    (6, "MoonbowTest-Regular"),
  ]
  let strings = names.map(entry => utf16be(entry.1))
  table(w => {
    w.u16(0)
    w.u16(names.length())
    w.u16(6 + 12 * names.length())
    let mut offset = 0
    for i, entry in names {
      w.u16(3)
      w.u16(1)
      w.u16(0x409)
      w.u16(entry.0)
      w.u16(strings[i].length())
      w.u16(offset)
      offset += strings[i].length()
    }
    for s in strings {
      w.buf.write_bytesview(s)
    }
  })
}

///|
/// 字符映射（格式 4）：空格到空白字形 2，0x21–0x7E 到方块字形 1。
fn cmap_table() -> Bytes {
  table(w => {
    w.u16(0)
    w.u16(1)
    w.u16(3)
    w.u16(1)
    w.u32(12)
    let printable = 0x7E - 0x21 + 1
    w.u16(4)
    w.u16(14 + 4 * 2 * 3 + 2 + printable * 2)
    w.u16(0)
    w.u16(6)
    w.u16(4)
    w.u16(1)
    w.u16(2)
    for end in [0x20, 0x7E, 0xFFFF] {
      w.u16(end)
    }
    w.u16(0)
    for start in [0x20, 0x21, 0xFFFF] {
      w.u16(start)
    }
    for delta in [2 - 0x20, 0, 1] {
      w.u16(delta)
    }
    // 第二段的字形号从紧跟在偏移数组后面的字形数组里取
    for offset in [0, 4, 0] {
      w.u16(offset)
    }
    for _ in 0..<printable {
      w.u16(1)
    }
  })
}

///|
fn checksum(data : Bytes) -> Int32 {
  let mut sum = 0U
  let mut i = 0
  while i < data.length() {
    let mut word = 0U
    for k in 0..<4 {
      word = word << 8
      if i + k < data.length() {
        word = word | data[i + k].to_uint()
      }
    }
    sum = sum + word
    i += 4
  }
  sum.reinterpret_as_int()
}

///|
/// 生成测试字体的 TrueType 数据，交给 `TextSystem::load_font`。
pub fn test_font() -> Bytes {
  let glyph = box_glyph()
  let glyph_len = (glyph.length() + 3) / 4 * 4
  let glyf = table(w => {
    for _ in 0..<2 {
      w.buf.write_bytesview(glyph)
      for _ in glyph.length()..<glyph_len {
        w.u8(0)
      }
    }
  })
  let loca = table(w => {
    for offset in [0, glyph_len, 2 * glyph_len, 2 * glyph_len] {
      w.u32(offset)
    }
  })
  let head = table(w => {
    w.u32(0x00010000)
    w.u32(0x00010000)
    w.u32(0)
    w.u32(0x5F0F3CF5)
    w.u16(0x000B)
    w.u16(units_per_em)
    for _ in 0..<4 {
      w.u32(0)
    }
    w.u16(0)
    w.u16(-descent)
    w.u16(units_per_em)
    w.u16(ascent)
    w.u16(0)
    w.u16(8)
    w.u16(2)
    w.u16(1)
    w.u16(0)
  })
  let hhea = table(w => {
    w.u32(0x00010000)
    w.u16(ascent)
    w.u16(-descent)
    w.u16(0)
    w.u16(units_per_em)
    w.u16(0)
    w.u16(0)
    w.u16(units_per_em)
    w.u16(1)
    w.u16(0)
    w.u16(0)
    for _ in 0..<4 {
      w.u16(0)
    }
    w.u16(0)
    w.u16(3)
  })
  let hmtx = table(w => {
    for _ in 0..<3 {
      w.u16(units_per_em)
      w.u16(0)
    }
  })
  let maxp = table(w => {
    w.u32(0x00010000)
    w.u16(3)
    w.u16(4)
    w.u16(1)
    w.u16(0)
    w.u16(0)
    w.u16(2)
    for _ in 0..<9 {
      w.u16(0)
    }
  })
  let os2 = table(w => {
    w.u16(4)
    w.u16(units_per_em)
    w.u16(400)
    w.u16(5)
    w.u16(0)
    for v in [650, 600, 0, 75, 650, 600, 0, 350, 50, 250, 0] {
      w.u16(v)
    }
    for _ in 0..<10 {
      w.u8(0)
    }
    w.u32(1)
    w.u32(0)
    w.u32(0)
    w.u32(0)
    for c in "MBTS" {
      w.u8(c.to_int())
    }
    w.u16(0x40)
    w.u16(0x20)
    w.u16(0x7E)
    w.u16(ascent)
    w.u16(-descent)
    w.u16(0)
    w.u16(ascent)
    w.u16(descent)
    w.u32(1)
    w.u32(0)
    w.u16(ascent)
    w.u16(ascent)
    w.u16(0)
    w.u16(0x20)
    w.u16(0)
  })
  let post = table(w => {
    w.u32(0x00030000)
    w.u32(0)
    w.u16(-100)
    w.u16(50)
    w.u32(1)
    for _ in 0..<4 {
      w.u32(0)
    }
  })
  // 表目录按标签排序
  let tables = [
    ("OS/2", os2),
    ("cmap", cmap_table()),
    ("glyf", glyf),
    ("head", head),
    ("hhea", hhea),
    ("hmtx", hmtx),
    ("loca", loca),
    ("maxp", maxp),
    ("name", name_table()),
    ("post", post),
  ]
  table(w => {
    w.u32(0x00010000)
    w.u16(tables.length())
    w.u16(128)
    w.u16(3)
    w.u16(tables.length() * 16 - 128)
    let mut offset = 12 + 16 * tables.length()
    for entry in tables {
      let (tag, data) = entry
      for c in tag {
        w.u8(c.to_int())
      }
      w.u32(checksum(data))
      w.u32(offset)
      w.u32(data.length())
      offset += (data.length() + 3) / 4 * 4
    }
    for entry in tables {
      let data = entry.1
      w.buf.write_bytesview(data)
      for _ in data.length()..<((data.length() + 3) / 4 * 4) {
        w.u8(0)
      }
    }
  })
}
