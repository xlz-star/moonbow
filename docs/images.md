# 图片

`@ui.img(source)` 显示一张图片。解码、下载和释放由框架负责，应用只给来源和尺寸。

| 来源 | 说明 |
| --- | --- |
| `File(path)` | 图片文件 |
| `Data(key~, bytes~)` | 内存里的编码数据，`key` 标识这份数据 |
| `Rgba(key~, width~, height~, pixels~)` | 程序生成的像素 |
| `ImageSource::url(url, headers?)` | 网络图片，要先接上下载器 |
| `ImageSource::asset(name)` | 随应用打包的图片，按窗口缩放选分辨率 |

## 随包图片

在 `moonbow.json` 的 `assets` 里[声明](assets.md)后，直接写资源名，不用另外设置，也不用导入 `assets` 包：

```mbt nocheck
@ui.img(@ui.ImageSource::asset("icons/logo.png"))
```

- 旁边有 `2.0x/logo.png` 这样的高分辨率版本时，按窗口缩放[选用](assets.md#分辨率)。没给尺寸时按 1 倍图的尺寸布局：40x20 的 `logo.png` 和 80x40 的 `2.0x/logo.png` 都占 40x20 逻辑像素。
- 窗口移到缩放不同的显示器时换用合适的版本，换好之前接着画旧的，布局不变。
- 找不到资源时显示 `fallback`，`Window::image_error` 给出资源名。
- 文件在需要解码时才读，每次解码读一次。
- `mb run --watch` 时保存图片立即换成新的。

## 网络图片

应用启动时接一次下载器：

```mbt nocheck
// moon.pkg 里导入 "xlz-star/moonbow/http/system" @http_system
@http_system.client(app).serve_images()
```

之后直接用地址：

```mbt nocheck
@ui.img(@ui.ImageSource::url("https://example.com/cover.jpg"))
.size(120.0)
.object_fit(Cover)
.loading(spinner)
.fallback(broken_icon)
```

- 同一地址只按地址区分，请求头不同（例如换了令牌）的算同一张。几处、几个窗口同时要时只下载一次。
- 最多同时下载 6 张，其余排队。还没下完就不再显示的取消。
- 非 2xx、超时（12 秒）、超出大小（`serve_images(max_bytes=...)`，默认 16 MiB）、连不上、数据不是图片都算失败，显示 `fallback`，原因用 `Window::image_error` 取。
- 失败后调用 `Window::release_image(source)` 重试。不再显示过的图片再次出现时自动重试。
- 不用 `http` 包时，用 `App::set_image_fetcher` 设置自己的下载器：收到请求和完成回调，返回取消函数。
- 浏览器里没设置下载器时由浏览器直接取图，不能带请求头，也没有大小和时间限制。设不设都受跨域规则限制。

## 什么时候加载

宽高都给了的图片在滚进可视范围时才加载，没加载完就滚出去的取消。没给全尺寸的图片要靠原图尺寸布局，进入布局就加载，留在布局里就不取消。长列表里的图片最好给出宽高，或者放进虚拟列表。

要预先加载，在绘制之外（例如点击处理里）调用 `Window::image_size(source)`。

## 自然尺寸

没给宽高时，图片占它的自然尺寸，单位是逻辑像素；只给一边时按宽高比算另一边。`shrink_to_fit` 不超过它，`object_fit(ScaleDown)` 和 `object_fit(None)` 也按它摆放。

`Window::image_size(source)` 返回自然尺寸：

- `asset` 是像素尺寸除以选中版本的倍率，四舍五入到整数（布局用没取整的值）。换到别的缩放时不变。
- 其他来源就是原图的像素尺寸。

## 按显示尺寸解码

图片按“显示尺寸乘以窗口缩放”解码：从原图起逐级减半，停在仍不小于显示尺寸的最后一层。4032x3024 的照片显示成 120x90（2 倍屏）时，内存从 65 MB 降到 0.3 MB，画面和用原图一样。

- 布局始终按自然尺寸算，和解码成多大无关。
- 放大到不够清晰时在后台重新解码，期间接着画旧图。
- 缩小满一秒才丢掉用不到的几层，不重新解码。
- 同一张图以几个尺寸同时出现时，共用够最大那处用的一份。

解码过程本身仍要先解出整张原图，用完即释放。

## 缓存

解码后的图片（连同 mipmap）和网络图片留着重新解码用的编码数据，所有窗口合计不超过 100 MiB，用 `App::set_image_cache_limit(bytes)` 修改，`App::image_cache_bytes()` 查看。GPU 纹理另占同样多的显存，不计入。

- 超出时先淘汰最久没显示的，再次显示时重新加载。淘汰后仍记得原图尺寸，布局不会跳动。
- 最近一帧还在显示的从不淘汰，即使超限，包括沿用上一帧结果的缓存视图。
- 移动端收到系统的内存警告时，清掉所有没在显示的图片。应用也可以自己调用 `App::clear_unused_images()`。

自己录制和重放场景时，用 `Window::record_paint`（或 `Window::capture_paint`）和 `Window::replay_recording`，不要直接用 `Scene::record_since`、`Scene::replay`：前者持有用到的图片，隔多久重放都不会空白。`kit` 的 `PageSnapshot` 就是这样做的。录制持有的像素在图片被淘汰后不计入上限，录制释放时一起释放。
