///|
/// 假的渲染器：编号，和有没有释放过。
priv struct Fake {
  id : Int32
  mut released : Bool
}

///|
/// 假的宿主：时钟由测试拨动，`broken` 为真时创建失败。
priv struct Rig {
  mut now : Double
  mut broken : Bool
  /// 每次尝试创建的时间
  created_at : Array[Double]
  errors : Array[String]
  fakes : Array[Fake]
}

///|
fn rig() -> (Rig, @recovery.Slot[Fake]) {
  let rig : Rig = {
    now: 0.0,
    broken: false,
    created_at: [],
    errors: [],
    fakes: [],
  }
  let slot : @recovery.Slot[Fake] = @recovery.Slot::new(
    clock=() => rig.now,
    release=fake => {
      // 每个渲染器只释放一次
      if fake.released {
        abort("重复释放")
      }
      fake.released = true
    },
    on_error=message => rig.errors.push(message),
  )
  (rig, slot)
}

///|
fn Rig::create(self : Rig) -> Fake raise {
  self.created_at.push(self.now)
  if self.broken {
    fail("创建失败")
  }
  let fake : Fake = { id: self.fakes.length(), released: false, }
  self.fakes.push(fake)
  fake
}

///|
/// 宿主画一帧：没有渲染器就建一个，再呈现。
fn Rig::frame(
  self : Rig,
  slot : @recovery.Slot[Fake],
  draw : (Fake, Bool) -> Unit raise,
) -> Bool {
  slot.acquire(() => self.create()) && slot.present(draw)
}

///|
test "呈现失败一次：释放旧的，下一帧立即换新的，不打扰应用" {
  let (rig, slot) = rig()
  assert_true(rig.frame(slot, (_, recovering) => assert_false(recovering)))
  assert_false(rig.frame(slot, (_, _) => fail("设备丢失")))
  assert_true(rig.fakes[0].released)
  assert_eq(slot.retry_in(), Some(0.0))
  assert_false(slot.is_waiting())
  // 出错之后的第一帧要确认 GPU 真的画完了
  assert_true(
    rig.frame(slot, (fake, recovering) => {
      assert_eq(fake.id, 1)
      assert_true(recovering)
    }),
  )
  assert_eq(slot.retry_in(), None)
  assert_true(rig.frame(slot, (_, recovering) => assert_false(recovering)))
  assert_eq(rig.errors, [])
}

///|
test "连续失败：立即、250 毫秒、1 秒，之后每 4 秒试一次，只报一次错" {
  let (rig, slot) = rig()
  assert_true(rig.frame(slot, (_, _) => ()))
  rig.broken = true
  rig.now = 1000.0
  assert_false(rig.frame(slot, (_, _) => fail("设备丢失")))
  assert_eq(rig.errors, [])
  // 逐毫秒推进，每毫秒都有事件把宿主唤醒
  while rig.now < 16000.0 {
    if slot.retry_in() is Some(ms) && ms > 0.0 {
      assert_true(slot.is_waiting())
    }
    assert_false(rig.frame(slot, (_, _) => ()))
    // 立即重建也失败之后才报错，并且只报这一次
    assert_eq(rig.errors.length(), 1)
    rig.now += 1.0
  }
  assert_eq(rig.created_at, [
    0.0, 1000.0, 1250.0, 2250.0, 6250.0, 10250.0, 14250.0,
  ])
  assert_true(rig.errors[0].contains("创建失败"))
}

///|
test "恢复之后重新计数：下一轮失败又从立即重建开始，也会再报一次" {
  let (rig, slot) = rig()
  for round in 1..<=2 {
    rig.broken = true
    assert_false(rig.frame(slot, (_, _) => ()))
    assert_eq(slot.retry_in(), Some(0.0))
    assert_false(rig.frame(slot, (_, _) => ()))
    assert_eq(slot.retry_in(), Some(250.0))
    assert_eq(rig.errors.length(), round)
    rig.broken = false
    rig.now += 250.0
    assert_true(rig.frame(slot, (_, _) => ()))
    slot.release()
  }
}

///|
test "重建成功但第一帧又失败，仍算同一轮，间隔继续拉长" {
  let (rig, slot) = rig()
  assert_true(rig.frame(slot, (_, _) => ()))
  let delays = []
  for _ in 0..<5 {
    assert_false(rig.frame(slot, (_, _) => fail("设备丢失")))
    let wait = slot.retry_in().unwrap()
    delays.push(wait)
    rig.now += wait
  }
  assert_eq(delays, [0.0, 250.0, 1000.0, 4000.0, 4000.0])
  assert_eq(rig.errors.length(), 1)
  assert_true(rig.fakes.iter().all(fake => fake.released))
}

///|
test "改尺寸、查询上一帧出错和呈现出错一样处理；正常返回结果" {
  let (rig, slot) = rig()
  assert_eq(slot.attempt(fake => fake.id), None)
  assert_true(slot.acquire(() => rig.create()))
  assert_eq(slot.attempt(fake => fake.id), Some(0))
  let failed : Int32? = slot.attempt(_ => fail("改尺寸失败"))
  assert_eq(failed, None)
  assert_true(rig.fakes[0].released)
  assert_false(slot.is_ready())
  assert_eq(slot.retry_in(), Some(0.0))
}

///|
test "主动释放不算失败；换了窗口立即重建，不等上一个窗口的间隔" {
  let (rig, slot) = rig()
  assert_true(rig.frame(slot, (_, _) => ()))
  slot.release()
  assert_true(rig.fakes[0].released)
  assert_eq(slot.retry_in(), None)
  rig.broken = true
  for _ in 0..<2 {
    assert_false(rig.frame(slot, (_, _) => ()))
  }
  assert_true(slot.is_waiting())
  slot.release()
  slot.reset()
  rig.broken = false
  assert_true(rig.frame(slot, (_, _) => ()))
}

///|
test "系统时间往回调时不会等上几个小时" {
  let backoff = @recovery.Backoff::new()
  backoff.fail(1.0e9) |> ignore
  assert_true(backoff.fail(1.0e9))
  assert_eq(backoff.remaining(1.0e9 + 100.0), 150.0)
  assert_eq(backoff.remaining(1.0e9 - 3600000.0), 0.0)
}
