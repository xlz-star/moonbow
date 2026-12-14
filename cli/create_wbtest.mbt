///|
async fn expect_create_rejected(path : String) -> Unit {
  try create_project(path) catch {
    Failure(_) => ()
    err => raise err
  } noraise {
    _ => fail("不应在此路径创建项目：\{path}")
  }
}

///|
async test "创建项目前先验证目录名，不在无效路径下留下文件" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  for name in ["1App", "_App", "-App", "A B", "A.B", "应用", "A月"] {
    expect_create_rejected("\{base}/with spaces/\{name}")
  }
  assert_true(@fs.readdir(base).is_empty())
  let dest = "\{base}/with spaces/My-App_2"
  create_project("\{dest}/")
  let manifest = @fs.read_file("\{dest}/moon.mod").text()
  assert_true(manifest.contains("\"local/My-App_2\""))
}

///|
async test "仅含隐藏文件的目录也不能写入" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let dest = "\{base}/Example"
  @fs.mkdir(dest)
  @fs.write_file("\{dest}/.gitignore", "keep")
  expect_create_rejected(dest)
  assert_eq(@fs.readdir(dest, include_hidden=true), [".gitignore"])
  assert_eq(@fs.read_file("\{dest}/.gitignore").text(), "keep")
}

///|
async test "拒绝目录内的符号链接及指向空目录的项目路径" {
  let base = @fs.tmpdir(prefix="moonbow")
  defer @fs.rmdir(base, recursive=true)
  let empty = "\{base}/Empty"
  let dest = "\{base}/Example"
  @fs.mkdir(empty)
  @fs.mkdir(dest)
  @fs.symlink("\{dest}/Alias", target=empty)
  expect_create_rejected(dest)
  expect_create_rejected("\{dest}/Alias/")
  assert_eq(@fs.readdir(dest), ["Alias"])
  assert_true(@fs.readdir(empty).is_empty())
}
