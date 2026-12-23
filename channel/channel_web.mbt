///|
/// 浏览器里没有原生宿主，请求不会发出去；调用方得到 `false` 后按“宿主不可用”处理。
fn send(
  _kind : Int32,
  _id : Int64,
  _name : String,
  _action : String,
  _data : Bytes,
) -> Bool {
  false
}

///|
fn later(f : () -> Unit) -> Unit {
  match mock_scheduler.val {
    Some(schedule) => schedule(f)
    None => f()
  }
}
