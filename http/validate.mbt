// 请求校验。各端收到的都是校验过的请求，平台网络栈之间的差异（例如 OkHttp
// 拒绝非 ASCII 的头值、HttpURLConnection 会把带正文的 GET 改成 POST）在这里
// 统一拒绝，不发请求。

///|
let methods : Array[String] = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"]

///|
/// 由传输层负责、调用方不能设置的头（小写）。`accept-encoding` 也由框架负责：
/// 各端一律请求不压缩的正文，正文上限按实际字节计数。
let reserved_headers : Array[String] = [
  "host", "content-length", "transfer-encoding", "connection", "keep-alive", "upgrade",
  "te", "trailer", "expect", "accept-encoding",
]

///|
fn ascii_lower(s : String) -> String {
  let buf = StringBuilder(capacity=s.length())
  for c in s {
    buf.write_char(
      if c >= 'A' && c <= 'Z' {
        (c.to_int() + 32).unsafe_to_char()
      } else {
        c
      },
    )
  }
  buf.to_string()
}

///|
/// RFC 9110 的 tchar。
fn is_tchar(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  "!#$%&'*+-.^_`|~".contains_char(c)
}

///|
fn is_token(s : String) -> Bool {
  !s.is_empty() && s.iter().all(is_tchar)
}

///|
/// 头值只接受水平制表符和可见 ASCII 加空格：CR、LF、NUL 会切开报文，非 ASCII
/// 在 Android 上会被 OkHttp 拒绝，统一不收。
fn is_header_value(s : String) -> Bool {
  s.iter().all(c => c == '\t' || (c >= ' ' && c <= '~'))
}

///|
fn check_header(name : String, value : String) -> Bool {
  guard is_token(name) && is_header_value(value) else { return false }
  let lower = ascii_lower(name)
  !reserved_headers.contains(lower) && !lower.has_prefix("proxy-")
}

///|
/// 主机名：域名、IPv4，或方括号里的 IPv6。
fn check_host(host : String) -> Bool {
  if host.has_prefix("[") {
    return host.length() > 2 &&
      host.has_suffix("]") &&
      host[1:host.length() - 1]
      .iter()
      .all(c => {
        (c >= '0' && c <= '9') ||
        (c >= 'a' && c <= 'f') ||
        (c >= 'A' && c <= 'F') ||
        c == ':' ||
        c == '.'
      })
  }
  !host.is_empty() &&
  host
  .iter()
  .all(c => {
    (c >= 'a' && c <= 'z') ||
    (c >= 'A' && c <= 'Z') ||
    (c >= '0' && c <= '9') ||
    c == '-' ||
    c == '.' ||
    c == '_' ||
    c == '~' ||
    c == '%'
  })
}

///|
fn check_port(port : String) -> Bool {
  guard !port.is_empty() &&
    port.length() <= 5 &&
    port.iter().all(c => c >= '0' && c <= '9') else {
    return false
  }
  let mut n = 0
  for c in port {
    n = n * 10 + (c.to_int() - '0'.to_int())
  }
  n >= 1 && n <= 65535
}

///|
/// 校验 URL，返回去掉片段、协议名改成小写的 URL；不合法时返回 `None`。
fn check_url(url : String) -> String? {
  guard url.iter().all(c => c > ' ' && c <= '~' && c != '\\') else {
    return None
  }
  guard url.find("://") is Some(colon) else { return None }
  let scheme = ascii_lower(url[:colon].to_owned())
  guard scheme == "http" || scheme == "https" else { return None }
  let rest = url[colon + 3:].to_owned()
  let rest = match rest.find("#") {
    Some(i) => rest[:i].to_owned()
    None => rest
  }
  let mut end = rest.length()
  for i, c in rest {
    if c == '/' || c == '?' {
      end = i
      break
    }
  }
  let authority = rest[:end].to_owned()
  guard !authority.contains("@") else { return None }
  // IPv6 的冒号在方括号里，端口在右括号之后
  let port_at = if authority.has_prefix("[") {
    match authority.find("]") {
      Some(close) =>
        if close + 1 < authority.length() {
          guard authority[close + 1:].has_prefix(":") else { return None }
          Some(close + 1)
        } else {
          None
        }
      None => return None
    }
  } else {
    authority.find(":")
  }
  let host_ok = match port_at {
    Some(i) =>
      check_host(authority[:i].to_owned()) &&
      check_port(authority[i + 1:].to_owned())
    None => check_host(authority)
  }
  guard host_ok else { return None }
  Some(scheme + "://" + rest)
}

///|
/// 校验并整理请求，不合法时返回 `None`。调用方没设置 User-Agent 且
/// `user_agent` 非空时补在最前面，最后补 `Accept-Encoding: identity`。
fn prepare(request : Request, user_agent : String) -> Outgoing? {
  guard check_url(request.url) is Some(url) else { return None }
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
    guard check_header(name, value) else { return None }
    if ascii_lower(name) == "user-agent" {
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
