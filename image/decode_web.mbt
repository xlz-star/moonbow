// 浏览器后端的图片解码：编码数据（或图片地址）交给浏览器的解码器
// （`createImageBitmap`），解出来的非预乘 RGBA8 经 `@jsbridge` 打成字符串送回，
// 预乘和 mip 链在 MoonBit 里生成（`mip_web.mbt`）。解码是异步的，所以任务是
// `@background.Job::deferred`，宿主在解码结束时调用 `finish_job`。

///|
/// 开始解码一份编码数据：`packed` 是 `@jsbridge.pack_bytes` 打包的字节，`length`
/// 是原始字节数。JS 一侧解完后调用宿主注册的完成回调（见 `finish_job`）。
extern "wasm" fn js_decode_data(job : Int32, packed : String, length : Int32) = "moonbow" "image_decode_data"

///|
/// 开始取一个图片地址（相对页面的 URL）并解码。
extern "wasm" fn js_decode_url(job : Int32, url : String) = "moonbow" "image_decode_url"

///|
priv struct Pending {
  job : @background.Job
  max_size : Int32
  target : Target?
}

///|
/// 解出来的图片和原图的尺寸。
priv struct Decoded {
  image : @scene.ImageData
  source : (Int32, Int32)
}

///|
/// 正在解码的任务，按任务编号索引。
let pending : Map[Int32, Pending] = Map([])

///|
/// 已完成、还没被 `take` 取走的结果。
let results : Map[Int32, Result[Decoded, String]] = Map([])

///|
/// 宿主在浏览器解码结束时调用。成功时 `error` 为空，`pixels` 是
/// `@jsbridge.pack_bytes` 打包的逐行紧密非预乘 RGBA8，`width` x `height` 个像素；
/// 失败时 `error` 是原因。任务已经取消时丢弃结果。
pub fn finish_job(
  job : Int32,
  width : Int32,
  height : Int32,
  pixels : String,
  error : String,
) -> Unit {
  guard pending.remove_and_get(job) is Some({ job: handle, max_size, target, }) &&
    !handle.is_canceled() else {
    return
  }
  results.set(
    job,
    if error.is_empty() {
      Ok({
        image: build_levels(
          @jsbridge.unpack_bytes(pixels, width * height * 4),
          width,
          height,
          max_size,
          target?,
        ),
        source: (width, height),
      })
    } else {
      Err(error)
    },
  )
  handle.finish()
}

///|
/// 解码图片文件（PNG、JPEG、GIF 第一帧、BMP、WebP 等浏览器认识的格式）的任务。
/// 浏览器里没有文件系统，`path` 是相对页面的 URL，由浏览器取回再解码。给了 `target`
/// 时只保留够它显示的尺寸，原图尺寸用 `source_size` 取。
pub fn decode_file_job(
  path : String,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
  target? : Target,
) -> @background.Job {
  let job = @background.Job::deferred()
  pending.set(job.id(), { job, max_size, target, })
  js_decode_url(job.id(), path)
  job
}

///|
/// 解码内存里的编码数据的任务，格式由浏览器识别，`target` 同 `decode_file_job`。
/// `data` 在返回前复制。
pub fn decode_job(
  data : BytesView,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
  target? : Target,
) -> @background.Job {
  let job = @background.Job::deferred()
  pending.set(job.id(), { job, max_size, target, })
  js_decode_data(job.id(), @jsbridge.pack_bytes(data), data.length())
  job
}

///|
/// 由逐行紧密排列、非预乘的 RGBA8 像素生成预乘 mip 链的任务（程序生成的图片
/// 等）。`pixels` 在返回前复制。
pub fn rgba_job(
  width : Int32,
  height : Int32,
  pixels : Bytes,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
) -> @background.Job {
  let copy = Bytes::from_array(
    FixedArray::makei(pixels.length(), i => pixels[i]),
  )
  let job = @background.Job::new(() => ())
  results.set(
    job.id(),
    Ok({
      image: build_levels(copy, width, height, max_size),
      source: (width, height),
    }),
  )
  job
}

///|
/// 已完成任务的原图尺寸（像素）；`take` 得到的图片按 `max_size` 和 `target` 可能
/// 更小。解码失败时是 (0, 0)。要在 `take` 之前调用。
pub fn source_size(job : @background.Job) -> (Int32, Int32) {
  match results.get(job.id()) {
    Some(Ok(decoded)) => decoded.source
    _ => (0, 0)
  }
}

///|
/// 取出已完成任务的图片；解码失败时抛出原因。每个任务只能取一次，任务还没
/// 完成或已经取过属于程序缺陷，直接中止。
pub fn take(job : @background.Job) -> @scene.ImageData raise ImageError {
  match results.remove_and_get(job.id()) {
    Some(Ok(decoded)) => decoded.image
    Some(Err(reason)) => raise ImageError(reason~)
    None =>
      if pending.contains(job.id()) {
        abort("图片任务还没完成")
      } else {
        abort("图片任务的结果已经取走")
      }
  }
}

///|
/// 在当前线程上同步解码。浏览器的解码器是异步的，同步路径只能用纯 MoonBit 的
/// PNG 解码器；其他格式用 `decode_job` 交给浏览器。
pub fn decode(
  data : BytesView,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
) -> @scene.ImageData raise ImageError {
  let image = @png.decode(data) catch {
    e => raise ImageError(reason="只支持同步解码 PNG：\{e}")
  }
  let rgba = image.convert(Rgba8).to_straight()
  build_levels(rgba.pixels, rgba.width, rgba.height, max_size)
}

///|
/// 在当前线程上同步生成，见 `rgba_job`。
pub fn from_rgba(
  width : Int32,
  height : Int32,
  pixels : Bytes,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
) -> @scene.ImageData raise ImageError {
  let job = rgba_job(width, height, pixels, max_size~)
  job.run_now()
  take(job)
}
