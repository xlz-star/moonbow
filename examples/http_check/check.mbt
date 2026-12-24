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
pub let tls_ok_url : String = "https://appcp-cn-dev.api.18bit.cn/api/health"

///|
/// 证书过期的地址，检查 TLS 失败。
pub let tls_bad_url : String = "https://expired.badssl.com/"

///|
priv struct Runner {
  app : @ui.App
  client : @http.Client
  make_client : () -> @http.Client
  base : String
  mut serial : Int32
}

///|
/// 一项检查：发请求，最后调用一次 `done(是否通过, 说明)`。
priv struct Check {
  name : String
  run : (Runner, (Bool, String) -> Unit) -> Unit
}

///|
fn Runner::url(self : Runner, path : String) -> String {
  self.base + path
}

///|
fn describe(result : Result[@http.Response, @http.HttpError]) -> String {
  match result {
    Ok(response) =>
      "status \{response.status}, \{response.body.length()} 字节"
    Err(error) => "错误 \{@debug.to_string(error)}"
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
    run: (r, done) => {
      r.client.send(
        @http.Request::new(r.url("/echo"), verb~, body~, headers~),
        result => {
          guard result is Ok(response) &&
            response.status == 200 &&
            parse_echo(response) is Some(echo) else {
            return done(false, describe(result))
          }
          guard echo.verb == verb else {
            return done(false, "服务端收到的方法是 \{echo.verb}")
          }
          guard echo.body_hex == hex(body) else {
            return done(false, "正文不一致：\{echo.body_hex}")
          }
          let (ok, detail) = extra(echo)
          done(ok, detail)
        },
      )
      |> ignore
    },
  }
}

///|
/// 期望得到 `error` 的检查，`elapsed` 给出允许的最长耗时（毫秒）。
fn error_check(
  name : String,
  request : (Runner) -> @http.Request,
  error : @http.HttpError,
  within~ : Double = 1.0e9,
) -> Check {
  {
    name,
    run: (r, done) => {
      let start = r.app.now()
      r.client.send(request(r), result => {
        let elapsed = r.app.now() - start
        let detail = "\{describe(result)}，\{elapsed.to_int()} 毫秒"
        done(result == Err(error) && elapsed <= within, detail)
      })
      |> ignore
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
      run: (r, done) => {
        r.client.send(@http.Request::new(r.url("/cookies")), result => {
          guard result is Ok(response) else {
            return done(false, describe(result))
          }
          let cookies = response.header_values("set-cookie")
          let multi = response.header_values("x-multi")
          done(
            cookies ==
            [
              "a=1; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly", "b=2; Path=/",
            ],
            "Set-Cookie \{@debug.to_string(cookies)}；X-Multi \{@debug.to_string(multi)}",
          )
        })
        |> ignore
      },
    },
    {
      name: "公网 HTTPS",
      run: (r, done) => {
        r.client.send(@http.Request::new(tls_ok_url), result => {
          done(
            result is Ok(response) && response.status < 500,
            describe(result),
          )
        })
        |> ignore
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
      run: (r, done) => {
        r.client.send(@http.Request::new(r.url("/echo"), verb="HEAD"), result => {
          done(
            result is Ok(response) &&
            response.status == 200 &&
            response.body.is_empty(),
            describe(result),
          )
        })
        |> ignore
      },
    },
    {
      name: if @host.WEB {
        "默认不跟随重定向，网页读不到 3xx，得到 Unavailable"
      } else {
        "默认不跟随重定向，返回 3xx 本身"
      },
      run: (r, done) => {
        r.client.send(@http.Request::new(r.url("/redirect")), result => {
          done(
            if @host.WEB {
              result == Err(Unavailable)
            } else {
              result is Ok(response) &&
              response.status == 302 &&
              response.header("location") == Some("/echo") &&
              text(response) == "moved"
            },
            describe(result),
          )
        })
        |> ignore
      },
    },
    {
      name: "follow_redirects 时跟随",
      run: (r, done) => {
        r.client.send(
          @http.Request::new(r.url("/redirect"), follow_redirects=true),
          result => {
            done(
              result is Ok(response) &&
              response.status == 200 &&
              parse_echo(response) is Some(_),
              describe(result),
            )
          },
        )
        |> ignore
      },
    },
    {
      name: "请求不压缩，正文按实际字节计数",
      run: (r, done) => {
        r.client.send(@http.Request::new(r.url("/gzip"), max_bytes=4000), result => {
          done(
            result is Ok(response) &&
            response.body.length() == 4000 &&
            response.header("content-encoding") is None,
            describe(result),
          )
        })
        |> ignore
      },
    },
    {
      name: "正文正好等于上限",
      run: (r, done) => {
        r.client.send(
          @http.Request::new(r.url("/big?n=5000"), max_bytes=5000),
          result => {
            done(
              result is Ok(response) && response.body.length() == 5000,
              describe(result),
            )
          },
        )
        |> ignore
      },
    },
    error_check(
      "正文超过上限",
      r => @http.Request::new(r.url("/big?n=200000"), max_bytes=5000),
      TooLarge,
    ),
    error_check(
      "响应迟迟不来时超时",
      r => {
        @http.Request::new(r.url("/slow?ms=4000&id=timeout"), timeout_ms=1000)
      },
      Timeout,
      within=2500.0,
    ),
    error_check(
      "正文一直在慢慢来时按总时限超时",
      r => @http.Request::new(r.url("/drip"), timeout_ms=1500),
      Timeout,
      within=3000.0,
    ),
    {
      name: "取消后不回调，服务端看到连接断开",
      run: (r, done) => {
        r.serial += 1
        let id = "cancel\{r.serial}"
        let called = Ref(false)
        let task = r.client.send(
          @http.Request::new(r.url("/slow?ms=3000&id=\{id}")),
          _ => called.val = true,
        )
        r.app.after(500.0, app => {
          task.cancel()
          app.after(2000.0, _ => {
            r.client.send(@http.Request::new(r.url("/slow-status?id=\{id}")), result => {
              let state = match result {
                Ok(response) => text(response)
                Err(_) => describe(result)
              }
              done(
                !called.val && state == "aborted",
                "服务端 \{state}，回调 \{called.val}",
              )
            })
            |> ignore
          })
          |> ignore
        })
        |> ignore
      },
    },
    error_check(
      "连接被拒绝",
      _ => @http.Request::new("http://127.0.0.1:9/"),
      Unavailable,
    ),
    error_check(
      "不合法的请求不发出",
      r => @http.Request::new(r.url("/echo"), headers=[("Host", "evil")]),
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
      run: (r, done) => {
        let port = (result : Result[@http.Response, @http.HttpError]) => {
          match result {
            Ok(response) => text(response)
            Err(_) => describe(result)
          }
        }
        r.client.send(@http.Request::new(r.url("/conn")), first => {
          r.client.send(@http.Request::new(r.url("/conn")), second => {
            done(
              first is Ok(_) && port(first) == port(second),
              "客户端端口 \{port(first)} 和 \{port(second)}",
            )
          })
          |> ignore
        })
        |> ignore
      },
    },
    {
      name: "关闭客户端时进行中的请求得到 Canceled",
      run: (r, done) => {
        r.serial += 1
        let id = "close\{r.serial}"
        let other = (r.make_client)()
        let result = Ref(None)
        other.send(@http.Request::new(r.url("/slow?ms=3000&id=\{id}")), res => {
          result.val = Some(res)
        })
        |> ignore
        r.app.after(500.0, app => {
          other.close()
          app.after(2000.0, _ => {
            r.client.send(@http.Request::new(r.url("/slow-status?id=\{id}")), status => {
              let state = match status {
                Ok(response) => text(response)
                Err(_) => describe(status)
              }
              done(
                result.val == Some(Err(Canceled)) && state == "aborted",
                "服务端 \{state}，结果 \{@debug.to_string(result.val)}",
              )
            })
            |> ignore
          })
          |> ignore
        })
        |> ignore
      },
    },
  ])
  list
}

///|
/// 依次运行所有检查。每项结束时调用 `on_outcome`，全部结束后把结果发到
/// `base/report?platform=<platform>`，再调用 `on_done`。
pub fn run(
  app : @ui.App,
  make_client : () -> @http.Client,
  base : String,
  platform : String,
  on_outcome : (Outcome) -> Unit,
  on_done : (Array[Outcome]) -> Unit,
) -> Unit {
  let client = make_client()
  let runner = { app, client, make_client, base, serial: 0, }
  let list = checks()
  let outcomes : Array[Outcome] = []
  fn step(i : Int32) -> Unit {
    if i >= list.length() {
      let passed = outcomes.iter().filter(o => o.ok).count()
      let report = StringBuilder()
      report.write_string(
        "[\{platform}] \{passed}/\{outcomes.length()} 通过\n",
      )
      for o in outcomes {
        report.write_string(
          "\{if o.ok { "PASS" } else { "FAIL" }} \{o.name}：\{o.detail}\n",
        )
      }
      client.send(
        @http.Request::new(
          base + "/report?platform=" + platform,
          verb="POST",
          headers=[("Content-Type", "text/plain; charset=utf-8")],
          body=@utf8.encode(report.to_string()),
        ),
        _ => on_done(outcomes),
      )
      |> ignore
      return
    }
    let check = list[i]
    (check.run)(runner, (ok, detail) => {
      let outcome = { name: check.name, ok, detail, }
      outcomes.push(outcome)
      on_outcome(outcome)
      // 回调在一次更新里，下一项排到之后，不在回调里嵌套发起
      app.after(0.0, _ => step(i + 1)) |> ignore
    })
  }

  step(0)
}
