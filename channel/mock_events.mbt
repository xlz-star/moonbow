///|
/// 测试里由测试自己推送事件的事件源，见 `mock_events`。
pub struct MockEvents {
  priv subscribers : Array[MockSubscriber]
  priv mut next_id : Int32
}

///|
priv struct MockSubscriber {
  id : Int32
  arguments : Value
  emit : (Result[Value, ChannelError]) -> Unit
  end : () -> Unit
}

///|
/// 测试时用事件源代替原生端的事件通道 `name`（`EventChannel::listen`）：被测代码
/// 订阅后，测试调用 `push` 推事件、`finish` 结束、`push_error` 报错。和真机一样，
/// 事件在下一轮事件里交付（`pump`、`run_until_parked`）；没有订阅者时推出的事件
/// 直接丢弃。需要自己决定每次订阅怎么应答时用 `mock_stream`。
///
/// 事件经过和真机相同的编码，带不进通道的值会按 `invalid_message` 报给订阅者。
/// 订阅者调用 `ChannelTask::cancel` 后立即从 `subscriptions` 里消失，之后推的事件
/// 不再交付给它。`testing` 在每个测试结束时移除事件源。
pub fn mock_events(name : String) -> MockEvents {
  let source : MockEvents = { subscribers: [], next_id: 0, }
  mock_stream(name, (arguments, emit, end) => {
    let id = source.next_id
    source.next_id += 1
    source.subscribers.push({ id, arguments, emit, end, })
    () => source.subscribers.retain(s => s.id != id)
  })
  source
}

///|
/// 给当前所有订阅者推一个事件。
pub fn MockEvents::push(self : MockEvents, value : Value) -> Unit {
  for s in self.subscribers.copy() {
    (s.emit)(Ok(value))
  }
}

///|
/// 给当前所有订阅者推一个错误。错误结束订阅：订阅者收到 `Err` 之后不再有事件，
/// 也不会再收到结束通知。
pub fn MockEvents::push_error(
  self : MockEvents,
  code : String,
  message~ : String = "",
) -> Unit {
  let subscribers = self.subscribers.copy()
  self.subscribers.clear()
  for s in subscribers {
    (s.emit)(Err({ code, message, }))
  }
}

///|
/// 结束当前所有订阅：订阅者的 `on_end` 在下一轮事件里被调用。
pub fn MockEvents::finish(self : MockEvents) -> Unit {
  let subscribers = self.subscribers.copy()
  self.subscribers.clear()
  for s in subscribers {
    (s.end)()
  }
}

///|
/// 现在还在订阅的每个订阅者订阅时给的参数（`EventChannel::listen` 的
/// `arguments`），按订阅的先后。长度就是订阅者个数；页面离开后应当取消订阅，
/// 用它断言。
pub fn MockEvents::subscriptions(self : MockEvents) -> Array[Value] {
  self.subscribers.map(s => s.arguments)
}
