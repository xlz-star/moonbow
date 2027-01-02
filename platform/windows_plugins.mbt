// Windows 桌面插件宿主与 @channel 的桥。宿主本身在 platform/windows_plugins.c 和
// windows_plugins.h.inc；这里只在 UI 主线程初始化/取走交付队列，并在下一轮事件循环调用
// @channel.deliver。没有 Windows 插件时宿主不启用，@channel 保持 unavailable。

///|
extern "C" fn plugins_init() -> Int32 = "gpui_windows_plugins_init"

///|
extern "C" fn plugins_shutdown() = "gpui_windows_plugins_shutdown"

///|
extern "C" fn plugins_next() -> Bytes = "gpui_windows_plugins_next"

///|
let windows_plugins_started : Ref[Bool] = Ref(false)

///|
let windows_plugins_enabled : Ref[Bool] = Ref(false)

///|
fn record_u32(record : Bytes, offset : Int32) -> Int32 {
  record[offset].to_int() |
  (record[offset + 1].to_int() << 8) |
  (record[offset + 2].to_int() << 16) |
  (record[offset + 3].to_int() << 24)
}

///|
fn record_u64(record : Bytes, offset : Int32) -> Int64 {
  let mut value = 0UL
  for i in 0..<8 {
    value = value | (record[offset + i].to_uint64() << (i * 8))
  }
  value.reinterpret_as_int64()
}

///|
/// 解一条宿主交付记录：
/// kind i32 | id i64 | name_len i32 | message_len i32 | payload_len i32 | name | message | payload
/// 都是小端。损坏或长度不符时返回 None。
fn decode_windows_delivery(
  record : Bytes,
) -> (Int32, Int64, String, String, Bytes)? {
  guard record.length() >= 24 else { return None }
  let kind = record_u32(record, 0)
  let id = record_u64(record, 4)
  let name_len = record_u32(record, 12)
  let message_len = record_u32(record, 16)
  let payload_len = record_u32(record, 20)
  guard name_len >= 0 && message_len >= 0 && payload_len >= 0 else {
    return None
  }
  let total = 24L +
    name_len.to_int64() +
    message_len.to_int64() +
    payload_len.to_int64()
  guard total == record.length().to_int64() else { return None }
  let mut at = 24
  let name_bytes = record[at:at + name_len].to_owned()
  at += name_len
  let message_bytes = record[at:at + message_len].to_owned()
  at += message_len
  let payload = record[at:at + payload_len].to_owned()
  let name = @utf8.decode_lossy(name_bytes)
  let message = @utf8.decode_lossy(message_bytes)
  Some((kind, id, name, message, payload))
}

///|
/// 在 run_sdl 创建第一个窗口/首帧前调用。只有 Windows 且生成插件数量大于 0 时宿主启用。
fn windows_plugins_start() -> Unit {
  guard @host.WINDOWS else { return }
  guard !windows_plugins_started.val else { return }
  windows_plugins_started.val = true
  windows_plugins_enabled.val = plugins_init() != 0
}

///|
fn windows_plugins_stop() -> Unit {
  guard @host.WINDOWS else { return }
  guard windows_plugins_started.val else { return }
  windows_plugins_started.val = false
  windows_plugins_enabled.val = false
  plugins_shutdown()
}

///|
/// 在 UI 主线程事件循环里调用：取出全部已完成的交付并交给 @channel.deliver。
/// 工作线程只投递和唤醒，不访问 MoonBit；回调不会在事件处理过程中重入。
fn windows_plugins_poll() -> Unit {
  guard windows_plugins_enabled.val else { return }
  while true {
    let record = plugins_next()
    if record.length() == 0 {
      break
    }
    match decode_windows_delivery(record) {
      Some((kind, id, name, message, payload)) =>
        @channel.deliver(kind, id, name, message, payload)
      None => ()
    }
  }
}
