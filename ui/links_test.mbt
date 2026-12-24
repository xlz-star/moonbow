///|
test "链接：登记之前到达的登记后按顺序交付，不在登记的调用里交付，也不重复" {
  let app = @ui.App::new()
  let seen = []
  app.open_link("reader://a")
  app.open_link("reader://b")
  app.poll_background() |> ignore
  app.on_open_link((url, _) => seen.push(url))
  assert_eq(seen, [])
  app.poll_background() |> ignore
  assert_eq(seen, ["reader://a", "reader://b"])
  app.poll_background() |> ignore
  assert_eq(seen.length(), 2)
}

///|
test "链接：运行中到达的、连续两次相同的、非 ASCII 和很长的都原样交付" {
  let app = @ui.App::new()
  let seen = []
  app.on_open_link((url, _) => seen.push(url))
  let long = "reader://笔记/🎈?text=" + "长a".repeat(100000)
  app.open_link("reader://a")
  app.open_link("reader://a")
  app.open_link(long)
  app.open_link("")
  assert_eq(seen, [])
  app.poll_background() |> ignore
  assert_eq(seen.length(), 3)
  assert_eq(seen[0], seen[1])
  assert_true(seen[2] == long)
  app.open_link("reader://a")
  app.poll_background() |> ignore
  assert_eq(seen.length(), 4)
}

///|
test "链接：处理时换掉函数，剩下的交给新的；处理时又收到的下一轮交付" {
  let app = @ui.App::new()
  let seen = []
  app.on_open_link((url, app) => {
    seen.push("旧 \{url}")
    app.open_link("reader://c")
    app.on_open_link((url, _) => seen.push("新 \{url}"))
  })
  app.open_link("reader://a")
  app.open_link("reader://b")
  app.poll_background() |> ignore
  assert_eq(seen, ["旧 reader://a", "新 reader://b"])
  app.poll_background() |> ignore
  assert_eq(seen, ["旧 reader://a", "新 reader://b", "新 reader://c"])
}

///|
test "地址栏：没有接入的平台返回空；接入后读写交给平台" {
  let app = @ui.App::new()
  assert_eq(app.location(), None)
  assert_false(app.set_location("#/a"))
  let bar = Ref("https://a.example/")
  let writes = []
  app.set_address_bar(() => bar.val, (url, replace) => {
    writes.push((url, replace))
    url != "https://b.example/"
  })
  assert_eq(app.location(), Some("https://a.example/"))
  assert_true(app.set_location("#/a"))
  assert_true(app.set_location("#/b", replace=true))
  assert_false(app.set_location("https://b.example/"))
  assert_eq(writes, [
    ("#/a", false),
    ("#/b", true),
    ("https://b.example/", false),
  ])
}
