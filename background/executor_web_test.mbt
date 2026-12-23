///|
test "同步任务按提交顺序在取回时执行，取完后返回 None" {
  let executor = @background.Executor::new()
  let log : Array[Int32] = []
  let a = executor.spawn(@background.Job::new(() => log.push(1)))
  let b = executor.spawn(@background.Job::new(() => log.push(2)))
  assert_eq(log, [])
  assert_eq(executor.outstanding(), 2)
  let (first, _) = executor.try_next().unwrap()
  assert_eq(first, a)
  assert_eq(log, [1])
  let (second, _) = executor.wait_next().unwrap()
  assert_eq(second, b)
  assert_eq(log, [1, 2])
  assert_true(executor.try_next() is None)
  assert_true(executor.wait_next() is None)
}

///|
test "等待宿主完成的任务在 finish 之前不交回，且不挡住后面已就绪的任务" {
  let executor = @background.Executor::new()
  let pending = @background.Job::deferred()
  let a = executor.spawn(pending)
  let b = executor.spawn(@background.Job::new(() => ()))
  let (id, _) = executor.try_next().unwrap()
  assert_eq(id, b)
  assert_true(executor.try_next() is None)
  assert_eq(executor.outstanding(), 1)
  pending.finish()
  let (id, job) = executor.try_next().unwrap()
  assert_eq(id, a)
  assert_eq(job.id(), pending.id())
  assert_eq(executor.outstanding(), 0)
}

///|
test "取消的任务不执行也不交回" {
  let executor = @background.Executor::new()
  let ran = Ref(false)
  let task = executor.spawn(@background.Job::new(() => ran.val = true))
  executor.cancel(task)
  assert_true(executor.try_next() is None)
  assert_false(ran.val)
}

///|
test "确定性执行器：同一个 seed 的完成顺序可重现，不同 seed 能换顺序" {
  fn order(seed : UInt64) -> Array[Int32] {
    let executor = @background.Executor::deterministic(seed)
    let log = []
    for i in 0..<8 {
      executor.spawn(@background.Job::new(() => log.push(i))) |> ignore
    }
    while executor.try_next() is Some(_) {

    }
    log
  }

  assert_eq(order(7UL), order(7UL))
  assert_eq(order(7UL).length(), 8)
  assert_true(order(1UL) != order(2UL) || order(2UL) != order(3UL))
}

///|
test "消息流按推送顺序交付，结束后一直返回结束码" {
  let stream = @background.Stream::new()
  assert_true(stream.try_recv() is None)
  stream.push(b"a")
  stream.push(b"b")
  stream.finish(3)
  stream.push(b"late")
  assert_eq(stream.try_recv(), Some(Message(b"a")))
  assert_eq(stream.wait_recv(), Message(b"b"))
  assert_eq(stream.try_recv(), Some(Finished(3)))
  assert_eq(stream.wait_recv(), Finished(3))
}
