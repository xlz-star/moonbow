// 网络图片的下载：排队、合并相同的地址、取消。实际的收发由可以替换的下载器完成，
// `http` 包的 `Client::serve_images` 提供一个。下载队列归 `App`，所有窗口共用。

///|
/// 下载一张图片的请求。
pub(all) struct ImageRequest {
  url : String
  headers : Array[(String, String)]
}

///|
/// 图片下载器：收到请求和完成回调，返回取消下载的函数。
///
/// 在主线程上调用，完成时也在主线程上回调一次：成功给编码数据（PNG、JPEG 等），
/// 失败给说明原因的文字。取消之后不必再回调。
pub type ImageFetcher = (ImageRequest, (Result[Bytes, String]) -> Unit) -> () -> Unit

///|
/// 同时进行的下载数，其余的排队。
let max_image_downloads : Int32 = 6

///|
/// 一个地址的下载，几处同时要时合用一份。
priv struct ImageDownload {
  request : ImageRequest
  /// 等结果的（编号, 回调）
  waiters : Array[(Int32, (Result[Bytes, String]) -> Unit)]
  /// 已经交给下载器，否则还在排队
  mut started : Bool
  mut done : Bool
  mut abort : () -> Unit
}

///|
/// 设置 `ImageSource::Url` 的下载器。用 `http` 包的话，直接调用
/// `Client::serve_images`。之前加载失败的网络图片会重试；进行中的下载不受影响。
///
/// 框架负责合并相同的地址、限制同时下载的数量（6 个）、取消不再显示的图片，以及
/// 解码和缓存；下载器只管取回数据，自己检查状态码、时限和大小。
pub fn App::set_image_fetcher(self : App, fetcher : ImageFetcher) -> Unit {
  self.images.fetcher = Some(fetcher)
  for window in self.windows {
    window.retry_downloads()
  }
}

///|
/// 登记一个下载，返回取消它的函数。之后由 `start_image_downloads` 开始。
fn App::queue_image_download(
  self : App,
  request : ImageRequest,
  on_done : (Result[Bytes, String]) -> Unit,
) -> () -> Unit {
  let cache = self.images
  let download = cache.downloads.get_or_init(request.url, () => {
    request,
    waiters: [],
    started: false,
    done: false,
    abort: () => (),
  })
  let id = self.next_id()
  download.waiters.push((id, on_done))
  () => {
    download.waiters.retain(waiter => waiter.0 != id)
    if download.waiters.is_empty() && !download.done {
      self.end_image_download(download)
      (download.abort)()
    }
  }
}

///|
fn App::end_image_download(self : App, download : ImageDownload) -> Unit {
  download.done = true
  self.images.downloads.remove(download.request.url)
  if download.started {
    self.images.running -= 1
  }
}

///|
/// 有空位时按先后开始排队的下载。
fn App::start_image_downloads(self : App) -> Unit {
  let cache = self.images
  guard cache.fetcher is Some(fetch) else { return }
  while cache.running < max_image_downloads {
    guard cache.downloads.values().find_first(d => !d.started) is Some(download) else {
      break
    }
    download.started = true
    cache.running += 1
    let abort = fetch(download.request, result => {
      guard !download.done else { return }
      self.end_image_download(download)
      self.update(() => {
        for waiter in download.waiters {
          (waiter.1)(result)
        }
      })
      self.start_image_downloads()
    })
    if !download.done {
      download.abort = abort
    }
  }
}
