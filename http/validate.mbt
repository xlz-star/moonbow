// 请求校验。各端收到的都是校验过的请求，平台网络栈之间的差异（例如 OkHttp
// 拒绝非 ASCII 的头值、HttpURLConnection 会把带正文的 GET 改成 POST）在这里
// 统一拒绝，不发请求。

///|
let methods : Array[String] = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"]

///|
/// 校验并整理请求，不合法时返回 `None`。调用方没设置 User-Agent 且
/// `user_agent` 非空时补在最前面，最后补 `Accept-Encoding: identity`。
fn prepare(request : Request, user_agent : String) -> Outgoing? {
  guard @http_syntax.check_url(request.url, ["http", "https"]) is Some(url) else {
    return None
  }
  guard methods.contains(request.verb) else { return None }
  guard request.body.is_empty() ||
    (request.verb != "GET" && request.verb != "HEAD") else {
    return None
  }
  guard request.timeout_ms > 0 && request.max_bytes >= 0 else { return None }
  let headers = []
  let mut has_user_agent = false
  for entry in request.headers {
    let (name, value) = entry
    guard @http_syntax.check_header(name, value) else { return None }
    if @http_syntax.ascii_lower(name) == "user-agent" {
      has_user_agent = true
    }
    headers.push((name, value))
  }
  if !has_user_agent && !user_agent.is_empty() {
    headers.insert(0, ("User-Agent", user_agent))
  }
  headers.push(("Accept-Encoding", "identity"))
  Some({
    url,
    verb: request.verb,
    headers,
    body: request.body,
    timeout_ms: request.timeout_ms,
    max_bytes: request.max_bytes,
    follow_redirects: request.follow_redirects,
  })
}
