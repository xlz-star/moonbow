///|
fn sample(files : Array[String]) -> Bundle {
  let map : Map[String, Json] = Map([])
  for file in files {
    map[file] = Json::string("files/" + file)
  }
  Bundle::parse({ "version": 1, "files": Json::object(map), "fonts": [] }, _ => {
    None
  })
}

///|
fn picks(
  files : Array[String],
  name : String,
  scales : Array[Float],
) -> Array[String] {
  let bundle = sample(files)
  scales.map(scale => {
    match bundle.variants.get(name) {
      Some(list) => choose(list, scale).name
      None => "没有"
    }
  })
}

///|
let scales : Array[Float] = [1.0, 1.5, 2.0, 2.6, 3.0, 4.0]

///|
test "变体选择：三档齐全时取正好的，中间取近的，低密度取大一档，超出取最大的" {
  let files = ["logo.png", "2.0x/logo.png", "3.0x/logo.png"]
  assert_eq(picks(files, "logo.png", scales), [
    "logo.png", "2.0x/logo.png", "2.0x/logo.png", "3.0x/logo.png", "3.0x/logo.png",
    "3.0x/logo.png",
  ])
}

///|
test "变体选择：缺某一档时和 Flutter 的 AssetImage 一致" {
  // 缺 2 倍：1.5 低于 2 取大的；2 正好在 1 和 3 中间，取小的
  assert_eq(picks(["logo.png", "3.0x/logo.png"], "logo.png", scales), [
    "logo.png", "3.0x/logo.png", "logo.png", "3.0x/logo.png", "3.0x/logo.png", "3.0x/logo.png",
  ])
  // 缺 3 倍
  assert_eq(picks(["logo.png", "2x/logo.png"], "logo.png", scales), [
    "logo.png", "2x/logo.png", "2x/logo.png", "2x/logo.png", "2x/logo.png", "2x/logo.png",
  ])
  // 缺主资源：低于最小一档时取最小的
  assert_eq(picks(["2.0x/logo.png", "3.0x/logo.png"], "logo.png", scales), [
    "2.0x/logo.png", "2.0x/logo.png", "2.0x/logo.png", "3.0x/logo.png", "3.0x/logo.png",
    "3.0x/logo.png",
  ])
  // 只有主资源
  assert_eq(
    picks(["logo.png"], "logo.png", scales),
    scales.map(_ => "logo.png"),
  )
}

///|
test "分辨率目录只认文件所在的那一层，直接写变体的名字时用它自己" {
  let bundle = sample([
    "图标/标志.png", "图标/1.5x/标志.png", "2x2/a.png", "2.0x/map/b.png",
    "0x/c.png", ".x/d.png",
  ])
  let resolve = (name, scale) => {
    bundle.variants.get(name).map(list => choose(list, scale))
  }
  assert_eq(
    resolve("图标/标志.png", 1.5),
    Some({ name: "图标/1.5x/标志.png", scale: 1.5, }),
  )
  assert_eq(
    resolve("图标/1.5x/标志.png", 1.0),
    Some({ name: "图标/1.5x/标志.png", scale: 1.5, }),
  )
  assert_eq(resolve("a.png", 2.0), None)
  assert_eq(resolve("map/b.png", 2.0), None)
  assert_eq(
    resolve("2.0x/map/b.png", 2.0),
    Some({ name: "2.0x/map/b.png", scale: 1.0, }),
  )
  assert_eq(resolve("c.png", 1.0), None)
  assert_eq(resolve("d.png", 1.0), None)
}

///|
test "读取：按清单里的位置取，不在清单里的名字、绝对路径和 .. 一律没有" {
  let before = revision()
  let stored : Map[String, Bytes] = {
    "files/logo.png": b"1",
    "named/ab12.png": b"2",
    "files/hi.txt": b"\xef\xbb\xbf\xe4\xbd\xa0\xe5\xa5\xbd",
    "files/gbk.txt": b"\xc4\xe3",
    "files/empty.bin": b"",
  }
  install(
    {
      "version": 1,
      "files": {
        "logo.png": "files/logo.png",
        "2.0x/logo.png": "named/ab12.png",
        "hi.txt": "files/hi.txt",
        "gbk.txt": "files/gbk.txt",
        "empty.bin": "files/empty.bin",
        "lost.bin": "files/lost.bin",
      },
      "fonts": [{ "family": "Brand", "files": ["b.ttf"] }],
    },
    path => stored.get(path),
  )
  assert_eq(revision(), before + 1)
  assert_eq(load("logo.png"), Some(b"1"))
  assert_eq(load("logo.png", scale=3.0), Some(b"2"))
  assert_eq(resolve("logo.png", scale=3.0), Some(("2.0x/logo.png", 2.0)))
  assert_eq(load("empty.bin"), Some(b""))
  assert_eq(load("lost.bin"), None)
  assert_eq(load_text("hi.txt"), Some("你好"))
  assert_eq(load_text("gbk.txt"), None)
  assert_eq(load_text("none.txt"), None)
  for
    name in [
      "", "/logo.png", "../logo.png", "a/../logo.png", "./logo.png", "files/logo.png",
      "2.0x\\logo.png", "logo.png/",
    ] {
    assert_eq((name, load(name)), (name, None))
    assert_eq((name, resolve(name)), (name, None))
  }
  assert_eq(fonts().map(font => (font.family, font.files)), [
    ("Brand", ["b.ttf"]),
  ])
}
