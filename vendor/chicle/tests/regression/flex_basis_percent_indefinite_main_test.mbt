// Moonbow patch: a percentage flex-basis resolves only against a definite
// inner main size of the container (Taffy `determine_flex_base_size`, CSS
// Flexbox §9.2 "if the used flex basis ... percentage ... that cannot be
// resolved it behaves as content"). Chicle used to resolve it against the
// available space, so `flex: 1 1 0%` items in a container whose own main size
// came from its content got a base size of 0 and the container collapsed.

///|
/// A wrapping text-like leaf: 80 wide on one line, 20 wide at its narrowest,
/// 10 high per line.
fn wrapping_leaf(
  known_dimensions : @regression.Size[Double?],
  available_space : @regression.Size[@regression.AvailableSpace],
  _node_id : @regression.NodeId,
  _node_context : Unit?,
  _style : @regression.Style,
) -> @regression.Size[Double] {
  let width = match known_dimensions.width {
    Some(w) => w
    None =>
      match available_space.width {
        AvailMinContent => 20.0
        AvailMaxContent => 80.0
        AvailDefinite(w) => if w < 80.0 { w } else { 80.0 }
      }
  }
  let lines = (80.0 / (if width < 20.0 { 20.0 } else { width })).ceil()
  Size(width~, height=10.0 * lines)
}

///|
fn flex_one() -> @regression.Style {
  @regression.Style::default()
  .with_flex_grow(1.0)
  .with_flex_shrink(1.0)
  .with_flex_basis(@regression.percent(0.0))
}

///|
fn fixed(width : Double, height : Double) -> @regression.Style {
  @regression.Style::default()
  .with_size(
    Size(width=@regression.length(width), height=@regression.length(height)),
  )
  .with_flex_shrink(0.0)
}

///|
test "percent flex-basis against an indefinite main size takes the content size: row sized by its items under a definite available width" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let label = chicle.new_leaf_with_context(flex_one(), ())
  let icon = chicle.new_leaf(fixed(50.0, 10.0))
  let row = chicle.new_with_children(@regression.Style::default(), [label, icon])
  chicle.compute_layout_with_measure(
    row,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(100.0)),
    wrapping_leaf,
  )
  // The row is sized to its content: the label is 80 wide, not 0
  assert_eq(chicle.layout(label).size.width, 80.0)
  assert_eq(chicle.layout(icon).size.width, 50.0)
  assert_eq(chicle.layout(row).size.width, 130.0)
  assert_eq(chicle.layout(icon).location.x, 80.0)
}

///|
test "percent flex-basis against an indefinite main size takes the content size: column sized by its items under a definite available height" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let body = chicle.new_leaf_with_context(flex_one(), ())
  let footer = chicle.new_leaf(fixed(40.0, 12.0))
  let column = chicle.new_with_children(
    @regression.Style::default().with_flex_direction(
      @regression.flex_direction_column(),
    ),
    [body, footer],
  )
  chicle.compute_layout_with_measure(
    column,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(300.0)),
    wrapping_leaf,
  )
  assert_eq(chicle.layout(body).size.height, 10.0)
  assert_eq(chicle.layout(footer).location.y, 10.0)
  assert_eq(chicle.layout(column).size.height, 22.0)
}

///|
test "percent flex-basis against an indefinite main size takes the content size: a max-width cap squeezes the label, which wraps" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let label = chicle.new_leaf_with_context(flex_one(), ())
  let icon = chicle.new_leaf(fixed(50.0, 10.0))
  // Content (80 + 50) is wider than the 100 cap: the label gives way
  let row = chicle.new_with_children(
    @regression.Style::default().with_max_size(
      Size(width=@regression.length(100.0), height=@regression.auto()),
    ),
    [label, icon],
  )
  chicle.compute_layout_with_measure(
    row,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(100.0)),
    wrapping_leaf,
  )
  assert_eq(chicle.layout(row).size.width, 100.0)
  assert_eq(chicle.layout(icon).size.width, 50.0)
  assert_eq(chicle.layout(label).size.width, 50.0)
  assert_eq(chicle.layout(label).size.height, 20.0)
  assert_eq(chicle.layout(row).size.height, 20.0)
}

///|
test "percent flex-basis still resolves against a definite main size" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let grow = chicle.new_leaf(
    @regression.Style::default()
    .with_flex_grow(1.0)
    .with_flex_basis(@regression.percent(0.0)),
  )
  let half = chicle.new_leaf(
    @regression.Style::default()
    .with_flex_grow(0.0)
    .with_flex_shrink(0.0)
    .with_flex_basis(@regression.percent(0.5)),
  )
  let row = chicle.new_with_children(
    @regression.Style::default().with_size(
      Size(width=@regression.length(200.0), height=@regression.length(20.0)),
    ),
    [grow, half],
  )
  chicle.compute_layout(
    row,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(100.0)),
  )
  assert_eq(chicle.layout(half).size.width, 100.0)
  assert_eq(chicle.layout(grow).size.width, 100.0)
}

///|
test "percent flex-basis resolves once the container's main size is definite through stretch" {
  let chicle : @regression.ChicleTree[Unit] = ChicleTree()
  let label = chicle.new_leaf_with_context(flex_one(), ())
  let icon = chicle.new_leaf(fixed(50.0, 10.0))
  // The inner row has no width of its own: the column stretches it to 200
  let inner = chicle.new_with_children(@regression.Style::default(), [
    label, icon,
  ])
  let outer = chicle.new_with_children(
    @regression.Style::default()
    .with_flex_direction(@regression.flex_direction_column())
    .with_size(
      Size(width=@regression.length(200.0), height=@regression.length(100.0)),
    ),
    [inner],
  )
  chicle.compute_layout_with_measure(
    outer,
    Size(width=AvailDefinite(500.0), height=AvailDefinite(300.0)),
    wrapping_leaf,
  )
  assert_eq(chicle.layout(inner).size.width, 200.0)
  assert_eq(chicle.layout(label).size.width, 150.0)
  assert_eq(chicle.layout(icon).size.width, 50.0)
}
