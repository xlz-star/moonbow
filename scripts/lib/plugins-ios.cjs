// iOS 的插件接入，读 plugins.cjs 写出的 _build/moonbow/plugins-ios.json。
//
//   node plugins-ios.cjs host <结果文件> <汇集目录> <框架 Swift 目录>
//     把框架宿主、各插件的 Swift/ObjC 源码和生成的注册代码汇集到一个目录，Xcode 工程的
//     文件系统同步组指向它（MOONBOW_IOS_HOST），插件和框架编进同一个 Runner 模块。
//   node plugins-ios.cjs needs-settings <结果文件>
//     有插件声明 entitlements 或 info_plist 时输出 1，脚本才去查 Xcode 的构建设置。
//   node plugins-ios.cjs check <结果文件> <ios 工程目录> [showBuildSettings 的 JSON]
//     检查应用是否满足插件的要求（entitlements、Info.plist 键、open_url 转发），只读不写。
//   node plugins-ios.cjs migrate <project.pbxproj>
//     旧工程的同步组指向框架的 ios/swift，改成 $(MOONBOW_IOS_HOST)。
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

class IosError extends Error {}
const fail = (message) => {
  throw new IosError(message);
};

const OLD_GROUP = 'path = "$(GPUI_ROOT)/ios/swift";';
const NEW_GROUP = 'path = "$(MOONBOW_IOS_HOST)";';
const GENERATED = "GeneratedPlugins.swift";

const safeName = (id) => id.replace(/[^A-Za-z0-9_.-]/g, "_");

// 每个插件由 GPUIPlugins.add 创建，init 抛出的错误只跳过这个插件。类名直接引用，缺失时编译失败。
function registrant(plugins) {
  const lines = [
    "// 由 mb 生成，不要编辑。",
    "import Foundation",
    "",
    "@MainActor",
    "@objc(GPUIGeneratedPlugins)",
    "final class GPUIGeneratedPlugins: NSObject, GPUIPluginList {",
    "    static func register(_ registry: GPUIPlugins) {",
  ];
  for (const plugin of plugins.filter((p) => p.plugin)) {
    lines.push(`        registry.add(${JSON.stringify(plugin.id)}, ${plugin.plugin}.self)`);
  }
  lines.push("    }", "}", "");
  return lines.join("\n");
}

// 汇集目录里每个文件的来源：相对路径 → 内容。Swift 要求同一模块里的文件名不重复。
function hostFiles(result, frameworkSwift) {
  const files = new Map();
  const names = new Map();
  const add = (rel, content, owner) => {
    const base = path.basename(rel);
    if (base.endsWith(".swift")) {
      const other = names.get(base);
      if (other) fail(`${owner} 和 ${other} 都有 ${base}，同一个 Swift 模块里的文件名不能重复，请给插件的文件换个名字`);
      names.set(base, owner);
    }
    files.set(rel, content);
  };
  for (const name of fs.readdirSync(frameworkSwift).sort()) {
    const file = path.join(frameworkSwift, name);
    if (fs.statSync(file).isFile()) add(path.join("moonbow", name), fs.readFileSync(file), "Moonbow");
  }
  for (const plugin of result.plugins) {
    for (const file of plugin.files) {
      const source = plugin.sources.find((dir) => file.startsWith(dir + path.sep));
      add(path.join("plugins", safeName(plugin.id), path.relative(source, file)), fs.readFileSync(file), plugin.id);
    }
  }
  add(GENERATED, Buffer.from(registrant(result.plugins)), "mb");
  return files;
}

// 只改动内容变化的文件，删掉多余的，保留 Xcode 的增量编译。
function syncDir(dir, files) {
  const keep = new Set();
  for (const [rel, content] of files) {
    const file = path.join(dir, rel);
    keep.add(file);
    if (fs.existsSync(file) && fs.readFileSync(file).equals(content)) continue;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  const prune = (folder) => {
    for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
      const file = path.join(folder, entry.name);
      if (entry.isDirectory()) {
        prune(file);
        if (fs.readdirSync(file).length === 0) fs.rmdirSync(file);
      } else if (!keep.has(file)) fs.rmSync(file);
    }
  };
  if (fs.existsSync(dir)) prune(dir);
}

function needsSettings(result) {
  return result.plugins.some((p) => (p.entitlements || []).length || (p.info_plist || []).length);
}

function readPlist(file) {
  return JSON.parse(execFileSync("plutil", ["-convert", "json", "-o", "-", file], { encoding: "utf8" }));
}

// Runner target 的构建设置（showBuildSettings 的 JSON 里 Runner 那一项，没有时取第一项）。
function runnerSettings(json) {
  const list = JSON.parse(json);
  const entry = list.find((item) => item.target === "Runner") || list[0];
  return entry ? entry.buildSettings : {};
}

function listSwift(dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (["build", "DerivedData", "Pods", "_build"].includes(entry.name) || entry.name.startsWith(".")) continue;
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...listSwift(file));
    else if (entry.name.endsWith(".swift")) out.push(file);
  }
  return out;
}

// 应用要为插件做的事：返回问题列表，每条带上要加的内容。
function check(result, project, settings) {
  const problems = [];
  const resolve = (value) => (path.isAbsolute(value) ? value : path.join(settings.PROJECT_DIR || project, value));
  const wantedEntitlements = result.plugins.flatMap((p) => (p.entitlements || []).map((key) => [key, p.id]));
  if (wantedEntitlements.length) {
    const file = settings.CODE_SIGN_ENTITLEMENTS;
    const have = file && fs.existsSync(resolve(file)) ? readPlist(resolve(file)) : {};
    const missing = wantedEntitlements.filter(([key]) => !(key in have));
    if (missing.length) {
      problems.push(
        (file ? `${file} 里缺少插件需要的 entitlements` :
          "工程没有设置 CODE_SIGN_ENTITLEMENTS，插件需要 entitlements") +
          `（描述文件里也要开通相应能力）：\n` +
          missing.map(([key, id]) => `  - ${key}（${id}）`).join("\n"),
      );
    }
  }
  const wantedKeys = result.plugins.flatMap((p) => (p.info_plist || []).map((key) => [key, p.id]));
  if (wantedKeys.length) {
    const file = settings.INFOPLIST_FILE;
    const have = file && fs.existsSync(resolve(file)) ? readPlist(resolve(file)) : {};
    const missing = wantedKeys.filter(([key]) => !(key in have) && !settings[`INFOPLIST_KEY_${key}`]);
    if (missing.length) {
      problems.push(
        `${file || "Info.plist"} 里缺少插件需要的键，请写上给用户看的说明：\n` +
          missing.map(([key, id]) => `  - ${key}（${id}）`).join("\n"),
      );
    }
  }
  const hooked = result.plugins.filter((p) => (p.hooks || []).includes("open_url"));
  if (hooked.length) {
    const forwarded = listSwift(project).some((file) => /\.plugins\.open\(/.test(fs.readFileSync(file, "utf8")));
    if (!forwarded) {
      problems.push(
        `${hooked.map((p) => p.id).join("、")} 要处理应用收到的链接，SceneDelegate 里要转发给插件：\n\n` +
          "    // scene(_:willConnectTo:options:) 里，冷启动带来的链接\n" +
          "    GPUIEngine.shared.plugins.open(connectionOptions.urlContexts)\n\n" +
          "    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {\n" +
          "        let rest = contexts.subtracting(GPUIEngine.shared.plugins.open(contexts))\n" +
          "        // rest 是插件没有处理的链接\n" +
          "    }",
      );
    }
  }
  return problems;
}

// 返回 true 表示改动了文件。
function migrate(pbxproj) {
  const text = fs.readFileSync(pbxproj, "utf8");
  if (text.includes(NEW_GROUP)) return false;
  const count = text.split(OLD_GROUP).length - 1;
  if (count !== 1) {
    fail(
      `${pbxproj} 里找不到框架 Swift 源码的同步组（${OLD_GROUP}），无法自动接入插件。\n` +
        `请在 Xcode 里把指向 Moonbow 的 ios/swift 的文件夹换成 $(MOONBOW_IOS_HOST)。`,
    );
  }
  fs.writeFileSync(pbxproj, text.replace(OLD_GROUP, NEW_GROUP));
  return true;
}

function main(argv) {
  const [command, ...args] = argv;
  const load = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
  if (command === "host") syncDir(path.resolve(args[1]), hostFiles(load(args[0]), path.resolve(args[2])));
  else if (command === "needs-settings") console.log(needsSettings(load(args[0])) ? "1" : "0");
  else if (command === "check") {
    const settings = args[2] ? runnerSettings(fs.readFileSync(args[2], "utf8")) : {};
    const problems = check(load(args[0]), path.resolve(args[1]), settings);
    if (problems.length) fail(`应用还不满足插件的要求：\n\n${problems.join("\n\n")}`);
  } else if (command === "migrate") {
    if (migrate(args[0])) console.log(`已把 ${path.basename(path.dirname(args[0]))} 的框架源码目录改为 $(MOONBOW_IOS_HOST)，以便编入插件`);
  } else fail("用法：plugins-ios.cjs host|needs-settings|check|migrate ...");
}

module.exports = { registrant, hostFiles, syncDir, check, migrate, IosError };

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof IosError)) throw error;
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
