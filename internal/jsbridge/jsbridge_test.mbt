///|
test "字节打包：奇偶长度都能还原，包括代理区的码元" {
  let data = Bytes::makei(257, i => (i * 7 % 256).to_byte())
  for length in [0, 1, 2, 3, 256, 257] {
    let packed = @jsbridge.pack_bytes(data[0:length])
    assert_eq(packed.length(), (length + 1) / 2)
    assert_eq(@jsbridge.unpack_bytes(packed, length), data[0:length].to_owned())
  }
  // 0xD800..0xDFFF 的码元：低字节 0xAB、高字节 0xD9
  let surrogate = @jsbridge.pack_bytes(b"\xab\xd9\x12\xdc")
  assert_eq(surrogate.code_unit_at(0).to_int(), 0xD9AB)
  assert_eq(surrogate.code_unit_at(1).to_int(), 0xDC12)
  assert_eq(@jsbridge.unpack_bytes(surrogate, 4), b"\xab\xd9\x12\xdc")
  // 跳过头部的码元，头部后面紧跟代理项
  assert_eq(@jsbridge.unpack_bytes(surrogate, 2, start=1), b"\x12\xdc")
}

///|
test "浮点打包：每个数两个码元，低 16 位在前，位模式不变" {
  let data : FixedArray[Float] = [
    1.5,
    -2.0,
    Float::reinterpret_from_int(-602744405),
    0.1,
  ]
  let packed = @jsbridge.pack_floats(data, 3)
  assert_eq(packed.length(), 6)
  assert_eq(packed.code_unit_at(0).to_int(), 0)
  assert_eq(packed.code_unit_at(1).to_int(), 0x3FC0)
  assert_eq(packed.code_unit_at(4).to_int(), 0xD9AB)
  assert_eq(packed.code_unit_at(5).to_int(), 0xDC12)
}
