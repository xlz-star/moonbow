///|
/// 测试任务：等 `delay_ms` 毫秒，结果是 `value * 2`（见 `background.c`）。
extern "C" fn test_job(value : Int32, delay_ms : Int32) -> @background.Job = "gpui_bg_test_job_new"

///|
#borrow(job)
extern "C" fn test_result(job : @background.Job) -> Int32 = "gpui_bg_test_job_result"

///|
/// 测试任务被释放（destroy）的累计次数。
extern "C" fn destroyed() -> Int32 = "gpui_bg_test_destroyed_count"

///|
extern "C" fn worker_count() -> Int32 = "gpui_bg_worker_count"

///|
fn elapsed_ms(start : @bench.Timestamp) -> Double {
  @bench.monotonic_clock_end(start) / 1000.0
}

///|
/// 忙等到 `cond` 成立，超过 5 秒判定失败。
fn wait_until(cond : () -> Bool) -> Unit {
  let start = @bench.monotonic_clock_start()
  while !cond() {
    if elapsed_ms(start) > 5000.0 {
      abort("等待超时")
    }
  }
}

///|
test "完成的任务和编号对应，结果正确；取完后 wait_next 返回 None" {
  let executor = @background.Executor::new()
  let expected : Map[@background.TaskId, Int32] = Map([])
  for i in 0..<20 {
    expected.set(executor.spawn(test_job(i, 0)), i * 2)
  }
  let mut received = 0
  while executor.wait_next() is Some((id, job)) {
    assert_eq(expected.get(id), Some(test_result(job)))
    received += 1
  }
  assert_eq(received, 20)
  assert_eq(executor.outstanding(), 0)
  assert_true(executor.try_next() is None)
}

///|
test "多个工作线程同时执行任务" {
  let workers = worker_count()
  guard workers >= 2 else { return }
  let executor = @background.Executor::new()
  let start = @bench.monotonic_clock_start()
  for _ in 0..<workers {
    executor.spawn(test_job(1, 150)) |> ignore
  }
  while executor.wait_next() is Some(_) {

  }
  // 依次执行至少要 150 * workers >= 300 ms
  let ms = elapsed_ms(start)
  assert_true(ms < 270.0, msg="\{workers} 个 150 ms 的任务用了 \{ms} ms")
}

///|
test "取消：排队中的立即释放，执行中的跑完后释放，都不交回；之后的任务照常执行" {
  let executor = @background.Executor::new()
  let before = destroyed()
  let running = []
  // 先占满所有工作线程，后面的任务只能排队
  for _ in 0..<worker_count() {
    running.push(executor.spawn(test_job(0, 100)))
  }
  let queued = executor.spawn(test_job(7, 0))
  executor.cancel(queued)
  assert_eq(destroyed() - before, 1)
  for task in running {
    executor.cancel(task)
  }
  assert_eq(executor.outstanding(), 0)
  assert_true(executor.wait_next() is None)
  wait_until(() => destroyed() - before == 1 + running.length())
  let next = executor.spawn(test_job(21, 0))
  match executor.wait_next() {
    Some((id, job)) => {
      assert_eq(id, next)
      assert_eq(test_result(job), 42)
    }
    None => fail("没有交回任务")
  }
}

///|
test "已完成、还没取走的任务可以取消，随即释放" {
  let executor = @background.Executor::new()
  let before = destroyed()
  let task = executor.spawn(test_job(1, 0))
  wait_until(() => executor.outstanding() == 0)
  executor.cancel(task)
  assert_eq(destroyed() - before, 1)
  assert_true(executor.try_next() is None)
}

///|
test "两个 Executor 共用工作线程，各自只取回自己的任务" {
  let first = @background.Executor::new()
  let second = @background.Executor::new()
  let one = first.spawn(test_job(1, 20))
  let two = second.spawn(test_job(2, 0))
  match first.wait_next() {
    Some((id, job)) => {
      assert_eq(id, one)
      assert_eq(test_result(job), 2)
    }
    None => fail("第一个 Executor 没有交回任务")
  }
  assert_true(first.wait_next() is None)
  match second.wait_next() {
    Some((id, job)) => {
      assert_eq(id, two)
      assert_eq(test_result(job), 4)
    }
    None => fail("第二个 Executor 没有交回任务")
  }
}

///|
fn spawn_and_drop(count : Int32) -> Unit {
  let executor = @background.Executor::new()
  for i in 0..<count {
    executor.spawn(test_job(i, 20)) |> ignore
  }
}

///|
test "Executor 释放后，排队中和执行中的任务都被丢弃并释放" {
  let before = destroyed()
  let count = worker_count() + 3
  spawn_and_drop(count)
  wait_until(() => destroyed() - before == count)
}

///|
test "任务对象释放时释放 C 数据：没提交的，以及交回之后的" {
  let before = destroyed()
  test_job(1, 0) |> ignore
  assert_eq(destroyed() - before, 1)
  let executor = @background.Executor::new()
  executor.spawn(test_job(2, 0)) |> ignore
  guard executor.wait_next() is Some((_, job)) else {
    fail("没有交回任务")
  }
  assert_eq(test_result(job), 4)
  assert_eq(destroyed() - before, 1)
  ignore(job)
  wait_until(() => destroyed() - before == 2)
}

///|
test "run_now 在当前线程上执行" {
  let job = test_job(21, 0)
  job.run_now()
  assert_eq(test_result(job), 42)
}

///|
test "压力：两个 Executor 交替提交大量任务，结果都正确" {
  let first = @background.Executor::new()
  let second = @background.Executor::new()
  let expected : Map[@background.TaskId, Int32] = Map([])
  let expected_second : Map[@background.TaskId, Int32] = Map([])
  for i in 0..<500 {
    if i % 2 == 0 {
      expected.set(first.spawn(test_job(i, 0)), i * 2)
    } else {
      expected_second.set(second.spawn(test_job(i, 0)), i * 2)
    }
  }
  let mut received = 0
  while first.wait_next() is Some((id, job)) {
    assert_eq(expected.get(id), Some(test_result(job)))
    received += 1
  }
  while second.wait_next() is Some((id, job)) {
    assert_eq(expected_second.get(id), Some(test_result(job)))
    received += 1
  }
  assert_eq(received, 500)
}

///|
fn deterministic_order(seed : UInt64) -> Array[Int32] {
  let executor = @background.Executor::deterministic(seed)
  for i in 0..<8 {
    executor.spawn(test_job(i, 0)) |> ignore
  }
  let order = []
  while executor.try_next() is Some((_, job)) {
    order.push(test_result(job) / 2)
  }
  order
}

///|
test "确定性执行器：同一个种子完成顺序相同，换种子顺序会变，任务在调用线程上执行" {
  let first = deterministic_order(7UL)
  assert_eq(first.length(), 8)
  assert_eq(deterministic_order(7UL), first)
  let mut differs = false
  for seed in 0UL..<20UL {
    if deterministic_order(seed) != first {
      differs = true
    }
  }
  assert_true(differs)
  let sorted = first.copy()
  sorted.sort()
  assert_eq(sorted, [0, 1, 2, 3, 4, 5, 6, 7])
}

///|
test "确定性执行器：取消的任务不执行，outstanding 只算排队中的任务" {
  let executor = @background.Executor::deterministic(1UL)
  let keep = executor.spawn(test_job(3, 0))
  let dropped = executor.spawn(test_job(4, 0))
  assert_eq(executor.outstanding(), 2)
  executor.cancel(dropped)
  assert_eq(executor.outstanding(), 1)
  guard executor.wait_next() is Some((id, job)) else {
    fail("没有交回任务")
  }
  assert_eq(id, keep)
  assert_eq(test_result(job), 6)
  assert_true(executor.wait_next() is None)
  assert_eq(executor.outstanding(), 0)
}
