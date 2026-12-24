// 图片解码：Wuffs（vendor/wuffs）把文件解成 RGBA8，转成预乘 alpha 并生成
// mipmap 链，得到可以登记进图集的 `@scene.ImageData`。整个过程在 C 里完成
// （`native.c`），可以作为后台任务交给 `@background.Executor`，也可以同步执行。

///|
#borrow(path)
extern "C" fn native_file_job(
  path : Bytes,
  max_size : Int32,
  target_width : Float,
  target_height : Float,
  cover : Bool,
) -> @background.Job = "gpui_image_file_job"

///|
#borrow(data)
extern "C" fn native_data_job(
  data : Bytes,
  offset : Int32,
  length : Int32,
  max_size : Int32,
  target_width : Float,
  target_height : Float,
  cover : Bool,
) -> @background.Job = "gpui_image_data_job"

///|
#borrow(pixels)
extern "C" fn native_rgba_job(
  pixels : Bytes,
  width : Int32,
  height : Int32,
  max_size : Int32,
  target_width : Float,
  target_height : Float,
  cover : Bool,
) -> @background.Job = "gpui_image_rgba_job"

///|
#borrow(job)
extern "C" fn result_state(job : @background.Job) -> Int32 = "gpui_image_result_state"

///|
#borrow(job)
extern "C" fn result_error(job : @background.Job) -> Bytes = "gpui_image_result_error"

///|
#borrow(job)
extern "C" fn result_width(job : @background.Job) -> Int32 = "gpui_image_result_width"

///|
#borrow(job)
extern "C" fn result_height(job : @background.Job) -> Int32 = "gpui_image_result_height"

///|
#borrow(job)
extern "C" fn result_source_width(job : @background.Job) -> Int32 = "gpui_image_result_source_width"

///|
#borrow(job)
extern "C" fn result_source_height(job : @background.Job) -> Int32 = "gpui_image_result_source_height"

///|
#borrow(job)
extern "C" fn result_level_count(job : @background.Job) -> Int32 = "gpui_image_result_level_count"

///|
#borrow(job)
extern "C" fn result_take_level(job : @background.Job, level : Int32) -> Bytes = "gpui_image_result_take_level"

///|
/// 没有解码目标时传给 C 的值。
let no_target : Target = { width: -1.0, height: -1.0, cover: false, }

///|
/// 解码图片文件（PNG、JPEG、GIF 第一帧、BMP、WebP）的任务：读文件也在任务里。
/// 交给 `@background.Executor::spawn` 或 `run_now`，完成后用 `take` 取结果。
/// 给了 `target` 时只保留够它显示的尺寸，原图尺寸用 `source_size` 取。
pub fn decode_file_job(
  path : String,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
  target? : Target,
) -> @background.Job {
  let target = target.unwrap_or(no_target)
  native_file_job(
    @utf8.encode(path),
    max_size,
    target.width,
    target.height,
    target.cover,
  )
}

///|
/// 解码内存里的编码数据的任务，`target` 同 `decode_file_job`。`data` 在返回前
/// 复制。
pub fn decode_job(
  data : BytesView,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
  target? : Target,
) -> @background.Job {
  let target = target.unwrap_or(no_target)
  native_data_job(
    data.data(),
    data.start_offset(),
    data.length(),
    max_size,
    target.width,
    target.height,
    target.cover,
  )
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
  let { width: target_width, height: target_height, cover, } = no_target
  native_rgba_job(
    pixels, width, height, max_size, target_width, target_height, cover,
  )
}

///|
/// 已完成任务的原图尺寸（像素）；`take` 得到的图片按 `max_size` 和 `target` 可能
/// 更小。解码失败时是 (0, 0)。要在 `take` 之前调用。
pub fn source_size(job : @background.Job) -> (Int32, Int32) {
  (result_source_width(job), result_source_height(job))
}

///|
/// 取出已完成任务的图片；解码失败时抛出原因。每个任务只能取一次，任务还没
/// 完成或已经取过属于程序缺陷，直接中止。
pub fn take(job : @background.Job) -> @scene.ImageData raise ImageError {
  match result_state(job) {
    1 => {
      let width = result_width(job)
      let height = result_height(job)
      let levels = Array::makei(result_level_count(job), i => {
        result_take_level(job, i)
      })
      { width, height, levels, }
    }
    2 => raise ImageError(reason=@utf8.decode_lossy(result_error(job)))
    0 => abort("图片任务还没完成")
    _ => abort("图片任务的结果已经取走")
  }
}

///|
/// 在当前线程上同步解码。
pub fn decode(
  data : BytesView,
  max_size~ : Int32 = MAX_TEXTURE_SIZE,
) -> @scene.ImageData raise ImageError {
  let job = decode_job(data, max_size~)
  job.run_now()
  take(job)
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
