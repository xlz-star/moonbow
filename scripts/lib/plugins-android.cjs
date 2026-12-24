// Android 的插件接入，读 plugins.cjs 写出的 _build/moonbow/plugins-android.json。
//
//   node plugins-android.cjs gradle <结果文件> <模块目录> <框架目录> [应用目录]
//     生成 Gradle 库模块 :moonbow：框架宿主、插件的 Java 源码、注册类、插件声明的权限和
//     组件、混淆规则和 Maven 依赖。应用模块依赖它，Manifest 合并和传递依赖交给 AGP。给了应用目录时，
//     moonbow.json 声明的链接（见 links.cjs）也写在这个模块的 Manifest 里。
//   node plugins-android.cjs standalone <结果文件> <输出目录> <基础 Manifest> <jar 缓存目录> <包名> [应用目录]
//     独立 APK（javac + d8 + aapt2）：下载并校验 jar，生成注册类，把权限和组件合并进
//     Manifest 副本。输出目录里写 jars.txt、plugin-sources.txt 和 AndroidManifest.xml。
//   node plugins-android.cjs check-project <android 工程目录>
//     检查应用的 Gradle 工程是否已经接入 :moonbow 模块，没有时打印要改的代码。
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const links = require("./links.cjs");

class AndroidError extends Error {}
const fail = (message) => {
  throw new AndroidError(message);
};

const PERMISSION = (name) => `<uses-permission android:name="${name}" />`;
const TOP_LEVEL = ["uses-permission", "uses-permission-sdk-23", "queries", "application"];
const COMPONENTS = ["activity", "service", "receiver", "provider"];

function writeIfChanged(file, text) {
  if (fs.existsSync(file) && fs.readFileSync(file, "utf8") === text) return;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
}

// ── 注册类 ──

const javaString = (text) => JSON.stringify(text);

// 每个插件单独 try/catch：一个插件出错不影响其他插件。主类直接 new，缺失时编译失败。
function registrant(plugins) {
  const lines = [
    "// 由 mb 生成，不要编辑。",
    "package dev.gpui;",
    "",
    "import android.util.Log;",
    "",
    "final class GeneratedPlugins {",
    "    private GeneratedPlugins() {}",
    "",
    "    static void register(GPUIPlugins registry) {",
  ];
  for (const plugin of plugins.filter((p) => p.plugin)) {
    lines.push(
      "        try {",
      `            registry.add(${javaString(plugin.id)}, new ${plugin.plugin}());`,
      "        } catch (Throwable error) {",
      `            Log.e("GPUIPlugins", ${javaString(`插件 ${plugin.id} 注册失败`)}, error);`,
      "        }",
    );
  }
  lines.push("    }", "}", "");
  return lines.join("\n");
}

// ── Manifest 片段 ──

const TOKEN = /<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!\[CDATA\[[\s\S]*?\]\]>|<(\/)?([A-Za-z_][\w:.-]*)((?:[^>"']|"[^"]*"|'[^']*')*?)(\/)?>/g;

// 一段 XML 里的顶层元素：名字、完整文本和内部文本。
function elements(xml, where) {
  const out = [];
  let depth = 0;
  let start = 0;
  let innerStart = 0;
  let name = null;
  const token = new RegExp(TOKEN.source, "g");
  let match;
  while ((match = token.exec(xml))) {
    const [text, close, tag, , self] = match;
    if (!tag) continue;
    if (!close) {
      if (depth === 0) {
        start = match.index;
        innerStart = match.index + text.length;
        name = tag;
      }
      if (self) {
        if (depth === 0) out.push({ name, text: xml.slice(start, token.lastIndex), inner: "" });
      } else depth++;
    } else {
      depth--;
      if (depth < 0) fail(`${where} 的 XML 标签不配对`);
      if (depth === 0) out.push({ name, text: xml.slice(start, token.lastIndex), inner: xml.slice(innerStart, match.index) });
    }
  }
  if (depth !== 0) fail(`${where} 的 XML 标签不配对`);
  return out;
}

// 插件的 Manifest 片段：<manifest> 下只允许权限、queries 和 <application> 里的四大组件。
function fragment(plugin) {
  const top = [];
  const components = [];
  if (!plugin.manifest) return { top, components };
  const where = `${plugin.id} 的 ${path.basename(plugin.manifest)}`;
  const roots = elements(fs.readFileSync(plugin.manifest, "utf8"), where);
  if (roots.length !== 1 || roots[0].name !== "manifest") fail(`${where} 的根元素应当是 <manifest>`);
  for (const element of elements(roots[0].inner, where)) {
    if (!TOP_LEVEL.includes(element.name)) {
      fail(`${where}：插件的 Manifest 只能声明 ${TOP_LEVEL.join("、")}，不能有 <${element.name}>`);
    }
    if (element.name !== "application") {
      top.push(element.text.trim());
      continue;
    }
    for (const child of elements(element.inner, where)) {
      if (!COMPONENTS.includes(child.name)) {
        fail(`${where}：<application> 里只能声明 ${COMPONENTS.join("、")}，不能有 <${child.name}>`);
      }
      components.push(child.text.trim());
    }
  }
  return { top, components };
}

// 所有插件要加进 Manifest 的内容，权限去重。
function manifestParts(plugins) {
  const permissions = [];
  const top = [];
  const components = [];
  for (const plugin of plugins) {
    for (const name of plugin.permissions || []) if (!permissions.includes(name)) permissions.push(name);
    const parts = fragment(plugin);
    top.push(...parts.top);
    components.push(...parts.components);
  }
  return { permissions, top, components };
}

// `activity` 是应用的启动界面，带着 moonbow.json 声明的链接，AGP 把它合并进应用的同名界面。
function libraryManifest(plugins, activity) {
  const { permissions, top, components } = manifestParts(plugins);
  const lines = [
    '<?xml version="1.0" encoding="utf-8"?>',
    "<!-- 由 mb 生成，不要编辑。插件声明的权限和组件，由 AGP 合并进应用。 -->",
    '<manifest xmlns:android="http://schemas.android.com/apk/res/android"',
    '    xmlns:tools="http://schemas.android.com/tools">',
    ...permissions.map((name) => "    " + PERMISSION(name)),
    ...top.map((text) => "    " + text),
  ];
  const body = [...components, ...(activity ? ["<!-- moonbow.json 的 links -->", ...activity] : [])];
  if (body.length) lines.push("    <application>", ...body.map((text) => "        " + text), "    </application>");
  lines.push("</manifest>", "");
  return lines.join("\n");
}

// 独立 APK：把插件的权限和组件插进基础 Manifest 的副本。基础 Manifest 已有的权限不重复。
// 应用的 Manifest 来自 Gradle 模板，没有 package 属性（Gradle 用 namespace），aapt2 却要求有，
// 缺少时补上 `pkg`。
function mergeManifest(base, plugins, pkg) {
  const { permissions, top, components } = manifestParts(plugins);
  const declared = (name) => new RegExp(`<uses-permission[^>]*android:name="${name.replace(/[.]/g, "\\.")}"`).test(base);
  const head = [...permissions.filter((name) => !declared(name)).map(PERMISSION), ...top];
  const open = /<manifest\b((?:[^>"']|"[^"]*"|'[^']*')*)>/.exec(base);
  if (!open) fail("基础 Manifest 里没有 <manifest>");
  let tag = open[0];
  if (pkg && !/\spackage\s*=/.test(open[1])) tag = tag.replace(/^<manifest\b/, `<manifest package="${pkg}"`);
  const at = open.index + open[0].length;
  let text = base.slice(0, open.index) + tag + (head.length ? "\n    " + head.join("\n    ") : "") + base.slice(at);
  if (components.length) {
    const at = text.lastIndexOf("</application>");
    if (at < 0) fail("基础 Manifest 里没有 <application>");
    text = text.slice(0, at) + "    " + components.join("\n        ") + "\n    " + text.slice(at);
  }
  return text;
}

// ── Gradle 模块 ──

const kotlinString = (text) => JSON.stringify(text).replace(/\$/g, "\\$");

function gradleModule(result, dir, root, app) {
  const plugins = result.plugins;
  const generated = path.join(dir, "src", "generated", "java");
  writeIfChanged(path.join(generated, "dev", "gpui", "GeneratedPlugins.java"), registrant(plugins));
  writeIfChanged(path.join(dir, "AndroidManifest.xml"), libraryManifest(plugins, app && links.androidComponent(app)));
  // 框架宿主的类由 libmoonbow.so 经 JNI 按名字调用，开启 R8 的应用要保留它们。
  writeIfChanged(path.join(dir, "moonbow-rules.pro"), "# 由 mb 生成，不要编辑。\n-keep class dev.gpui.** { *; }\n");
  const sources = [path.join(root, "android", "host"), ...plugins.flatMap((p) => p.sources), generated];
  const proguard = [path.join(dir, "moonbow-rules.pro"), ...plugins.flatMap((p) => p.proguard || [])];
  const maven = plugins.flatMap((p) => (p.maven || []).map((m) => m.coordinate));
  const script = [
    "// 由 mb 生成，不要编辑。框架的 Android 宿主和插件（Java 源码、权限和组件、混淆规则、",
    "// Maven 依赖），应用模块用 implementation(project(\":moonbow\")) 依赖它。",
    "plugins {",
    '    id("com.android.library")',
    "}",
    "",
    "android {",
    '    namespace = "dev.gpui"',
    "    compileSdk = 36",
    "    defaultConfig {",
    "        minSdk = 29",
    `        consumerProguardFiles(${proguard.map(kotlinString).join(", ")})`,
    "    }",
    "    compileOptions {",
    "        sourceCompatibility = JavaVersion.VERSION_17",
    "        targetCompatibility = JavaVersion.VERSION_17",
    "    }",
    '    sourceSets.named("main") {',
    '        manifest.srcFile("AndroidManifest.xml")',
    `        java.setSrcDirs(listOf(${sources.map(kotlinString).join(", ")}))`,
    "        // moonbow.json 声明的应用资源，由 scripts/lib/assets.cjs 放在这里",
    '        assets.setSrcDirs(listOf("assets"))',
    "    }",
    "}",
    "",
    "dependencies {",
    ...maven.map((coordinate) => `    api(${kotlinString(coordinate)})`),
    "}",
    "",
  ];
  writeIfChanged(path.join(dir, "build.gradle.kts"), script.join("\n"));
}

// 应用的 Gradle 工程要依赖 :moonbow 模块。旧模板直接把框架宿主加进源码目录、逐个添加
// moonbow.dependencies，两种写法同时存在会有重复的类。只检查，不改写应用的文件。
function checkProject(project) {
  const find = (...names) => names.map((n) => path.join(project, n)).find((f) => fs.existsSync(f));
  const settings = find("settings.gradle.kts", "settings.gradle");
  const app = find("app/build.gradle.kts", "app/build.gradle");
  const problems = [];
  const settingsText = settings ? fs.readFileSync(settings, "utf8") : "";
  const appText = app ? fs.readFileSync(app, "utf8") : "";
  if (!settingsText.includes("moonbow.module")) {
    problems.push(
      `${path.relative(project, settings || "settings.gradle.kts")} 里还没有 :moonbow 模块。在 include(":app") 之后加上：\n\n` +
        "val moonbowModule = java.util.Properties().apply {\n" +
        '    val file = file("moonbow.properties")\n' +
        "    if (file.isFile) file.inputStream().use { load(it) }\n" +
        '}.getProperty("moonbow.module") ?: error("缺少 android/moonbow.properties，请先用 mb build apk 构建一次")\n' +
        'include(":moonbow")\n' +
        'project(":moonbow").projectDir = file(moonbowModule)',
    );
  }
  if (!settingsText.includes("com.android.library")) {
    problems.push(
      `${path.relative(project, settings || "settings.gradle.kts")} 的 plugins { } 里还要声明 Android 库插件，版本和 com.android.application 相同：\n\n` +
        '    id("com.android.library") version "<AGP 版本>" apply false',
    );
  }
  const old = [];
  if (/android\/host/.test(appText)) old.push('删掉 sourceSets 里的 java.srcDir("$moonbowRoot/android/host")');
  if (/moonbow\.dependencies/.test(appText)) old.push('删掉 dependencies 里读取 moonbow.dependencies 的那一行');
  if (!/project\(\s*":moonbow"\s*\)/.test(appText)) old.push('在 dependencies 里加上 implementation(project(":moonbow"))');
  if (old.length) {
    problems.push(`${path.relative(project, app || "app/build.gradle.kts")} 还是旧写法：\n  - ${old.join("\n  - ")}`);
  }
  return problems;
}

// ── 独立 APK ──

function sha256(file) {
  return crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
}

// 下载 jar 并按 sha256 校验，缓存文件名就是摘要。
async function fetchJar(jar, cache) {
  const file = path.join(cache, `${jar.sha256}.jar`);
  if (fs.existsSync(file) && sha256(file) === jar.sha256) return file;
  fs.mkdirSync(cache, { recursive: true });
  let response;
  for (let attempt = 0; ; attempt++) {
    try {
      response = await fetch(jar.url);
      if (response.ok) break;
      if (attempt >= 2) fail(`下载失败（HTTP ${response.status}）：${jar.url}`);
    } catch (error) {
      if (error instanceof AndroidError || attempt >= 2) throw error instanceof AndroidError ? error : new AndroidError(`下载失败：${jar.url}（${error.message}）`);
    }
  }
  const bytes = Buffer.from(await response.arrayBuffer());
  const digest = crypto.createHash("sha256").update(bytes).digest("hex");
  if (digest !== jar.sha256) fail(`sha256 不符：${jar.url}`);
  fs.writeFileSync(file + ".tmp", bytes);
  fs.renameSync(file + ".tmp", file);
  return file;
}

async function standalone(result, out, baseManifest, cache, pkg, app) {
  const jars = [];
  for (const plugin of result.plugins) {
    for (const item of plugin.maven || []) {
      if (!(item.jars || []).length) {
        fail(`${plugin.id} 的 ${item.coordinate} 没有列出 jars，独立 APK 没有依赖解析。请用 mb build apk 通过 Gradle 工程打包`);
      }
      for (const jar of item.jars) {
        if (/\.aar$/i.test(jar.url)) fail(`${plugin.id} 依赖 AAR（${jar.url}），独立 APK 不支持，请用 Gradle 工程打包`);
        const file = await fetchJar(jar, cache);
        if (!jars.includes(file)) jars.push(file);
      }
    }
  }
  const generated = path.join(out, "generated", "dev", "gpui", "GeneratedPlugins.java");
  writeIfChanged(generated, registrant(result.plugins));
  const sources = [...result.plugins.flatMap((p) => p.files), generated];
  fs.writeFileSync(path.join(out, "jars.txt"), jars.map((f) => f + "\n").join(""));
  fs.writeFileSync(path.join(out, "plugin-sources.txt"), sources.map((f) => f + "\n").join(""));
  const base = fs.readFileSync(baseManifest, "utf8");
  const manifest = app ? links.androidManifest(app, base) : base;
  fs.writeFileSync(path.join(out, "AndroidManifest.xml"), mergeManifest(manifest, result.plugins, pkg));
}

async function main(argv) {
  const [command, ...args] = argv;
  const load = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
  if (command === "gradle") gradleModule(load(args[0]), path.resolve(args[1]), path.resolve(args[2]), args[3] && path.resolve(args[3]));
  else if (command === "standalone") await standalone(load(args[0]), path.resolve(args[1]), args[2], path.resolve(args[3]), args[4], args[5] && path.resolve(args[5]));
  else if (command === "check-project") {
    const problems = checkProject(path.resolve(args[0]));
    if (problems.length) {
      fail(`Android 工程需要改为依赖 :moonbow 模块（Moonbow 0.8 起，插件和框架宿主都在这个模块里）：\n\n${problems.join("\n\n")}\n\n对照 mb create 生成的新模板修改，见 Moonbow CHANGELOG 0.8.0。`);
    }
  } else fail("用法：plugins-android.cjs gradle|standalone|check-project ...");
}

module.exports = { registrant, elements, fragment, libraryManifest, mergeManifest, checkProject, AndroidError };

if (require.main === module) {
  main(process.argv.slice(2)).catch((error) => {
    if (!(error instanceof AndroidError || error instanceof links.LinkError)) throw error;
    console.error(`错误：${error.message}`);
    process.exit(1);
  });
}
