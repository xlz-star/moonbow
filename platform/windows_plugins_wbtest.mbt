///|
test "Windows 插件交付记录：小端头、名称/消息/负载长度与内容" {
  let record = Bytes::from_array([
    b'\x00', b'\x00', b'\x00', b'\x00', // kind 0
     b'\x01', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', // id 1
     b'\x02', b'\x00', b'\x00', b'\x00', // name_len 2
     b'\x00', b'\x00', b'\x00', b'\x00', // message_len 0
     b'\x02', b'\x00', b'\x00', b'\x00', // payload_len 2
     b'o', b'k', b'a', b'b',
  ])
  match decode_windows_delivery(record) {
    Some((kind, id, name, message, payload)) => {
      assert_eq(kind, 0)
      assert_eq(id, 1L)
      assert_eq(name, "ok")
      assert_eq(message, "")
      assert_true(payload == b"ab")
    }
    None => fail("应当解出交付记录")
  }
}

///|
test "Windows 插件交付记录：错误码/消息与 UTF-8 解码" {
  let record = Bytes::from_array([
    b'\x01', b'\x00', b'\x00', b'\x00', // kind 1
     b'\x07', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', // id 7
     b'\x0f', b'\x00', b'\x00', b'\x00', // name_len 15
     b'\x06', b'\x00', b'\x00', b'\x00', // message_len 6
     b'\x02', b'\x00', b'\x00', b'\x00', // payload_len 2
     b'n', b'o', b't', b'_', b'i', b'm', b'p', b'l', b'e', b'm', b'e', b'n', b't',
    b'e', b'd', b'\xe6', b'\x8f', b'\x92', b'\xe4', b'\xbb', b'\xb6', // 插件
     b'\x00', b'\x01',
  ])
  match decode_windows_delivery(record) {
    Some((kind, id, name, message, payload)) => {
      assert_eq(kind, 1)
      assert_eq(id, 7L)
      assert_eq(name, "not_implemented")
      assert_eq(message, "插件")
      assert_true(payload == b"\x00\x01")
    }
    None => fail("应当解出错误交付记录")
  }
}

///|
test "Windows 插件交付记录：短头、长度不符和负数长度返回 None" {
  assert_true(decode_windows_delivery(b"") is None)
  assert_true(decode_windows_delivery(b"\x00\x01") is None)
  // 24 字节头声明 1 字节负载却没有负载
  let header_only = Bytes::from_array([
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x01', b'\x00', b'\x00', b'\x00',
  ])
  assert_true(decode_windows_delivery(header_only) is None)
  // 负载长度是负数（0xFFFFFFFF）
  let negative = Bytes::from_array([
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\xff', b'\xff', b'\xff', b'\xff',
  ])
  assert_true(decode_windows_delivery(negative) is None)
}
