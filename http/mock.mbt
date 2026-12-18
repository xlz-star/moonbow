///|
priv struct MockTransport {
  app : @ui.App
  handler : (Outgoing) -> Result[Response, HttpError]
}

///|
impl Transport for MockTransport with fn start(self, outgoing, sink) {
  let timer = self.app.after(0.0, _ => {
    match (self.handler)(outgoing) {
      Ok(response) => {
        sink.head(response.status, response.headers)
        sink.chunk(response.body)
        sink.finish(Ok(()))
      }
      Err(error) => sink.finish(Err(error))
    }
  })
  () => timer.cancel()
}

///|
impl Transport for MockTransport with fn close(_) {
  ()
}

///|
/// 测试用的客户端：不联网，由 `handler` 根据校验过的请求给出结果，在下一次
/// `App::poll_background` 时交付。校验、User-Agent、正文上限和时限与真实
/// 客户端相同。
pub fn Client::mock(
  app : @ui.App,
  handler : (Outgoing) -> Result[Response, HttpError],
  user_agent~ : String = "",
) -> Client {
  Client::new(app, MockTransport::{ app, handler, }, user_agent~)
}
