///|
/// 一列的类型。
#derive(Eq, Debug)
pub(all) enum Column {
  Text
  Int
  Double
}

///|
/// 在工作端里把结果写成紧凑的表，主线程用 `Table` 直接按行列读，不用整体解析：解析大 JSON 的时间
/// 都花在工作端里，主线程只解出画面上那几行的文字。
///
/// 从左到右、从上到下依次写每个单元格，类型要和列一致。
struct TableWriter {
  columns : Array[Column]
  cells : Buffer
  heap : Buffer
  mut next : Int32
}

///|
/// 工作端写好的表，按行列随机读取。只引用原来的字节，不复制。
struct Table {
  data : Bytes
  columns : Array[Column]
  rows : Int32
  /// 第一个单元格、文字区的位置
  cells : Int32
  heap : Int32
}

// 布局，都是小端：列数、行数各四个字节，每列一个字节的类型，补齐到 8 的倍数；接着每个单元格八个
// 字节，数字是它本身，文字是在文字区的位置和字节数；最后是文字区（UTF-8）。

///|
fn cells_offset(columns : Int32) -> Int32 {
  (8 + columns + 7) / 8 * 8
}

///|
pub fn TableWriter::new(columns : Array[Column]) -> TableWriter {
  guard !columns.is_empty() else { abort("表至少要有一列") }
  { columns, cells: Buffer(), heap: Buffer(), next: 0, }
}

///|
fn TableWriter::cell(self : TableWriter, column : Column) -> Unit {
  guard self.columns[self.next] == column else {
    abort(
      "第 \{self.next} 列的类型是 \{debug_text(self.columns[self.next])}",
    )
  }
  self.next = (self.next + 1) % self.columns.length()
}

///|
fn debug_text(column : Column) -> String {
  match column {
    Text => "Text"
    Int => "Int"
    Double => "Double"
  }
}

///|
pub fn TableWriter::text(self : TableWriter, value : StringView) -> Unit {
  self.cell(Text)
  let start = self.heap.length()
  self.heap.write_string_utf8(value)
  self.cells.write_int_le(start)
  self.cells.write_int_le(self.heap.length() - start)
}

///|
pub fn TableWriter::int(self : TableWriter, value : Int64) -> Unit {
  self.cell(Int)
  self.cells.write_int64_le(value)
}

///|
pub fn TableWriter::double(self : TableWriter, value : Double) -> Unit {
  self.cell(Double)
  self.cells.write_double_le(value)
}

///|
/// 写完了，返回处理函数要交回的字节。最后一行要写满。
pub fn TableWriter::finish(self : TableWriter) -> Bytes {
  guard self.next == 0 else { abort("最后一行没有写满") }
  let columns = self.columns.length()
  let cells = cells_offset(columns)
  let out = Buffer(capacity=cells + self.cells.length() + self.heap.length())
  out.write_int_le(columns)
  out.write_int_le(self.cells.length() / 8 / columns)
  for column in self.columns {
    out.write_byte(
      match column {
        Text => 0
        Int => 1
        Double => 2
      },
    )
  }
  while out.length() < cells {
    out.write_byte(0)
  }
  out.write_bytesview(self.cells.to_bytes()[:])
  out.write_bytesview(self.heap.to_bytes()[:])
  out.to_bytes()
}

///|
fn read_int(data : Bytes, at : Int32) -> Int32 {
  data[at].to_int() |
  (data[at + 1].to_int() << 8) |
  (data[at + 2].to_int() << 16) |
  (data[at + 3].to_int() << 24)
}

///|
/// 打开 `TableWriter::finish` 的结果，只读开头几个字节。不是表、或者被截断时报错。
pub fn Table::open(data : Bytes) -> Table raise {
  guard data.length() >= 8 else {
    fail("不是表：只有 \{data.length()} 个字节")
  }
  let columns = read_int(data, 0)
  let rows = read_int(data, 4)
  let size = data.length()
  // 先比较大小再相乘，避免溢出
  guard columns > 0 && columns <= size && rows >= 0 && rows <= size else {
    fail("不是表：\{columns} 列 \{rows} 行")
  }
  let cells = cells_offset(columns)
  let end = cells.to_int64() + rows.to_int64() * columns.to_int64() * 8L
  guard end <= size.to_int64() else { fail("表不完整") }
  let kinds = []
  for i in 0..<columns {
    kinds.push(
      match data[8 + i] {
        0 => Text
        1 => Int
        2 => Double
        kind => fail("不是表：没有类型 \{kind}")
      },
    )
  }
  { data, columns: kinds, rows, cells, heap: end.to_int(), }
}

///|
pub fn Table::rows(self : Table) -> Int32 {
  self.rows
}

///|
pub fn Table::columns(self : Table) -> ArrayView[Column] {
  self.columns[:]
}

///|
/// 单元格的位置。行列越界、类型不对会中止。
fn Table::cell(
  self : Table,
  row : Int32,
  column : Int32,
  kind : Column,
) -> Int32 {
  guard row >= 0 && row < self.rows else {
    abort("第 \{row} 行越界，共 \{self.rows} 行")
  }
  guard self.columns[column] == kind else {
    abort("第 \{column} 列的类型是 \{debug_text(self.columns[column])}")
  }
  self.cells + (row * self.columns.length() + column) * 8
}

///|
pub fn Table::text(self : Table, row : Int32, column : Int32) -> String {
  let at = self.cell(row, column, Text)
  let start = self.heap + read_int(self.data, at)
  let length = read_int(self.data, at + 4)
  @utf8.decode_lossy(self.data[start:start + length])
}

///|
fn Table::bits(self : Table, at : Int32) -> Int64 {
  read_int(self.data, at).reinterpret_as_uint().to_int64() |
  (read_int(self.data, at + 4).to_int64() << 32)
}

///|
pub fn Table::int(self : Table, row : Int32, column : Int32) -> Int64 {
  self.bits(self.cell(row, column, Int))
}

///|
pub fn Table::double(self : Table, row : Int32, column : Int32) -> Double {
  self.bits(self.cell(row, column, Double)).reinterpret_as_double()
}
