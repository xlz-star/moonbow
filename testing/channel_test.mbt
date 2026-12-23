///|
/// 调用方法通道，把结果记成文字：`ok:...` 或 `err:<code>`。
fn invoke_log(
  log : Array[String],
  name : String,
  action : String,
  arguments~ : @channel.Value = Null,
) -> @channel.ChannelTask {
  @channel.MethodChannel(name).invoke(action, arguments~, result => {
    log.push(
      match result {
        Ok(@channel.String(text)) => "ok:\{text}"
        Ok(_) => "ok:?"
        Err(error) => "err:\{error.code}"
      },
    )
  })
}

///|
test "方法通道替身：回复像真机一样延后到下一轮；未登记的通道同样延后返回 unavailable" {
  @testing.run(t => {
    let log : Array[String] = []
    @channel.mock_method("demo/echo", (action, value) => {
      match value {
        @channel.String(text) => Ok(@channel.String("\{action}:\{text}"))
        _ => Err({ code: "invalid_type", message: "", })
      }
    })
    invoke_log(log, "demo/echo", "say", arguments=String("hi")) |> ignore
    invoke_log(log, "demo/none", "say") |> ignore
    invoke_log(log, "demo/echo", "say", arguments=Int(1L)) |> ignore
    // 同一轮里谁也没有收到回复
    assert_eq(log, [])
    t.pump()
    // 按调用的先后交付
    assert_eq(log, ["ok:say:hi", "err:unavailable", "err:invalid_type"])
    // 回复里再发起的调用留到下一轮
    invoke_log(log, "demo/echo", "again", arguments=String("x")) |> ignore
    log.clear()
    @channel.MethodChannel("demo/echo").invoke("chain", arguments=String("a"), _ => {
      invoke_log(log, "demo/echo", "second", arguments=String("b")) |> ignore
    })
    |> ignore
    t.run_until_parked()
    assert_eq(log, ["ok:again:x", "ok:second:b"])
  })
}

///|
test "方法通道替身：取消后不再交付，已移除的替身回到 unavailable" {
  @testing.run(t => {
    let log : Array[String] = []
    @channel.mock_method("demo/echo", (_, value) => Ok(value))
    let cancelled = invoke_log(
      log,
      "demo/echo",
      "say",
      arguments=String("lost"),
    )
    assert_true(cancelled.is_pending())
    cancelled.cancel()
    assert_false(cancelled.is_pending())
    invoke_log(log, "demo/echo", "say", arguments=String("kept")) |> ignore
    @channel.unmock("demo/echo")
    invoke_log(log, "demo/echo", "say", arguments=String("late")) |> ignore
    t.pump()
    // 取消的那个没有回复；其余按调用时有没有替身决定
    assert_eq(log, ["ok:kept", "err:unavailable"])
  })
}

///|
test "事件通道由测试推送：事件延后交付，可推错误和结束，取消订阅后不再收到" {
  @testing.run(t => {
    let source = @channel.mock_events("demo/ticks")
    let events : Array[String] = []
    let record = (tag : String) => {
      (result : Result[@channel.Value, @channel.ChannelError]) => {
        events.push(
          match result {
            Ok(@channel.Int(n)) => "\{tag}:\{n}"
            Ok(_) => "\{tag}:?"
            Err(error) => "\{tag}!\{error.code}"
          },
        )
      }
    }
    let first = @channel.EventChannel("demo/ticks").listen(
      arguments=String("a"),
      on_end=() => events.push("a:end"),
      record("a"),
    )
    @channel.EventChannel("demo/ticks").listen(
      arguments=String("b"),
      on_end=() => events.push("b:end"),
      record("b"),
    )
    |> ignore
    assert_eq(source.subscriptions(), [String("a"), String("b")])
    source.push(Int(1L))
    // 同一轮里订阅者还没有收到
    assert_eq(events, [])
    t.pump()
    assert_eq(events, ["a:1", "b:1"])
    // 取消订阅立即生效：之后推的事件只有 b 收到，已经在路上的也被丢弃
    source.push(Int(2L))
    first.cancel()
    assert_eq(source.subscriptions(), [String("b")])
    source.push(Int(3L))
    t.pump()
    assert_eq(events, ["a:1", "b:1", "b:2", "b:3"])
    // 错误结束订阅：收到 Err，没有结束通知，之后的事件不再交付
    source.push_error("boom", message="坏了")
    source.push(Int(4L))
    t.pump()
    assert_eq(events.length(), 5)
    assert_eq(events[4], "b!boom")
    assert_eq(source.subscriptions(), [])
    // 正常结束：只调用 on_end
    let third = @channel.EventChannel("demo/ticks").listen(
      on_end=() => events.push("c:end"),
      record("c"),
    )
    source.push(Int(5L))
    source.finish()
    t.pump()
    assert_eq(events[5:].to_owned(), ["c:5", "c:end"])
    assert_false(third.is_pending())
    assert_eq(source.subscriptions(), [])
  })
}

///|
test "事件通道由测试推送：没有订阅者时推出的事件丢弃，订阅的参数可查" {
  @testing.run(t => {
    let source = @channel.mock_events("demo/feed")
    source.push(Int(1L))
    let seen : Array[Int64] = []
    @channel.EventChannel("demo/feed").listen(
      arguments=@channel.Map({ "since": Int(7L) }),
      result => if result is Ok(@channel.Int(n)) { seen.push(n) },
    )
    |> ignore
    assert_eq(source.subscriptions(), [@channel.Map({ "since": Int(7L) })])
    t.pump()
    assert_eq(seen, [])
    source.push(Int(2L))
    t.pump()
    assert_eq(seen, [2L])
  })
}

///|
test "测试之间不串：替身、事件源和没交付的请求都随测试结束清掉" {
  let source : Ref[@channel.MockEvents?] = Ref(None)
  let stray : Ref[Int32] = Ref(0)
  // 第一个测试登记替身后失败退出，请求没来得及交付
  let failure = raised(() => {
    @testing.run(_ => {
      @channel.mock_method("demo/echo", (_, value) => Ok(value))
      source.val = Some(@channel.mock_events("demo/ticks"))
      @channel.MethodChannel("demo/echo").invoke("say", _ => stray.val += 1)
      |> ignore
      @channel.EventChannel("demo/ticks").listen(result => {
        if result is Ok(_) {
          stray.val += 1
        }
      })
      |> ignore
      source.val.unwrap().push(Int(1L))
      fail("故意失败")
    })
  })
  assert_true(failure is Some(_))
  assert_eq(source.val.unwrap().subscriptions(), [])
  // 第二个测试里，上一个测试的替身不存在，上一个测试的回复和事件也不会交付
  @testing.run(t => {
    let log : Array[String] = []
    invoke_log(log, "demo/echo", "say") |> ignore
    @channel.EventChannel("demo/ticks").listen(result => {
      if result is Ok(_) {
        stray.val += 1
      }
    })
    |> ignore
    t.pump()
    assert_eq(log, ["err:unavailable"])
    assert_eq(stray.val, 0)
    // 这个测试的订阅不属于上一个测试留下的事件源
    assert_eq(source.val.unwrap().subscriptions(), [])
  })
  // 测试结束后事件源和替身都已移除
  let log : Array[String] = []
  invoke_log(log, "demo/echo", "say") |> ignore
  assert_eq(log, ["err:unavailable"])
}
