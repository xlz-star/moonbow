///|
fn mount_worker_demo(t : @testing.Tester) -> @ui.Entity[WorkerDemo] {
  let demo = t
    .app()
    .new_entity(cx => WorkerDemo::new(cx, limit=10000, rows=200))
  t.mount(_ => @kit.Root::from_view(demo)) |> ignore
  demo
}

///|
test "后台计算：显示结果，崩溃之后还能再算，取消后不再更新" {
  @testing.run(height=1000.0, setup=app => @kit.setup(app), t => {
    t.serve_workers(register_workers, latency=100.0)
    mount_worker_demo(t) |> ignore
    t.redraw()
    t.tap(@testing.by_id("worker-start"))
    t.pump(ms=50.0)
    t.expect_one(@testing.by_text("正在计算"))
    t.pump(ms=60.0)
    t.expect_one(
      @testing.by_text("10000 以内有 1229 个质数，用了 0.1 秒"),
    )
    t.tap(@testing.by_id("worker-start"))
    t.pump(ms=50.0)
    t.crash_workers()
    t.redraw()
    t.expect_one(@testing.by_text("工作端崩溃：模拟的崩溃"))
    t.tap(@testing.by_id("worker-start"))
    t.pump(ms=50.0)
    t.tap(@testing.by_id("worker-cancel"))
    t.pump(ms=200.0)
    t.expect_one(@testing.by_text("在 0% 时取消"))
  })
}

///|
test "后台解析：列表按需取文字，搜索用工作端里留着的数据" {
  @testing.run(height=1000.0, setup=app => @kit.setup(app), t => {
    t.serve_workers(register_workers)
    let demo = mount_worker_demo(t)
    t.redraw()
    t.tap(@testing.by_id("worker-parse"))
    t.pump(ms=20.0)
    t.redraw()
    t.expect_one(@testing.by_text("200 条记录"))
    assert_true(t.exists(@testing.by_text("林小满")))
    let query = t.read(demo).query
    t.update(query, (input, cx) => input.set_text("上海", cx))
    t.pump(ms=20.0)
    t.redraw()
    t.expect_one(@testing.by_text("40 条记录"))
    t.allow_pending()
  })
}
