// 把路径轮廓拆成线段、按方格分好，交给着色器算覆盖率，见 `@scene.PathMesh`。
//
// 着色器只看像素所在那一格的线段，格子左边的轮廓由两样东西代表：格子左上角的绕数，和轮廓
// 穿过左边界的交点，每个交点记着从它往下绕数变多少。轮廓都是闭合的，所以这样算出来的绕数
// 和看整条轮廓一样。

///|
/// 格子边长（设备像素）。
const CELL : Double = 16.0

///|
/// 每格的线段多取到格子外多远：像素中心在格子边上时，像素的一半在格子外面。
const REACH : Double = 1.0

///|
/// 格子总数的上限，路径太大时放大格子。
const MAX_CELLS : Double = 65536.0

///|
/// 坐标超过它的路径不画，单精度浮点数到这里已经分不清像素。
const MAX_COORD : Double = 1.0e7

///|
/// 曲线拆成线段时最多偏离多少个像素。
const TOLERANCE : Double = 0.05

///|
/// 接收 `@zeno.apply` 的轮廓，曲线拆成线段，没有闭合的子路径补一条闭合边。
priv struct LineSink {
  /// 每条线段 4 个数：起点、终点
  lines : Array[Double]
  mut tolerance : Double
  mut start_x : Double
  mut start_y : Double
  mut x : Double
  mut y : Double
}

///|
fn LineSink::add(self : LineSink, x : Double, y : Double) -> Unit {
  if x != self.x || y != self.y {
    self.lines.push(self.x)
    self.lines.push(self.y)
    self.lines.push(x)
    self.lines.push(y)
    self.x = x
    self.y = y
  }
}

///|
/// 偏差是 `error` 的一段曲线要拆成几段：拆成 n 段后偏差缩小到 n 平方分之一。
fn LineSink::pieces(self : LineSink, error : Double) -> Int32 {
  (error / self.tolerance).sqrt().ceil().min(1024.0).max(1.0).to_int()
}

///|
impl @zeno.PathBuilder for LineSink with fn current_point(self) {
  @zeno.Vector(self.x, self.y)
}

///|
impl @zeno.PathBuilder for LineSink with fn close(self) {
  self.add(self.start_x, self.start_y)
}

///|
impl @zeno.PathBuilder for LineSink with fn move_to(self, p) {
  self.add(self.start_x, self.start_y)
  self.start_x = p.x()
  self.start_y = p.y()
  self.x = p.x()
  self.y = p.y()
}

///|
impl @zeno.PathBuilder for LineSink with fn line_to(self, p) {
  self.add(p.x(), p.y())
}

///|
impl @zeno.PathBuilder for LineSink with fn quad_to(self, c, p) {
  let (x0, y0, x1, y1) = (self.x, self.y, p.x(), p.y())
  let (cx, cy) = (c.x(), c.y())
  let dx = x0 - 2.0 * cx + x1
  let dy = y0 - 2.0 * cy + y1
  let n = self.pieces((dx * dx + dy * dy).sqrt() * 0.25)
  for i in 1..<n {
    let t = i.to_double() / n.to_double()
    self.add(quad_at(x0, cx, x1, t), quad_at(y0, cy, y1, t))
  }
  self.add(x1, y1)
}

///|
impl @zeno.PathBuilder for LineSink with fn curve_to(self, a, b, p) {
  let (x0, y0, x1, y1) = (self.x, self.y, p.x(), p.y())
  let (ax, ay, bx, by) = (a.x(), a.y(), b.x(), b.y())
  let ux = x0 - 2.0 * ax + bx
  let uy = y0 - 2.0 * ay + by
  let vx = ax - 2.0 * bx + x1
  let vy = ay - 2.0 * by + y1
  let bend = (ux * ux + uy * uy).max(vx * vx + vy * vy).sqrt()
  let n = self.pieces(bend * 0.75)
  for i in 1..<n {
    let t = i.to_double() / n.to_double()
    self.add(cubic_at(x0, ax, bx, x1, t), cubic_at(y0, ay, by, y1, t))
  }
  self.add(x1, y1)
}

///|
/// 分格用的暂存区，跨路径复用。
priv struct CellBuilder {
  sink : LineSink
  /// 每格左上角的绕数，先记成和左边一格的差
  mut winding : FixedArray[Int32]
  /// 每格的线段和左边界交点各是一条链表，-1 是结尾
  mut line_head : FixedArray[Int32]
  mut cut_head : FixedArray[Int32]
  line_next : Array[Int32]
  /// 每条线段 4 个数，左端已经裁到格子的左边界
  line_data : Array[Float]
  cut_next : Array[Int32]
  /// 每个交点 2 个数：y、交点以下绕数的变化
  cut_data : Array[Float]
  slots : Array[Float]
  offsets : Array[Int32]
}

///|
fn CellBuilder::new() -> CellBuilder {
  {
    sink: {
      lines: [],
      tolerance: TOLERANCE,
      start_x: 0.0,
      start_y: 0.0,
      x: 0.0,
      y: 0.0,
    },
    winding: [],
    line_head: [],
    cut_head: [],
    line_next: [],
    line_data: [],
    cut_next: [],
    cut_data: [],
    slots: [],
    offsets: [],
  }
}

///|
/// 一行里连续的、整格都在路径里的格子：左右边（列号）和它的槽。
priv struct SolidRun {
  left : Int32
  right : Int32
  slot : Int32
}

///|
/// 取出 `data` 按 `style`、`scale` 画的轮廓并分格，没有可见的部分时返回 `None`。
fn CellBuilder::build(
  self : CellBuilder,
  data : String,
  style : PathStyle,
  scale : Float,
  detail : Detail,
) -> @scene.PathMesh? {
  let sink = self.sink
  sink.lines.clear()
  sink.start_x = 0.0
  sink.start_y = 0.0
  sink.x = 0.0
  sink.y = 0.0
  sink.tolerance = TOLERANCE * power_of_two(-detail.curve)
  let s = scale.to_double()
  @zeno.apply(data, zeno_style(style), Some(@zeno.Transform::scale(s, s)), sink)
  |> ignore
  sink.add(sink.start_x, sink.start_y)
  let lines = sink.lines
  guard !lines.is_empty() else { return None }
  let mut min_x = lines[0]
  let mut min_y = lines[1]
  let mut max_x = min_x
  let mut max_y = min_y
  // 轮廓都是闭合的，每个点都是某条线段的起点
  for i = 0; i < lines.length(); i = i + 4 {
    let x = lines[i]
    let y = lines[i + 1]
    min_x = min_x.min(x)
    min_y = min_y.min(y)
    max_x = max_x.max(x)
    max_y = max_y.max(y)
  }
  // 写成肯定的形式，坐标是 NaN 时也不画
  guard min_x > -MAX_COORD &&
    min_y > -MAX_COORD &&
    max_x < MAX_COORD &&
    max_y < MAX_COORD else {
    return None
  }
  let reach = REACH * power_of_two(detail.grid)
  let mut cell = CELL * power_of_two(detail.grid)
  let count = (low : Double, high : Double) => {
    ((high + reach) / cell).floor() - ((low - reach) / cell).floor() + 1.0
  }
  while count(min_x, max_x) * count(min_y, max_y) > MAX_CELLS {
    cell *= 2.0
  }
  let grid : Grid = {
    cell,
    reach,
    left: ((min_x - reach) / cell).floor().to_int(),
    top: ((min_y - reach) / cell).floor().to_int(),
    cols: count(min_x, max_x).to_int(),
    rows: count(min_y, max_y).to_int(),
  }
  self.reset(grid.cols * grid.rows)
  for i = 0; i < lines.length(); i = i + 4 {
    self.add_line(grid, lines[i], lines[i + 1], lines[i + 2], lines[i + 3])
  }
  let even_odd = style is Fill(EvenOdd)
  let max_slots = self.assemble(grid, even_odd)
  guard max_slots > 0 else { return None }
  Some(
    @scene.PathMesh::new(
      slots=FixedArray::from_array(self.slots),
      offsets=FixedArray::from_array(self.offsets),
      max_slots~,
      even_odd~,
      cell=Float::from_double(cell),
      reach=Float::from_double(reach),
      bounds=@scene.Bounds::new(
        Float::from_double(min_x),
        Float::from_double(min_y),
        Float::from_double(max_x - min_x),
        Float::from_double(max_y - min_y),
      ),
      outline=path_outline(data, style, scale),
    ),
  )
}

///|
fn path_outline(
  data : String,
  style : PathStyle,
  scale : Float,
) -> @scene.PathOutline {
  match style {
    Fill(_) => { data, scale, stroke: None, cap: "butt", join: "miter", }
    Stroke(width~, cap~, join~) =>
      {
        data,
        scale,
        stroke: Some(width),
        cap: match cap {
          Butt => "butt"
          Round => "round"
          Square => "square"
        },
        join: match join {
          Miter => "miter"
          Round => "round"
          Bevel => "bevel"
        },
      }
  }
}

///|
priv struct Grid {
  cell : Double
  reach : Double
  /// 第一列、第一行的编号，第 i 列从 `(left + i) * cell` 开始
  left : Int32
  top : Int32
  cols : Int32
  rows : Int32
}

///|
/// `v` 落在从 `origin` 数起的第几格。
fn Grid::index(self : Grid, v : Double, origin : Int32) -> Int32 {
  (v / self.cell).floor().to_int() - origin
}

///|
fn CellBuilder::reset(self : CellBuilder, cells : Int32) -> Unit {
  if self.winding.length() < cells {
    let size = cells.max(self.winding.length() * 2)
    self.winding = FixedArray::make(size, 0)
    self.line_head = FixedArray::make(size, -1)
    self.cut_head = FixedArray::make(size, -1)
  } else {
    for i in 0..<cells {
      self.winding[i] = 0
      self.line_head[i] = -1
      self.cut_head[i] = -1
    }
  }
  self.line_next.clear()
  self.line_data.clear()
  self.cut_next.clear()
  self.cut_data.clear()
  self.slots.clear()
  self.offsets.clear()
}

///|
fn clamp(v : Double, a : Double, b : Double) -> Double {
  v.max(a.min(b)).min(a.max(b))
}

///|
/// 把一条线段记到它经过的格子里。y 向下，往下走的线段让右边的绕数加 1。
///
/// 线段从格子角上擦过时，它算从角的哪一边过去只由 `passes` 决定一次，左上角的绕数和交点都用
/// 这个结果。分开算的话舍入可能不一致，整格会变成反的。
fn CellBuilder::add_line(
  self : CellBuilder,
  grid : Grid,
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Unit {
  let { cell, reach, cols, .. } = grid
  let dx = x1 - x0
  let dy = y1 - y0
  let turn = if dy > 0.0 { 1 } else { -1 }
  let first = grid.index(y0.min(y1) - reach, grid.top)
  let last = grid.index(y0.max(y1) + reach, grid.top)
  for row in first..<(last + 1) {
    let top = (grid.top + row).to_double() * cell - reach
    let bottom = top + cell + 2.0 * reach
    let above0 = y0 <= top
    let above1 = y1 <= top
    if above0 && above1 {
      continue
    }
    let crosses = above0 != above1
    let x_at = (y : Double) => {
      if y <= y0.min(y1) {
        if y0 < y1 {
          x0
        } else {
          x1
        }
      } else if y >= y0.max(y1) {
        if y0 < y1 {
          x1
        } else {
          x0
        }
      } else {
        clamp(x0 + (y - y0) * dx / dy, x0, x1)
      }
    }
    // 水平线段两端一样高，按端点取范围
    let (xa, xb) = if dy == 0.0 { (x0, x1) } else { (x_at(top), x_at(bottom)) }
    // 从这一列起，格子的左上角在线段右边
    let passes = if crosses {
      let col = grid.index(xa + reach, grid.left) + 1
      if col < cols {
        self.winding[row * cols + col] += turn
      }
      col
    } else {
      0
    }
    let from = grid.index(xa.min(xb) - reach, grid.left)
    let to = grid.index(xa.max(xb) + reach, grid.left)
    for col in from..<(to + 1) {
      let left = (grid.left + col).to_double() * cell - reach
      let index = row * cols + col
      let inside0 = x0 >= left
      let inside1 = x1 >= left
      // 线段穿过左边界的高度
      let edge_y = if inside0 != inside1 {
        clamp(y0 + (left - x0) * dy / dx, y0, y1)
      } else {
        top
      }
      // 左边界上、交点以下的绕数变化：终点在左边算 1、起点在左边算 -1，减去左上角已经算过的
      let change = if crosses {
        let end_inside = if above0 { inside1 } else { inside0 }
        turn *
        ((if end_inside { 0 } else { 1 }) - (if col >= passes { 1 } else { 0 }))
      } else {
        (if inside1 { 0 } else { 1 }) - (if inside0 { 0 } else { 1 })
      }
      if change != 0 && edge_y < bottom {
        self.cut_next.push(self.cut_head[index])
        self.cut_head[index] = self.cut_next.length() - 1
        self.cut_data.push(Float::from_double(edge_y.max(top)))
        self.cut_data.push(Float::from_int(change))
      }
      // 水平线段不盖住任何面积
      if dy == 0.0 || !(inside0 || inside1) {
        continue
      }
      let (ax, ay) = if inside0 { (x0, y0) } else { (left, edge_y) }
      let (bx, by) = if inside1 { (x1, y1) } else { (left, edge_y) }
      if ay.max(by) <= top || ay.min(by) >= bottom {
        continue
      }
      self.line_next.push(self.line_head[index])
      self.line_head[index] = self.line_next.length() - 1
      self.line_data.push(Float::from_double(ax))
      self.line_data.push(Float::from_double(ay))
      self.line_data.push(Float::from_double(bx))
      self.line_data.push(Float::from_double(by))
    }
  }
}

///|
/// 逐格写出槽，返回槽数最多的一格有几个；没有要画的格子时是 0。
fn CellBuilder::assemble(
  self : CellBuilder,
  grid : Grid,
  even_odd : Bool,
) -> Int32 {
  let { cell, cols, rows, .. } = grid
  let size = Float::from_double(cell)
  let slots = self.slots
  let mut max_slots = 0
  // 上一行和这一行整格都在路径里的格子，左右边对齐的上下合并
  let mut above : Array[SolidRun] = []
  for row in 0..<rows {
    let y = Float::from_double((grid.top + row).to_double() * cell)
    let runs : Array[SolidRun] = []
    let mut winding = 0
    let mut run = -1
    let mut next = 0
    let end_run = (col : Int32) => {
      if run >= 0 {
        while next < above.length() && above[next].left < run {
          next += 1
        }
        if next < above.length() &&
          above[next].left == run &&
          above[next].right == col {
          let slot = above[next].slot
          slots[slot + 3] += size
          runs.push({ left: run, right: col, slot, })
        } else {
          let slot = slots.length()
          let x = Float::from_double((grid.left + run).to_double() * cell)
          let width = Float::from_int(col - run) * size
          max_slots = max_slots.max(self.push_cell(x, y, width, size, -1, 1.0))
          runs.push({ left: run, right: col, slot, })
        }
        run = -1
      }
    }
    for col in 0..<cols {
      let index = row * cols + col
      winding += self.winding[index]
      if self.line_head[index] < 0 && self.cut_head[index] < 0 {
        if (if even_odd { winding % 2 != 0 } else { winding != 0 }) {
          if run < 0 {
            run = col
          }
        } else {
          end_run(col)
        }
        continue
      }
      end_run(col)
      let used = self.push_cell(
        Float::from_double((grid.left + col).to_double() * cell),
        y,
        size,
        size,
        index,
        Float::from_int(winding),
      )
      max_slots = max_slots.max(used)
    }
    end_run(cols)
    above = runs
  }
  self.offsets.push(slots.length() / @scene.PATH_SLOT_FLOATS)
  max_slots
}

///|
/// 写出一格，`index` 是它的线段和交点在哪一格，-1 是没有。返回占几个槽。
fn CellBuilder::push_cell(
  self : CellBuilder,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
  index : Int32,
  winding : Float,
) -> Int32 {
  let slots = self.slots
  let size = @scene.PATH_SLOT_FLOATS
  let start = slots.length()
  self.offsets.push(start / size)
  // 每个槽的最后 4 个数是标记，写到那里先空着
  let put = (a : Float, b : Float, c : Float, d : Float) => {
    if (slots.length() - start) % size == size - 4 {
      for _ in 0..<4 {
        slots.push(0.0)
      }
    }
    slots.push(a)
    slots.push(b)
    slots.push(c)
    slots.push(d)
  }
  put(x, y, width, height)
  let mut lines = 0
  let mut cuts = 0
  if index >= 0 {
    let data = self.line_data
    let mut line = self.line_head[index]
    while line >= 0 {
      let at = line * 4
      put(data[at], data[at + 1], data[at + 2], data[at + 3])
      line = self.line_next[line]
      lines += 1
    }
    let data = self.cut_data
    let mut cut = self.cut_head[index]
    while cut >= 0 {
      let next = self.cut_next[cut]
      if next >= 0 {
        put(
          data[cut * 2],
          data[cut * 2 + 1],
          data[next * 2],
          data[next * 2 + 1],
        )
        cut = self.cut_next[next]
      } else {
        put(data[cut * 2], data[cut * 2 + 1], 0.0, 0.0)
        cut = -1
      }
      cuts += 1
    }
  }
  while (slots.length() - start) % size != 0 {
    slots.push(0.0)
  }
  slots[start + 29] = Float::from_int(lines + cuts * @scene.PATH_CUTS_UNIT)
  slots[start + 30] = winding
  slots[start + 31] = 1.0
  (slots.length() - start) / size
}

///|
/// 画路径时的变换要求的精细程度，都按 2 的幂次分档：变换连续变化时不用每帧重新分格。
#derive(Eq, Hash)
priv struct Detail {
  /// 曲线按放大到 2 的几次方后的像素拆
  curve : Int32
  /// 格子边长和多取的范围乘上 2 的几次方。放大时变小，免得线段都挤在一格里；缩小时一个
  /// 屏幕像素盖住更多的路径坐标，要跟着变大
  grid : Int32
}

///|
/// 放大、缩小超过 2 的这么多次方以后不再分档。
const MAX_DETAIL : Int32 = 6

///|
fn Detail::of(transform : @scene.Transform) -> Detail {
  if transform.is_identity() {
    return { curve: 0, grid: 0, }
  }
  let { a, b, c, d, .. } = transform
  let across = (a * a + b * b).sqrt()
  let down = (c * c + d * d).sqrt()
  let small = across.min(down)
  // 缩小到一半以下，像素才会超出多取的范围
  let grid = if small < 1.0 {
    doublings(0.5F / small)
  } else {
    -halvings(small)
  }
  { curve: doublings(across.max(down)), grid, }
}

///|
/// 1 加倍几次才不小于 `ratio`。
fn doublings(ratio : Float) -> Int32 {
  let mut n = 0
  let mut size : Float = 1.0
  while size < ratio && n < MAX_DETAIL {
    size *= 2.0
    n += 1
  }
  n
}

///|
/// `ratio` 减半几次还不小于 1。
fn halvings(ratio : Float) -> Int32 {
  let mut n = 0
  let mut size = ratio * 0.5
  while size >= 1.0 && n < MAX_DETAIL {
    size *= 0.5
    n += 1
  }
  n
}

///|
fn power_of_two(n : Int32) -> Double {
  if n >= 0 {
    (1 << n).to_double()
  } else {
    1.0 / (1 << -n).to_double()
  }
}
