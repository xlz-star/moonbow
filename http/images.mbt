///|
/// 用这个客户端下载界面里的网络图片（`@ui.ImageSource::url`），应用启动时调用一次。
/// `max_bytes` 是单张图片编码数据的上限。
///
/// 每张图片的时限是 `DEFAULT_TIMEOUT_MS`，跟随重定向。非 2xx、超时、超出大小等都算
/// 加载失败，图片显示 `Img::fallback`，原因见 `@ui.Window::image_error`。
pub fn Client::serve_images(
  self : Client,
  max_bytes~ : Int32 = DEFAULT_MAX_BYTES,
) -> Unit {
  self.app.set_image_fetcher((request, on_done) => {
    let task = self.send(
      Request::new(
        request.url,
        headers=request.headers,
        max_bytes~,
        follow_redirects=true,
      ),
      result => {
        on_done(
          match result {
            Ok({ status, body, .. }) if status >= 200 && status < 300 =>
              Ok(body)
            Ok({ status, .. }) => Err("图片下载失败：HTTP \{status}")
            Err(error) =>
              Err(
                "图片下载失败：" + image_error_reason(error, max_bytes),
              )
          },
        )
      },
    )
    () => task.cancel()
  })
}

///|
fn image_error_reason(error : HttpError, max_bytes : Int32) -> String {
  match error {
    Timeout => "超过 \{DEFAULT_TIMEOUT_MS / 1000} 秒没有下完"
    TooLarge => "超过大小上限 \{max_bytes} 字节"
    _ => "\{error}"
  }
}
