///|
fn check(url : String) -> String? {
  check_url(url, ["http", "https"])
}

///|
test "URL 只接受 http 和 https，拒绝用户信息、空白和非 ASCII，去掉片段" {
  assert_eq(check("https://example.com"), Some("https://example.com"))
  assert_eq(
    check("HTTPS://Example.com:8443/a/b?q=1#frag"),
    Some("https://Example.com:8443/a/b?q=1"),
  )
  assert_eq(check("http://127.0.0.1:8787/x"), Some("http://127.0.0.1:8787/x"))
  assert_eq(check("http://[::1]:80/"), Some("http://[::1]:80/"))
  assert_eq(check("http://[::1]"), Some("http://[::1]"))
  assert_eq(check("ftp://example.com"), None)
  assert_eq(check("file:///etc/passwd"), None)
  assert_eq(check("https://user:pw@example.com/"), None)
  assert_eq(check("https://@example.com/"), None)
  assert_eq(check("https://example.com/a b"), None)
  assert_eq(check("https://例子.com/"), None)
  assert_eq(check("https://example.com\\@evil.com/"), None)
  assert_eq(check("https://"), None)
  assert_eq(check("https://:443/"), None)
  assert_eq(check("https://example.com:/"), None)
  assert_eq(check("https://example.com:65536/"), None)
  assert_eq(check("https://example.com:0/"), None)
  assert_eq(check("http://[::1]x/"), None)
  assert_eq(check("example.com"), None)
}

///|
test "UTF-8 长度和编码结果一致" {
  for text in ["", "a\u0000", "é汉👋", "\u{7FF}\u{800}\u{FFFF}\u{10000}"] {
    assert_eq(utf8_length(text), @utf8.encode(text).length().to_int64())
  }
}
