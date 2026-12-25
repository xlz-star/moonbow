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
let all_platforms : Array[String] = ["desktop", "ios", "android", "ohos", "web"]

///|
/// `--platforms` 的值：逗号或空格分隔，也接受交互输入的编号（1 起）。
fn parse_platforms(values : Array[String]) -> Array[String] raise {
  let out = []
  for value in values {
    for item in value.split(",") {
      for word in item.split(" ") {
        let word = word.trim()
        if word.is_empty() {
          continue
        }
        let platform = match
          (Some(@string.parse_int(word)) catch { _ => None }) {
          Some(n) if n >= 1 && n <= all_platforms.length() =>
            all_platforms[n - 1]
          _ => word.to_lower().to_owned()
        }
        guard all_platforms.contains(platform) else {
          raise Failure(
            "不支持的平台 \{word}，可选 desktop、ios、android、ohos、web",
          )
        }
        if !out.contains(platform) {
          out.push(platform)
        }
      }
    }
  }
  guard !out.is_empty() else { raise Failure("至少选择一个平台") }
  out
}

///|
/// 没给 `--platforms` 时：在终端里让用户勾选；不是终端（脚本、CI）时只创建桌面端。
async fn ask_platforms() -> Array[String] {
  let tty = @process.run("sh", ["-c", "[ -t 0 ]"], stdin=@stdio.stdin) == 0
  if !tty {
    println(
      "没有指定 --platforms，只创建桌面端。之后可以用 mb create --platforms ios,android,ohos,web . 添加。",
    )
    return ["desktop"]
  }
  println(
    "选择要创建的平台，输入编号，用逗号或空格分隔（直接回车只选桌面）：",
  )
  for i, platform in all_platforms {
    println("  \{i + 1}) \{platform}")
  }
  @stdio.stdout.write("> ")
  let line = @stdio.stdin.read_until("\n").unwrap_or("")
  if line.trim().is_empty() {
    ["desktop"]
  } else {
    parse_platforms([line])
  }
}

///|
/// 平台的 MoonBit 入口包。
fn entry_package(platform : String) -> String {
  if platform == "desktop" {
    "main"
  } else {
    "cmd/\{platform}"
  }
}

///|
/// `mb create`：目录里没有 moon.mod 时新建应用，有时给已有的应用添加平台。
async fn create_command(
  dest : String,
  platforms : Array[String]?,
  org : String?,
) -> Unit {
  let platforms = match platforms {
    Some(values) => parse_platforms(values)
    None => ask_platforms()
  }
  let org = org.unwrap_or("com.example")
  let path = project_path(dest)
  let root = if path == "." { project_path(@fs.realpath(".")) } else { path }
  if @fs.exists("\{root}/moon.mod") {
    add_platforms(root.to_owned(), platforms, org)
    println("已在 \{dest} 添加 \{platforms.join("、")}。")
    return
  }
  create_project(dest, platforms~, org~)
  println(
    "已创建 Moonbow 应用 \{dest}（\{platforms.join("、")}）。共享界面在 app/counter.mbt。",
  )
  let device = if platforms.contains("desktop") {
    ""
  } else {
    " -d \{platforms[0]}"
  }
  if dest != "." {
    println("进入项目目录后执行 mb run\{device}。")
  } else {
    println("执行 mb run\{device} 启动应用。")
  }
}

///|
async fn create_project(
  dest : String,
  platforms~ : Array[String] = ["desktop"],
  org~ : String = "com.example",
) -> Unit {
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
  let config = starter_config(name.to_owned(), org, platforms)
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

  write("moon.mod", starter_manifest(name, framework_version()))
  write("moonbow.json", config)
  write(".gitignore", "moon.work\n.mooncakes/\n.moonbow/\n_build/\n")
  @fs.mkdir("\{root}/app")
  write("app/moon.pkg", starter_app_package)
  write("app/counter.mbt", starter_counter)
  write("app/counter_wbtest.mbt", starter_counter_test)
  @fs.mkdir("\{root}/assets")
  write("assets/hint.txt", "点按钮改变计数\n")
  add_platforms(root.to_owned(), platforms, org)
}

///|
/// 给应用添加平台：缺的 MoonBit 入口包和原生工程（templates/ 下的 Xcode、Gradle、
/// DevEco 工程）补上，已有的保留。
async fn add_platforms(
  root : String,
  platforms : Array[String],
  org : String,
) -> Unit {
  let manifest = @fs.read_file("\{root}/moon.mod").text()
  guard manifest_field(manifest, "name") is Some(module_name) else {
    raise Failure("\{root}/moon.mod 里没有 name")
  }
  let name = module_name.split("/").last().unwrap().to_owned()
  for platform in platforms {
    let entry = entry_package(platform)
    let dir = "\{root}/\{entry}"
    if @fs.exists(dir) {
      continue
    }
    guard @fs.exists("\{root}/app/moon.pkg") else {
      raise Failure(
        "没有 app/ 包，无法生成入口 \{entry}，请参照 mb create 生成的应用自己添加",
      )
    }
    @fs.mkdir(dir, recursive=true)
    let host = if platform == "desktop" { "platform" } else { platform }
    @fs.write_file(
      "\{dir}/moon.pkg",
      if platform == "web" {
        starter_web_package(module_name)
      } else {
        starter_entry_package(module_name, host)
      },
      create_mode=CreateNew,
    )
    @fs.write_file(
      "\{dir}/main.mbt",
      if platform == "desktop" {
        starter_desktop(name)
      } else {
        starter_mobile
      },
      create_mode=CreateNew,
    )
  }
  // 共享界面要能编译到浏览器
  if platforms.contains("web") && @fs.exists("\{root}/app/moon.pkg") {
    let path = "\{root}/app/moon.pkg"
    let source = @fs.read_file(path).text()
    let native_only = "supported_targets = \"native\""
    if source.contains(native_only) {
      @fs.write_file(
        path,
        source.replace(
          old=native_only,
          new="supported_targets = \"native+wasm-gc\"",
        ),
        create_mode=CreateOrTruncate,
      )
    }
  }
  // web 没有原生工程
  let projects = platforms.filter(p => p is ("ios" | "android" | "ohos"))
  let native = []
  for platform in projects {
    if !@fs.exists("\{root}/\{platform}") {
      native.push(platform)
    }
  }
  for platform in projects {
    if !native.contains(platform) {
      println("\{root}/\{platform} 已存在，保留原有工程。")
    }
  }
  guard !native.is_empty() else { return }
  // 工程模板和构建脚本来自应用实际依赖的框架版本。
  let (_, framework) = project_paths(package_tree(cwd=root))
  let framework = if framework.has_prefix("/") {
    framework
  } else {
    "\{root}/\{framework}"
  }
  let script = "\{framework}/scripts/app/create.cjs"
  guard @fs.exists(script) else {
    raise Failure(
      "\{framework} 没有平台工程模板，需要 xlz-star/moonbow 0.7.0 以上",
    )
  }
  let args = [script, root, name, org]
  args.append(native)
  let status = @process.run("node", args)
  guard status == 0 else { raise Failure("生成平台工程失败") }
}

///|
/// 移动端的标识写在各自的工程里，桌面没有工程，写在 moonbow.json 里。规则和
/// scripts/app/create.cjs 给 iOS 用的相同：全部小写，下划线换成连字符。
fn starter_config(
  name : String,
  org : String,
  platforms : Array[String],
) -> String raise {
  let desktop = if platforms.contains("desktop") {
    for part in org.split(".") {
      guard part is [first, ..] &&
        first.is_ascii_alphabetic() &&
        part
        .iter()
        .all(c => {
          c.is_ascii_alphabetic() || c.is_ascii_digit() || c is ('-' | '_')
        }) else {
        raise Failure("无效的组织标识：\{org}，应当像 com.example")
      }
    }
    let id = "\{org}.\{name.to_lower()}".replace_all(old="_", new="-")
    ",\n  \"desktop\": { \"id\": \"\{id}\" }"
  } else {
    ""
  }
  "{\n  \"version\": \"1.0.0+1\",\n  \"assets\": [\"assets/\"]\{desktop}\n}\n"
}

///|
/// 起始代码按这个版本写成。新项目用同一个 minor 里最新的补丁版，见 `newest_patch`。
const FRAMEWORK_VERSION : String = "0.11.2"

///|
/// `x.y.z` 拆成 `x.y` 和 `z`，预发布版本等其他写法返回 `None`。
fn split_patch(version : String) -> (String, Int32)? {
  guard version.rev_find(".") is Some(i) else { return None }
  let patch = version[i + 1:]
  guard !patch.is_empty() && patch.iter().all(c => c.is_ascii_digit()) else {
    return None
  }
  let patch = @string.parse_int(patch) catch { _ => return None }
  Some((version[:i].to_owned(), patch))
}

///|
/// 注册表索引（每行一个版本的 JSON）里和 `base` 同一个 minor、没有撤回的最新版本；没有
/// 更新的就是 `base`。
fn newest_patch(index : String, base : String) -> String {
  guard split_patch(base) is Some((minor, base_patch)) else { return base }
  let mut best = base
  let mut best_patch = base_patch
  for line in index.split("\n") {
    let entry = @json.parse(line) catch { _ => continue }
    guard entry is { "version": String(version), "yanked"? : yanked, .. } &&
      !(yanked is Some(True)) &&
      split_patch(version) is Some((same, patch)) &&
      same == minor &&
      patch > best_patch else {
      continue
    }
    best = version
    best_patch = patch
  }
  best
}

///|
/// 只看本机已有的索引，不联网；安装或更新过 mooncakes 上的包时 moon 会更新它。
async fn framework_version() -> String {
  let home = match @env.get_env_var("MOON_HOME") {
    Some(home) => home
    None => {
      let user = if host_os() == "windows" { "USERPROFILE" } else { "HOME" }
      guard @env.get_env_var(user) is Some(home) else {
        return FRAMEWORK_VERSION
      }
      "\{home}/.moon"
    }
  }
  let index = "\{home}/registry/index/user/xlz-star/moonbow.index"
  guard @fs.exists(index) else { return FRAMEWORK_VERSION }
  newest_patch(@fs.read_file(index).text(), FRAMEWORK_VERSION)
}

///|
fn starter_manifest(name : StringView, framework : String) -> String {
  (
    $|name = "local/\{name}"
    $|
    $|version = "0.1.0"
    $|
    $|preferred_target = "native"
    $|
    $|import {
    $|  "xlz-star/moonbow@\{framework}",
    $|}
    $|
  )
}

///|
/// `module` 是 moon.mod 的完整模块名。
fn starter_entry_package(module_name : StringView, platform : String) -> String {
  (
    $|import {
    $|  "\{module_name}/app",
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
/// Web 入口是 wasm-gc 可执行包，链接选项让字符串用 JS 内置类型。
fn starter_web_package(module_name : StringView) -> String {
  (
    $|import {
    $|  "\{module_name}/app",
    $|  "xlz-star/moonbow/ui",
    $|  "xlz-star/moonbow/web" @host,
    $|}
    $|
    $|supported_targets = "wasm-gc"
    $|
    $|pkgtype(kind: "executable")
    $|
    $|options(
    $|  link: {
    $|    "wasm-gc": {
    $|      "use-js-builtin-string": true,
    $|      "imported-string-constants": "_",
    $|    },
    $|  },
    $|)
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
  #|  "xlz-star/moonbow/assets",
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
  #|  .child(
  #|    @ui.div()
  #|    .text_size(13.0)
  #|    .text_color(@scene.rgb(0x7A819FU))
  #|    // 文字在 assets/hint.txt，由 moonbow.json 的 "assets" 声明随应用打包
  #|    .child(@assets.load_text("hint.txt").unwrap_or("").trim().to_owned()),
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
