///|
fn project_path(path : String) -> StringView {
  if host_os() == "windows" && path.contains("\\") {
    path.replace_all(old="\\", new="/").trim_end(chars="/")
  } else {
    path.trim_end(chars="/")
  }
}

///|
fn valid_project_name(name : StringView) -> Bool {
  guard name is [first, .. rest] else { return false }
  guard first.is_ascii_alphabetic() else { return false }
  for c in rest {
    if !(c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '-' || c == '_') {
      return false
    }
  }
  true
}

///|
async fn create_project(dest : String) -> Unit {
  let path = project_path(dest)
  let root = if path == "." { project_path(@fs.realpath(".")) } else { path }
  let name = match root.rev_find("/") {
    Some(i) => root[i + 1:]
    None => root
  }
  guard valid_project_name(name) else {
    raise Failure(
      "项目名必须以英文字母开头，只能包含英文字母、数字、连字符和下划线。",
    )
  }
  @fs.mkdir(root, recursive=true, allow_exist=true)
  guard @fs.kind(root, follow_symlink=false) is Directory else {
    raise Failure("项目目录不能是符号链接：\{dest}")
  }
  let dir = @fs.opendir(root)
  defer dir.close()
  guard dir.next(include_hidden=true) is None else {
    raise Failure("项目目录非空：\{dest}")
  }
  // 即使检查后出现同名文件，也不能覆盖。
  async fn write(path : String, source : String) -> Unit {
    let file = dir.open(path, mode=WriteOnly, create_mode=CreateNew)
    defer file.close()
    file.write(source)
  }

  write("moon.mod", starter_manifest(name))
  write(".gitignore", "moon.work\n.mooncakes/\n.moonbow/\n_build/\n")
  @fs.mkdir("\{root}/app")
  write("app/moon.pkg", starter_app_package)
  write("app/counter.mbt", starter_counter)
  write("app/counter_wbtest.mbt", starter_counter_test)
  @fs.mkdir("\{root}/main")
  write("main/moon.pkg", starter_entry_package(name, "platform"))
  write("main/main.mbt", starter_desktop(name))
  @fs.mkdir("\{root}/cmd")
  for platform in ["ios", "android", "ohos"] {
    let path = "cmd/\{platform}"
    @fs.mkdir("\{root}/\{path}")
    write("\{path}/moon.pkg", starter_entry_package(name, platform))
    write("\{path}/main.mbt", starter_mobile)
  }
}

///|
const FRAMEWORK_VERSION : String = "0.5.1"

///|
fn starter_manifest(name : StringView) -> String {
  (
    $|name = "local/\{name}"
    $|
    $|version = "0.1.0"
    $|
    $|preferred_target = "native"
    $|
    $|import {
    $|  "xlz-star/moonbow@\{FRAMEWORK_VERSION}",
    $|}
    $|
  )
}

///|
fn starter_entry_package(name : StringView, platform : String) -> String {
  (
    $|import {
    $|  "local/\{name}/app",
    $|  "xlz-star/moonbow/\{platform}" @host,
    $|  "xlz-star/moonbow/ui",
    $|}
    $|
    $|supported_targets = "native"
    $|
    $|pkgtype(kind: "executable")
    $|
  )
}

///|
fn starter_desktop(name : StringView) -> String {
  (
    $|///|
    $|fn main {
    $|  let app = @ui.App::new()
    $|  if app.text_system().load_system_fonts() == 0 {
    $|    println("Moonbow: 没有找到系统字体，文字不会显示")
    $|  }
    $|  let options = @host.WindowOptions::new(
    $|    title="\{name}",
    $|    width=440.0,
    $|    height=380.0,
    $|    background=@app.background,
    $|  )
    $|  @host.run(app, options, @app.mount)
    $|}
    $|
  )
}

///|
let starter_mobile : String =
  #|///|
  #|fn main {
  #|  @host.run(@ui.App::new(), background=@app.background, @app.mount)
  #|}
  #|

///|
let starter_app_package : String =
  #|import {
  #|  "xlz-star/moonbow/scene",
  #|  "xlz-star/moonbow/ui",
  #|}
  #|
  #|supported_targets = "native"
  #|

///|
let starter_counter : String =
  #|///|
  #|pub let background : @scene.Rgba = @scene.rgb(0xF5F7FFU)
  #|
  #|///|
  #|pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  #|  let root = app.new_entity(_ => Counter::{ count: 0 })
  #|  window.set_root(root)
  #|  // @moonbow:dev let state = root.read(app)
  #|  // @moonbow:dev if @mbwatch.restore() is Number(n, ..) { state.count = n.to_int() }
  #|  // @moonbow:dev @mbwatch.checkpoint(() => Json::number(state.count.to_double()))
  #|}
  #|
  #|///|
  #|priv struct Counter {
  #|  mut count : Int32
  #|}
  #|
  #|///|
  #|priv enum Action {
  #|  Decrement
  #|  Reset
  #|  Increment
  #|}
  #|
  #|///|
  #|fn increment(count : Int32) -> Int32 {
  #|  count + 1
  #|}
  #|
  #|///|
  #|fn Counter::apply(self : Counter, action : Action) -> Unit {
  #|  match action {
  #|    Decrement => self.count -= 1
  #|    Reset => self.count = 0
  #|    Increment => self.count = increment(self.count)
  #|  }
  #|}
  #|
  #|///|
  #|fn button(action : Action, cx : @ui.Context[Counter]) -> @ui.Div {
  #|  let label = match action {
  #|    Decrement => "−"
  #|    Reset => "重置"
  #|    Increment => "+"
  #|  }
  #|  let primary = action is Increment
  #|  let white = @scene.rgb(0xFFFFFFU)
  #|  let accent = @scene.rgb(0x4945CEU)
  #|  @ui.div()
  #|  .id(label)
  #|  .flex_1()
  #|  .h(56.0)
  #|  .flex_row()
  #|  .items_center()
  #|  .justify_center()
  #|  .rounded(16.0)
  #|  .shadow_sm()
  #|  .bg(if primary { accent } else { white })
  #|  .text_color(if primary { white } else { accent })
  #|  .text_size(if action is Reset { 16.0 } else { 26.0 })
  #|  .font_weight(600)
  #|  .cursor_pointer()
  #|  .hover(s => {
  #|    s.bg(if primary { @scene.rgb(0x3935B3U) } else { @scene.rgb(0xEEF0FFU) })
  #|  })
  #|  .active(s => {
  #|    s.bg(if primary { @scene.rgb(0x302C95U) } else { @scene.rgb(0xDFE3FFU) })
  #|  })
  #|  .on_click(
  #|    cx.listener((counter, _, _, cx) => {
  #|      counter.apply(action)
  #|      cx.notify()
  #|    }),
  #|  )
  #|  .child(label)
  #|}
  #|
  #|///|
  #|impl @ui.Render for Counter with fn render(self, window, cx) {
  #|  let (width, height) = window.viewport_size()
  #|  let compact = height < 300.0
  #|  let value = self.count.to_string()
  #|  let size : Float = if compact { 56.0 } else { 80.0 }
  #|  let fit = (width - 32.0) / Float::from_int(value.length())
  #|  @ui.div()
  #|  .size_full()
  #|  .flex_col()
  #|  .items_center()
  #|  .justify_center()
  #|  .px(16.0)
  #|  .gap(if compact { 10.0 } else { 24.0 })
  #|  .bg(background)
  #|  .child(
  #|    @ui.div()
  #|    .text_size(14.0)
  #|    .letter_spacing(2.0)
  #|    .font_weight(600)
  #|    .text_color(@scene.rgb(0x555D82U))
  #|    .child("MOONBOW"),
  #|  )
  #|  .child(
  #|    @ui.div()
  #|    .text_size(fit.clamp(min=16.0, max=size))
  #|    .font_weight(700)
  #|    .text_color(@scene.rgb(0x182043U))
  #|    .child(value),
  #|  )
  #|  .child(
  #|    @ui.div()
  #|    .w_full()
  #|    .max_w(300.0)
  #|    .flex_row()
  #|    .gap(12.0)
  #|    .child(button(Decrement, cx))
  #|    .child(button(Reset, cx))
  #|    .child(button(Increment, cx)),
  #|  )
  #|  .into_any()
  #|}
  #|

///|
let starter_counter_test : String =
  #|///|
  #|test "连按加减后可以重置，再从零继续计数" {
  #|  let counter = Counter::{ count: 0 }
  #|  counter.apply(Increment)
  #|  counter.apply(Increment)
  #|  counter.apply(Decrement)
  #|  assert_eq(counter.count, 1)
  #|  counter.apply(Reset)
  #|  assert_eq(counter.count, 0)
  #|  counter.apply(Decrement)
  #|  assert_eq(counter.count, -1)
  #|}
  #|
