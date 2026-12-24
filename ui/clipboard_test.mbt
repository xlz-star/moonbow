///|
/// 2x1 的 RGBA 像素：红、半透明蓝。
let clipboard_pixels : Bytes = b"\xFF\x00\x00\xFF\x00\x00\xFF\x80"

///|
test "一次写入几种格式，分别读出来" {
  let app = @ui.App::new()
  let results = []
  assert_eq(app.clipboard_formats(), [])
  app.write_clipboard_item(
    @ui.ClipboardItem::new(
      text="粗体",
      html="<b>粗体</b>",
      image=Rgba(width=2, height=1, pixels=clipboard_pixels),
      files=["/tmp/a.txt"],
      metadata={ "com.example.nodes": b"\x00\x01" },
    ),
    on_done=(result, _) => results.push(result),
  )
  assert_eq(results, [Written])
  assert_eq(app.clipboard_formats(), [
    Text,
    Html,
    Image,
    Files,
    Custom("com.example.nodes"),
  ])
  assert_eq(app.read_clipboard(), Some("粗体"))
  assert_eq(app.read_clipboard_html(), Some("<b>粗体</b>"))
  assert_eq(app.read_clipboard_files(), ["/tmp/a.txt"])
  assert_eq(app.read_clipboard_metadata("com.example.nodes"), Some(b"\x00\x01"))
  assert_eq(app.read_clipboard_metadata("com.example.other"), None)
  // 像素编成了 PNG，解出来一样
  let png = app.read_clipboard_image().unwrap()
  let image = @moonimage.decode(png[:]).convert(Rgba8).to_straight()
  assert_eq((image.width, image.height), (2, 1))
  assert_eq(image.row(0)[0:8].to_owned(), clipboard_pixels)
  // 再写文字，其他格式都没有了
  app.write_clipboard("新的")
  assert_eq(app.clipboard_formats(), [Text])
  assert_eq(app.read_clipboard_html(), None)
}

///|
test "只能写文字的平台：跳过不支持的格式并报告，一种都写不了时不动剪贴板" {
  let app = @ui.App::new()
  let text : Ref[String?] = Ref(Some("旧的"))
  app.set_clipboard(() => text.val, value => text.val = Some(value))
  assert_true(app.can_write_clipboard(Text))
  assert_false(app.can_write_clipboard(Image))
  let results = []
  let on_done = (result, _) => results.push(result)
  app.write_clipboard_item(@ui.ClipboardItem::new(html="<b>x</b>"), on_done~)
  assert_eq(text.val, Some("旧的"))
  app.write_clipboard_item(
    @ui.ClipboardItem::new(text="x", html="<b>x</b>"),
    on_done~,
  )
  assert_eq(text.val, Some("x"))
  assert_eq(results, [Unsupported([Html]), Partial([Html])])
}

///|
test "图片数据和尺寸对不上时写入失败，剪贴板不变" {
  let app = @ui.App::new()
  app.write_clipboard("旧的")
  let failed = Ref(false)
  app.write_clipboard_item(
    @ui.ClipboardItem::new(
      text="x",
      image=Rgba(width=3, height=3, pixels=clipboard_pixels),
    ),
    on_done=(result, _) => failed.val = result is Failed(_),
  )
  assert_true(failed.val)
  assert_eq(app.read_clipboard(), Some("旧的"))
}

///|
test "保存对话框的默认目录和文件名" {
  let request = (name : String, directory : String) => {
    let request : @ui.FileRequest = {
      dialog: SaveFile(name),
      title: "",
      filters: [],
      directory,
    }
    (request.start_directory(), request.file_name())
  }
  assert_eq(request("a.txt", ""), ("", "a.txt"))
  assert_eq(request("/home/me/a.txt", ""), ("/home/me", "a.txt"))
  assert_eq(request("/a.txt", ""), ("/", "a.txt"))
  assert_eq(request("C:\\docs\\a.txt", ""), ("C:\\docs", "a.txt"))
  assert_eq(request("C:\\a.txt", ""), ("C:\\", "a.txt"))
  // 单独给了目录时以它为准；别的系统上反斜杠是文件名的一部分
  assert_eq(request("/x/a.txt", "/y"), ("/y", "a.txt"))
  assert_eq(request("a\\b.txt", ""), ("", "a\\b.txt"))
}
