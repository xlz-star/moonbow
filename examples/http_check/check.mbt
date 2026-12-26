// `@http` 的逐项自检：对 tools/http_check/server.ts 起的本地服务（以及公网
// HTTPS 地址）发请求，核对各端行为一致。桌面用 `examples/http_check/cli`，
// 移动端用 `android_http_check`、`ios_http_check`、`ohos_http_check`，浏览器用
// `web_http_check`。浏览器做不到的几项换成它应有的结果，或者不检查。
// 结束后把结果发到服务的 `/report`。

///|
/// 一项检查的结果。
pub struct Outcome {
  name : String
  ok : Bool
  detail : String
}

///|
/// 公网上证书有效的地址，检查 TLS。
let tls_ok_url : String = "https://example.com/"

///|
/// 证书过期的地址，检查 TLS 失败。
let tls_bad_url : String = "https://expired.badssl.com/"

///|
priv struct Runner {
  app : @ui.App
  client : @http.Client
  make_client : () -> @http.Client
  base : String
  mut serial : Int32
}

///|
/// 一项检查，返回是否通过和说明。请求失败时直接抛出，由 `run` 记成没通过。
priv struct Check {
  name : String
  run : async (Runner) -> (Bool, String)
}

///|
/// 向本地服务的 `path` 发 GET。
async fn Runner::get(self : Runner, path : String) -> @http.Response {
  self.client.fetch(@http.Request::new(self.base + path))
}

///|
/// 发请求，返回失败的原因；成功时是 `None`。
async fn failure(
  client : @http.Client,
  request : @http.Request,
) -> @http.HttpError? {
  let _ = client.fetch(request) catch { error => return Some(error) }
  None
}

///|
fn describe(response : @http.Response) -> String {
  "status \{response.status}, \{response.body.length()} 字节"
}

///|
fn describe_failure(error : @http.HttpError?) -> String {
  match error {
    Some(error) => "错误 \{@debug.to_string(error)}"
    None => "请求成功了"
  }
}

///|
fn text(response : @http.Response) -> String {
  @utf8.decode_lossy(response.body)
}

///|
/// `/echo` 的回显：方法、请求头（名字是小写）、正文。
priv struct Echo {
  verb : String
  headers : Array[(String, String)]
  body_hex : String
}

///|
fn Echo::header(self : Echo, name : String) -> String? {
  for entry in self.headers {
    if entry.0 == name {
      return Some(entry.1)
    }
  }
  None
}

///|
fn parse_echo(response : @http.Response) -> Echo? {
  let json = @json.parse(text(response)) catch { _ => return None }
  guard json is Object(map) &&
    map.get("method") is Some(String(verb)) &&
    map.get("headers") is Some(Array(list)) &&
    map.get("body_hex") is Some(String(body_hex)) else {
    return None
  }
  let headers = []
  for item in list {
    guard item is Array([String(name), String(value)]) else { return None }
    headers.push((name, value))
  }
  Some({ verb, headers, body_hex, })
}

///|
fn hex(bytes : Bytes) -> String {
  let digits = "0123456789abcdef"
  let buf = StringBuilder()
  for b in bytes {
    buf.write_char(digits[b.to_int() >> 4].unsafe_to_char())
    buf.write_char(digits[b.to_int() & 15].unsafe_to_char())
  }
  buf.to_string()
}

///|
/// 发到 `/echo`，核对方法和正文，再交给 `extra` 看其他字段。
fn echo_check(
  name : String,
  verb : String,
  body : Bytes,
  headers~ : Array[(String, String)] = [],
  extra~ : (Echo) -> (Bool, String) = _ => (true, ""),
) -> Check {
  {
    name,
    run: r => {
      let response = r.client.fetch(
        @http.Request::new(r.base + "/echo", verb~, body~, headers~),
      )
      guard response.status == 200 && parse_echo(response) is Some(echo) else {
        return (false, describe(response))
      }
      guard echo.verb == verb else {
        return (false, "服务端收到的方法是 \{echo.verb}")
      }
      guard echo.body_hex == hex(body) else {
        return (false, "正文不一致：\{echo.body_hex}")
      }
      extra(echo)
    },
  }
}

///|
/// 期望得到 `error` 的检查，`within` 是允许的最长耗时（毫秒）。
fn error_check(
  name : String,
  request : (Runner) -> @http.Request,
  error : @http.HttpError,
  within~ : Double = 1.0e9,
) -> Check {
  {
    name,
    run: r => {
      let start = r.app.now()
      let result = failure(r.client, request(r))
      let elapsed = r.app.now() - start
      (
        result == Some(error) && elapsed <= within,
        "\{describe_failure(result)}，\{elapsed.to_int()} 毫秒",
      )
    },
  }
}

///|
/// 只有原生平台能做的检查：网页不能设置、也看不到这些请求头和响应头，读公网地址要对方
/// 允许跨域。
fn native_checks() -> Array[Check] {
  [
    echo_check("默认 User-Agent 和不压缩的正文编码", "GET", b"", extra=echo => {
      let ua = echo.header("user-agent").unwrap_or("")
      let platform_default = ua.contains("okhttp") ||
        ua.contains("Dalvik") ||
        ua.contains("CFNetwork") ||
        ua.contains("curl") ||
        ua.is_empty()
      let identity = echo.header("accept-encoding") == Some("identity")
      (
        !platform_default && ua.contains("/") && ua.contains("(") && identity,
        "UA \{ua}",
      )
    }),
    echo_check(
      "自定义 User-Agent",
      "GET",
      b"",
      headers=[("User-Agent", "Custom/9.9")],
      extra=echo => {
        let ua = echo.header("user-agent").unwrap_or("")
        (ua == "Custom/9.9", "UA \{ua}")
      },
    ),
    {
      name: "多条 Set-Cookie 逐条保留",
      run: r => {
        let response = r.get("/cookies")
        let cookies = response.header_values("set-cookie")
        let multi = response.header_values("x-multi")
        (
          cookies ==
          [
            "a=1; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly", "b=2; Path=/",
          ],
          "Set-Cookie \{@debug.to_string(cookies)}；X-Multi \{@debug.to_string(multi)}",
        )
      },
    },
    {
      name: "公网 HTTPS",
      run: r => {
        let response = r.client.fetch(@http.Request::new(tls_ok_url))
        (response.status < 500, describe(response))
      },
    },
  ]
}

///|
fn checks() -> Array[Check] {
  let all_bytes = Bytes::makei(256, i => i.to_byte())
  let list = if @host.WEB { [] } else { native_checks() }
  list.append([
    echo_check(
      "自定义请求头",
      "GET",
      b"",
      headers=[("X-Check", "a, b"), ("X-Other", "2")],
      extra=echo => {
        let value = echo.header("x-check")
        (
          value == Some("a, b") && echo.header("x-other") == Some("2"),
          "X-Check \{@debug.to_string(value)}",
        )
      },
    ),
    echo_check("PATCH 带正文", "PATCH", b"{\"patch\":1}"),
    echo_check("DELETE 带正文", "DELETE", b"{\"ids\":[1,2]}"),
    echo_check("二进制正文原样往返", "PUT", all_bytes),
    echo_check("POST 空正文发 0 字节", "POST", b"", extra=echo => {
      let length = echo.header("content-length")
      (length == Some("0"), "Content-Length \{@debug.to_string(length)}")
    }),
    {
      name: "HEAD 没有正文",
      run: r => {
        let response = r.client.fetch(
          @http.Request::new(r.base + "/echo", verb="HEAD"),
        )
        (response.status == 200 && response.body.is_empty(), describe(response))
      },
    },
    {
      name: if @host.WEB {
        "默认不跟随重定向，网页读不到 3xx，得到 Unavailable"
      } else {
        "默认不跟随重定向，返回 3xx 本身"
      },
      run: r => {
        if @host.WEB {
          let request = @http.Request::new(r.base + "/redirect")
          let result = failure(r.client, request)
          return (result == Some(Unavailable), describe_failure(result))
        }
        let response = r.get("/redirect")
        (
          response.status == 302 &&
          response.header("location") == Some("/echo") &&
          text(response) == "moved",
          describe(response),
        )
      },
    },
    {
      name: "follow_redirects 时跟随",
      run: r => {
        let response = r.client.fetch(
          @http.Request::new(r.base + "/redirect", follow_redirects=true),
        )
        (
          response.status == 200 && parse_echo(response) is Some(_),
          describe(response),
        )
      },
    },
    {
      name: "请求不压缩，正文按实际字节计数",
      run: r => {
        let response = r.client.fetch(
          @http.Request::new(r.base + "/gzip", max_bytes=4000),
        )
        (
          response.body.length() == 4000 &&
          response.header("content-encoding") is None,
          describe(response),
        )
      },
    },
    {
      name: "正文正好等于上限",
      run: r => {
        let response = r.client.fetch(
          @http.Request::new(r.base + "/big?n=5000", max_bytes=5000),
        )
        (response.body.length() == 5000, describe(response))
      },
    },
    error_check(
      "正文超过上限",
      r => @http.Request::new(r.base + "/big?n=200000", max_bytes=5000),
      TooLarge,
    ),
    error_check(
      "响应迟迟不来时超时",
      r => {
        @http.Request::new(r.base + "/slow?ms=4000&id=timeout", timeout_ms=1000)
      },
      Timeout,
      within=2500.0,
    ),
    error_check(
      "正文一直在慢慢来时按总时限超时",
      r => @http.Request::new(r.base + "/drip", timeout_ms=1500),
      Timeout,
      within=3000.0,
    ),
    {
      name: "取消任务后服务端看到连接断开",
      run: r => {
        r.serial += 1
        let id = "cancel\{r.serial}"
        let task = r.app.spawn(_ => r.get("/slow?ms=3000&id=\{id}"))
        r.app.sleep(500.0)
        task.cancel()
        r.app.sleep(2000.0)
        let state = text(r.get("/slow-status?id=\{id}"))
        (
          task.status() is Canceled && state == "aborted",
          "服务端 \{state}，任务 \{@debug.to_string(task.status())}",
        )
      },
    },
    error_check(
      "连接被拒绝",
      _ => @http.Request::new("http://127.0.0.1:9/"),
      Unavailable,
    ),
    error_check(
      "不合法的请求不发出",
      r => @http.Request::new(r.base + "/echo", headers=[("Host", "evil")]),
      InvalidRequest,
    ),
    error_check(
      if @host.WEB {
        "证书过期时失败，网页不区分原因"
      } else {
        "证书过期时报 TLS"
      },
      // 模拟器访问这个站点很慢，放宽时限，只看错误种类
      _ => @http.Request::new(tls_bad_url, timeout_ms=30000),
      if @host.WEB {
        Unavailable
      } else {
        Tls
      },
    ),
    {
      name: "同一个客户端复用连接",
      run: r => {
        let first = text(r.get("/conn"))
        let second = text(r.get("/conn"))
        (first == second, "客户端端口 \{first} 和 \{second}")
      },
    },
    {
      name: "关闭客户端时进行中的请求得到 Canceled",
      run: r => {
        r.serial += 1
        let id = "close\{r.serial}"
        let other = (r.make_client)()
        let task = r.app.spawn(_ => {
          failure(other, @http.Request::new(r.base + "/slow?ms=3000&id=\{id}"))
        })
        r.app.sleep(500.0)
        other.close()
        let result = task.wait()
        r.app.sleep(2000.0)
        let state = text(r.get("/slow-status?id=\{id}"))
        (
          result == Some(Canceled) && state == "aborted",
          "服务端 \{state}，结果 \{describe_failure(result)}",
        )
      },
    },
  ])
  list
}

///|
/// 依次运行所有检查，每项结束时调用 `on_outcome`。全部结束后把结果发到
/// `base/report?platform=<platform>`，再返回全部结果。
pub async fn run(
  app : @ui.App,
  make_client : () -> @http.Client,
  base : String,
  platform : String,
  on_outcome : (Outcome) -> Unit,
) -> Array[Outcome] {
  let client = make_client()
  let runner = { app, client, make_client, base, serial: 0, }
  let outcomes : Array[Outcome] = []
  for check in checks() {
    let (ok, detail) = (check.run)(runner) catch {
      error => (false, "错误 \{error}")
    }
    let outcome = { name: check.name, ok, detail, }
    outcomes.push(outcome)
    on_outcome(outcome)
  }
  let report = StringBuilder()
  report.write_string(
    "[\{platform}] \{passed(outcomes)}/\{outcomes.length()} 通过\n",
  )
  for o in outcomes {
    report.write_string(
      "\{if o.ok { "PASS" } else { "FAIL" }} \{o.name}：\{o.detail}\n",
    )
  }
  // 服务没开报告目录时也不影响结果
  failure(
    client,
    @http.Request::new(
      base + "/report?platform=" + platform,
      verb="POST",
      headers=[("Content-Type", "text/plain; charset=utf-8")],
      body=@utf8.encode(report.to_string()),
    ),
  )
  |> ignore
  outcomes
}

///|
/// 通过的项数。
pub fn passed(outcomes : Array[Outcome]) -> Int32 {
  outcomes.iter().filter(o => o.ok).count()
}
