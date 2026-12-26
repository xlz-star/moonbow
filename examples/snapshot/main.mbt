///|
/// 不开窗口，把示例的画面存成 PNG。
///
/// 用法：`moon run examples/snapshot --target native -- <输出.png> [缩放系数] [视图[/页号]] [毫秒] [文字倍数]`
///
/// 缩放系数默认 2，文字倍数默认 1，看大字号下的样子用，如 `kit/3 0 2`。视图有：
///
/// - `showcase`（默认）、`counter`、`todo`，加 `-dark` 换成深色主题；
/// - `motion`：开场动画播完后点一次“全部演示”，画出之后第 `毫秒` 毫秒（默认 150）的样子；
/// - `kit`：组件库展示页，后面可以依次加 `-dark`、`-rtl`（从右往左布局）、`-en`（组件自带的
///   文字用英语），如 `kit-dark-rtl`；带页号（`kit/7`，0 到 21）时截那一页，按内容加高到整页；
/// - `kit-interact`：打开弹出框、显示提示气泡，再用 Tab 把焦点移到第一个按钮上显示焦点环。
fn main {
  let args = @env.args()
  if args.length() < 2 {
    println(
      "用法: snapshot <输出.png> [缩放系数] [视图[/页号]] [毫秒] [文字倍数]",
    )
    return
  }
  snapshot(args) catch {
    error => {
      println("截图失败：\{error}")
      @env.exit(1)
    }
  }
}

///|
fn snapshot(args : Array[String]) -> Unit raise {
  let path = args[1]
  let number = (index : Int32, default : Double) => {
    match args.get(index) {
      Some(text) => @string.parse_double(text)
      None => default
    }
  }
  let (view, page) = match
    args.get(3).unwrap_or("showcase").split("/").collect() {
    [view, page] => (view.to_owned(), Some(@string.parse_int(page)))
    parts => (parts[0].to_owned(), None)
  }
  let name = view.split("-").collect()[0].to_owned()
  let (width, height) = match name {
    "showcase" => (@showcase.width, @showcase.height)
    "counter" => (@showcase.counter_width, @showcase.counter_height)
    "todo" => (@showcase.todo_width, @showcase.todo_height)
    "motion" => (@motion.width, @motion.height)
    "kit" => (@kit_gallery.width, @kit_gallery.height)
    _ => fail("没有 \{view} 这个视图")
  }
  let t = @testing.Tester::new(
    width~,
    height~,
    scale=Float::from_double(number(2, 2.0)),
    text_scale=Float::from_double(number(5, 1.0)),
    appearance=if view.contains("-dark") { Dark } else { Light },
    fonts=System,
  )
  let app = t.app()
  app.set_locale(
    @i18n.Locale::of(if view.contains("-en") { "en" } else { "zh" }),
  )
  // 语言会带上自己的方向，放在它后面改
  if view.contains("-rtl") {
    @ui.LayoutDirection::Rtl.set_global(app)
  }
  @kit.setup(app)
  @kit.Theme::follow_system(t.window()) |> ignore
  match name {
    "counter" => @showcase.mount_counter(t.window(), app)
    "todo" => {
      @showcase.mount_todo(t.window(), app)
      t.pump()
      for
        text in [
          "买菜：西红柿、鸡蛋", "整理会议纪要", "Review pull request",
        ] {
        t.type_text(text)
        t.press("enter")
      }
      t.tap(@testing.by_text("买菜：西红柿、鸡蛋"))
      advance(t, 480.0)
      // 留一段还没选词的拼音
      t.type_text("下午")
      t.window().dispatch_ime_preedit("kai hui", Some((7, 7)))
    }
    "motion" => {
      let demo = t.mount(@motion.MotionDemo::new)
      advance(t, 3000.0)
      t.update(demo, (demo, cx) => demo.trigger_all(cx))
      advance(t, number(4, 150.0))
    }
    "kit" => {
      let gallery = @kit_gallery.kit_gallery_root(app, t.window())
      t.pump()
      t.update(gallery, (gallery, cx) => gallery.set_page(page.unwrap_or(0), cx))
      advance(t, 960.0)
      if page is Some(_) {
        // 演示页比窗口高：按内容的高度加高，截出整页
        t.resize(width, height + t.read(gallery).content_overflow())
      }
      if view == "kit-interact" {
        t.tap(@testing.by_text("打开弹出框"))
        // 停留 0.5 秒后出现提示，再淡入
        t.hover(@testing.by_text("悬停看提示"))
        advance(t, 800.0)
        // 依次经过主题开关、页面标签栏、标签栏的菜单按钮，第四下落在第一个按钮上
        t.window().blur()
        t.press("tab tab tab tab")
      }
    }
    _ => @showcase.mount_showcase(t.window(), app)
  }
  let image = @golden.render(t)
  @fs.write_bytes_to_file(path, image.to_png())
  println("已写入 \{path}（\{image.width}x\{image.height}）")
}

///|
/// 按大约 60 帧每秒推进时钟，动画逐帧播放。
fn advance(t : @testing.Tester, ms : Double) -> Unit {
  let mut left = ms
  while left > 0.0 {
    t.pump(ms=left.min(16.0))
    left -= 16.0
  }
}
