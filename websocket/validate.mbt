///|
/// 校验并整理连接参数，不合法时返回 `None`。各端收到的都是校验过的参数，平台网络栈
/// 之间的差异在这里统一拒绝。调用方没设置 User-Agent 且 `user_agent` 非空时补在最
/// 前面。
fn prepare(request : Request, user_agent : String) -> Handshake? {
  guard @http_syntax.check_url(request.url, ["ws", "wss"]) is Some(url) else {
    return None
  }
  guard request.connect_timeout_ms > 0 &&
    request.max_message_bytes >= 0 &&
    request.ping_interval_ms >= 0 else {
    return None
  }
  for i, protocol in request.protocols {
    // 重复的子协议浏览器会拒绝
    guard @http_syntax.is_token(protocol) &&
      !request.protocols[:i].contains(protocol) else {
      return None
    }
  }
  let headers = []
  let mut has_user_agent = false
  for entry in request.headers {
    let (name, value) = entry
    let lower = @http_syntax.ascii_lower(name)
    guard @http_syntax.check_header(name, value) &&
      !lower.has_prefix("sec-websocket-") else {
      return None
    }
    if lower == "user-agent" {
      has_user_agent = true
    }
    headers.push((name, value))
  }
  if !has_user_agent && !user_agent.is_empty() {
    headers.insert(0, ("User-Agent", user_agent))
  }
  Some({
    url,
    headers,
    protocols: request.protocols,
    max_message_bytes: request.max_message_bytes,
    ping_interval_ms: request.ping_interval_ms,
  })
}
