///|
fn lookup(env : Map[String, String]) -> (String) -> String? {
  name => env.get(name)
}

///|
test "XDG：没有设置时用 HOME 下的默认位置，设置了就用设置的" {
  let home = lookup({ "HOME": "/home/小 明" })
  let none = (_ : String) => ""
  assert_eq(
    xdg_dir(Data, "com.example.a", 1000, home, none),
    "/home/小 明/.local/share/com.example.a",
  )
  assert_eq(
    xdg_dir(Cache, "com.example.a", 1000, home, none),
    "/home/小 明/.cache/com.example.a",
  )
  assert_eq(
    xdg_dir(Documents, "com.example.a", 1000, home, none),
    "/home/小 明/Documents/com.example.a",
  )
  assert_eq(
    xdg_dir(Temporary, "com.example.a", 1000, home, none),
    "/tmp/com.example.a-1000",
  )
  let custom = lookup({
    "XDG_DATA_HOME": "/data/",
    "XDG_CACHE_HOME": "/cache",
    "TMPDIR": "/run/tmp/",
  })
  assert_eq(xdg_dir(Data, "a", 1, custom, none), "/data/a")
  assert_eq(xdg_dir(Cache, "a", 1, custom, none), "/cache/a")
  assert_eq(xdg_dir(Temporary, "a", 1, custom, none), "/run/tmp/a-1")
}

///|
test "XDG：忽略相对路径；HOME 也没有时报错" {
  let env = lookup({ "HOME": "/h", "XDG_DATA_HOME": "data", "TMPDIR": "tmp" })
  assert_eq(xdg_dir(Data, "a", 1, env, _ => ""), "/h/.local/share/a")
  assert_eq(xdg_dir(Temporary, "a", 1, env, _ => ""), "/tmp/a-1")
  for kind in [Kind::Data, Cache, Documents] {
    let failed = try xdg_dir(kind, "a", 1, _ => None, _ => "") |> ignore catch {
      Unavailable(_) => true
      _ => false
    } noraise {
      _ => false
    }
    assert_true(failed)
  }
}

///|
test "XDG：文档目录读 user-dirs.dirs" {
  let env = lookup({ "HOME": "/h", "XDG_CONFIG_HOME": "/cfg" })
  let dir = (text : String) => {
    xdg_dir(Documents, "a", 1, env, path => {
      if path == "/cfg/user-dirs.dirs" {
        text
      } else {
        ""
      }
    })
  }
  assert_eq(
    dir(
      "# 注释\nXDG_DESKTOP_DIR=\"$HOME/桌面\"\nXDG_DOCUMENTS_DIR=\"$HOME/我的 文档\"\n",
    ),
    "/h/我的 文档/a",
  )
  assert_eq(dir("XDG_DOCUMENTS_DIR=\"/mnt/a \\\"b\\\"/\""), "/mnt/a \"b\"/a")
  assert_eq(dir("XDG_DOCUMENTS_DIR=\"$HOME/\""), "/h/a")
  // 相对路径和没有结束引号的行无效
  assert_eq(dir("XDG_DOCUMENTS_DIR=\"docs\""), "/h/Documents/a")
  assert_eq(dir("XDG_DOCUMENTS_DIR=\"$HOME/x"), "/h/Documents/a")
}
