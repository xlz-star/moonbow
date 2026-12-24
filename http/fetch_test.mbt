// `Client::fetch`：在异步任务里等响应。

///|
/// 一直不响应的网络栈：记下发起和中止的次数。
priv struct Silent {
  mut started : Int32
  mut stopped : Int32
}

///|
impl @http.Transport for Silent with fn start(self, _, _) {
  self.started += 1
  () => self.stopped += 1
}

///|
impl @http.Transport for Silent with fn close(_) {
  ()
}

///|
fn json_response(status : Int32, text : String) -> @http.Response {
  { status, headers: [], body: @utf8.encode(text), }
}

///|
/// 文章页：先请求目录，再同时请求每篇文章，边加载边更新界面。
priv struct Articles {
  client : @http.Client
  mut state : String
  mut titles : Array[String]
  mut loading : @ui.Task[Unit]?
}

///|
suberror LoadError {
  /// 服务器返回的状态码不是 200
  BadStatus(Int32)
  /// 正文不是预期的 JSON
  BadBody
}

///|
async fn load_json(client : @http.Client, url : String) -> Json {
  let response = client.fetch(@http.Request::new(url))
  if response.status != 200 {
    raise BadStatus(response.status)
  }
  @json.parse(@utf8.decode(response.body)) catch {
    _ => raise BadBody
  }
}

///|
fn Articles::load(self : Articles, cx : @ui.Context[Articles]) -> Unit {
  if self.loading is Some(task) {
    task.cancel()
  }
  let client = self.client
  self.state = "加载中"
  cx.notify()
  self.loading = Some(
    cx.spawn((this, app) => {
      let state = try {
        guard load_json(client, "https://a/index") is Array(ids) else {
          raise BadBody
        }
        let titles = app.wait_all(
          ids.map(id => {
            () => {
              guard load_json(client, "https://a/\{id.stringify()}")
                is { "title": String(title), .. } else {
                raise BadBody
              }
              title
            }
          }),
        )
        this.update(app, (page, _) => page.titles = titles)
        "共 \{titles.length()} 篇"
      } catch {
        BadStatus(status) => "服务器出错 \{status}"
        BadBody => "数据格式不对"
        err => "网络出错：\{err}"
      }
      this.update(app, (page, cx) => {
        page.state = state
        cx.notify()
      })
    }),
  )
}

///|
impl @ui.Render for Articles with fn render(self, _window, cx) {
  @ui.div()
  .id("reload")
  .on_click(cx.listener((page, _, _, cx) => page.load(cx)))
  .child(self.state)
  .children(self.titles.map(title => @ui.div().child(title)))
  .into_any()
}

///|
fn articles(client : @http.Client) -> (@ui.Context[Articles]) -> Articles {
  cx => {
    let page = { client, state: "", titles: [], loading: None, }
    page.load(cx)
    page
  }
}

///|
test "请求、解析、再请求、更新界面；出错时显示原因，点一下重新加载" {
  @testing.run(iterations=3, t => {
    let mut broken = true
    let client = @http.Client::mock(t.app(), outgoing => {
      match outgoing.url {
        "https://a/index" => Ok(json_response(200, "[1, 2]"))
        "https://a/1" => Ok(json_response(200, "{\"title\": \"甲\"}"))
        _ if broken => Ok(json_response(500, ""))
        _ => Ok(json_response(200, "{\"title\": \"乙\"}"))
      }
    })
    t.mount(articles(client)) |> ignore
    t.expect_one(@testing.by_text("加载中"))
    t.run_until_parked()
    t.expect_one(@testing.by_text("服务器出错 500"))
    t.expect_none(@testing.by_text("甲"))
    broken = false
    t.tap(@testing.by_id("reload"))
    t.run_until_parked()
    t.expect_one(@testing.by_text("共 2 篇"))
    t.expect_one(@testing.by_text("甲"))
    t.expect_one(@testing.by_text("乙"))
  })
}

///|
test "取消任务时中止请求；页面释放、超时也一样" {
  @testing.run(t => {
    let app = t.app()
    let network = { started: 0, stopped: 0, }
    let client = @http.Client::new(app, network)
    let log = []
    let task = app.spawn(_ => {
      defer log.push("清理")
      client.fetch(@http.Request::new("https://a/"))
    })
    t.pump()
    assert_eq((network.started, network.stopped), (1, 0))
    task.cancel()
    assert_eq((network.started, network.stopped), (1, 1))
    assert_eq(log, ["清理"])
    let page = app.new_entity(articles(client))
    t.pump()
    app.release(page)
    assert_eq((network.started, network.stopped), (2, 2))
    app.spawn(app => {
      (app.with_timeout(10.0, () => {
        client.fetch(@http.Request::new("https://a/"))
      })
      |> ignore) catch {
        err => log.push("\{err}")
      }
    })
    |> ignore
    t.pump()
    t.pump(ms=10.0)
    assert_eq((network.started, network.stopped), (3, 3))
    assert_eq(log, ["清理", "等待超时"])
    assert_eq(app.pending_work().timers, 0)
  })
}

///|
test "请求失败抛出 HttpError" {
  @testing.run(t => {
    let app = t.app()
    let client = @http.Client::mock(app, _ => Err(Tls))
    let errors = []
    app.spawn(_ => {
      for url in ["https://a/", "ftp://a/"] {
        try client.fetch(@http.Request::new(url)) catch {
          err => errors.push(err)
        } noraise {
          _ => errors.push(Unavailable)
        }
      }
    })
    |> ignore
    t.run_until_parked()
    assert_eq(errors, [Tls, InvalidRequest])
  })
}
