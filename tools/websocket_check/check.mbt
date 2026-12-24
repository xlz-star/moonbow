// `@websocket` 的逐项自检：对 server.ts 起的本地服务收发消息，核对各端行为一致。桌面用 `cli`，
// 不开窗口；浏览器和移动端用组件库展示页（examples/kit_gallery）的 WebSocket 一页。

///|
/// 一项检查的结果。
pub struct Outcome {
  name : String
  ok : Bool
  detail : String
}

///|
pub impl Show for Outcome with fn output(self, logger) {
  let result = if self.ok { "PASS" } else { "FAIL" }
  logger.write_string("\{result} \{self.name}：\{self.detail}")
}

///|
/// 平台做不到的事，按下面的字段放宽期望，见 docs/websocket.md。
pub(all) struct Platform {
  /// 能设置请求头，能知道握手被拒绝的状态码（浏览器都不行）
  handshake : Bool
  /// 能发现对方没有回应心跳（Windows 只能发现网络断开）
  heartbeat : Bool
  /// 能区分证书错误
  tls : Bool
  /// 能知道还有多少没发完（Safari 交给网络进程就算发完）
  progress : Bool
  /// 读到帧头就能拒绝过大的消息，不用等内容
  early_limit : Bool
  /// 当前的线程数和打开的文件数
  resources : (() -> (Int32, Int32))?
}

///|
/// `@websocket_system` 在本平台上做得到什么。
pub fn Platform::current(resources? : () -> (Int32, Int32)) -> Platform {
  let apple = @host.MACOS || @host.IOS
  {
    handshake: !@host.WEB,
    heartbeat: !@host.WINDOWS,
    tls: !@host.WEB,
    progress: !@host.WEB,
    early_limit: apple || @host.LINUX || @host.OHOS,
    resources,
  }
}

///|
priv struct Runner {
  app : @ui.App
  make_client : () -> @websocket.Client
  client : @websocket.Client
  platform : Platform
  base : String
}

///|
/// 一项检查：最后调用一次 `done(是否通过, 说明)`。
priv struct Check {
  name : String
  run : (Runner, (Bool, String) -> Unit) -> Unit
}

///|
fn show(events : Array[@websocket.Event]) -> String {
  let parts = events.map(event => {
    match event {
      Text(text) if text.length() > 60 => "Text(\{text.length()} 个码元)"
      Binary(data) if data.length() > 20 => "Binary(\{data.length()} 字节)"
      event => @debug.to_string(event)
    }
  })
  if parts.length() > 6 {
    "\{parts[:3].join("、")} … \{parts[parts.length() - 1]}（共 \{parts.length()} 个）"
  } else if parts.is_empty() {
    "没有事件"
  } else {
    parts.join("、")
  }
}

///|
/// 连接 `path`，每个事件交给 `on_event`；连接结束后再等一小会儿，确认没有多余的事件，
/// 然后把收到的所有事件交给 `judge`，返回通过与否。
fn talk(
  name : String,
  path : String,
  judge : (Array[@websocket.Event], Platform) -> Bool,
  request~ : (@websocket.Request) -> @websocket.Request = r => r,
  on_event~ : (@websocket.WebSocket, @websocket.Event) -> Unit = (_, _) => (),
) -> Check {
  {
    name,
    run: (r, done) => {
      let events = []
      r.client.connect(request(@websocket.Request::new(r.base + path)), (
        socket,
        event,
      ) => {
        events.push(event)
        on_event(socket, event)
        if event is (Closed(..) | Failed(_)) && socket.state() is Closed {
          // 多余的事件会让事件数对不上
          r.app.after(50.0, _ => done(judge(events, r.platform), show(events)))
          |> ignore
        }
      })
      |> ignore
    },
  }
}

///|
/// 连上后发出 `messages`，全部回显之后关闭。
fn echo(name : String, messages : Array[@websocket.Event]) -> Check {
  let left = Ref(messages.length())
  talk(
    name,
    "/echo",
    (events, _) => {
      events.length() == messages.length() + 2 &&
      events[0] is Connected(protocol=None) &&
      events[1:messages.length() + 1].to_owned() == messages &&
      events[events.length() - 1] == Closed(code=1000, reason="")
    },
    on_event=(socket, event) => {
      match event {
        Connected(..) => {
          left.val = messages.length()
          for message in messages {
            match message {
              Text(text) => socket.send_text(text) |> ignore
              Binary(data) => socket.send_bytes(data) |> ignore
              _ => ()
            }
          }
        }
        Text(_) | Binary(_) => {
          left.val -= 1
          if left.val == 0 {
            socket.close()
          }
        }
        _ => ()
      }
    },
  )
}

///|
/// 期望服务器发来一条文字 `text`，收到后由本端关闭。
fn receive(
  name : String,
  path : String,
  text : String,
  request~ : (@websocket.Request) -> @websocket.Request = r => r,
) -> Check {
  talk(
    name,
    path,
    (events, _) => {
      events ==
      [Connected(protocol=None), Text(text), Closed(code=1000, reason="")]
    },
    request~,
    on_event=(socket, event) => if event is Text(_) { socket.close() },
  )
}

///|
/// 只期望一次失败。
fn refuse(
  name : String,
  path : String,
  expect : (Platform) -> @websocket.WebSocketError,
  request~ : (@websocket.Request) -> @websocket.Request = r => r,
) -> Check {
  talk(
    name,
    path,
    (events, platform) => events == [Failed(expect(platform))],
    request~,
  )
}

///|
/// 读服务器的状态，交给 `f`。
fn Runner::stats(self : Runner, f : (Map[String, Json]) -> Unit) -> Unit {
  let app = self.app
  self.client.connect(@websocket.Request::new(self.base + "/stats"), (
    socket,
    event,
  ) => {
    if event is Text(text) {
      socket.cancel()
      let json = @json.parse(text) catch { _ => Json::null() }
      let map = if json is Object(map) { map } else { {} }
      app.after(0.0, _ => f(map)) |> ignore
    }
  })
  |> ignore
}

///|
/// 等服务器状态满足 `ready`，最多 5 秒，再把最后的状态交给 `f`。
fn Runner::wait_stats(
  self : Runner,
  ready : (Map[String, Json]) -> Bool,
  f : (Map[String, Json]) -> Unit,
  tries~ : Int32 = 50,
) -> Unit {
  self.stats(stats => {
    if ready(stats) || tries == 0 {
      f(stats)
    } else {
      self.app.after(100.0, _ => self.wait_stats(ready, f, tries=tries - 1))
      |> ignore
    }
  })
}

///|
/// 服务器上没有残留的连接。浏览器里对方不回应关闭时，要等浏览器自己放弃才断开，
/// 不算残留。
fn no_leftovers(stats : Map[String, Json]) -> Bool {
  guard stats.get("live") is Some(Array(paths)) else { return false }
  paths.all(path => @host.WEB && path == "/silent")
}

///|
fn number(map : Map[String, Json], key : String) -> Int32 {
  if map.get(key) is Some(Number(n, ..)) {
    n.to_int()
  } else {
    -1
  }
}

///|
let checks : Array[Check] = [
  echo("文字：ASCII、汉字、表情，次序不变", [
    Text("hello"),
    Text("你好，世界"),
    Text("👨‍👩‍👧 e\u0301"),
  ]),
  echo("文字里的 NUL", [Text("a\u0000b")]),
  echo("二进制：所有字节值", [
    Binary(Bytes::makei(256, i => i.to_byte())),
  ]),
  echo("空的文字消息", [Text(""), Text("后面还有")]),
  echo("空的二进制消息", [Binary(b""), Binary(b"x")]),
  echo("1 MiB 二进制", [
    Binary(Bytes::makei(1048576, i => (i * 31 + (i >> 8)).to_byte())),
  ]),
  echo("1 MiB 文字（汉字）", [Text("汉".repeat(349525) + "x")]),
  receive(
    "分片的消息合成一条，中间夹着 ping", "/fragments", "分片的消息",
  ),
  receive("回应服务器的 ping", "/ping", "pong are you there"),
  talk("1000 条消息之后关闭，次序不变", "/burst?n=1000", (events, _) => {
    events.length() == 1002 &&
    events[1:1001].to_owned() ==
    Array::makei(1000, i => @websocket.Event::Text(i.to_string())) &&
    events[1001] == Closed(code=1000, reason="burst")
  }),
  talk(
    "子协议：服务器选中第二个",
    "/echo",
    (events, _) => {
      events ==
      [Connected(protocol=Some("superchat")), Closed(code=1000, reason="")]
    },
    request=r => { ..r, protocols: ["other", "superchat"], },
    on_event=(socket, event) => if event is Connected(..) { socket.close() },
  ),
  refuse(
    "子协议：服务器选了没有请求过的",
    "/echo?protocol=nope",
    _ => Unavailable,
    request=r => { ..r, protocols: ["chat"], },
  ),
  talk(
    "服务器关闭：码和原因",
    "/close?code=4001&reason=%E5%86%8D%E8%A7%81",
    (events, _) => {
      events == [Connected(protocol=None), Closed(code=4001, reason="再见")]
    },
  ),
  talk("服务器关闭：没有码", "/close", (events, _) => {
    events is [Connected(..), Closed(code=1005, reason="")]
  }),
  talk(
    "服务器在回显之后关闭",
    "/close-after",
    (events, _) => {
      events is [Connected(..), Text("最后一条"), Closed(code=4002, ..)]
    },
    on_event=(socket, event) => {
      if event is Connected(..) {
        socket.send_text("最后一条") |> ignore
      }
    },
  ),
  {
    // 关得太早会丢掉最后几条消息，但不是每次都丢，所以连续做 20 次
    name: "本端关闭：先发完 3 MiB，服务器收到码和原因，连续 20 次",
    run: (r, done) => {
      let data = Bytes::make(1048576, b'\x07')
      fn round(i : Int32) -> Unit {
        // 每次用不同的码，才不会把上一次的记录当成这一次的
        let code = 4300 + i
        r.client.connect(@websocket.Request::new(r.base + "/sink"), (
          socket,
          event,
        ) => {
          match event {
            Connected(..) => {
              for _ in 0..<3 {
                socket.send_bytes(data) |> ignore
              }
              socket.close(code~, reason="走了")
            }
            Closed(..) =>
              // 有的平台发出关闭帧就算结束，这时服务器可能还没读完
              r.wait_stats(stats => number(stats, "closeCode") == code, stats => {
                if number(stats, "closeCode") != code {
                  done(
                    false,
                    "第 \{i + 1} 次：服务器没有收到关闭帧",
                  )
                  return
                }
                let received = number(stats, "received")
                let ok = event == Closed(code~, reason="走了") &&
                  stats.get("closeReason") == Some("走了") &&
                  received == 3145728
                if ok && i < 19 {
                  round(i + 1)
                } else {
                  done(
                    ok,
                    "第 \{i + 1} 次：\{show([event])}，服务器收到 \{received} 字节",
                  )
                }
              })
            _ => done(false, "第 \{i + 1} 次：\{show([event])}")
          }
        })
        |> ignore
      }

      round(0)
    },
  },
  talk(
    "服务器不回应关闭：5 秒后按本端的码结束",
    "/silent",
    (events, _) => {
      events is [Connected(..), Closed(code=3000, reason="等不到")]
    },
    on_event=(socket, event) => {
      if event is Connected(..) {
        socket.close(code=3000, reason="等不到")
      }
    },
  ),
  {
    name: "连接被拒绝",
    run: (r, done) => {
      r.client.connect(@websocket.Request::new("ws://127.0.0.1:1/"), (_, event) => {
        done(event == Failed(Unavailable), show([event]))
      })
      |> ignore
    },
  },
  refuse("握手返回 401", "/reject?status=401", p => {
    if p.handshake {
      Rejected(401)
    } else {
      Unavailable
    }
  }),
  talk(
    "握手返回 302，不跟随",
    "/reject?status=302",
    (events, p) => {
      if p.handshake {
        events == [Failed(Rejected(302))]
      } else {
        // Safari 会跟随
        events is ([Failed(Unavailable)] | [Connected(..), Closed(..)])
      }
    },
    on_event=(socket, event) => if event is Connected(..) { socket.close() },
  ),
  refuse("Sec-WebSocket-Accept 不对", "/bad-accept", _ => Unavailable),
  talk(
    "握手的响应头没完没了",
    "/endless-head",
    // 有的平台自己不限大小，由连接时限结束
    (events, _) => events is [Failed(Unavailable | Timeout)],
    request=r => { ..r, connect_timeout_ms: 2000, },
  ),
  talk("服务器不发关闭帧就断开", "/drop?ms=100", (events, _) => {
    events is [Connected(..), Failed(Unavailable)]
  }),
  talk(
    "文字不是合法的 UTF-8",
    "/bad-utf8",
    (events, _) => {
      events is [Connected(..), Failed(Unavailable)] ||
      // OkHttp 把不合法的字节换成 U+FFFD，不断开
      events is [Connected(..), Text("a\u{FFFD}\u{FFFD}"), Closed(..)]
    },
    on_event=(socket, event) => if event is Text(_) { socket.close() },
  ),
  receive("正好等于最大消息", "/big?n=1000&text=1", "b".repeat(1000), request=r => {
    ..r,
    max_message_bytes: 1000,
  }),
  talk(
    "超过最大消息",
    "/big?n=1001",
    (events, _) => events is [Connected(..), Failed(TooLarge)],
    request=r => { ..r, max_message_bytes: 1000, },
  ),
  {
    name: "只声明了 4 GB 的帧：不等内容就断开",
    run: (r, done) => {
      let start = r.app.now()
      let events = []
      r.client.connect(
        {
          ..@websocket.Request::new(r.base + "/declare?n=4000000000"),
          max_message_bytes: 1000,
        },
        (socket, event) => {
          events.push(event)
          if event is Connected(..) {
            r.app.after(1000.0, _ => {
              if socket.state() is Open {
                socket.cancel()
                done(!r.platform.early_limit, "没有提前拒绝")
              }
            })
            |> ignore
          } else {
            done(
              events is [Connected(..), Failed(TooLarge | Unavailable)],
              "\{show(events)}，\{(r.app.now() - start).to_int()} ms",
            )
          }
        },
      )
      |> ignore
    },
  },
  refuse("连接超时", "/stall", _ => Timeout, request=r => {
    ..r,
    connect_timeout_ms: 500,
  }),
  {
    name: "连接中关闭：不在调用里回调，只有一次 Closed",
    run: (r, done) => {
      let events = []
      let socket = r.client.connect(
        @websocket.Request::new(r.base + "/stall"),
        (_, event) => events.push(event),
      )
      r.app.after(100.0, _ => {
        socket.close(code=3001, reason="不等了")
        let synchronous = !events.is_empty()
        r.app.after(400.0, _ => {
          done(
            !synchronous &&
            events == [Closed(code=3001, reason="不等了")] &&
            socket.state() is Closed,
            show(events),
          )
        })
        |> ignore
      })
      |> ignore
    },
  },
  {
    name: "取消：连接中和连上之后都不再回调",
    run: (r, done) => {
      let events = []
      let waiting = r.client.connect(
        @websocket.Request::new(r.base + "/stall"),
        (_, event) => events.push(event),
      )
      let busy = r.client.connect(
        @websocket.Request::new(r.base + "/burst?n=20000"),
        (socket, event) => {
          if event is Text("3") {
            socket.cancel()
          } else if socket.state() is Closed {
            events.push(event)
          }
        },
      )
      r.app.after(100.0, _ => {
        waiting.cancel()
        r.app.after(500.0, _ => {
          done(
            events.is_empty() && busy.state() is Closed && !busy.send_text("x"),
            show(events),
          )
        })
        |> ignore
      })
      |> ignore
    },
  },
  {
    name: "关闭客户端：不再回调，之后的连接得到 Canceled",
    run: (r, done) => {
      let client = (r.make_client)()
      let events = []
      client.connect(@websocket.Request::new(r.base + "/burst?n=20000"), (
        _,
        event,
      ) => {
        if event is Text("3") {
          client.close()
          client.connect(@websocket.Request::new(r.base + "/echo"), (_, event) => {
            events.push(event)
          })
          |> ignore
          r.app.after(300.0, _ => {
            done(events == [Failed(Canceled)], show(events))
          })
          |> ignore
        } else if !(event is (Connected(..) | Text("0" | "1" | "2"))) {
          events.push(event)
        }
      })
      |> ignore
    },
  },
  {
    name: "未发完的字节数：对方不收时大于 0，发完归零；超过上限不发送",
    run: (r, done) => {
      let data = Bytes::make(8388608, b'\x01')
      r.client.connect(@websocket.Request::new(r.base + "/sink?slow=700"), (
        socket,
        event,
      ) => {
        guard event is Connected(..) else { return }
        let first = socket.send_bytes(data)
        let second = socket.send_bytes(data)
        let third = socket.send_bytes(data)
        r.app.after(300.0, _ => {
          let middle = socket.buffered_bytes()
          r.app.after(3000.0, _ => {
            let last = socket.buffered_bytes()
            socket.cancel()
            done(
              first &&
              second &&
              !third &&
              (middle > 0 || !r.platform.progress) &&
              last == 0,
              "\{first} \{second} \{third}，\{middle} → \{last}",
            )
          })
          |> ignore
        })
        |> ignore
      })
      |> ignore
    },
  },
  {
    name: "请求头和 User-Agent",
    run: (r, done) => {
      r.client.connect(
        {
          ..@websocket.Request::new(r.base + "/headers"),
          headers: [("X-Token", "abc def"), ("Cookie", "a=1; b=2")],
        },
        (socket, event) => {
          match event {
            Text(text) => {
              socket.cancel()
              let list = @json.parse(text) catch { _ => Json::null() }
              let has = (name : String, value : (String) -> Bool) => {
                list is Array(list) &&
                list.any(item => {
                  item is [String(n), String(v)] && n == name && value(v)
                })
              }
              done(
                has("x-token", v => v == "abc def") &&
                has("cookie", v => v == "a=1; b=2") &&
                has("user-agent", v => {
                  v.contains("/") &&
                  !v.contains("okhttp") &&
                  !v.contains("CFNetwork")
                }),
                text,
              )
            }
            Failed(error) =>
              done(error is Unsupported && !r.platform.handshake, show([event]))
            _ => ()
          }
        },
      )
      |> ignore
    },
  },
  {
    name: "心跳：没有回应时断开",
    run: (r, done) => {
      r.client.connect(
        {
          ..@websocket.Request::new(r.base + "/silent"),
          ping_interval_ms: 1000,
        },
        (socket, event) => {
          match event {
            Connected(..) if !r.platform.heartbeat => {
              socket.cancel()
              done(true, "本平台不检查")
            }
            Connected(..) => ()
            _ =>
              done(
                event == Failed(Timeout) ||
                (event == Failed(Unsupported) && !r.platform.handshake),
                show([event]),
              )
          }
        },
      )
      |> ignore
    },
  },
  {
    name: "心跳：有回应时保持连接",
    run: (r, done) => {
      r.client.connect(
        { ..@websocket.Request::new(r.base + "/echo"), ping_interval_ms: 1000, },
        (socket, event) => {
          if event is Connected(..) {
            r.app.after(3500.0, _ => {
              let open = socket.state() is Open
              socket.cancel()
              done(
                open,
                if open {
                  "3.5 秒后仍然连着"
                } else {
                  "已断开"
                },
              )
            })
            |> ignore
          } else {
            done(
              event == Failed(Unsupported) && !r.platform.handshake,
              show([event]),
            )
          }
        },
      )
      |> ignore
    },
  },
  {
    name: "证书不受信任",
    run: (r, done) => {
      // 服务器带证书启动时才有这个端口
      r.client.connect(@websocket.Request::new("wss://127.0.0.1:8790/echo"), (
        _,
        event,
      ) => {
        done(
          event == Failed(if r.platform.tls { Tls } else { Unavailable }),
          show([event]),
        )
      })
      |> ignore
    },
  },
  {
    name: "同时 20 条连接",
    run: (r, done) => {
      let closed = Ref(0)
      let failed = Ref(0)
      for i in 0..<20 {
        r.client.connect(@websocket.Request::new(r.base + "/echo"), (
          socket,
          event,
        ) => {
          match event {
            Connected(..) => socket.send_text(i.to_string()) |> ignore
            Text(text) if text == i.to_string() => socket.close()
            Closed(..) => closed.val += 1
            _ => failed.val += 1
          }
          if closed.val + failed.val == 20 {
            done(failed.val == 0, "\{closed.val} 条正常关闭")
          }
        })
        |> ignore
      }
    },
  },
  {
    name: "连续连接断开 200 次：线程和句柄不增长，服务器上没有残留",
    run: (r, done) => {
      let measure = () => r.platform.resources.map(f => f())
      let failures = Ref(0)
      fn cycle(i : Int32, before : (Int32, Int32)?) -> Unit {
        // 前 20 次之后再记起点，线程池等一次性的开销不算
        let before = if i == 20 { measure() } else { before }
        if i == 220 {
          r.app.after(500.0, _ => {
            r.wait_stats(no_leftovers, stats => {
              let after = measure()
              let ok = match (before, after) {
                (Some((t0, f0)), Some((t1, f1))) => t1 <= t0 + 2 && f1 <= f0 + 2
                _ => true
              }
              done(
                ok && failures.val == 0 && no_leftovers(stats),
                "线程和句柄 \{@debug.to_string(before)} → \{@debug.to_string(after)}，失败 \{failures.val} 次，服务器上剩 \{stats.get("live").unwrap_or(Json::null()).stringify()}",
              )
            })
          })
          |> ignore
          return
        }
        // 轮流用三种方式结束：正常关闭、连上后取消、连接中取消
        let next = () => r.app.after(0.0, _ => cycle(i + 1, before)) |> ignore
        let socket = r.client.connect(
          @websocket.Request::new(r.base + "/echo"),
          (socket, event) => {
            match event {
              Connected(..) if i % 3 == 0 => socket.close()
              Connected(..) => {
                socket.cancel()
                next()
              }
              Closed(..) => next()
              _ => {
                failures.val += 1
                next()
              }
            }
          },
        )
        if i % 3 == 2 {
          socket.cancel()
          next()
        }
      }

      cycle(0, None)
    },
  },
]

///|
/// 单项检查的时限，毫秒。
const DEADLINE_MS : Double = 30000.0

///|
/// 依次运行全部检查（`only` 非空时只跑名字里含有它的），每完成一项调用 `on_outcome`，全部
/// 完成后调用 `on_finished`。`base` 是服务地址，例如 `ws://127.0.0.1:8789`。
pub fn run(
  app : @ui.App,
  make_client : () -> @websocket.Client,
  platform : Platform,
  base : String,
  on_outcome : (Outcome) -> Unit,
  on_finished : (Array[Outcome]) -> Unit,
  only~ : String = "",
) -> Unit {
  let runner : Runner = {
    app,
    make_client,
    client: make_client(),
    platform,
    base,
  }
  let selected = checks.filter(check => check.name.contains(only))
  let outcomes = []
  fn next(index : Int32) -> Unit {
    guard selected.get(index) is Some(check) else {
      runner.client.close()
      on_finished(outcomes)
      return
    }
    let finished = Ref(false)
    let finish = (ok : Bool, detail : String) => {
      if finished.val {
        return
      }
      finished.val = true
      let outcome : Outcome = { name: check.name, ok, detail, }
      outcomes.push(outcome)
      on_outcome(outcome)
      app.after(0.0, _ => next(index + 1)) |> ignore
    }
    let timer = app.after(DEADLINE_MS, _ => finish(false, "没有结果"))
    (check.run)(runner, (ok, detail) => {
      timer.cancel()
      finish(ok, detail)
    })
  }

  next(0)
}
