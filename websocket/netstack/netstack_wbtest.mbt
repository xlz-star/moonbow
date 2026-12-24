///|
test "网址拆成主机名和端口：默认端口、IPv6、端口为空" {
  assert_eq(endpoint("ws://a.com"), ("a.com", 80))
  assert_eq(endpoint("wss://a.com/x:1?y=:2"), ("a.com", 443))
  assert_eq(endpoint("wss://a.com:8443/"), ("a.com", 8443))
  assert_eq(endpoint("ws://a.com:?q"), ("a.com", 80))
  assert_eq(endpoint("ws://[::1]:8789/echo"), ("::1", 8789))
  assert_eq(endpoint("wss://[fe80::1]"), ("fe80::1", 443))
}

///|
test "IP 地址在证书里的写法，域名为空" {
  // Windows 上只有供链接的空实现
  guard !@host.WINDOWS else { return }
  assert_eq(ip_name("10.0.2.2"), b"\x87\x04\x0a\x00\x02\x02")
  assert_eq(
    ip_name("2001:db8::1"),
    b"\x87\x10\x20\x01\x0d\xb8\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01",
  )
  // 不是标准写法的都不当作 IP，交给域名核对去拒绝
  for host in ["a.com", "10.0.2", "10.0.2.2.", "0x7f.0.0.1", "1.2.3.4.com"] {
    assert_eq(ip_name(host), b"")
  }
}

///|
test "发送队列：小帧合成一段，控制帧插到前面" {
  let queue = Queue::new()
  queue.push(b"h1", 1, false)
  queue.push(b"h23", 2, false)
  queue.push(b"P", 0, true)
  assert_eq(queue.take(), (b"Ph1h23", 3))
  assert_true(queue.is_empty())
  queue.push(b"h4", 1, false)
  assert_eq(queue.take(), (b"h4", 1))
  assert_true(queue.is_empty())
}

///|
test "发送队列：大帧分段发，控制帧不插进发了一半的帧，字节数逐段扣完" {
  let queue = Queue::new()
  let size = CHUNK * 2
  let big = Bytes::makei(size + 14, i => i.to_byte())
  queue.push(big, size, false)
  let (first, payload) = queue.take()
  assert_eq((first.length(), payload), (CHUNK, CHUNK))
  queue.push(b"tail", 4, false)
  queue.push(b"P", 0, true)
  let (second, payload) = queue.take()
  assert_eq((second.length(), payload), (CHUNK, CHUNK))
  let (last, payload) = queue.take()
  assert_eq(payload, 4)
  assert_true(queue.is_empty())
  assert_true(first + second + last == big + b"P" + b"tail")
}
