///|
/// 离屏渲染演示画面并写成 BMP，不需要窗口。
///
/// 用法：`moon run examples/snapshot --target native -- <输出路径> [缩放系数] [showcase | counter | todo | motion | kit[/页号] | kit-dark[/页号] | kit-rtl[/页号] | kit-dark-rtl[/页号] | kit-en[/页号] | kit-dark-en[/页号] | kit-interact] [毫秒] [文字倍数]`
///
/// `motion` 用假时钟：初始动画播完后点一次“全部演示”，画出之后第 `毫秒` 毫秒
/// （默认 150）的样子。`kit`、`kit-dark` 是浅色、深色主题的组件库展示页，带
/// `-rtl` 的按从右往左布局；组件自带的文字用简体中文，带 `-en` 的用英语（演示内容本身
/// 总是中文）；带页号（`kit/7`，0 到 21）时截那一页并按内容加高到整页；
/// `kit-interact` 经由真实的输入路径打开弹出框、让提示气泡出现、用 Tab 把焦点
/// 移到第一个按钮上显示焦点环。`文字倍数`（默认 1）是文字缩放倍数，看大字号下的样子
/// 用，如 `kit/3 0 2`。
fn main {
  let args = @env.args()
  guard args.length() >= 2 else {
    println("用法: snapshot <输出路径.bmp> [缩放系数，默认 2]")
    return
  }
  let path = args[1]
  let scale : Float = if args.length() >= 3 {
    Float::from_double(@string.parse_double(args[2])) catch {
      _ => {
        println("缩放系数不是数字: \{args[2]}")
        return
      }
    }
  } else {
    2.0
  }
  // 第三个参数选择视图：showcase（默认）、counter、todo、motion 或组件库；
  // 组件库可以带页号，如 `kit/3`、`kit-dark/7`，截出整页
  let (name, kit_page, full_page) = match args.get(3) {
    None => ("showcase", 0, false)
    Some(arg) =>
      match arg.split("/").collect() {
        [view, page] =>
          (
            view.to_owned(),
            @string.parse_int(page) catch {
              _ => {
                println("页号不是数字: \{page}")
                return
              }
            },
            true,
          )
        _ => (arg, 0, false)
      }
  }
  let offset = if args.length() >= 5 {
    @string.parse_double(args[4]) catch {
      _ => {
        println("毫秒数不是数字: \{args[4]}")
        return
      }
    }
  } else {
    150.0
  }
  let text_scale : Float = if args.length() >= 6 {
    Float::from_double(@string.parse_double(args[5])) catch {
      _ => {
        println("文字倍数不是数字: \{args[5]}")
        return
      }
    }
  } else {
    1.0
  }
  let app = @ui.App::new()
  app.set_text_scale(text_scale)
  if app.text_system().load_system_fonts() == 0 {
    println("没有找到系统字体，文字不会显示")
  }
  let window = @ui.Window::new(app)
  let now = Ref(0.0)
  if name == "motion" || name.has_prefix("kit") {
    app.set_clock(() => now.val)
  }
  let mut motion_demo : @ui.Entity[@motion.MotionDemo]? = None
  let mut kit_gallery : @ui.Entity[@kit_gallery.KitGallery]? = None
  let (logical_width, page_height) = match name {
    "counter" => {
      @showcase.bind_counter_keys(app)
      window.set_root(app.new_entity(@showcase.Counter::new))
      (@showcase.counter_width, @showcase.counter_height)
    }
    "todo" => {
      @showcase.bind_todo_keys(app)
      window.set_root(app.new_entity(@showcase.Todo::new))
      (@showcase.todo_width, @showcase.todo_height)
    }
    "motion" => {
      let entity = app.new_entity(@motion.MotionDemo::new)
      motion_demo = Some(entity)
      window.set_root(entity)
      (@motion.width, @motion.height)
    }
    "kit"
    | "kit-dark"
    | "kit-rtl"
    | "kit-dark-rtl"
    | "kit-en"
    | "kit-dark-en"
    | "kit-interact" => {
      app.set_locale(
        @i18n.Locale::of(if name.has_suffix("-en") { "en" } else { "zh" }),
      )
      @kit.setup(app)
      @kit.Theme::change(if name.contains("dark") { Dark } else { Light }, app)
      if name.has_suffix("-rtl") {
        @ui.LayoutDirection::Rtl.set_global(app)
      }
      let gallery = @kit_gallery.kit_gallery_root(app, window)
      gallery.update(app, (gallery, cx) => gallery.set_page(kit_page, cx))
      kit_gallery = Some(gallery)
      (@kit_gallery.width, @kit_gallery.height)
    }
    _ => {
      window.set_root(app.new_entity(_ => @showcase.Showcase::new(app)))
      (@showcase.width, @showcase.height)
    }
  }
  let mut logical_height = page_height
  window.render_root(logical_width, logical_height, scale) |> ignore
  if motion_demo is Some(entity) {
    // 按大约 60 帧每秒推进假时钟；和平台层一样，到了动画请求的时间才重画
    let advance = (ms : Double) => {
      let end = now.val + ms
      while now.val < end {
        now.val = (now.val + 16.0).min(end)
        window.advance_time() |> ignore
        window.render_root(logical_width, logical_height, scale) |> ignore
      }
    }
    advance(3000.0)
    entity.update(app, (demo, cx) => demo.trigger_all(cx))
    window.render_root(logical_width, logical_height, scale) |> ignore
    advance(offset)
  }
  if name == "todo" {
    // 走真实的输入路径：输入法提交文字、回车添加，最后留一段拼音预编辑
    let enter : @ui.KeyDownEvent = {
      keystroke: @ui.Keystroke::parse("enter"),
      is_held: false,
    }
    for
      text in [
        "买菜：西红柿、鸡蛋", "写 M5 文档", "Review chicle PR",
      ] {
      window.dispatch_ime_commit(text)
      window.dispatch_key_down(enter) |> ignore
      window.render_root(logical_width, logical_height, scale) |> ignore
    }
    window.dispatch_mouse_event(
      Down({
        button: Left,
        position: { x: 46.0, y: 152.0, },
        modifiers: @ui.Modifiers::none(),
      }),
    )
    window.dispatch_mouse_event(
      Up({
        button: Left,
        position: { x: 46.0, y: 152.0, },
        modifiers: @ui.Modifiers::none(),
      }),
    )
    window.dispatch_ime_commit("下午")
    window.dispatch_ime_preedit("kai hui", Some((7, 7)))
    window.render_root(logical_width, logical_height, scale) |> ignore
  }
  if name.has_prefix("kit") {
    // 动画（开关滑块、勾选淡入）都按假时钟走完
    for _ in 0..<60 {
      now.val = now.val + 16.0
      window.advance_time() |> ignore
      window.render_root(logical_width, logical_height, scale) |> ignore
    }
  }
  if kit_gallery is Some(gallery) && full_page {
    // 演示页比窗口高：按内容的高度加高再画，截出整页
    let overflow = gallery.read(app).content_overflow()
    if overflow > 0.0 {
      logical_height = logical_height + overflow
      window.render_root(logical_width, logical_height, scale) |> ignore
      window.render_root(logical_width, logical_height, scale) |> ignore
    }
  }
  if name == "kit-interact" {
    let mouse = (event : @ui.MouseEvent) => {
      window.dispatch_mouse_event(event)
      window.render_root(logical_width, logical_height, scale) |> ignore
    }
    let none = @ui.Modifiers::none()
    // 点开弹出框：触发按钮在右栏“折叠面板和弹出框”卡片里（坐标取自 `kit` 截图）
    let trigger : @ui.Point = { x: 672.0, y: 975.0, }
    mouse(Down({ button: Left, position: trigger, modifiers: none, }))
    mouse(Up({ button: Left, position: trigger, modifiers: none, }))
    // 鼠标停在“悬停看提示”按钮上 800 毫秒（0.5 秒后出现，再 150 毫秒淡入）
    mouse(Move({ position: { x: 150.0, y: 401.0, }, modifiers: none, }))
    for _ in 0..<50 {
      now.val = now.val + 16.0
      window.advance_time() |> ignore
      window.render_root(logical_width, logical_height, scale) |> ignore
    }
    // 键盘：点击让弹出框的触发按钮拿到了焦点，先清掉，再 Tab 四次：依次落在右上角
    // 的深色主题开关、页面标签栏、标签栏的菜单按钮，第四下落在第一个按钮（“默认”）上
    let tab : @ui.KeyDownEvent = {
      keystroke: @ui.Keystroke::parse("tab"),
      is_held: false,
    }
    window.blur()
    for _ in 0..<4 {
      window.dispatch_key_down(tab) |> ignore
    }
    window.render_root(logical_width, logical_height, scale) |> ignore
  }
  // 图片在后台线程解码：等解完，有变化时再画一帧
  app.wait_background()
  if window.is_dirty() {
    window.render_root(logical_width, logical_height, scale) |> ignore
  }
  let width = (logical_width * scale).to_int().reinterpret_as_uint()
  let height = (logical_height * scale).to_int().reinterpret_as_uint()
  let rgba = @gpu.render_offscreen(
    window.scene(),
    window.atlas(),
    if name == "motion" {
      @motion.background
    } else if name.has_prefix("kit") {
      @kit_gallery.background()
    } else {
      @showcase.background
    },
    width,
    height,
  ) catch {
    err => {
      println("离屏渲染失败: \{err}")
      return
    }
  }
  @fs.write_bytes_to_file(path, encode_bmp(rgba, width, height)) catch {
    IOError(message) => {
      println("写文件失败: \{message}")
      return
    }
  }
  println("已写入 \{path}（\{width}x\{height}）")
}

///|
fn write_u16_le(out : Buffer, value : Int32) -> Unit {
  out.write_byte((value & 0xFF).to_byte())
  out.write_byte(((value >> 8) & 0xFF).to_byte())
}

///|
fn write_u32_le(out : Buffer, value : Int32) -> Unit {
  write_u16_le(out, value & 0xFFFF)
  write_u16_le(out, (value >> 16) & 0xFFFF)
}

///|
/// 把逐行紧密排列的 RGBA 像素编码成 32 位自上而下的 BMP。
fn encode_bmp(rgba : Bytes, width : UInt32, height : UInt32) -> Bytes {
  let w = width.reinterpret_as_int()
  let h = height.reinterpret_as_int()
  let pixel_bytes = w * h * 4
  let header_size = 14 + 40
  let out = Buffer(capacity=header_size + pixel_bytes)
  // BITMAPFILEHEADER
  out.write_byte(b'B')
  out.write_byte(b'M')
  write_u32_le(out, header_size + pixel_bytes)
  write_u32_le(out, 0)
  write_u32_le(out, header_size)
  // BITMAPINFOHEADER；高度取负表示行从上到下
  write_u32_le(out, 40)
  write_u32_le(out, w)
  write_u32_le(out, -h)
  write_u16_le(out, 1)
  write_u16_le(out, 32)
  write_u32_le(out, 0)
  write_u32_le(out, pixel_bytes)
  write_u32_le(out, 2835)
  write_u32_le(out, 2835)
  write_u32_le(out, 0)
  write_u32_le(out, 0)
  // BMP 像素顺序是 BGRA
  for i = 0; i < pixel_bytes; i = i + 4 {
    out.write_byte(rgba[i + 2])
    out.write_byte(rgba[i + 1])
    out.write_byte(rgba[i])
    out.write_byte(rgba[i + 3])
  }
  out.to_bytes()
}
