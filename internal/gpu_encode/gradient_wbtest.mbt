///|
test "每个图元和它的色标都在同一个 64 槽的块里，相邻图元共用色标，补齐的空槽不被当成图元" {
  let stops = (n : Int32) => {
    Array::makei(n, i => {
      @scene.linear_color_stop(@scene.rgb(0xFFFFFFU), Float::from_int(i))
    })
  }
  let shared = stops(20)
  let scene = @scene.Scene::new()
  let bounds = @scene.Bounds::new(0.0, 0.0, 10.0, 10.0)
  let count = 300
  for i in 0..<count {
    // 有的共用、有的自带，长短不一，最长的占 32 个槽
    let own = if i % 3 == 0 { stops(3 + i * 7 % 254) } else { shared }
    scene.insert_quad(
      @scene.Quad::new(bounds, background=@scene.radial_gradient(own)),
    )
  }
  let plan = GradientPlan::new()
  plan.prepare(scene)
  let slots = plan.quads
  let out = InstanceData::new(0)
  out.reset(slots.count(), GRADIENT_STRIDE)
  encode_gradient_quads(out, slots, scene.gradient_quads())
  assert_eq(out.pos, slots.count() * 64)
  let mut heads = 0
  let mut stop_slots_used = 0
  for slot in 0..<slots.count() {
    guard out.data[slot * 64 + 63] == 1.0 else {
      stop_slots_used += 1
      continue
    }
    let (first, len) = slots.range(heads, 1)
    assert_eq(slot, first + len - 1)
    let base = slot + out.data[slot * 64 + 32].to_int()
    let n = out.data[slot * 64 + 33].to_int()
    assert_eq(base / 64, slot / 64)
    assert_eq((base + (n - 1) / 8) / 64, slot / 64)
    // 色标的位置依次是 0、1、2…
    for k in 0..<n {
      let at = (base + k / 8) * 64 + k % 8 * 8 + 4
      assert_eq(out.data[at], Float::from_int(k))
    }
    heads += 1
  }
  assert_eq(heads, count)
  assert_true(slots.count() < count + stop_slots_used + 1)
  // 清空以后不占槽
  scene.clear()
  plan.prepare(scene)
  assert_eq(plan.quads.count(), 0)
  assert_eq(plan.sprites.count(), 0)
}
