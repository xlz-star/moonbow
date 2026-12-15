///|
const VERSION : String = "0.7.0"

///|
fn commands(name : String) -> @argparse.Command {
  let device = @argparse.OptionArg(
    "device",
    short='d',
    about="desktop、macos、windows、linux、android、ios 或 ohos",
  )
  let abi = @argparse.OptionArg(
    "abi",
    about="Android 和鸿蒙支持 arm64-v8a、x86_64",
  )
  @argparse.Command(
    name,
    version="Moonbow \{VERSION}",
    about="用 MoonBit 创建和运行 GPUI 风格的跨平台应用",
    arg_required_else_help=true,
    subcommands=[
      Command("create", about="创建共享界面的多端应用", positionals=[
        PositionArg("directory", num_args=@argparse.ValueRange::single()),
      ]),
      Command("doctor", about="检查开发环境，可用 -d 指定平台", options=[
        device,
      ]),
      Command(
        "devices",
        about="列出本机桌面、已启动的模拟器和已连接的设备",
      ),
      Command(
        "run",
        about="启动应用，未配置默认目标时使用本机桌面",
        options=[
          device,
          OptionArg("device-id", about="指定模拟器或设备标识"),
          abi,
        ],
        flags=[
          FlagArg(
            "watch",
            short='w',
            about="监听源码，热重载界面或增量构建并重启",
          ),
          FlagArg(
            "release",
            about="桌面使用发布构建，移动端默认启用",
          ),
        ],
      ),
      Command(
        "build",
        about="构建本机桌面程序、APK、iOS 模拟器应用、IPA 或 HAP",
        positionals=[
          PositionArg("target", about="desktop、apk、ios、ipa 或 hap"),
        ],
        options=[abi],
      ),
      Command("check", about="检查当前应用的 MoonBit 代码"),
      Command("test", about="运行当前应用的原生测试"),
      Command("clean", about="清除当前应用的构建产物"),
      Command("upgrade", about="更新当前应用的 Moonbow 框架依赖"),
    ],
  )
}

///|
fn value(args : @argparse.Matches, key : String) -> String? {
  match args.values.get(key) {
    Some([s]) => Some(s)
    _ => None
  }
}

///|
async fn dispatch(command : String, args : @argparse.Matches) -> Int32 {
  let device = value(args, "device")
  match command {
    "doctor" => return doctor(device)
    "devices" => {
      devices()
      return 0
    }
    "create" => {
      let dest = args.values["directory"][0]
      create_project(dest)
      println(
        "已创建 Moonbow 应用 \{dest}。共享界面在 app/counter.mbt。",
      )
      if dest != "." {
        println("进入项目目录后执行 moonbow run。")
      } else {
        println("执行 moonbow run 启动应用。")
      }
      return 0
    }
    _ => ()
  }
  guard @fs.exists("moon.mod") else {
    raise Failure(
      "请在含 moon.mod 的应用根目录运行，或用 moonbow create <目录> 创建应用",
    )
  }
  match command {
    "test" | "check" => {
      let params = [command, "--target", "native"]
      // 应用根目录同时是工作区根时，避免选中其他模块的测试。
      if @fs.exists("moon.work") {
        let tree = package_tree()
        for index in tree.root {
          guard tree.nodes[index] is Object({ "rel": String(path), .. }) else {
            raise Failure("无法读取当前模块的包路径")
          }
          params.push("./" + path)
        }
        guard !tree.root.is_empty() else {
          raise Failure("当前应用没有 MoonBit 包")
        }
      }
      @process.run("moon", params)
    }
    "clean" =>
      @process.run("moon", [
        "clean",
        "--target-dir",
        @fs.realpath(".") + "/_build",
      ])
    "upgrade" => @process.run("moon", ["add", "--upgrade", "xlz-star/moonbow"])
    "build" | "run" => {
      let run = command == "run"
      let target = if run { device } else { value(args, "target") }
      let id = value(args, "device-id")
      let abi = value(args, "abi")
      let watch = run && args.flags.get("watch") == Some(true)
      guard !watch || args.flags.get("release") != Some(true) else {
        raise Failure("--watch 仅用于开发，不能与 --release 同用")
      }
      let config = project_config()
      let selected = target.unwrap_or(
        config.default_target.unwrap_or("desktop"),
      )
      match resolve_target(selected, run~, host=host_os()) {
        Desktop => {
          guard id is None && abi is None else {
            raise Failure("桌面不接受 --device-id 或 --abi")
          }
          if watch {
            return watch_project("desktop", "main", "", None, {})
          }
          let profile = if !run || args.flags.get("release") == Some(true) {
            "--release"
          } else {
            "--debug"
          }
          @process.run("moon", [command, "main", "--target", "native", profile])
        }
        Mobile(platform, action) =>
          mobile(platform, action, id, abi, config.mobile_script, watch~)
      }
    }
    _ => raise Failure("未知命令 \{command}")
  }
}

///|
/// 完整命令与短命令使用相同的选项、退出码和子进程行为。
pub async fn start(name : String) -> Unit {
  let status = try {
    // Windows 的 MOONC_OVERRIDE 需要可执行文件，由当前 CLI 转交编译参数。
    if @env.get_env_var("MOONBOW_COMPILER") is Some(tool) &&
      @env.get_env_var("MOONBOW_RECORD") is Some(directory) &&
      @env.get_env_var("MOONBOW_MODULE") is Some(name) {
      let args = [tool, directory, name]
      args.append(@env.args()[1:].to_owned())
      @env.exit(@process.run("node", args))
    }
    let cmd = commands(name)
    let args = cmd.parse()
    match args.subcommand {
      Some((command, options)) => dispatch(command, options)
      None => {
        println(cmd.render_help())
        0
      }
    }
  } catch {
    err => {
      let msg = match err {
        Failure(message) => message
        _ => err.to_string()
      }
      @stdio.stderr.write("\{name}: \{msg}\n")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
