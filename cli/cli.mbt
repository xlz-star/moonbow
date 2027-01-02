///|
const VERSION : String = "0.17.0"

///|
fn commands(name : String) -> @argparse.Command {
  let device = @argparse.OptionArg(
    "device",
    short='d',
    about="desktop、macos、windows、linux、android、ios、ohos 或 web",
  )
  // build 和 run 共用：构建模式、版本号、编译期常量、ABI。
  let locked = @argparse.FlagArg(
    "locked",
    about="检查插件锁文件，不更新它",
  )
  let mode_flags : Array[@argparse.FlagArg] = [
    locked,
    FlagArg("debug", about="调试构建（run 的默认值）"),
    FlagArg(
      "profile",
      about="性能分析构建：和 release 一样优化，appinfo 的模式是 profile",
    ),
    FlagArg("release", about="发布构建（build 的默认值）"),
  ]
  let variant = @argparse.OptionArg(
    "variant",
    about="moonbow.json 的 variants 名字，覆盖 build/run 的默认值",
  )
  let build_options : Array[@argparse.OptionArg] = [
    variant,
    OptionArg(
      "build-name",
      about="版本号 x.y.z，覆盖 moonbow.json 的 version",
    ),
    OptionArg(
      "build-number",
      about="构建号（正整数），覆盖 moonbow.json 的 version",
    ),
    OptionArg(
      "define",
      action=Append,
      about="编译期常量 名字=值，可重复，用 @appinfo.constant 读取",
    ),
    OptionArg(
      "define-from-file",
      action=Append,
      about="从 .json 或 .env 文件读取编译期常量，可重复",
    ),
    OptionArg(
      "target-platform",
      action=Append,
      about="android-arm64、android-x64、ohos-arm64、ohos-x64，可逗号分隔",
    ),
  ]
  @argparse.Command(
    name,
    version="Moonbow \{VERSION}",
    about="用 MoonBit 创建和运行 GPUI 风格的跨平台应用",
    arg_required_else_help=true,
    subcommands=[
      Command(
        "create",
        about="创建共享界面的多端应用；在已有应用里运行时添加平台",
        positionals=[
          PositionArg("directory", num_args=@argparse.ValueRange::single()),
        ],
        options=[
          OptionArg(
            "platforms",
            action=Append,
            about="desktop、ios、android、ohos、web，逗号分隔；不指定时交互选择",
          ),
          OptionArg(
            "org",
            about="应用标识的前缀，默认 com.example（iOS Bundle ID、Android 包名、鸿蒙 bundleName）",
          ),
        ],
      ),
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
          ..build_options,
        ],
        flags=[
          FlagArg(
            "watch",
            short='w',
            about="监听源码，热重载界面或增量构建并重启",
          ),
          ..mode_flags,
        ],
      ),
      Command(
        "build",
        about="构建桌面程序、Web 静态目录、APK、AAB、iOS 应用、IPA、HAP 或鸿蒙 APP",
        positionals=[
          PositionArg(
            "target",
            about="desktop、web、apk、appbundle（aab）、ios、ipa、hap 或 app",
          ),
        ],
        options=[
          ..build_options,
          OptionArg(
            "export-method",
            about="IPA 导出方式：app-store（默认）、ad-hoc、development、enterprise",
          ),
          OptionArg(
            "export-options-plist",
            about="IPA 用这个 ExportOptions.plist 导出",
          ),
          OptionArg(
            "code-size-directory",
            about="--analyze-size 的中间文件和结果放在这个目录，默认在 _build 下新建",
          ),
          OptionArg(
            "output-dir",
            about="最终产物的输出目录（前缀），默认 _build；覆盖 moonbow.json 的 build.output_dir",
          ),
        ],
        flags=[
          ..mode_flags,
          FlagArg("split-per-abi", about="每个 ABI 一个 APK"),
          FlagArg("simulator", about="build ios 构建模拟器应用"),
          FlagArg(
            "no-codesign",
            about="iOS 不签名；build ipa 只生成 xcarchive",
          ),
          FlagArg(
            "codesign",
            about="iOS 签名；覆盖 moonbow.json 的 codesign=false",
          ),
          FlagArg(
            "no-split-per-abi",
            about="不按 ABI 拆分 APK；覆盖 moonbow.json 的 split_per_abi=true",
          ),
          FlagArg(
            "no-simulator",
            about="构建真机应用；覆盖 moonbow.json 的 simulator=true",
          ),
          FlagArg(
            "analyze-size",
            about="构建后按文件和 MoonBit 包列出产物的大小，只用于 release，一次一个 ABI",
          ),
        ],
      ),
      Command(
        "plugins",
        about="列出插件和原生依赖，更新锁文件和注册代码",
        flags=[FlagArg("check", about="只检查锁文件，不写入"), locked],
      ),
      Command("check", about="检查当前应用的 MoonBit 代码", flags=[
        locked,
      ]),
      Command("test", about="运行当前应用的原生测试", flags=[locked]),
      Command("clean", about="清除当前应用的构建产物"),
      Command(
        "config",
        about="查看或检查 moonbow.json 的构建、运行默认配置",
        subcommand_required=true,
        subcommands=[
          Command("show", about="显示最终生效的默认值和来源", options=[
            variant,
          ]),
          Command("check", about="检查配置、变体和常量文件", options=[
            variant,
          ]),
        ],
      ),
      Command(
        "gen-l10n",
        about="由 ARB 文件生成本地化代码（读取 l10n.yaml 或 moonbow.json 的 l10n）",
        options=[
          OptionArg("arb-dir", about="ARB 所在目录，默认 app/l10n"),
          OptionArg(
            "template-arb-file",
            about="模板 ARB 文件名，默认 app_en.arb",
          ),
          OptionArg(
            "output-dir",
            about="输出目录，默认与 arb-dir 相同",
          ),
          OptionArg(
            "output-file",
            about="输出文件名，默认 app_localizations.mbt",
          ),
          OptionArg(
            "output-class",
            about="生成的类型名，默认 AppLocalizations",
          ),
          OptionArg(
            "preferred-supported-locales",
            action=Append,
            about="默认语言排在最前的语言列表，逗号分隔，可重复",
          ),
          OptionArg(
            "untranslated-messages-file",
            about="缺译回退到模板文字，并把缺译清单（JSON）写到这个文件；不给时缺译报错",
          ),
          OptionArg("header", about="写在生成文件开头的注释文字"),
        ],
        flags=[
          FlagArg(
            "required-resource-attributes",
            about="模板的每条消息都必须有 @键 元数据",
          ),
        ],
      ),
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
      create_command(
        args.values["directory"][0],
        args.values.get("platforms"),
        value(args, "org"),
      )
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
    "plugins" => {
      let (_, framework) = project_paths(package_tree())
      let script = "\{framework}/scripts/lib/plugins.cjs"
      guard @fs.exists(script) else {
        raise Failure("mb plugins 需要 Moonbow 0.8.0 以上")
      }
      let params = [script, "report"]
      if args.flags.get("check") == Some(true) ||
        args.flags.get("locked") == Some(true) {
        params.push("--check")
      }
      @process.run("node", params)
    }
    "test" | "check" => {
      let params = [command, "--target", "native"]
      let tree = package_tree()
      // 应用根目录同时是工作区根时，避免选中其他模块的测试。
      if @fs.exists("moon.work") {
        // 只选应用模块的根包。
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
      let env = plugin_env(args)
      desktop_plugins(tree, "*", env)
      @process.run("moon", params, extra_env=env)
    }
    "clean" =>
      @process.run("moon", [
        "clean",
        "--target-dir",
        @fs.realpath(".") + "/_build",
      ])
    "config" => {
      let (sub, sub_args) = match args.subcommand {
        Some(pair) => pair
        None =>
          raise Failure("用法：mb config show|check [--variant 名字]")
      }
      let variant = value(sub_args, "variant")
      match sub {
        "show" => config_show(variant)
        "check" => config_check(variant)
        _ => raise Failure("未知的 config 子命令 \{sub}")
      }
      0
    }
    "upgrade" => @process.run("moon", ["add", "--upgrade", "xlz-star/moonbow"])
    "gen-l10n" => {
      gen_l10n_command(args)
      0
    }
    "build" | "run" => {
      let run = command == "run"
      let config = project_config()
      let cli_target = if run { device } else { value(args, "target") }
      let variant = value(args, "variant")
      let watch = run && args.flags.get("watch") == Some(true)
      let output_dir_override = if run {
        None
      } else {
        value(args, "output-dir")
      }
      let defaults = resolve_defaults(
        config,
        run~,
        variant~,
        target_override=cli_target,
        output_dir_override~,
      )
      match resolve_target(defaults.target, run~, host=host_os()) {
        Desktop => {
          for key in ["device-id", "target-platform"] {
            guard args.values.get(key) is None else {
              raise Failure("桌面不接受 --\{key}")
            }
          }
          if watch {
            guard build_mode(
                args.flags,
                run=true,
                configured=Some(defaults.mode),
              ) ==
              "debug" else {
              raise Failure(
                "--watch 只用于开发，不能与 --profile、--release 同用",
              )
            }
            let prepared = prepare_build(
              args,
              config,
              defaults,
              "desktop",
              run=true,
            )
            let env = desktop_env(
              prepared.spec,
              prepared.defines_file,
              output_dir=prepared.output_dir,
            )
            for key, val in plugin_env(args) {
              env[key] = val
            }
            let (_, framework) = project_paths(package_tree())
            env["MOONBOW_ROOT"] = @fs.realpath(framework)
            return watch_project("desktop", "main", "", None, env)
          }
          desktop(command, args, config, defaults)
        }
        Mobile(platform, action) =>
          mobile(platform, action, args, config, defaults, watch~)
        Web(action) => {
          guard !watch else {
            raise Failure(
              "--watch 暂不支持 Web：改完代码重新运行 mb run -d web",
            )
          }
          web(action, args, config, defaults)
        }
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
