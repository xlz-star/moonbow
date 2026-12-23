// 截图对比（golden，相当于 Flutter 的 `matchesGoldenFile`）：把测试窗口离屏渲染
// 成 PNG，和仓库里的基准图逐像素比较。
//
// 基准图放在调用测试的包目录下的 `__golden__/`（`dir` 可改），路径相对测试包，
// 不随运行时的工作目录变化。不一致时在 `_build/golden/<包目录>/` 下写出这次的
// 实际图（`*.actual.png`）和差异图（`*.diff.png`，不同的像素标成红色，其余是淡化
// 的实际图），错误信息里带路径、不同的像素个数和最大通道差。
//
// 确认新画面正确后，设置环境变量 `UPDATE_GOLDENS=1` 重新运行测试即重写基准图
// （`moon test --update` 不会把这个开关交给测试进程，所以不能靠它）。
//
// 默认用 `@testing` 的方块测试字体，文字排版和本机字体无关。不同 GPU 的抗锯齿
// 边缘可能差一两个色阶，换机器比对时用 `tolerance` 放宽。

///|
/// 一张 RGBA8 图片：非预乘 sRGB，逐行紧密排列（`rgba` 长度是 `width * height * 4`），
/// 行从上到下，和 `@gpu.render_offscreen` 的输出一致。
pub(all) struct Pixels {
  width : Int32
  height : Int32
  rgba : Bytes
}

///|
/// 截图对比失败。`Show` 给出带路径和数字的完整说明。
#derive(Debug)
pub(all) suberror GoldenError {
  /// 还没有基准图。`actual` 是这次渲染的图片，确认无误后用 `UPDATE_GOLDENS=1`
  /// 生成基准图
  Missing(baseline~ : String, actual~ : String)
  /// 和基准图不一致。尺寸不同时也是这个错误（多出来或缺少的像素都算不同）
  Mismatch(
    baseline~ : String,
    actual~ : String,
    diff~ : String,
    expected_size~ : (Int32, Int32),
    actual_size~ : (Int32, Int32),
    different~ : Int32,
    max_channel~ : Int32,
    region~ : (Int32, Int32, Int32, Int32),
    tolerance~ : Int32,
  )
  /// 图片读不出来：基准图存在但不是 PNG、文件损坏
  BadImage(path~ : String, reason~ : String)
  /// 基准图的名字不合规：要以 `.png` 结尾，不能是绝对路径，不能含 `..`
  BadName(name~ : String, reason~ : String)
  /// 读写文件失败，或找不到测试包的目录
  Io(path~ : String, reason~ : String)
  /// 离屏渲染失败（没有可用的 GPU 等）
  Render(reason~ : String)
}

///|
pub impl Show for GoldenError with fn output(self, logger) {
  let text = match self {
    Missing(baseline~, actual~) =>
      "没有基准图 \{baseline}。这次的画面在 \{actual}，确认无误后用 UPDATE_GOLDENS=1 重新运行测试生成基准图"
    Mismatch(
      baseline~,
      actual~,
      diff~,
      expected_size~,
      actual_size~,
      different~,
      max_channel~,
      region~,
      tolerance~,
    ) => {
      let (x, y, w, h) = region
      let size = if expected_size == actual_size {
        ""
      } else {
        "\n  尺寸不同：基准图 \{expected_size.0}x\{expected_size.1}，实际 \{actual_size.0}x\{actual_size.1}"
      }
      let channel = if max_channel > 0 {
        "，最大通道差 \{max_channel}"
      } else {
        ""
      }
      "画面和基准图 \{baseline} 不一致：\{different} 个像素超出容差 \{tolerance}\{channel}，差异区域 [\{x}, \{y}, \{w}x\{h}]\{size}\n  实际图：\{actual}\n  差异图（红色是不同的像素）：\{diff}\n  确认新画面正确后，用 UPDATE_GOLDENS=1 重新运行测试以重写基准图"
    }
    BadImage(path~, reason~) =>
      "图片 \{path} 读不出来：\{reason}。基准图损坏时，确认新画面正确后用 UPDATE_GOLDENS=1 重新运行测试以重写"
    BadName(name~, reason~) => "基准图名 \"\{name}\" 不合规：\{reason}"
    Io(path~, reason~) => "读写 \{path} 失败：\{reason}"
    Render(reason~) => "离屏渲染失败：\{reason}"
  }
  logger.write_string(text)
}

///|
/// 两张图逐像素比较的结果，见 `compare`。
pub struct Difference {
  /// 比较用的画布：两张图较大的宽和高，只在其中一张里有的像素都算不同
  width : Int32
  height : Int32
  /// 超出容差的像素个数
  different : Int32
  /// 超出容差的像素里最大的通道差（0 到 255，含 alpha）；只在一张图里有的
  /// 像素不参与
  max_channel : Int32
  /// 所有不同的像素的外接矩形：x、y、宽、高
  region : (Int32, Int32, Int32, Int32)
  /// 差异图：不同的像素是纯红色，其余是淡化的实际图
  image : Pixels
}

///|
fn check_pixels(name : String, pixels : Pixels) -> Unit {
  if pixels.width < 0 ||
    pixels.height < 0 ||
    pixels.rgba.length() != pixels.width * pixels.height * 4 {
    abort(
      "\{name}的 rgba 长度 \{pixels.rgba.length()} 和 \{pixels.width}x\{pixels.height} 对不上",
    )
  }
}

///|
/// 逐像素比较。某个像素任一通道（R、G、B、A）的差超过 `tolerance`（默认 0，必须
/// 完全一致）就算不同；尺寸不同时，只在一张图里有的像素也算不同。完全一致
/// 时返回 `None`。
pub fn compare(
  expected : Pixels,
  actual : Pixels,
  tolerance~ : Int32 = 0,
) -> Difference? {
  check_pixels("基准图", expected)
  check_pixels("实际图", actual)
  let width = expected.width.max(actual.width)
  let height = expected.height.max(actual.height)
  let out = Buffer(capacity=width * height * 4)
  let mut different = 0
  let mut max_channel = 0
  let mut left = width
  let mut top = height
  let mut right = -1
  let mut bottom = -1
  for y in 0..<height {
    for x in 0..<width {
      let in_expected = x < expected.width && y < expected.height
      let in_actual = x < actual.width && y < actual.height
      let mut differs = !(in_expected && in_actual)
      if in_expected && in_actual {
        let e = (y * expected.width + x) * 4
        let a = (y * actual.width + x) * 4
        let mut delta = 0
        for c in 0..<4 {
          let d = (expected.rgba[e + c].to_int() - actual.rgba[a + c].to_int()).abs()
          if d > delta {
            delta = d
          }
        }
        if delta > tolerance {
          differs = true
          if delta > max_channel {
            max_channel = delta
          }
        }
      }
      if differs {
        different += 1
        left = left.min(x)
        top = top.min(y)
        right = right.max(x)
        bottom = bottom.max(y)
        out.write_byte(b'\xFF')
        out.write_byte(b'\x00')
        out.write_byte(b'\x00')
        out.write_byte(b'\xFF')
      } else {
        // 匹配的像素淡化，红色才醒目
        let a = (y * actual.width + x) * 4
        for c in 0..<3 {
          out.write_byte(((actual.rgba[a + c].to_int() + 765) / 4).to_byte())
        }
        out.write_byte(b'\xFF')
      }
    }
  }
  if different == 0 {
    return None
  }
  Some({
    width,
    height,
    different,
    max_channel,
    region: (left, top, right - left + 1, bottom - top + 1),
    image: { width, height, rgba: out.to_bytes(), },
  })
}

///|
/// PNG 解码成 RGBA8（非预乘）。
fn decode_png(bytes : Bytes) -> Pixels raise Error {
  let image = @moonimage.decode(bytes[:]).convert(Rgba8).to_straight()
  let row_bytes = image.width * 4
  let out = Buffer(capacity=row_bytes * image.height)
  for y in 0..<image.height {
    out.write_bytesview(image.row(y)[0:row_bytes])
  }
  { width: image.width, height: image.height, rgba: out.to_bytes(), }
}

///|
fn encode_png(pixels : Pixels) -> Bytes raise Error {
  let image = @moonimage.Image::of(
    pixels.width,
    pixels.height,
    Rgba8,
    pixels.rgba,
  )
  @moonimage.encode(image, Png)
}

///|
/// 把图片编码成 PNG 字节，和基准图、实际图、差异图是同一种编码。
pub fn Pixels::to_png(self : Pixels) -> Bytes raise GoldenError {
  encode_png(self) catch {
    e => raise Render(reason="编码 PNG 失败：\{e}")
  }
}

///|
/// 解码 PNG（任何颜色类型、位深都转成 RGBA8）。
pub fn Pixels::from_png(bytes : Bytes) -> Pixels raise GoldenError {
  decode_png(bytes) catch {
    e => raise BadImage(path="（内存中的数据）", reason="\{e}")
  }
}

// ---- 文件和路径 ----

///|
fn join(base : String, rest : String) -> String {
  if rest.has_prefix("/") || base.is_empty() || base == "." {
    rest
  } else if base.has_suffix("/") {
    base + rest
  } else {
    base + "/" + rest
  }
}

///|
/// 先确保文件所在的目录都存在。
fn make_parent_dirs(path : String) -> Unit raise GoldenError {
  let parts : Array[StringView] = path.split("/").collect()
  let mut current = ""
  for i in 0..<(parts.length() - 1) {
    let part = parts[i].to_owned()
    current = if i == 0 { part } else { current + "/" + part }
    if current.is_empty() || @fs.path_exists(current) {
      continue
    }
    @fs.create_dir(current) catch {
      IOError(message) => raise Io(path=current, reason=message)
    }
  }
}

///|
fn write_file(path : String, data : Bytes) -> Unit raise GoldenError {
  make_parent_dirs(path)
  @fs.write_bytes_to_file(path, data) catch {
    IOError(message) => raise Io(path~, reason=message)
  }
}

///|
fn read_file(path : String) -> Bytes? raise GoldenError {
  guard @fs.path_exists(path) else { return None }
  let data = @fs.read_file_to_bytes(path) catch {
    IOError(message) => raise Io(path~, reason=message)
  }
  Some(data)
}

///|
fn remove_file(path : String) -> Unit raise GoldenError {
  guard @fs.path_exists(path) else { return }
  @fs.remove_file(path) catch {
    IOError(message) => raise Io(path~, reason=message)
  }
}

///|
/// 调用测试所在的包目录（相对模块根目录）。`SourceLoc` 的文本形如
/// `testing/golden/golden_test.mbt:12:3-12:30@xlz-star/moonbow`，`moon test` 总是以
/// 模块根目录为工作目录运行。
fn package_dir_of(loc : String) -> String {
  let loc = match loc.rev_find("@") {
    Some(at) => loc[:at].to_owned()
    None => loc
  }
  let file = match loc.find(":") {
    Some(colon) => loc[:colon].to_owned()
    None => loc
  }
  match file.rev_find("/") {
    Some(slash) => file[:slash].to_owned()
    None => "."
  }
}

///|
/// `UPDATE_GOLDENS` 的取值是否表示要重写基准图：设置了、不是空串，也不是
/// `0` 或 `false`。
fn update_requested(value : String?) -> Bool {
  match value {
    Some(v) => !(v.is_empty() || v == "0" || v == "false" || v == "FALSE")
    None => false
  }
}

///|
fn check_name(name : String) -> Unit raise GoldenError {
  if !name.has_suffix(".png") || name.length() <= 4 {
    raise BadName(name~, reason="要以 .png 结尾")
  }
  if name.has_prefix("/") {
    raise BadName(
      name~,
      reason="要相对基准图目录，不能是绝对路径",
    )
  }
  if name.split("/").any(part => part == ".." || part.is_empty()) {
    raise BadName(name~, reason="不能含 .. 或空的路径段")
  }
}

// ---- 渲染和对比 ----

///|
/// 把测试窗口画成图片：先 `run_until_parked`（让图片解码这类后台任务完成，画出
/// 最新一帧），再离屏渲染成 `size * scale` 个设备像素（逻辑尺寸乘缩放系数，取整）。
/// 没有窗口会盖住的地方用 `background` 填充，默认浅色外观是白色、深色外观是
/// 黑色。
pub fn render(
  t : @testing.Tester,
  background? : @scene.Rgba,
) -> Pixels raise GoldenError {
  t.run_until_parked()
  let (logical_width, logical_height) = t.size()
  let scale = t.scale()
  let width = (logical_width * scale).to_int()
  let height = (logical_height * scale).to_int()
  if width <= 0 || height <= 0 {
    raise Render(reason="窗口尺寸 \{width}x\{height} 没有像素")
  }
  let background = match background {
    Some(color) => color
    None =>
      match t.appearance() {
        Light => @scene.rgb(0xFFFFFFU)
        Dark => @scene.rgb(0x000000U)
      }
  }
  let window = t.window()
  let rgba = @gpu.render_offscreen(
    window.scene(),
    window.atlas(),
    background,
    width.reinterpret_as_uint(),
    height.reinterpret_as_uint(),
  ) catch {
    e => raise Render(reason="\{e}")
  }
  { width, height, rgba, }
}

///|
/// 把 `t` 的当前画面和基准图 `name`（例如 `"counter_dark.png"`）逐像素比较。
///
/// - 基准图是 `<调用测试的包目录>/<dir>/<name>`，`dir` 默认 `__golden__`（相对包
///   目录；绝对路径照用）。`name` 可以带子目录，如 `"dark/home.png"`。
/// - `tolerance` 是每个通道（R、G、B、A）允许的差，默认 0，必须完全一致。
/// - 不一致时在 `<artifacts>/<包目录>/` 下写出 `<名字>.actual.png`（这次的画面）
///   和 `<名字>.diff.png`（红色标出不同的像素），然后抛出 `Mismatch`，说明路径、
///   不同的像素个数和最大通道差。`artifacts` 默认 `_build/golden`（相对模块根目录）。
///   一致时清掉上次留下的这两个文件。
/// - 设置环境变量 `UPDATE_GOLDENS=1`（或传 `update=true`）时，不一致或没有基准图
///   就重写基准图，不报错；`update=false` 强制只比较。
/// - `background` 同 `render`。
///
/// 要在模块根目录下运行 `moon test`（`moon test` 默认如此）。
#callsite(autofill(loc))
pub fn expect_matches(
  t : @testing.Tester,
  name : String,
  tolerance~ : Int32 = 0,
  background? : @scene.Rgba,
  update? : Bool,
  dir~ : String = "__golden__",
  artifacts~ : String = "_build/golden",
  loc~ : SourceLoc,
) -> Unit raise GoldenError {
  check_name(name)
  let actual = render(t, background?)
  expect_pixels(actual, name, tolerance~, update?, dir~, artifacts~, loc~)
}

///|
/// 同 `expect_matches`，比较的是现成的图片（例如自己渲染的场景）。
#callsite(autofill(loc))
pub fn expect_pixels(
  actual : Pixels,
  name : String,
  tolerance~ : Int32 = 0,
  update? : Bool,
  dir~ : String = "__golden__",
  artifacts~ : String = "_build/golden",
  loc~ : SourceLoc,
) -> Unit raise GoldenError {
  check_name(name)
  let package_dir = package_dir_of(loc.to_string())
  if !@fs.path_exists(package_dir) {
    let cwd = @env.current_dir().unwrap_or("?")
    raise Io(
      path=package_dir,
      reason="找不到测试包的目录。截图对比要在模块根目录下运行 moon test，现在的工作目录是 \{cwd}",
    )
  }
  let baseline = join(join(package_dir, dir), name)
  let stem = name[:name.length() - 4].to_owned()
  let actual_path = join(join(artifacts, package_dir), stem + ".actual.png")
  let diff_path = join(join(artifacts, package_dir), stem + ".diff.png")
  let update = match update {
    Some(update) => update
    None => update_requested(@env.get_env_var("UPDATE_GOLDENS"))
  }
  let expected : Pixels? = match read_file(baseline) {
    None => None
    Some(bytes) =>
      Some(decode_png(bytes)) catch {
        e => {
          if !update {
            raise BadImage(path=baseline, reason="\{e}")
          }
          None
        }
      }
  }
  let difference = match expected {
    Some(expected) => compare(expected, actual, tolerance~)
    None => None
  }
  if expected is Some(_) && difference is None {
    // 一致：上次失败留下的文件已经过时
    remove_file(actual_path)
    remove_file(diff_path)
    return
  }
  if update {
    write_file(baseline, actual.to_png())
    remove_file(actual_path)
    remove_file(diff_path)
    println("已更新基准图 \{baseline}")
    return
  }
  write_file(actual_path, actual.to_png())
  match (expected, difference) {
    (Some(expected), Some(difference)) => {
      write_file(diff_path, difference.image.to_png())
      raise Mismatch(
        baseline~,
        actual=actual_path,
        diff=diff_path,
        expected_size=(expected.width, expected.height),
        actual_size=(actual.width, actual.height),
        different=difference.different,
        max_channel=difference.max_channel,
        region=difference.region,
        tolerance~,
      )
    }
    _ => raise Missing(baseline~, actual=actual_path)
  }
}
