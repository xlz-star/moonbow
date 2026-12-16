// 测量叶子（文字）在 flex 子项的各次测量里拿到什么（Taffy 0.15.0 `compute/leaf.rs` 的
// `compute_leaf_layout`）：求尺寸时已知尺寸照传；最终布局（`PerformLayout`）不看缓存，
// 已知尺寸不给、可用空间就是排进去的最终尺寸。GPUI 的文字只在宽度已知或确定时折行，
// 最小内容宽度等于完整宽度、放不下又缩不窄的文字因此保持一行。

///|
/// 叶子的每次测量：(已知尺寸, 可用空间)。
type MeasureCall = (
  @regression.Size[Double?],
  @regression.Size[@regression.AvailableSpace],
)

///|
/// 按 GPUI 规则量的文字叶子：一行 120 宽，每行 10 高。宽度已知或确定时按这个
/// 宽度折行；最小内容、最大内容宽度下都不折行。
fn gpui_text_leaf(
  known_dimensions : @regression.Size[Double?],
  available_space : @regression.Size[@regression.AvailableSpace],
  _node_id : @regression.NodeId,
  _node_context : Unit?,
  _style : @regression.Style,
) -> @regression.Size[Double] {
  let width = match known_dimensions.width {
    Some(w) => Some(w)
    None =>
      match available_space.width {
        AvailDefinite(w) => Some(w)
        AvailMinContent | AvailMaxContent => None
      }
  }
  let (lines, used) = match width {
    Some(w) if w < 120.0 => ((120.0 / w).ceil(), w)
    _ => (1.0, 120.0)
  }
  Size(width=used, height=10.0 * lines)
}

///|
/// 测量函数：带上下文的叶子按 GPUI 规则量，每次测量记进 `calls`；没有上下文的
/// 叶子量成 0（Moonbow 也这样）。
fn measure_recording(
  calls : Array[MeasureCall],
) -> (
  @regression.Size[Double?],
  @regression.Size[@regression.AvailableSpace],
  @regression.NodeId,
  Unit?,
  @regression.Style,
) -> @regression.Size[Double] {
  fn(known, available, _node, context, _style) {
    if context is Some(_) {
      calls.push((known, available))
      gpui_text_leaf(known, available, _node, context, _style)
    } else {
      Size(width=0.0, height=0.0)
    }
  }
}

///|
/// 求尺寸的测量：已知宽度给了，或者可用宽度不是确定的值，文字不会按容器的宽度折行。
/// 最后一次是最终布局，另查。
fn assert_size_measures_without_known_width_are_unconstrained(
  calls : Array[MeasureCall],
) -> Unit raise {
  for i in 0..<(calls.length() - 1) {
    let (known, available) = calls[i]
    assert_true(
      known.width is Some(_) ||
      available.width is AvailMinContent ||
      available.width is AvailMaxContent,
      msg="宽度不确定时按确定宽度量了",
    )
  }
}

///|
/// 最终布局的那一次测量：已知尺寸都不给，可用空间就是排进去的最终尺寸
fn assert_final_measure_gets_final_size(
  calls : Array[MeasureCall],
  width : Double,
  height : Double,
) -> Unit raise {
  let (known, available) = calls[calls.length() - 1]
  assert_eq(known.width, None)
  assert_eq(known.height, None)
  assert_true(available.width is AvailDefinite(w) && w == width)
  assert_true(available.height is AvailDefinite(h) && h == height)
}

///|
fn fixed_box(width : Double, height : Double) -> @regression.Style {
  @regression.Style::default()
  .with_size(
    Size(width=@regression.length(width), height=@regression.length(height)),
  )
  .with_flex_shrink(0.0)
}

///|
/// 不伸缩的 flex 容器，宽 `width`，子项间距 10，靠起始边对齐。
fn container(width : Double) -> @regression.Style {
  @regression.Style::default()
  .with_align_items(@regression.align_items_flex_start())
  .with_gap(Size(width=@regression.length(10.0), height=@regression.auto()))
  .with_size(Size(width=@regression.length(width), height=@regression.auto()))
}

///|
test "flex 行里放不下的文字不折行：最终布局按最终主轴尺寸量，高度和最终布局一致" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let leaf = chicle.new_leaf_with_context(@regression.Style::default(), ())
  let icon = chicle.new_leaf(fixed_box(16.0, 16.0))
  // 行宽 70：图标和间距之后只剩 44，文字一行要 120
  let row = chicle.new_with_children(container(70.0), [icon, leaf])
  let calls : Array[MeasureCall] = []
  chicle.compute_layout_with_measure(
    row,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(100.0)),
    measure_recording(calls),
  )
  // 文字保持完整宽度和一行的高度，伸出行外；行高是图标的高度
  let leaf_layout = chicle.layout(leaf)
  assert_eq(leaf_layout.size.width, 120.0)
  assert_eq(leaf_layout.size.height, 10.0)
  assert_eq(leaf_layout.location.x, 26.0)
  assert_eq(chicle.layout(row).size.height, 16.0)
  // 最后一次测量是最终布局：已知尺寸不给，可用空间就是最终尺寸 120 x 10
  assert_final_measure_gets_final_size(calls, 120.0, 10.0)
  assert_size_measures_without_known_width_are_unconstrained(calls)
}

///|
test "折行的 flex 行里，落在自己那一行上的文字同样按最终主轴尺寸量" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let leaf = chicle.new_leaf_with_context(@regression.Style::default(), ())
  let icon = chicle.new_leaf(fixed_box(16.0, 16.0))
  let row = chicle.new_with_children(
    container(70.0).with_flex_wrap(@regression.flex_wrap_wrap()),
    [icon, leaf],
  )
  let calls : Array[MeasureCall] = []
  chicle.compute_layout_with_measure(
    row,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(100.0)),
    measure_recording(calls),
  )
  // 图标一行，文字另起一行，仍然是一行的高度
  let leaf_layout = chicle.layout(leaf)
  assert_eq(leaf_layout.size.width, 120.0)
  assert_eq(leaf_layout.size.height, 10.0)
  assert_eq(leaf_layout.location.y, 16.0)
  assert_eq(chicle.layout(row).size.height, 26.0)
  // 最后一次测量是最终布局：已知尺寸不给，可用空间就是最终尺寸 120 x 10
  assert_final_measure_gets_final_size(calls, 120.0, 10.0)
  assert_size_measures_without_known_width_are_unconstrained(calls)
}

///|
test "纵向容器里叶子的最终布局按最终尺寸再量一次，不沿用测量" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let leaf = chicle.new_leaf_with_context(@regression.Style::default(), ())
  let footer = chicle.new_leaf(fixed_box(40.0, 12.0))
  let column = chicle.new_with_children(
    container(200.0).with_flex_direction(@regression.flex_direction_column()),
    [leaf, footer],
  )
  let calls : Array[MeasureCall] = []
  chicle.compute_layout_with_measure(
    column,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(300.0)),
    measure_recording(calls),
  )
  let leaf_layout = chicle.layout(leaf)
  assert_eq(leaf_layout.size.width, 120.0)
  assert_eq(leaf_layout.size.height, 10.0)
  assert_eq(chicle.layout(footer).location.y, 10.0)
  // 先按最大内容宽度量一次基准尺寸（已知尺寸都不给）
  let (known, _) = calls[0]
  assert_eq(known.width, None)
  assert_eq(known.height, None)
  // 最终布局不沿用测量：已知尺寸不给，可用空间是最终尺寸 120 x 10
  assert_final_measure_gets_final_size(calls, 120.0, 10.0)
}
