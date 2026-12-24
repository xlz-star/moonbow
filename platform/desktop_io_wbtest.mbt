///|
test "Windows 的 HTML Format：各部分的位置按 UTF-8 字节数" {
  let fragment = "<b>粗体</b>"
  let data = cf_html(fragment)
  let text = @utf8.decode_lossy(data)
  assert_true(text.has_prefix("Version:0.9\r\nStartHTML:"))
  assert_eq(cf_html_fragment(data), fragment)
  let at = name => {
    let start = text.find(name + ":").unwrap() + name.length() + 1
    parse_decimal(text[start:start + 10].to_owned()).unwrap().to_int()
  }
  assert_true(
    @utf8.decode_lossy(data[at("StartHTML"):]).has_prefix("<html><body>"),
  )
  assert_eq(at("EndHTML"), data.length())
  assert_eq(
    @utf8.decode_lossy(data[at("StartFragment"):at("EndFragment")]),
    fragment,
  )
}

///|
test "HTML Format 的头不完整或位置越界时不出错" {
  assert_eq(cf_html_fragment(b"<p>a</p>\x00"), "<p>a</p>")
  assert_eq(
    cf_html_fragment(
      b"StartFragment:0000000005\r\nEndFragment:9999999999\r\n<p>",
    ),
    "<p>",
  )
  assert_eq(
    cf_html_fragment(b"StartFragment:40\r\nEndFragment:20\r\n<p>x"),
    "<p>x",
  )
  assert_eq(cf_html_fragment(b""), "")
}

///|
test "原生层报告的格式和对话框结果" {
  assert_eq(decode_formats(b"text\nfiles\ncustom:com.example.a\n\nother"), [
    Text,
    Files,
    Custom("com.example.a"),
  ])
  assert_eq(decode_dialog_result(b"\x00"), Cancelled)
  assert_eq(
    decode_dialog_result(b"\x01/tmp/a\x00/tmp/b c\x00"),
    Selected(["/tmp/a", "/tmp/b c"]),
  )
  assert_eq(decode_dialog_result(b"\x02"), Unavailable)
  assert_eq(decode_dialog_result(b""), Unavailable)
}

///|
test "对话框的参数" {
  let json = @json.parse(
    @utf8.decode_lossy(
      dialog_json({
        dialog: SaveFile("/tmp/图.png"),
        title: "导出",
        filters: [{ name: "图片", extensions: ["png"], }],
        directory: "",
      }),
    ).trim_end(chars="\u{0}"),
  )
  let expected : Json = {
    "kind": "save",
    "title": "导出",
    "directory": "/tmp",
    "name": "图.png",
    "filters": [{ "name": "图片", "extensions": ["png"] }],
  }
  assert_eq(json, expected)
}
