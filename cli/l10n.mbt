// `mb gen-l10n`：把 ARB 生成 MoonBit 的本地化代码。检查和生成在 l10n_arb.mbt、l10n_gen.mbt，
// 这里只做文件读写。

///|
/// 内容变了才写，保留增量构建的缓存。返回是否写入。
async fn l10n_write_if_changed(path : String, content : String) -> Bool {
  if @fs.exists(path) && @fs.read_file(path).text() == content {
    return false
  }
  @fs.write_file(path, content)
  true
}

///|
async fn l10n_make_dir(path : String) -> Unit {
  @fs.mkdir(path, recursive=true, allow_exist=true)
}

///|
/// 生成的代码用到 i18n 和 `@debug.Debug`，包要导入它们。目录里还没有包配置时写一份，已有的
/// 不改，只提醒缺哪个。
async fn l10n_ensure_package(dir : String) -> Unit {
  let manifest = "\{dir}/moon.pkg"
  let legacy = "\{dir}/moon.pkg.json"
  if @fs.exists(manifest) || @fs.exists(legacy) {
    let existing = if @fs.exists(manifest) { manifest } else { legacy }
    let text = @fs.read_file(existing).text()
    for needed in ["xlz-star/moonbow/i18n", "moonbitlang/core/debug"] {
      if !text.contains(needed) {
        @stdio.stderr.write(
          "警告：\{existing} 没有导入 \{needed}，生成的代码需要它\n",
        )
      }
    }
    return
  }
  @fs.write_file(manifest, l10n_package_manifest)
  println("已创建 \{manifest}")
}

///|
let l10n_package_manifest : String =
  #|import {
  #|  "moonbitlang/core/debug",
  #|  "xlz-star/moonbow/i18n",
  #|}
  #|

///|
/// 读 arb-dir 下的全部 `.arb`（按文件名排序）。
async fn l10n_read_sources(arb_dir : String) -> Array[L10nSource] {
  guard @fs.exists(arb_dir) else {
    raise Failure(
      "找不到 arb-dir \{arb_dir}，请创建它并放入 ARB 文件，或用 --arb-dir 指定",
    )
  }
  let names = @fs.readdir(arb_dir).filter(name => name.has_suffix(".arb"))
  names.sort()
  let sources = []
  for name in names {
    let path = "\{arb_dir}/\{name}"
    sources.push({ path, file: name, text: @fs.read_file(path).text(), })
  }
  sources
}

///|
/// 按当前目录的配置生成本地化代码。
async fn l10n_generate_project(overrides : Map[String, L10nValue]) -> Unit {
  let config = l10n_load_config(overrides)
  let sources = l10n_read_sources(config.arb_dir)
  let output = l10n_generate(sources, config)
  l10n_make_dir(config.output_dir)
  let path = "\{config.output_dir}/\{config.output_file}"
  let changed = l10n_write_if_changed(path, output.code)
  if output.untranslated is Some(report) {
    let file = config.untranslated_messages_file.unwrap()
    let parent = match file.rev_find("/") {
      Some(i) => file[:i].to_owned()
      None => ""
    }
    if !parent.is_empty() {
      l10n_make_dir(parent)
    }
    ignore(l10n_write_if_changed(file, report))
  }
  l10n_ensure_package(config.output_dir)
  let summary = "\{output.message_count} 条消息，\{output.locales.join("、")}"
  if changed {
    println("已生成 \{path}（\{summary}）")
  } else {
    println("\{path} 已是最新（\{summary}）")
  }
  if output.missing_count > 0 {
    println(
      "\{output.missing_count} 条缺译用模板文字回退，清单见 \{config.untranslated_messages_file.unwrap()}",
    )
  }
}

///|
async fn gen_l10n_command(args : @argparse.Matches) -> Unit {
  l10n_generate_project(l10n_cli_options(args))
}
