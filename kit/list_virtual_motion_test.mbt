// 虚拟列表（`v_virtual_list`）增删换位动画的测试。
//
// 看的都是外面能看见的东西：画面上每一行的位置和不透明度、`effect` 和 `moving`
// 收到的进度、每帧构建了多少项、点击落在哪里。实现怎么记状态、怎么画离场快照都
// 不管。

///|
/// 一行：编号和颜色（颜色用来在画面上认出这一行）。
priv struct VmRow {
  id : String
  color : @scene.Rgba
}

///|
/// 测试用的状态：数据、每帧的计数和各项记录。
priv struct VmState {
  /// 当前的数据，按顺序
  rows : Ref[Array[VmRow]]
  /// 每行的高度
  mut sizes : Array[Float]
  /// 列表可视区的高度
  height : Ref[Float]
  /// 下一个新行的颜色编号
  color_seq : Ref[Int32]
  /// 调用 `render` 的次数
  renders : Ref[Int32]
  /// `render` 一共构建了多少项
  items_built : Ref[Int32]
  /// 调用 `key` 的次数
  keys : Ref[Int32]
  /// `key` 收到的下标
  key_indices : Ref[Array[Int32]]
  /// `effect` 收到的进度
  effects : Ref[Array[Float]]
  /// `moving` 收到的幅度
  movings : Ref[Array[Float]]
  /// 点击记录
  clicks : Ref[Array[String]]
}

///|
fn vm_color(i : Int32) -> @scene.Rgba {
  @scene.rgb(0x210000U + i.reinterpret_as_uint())
}

///|
/// 造一份状态，数据是这些编号。
fn vm_state(ids : Array[String]) -> VmState {
  let rows = []
  for i, id in ids {
    rows.push(VmRow::{ id, color: vm_color(i), })
  }
  let key_indices : Ref[Array[Int32]] = Ref([])
  let effects : Ref[Array[Float]] = Ref([])
  let movings : Ref[Array[Float]] = Ref([])
  let clicks : Ref[Array[String]] = Ref([])
  {
    rows: Ref(rows),
    sizes: Array::make(ids.length(), 20.0),
    height: Ref(100.0),
    color_seq: Ref(ids.length()),
    renders: Ref(0),
    items_built: Ref(0),
    keys: Ref(0),
    key_indices,
    effects,
    movings,
    clicks,
  }
}

///|
/// 新造一行（颜色接着往下排）。
fn vm_new_row(state : VmState, id : String) -> VmRow {
  let color = vm_color(state.color_seq.val)
  state.color_seq.val = state.color_seq.val + 1
  VmRow::{ id, color, }
}

///|
/// 在末尾加一行。
fn vm_add(state : VmState, id : String) -> Unit {
  let rows = state.rows.val.copy()
  rows.push(vm_new_row(state, id))
  state.rows.val = rows
}

///|
/// 编号 `i0`、`i1`……，给大列表用。
fn vm_ids(count : Int32) -> Array[String] {
  let ids = []
  for i in 0..<count {
    ids.push("i\{i}")
  }
  ids
}

///|
/// 计数清零，只看下一帧。
fn vm_reset(state : VmState) -> Unit {
  state.renders.val = 0
  state.items_built.val = 0
  state.keys.val = 0
  state.key_indices.val = []
}

///|
/// 一行：撑满自己的块，背景是这一行的颜色，点它记下编号。
fn vm_row(state : VmState, index : Int32) -> @ui.AnyElement {
  let row = state.rows.val[index]
  @ui.div()
  .id(row.id)
  .h_full()
  .w_full()
  .bg(row.color)
  .on_click((_, _, _) => state.clicks.val.push(row.id))
  .into_any()
}

///|
/// 列表：每一项的编号由 `key` 给（增删换位时编号不变，位置变）。
fn vm_list(
  state : VmState,
  handle : @kit.VirtualListHandle,
  transition~ : @ui.Transition = @ui.Transition::new(250.0),
) -> @ui.AnyElement {
  if state.sizes.length() != state.rows.val.length() {
    state.sizes = Array::make(state.rows.val.length(), 20.0)
  }
  @kit.v_virtual_list(
    @ui.div()
    .id("list")
    .h(state.height.val)
    .on_click((_, _, _) => state.clicks.val.push("list")),
    handle,
    state.sizes,
    (start, end) => {
      state.renders.val += 1
      state.items_built.val += end - start
      Array::makei(end - start, i => vm_row(state, start + i))
    },
    key=index => {
      state.keys.val += 1
      state.key_indices.val.push(index)
      state.rows.val[index].id
    },
    transition~,
    effect=(item, t) => {
      state.effects.val.push(t)
      item.opacity(t)
    },
    moving=(item, t) => {
      state.movings.val.push(t)
      item
    },
  )
}

///|
/// 页面：上面是列表。
fn vm_page(
  state : VmState,
  handle : @kit.VirtualListHandle,
  transition~ : @ui.Transition = @ui.Transition::new(250.0),
) -> @ui.Div {
  @ui.div().size_full().child(vm_list(state, handle, transition~))
}

///|
/// 两个颜色一样（不看透明度）。
fn vm_same(a : @scene.Rgba, b : @scene.Rgba) -> Bool {
  (a.r - b.r).abs() < 0.001 &&
  (a.g - b.g).abs() < 0.001 &&
  (a.b - b.b).abs() < 0.001
}

///|
/// 这一行画出来的范围；没有画出来时为 `None`。
fn vm_bounds(window : @ui.Window, row : VmRow) -> @scene.Bounds? {
  for quad in window.scene().quads() {
    if quad.background is Solid(color) && vm_same(color, row.color) {
      return Some(quad.transform.map_bounds(quad.bounds))
    }
  }
  None
}

///|
/// 这一行画出来的位置；没有画出来时中止。
fn vm_top(window : @ui.Window, row : VmRow) -> Float {
  match vm_bounds(window, row) {
    Some(bounds) => bounds.y
    None => abort("这一行没有画出来")
  }
}

///|
/// 每一段图元外面套着的不透明度：退场的快照是重放录下来的图元，褪色靠的是外面
/// 那层，这里把它算进来。
fn vm_layer_factors(window : @ui.Window) -> Array[Float] {
  let scene = window.scene()
  let factors : Array[Float] = Array::make(scene.quads().length(), 1.0)
  // 还没结束的层：这一层第一个图元的下标
  let layers : Array[Int32] = []
  let mut quads = 0
  for batch in scene.batches() {
    match batch.kind {
      BeginLayer => layers.push(quads)
      EndLayer(opacity) => {
        let start = match layers.pop() {
          Some(start) => start
          None => quads
        }
        for i in start..<quads {
          factors[i] = factors[i] * opacity
        }
      }
      Quad => quads = quads + batch.len
      _ => ()
    }
  }
  factors
}

///|
/// 这一行画出来时的不透明度（图元自己的乘上外面几层的）；没有画出来时为 0。
fn vm_alpha(window : @ui.Window, row : VmRow) -> Float {
  let factors = vm_layer_factors(window)
  let mut index = 0
  for quad in window.scene().quads() {
    if quad.background is Solid(color) && vm_same(color, row.color) {
      return color.a * factors[index]
    }
    index += 1
  }
  0.0
}

///|
/// 这一行在画面上的层数（画得越晚越靠上）；没有画出来时中止。
fn vm_layer(window : @ui.Window, row : VmRow) -> Int32 {
  let mut layer = 0
  for quad in window.scene().quads() {
    if quad.background is Solid(color) && vm_same(color, row.color) {
      return layer
    }
    layer += 1
  }
  abort("这一行没有画出来")
}

///|
test "v_virtual_list 动画：第一帧已有的项不播动画，直接在各自的位置上" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    assert_eq(state.effects.val.length(), 0)
    assert_eq(state.movings.val.length(), 0)
    assert_eq(vm_top(window, state.rows.val[0]), 0.0)
    assert_eq(vm_top(window, state.rows.val[1]), 20.0)
    assert_eq(vm_top(window, state.rows.val[2]), 40.0)
    assert_eq(vm_alpha(window, state.rows.val[0]), 1.0)
  })
}

///|
test "v_virtual_list 动画：插入的项淡入，老项不淡也不动" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    vm_add(state, "x")
    t.redraw()
    let x = state.rows.val[3]
    // 老项不动，也不淡
    assert_eq(vm_top(window, state.rows.val[0]), 0.0)
    assert_eq(vm_top(window, state.rows.val[1]), 20.0)
    assert_eq(vm_top(window, state.rows.val[2]), 40.0)
    assert_eq(vm_alpha(window, state.rows.val[0]), 1.0)
    assert_eq(vm_alpha(window, state.rows.val[1]), 1.0)
    assert_eq(vm_alpha(window, state.rows.val[2]), 1.0)
    // 淡到一半：新项在最后的位置上，在画面上，也还没淡完
    t.pump(ms=100.0)
    assert_eq(vm_top(window, x), 60.0)
    let alpha = vm_alpha(window, x)
    assert_true(alpha > 0.0 && alpha < 1.0)
    // 进度是往上走的
    assert_true(state.effects.val.length() > 0)
    assert_true(state.effects.val[0] < 1.0)
    // 放完就淡满了
    t.pump(ms=400.0)
    assert_true(vm_alpha(window, x) > 0.95)
  })
}

///|
test "v_virtual_list 动画：删掉的项留在原处淡出，退完消失" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    let b = state.rows.val[1]
    // 删掉中间一项
    state.rows.val = [state.rows.val[0], state.rows.val[2]]
    t.redraw()
    // 快照还在原来的位置上
    assert_true(vm_bounds(window, b) is Some(_))
    assert_eq(vm_top(window, b), 20.0)
    // 别的项照常
    assert_eq(vm_alpha(window, state.rows.val[0]), 1.0)
    // 退场播到一半：还在画面上，但在淡
    t.pump(ms=100.0)
    let alpha = vm_alpha(window, b)
    assert_true(alpha > 0.0 && alpha < 1.0)
    // 退完就没了
    t.pump(ms=400.0)
    assert_true(vm_bounds(window, b) is None)
  })
}

///|
test "v_virtual_list 动画：删掉的项退场时不拦点击" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    let b = state.rows.val[1]
    state.rows.val = [state.rows.val[0]]
    t.redraw()
    // 退场中的那一行还在画面上
    assert_true(vm_bounds(window, b) is Some(_))
    // 点它原来的位置：点不到删掉的项，落到列表上
    t.tap_at({ x: 150.0, y: 30.0, })
    assert_eq(state.clicks.val, ["list"])
    t.pump_and_settle()
    assert_true(vm_bounds(window, b) is None)
  })
}

///|
test "v_virtual_list 动画：换位时项滑到新位置，moving 收到幅度" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c", "d"])
    let handle = @kit.VirtualListHandle::new()
    // 慢一点的过渡，好看清中间的过程
    t.mount_element(() => {
      vm_page(state, handle, transition=@ui.Transition::new(1000.0)).into_any()
    })
    let window = t.window()
    let d = state.rows.val[3]
    // 把最后一项挪到最前面
    state.rows.val = [
      d,
      state.rows.val[0],
      state.rows.val[1],
      state.rows.val[2],
    ]
    t.redraw()
    // 刚换完还在原来的位置上
    assert_eq(vm_top(window, d), 60.0)
    // 滑到一半：在中间
    t.pump(ms=300.0)
    let y = vm_top(window, d)
    assert_true(y > 5.0 && y < 55.0)
    // moving 收到了幅度
    assert_true(state.movings.val.length() > 0)
    for amount in state.movings.val {
      assert_true(amount > 0.0 && amount <= 1.0)
    }
    // 滑到位
    t.pump(ms=1000.0)
    assert_eq(vm_top(window, d), 0.0)
    assert_eq(vm_top(window, state.rows.val[1]), 20.0)
    assert_eq(vm_top(window, state.rows.val[2]), 40.0)
    assert_eq(vm_top(window, state.rows.val[3]), 60.0)
  })
}

///|
test "v_virtual_list 动画：挪得最远的项画在其余的上面" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c", "d"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => {
      vm_page(state, handle, transition=@ui.Transition::new(1000.0)).into_any()
    })
    let window = t.window()
    let d = state.rows.val[3]
    // 把最后一项挪到最前面：它挪得最远
    state.rows.val = [
      d,
      state.rows.val[0],
      state.rows.val[1],
      state.rows.val[2],
    ]
    t.redraw()
    t.pump(ms=300.0)
    // 它画得最晚，在其余的上面
    let top = vm_layer(window, d)
    assert_true(top > vm_layer(window, state.rows.val[1]))
    assert_true(top > vm_layer(window, state.rows.val[2]))
    assert_true(top > vm_layer(window, state.rows.val[3]))
    t.pump_and_settle()
    assert_eq(vm_top(window, d), 0.0)
  })
}

///|
test "v_virtual_list 动画：动画中再次换位，从现在的位置接着走" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c", "d", "e"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => {
      vm_page(state, handle, transition=@ui.Transition::new(1000.0)).into_any()
    })
    let window = t.window()
    let e = state.rows.val[4]
    // 先把最后一项挪到最前面
    state.rows.val = [
      e,
      state.rows.val[0],
      state.rows.val[1],
      state.rows.val[2],
      state.rows.val[3],
    ]
    t.redraw()
    t.pump(ms=300.0)
    let before = vm_top(window, e)
    // 动画没停：还在中间
    assert_true(before > 5.0 && before < 75.0)
    // 动画中再换位：挪到第二个位置
    state.rows.val = [
      state.rows.val[1],
      e,
      state.rows.val[2],
      state.rows.val[3],
      state.rows.val[4],
    ]
    t.redraw()
    // 没有跳回原来的位置，接着现在的地方走
    let after = vm_top(window, e)
    assert_true((after - before).abs() < 12.0)
    // 走完停在新的位置上
    t.pump(ms=1500.0)
    assert_eq(vm_top(window, e), 20.0)
  })
}

///|
test "v_virtual_list 动画：滚动和视口变化都不播动画" {
  kit_run(motion=true, t => {
    let state = vm_state(vm_ids(8))
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    // 滚一格：跟着内容走
    t.scroll_at({ x: 150.0, y: 50.0, }, dy=20.0)
    assert_eq(vm_top(window, state.rows.val[1]), 0.0)
    // 滚动不播动画
    assert_eq(state.effects.val.length(), 0)
    assert_eq(state.movings.val.length(), 0)
    // 视口变大：多画几项，也不播动画
    state.height.val = 200.0
    t.redraw()
    assert_eq(state.effects.val.length(), 0)
    assert_eq(state.movings.val.length(), 0)
    state.sizes = Array::make(8, 35.0)
    t.redraw()
    t.pump(ms=100)
    assert_eq(vm_top(window, state.rows.val[2]), 70.0)
    assert_eq(state.effects.val, [])
    assert_eq(state.movings.val, [])
  })
}

///|
test "v_virtual_list 动画：动画中滚动，位移按内容坐标算" {
  kit_run(motion=true, t => {
    let state = vm_state(vm_ids(10))
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => {
      vm_page(state, handle, transition=@ui.Transition::new(1000.0)).into_any()
    })
    let window = t.window()
    // 删掉第 3 项，第 4 项上移。旧画面和移动中的行都要跟着滚动。
    let removed = state.rows.val[2]
    let e = state.rows.val[3]
    state.rows.val = [
      state.rows.val[0],
      state.rows.val[1],
      e,
      state.rows.val[4],
      state.rows.val[5],
      state.rows.val[6],
      state.rows.val[7],
      state.rows.val[8],
      state.rows.val[9],
    ]
    t.redraw()
    let before = vm_top(window, e)
    // 动画中滚一点：内容往上走，这一项也跟着走
    t.scroll_at({ x: 150.0, y: 50.0, }, dy=10.0)
    let after = vm_top(window, e)
    assert_eq(vm_top(window, removed), 30.0)
    assert_true((before - after - 10.0).abs() < 1.0)
    // 动画还在走
    t.pump(ms=300.0)
    assert_true(vm_top(window, e) < after)
    t.pump_and_settle()
    assert_eq(vm_top(window, e), 30.0)
    assert_true(vm_bounds(window, removed) is None)
  })
}

///|
test "v_virtual_list 动画：滚到底再删除末行，滚动范围收回时旧画面不跳动" {
  kit_run(motion=true, t => {
    let state = vm_state(vm_ids(10))
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    handle.scroll_to_bottom()
    t.redraw()
    let last = state.rows.val[9]
    let before = state.rows.val[8]
    assert_eq(vm_top(t.window(), last), 80.0)
    state.rows.val.pop() |> ignore
    t.redraw()
    assert_eq(handle.offset(), 80.0)
    assert_eq(vm_top(t.window(), last), 80.0)
    assert_eq(vm_top(t.window(), before), 60.0)
    t.pump(ms=80)
    assert_true(
      vm_top(t.window(), before) > 60.0 && vm_top(t.window(), before) < 80.0,
    )
    t.pump_and_settle()
    assert_eq(vm_top(t.window(), before), 80.0)
    assert_true(vm_bounds(t.window(), last) is None)
    state.rows.val.clear()
    t.redraw()
    assert_eq(vm_top(t.window(), before), 80.0)
    t.pump_and_settle()
    assert_true(vm_bounds(t.window(), before) is None)
  })
}

///|
test "v_virtual_list 动画：减少动态效果时直接到位，不淡入也不滑动" {
  kit_run(t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    vm_add(state, "x")
    t.redraw()
    let x = state.rows.val[3]
    // 直接在最后的位置上，也不淡
    assert_eq(vm_top(window, x), 60.0)
    assert_true(vm_alpha(window, x) > 0.95)
    // 没有中间的过程
    for progress in state.effects.val {
      assert_true(progress < 0.02 || progress > 0.98)
    }
    assert_eq(state.movings.val.length(), 0)
  })
}

///|
test "v_virtual_list 动画：过渡有延迟时，延迟期间不逐帧重画" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => {
      let transition = @ui.Transition::new(250.0).with_delay(100.0)
      vm_page(state, handle, transition~).into_any()
    })
    vm_add(state, "x")
    t.redraw()
    let renders = state.renders.val
    // 延迟期间不重画
    for _ in 0..<5 {
      t.pump(ms=10.0)
    }
    assert_eq(state.renders.val, renders)
    // 延迟过了，开始淡入
    t.pump(ms=200.0)
    assert_true(state.renders.val > renders)
    t.pump_and_settle()
    assert_eq(vm_alpha(t.window(), state.rows.val[3]), 1.0)
  })
}

///|
test "v_virtual_list 动画：全部删光时旧项退场，重新加入又淡入" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b", "c"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    let window = t.window()
    let a = state.rows.val[0]
    // 全部删掉
    state.rows.val = []
    t.redraw()
    // 旧项还在画面上退场
    assert_true(vm_bounds(window, a) is Some(_))
    // 退完就没了
    t.pump(ms=500.0)
    assert_true(vm_bounds(window, a) is None)
    // 重新加入：又淡入
    vm_add(state, "x")
    t.redraw()
    let x = state.rows.val[0]
    t.pump(ms=75.0)
    assert_true(vm_alpha(window, x) > 0 && vm_alpha(window, x) < 1)
    t.pump(ms=500.0)
    assert_eq(vm_top(window, x), 0.0)
    assert_true(vm_alpha(window, x) > 0.95)
  })
}

///|
test "v_virtual_list 动画：进场中删除不叠乘透明度，退场中恢复同一编号也不跳变" {
  kit_run(motion=true, t => {
    let state = vm_state(["a"])
    let handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(state, handle).into_any())
    vm_add(state, "b")
    t.redraw()
    t.pump(ms=60)
    let b = state.rows.val[1]
    let alpha = () => vm_alpha(t.window(), b)
    let entering = alpha()
    assert_true(entering > 0 && entering < 1)
    state.rows.val = [state.rows.val[0]]
    t.redraw()
    assert_true((alpha() - entering).abs() < 0.001)
    t.pump(ms=30)
    let leaving = alpha()
    assert_true(leaving > 0 && leaving < entering)
    state.rows.val.push(b)
    t.redraw()
    assert_true((alpha() - leaving).abs() < 0.001)
    t.pump_and_settle()
    assert_eq(alpha(), 1.0)
  })
}

///|
test "v_virtual_list 动画：按内容定高时保留末行的退场空间，自定义效果也用于快照" {
  kit_run(motion=true, t => {
    let state = vm_state(["a", "b"])
    let handle = @kit.VirtualListHandle::new()
    let b = state.rows.val[1]
    vl_show(t, () => {
      @ui.div()
      .flex()
      .flex_col()
      .child(
        @kit.v_virtual_list(
          @ui.div().max_h(100).bg(vl_color(4000)),
          handle,
          Array::make(state.rows.val.length(), 20.0),
          (start, end) => {
            Array::makei(end - start, i => vm_row(state, start + i))
          },
          sizing=Infer,
          key=i => state.rows.val[i].id,
          effect=(item, progress) => {
            item.translate(0, (1 - progress) * -10).opacity(progress)
          },
        ),
      )
    })
    state.rows.val = [state.rows.val[0]]
    t.redraw()
    t.pump(ms=80)
    assert_eq(vl_rect(t.window(), 4000).height, 40.0)
    let y = vm_top(t.window(), b)
    assert_true(y > 10 && y < 20)
    t.pump_and_settle()
    assert_eq(vl_rect(t.window(), 4000).height, 20.0)
    assert_true(vm_bounds(t.window(), b) is None)
  })
}

///|
test "List 动画：跳过分区头尾，换位时点击跟随画面，删光后立即移除读屏节点" {
  kit_run(motion=true, t => {
    let probe = list_probe([2, 0, 1])
    let ids = [["header-0", "b"], [], ["c"]]
    let list = t
      .app()
      .new_entity(cx => @kit.ListState::new(probe, t.window(), cx))
    let progress : Array[Float] = []
    t.mount_element(() => {
      @ui.component(
        @kit.List::new(list).animate_items(
          path => ids[path.section][path.row],
          effect=(item, value) => {
            progress.push(value)
            item.opacity(value)
          },
        ),
      )
    })
    assert_eq(a11y_rows(t), [(1, "行 0-0"), (2, "行 0-1"), (3, "行 2-0")])
    ids[0] = ["b", "header-0"]
    t.redraw()
    t.tap_at(pt(100, 35))
    assert_eq(probe.confirmed, [(Some(list_path(0, 1)), false)])
    t.pump_and_settle()
    t.tap_at(pt(100, 35))
    assert_eq(probe.confirmed.last(), Some((Some(list_path(0, 0)), false)))
    probe.counts = [0, 0, 0]
    t.redraw()
    assert_eq(a11y_rows(t), [])
    t.pump(ms=80)
    assert_true(progress.any(p => p > 0 && p < 1))
    t.pump_and_settle()
    t.expect_no_semantic(@testing.by_role(List))
    progress.clear()
    probe.counts = [0, 0, 1]
    t.redraw()
    t.pump(ms=80)
    assert_true(progress.any(p => p > 0 && p < 1))
    t.pump_and_settle()
    assert_eq(a11y_rows(t), [(1, "行 2-0")])
  })
}

///|
test "List 动画：加载和关闭动画都清掉旧画面，重新启用按首帧处理" {
  kit_run(motion=true, t => {
    let probe = list_probe([1])
    let state = t
      .app()
      .new_entity(cx => @kit.ListState::new(probe, t.window(), cx))
    let enabled = Ref(true)
    let id = Ref("a")
    let calls : Array[Float] = []
    t.mount_element(() => {
      let list = @kit.List::new(state)
      if enabled.val {
        list.animate_items(_ => id.val, effect=(item, p) => {
          calls.push(p)
          item.opacity(p)
        })
        |> ignore
      }
      @ui.component(list)
    })
    id.val = "b"
    t.redraw()
    t.pump(ms=80)
    assert_true(calls.any(p => p > 0 && p < 1))
    calls.clear()
    probe.loading = true
    t.redraw()
    t.expect_none(@testing.by_text("行 0-0"))
    id.val = "c"
    probe.loading = false
    t.redraw()
    t.expect_one(@testing.by_text("行 0-0"))
    enabled.val = false
    id.val = "d"
    t.redraw()
    enabled.val = true
    t.redraw()
    t.pump_and_settle()
    assert_eq(calls, [])
  })
}

///|
test "v_virtual_list 动画：大列表每帧只处理视口附近的项" {
  kit_run(motion=true, t => {
    let small = vm_state(vm_ids(1000))
    let small_handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(small, small_handle).into_any())
    vm_reset(small)
    t.redraw()
    let small_keys = small.keys.val
    let small_items = small.items_built.val
    let small_built = small_handle.built_range()
    // 一千项的列表：一帧只构建视口附近的项
    assert_true(small_built.1 - small_built.0 <= 10)
    assert_true(small_items <= 40)
    let big = vm_state(vm_ids(100000))
    let big_handle = @kit.VirtualListHandle::new()
    t.mount_element(() => vm_page(big, big_handle).into_any())
    vm_reset(big)
    t.redraw()
    let big_built = big_handle.built_range()
    // 还是只构建视口附近的项
    assert_true(big_built.1 - big_built.0 <= 10)
    assert_true(big.items_built.val <= 40)
    // key 的调用次数跟列表长度无关
    assert_eq(big.keys.val, small_keys)
    assert_eq(big.keys.val, big_built.1 - big_built.0)
    assert_eq(big.items_built.val, small_items)
    // key 只拿到视口附近的下标
    big_handle.scroll_to(1700000)
    vm_reset(big)
    t.redraw()
    let (start, end) = big_handle.built_range()
    assert_eq(start, 85000)
    assert_eq(big.key_indices.val, Array::makei(end - start, i => start + i))
    assert_eq(big.effects.val, [])
    assert_eq(big.movings.val, [])
  })
}
