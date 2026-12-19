///|
/// 原生错误。code 供应用匹配，message 为诊断文本。
#derive(Eq, Debug)
pub(all) struct ChannelError {
  code : String
  message : String
}

///|
/// 原生宿主中的一次请求或持续订阅。调用 cancel 后不会再交付结果。
struct ChannelTask {
  id : Int64
}

///|
priv enum Pending {
  Once((Result[Bytes, ChannelError]) -> Unit)
  Stream((Result[Value, ChannelError]) -> Unit, () -> Unit)
}

///|
let next_request : Ref[Int64] = Ref(0L)

///|
let pending : Map[Int64, Pending] = Map([])

///|
let handlers : Map[String, (Bytes) -> Result[Bytes, ChannelError]] = Map([])

///|
// 与 GPUI.h、GPUIMessenger.java 约定的请求类型。结果延后到主线程交付。
#borrow(name, action, data)
extern "C" fn send_native(
  kind : Int32,
  id : Int64,
  name : String,
  action : String,
  data : Bytes,
) -> Bool = "gpui_mobile_send"

///|
fn send(
  kind : Int32,
  id : Int64,
  name : String,
  action : String,
  data : Bytes,
) -> Bool {
  (@host.IOS || @host.ANDROID || @host.OHOS) &&
  send_native(kind, id, name, action, data)
}

///|
pub fn ChannelTask::cancel(self : ChannelTask) -> Unit {
  if pending.contains(self.id) {
    pending.remove(self.id)
    match mock_requests.get(self.id) {
      Some(stop) => {
        mock_requests.remove(self.id)
        if stop is Some(cancel) {
          cancel()
        }
      }
      None => send(3, self.id, "", "", b"") |> ignore
    }
  }
}

///|
pub fn ChannelTask::is_pending(self : ChannelTask) -> Bool {
  pending.contains(self.id)
}

///|
fn register(call : Pending) -> ChannelTask {
  next_request.val += 1L
  let id = next_request.val
  pending[id] = call
  { id, }
}

///|
fn codec_error() -> ChannelError {
  { code: "invalid_message", message: "无法编码或解码通道参数", }
}

///|
fn pack(value : Value) -> Result[Bytes, ChannelError] {
  let bytes = encode_value(value) catch { _ => return Err(codec_error()) }
  Ok(bytes)
}

///|
fn unpack(bytes : Bytes) -> Result[Value, ChannelError] {
  let value = decode_value(bytes) catch { _ => return Err(codec_error()) }
  Ok(value)
}

///|
fn request(
  kind : Int32,
  name : String,
  action : String,
  payload : Result[Bytes, ChannelError],
  callback : Pending,
) -> ChannelTask {
  let task = register(callback)
  let error : ChannelError = match payload {
    Ok(bytes) => {
      if mocks.get(name) is Some(mock) {
        mock_requests[task.id] = None
        answer_mock(mock, kind, task.id, action, bytes)
        return task
      }
      if send(kind, task.id, name, action, bytes) {
        return task
      }
      { code: "unavailable", message: "未连接原生宿主", }
    }
    Err(error) => error
  }
  // 本地编码错误也不能重入调用方正在更新的实体。
  if mock_scheduler.val is Some(_) {
    mock_requests[task.id] = None
  }
  later(() => deliver(1, task.id, error.code, error.message, b""))
  task
}

///|
/// 测试替身：代替原生宿主处理某个通道。
priv enum Mock {
  Binary((Bytes) -> Result[Bytes, ChannelError])
  Method((String, Value) -> Result[Value, ChannelError])
  Stream(
    (Value, (Result[Value, ChannelError]) -> Unit, () -> Unit) -> () -> Unit,
  )
}

///|
let mocks : Map[String, Mock] = Map([])

///|
/// 尚未交付完的替身请求。事件源还需要在取消时停止订阅。
let mock_requests : Map[Int64, (() -> Unit)?] = Map([])

///|
/// 替身结果的交付方式。`testing` 设为应用的定时器，和真机一样在下一轮事件里交付。
let mock_scheduler : Ref[((() -> Unit) -> Unit)?] = Ref(None)

///|
fn later(f : () -> Unit) -> Unit {
  match mock_scheduler.val {
    Some(schedule) => schedule(f)
    None => @mobile.defer_reply(f)
  }
}

///|
fn answer_mock(
  mock : Mock,
  kind : Int32,
  id : Int64,
  action : String,
  bytes : Bytes,
) -> Unit {
  let reply = (result : Result[Bytes, ChannelError]) => {
    later(() => {
      match result {
        Ok(data) => deliver(0, id, "", "", data)
        Err(error) => deliver(1, id, error.code, error.message, b"")
      }
    })
  }
  match (mock, kind) {
    (Binary(f), 0) => reply(f(bytes))
    (Method(f), 1) => reply(unpack(bytes).bind(v => f(action, v)).bind(pack))
    (Stream(f), 2) =>
      match unpack(bytes) {
        Err(error) => reply(Err(error))
        Ok(arguments) => {
          let emit = (event : Result[Value, ChannelError]) => {
            later(() => {
              match event.bind(pack) {
                Ok(data) => deliver(2, id, "", "", data)
                Err(error) => deliver(1, id, error.code, error.message, b"")
              }
            })
          }
          let end = () => later(() => deliver(3, id, "", "", b""))
          let stop = f(arguments, emit, end)
          if pending.contains(id) {
            mock_requests[id] = Some(stop)
          }
        }
      }
    _ =>
      reply(
        Err({
          code: "invalid_message",
          message: "替身的类型和调用方式不符",
        }),
      )
  }
}

///|
/// 测试时用替身代替原生端的方法通道 `name`：替身收到方法名和参数，返回结果。替身优先
/// 于原生宿主，结果在下一轮事件里交付，时序和真机一致。
pub fn mock_method(
  name : String,
  handler : (String, Value) -> Result[Value, ChannelError],
) -> Unit {
  mocks[name] = Method(handler)
}

///|
/// 测试时用替身代替原生端的消息通道 `name`（`MessageChannel::send`）。
pub fn mock_message(
  name : String,
  handler : (Value) -> Result[Value, ChannelError],
) -> Unit {
  mocks[name] = Binary(data => unpack(data).bind(handler).bind(pack))
}

///|
/// 测试时用替身代替原生端的二进制通道 `name`（`send_binary`）。
pub fn mock_binary(
  name : String,
  handler : (Bytes) -> Result[Bytes, ChannelError],
) -> Unit {
  mocks[name] = Binary(handler)
}

///|
/// 测试时用替身代替原生端的事件源 `name`。替身收到参数、发事件的函数和结束函数，返回
/// 取消订阅时调用的函数。
pub fn mock_stream(
  name : String,
  handler : (Value, (Result[Value, ChannelError]) -> Unit, () -> Unit) -> () -> Unit,
) -> Unit {
  mocks[name] = Stream(handler)
}

///|
/// 移除通道 `name` 的替身。
pub fn unmock(name : String) -> Unit {
  mocks.remove(name)
}

///|
/// 移除全部替身。`testing` 在每个测试结束时调用。
pub fn clear_mocks() -> Unit {
  mocks.clear()
  // cancel 会移除请求，也可能触发用户的取消回调。
  for id in mock_requests.keys().to_array() {
    let task : ChannelTask = { id, }
    task.cancel()
  }
}

///|
/// 由 `testing` 设置替身结果的交付方式，None 恢复默认。
#doc(hidden)
pub fn set_mock_scheduler(schedule : ((() -> Unit) -> Unit)?) -> Unit {
  mock_scheduler.val = schedule
}

///|
/// 原始二进制请求。大块原生资源可改用 Buffer 句柄。
pub fn send_binary(
  name : String,
  data : Bytes,
  reply : (Result[Bytes, ChannelError]) -> Unit,
) -> ChannelTask {
  request(0, name, "", Ok(data), Once(reply))
}

///|
/// 处理从原生端发来的二进制消息，传 None 注销。处理函数在主线程执行。
pub fn set_binary_handler(
  name : String,
  handler : ((Bytes) -> Result[Bytes, ChannelError])?,
) -> Unit {
  match handler {
    None => handlers.remove(name)
    Some(f) => handlers[name] = f
  }
}

///|
/// 按名称调用原生端注册的方法。
pub(all) struct MethodChannel(String)

///|
pub fn MethodChannel::invoke(
  self : MethodChannel,
  action : String,
  arguments~ : Value = Null,
  reply : (Result[Value, ChannelError]) -> Unit,
) -> ChannelTask {
  request(
    1,
    self.0,
    action,
    pack(arguments),
    Once(result => reply(result.bind(unpack))),
  )
}

///|
/// 结构化双向消息。每个名称对应一个二进制处理函数。
pub(all) struct MessageChannel(String)

///|
pub fn MessageChannel::send(
  self : MessageChannel,
  value : Value,
  reply : (Result[Value, ChannelError]) -> Unit,
) -> ChannelTask {
  request(
    0,
    self.0,
    "",
    pack(value),
    Once(result => reply(result.bind(unpack))),
  )
}

///|
pub fn MessageChannel::set_handler(
  self : MessageChannel,
  handler : ((Value) -> Result[Value, ChannelError])?,
) -> Unit {
  match handler {
    None => set_binary_handler(self.0, None)
    Some(f) =>
      set_binary_handler(self.0, Some(data => unpack(data).bind(f).bind(pack)))
  }
}

///|
/// 订阅原生事件源。发生错误、正常结束或取消时释放订阅。
pub(all) struct EventChannel(String)

///|
pub fn EventChannel::listen(
  self : EventChannel,
  arguments~ : Value = Null,
  on_end~ : () -> Unit = () => (),
  on_event : (Result[Value, ChannelError]) -> Unit,
) -> ChannelTask {
  request(2, self.0, "", pack(arguments), Stream(on_event, on_end))
}

///|
fn incoming(name : String, payload : Bytes) -> Result[Bytes, ChannelError] {
  match handlers.get(name) {
    Some(f) => f(payload)
    None => Err({ code: "not_implemented", message: name, })
  }
}

///|
// GPUI.h 中的 GPUIDelivery。先移除已完成的请求，再调用用户代码。
#doc(hidden)
pub fn deliver(
  kind : Int32,
  id : Int64,
  name : String,
  message : String,
  payload : Bytes,
) -> Unit {
  if kind == 4 {
    match incoming(name, payload) {
      Ok(data) => send(4, id, "", "", data) |> ignore
      Err(error) => send(5, id, error.code, error.message, b"") |> ignore
    }
    return
  }
  guard pending.get(id) is Some(call) else { return }
  match call {
    Once(reply) => {
      pending.remove(id)
      mock_requests.remove(id)
      if kind == 0 {
        reply(Ok(payload))
      } else {
        reply(Err({ code: name, message, }))
      }
    }
    Stream(on_event, on_end) =>
      if kind == 2 {
        let event = unpack(payload)
        if event is Err(_) {
          let task : ChannelTask = { id, }
          task.cancel()
        }
        on_event(event)
      } else {
        pending.remove(id)
        mock_requests.remove(id)
        if kind == 3 {
          on_end()
        } else {
          on_event(Err({ code: name, message, }))
        }
      }
  }
}
