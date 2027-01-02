// 插件收集：从入口包出发沿 `moon tree` 的源码依赖找出带 moonbow-plugin.json 的包，校验
// 清单、版本范围和冲突，对照应用的 moonbow.plugins.lock，把本平台要用的插件写进
// _build/moonbow/plugins-<平台>.json。各平台脚本只读这个结果文件。设计见 docs/plugins.md。
//
// 用法：
//   node plugins.cjs prepare <平台> <入口包|*> [应用目录]   输出结果文件的路径
//   node plugins.cjs desktop <平台> <入口包|*> [应用目录]   输出桌面编译器环境
//   node plugins.cjs ldflags <结果文件>                      输出链接参数
//   node plugins.cjs static <结果文件> <目标> <构建目录>     输出自带的静态库，每行一个绝对路径
//   node plugins.cjs members <结果文件>                      输出 moon.work 要加的本地模块
//   node plugins.cjs report [--check] [应用目录]             列出插件，并更新锁文件
//
// 环境变量：MOONBOW_ROOT（框架目录，默认本脚本所在的框架）、MOONBOW_BUILD_MODE
// （release 时锁文件必须一致）、MOONBOW_PLUGINS_LOCKED=1（同上）、MOONBOW_PLUGINS_LOCK
// （锁文件路径，默认 <应用>/moonbow.plugins.lock）。
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { execFileSync } = require("child_process");

const MANIFEST = "moonbow-plugin.json";
const LOCK = "moonbow.plugins.lock";
// 框架本身。它自带的插件（http/* 等）和框架同包发布，装进应用的版本必然就是应用解析到的框架
// 版本，清单里的 `moonbow` 范围没有可比较的对象，也不会随升版失配，所以不做范围检查。
const FRAMEWORK_MODULE = "xlz-star/moonbow";
const bundled = (plugin) => plugin.module === FRAMEWORK_MODULE;
const PLATFORMS = ["android", "ios", "ohos", "macos", "linux", "windows"];
const FIELDS = {
  android: ["plugin", "sources", "maven", "proguard", "permissions", "manifest", "libs", "static_libs"],
  ios: ["plugin", "sources", "frameworks", "libs", "static_libs", "entitlements", "info_plist", "hooks"],
  ohos: ["plugin", "sources", "libs", "static_libs", "permissions", "sdk"],
  macos: ["frameworks", "libs", "static_libs"],
  linux: ["libs", "static_libs"],
  // Windows 桌面用 MSVC，mb 没有编译器包装，系统库在 C 里写 #pragma comment(lib, ...)。
  // plugin 是入口 C 函数名，sources 是包内的 C 源目录（只收 .c/.h）；旧清单的 windows:{} 仍有效。
  windows: ["plugin", "sources", "static_libs"],
};
// static_libs 路径里的占位符，换成正在编译的目标：Android 和鸿蒙是 ABI，iOS 是 SDK 名。
const TARGET = "{target}";
const TARGETED = ["android", "ios", "ohos"];
const SOURCE_EXTENSIONS = { android: [".java"], ios: [".swift", ".m", ".h"], ohos: [".ets"], windows: [".c", ".h"] };
const IOS_HOOKS = ["open_url"];

class PluginError extends Error {}
const fail = (message) => {
  throw new PluginError(message);
};

// ── 版本范围：空格分隔的条件都要满足，条件是 [>=|>|<=|<|=]x.y.z ──

function parseVersion(text) {
  const match = /^(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$/.exec(text.trim());
  return match ? match.slice(1, 4).map(Number) : null;
}

function compareVersions(a, b) {
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] < b[i] ? -1 : 1;
  return 0;
}

function parseRange(range) {
  const terms = range.trim().split(/\s+/).filter(Boolean);
  if (terms.length === 0) return null;
  const parsed = [];
  for (const term of terms) {
    const match = /^(>=|<=|>|<|=)?(.+)$/.exec(term);
    const version = parseVersion(match[2]);
    if (!version) return null;
    parsed.push([match[1] || "=", version]);
  }
  return parsed;
}

function satisfies(version, range) {
  const v = parseVersion(version);
  const terms = parseRange(range);
  if (!v || !terms) return false;
  return terms.every(([op, want]) => {
    const c = compareVersions(v, want);
    return { ">=": c >= 0, ">": c > 0, "<=": c <= 0, "<": c < 0, "=": c === 0 }[op];
  });
}

// ── 清单 ──

const isStringArray = (value) => Array.isArray(value) && value.every((item) => typeof item === "string");

// 校验并规范化一份清单。路径保持相对包目录，由调用方解析。`own` 是应用自己的包：随应用一起
// 改，不必写兼容的框架版本。
function parseManifest(data, where, own = false) {
  if (data === null || typeof data !== "object" || Array.isArray(data)) fail(`${where} 应当是 JSON 对象`);
  for (const key of Object.keys(data)) {
    if (key !== "moonbow" && !PLATFORMS.includes(key)) fail(`${where}：未知字段 ${key}`);
  }
  if (!(own && data.moonbow === undefined) && (typeof data.moonbow !== "string" || !parseRange(data.moonbow))) {
    fail(`${where}：moonbow 字段必填，写兼容的框架版本范围，例如 ">=0.14.0 <0.15.0"`);
  }
  const manifest = { moonbow: data.moonbow, platforms: {} };
  for (const platform of PLATFORMS) {
    const section = data[platform];
    if (section === undefined) continue;
    const at = `${where} 的 ${platform}`;
    if (section === null || typeof section !== "object" || Array.isArray(section)) fail(`${at} 应当是对象`);
    for (const key of Object.keys(section)) {
      if (!FIELDS[platform].includes(key)) fail(`${at}：未知字段 ${key}`);
    }
    for (const key of ["sources", "proguard", "permissions", "libs", "static_libs", "frameworks", "entitlements", "info_plist", "hooks"]) {
      if (section[key] !== undefined && !isStringArray(section[key])) fail(`${at}.${key} 应当是字符串数组`);
    }
    for (const key of ["plugin", "manifest"]) {
      if (section[key] !== undefined && typeof section[key] !== "string") fail(`${at}.${key} 应当是字符串`);
    }
    if (section.sdk !== undefined && section.sdk !== "hms") fail(`${at}.sdk 只支持 hms`);
    for (const key of ["libs", "frameworks"]) {
      for (const value of section[key] || []) {
        if (!/^[A-Za-z0-9_][A-Za-z0-9_.+-]*$/.test(value)) fail(`${at}.${key} 里的库名无效：${value}`);
      }
    }
    for (const file of section.static_libs || []) {
      if (!/\.(?:a|lib)$/.test(file) || /[\r\n]/.test(file)) fail(`${at}.static_libs 只能写 .a 或 .lib 文件：${file}`);
      if (file.includes(TARGET) && !TARGETED.includes(platform)) {
        fail(`${at}.static_libs：只有 ${TARGETED.join("、")} 能用 ${TARGET}：${file}`);
      }
    }
    if (platform === "windows") {
      if (section.plugin !== undefined && (typeof section.plugin !== "string" || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(section.plugin))) {
        fail(`${at}.plugin 必须是 C 标识符`);
      }
      if (section.plugin === undefined && section.sources !== undefined) {
        fail(`${at}：有 sources 时必须写 plugin 入口（C 标识符）`);
      }
    } else if (section.plugin !== undefined && !/^[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*$/.test(section.plugin)) {
      fail(`${at}.plugin 类名无效`);
    }
    if ((section.permissions || []).some((p) => !/^[A-Za-z_][\w.]*$/.test(p))) fail(`${at}.permissions 里的权限名无效`);
    if (section.plugin !== undefined && !(section.sources || []).length) fail(`${at}：有 plugin 时要用 sources 指出宿主源码目录`);
    for (const hook of section.hooks || []) {
      if (!IOS_HOOKS.includes(hook)) fail(`${at}.hooks：不支持 ${hook}，可选 ${IOS_HOOKS.join("、")}`);
    }
    if (section.maven !== undefined) {
      if (!Array.isArray(section.maven)) fail(`${at}.maven 应当是数组`);
      for (const item of section.maven) {
        const ok = item && typeof item === "object" && typeof item.coordinate === "string" &&
          item.coordinate.split(":").length === 3 && Object.keys(item).every((k) => k === "coordinate" || k === "jars");
        if (!ok) fail(`${at}.maven：每项写 { "coordinate": "组:名:版本", "jars": [...] }`);
        if (item.jars !== undefined && !Array.isArray(item.jars)) fail(`${at}.maven 的 jars 应当是数组`);
        for (const jar of item.jars || []) {
          if (!jar || typeof jar.url !== "string" || !/^[0-9a-f]{64}$/.test(jar.sha256 || "") ||
            Object.keys(jar).some((k) => k !== "url" && k !== "sha256")) {
            fail(`${at}.maven：${item.coordinate} 的 jars 每项写 { "url": ..., "sha256": 64 位十六进制 }`);
          }
        }
      }
    }
    manifest.platforms[platform] = section;
  }
  return manifest;
}

// ── 依赖图 ──

// 入口包沿源码导入能到达的包（下标）。entry 为 "*" 时从应用模块的全部包出发，测试导入也算。
function closure(tree, appModule, entry) {
  if (tree.version !== 3) fail(`不认识 moon tree 的输出版本 ${tree.version}，请升级 Moonbow`);
  const kinds = entry === "*" ? null : new Set(["source"]);
  const starts = [];
  tree.nodes.forEach((node, index) => {
    if (node.module !== appModule) return;
    if (entry === "*" ? tree.root.includes(index) : node.rel === entry) starts.push(index);
  });
  if (starts.length === 0) fail(`moon tree 里找不到入口包 ${appModule}/${entry}`);
  const next = new Map();
  for (const edge of tree.edges) {
    if (kinds && !edge.kinds.some((kind) => kinds.has(kind))) continue;
    if (!next.has(edge.from)) next.set(edge.from, []);
    next.get(edge.from).push(edge.to);
  }
  const seen = new Set(starts);
  const stack = [...starts];
  while (stack.length) {
    for (const to of next.get(stack.pop()) || []) {
      if (!seen.has(to)) {
        seen.add(to);
        stack.push(to);
      }
    }
  }
  return [...seen].sort((a, b) => a - b);
}

// 注册表模块在 .mooncakes/<模块> 下（应用目录或外层的工作区目录），本地模块带 source.path。
function moduleDir(node, app) {
  if (node.source && node.source.path) return node.source.path;
  for (let dir = app; ; dir = path.dirname(dir)) {
    const candidate = path.join(dir, ".mooncakes", node.module);
    if (fs.existsSync(candidate)) return candidate;
    if (path.dirname(dir) === dir) break;
  }
  fail(`找不到依赖 ${node.module} 的源码目录，请先运行 moon install`);
}

function readTree(app) {
  let output;
  try {
    output = execFileSync("moon", ["tree", "--package", "--target", "native", "--json"], {
      cwd: app,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "inherit"],
      maxBuffer: 64 << 20,
    });
  } catch (error) {
    fail(`moon tree 失败（${error.status ?? error.message}）`);
  }
  return JSON.parse(output);
}

function moduleName(dir) {
  const text = fs.readFileSync(path.join(dir, "moon.mod"), "utf8");
  return /^name\s*=\s*"([^"]+)"/m.exec(text)?.[1] ?? fail(`${dir}/moon.mod 里没有 name`);
}

function moduleVersion(dir) {
  const text = fs.readFileSync(path.join(dir, "moon.mod"), "utf8");
  return /^version\s*=\s*"([^"]+)"/m.exec(text)?.[1] ?? "0.0.0";
}

// ── 收集 ──

function listFiles(dir) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...listFiles(file));
    else if (entry.isFile()) out.push(file);
  }
  return out;
}

// 宿主源码的摘要：相对路径和内容，按路径排序，换机器、换目录都不变。
function digestFiles(base, files) {
  const hash = crypto.createHash("sha256");
  for (const file of [...files].sort()) {
    hash.update(path.relative(base, file).split(path.sep).join("/"));
    hash.update("\0");
    hash.update(fs.readFileSync(file));
    hash.update("\0");
  }
  return "sha256:" + hash.digest("hex");
}

// 读出一个插件包：清单、各平台的宿主源码文件和摘要。主类只检查 `check` 平台（null 时
// 检查全部），某个平台的宿主代码有问题时不挡住其他平台的构建。`root` 是包所在模块的目录。
function loadPlugin(id, dir, module, version, check, root = dir, own = false) {
  const file = path.join(dir, MANIFEST);
  let data;
  try {
    data = JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    fail(`${id} 的 ${MANIFEST} 不是有效的 JSON：${error.message}`);
  }
  const manifest = parseManifest(data, `${id} 的 ${MANIFEST}`, own);
  const sources = {};
  const files = {};
  for (const [platform, section] of Object.entries(manifest.platforms)) {
    // 库可能还没编译出来，这里只看路径，链接前才检查文件
    for (const rel of section.static_libs || []) {
      if (!path.resolve(dir, rel).startsWith(root + path.sep)) fail(`${id}：${platform}.static_libs 里的 ${rel} 不在模块目录里`);
    }
    const list = [];
    for (const rel of section.sources || []) {
      const src = path.resolve(dir, rel);
      if (!src.startsWith(dir + path.sep) || !fs.existsSync(src) || !fs.statSync(src).isDirectory() ||
          !fs.realpathSync(src).startsWith(fs.realpathSync(dir) + path.sep)) {
        fail(`${id}：${platform}.sources 里的 ${rel} 不是包内的目录`);
      }
      for (const f of listFiles(src)) {
        const ext = path.extname(f);
        if (platform === "android" && ext === ".kt") {
          fail(`${id}：插件的 Android 宿主源码只支持 Java（${path.relative(dir, f)}）`);
        }
        if (platform === "windows" && ext !== ".c" && ext !== ".h") {
          fail(`${id}：插件的 Windows 宿主源码只支持 .c 和 .h（${path.relative(dir, f)}）`);
        }
        if ((SOURCE_EXTENSIONS[platform] || []).includes(ext)) list.push(f);
      }
    }
    const inputs = [...list];
    for (const key of ["proguard", "manifest"]) {
      for (const rel of [].concat(section[key] || [])) {
        const input = path.resolve(dir, rel);
        if (!fs.existsSync(input) || !fs.statSync(input).isFile() || !input.startsWith(dir + path.sep) ||
            !fs.realpathSync(input).startsWith(fs.realpathSync(dir) + path.sep)) {
          fail(`${id}：${platform}.${key} 必须指向包内文件：${rel}`);
        }
        inputs.push(input);
      }
    }
    if (list.length) files[platform] = list;
    if (inputs.length) sources[platform] = digestFiles(dir, inputs);
    if (section.manifest) {
      const { fragment } = require("./plugins-android.cjs");
      const { top } = fragment({ id, manifest: path.resolve(dir, section.manifest) });
      const names = top.filter((tag) => /^<uses-permission(?:-sdk-23)?\s/.test(tag))
        .map((tag) => /\bandroid:name\s*=\s*["']([^"']+)["']/.exec(tag)?.[1]).filter(Boolean);
      if (names.length) section.manifest_permissions = [...new Set(names)];
    }
    if (section.plugin && (check === null || check === platform)) checkPluginClass(id, platform, section.plugin, list);
  }
  const bytes = fs.readFileSync(file);
  return {
    id, dir, module, version, manifest, files, sources,
    manifestDigest: "sha256:" + crypto.createHash("sha256").update(bytes).digest("hex"),
  };
}

// 去掉 C 注释、字符串和字符字面量，避免把注释里的入口当成定义。
function stripC(text) {
  let out = "";
  for (let i = 0; i < text.length; ++i) {
    const ch = text[i];
    const next = text[i + 1];
    if (ch === "/" && next === "/") {
      while (i < text.length && text[i] !== "\n") i += 1;
      out += "\n";
    } else if (ch === "/" && next === "*") {
      i += 2;
      while (i < text.length && !(text[i] === "*" && text[i + 1] === "/")) i += 1;
      i += 1;
      out += " ";
    } else if (ch === "\"" || ch === "'") {
      const quote = ch;
      i += 1;
      while (i < text.length && text[i] !== quote) {
        if (text[i] === "\\") i += 1;
        i += 1;
      }
      out += " ";
    } else {
      out += ch;
    }
  }
  return out;
}

// 主类必须存在：Android 按包名找 .java，ArkTS 要求 <类名>.ets，Swift 找类声明，
// Windows 在 .c 里找入口函数定义（不是声明）。
function checkPluginClass(id, platform, name, files) {
  let found;
  if (platform === "android") {
    const suffix = path.sep + name.split(".").join(path.sep) + ".java";
    found = name.includes(".") && files.some((f) => f.endsWith(suffix));
  } else if (platform === "ohos") {
    found = files.some((f) => path.basename(f) === `${name}.ets`);
  } else if (platform === "ios") {
    const declaration = new RegExp(`\\bclass\\s+${name}\\b`);
    found = files.some((f) => f.endsWith(".swift") && declaration.test(fs.readFileSync(f, "utf8")));
  } else if (platform === "windows") {
    const declaration = new RegExp(`\\b${name}\\s*\\([^;{}]*\\)\\s*\\{`);
    found = files.some((f) => f.endsWith(".c") && declaration.test(stripC(fs.readFileSync(f, "utf8"))));
  }
  if (!found) fail(`${id}：找不到 ${platform}.plugin 指定的主类/入口 ${name}`);
}

// 闭包里带清单的包。appDir 是应用目录（moon tree 在这里运行）。
function discover(tree, appDir, appModule, entry, check = null) {
  const plugins = [];
  for (const index of closure(tree, appModule, entry)) {
    const node = tree.nodes[index];
    const root = moduleDir(node, appDir);
    const dir = path.join(root, node.rel || "");
    if (!fs.existsSync(path.join(dir, MANIFEST))) continue;
    const id = node.rel ? `${node.module}/${node.rel}` : node.module;
    plugins.push(loadPlugin(id, dir, node.module, moduleVersion(root), check, root, node.module === appModule));
  }
  return plugins.sort((a, b) => (a.id < b.id ? -1 : 1));
}

// 跨插件的冲突：同一 Maven 构件的不同版本、同名的 Android 主类，以及第三方插件要求的框架版本范围。
function checkConflicts(plugins, frameworkVersion) {
  const problems = [];
  for (const plugin of plugins) {
    const range = plugin.manifest.moonbow;
    if (!bundled(plugin) && range !== undefined && !satisfies(frameworkVersion, range)) {
      problems.push(`${plugin.id} 要求 Moonbow ${plugin.manifest.moonbow}，当前是 ${frameworkVersion}`);
    }
  }
  const artifacts = new Map();
  const classes = new Map();
  for (const plugin of plugins) {
    const android = plugin.manifest.platforms.android;
    if (!android) continue;
    for (const { coordinate } of android.maven || []) {
      const [group, artifact, version] = coordinate.split(":");
      const key = `${group}:${artifact}`;
      const other = artifacts.get(key);
      if (other && other.version !== version) {
        problems.push(`${key} 有两个版本：${other.version}（${other.id}）和 ${version}（${plugin.id}）`);
      } else artifacts.set(key, { version, id: plugin.id });
    }
    if (android.plugin) {
      const other = classes.get(android.plugin);
      if (other) problems.push(`${other} 和 ${plugin.id} 的 Android 主类同名：${android.plugin}`);
      else classes.set(android.plugin, plugin.id);
    }
  }
  if (problems.length) fail("插件检查没有通过：\n  " + problems.join("\n  "));
}

// ── 锁文件 ──

// 锁文件里一个插件的记录：版本、清单和宿主源码的摘要，以及清单里各平台要求的东西。
function lockRecord(plugin) {
  const requires = {};
  for (const [platform, section] of Object.entries(plugin.manifest.platforms)) {
    const { sources, ...rest } = section;
    requires[platform] = rest;
  }
  return {
    module_version: plugin.version,
    manifest: plugin.manifestDigest,
    sources: plugin.sources,
    requires,
  };
}

function readLock(file) {
  if (!fs.existsSync(file)) return { version: 1, plugins: {} };
  const lock = JSON.parse(fs.readFileSync(file, "utf8"));
  if (lock.version !== 1 || typeof lock.plugins !== "object") fail(`${file} 的格式不对，删掉后重新生成`);
  return lock;
}

const LABELS = {
  android: "Android", ios: "iOS", ohos: "鸿蒙", macos: "macOS", linux: "Linux", windows: "Windows",
};

// 两条记录在实质内容上的差异（插件增删、清单要求的东西、宿主源码），写成给人看的句子。
// 即使权限不变，版本或清单摘要变化也要显式确认。
function describeChange(id, before, after) {
  if (!before) return `新增插件 ${id} ${after.module_version}${summarize(after.requires)}`;
  if (!after) return `移除插件 ${id}`;
  const parts = [];
  for (const platform of PLATFORMS) {
    const was = before.requires?.[platform] || {};
    const now = after.requires?.[platform] || {};
    for (const key of new Set([...Object.keys(was), ...Object.keys(now)])) {
      const a = JSON.stringify(was[key] ?? null);
      const b = JSON.stringify(now[key] ?? null);
      if (a === b) continue;
      const left = [].concat(was[key] || []);
      const right = [].concat(now[key] || []);
      const added = right.filter((x) => !left.some((y) => JSON.stringify(y) === JSON.stringify(x)));
      const removed = left.filter((x) => !right.some((y) => JSON.stringify(y) === JSON.stringify(x)));
      const show = (items) => items.map((x) => (typeof x === "string" ? x : x.coordinate || JSON.stringify(x))).join(" ");
      if (added.length) parts.push(`${LABELS[platform]} 新增 ${key} ${show(added)}`);
      if (removed.length) parts.push(`${LABELS[platform]} 去掉 ${key} ${show(removed)}`);
      if (!added.length && !removed.length) parts.push(`${LABELS[platform]} 的 ${key} 有变化`);
    }
    if ((before.sources || {})[platform] !== (after.sources || {})[platform]) {
      parts.push(`${LABELS[platform]} 宿主源码有变化`);
    }
  }
  if (!parts.length && before.module_version !== after.module_version) parts.push("插件版本有变化");
  if (!parts.length && before.manifest !== after.manifest) parts.push("清单有变化");
  if (!parts.length) return null;
  const versions = before.module_version === after.module_version ? after.module_version : `${before.module_version} → ${after.module_version}`;
  return `${id} ${versions}：${parts.join("；")}`;
}

function summarize(requires) {
  const parts = [];
  for (const [platform, section] of Object.entries(requires || {})) {
    const items = [];
    for (const key of ["permissions", "manifest_permissions", "entitlements", "info_plist", "frameworks", "libs", "static_libs"]) {
      if ((section[key] || []).length) items.push(`${key} ${section[key].join(" ")}`);
    }
    for (const item of section.maven || []) items.push(`maven ${item.coordinate}`);
    if (section.plugin) items.push("宿主代码");
    if (items.length) parts.push(`${LABELS[platform]}：${items.join("，")}`);
  }
  return parts.length ? `（${parts.join("；")}）` : "";
}

// 保留其他入口仍使用的插件。全部入口都已移除的插件也要确认锁文件变化。
function syncLock(file, plugins, known, locked) {
  const lock = readLock(file);
  const next = {};
  const changes = [];
  for (const [id, record] of Object.entries(lock.plugins)) {
    if (known.has(id)) next[id] = record;
    else changes.push(describeChange(id, record, null));
  }
  const blocking = [];
  for (const plugin of plugins) {
    const record = lockRecord(plugin);
    const change = describeChange(plugin.id, lock.plugins[plugin.id], record);
    if (change) blocking.push(change);
    next[plugin.id] = record;
  }
  changes.push(...blocking);
  if (locked) {
    if (changes.length) {
      fail(
        `插件和 ${path.basename(file)} 不一致：\n  ${changes.join("\n  ")}\n` +
          "确认这些变化后运行 mb plugins 更新锁文件，再重新构建。",
      );
    }
    return [];
  }
  const sorted = { version: 1, plugins: Object.fromEntries(Object.entries(next).sort(([a], [b]) => (a < b ? -1 : 1))) };
  const text = JSON.stringify(sorted, null, 2) + "\n";
  // 没有插件也没有锁文件时不创建空锁文件。
  const exists = fs.existsSync(file);
  if ((exists || plugins.length) && (!exists || fs.readFileSync(file, "utf8") !== text)) fs.writeFileSync(file, text);
  return changes;
}

// ── 结果文件 ──

function linkFlags(platform, plugins) {
  const flags = [];
  for (const plugin of plugins) {
    const section = plugin.manifest.platforms[platform] || {};
    for (const name of section.frameworks || []) flags.push("-framework", name);
    for (const name of section.libs || []) flags.push(`-l${name}`);
  }
  return flags;
}

// 自带的静态库，绝对路径。`target` 替换路径里的占位符。
function staticLibs(plugins, target) {
  const libs = [];
  for (const plugin of plugins) {
    for (const rel of plugin.static_libs || []) {
      const file = path.resolve(plugin.dir, rel.replaceAll(TARGET, target));
      if (!fs.existsSync(file) || !fs.statSync(file).isFile()) {
        fail(`${plugin.id} 的 static_libs：找不到 ${file}，请先编译这个库`);
      }
      if (!libs.includes(file)) libs.push(file);
    }
  }
  return libs;
}

// moon 只看链接参数，静态库的内容变了不会重新链接。库的列表、大小或修改时间和上次不同时删掉
// `build` 里链接好的可执行文件，moon 发现缺了就只重做链接。
function relinkIfChanged(build, libs) {
  const stamp = path.join(build, "moonbow-static-libs.json");
  const text = JSON.stringify(libs.map((file) => {
    const { size, mtimeMs } = fs.statSync(file);
    return [file, size, mtimeMs];
  }));
  const before = fs.existsSync(stamp) ? fs.readFileSync(stamp, "utf8") : "[]";
  if (before === text) return;
  removeExecutables(build);
  fs.mkdirSync(build, { recursive: true });
  fs.writeFileSync(stamp, text);
}

function removeExecutables(build) {
  if (!fs.existsSync(build)) return;
  for (const file of listFiles(build)) if (file.endsWith(".exe")) fs.unlinkSync(file);
}

// 和 moon 自带的运行库相同
const MACOS_TARGET = "11.0";

// Mach-O 文件里写的最低系统版本，例如 [11, 0]。没有写时返回 undefined。
function machOTarget(file) {
  const fd = fs.openSync(file, "r");
  try {
    const head = Buffer.alloc(32);
    if (fs.readSync(fd, head, 0, 32, 0) < 32 || head.readUInt32LE(0) !== 0xfeedfacf) return undefined;
    const commands = Buffer.alloc(head.readUInt32LE(20));
    fs.readSync(fd, commands, 0, commands.length, 32);
    for (let i = head.readUInt32LE(16), at = 0; i > 0; i--, at += commands.readUInt32LE(at + 4)) {
      // LC_BUILD_VERSION
      if (commands.readUInt32LE(at) === 0x32) return [commands.readUInt16LE(at + 14), commands[at + 13]];
    }
    return undefined;
  } finally {
    fs.closeSync(fd);
  }
}

// 不指定最低系统版本时 clang 用本机的版本，构建出的应用在旧一点的 macOS 上打不开。moon 不会因为环境变量变了
// 重新编译，所以先删掉要求更高版本的产物，例如直接运行 moon build 留下的。
function macosTarget(build) {
  const target = process.env.MACOSX_DEPLOYMENT_TARGET || MACOS_TARGET;
  const [major, minor = 0] = target.split(".").map(Number);
  if (fs.existsSync(build)) {
    for (const file of listFiles(build)) {
      if (!/\.(?:o|exe)$/.test(file)) continue;
      const found = machOTarget(file);
      if (found && (found[0] > major || (found[0] === major && found[1] > minor))) fs.unlinkSync(file);
    }
  }
  return { MACOSX_DEPLOYMENT_TARGET: target };
}

// 平台脚本读的内容：路径都解析成绝对路径。
function resultFor(platform, plugins) {
  return plugins
    .filter((plugin) => plugin.manifest.platforms[platform])
    .map((plugin) => {
      const section = plugin.manifest.platforms[platform];
      const resolve = (rel) => path.resolve(plugin.dir, rel);
      return {
        id: plugin.id,
        module: plugin.module,
        version: plugin.version,
        dir: plugin.dir,
        ...section,
        sources: (section.sources || []).map(resolve),
        files: plugin.files[platform] || [],
        ...(section.proguard ? { proguard: section.proguard.map(resolve) } : {}),
        ...(section.manifest ? { manifest: resolve(section.manifest) } : {}),
      };
    });
}

function frameworkRoot() {
  return process.env.MOONBOW_ROOT || path.resolve(__dirname, "../..");
}

function lockFile(app) {
  return process.env.MOONBOW_PLUGINS_LOCK || path.join(app, LOCK);
}

function knownPlugins(tree, app, appModule) {
  const ids = new Set();
  for (const index of closure(tree, appModule, "*")) {
    const node = tree.nodes[index];
    if (fs.existsSync(path.join(moduleDir(node, app), node.rel || "", MANIFEST))) {
      ids.add(node.rel ? `${node.module}/${node.rel}` : node.module);
    }
  }
  return ids;
}

function prepare(platform, entry, app, options = {}) {
  if (!PLATFORMS.includes(platform)) fail(`不支持的平台 ${platform}`);
  const tree = options.tree || readTree(app);
  const appModule = moduleName(app);
  const plugins = discover(tree, app, appModule, entry, platform);
  checkConflicts(plugins, moduleVersion(options.framework || frameworkRoot()));
  const known = knownPlugins(tree, app, appModule);
  const locked = options.locked ?? (process.env.MOONBOW_BUILD_MODE === "release" || process.env.MOONBOW_PLUGINS_LOCKED === "1");
  const changes = syncLock(options.lock || lockFile(app), plugins, known, locked);
  // 应用工作区（moon.work）里除应用和框架以外的本地模块，例如本地开发的插件。移动端在
  // _build 里另建工作区（应用 + 框架副本），要把它们一起加进去。
  const workspace = [];
  for (const node of tree.nodes) {
    const dir = node.source && node.source.path;
    if (dir && node.module !== appModule && node.module !== FRAMEWORK_MODULE && !workspace.includes(dir)) workspace.push(dir);
  }
  const result = {
    version: 1,
    platform,
    entry,
    app,
    plugins: resultFor(platform, plugins),
    ldflags: linkFlags(platform, plugins),
    hms: platform === "ohos" && plugins.some((p) => p.manifest.platforms.ohos?.sdk === "hms"),
    workspace,
  };
  const dir = path.join(app, "_build", "moonbow");
  fs.mkdirSync(dir, { recursive: true });
  const out = path.join(dir, `plugins-${platform}.json`);
  const text = JSON.stringify(result, null, 2) + "\n";
  if (!fs.existsSync(out) || fs.readFileSync(out, "utf8") !== text) fs.writeFileSync(out, text);
  return { out, result, changes, plugins };
}

// 依赖解压后脚本可能没有可执行位。把包装放进应用的构建目录，链接选项变化时切换路径，
// 让 moon 重新链接。清单中的库名已在 parseManifest 校验。
function desktopEnv(result, options = {}) {
  const libs = staticLibs(result.plugins, "");
  const cc = process.env.MOONBOW_DESKTOP_CC || process.env.MOON_CC || "cc";
  // mb build --analyze-size：重新链接一次，让链接器写出 map，见 analyze-size.cjs
  const size = process.env.MOONBOW_CODE_SIZE_DIRECTORY;
  if (size) removeExecutables(path.join(result.app, "_build/native/release"));
  if (result.platform === "windows") {
    const windowsPlugins = require("./plugins-windows.cjs");
    const built = windowsPlugins.desktopEnv(result, { staticLibs: libs, frameworkRoot: frameworkRoot(), ...options });
    const tracked = [...libs, ...built.objects];
    relinkIfChanged(path.join(result.app, "_build/native"), tracked);
    // link.exe 把环境变量 _LINK_ 的内容接在命令行后面：插件目标文件 + 静态库。
    const extra = size ? [...built.objects, ...libs, `/MAP:${path.join(size, "main.map")}`] : [...built.objects, ...libs];
    const env = { INCLUDE: built.env.INCLUDE };
    if (extra.length) env._LINK_ = [process.env._LINK_, ...extra.map((arg) => `"${arg}"`)].filter(Boolean).join(" ");
    return env;
  }
  relinkIfChanged(path.join(result.app, "_build/native"), libs);
  const shared = {
    ...(result.platform === "macos" ? macosTarget(path.join(result.app, "_build/native")) : {}),
    ...(size ? mapLinker(cc, size) : {}),
  };
  if (!result.plugins.length) return shared;
  const root = frameworkRoot();
  const flags = result.ldflags.join(" ");
  const key = crypto.createHash("sha256").update(JSON.stringify([cc, root, flags])).digest("hex").slice(0, 16);
  const file = path.join(result.app, "_build/moonbow", `cc-${key}`);
  const script = fs.readFileSync(path.join(root, "scripts/desktop-moon-cc.sh"));
  if (!fs.existsSync(file) || !fs.readFileSync(file).equals(script)) fs.writeFileSync(file, script, { mode: 0o755 });
  // 新版 moon 默认在 MOON_CC 同目录查找 ar。这里的包装器位于应用的构建目录。
  const ar = process.env.MOON_AR || "ar";
  const archive = path.isAbsolute(ar) ? ar : execFileSync("sh", ["-c", 'command -v "$1"', "sh", ar], { encoding: "utf8" }).trim();
  return {
    MOON_CC: file, MOON_AR: archive, MOONBOW_DESKTOP_CC: cc, MOONBOW_ROOT: root, MOONBOW_PLUGIN_LDFLAGS: flags,
    MOONBOW_PLUGIN_STATIC_LIBS: libs.join("\n"), ...shared,
  };
}

// 让编译器用的 ld 顺便写出 map。cc 先在 COMPILER_PATH 里找 ld，所以放一个转交给真 ld 的脚本。不用
// MOON_CC：设了它 moon 会换掉内存分配器，编译参数也变，分析的就不是平时构建的程序了。
function mapLinker(cc, dir) {
  const found = execFileSync(cc, ["-print-prog-name=ld"], { encoding: "utf8" }).trim();
  const ld = path.isAbsolute(found) ? found : execFileSync("sh", ["-c", 'command -v "$1"', "sh", found], { encoding: "utf8" }).trim();
  // 固定用英文，map 里的标题会按系统语言翻译
  fs.writeFileSync(path.join(dir, "ld"), '#!/bin/sh\nLC_ALL=C exec "$MOONBOW_LD" "$@" -map "$MOONBOW_LINK_MAP"\n'.replace(
    "-map", process.platform === "darwin" ? "-map" : "-Map"), { mode: 0o755 });
  return {
    COMPILER_PATH: [dir, process.env.COMPILER_PATH].filter(Boolean).join(":"),
    MOONBOW_LD: ld, MOONBOW_LINK_MAP: path.join(dir, "main.map"),
  };
}

// 复用平台脚本的生成步骤，不要求本机安装移动 SDK 或编译应用。
function generateHosts(app, tree) {
  // Windows 注册代码与主机系统无关：读 main 入口闭包生成 GeneratedWindowsPlugins.c/.h。
  if (fs.existsSync(path.join(app, "main/moon.pkg"))) {
    try {
      const windowsPlugins = require("./plugins-windows.cjs");
      const { result } = prepare("windows", "main", app, { tree, locked: true });
      windowsPlugins.writeFiles(result, path.join(app, "_build/moonbow/windows"));
    } catch (error) {
      fail(`Windows 注册代码生成失败（${error.message}）`);
    }
  }
  if (process.platform === "win32") return;
  for (const platform of ["android", "ios", "ohos"]) {
    const entry = `cmd/${platform}`;
    if (!fs.existsSync(path.join(app, entry, "moon.pkg")) || !fs.existsSync(path.join(app, platform))) continue;
    const { out } = prepare(platform, entry, app, { tree, locked: true });
    try {
      execFileSync("sh", [path.join(frameworkRoot(), `scripts/app/${platform}.sh`), "plugins", entry], {
        cwd: app, stdio: "inherit", env: { ...process.env, MOONBOW_APP_ROOT: app, MOONBOW_PLUGINS: out },
      });
    } catch (error) {
      fail(`${LABELS[platform]} 注册代码生成失败（${error.status ?? error.message}）`);
    }
  }
}

const runtimePermissions = /^android\.permission\.(?:ACCESS_(?:BACKGROUND|COARSE|FINE)_LOCATION|ACTIVITY_RECOGNITION|ANSWER_PHONE_CALLS|BLUETOOTH_(?:ADVERTISE|CONNECT|SCAN)|BODY_SENSORS(?:_BACKGROUND)?|CALL_PHONE|CAMERA|GET_ACCOUNTS|NEARBY_WIFI_DEVICES|POST_NOTIFICATIONS|PROCESS_OUTGOING_CALLS|READ_(?:CALENDAR|CALL_LOG|CONTACTS|EXTERNAL_STORAGE|MEDIA_\w+|PHONE_NUMBERS|PHONE_STATE|SMS|VOICEMAIL)|RECEIVE_(?:MMS|SMS|WAP_PUSH)|RECORD_AUDIO|SEND_SMS|USE_SIP|WRITE_(?:CALENDAR|CALL_LOG|CONTACTS|EXTERNAL_STORAGE))$/;

function report(app, check, tree = readTree(app)) {
  const appModule = moduleName(app);
  const plugins = discover(tree, app, appModule, "*");
  checkConflicts(plugins, moduleVersion(frameworkRoot()));
  const known = new Set(plugins.map((p) => p.id));
  const changes = syncLock(lockFile(app), plugins, known, check);
  const lines = [];
  if (!plugins.length) lines.push("没有用到插件。");
  for (const plugin of plugins) {
    const range = plugin.manifest.moonbow;
    const from = bundled(plugin) ? "框架自带" : range === undefined ? "应用自己的包" : `要求 Moonbow ${range}`;
    lines.push(`${plugin.id} ${plugin.version}（${from}）`);
    for (const [platform, section] of Object.entries(plugin.manifest.platforms)) {
      const items = [];
      if (section.plugin) items.push(`宿主代码 ${section.plugin}`);
      if (platform === "windows" && (section.sources || []).length) items.push(`源码目录 ${section.sources.join("、")}`);
      if (section.sdk) items.push(`SDK ${section.sdk}`);
      for (const key of ["permissions", "manifest_permissions", "entitlements", "info_plist", "hooks", "frameworks", "libs", "static_libs"]) {
        if ((section[key] || []).length) items.push(`${key} ${section[key].join(" ")}`);
      }
      for (const item of section.maven || []) items.push(`maven ${item.coordinate}`);
      lines.push(`  ${LABELS[platform]}：${items.length ? items.join("，") : "只参与原生构建"}`);
      if (platform === "android") {
        const dangerous = [...(section.permissions || []), ...(section.manifest_permissions || [])].filter((p) => runtimePermissions.test(p));
        if (dangerous.length) lines.push(`    运行时权限：${dangerous.join("、")}`);
      }
    }
  }
  const modules = new Map(tree.nodes.filter((n) => n.module !== appModule).map((n) => [n.module, n]));
  for (const [name, node] of modules) {
    const mod = path.join(moduleDir(node, app), "moon.mod");
    if (fs.existsSync(mod) && /"--moonbit-unstable-prebuild"\s*:/.test(fs.readFileSync(mod, "utf8"))) {
      lines.push(`构建前脚本（prebuild）：${name}`);
    }
  }
  return { lines, changes, tree };
}

// 只校验闭包里的插件清单与冲突，不读写锁文件、不生成任何代码。mb config check 使用。
function validate(app, tree) {
  const appModule = moduleName(app);
  const plugins = discover(tree, app, appModule, "*");
  checkConflicts(plugins, moduleVersion(frameworkRoot()));
  return plugins;
}

function main(argv) {
  const [command, ...args] = argv;
  if (command === "prepare" || command === "desktop") {
    const [platform, entry, app = "."] = args;
    if (!platform || !entry) fail("用法：plugins.cjs prepare <平台> <入口包|*> [应用目录]");
    const { out, result, changes } = prepare(platform, entry, path.resolve(app));
    for (const change of changes) console.error(`[插件] ${change}`);
    if (changes.length) console.error(`[插件] 已更新 ${LOCK}，请连同代码一起提交`);
    console.log(command === "desktop" ? JSON.stringify(desktopEnv(result)) : out);
  } else if (command === "hms") {
    console.log(JSON.parse(fs.readFileSync(args[0], "utf8")).hms ? "1" : "0");
  } else if (command === "ldflags") {
    const result = JSON.parse(fs.readFileSync(args[0], "utf8"));
    console.log(result.ldflags.join(" "));
  } else if (command === "static") {
    const [file, target, build] = args;
    const libs = staticLibs(JSON.parse(fs.readFileSync(file, "utf8")).plugins, target);
    relinkIfChanged(build, libs);
    if (libs.length) console.log(libs.join("\n"));
  } else if (command === "members") {
    const result = JSON.parse(fs.readFileSync(args[0], "utf8"));
    console.log(result.workspace.map((dir) => JSON.stringify(dir)).join(", "));
  } else if (command === "validate") {
    const app = path.resolve(args[0] || ".");
    validate(app);
  } else if (command === "report") {
    const check = args[0] === "--check";
    const app = path.resolve(check ? args[1] || "." : args[0] || ".");
    const { lines, changes, tree } = report(app, check);
    console.log(lines.join("\n"));
    if (changes.length) console.log(`\n已更新 ${LOCK}：\n  ${changes.join("\n  ")}`);
    if (!check) generateHosts(app, tree);
  } else {
    fail("用法：plugins.cjs prepare|desktop|ldflags|static|members|hms|report ...");
  }
}

module.exports = {
  PluginError, satisfies, parseManifest, closure, discover, checkConflicts, lockRecord,
  describeChange, syncLock, linkFlags, staticLibs, relinkIfChanged, macosTarget, resultFor, prepare, readLock,
  desktopEnv, generateHosts, report, validate,
};

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    const expected = error instanceof PluginError || error?.constructor?.name === "WindowsPluginError";
    if (!expected) throw error;
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
