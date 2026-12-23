///|
test "aat_lookup_u16：已删除的字形 0xFFFF 不查表，不会读到表后面的数据" {
  // 格式 0，字形 1 换成 5；按 0xFFFF 直接取下标会读到末尾的 0x1234
  let data = Bytes::makei(2 + 0x10000 * 2, i => {
    match i {
      5 => b'\x05'
      0x20000 => b'\x12'
      0x20001 => b'\x34'
      _ => b'\x00'
    }
  })
  guard BeBytes::with_offset(data, 0) is Some(b) else { fail("data") }
  assert_eq(aat_lookup_u16(b, 0, 1), Some(5))
  assert_eq(aat_lookup_u16(b, 0, 0xFFFF), None)
}
