# Async work and HTTP

Everything runs on the main thread. `cx.spawn` starts a task tied to the entity, and the task is cancelled when the entity is released. Waiting does not block the UI, computing does: move heavy work to `$D/docs/worker.md`.

`app/moon.pkg`

```moonbit
import {
  "moonbitlang/core/encoding/utf8",
  "moonbitlang/core/json",
  "xlz-star/moonbow/http",
  "xlz-star/moonbow/http/system" @http_system,
  "xlz-star/moonbow/kit",
  "xlz-star/moonbow/scene",
  "xlz-star/moonbow/ui",
}

import {
  "xlz-star/moonbow/testing",
} for "wbtest"

supported_targets = "native"
```

`app/quotes.mbt`

```moonbit
///|
pub let background : @scene.Rgba = @scene.rgb(0xFFFFFFU)

///|
pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  @kit.setup(app)
  let client = @http_system.client(app)
  let page = app.new_entity(cx => Page::new(client, cx))
  window.set_root(app.new_entity(_ => @kit.Root::from_view(page)))
}

///|
priv enum State {
  Loading
  Ready(Array[String])
  Failed(String)
}

///|
priv struct Page {
  client : @http.Client
  mut state : State
  mut task : @ui.Task[Unit]?
}

///|
fn Page::new(client : @http.Client, cx : @ui.Context[Page]) -> Page {
  let page = { client, state: Loading, task: None, }
  page.load(cx)
  page
}

///|
fn Page::load(self : Page, cx : @ui.Context[Page]) -> Unit {
  // Dropping a Task does not cancel it, so cancel the previous one yourself.
  if self.task is Some(task) {
    task.cancel()
  }
  self.state = Loading
  let client = self.client
  self.task = Some(
    cx.spawn((this, app) => {
      let state = fetch_quotes(client) catch { error => Failed("\{error}") }
      // `this` is weak: update does nothing if the page is already gone.
      this.update(app, (page, cx) => {
        page.state = state
        cx.notify()
      })
    }),
  )
  cx.notify()
}

///|
/// No `await`: calling an async function waits for it.
async fn fetch_quotes(client : @http.Client) -> State {
  let response = client.fetch(@http.Request::new("https://example.com/quotes"))
  // A 404 or 500 is a response, not an error.
  guard response.status == 200 else { return Failed("HTTP \{response.status}") }
  let json = @json.parse(@utf8.decode(response.body))
  guard json is Array(items) else { return Failed("Unexpected JSON") }
  Ready(
    items.filter_map(item => if item is String(s) { Some(s) } else { None }),
  )
}

///|
impl @ui.Render for Page with fn render(self, _window, cx) {
  let theme = @kit.Theme::global()
  let body = match self.state {
    Loading => @kit.v_flex().child("Loading")
    Ready(quotes) => @kit.v_flex().gap(8.0).children(quotes)
    Failed(message) =>
      @kit.v_flex()
      .gap(8.0)
      .child(message)
      .child(
        @kit.h_flex().child(
          @kit.Button::new("retry")
          .label("Retry")
          .on_click(cx.handler((this, _, cx) => this.load(cx))),
        ),
      )
  }
  body
  .size_full()
  .p(16.0)
  .bg(theme.colors.background)
  .text_color(theme.colors.foreground)
  .into_any()
}
```

`app/quotes_wbtest.mbt`

```moonbit
///|
test "shows the error, then the quotes after a retry" {
  @testing.run(setup=@kit.setup, t => {
    let mut online = false
    let client = @http.Client::mock(t.app(), _ => {
      if online {
        Ok(@http.Response::{
          status: 200,
          headers: [],
          body: b"[\"Less is more\"]",
        })
      } else {
        Err(Unavailable)
      }
    })
    t.mount(cx => Page::new(client, cx)) |> ignore
    t.expect_one(@testing.by_text("Loading"))
    t.run_until_parked()
    online = true
    t.tap(@testing.by_id("retry"))
    t.run_until_parked()
    t.expect_one(@testing.by_text("Less is more"))
  })
}
```

## Rules

- Inside a task, use only what the framework provides: `app.sleep(ms)`, `client.fetch`, `app.with_timeout`, `app.wait_all`, `app.wait_any`, `pool.run`, `app.wait_callback`. Functions from `moonbitlang/core/async`, such as `@async.sleep`, belong to another event loop and abort the program.
- State may have changed while waiting. Before storing a result, check that it still matches the current query or page.
- You cannot wait inside an `update` callback. Get the result first, then update.
- Create one `Client` for the whole app. It holds the connection pool.
- An error nobody waits for is printed, and fails the test.
- HTTP is a native plugin. `mb` writes `moonbow.plugins.lock`: commit it. In a browser, cross-origin rules apply.

More: `$D/docs/async.md`, README section "HTTP 请求", `$D/docs/websocket.md`.
