///|
fn png(width : Int32, height : Int32) -> Bytes {
  let image = @moonimage.Image::of(
    width,
    height,
    Rgba8,
    Bytes::make(width * height * 4, b'\xFF'),
  ) catch {
    _ => abort("构造图片失败")
  }
  @moonimage.encode(image, Png) catch {
    _ => abort("编码失败")
  }
}

///|
/// 不自动回应的传输：测试逐个决定每个请求的结果。
struct Server {
  requests : Array[Pending]
}

///|
struct Pending {
  outgoing : @http.Outgoing
  sink : @http.Sink
  mut canceled : Bool
}

///|
impl @http.Transport for Server with fn start(self, outgoing, sink) {
  let pending = { outgoing, sink, canceled: false, }
  self.requests.push(pending)
  () => pending.canceled = true
}

///|
impl @http.Transport for Server with fn close(_) {
  ()
}

///|
fn Pending::reply(self : Pending, status : Int32, body : Bytes) -> Unit {
  self.sink.head(status, [])
  self.sink.chunk(body[:])
  self.sink.finish(Ok(()))
}

///|
let fallback : @scene.Rgba = @scene.rgb(0x123456U)

///|
/// 一个应用、一个窗口和假时钟。
struct Fixture {
  app : @ui.App
  window : @ui.Window
  now : Ref[Double]
}

///|
fn Fixture::new() -> Fixture {
  let app = @ui.App::new()
  let now = Ref(0.0)
  app.set_clock(() => now.val)
  { app, window: @ui.Window::new(app), now, }
}

///|
fn server(f : Fixture, max_bytes? : Int32) -> Server {
  let server : Server = { requests: [], }
  @http.Client::new(f.app, server).serve_images(max_bytes?)
  server
}

///|
/// 显示这些地址的图片，每张 20x20，横着排。
fn Fixture::draw(self : Fixture, urls : Array[String]) -> Unit {
  let row = @ui.div().flex_row()
  for url in urls {
    row.child(
      @ui.img(@ui.ImageSource::url(url))
      .size(20.0)
      .fallback(@ui.div().size_full().bg(fallback)),
    )
    |> ignore
  }
  self.window.draw(row.into_any(), 400.0, 100.0, 1.0)
}

///|
/// 交付到点的定时器和解完的图片，再画一帧。
fn Fixture::settle(self : Fixture, urls : Array[String]) -> Unit {
  self.app.poll_background() |> ignore
  self.app.wait_background()
  self.draw(urls)
}

///|
fn Fixture::shown(self : Fixture) -> Int32 {
  self.window.scene().images().length()
}

///|
fn Fixture::fallbacks(self : Fixture) -> Int32 {
  self.window
  .scene()
  .quads()
  .iter()
  .filter(quad => quad.background == Solid(fallback))
  .count()
}

///|
fn Fixture::error(self : Fixture, url : String) -> String? {
  self.window.image_error(@ui.ImageSource::url(url))
}

///|
test "网络图片：下载、按显示尺寸解码、显示，请求头原样发出" {
  let f = Fixture::new()
  let seen : Array[@http.Outgoing] = []
  let body = png(256, 256)
  @http.Client::mock(f.app, outgoing => {
    seen.push(outgoing)
    Ok({ status: 200, headers: [], body, })
  }).serve_images(max_bytes=1000000)
  let source = @ui.ImageSource::url("https://example.com/a.png", headers=[
    ("Authorization", "Bearer t"),
  ])
  let draw = () => {
    f.window.draw(
      @ui.div().child(@ui.img(source).size(20.0)).into_any(),
      400.0,
      100.0,
      1.0,
    )
  }
  draw()
  assert_eq(f.shown(), 0)
  f.app.poll_background() |> ignore
  f.app.wait_background()
  assert_true(f.window.is_dirty())
  draw()
  assert_eq(f.shown(), 1)
  assert_eq(f.window.image_size(source), Some((256, 256)))
  let id = f.window.scene().images()[0].image
  assert_eq(f.window.atlas().image(id).map(d => d.width), Some(32))
  assert_eq(seen.length(), 1)
  assert_eq(seen[0].url, "https://example.com/a.png")
  assert_eq(seen[0].max_bytes, 1000000)
  assert_true(seen[0].headers.contains(("Authorization", "Bearer t")))
  // 放大：用留着的编码数据重新解码，不再下载
  f.window.draw(
    @ui.div().child(@ui.img(source).size(100.0)).into_any(),
    400.0,
    100.0,
    1.0,
  )
  assert_eq(f.shown(), 1)
  f.app.wait_background()
  f.window.draw(
    @ui.div().child(@ui.img(source).size(100.0)).into_any(),
    400.0,
    100.0,
    1.0,
  )
  let id = f.window.scene().images()[0].image
  assert_eq(f.window.atlas().image(id).map(d => d.width), Some(128))
  assert_eq(seen.length(), 1)
}

///|
test "网络图片：404、连不上、损坏的数据和超出大小都显示 fallback 并带原因" {
  let f = Fixture::new()
  @http.Client::mock(f.app, outgoing => {
    match outgoing.url {
      "https://a.test/404" => Ok({ status: 404, headers: [], body: png(4, 4), })
      "https://a.test/offline" => Err(Unavailable)
      "https://a.test/html" =>
        Ok({ status: 200, headers: [], body: b"<html>", })
      _ => Ok({ status: 200, headers: [], body: Bytes::make(5000, b'\x00'), })
    }
  }).serve_images(max_bytes=4096)
  let urls = [
    "https://a.test/404", "https://a.test/offline", "https://a.test/html", "https://a.test/large",
    "ftp://a.test/scheme",
  ]
  f.draw(urls)
  f.settle(urls)
  assert_eq(f.shown(), 0)
  assert_eq(f.fallbacks(), 5)
  assert_eq(f.error(urls[0]), Some("图片下载失败：HTTP 404"))
  assert_eq(
    f.error(urls[1]),
    Some("图片下载失败：连接不上服务器"),
  )
  assert_true(
    f.error(urls[2]) is Some(reason) && reason.has_prefix("图片解码失败"),
  )
  assert_eq(
    f.error(urls[3]),
    Some("图片下载失败：超过大小上限 4096 字节"),
  )
  assert_eq(
    f.error(urls[4]),
    Some("图片下载失败：地址或请求头不合法"),
  )
}

///|
test "网络图片：超时算失败，并中止传输" {
  let f = Fixture::new()
  let server = server(f)
  let url = "https://a.test/slow"
  f.draw([url])
  f.now.val = 11999.0
  f.settle([url])
  assert_eq(f.error(url), None)
  assert_eq(f.fallbacks(), 0)
  f.now.val = 12000.0
  f.settle([url])
  assert_eq(
    f.error(url),
    Some("图片下载失败：超过 12 秒没有下完"),
  )
  assert_eq(f.fallbacks(), 1)
  assert_true(server.requests[0].canceled)
}

///|
test "网络图片：同一地址同时只下载一次，几个窗口合用" {
  let f = Fixture::new()
  let server = server(f)
  let url = "https://a.test/same"
  let other = @ui.Window::new(f.app)
  let draw_other = () => {
    other.draw(
      @ui.div().child(@ui.img(@ui.ImageSource::url(url))).into_any(),
      400.0,
      100.0,
      1.0,
    )
  }
  f.draw([url, url, url])
  draw_other()
  f.draw([url, url])
  assert_eq(server.requests.length(), 1)
  // 一个窗口不要了，另一个还要：不中止
  f.draw([])
  assert_false(server.requests[0].canceled)
  f.draw([url])
  server.requests[0].reply(200, png(8, 8))
  f.settle([url])
  draw_other()
  assert_eq(f.shown(), 1)
  assert_eq(other.scene().images().length(), 1)
  assert_eq(server.requests.length(), 1)
}

///|
test "网络图片：最多同时下载 6 张，下完一张再开始下一张" {
  let f = Fixture::new()
  let server = server(f)
  let urls = Array::makei(9, i => "https://a.test/\{i}")
  f.draw(urls)
  assert_eq(server.requests.length(), 6)
  server.requests[2].reply(200, png(4, 4))
  assert_eq(server.requests.length(), 7)
  assert_eq(server.requests[6].outgoing.url, urls[6])
  server.requests[0].reply(500, b"")
  server.requests[1].reply(200, png(4, 4))
  assert_eq(server.requests.length(), 9)
  for i in 3..<9 {
    server.requests[i].reply(200, png(4, 4))
  }
  f.settle(urls)
  assert_eq(f.shown(), 8)
  assert_eq(f.fallbacks(), 1)
  assert_eq(server.requests.length(), 9)
}

///|
test "网络图片：没下完就滚出去的取消，空出来的位置给看得见的；滚回来重新下载" {
  let f = Fixture::new()
  let server = server(f)
  let offset : Ref[Float] = Ref(0.0)
  let urls = Array::makei(20, i => "https://a.test/\{i}")
  // 高 100 的滚动区域，每张 50：一次露出两张
  let draw = () => {
    let list = @ui.div().absolute().left(0.0).top(offset.val).flex_col()
    for url in urls {
      list.child(@ui.img(@ui.ImageSource::url(url)).size(50.0).flex_none())
      |> ignore
    }
    f.window.draw(
      @ui.div().size(100.0).overflow_hidden().child(list).into_any(),
      400.0,
      100.0,
      1.0,
    )
  }
  let live = () => {
    server.requests
    .iter()
    .filter(r => !r.canceled)
    .map(r => r.outgoing.url)
    .to_array()
  }
  draw()
  assert_eq(live(), [urls[0], urls[1]])
  offset.val = -50.0
  draw()
  assert_eq(live(), [urls[1], urls[2]])
  assert_true(server.requests[0].canceled)
  offset.val = -500.0
  draw()
  assert_eq(live(), [urls[10], urls[11]])
  // 取消之后才到的结果不算数
  server.requests[1].reply(200, png(4, 4))
  f.app.wait_background()
  assert_eq(f.window.image_size(@ui.ImageSource::url(urls[10])), None)
  offset.val = 0.0
  draw()
  assert_eq(live(), [urls[0], urls[1]])
  assert_eq(server.requests.length(), 7)
}

///|
test "网络图片：排队的取消之后不会再开始" {
  let f = Fixture::new()
  let server = server(f)
  let urls = Array::makei(10, i => "https://a.test/\{i}")
  f.draw(urls)
  f.draw([urls[9]])
  assert_eq(server.requests.length(), 7)
  assert_eq(server.requests[6].outgoing.url, urls[9])
  for i in 0..<6 {
    assert_true(server.requests[i].canceled)
  }
}

///|
test "网络图片：失败后释放可以重试；不再显示过的再次出现时自动重试" {
  let f = Fixture::new()
  let status = Ref(500)
  let count = Ref(0)
  @http.Client::mock(f.app, _ => {
    count.val += 1
    Ok({ status: status.val, headers: [], body: png(4, 4), })
  }).serve_images()
  let urls = ["https://a.test/flaky"]
  f.draw(urls)
  f.settle(urls)
  // 一直显示着不会反复重试
  for _ in 0..<5 {
    f.settle(urls)
  }
  assert_eq((count.val, f.fallbacks()), (1, 1))
  f.window.release_image(@ui.ImageSource::url(urls[0]))
  assert_true(f.window.is_dirty())
  f.draw(urls)
  f.settle(urls)
  assert_eq((count.val, f.fallbacks()), (2, 1))
  status.val = 200
  f.draw([])
  f.draw(urls)
  f.settle(urls)
  assert_eq((count.val, f.fallbacks(), f.shown()), (3, 0, 1))
}

///|
test "网络图片：没接下载器时失败并说明怎么接，接上之后自动重试" {
  let f = Fixture::new()
  let urls = ["https://a.test/a"]
  f.draw(urls)
  assert_true(f.window.is_dirty())
  f.draw(urls)
  assert_eq(f.fallbacks(), 1)
  assert_true(
    f.error(urls[0]) is Some(reason) && reason.contains("serve_images"),
  )
  @http.Client::mock(f.app, _ => {
    Ok({ status: 200, headers: [], body: png(4, 4), })
  }).serve_images()
  assert_true(f.window.is_dirty())
  f.draw(urls)
  f.settle(urls)
  assert_eq((f.fallbacks(), f.shown()), (0, 1))
}

///|
test "网络图片：淘汰之后再次显示时重新下载" {
  let f = Fixture::new()
  f.app.set_image_cache_limit(0)
  let count = Ref(0)
  @http.Client::mock(f.app, _ => {
    count.val += 1
    Ok({ status: 200, headers: [], body: png(64, 64), })
  }).serve_images()
  let urls = ["https://a.test/a"]
  f.draw(urls)
  f.settle(urls)
  assert_eq((count.val, f.shown()), (1, 1))
  // 在用的只剩像素，编码数据超限时丢掉
  f.draw(urls)
  let id = f.window.scene().images()[0].image
  let mut pixels = 0L
  for level in f.window.atlas().image(id).unwrap().levels {
    pixels += level.length().to_int64()
  }
  assert_eq(f.app.image_cache_bytes(), pixels)
  f.draw([])
  assert_eq(f.app.image_cache_bytes(), 0L)
  f.draw(urls)
  assert_eq(f.shown(), 0)
  f.settle(urls)
  assert_eq((count.val, f.shown()), (2, 1))
}
