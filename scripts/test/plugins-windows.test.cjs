// node --test scripts/test/*.test.cjs：Windows 插件清单、锁文件、注册代码生成与 MSVC 构建。
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const plugins = require("../lib/plugins.cjs");
const windows = require("../lib/plugins-windows.cjs");

function fixture() {
  const app = fs.mkdtempSync(path.join(os.tmpdir(), "plugins-windows-"));
  fs.writeFileSync(path.join(app, "moon.mod"), 'name = "local/app"\nversion = "0.1.0"\n');
  const framework = path.join(app, ".mooncakes/xlz-star/moonbow");
  fs.mkdirSync(framework, { recursive: true });
  fs.writeFileSync(path.join(framework, "moon.mod"), 'name = "xlz-star/moonbow"\nversion = "0.15.0"\n');
  const put = (rel, text) => {
    const file = path.join(app, rel);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, text);
  };
  put("main/moon.pkg", "");
  put("plugins/echo/moon.pkg", "");
  put("plugins/echo/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.14.0 <1.0.0",
    windows: {
      plugin: "echo_register",
      sources: ["windows"],
      static_libs: ["native/echo.lib"],
    },
  }));
  put("plugins/echo/windows/echo.c", `
#include <moonbow/plugin.h>
// int32_t fake(const MoonbowPluginApi *api) { return 0; }
int32_t echo_register(const MoonbowPluginApi *api) {
  (void)api;
  return 0;
}
`);
  put("plugins/echo/windows/echo.h", "#pragma once\n");
  const tree = {
    version: 3,
    root: [0],
    nodes: [
      { module: "local/app", rel: "main", source: { kind: "local", path: app } },
      { module: "local/app", rel: "plugins/echo", source: { kind: "local", path: app } },
    ],
    edges: [{ from: 0, to: 1, kinds: ["source"] }],
  };
  return { app, framework, tree, put };
}

test("Windows 清单：plugin 必须是 C 标识符，sources 必须有入口，旧 windows:{} 仍有效", () => {
  const parse = (section, own = false) =>
    plugins.parseManifest({ ...(own ? {} : { moonbow: ">=0.15.0 <1.0.0" }), windows: section }, "x", own);
  assert.doesNotThrow(() => parse({}));
  assert.doesNotThrow(() => parse({ static_libs: ["native/x.lib"] }));
  assert.doesNotThrow(() => parse({ plugin: "plugin_entry", sources: ["windows"], static_libs: ["x.lib"] }));
  assert.doesNotThrow(() => parse({ plugin: "_entry2", sources: ["windows", "more"] }));
  assert.throws(() => parse({ plugin: "a.b", sources: ["windows"] }), /必须是 C 标识符/);
  assert.throws(() => parse({ plugin: "1entry", sources: ["windows"] }), /必须是 C 标识符/);
  assert.throws(() => parse({ plugin: "entry" }), /有 plugin 时要用 sources/);
  assert.throws(() => parse({ sources: ["windows"] }), /有 sources 时必须写 plugin/);
  assert.throws(() => parse({ libs: ["user32"] }), /未知字段 libs/);
  assert.throws(() => parse({ plugin: "entry", sources: "win" }), /sources 应当是字符串数组/);
});

test("Windows 清单文件校验：非 C 文件、越界路径、缺少入口定义都报错", () => {
  const { app, framework, tree, put } = fixture();
  const prepare = () => plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  const manifest = (windowsSection) => put("plugins/echo/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.14.0 <1.0.0", windows: windowsSection,
  }));
  // 合法清单和锁文件：sources.windows 摘要与 requires.windows 入口/静态库。
  const { result, changes } = prepare();
  assert.equal(result.plugins.length, 1);
  const entry = result.plugins[0];
  assert.equal(entry.plugin, "echo_register");
  assert.deepEqual(entry.files.map((f) => path.basename(f)).sort(), ["echo.c", "echo.h"]);
  assert.ok(entry.sources[0].endsWith(path.join("plugins", "echo", "windows")));
  assert.match(changes[0], /新增插件 local\/app\/plugins\/echo/);
  const lock = plugins.readLock(path.join(app, "moonbow.plugins.lock"));
  const record = lock.plugins["local/app/plugins/echo"];
  assert.match(record.sources.windows, /^sha256:[0-9a-f]{64}$/);
  assert.deepEqual(record.requires.windows, { plugin: "echo_register", static_libs: ["native/echo.lib"] });

  // 非 C 文件。
  put("plugins/echo/windows/Bridge.kt", "class Bridge");
  assert.throws(prepare, /只支持 \.c 和 \.h.*Bridge\.kt/);
  fs.rmSync(path.join(app, "plugins/echo/windows/Bridge.kt"));

  // 越界源码目录和越界静态库。
  manifest({ plugin: "echo_register", sources: ["../outside"] });
  fs.mkdirSync(path.join(app, "plugins/outside"), { recursive: true });
  fs.writeFileSync(path.join(app, "plugins/outside/a.c"), "int echo_register(void){return 0;}");
  assert.throws(prepare, /不是包内的目录/);
  manifest({ plugin: "echo_register", sources: ["windows"], static_libs: ["../../../escape.lib"] });
  assert.throws(prepare, /不在模块目录里/);

  // 只有声明、没有定义，或者只有注释里的定义。
  manifest({ plugin: "missing_entry", sources: ["windows"] });
  assert.throws(prepare, /找不到 windows\.plugin 指定的主类\/入口 missing_entry/);
  manifest({ plugin: "fake", sources: ["windows"] });
  assert.throws(prepare, /找不到 windows\.plugin 指定的主类\/入口 fake/);
  manifest({ plugin: "echo_register", sources: ["windows"] });
  assert.doesNotThrow(prepare);
});

test("Windows 锁文件：源码变化触发锁定失败，开发构建更新后通过", () => {
  const { app, framework, tree, put } = fixture();
  plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  const locked = () => plugins.prepare("windows", "main", app, { tree, framework, locked: true });
  assert.doesNotThrow(locked);
  const source = path.join(app, "plugins/echo/windows/echo.c");
  fs.appendFileSync(source, "\n// changed\n");
  assert.throws(locked, /Windows 宿主源码有变化/);
  plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  assert.doesNotThrow(locked);
  // 清单入口变化也锁定。
  put("plugins/echo/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.14.0 <1.0.0",
    windows: { plugin: "echo_register2", sources: ["windows"], static_libs: ["native/echo.lib"] },
  }));
  put("plugins/echo/windows/echo.c", "int32_t echo_register2(const MoonbowPluginApi *api) { (void)api; return 0; }\n");
  assert.throws(locked, /Windows 新增 plugin|Windows 的 plugin 有变化|新增/);
});

test("注册代码：按插件 id 排序、独立失败隔离、每个插件独立稳定 api、无插件不启用", () => {
  const list = [
    { id: "z/later", plugin: "later_entry", files: [], sources: [] },
    { id: "a/first", plugin: "first_entry", files: [], sources: [] },
    { id: "m/static", files: [], sources: [], static_libs: ["x.lib"] },
  ];
  const source = windows.generatedSource(list);
  assert.match(source, /extern int32_t later_entry\(const MoonbowPluginApi \*api\);/);
  assert.match(source, /extern int32_t first_entry\(const MoonbowPluginApi \*api\);/);
  assert.ok(source.indexOf("first_entry") < source.indexOf("later_entry"), "按插件 id 排序");
  assert.match(source, /static MoonbowPluginApi plugin_apis\[2\];/);
  assert.match(source, /plugin_apis\[0\]\.plugin_id = "a\/first";/);
  assert.match(source, /plugin_apis\[1\]\.plugin_id = "z\/later";/);
  assert.match(source, /__try \{/);
  assert.match(source, /__except \(1\)/);
  assert.match(source, /snprintf\(message, sizeof\(message\), "插件 z\/later 注册失败/);
  assert.match(source, /api->log\(api->host, MOONBOW_PLUGIN_LOG_ERROR, message\)/);
  assert.match(source, /int32_t moonbow_generated_windows_plugins_count\(void\) \{ return 2; \}/);
  assert.doesNotMatch(source, /m\/static/);
  const empty = windows.generatedSource([]);
  assert.match(empty, /count\(void\) \{ return 0; \}/);
  assert.match(empty, /\(void\)api;\n  return 0;/);
  assert.doesNotMatch(empty, /extern int32_t/);
  const header = windows.generatedHeader();
  assert.match(header, /moonbow_generated_windows_plugins_register/);
  assert.match(header, /#include <moonbow\/plugin.h>/);
});

test("生成文件：写入后内容一致不重写，插件源收集去重", (t) => {
  const { app, framework, tree } = fixture();
  const { result } = plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  const out = path.join(app, "_build/moonbow/windows");
  const first = windows.writeFiles(result, out);
  assert.deepEqual(first.changed.sort(), ["GeneratedWindowsPlugins.c", "GeneratedWindowsPlugins.h"]);
  const second = windows.writeFiles(result, out);
  assert.deepEqual(second.changed, []);
  const collected = windows.sourceFiles(result.plugins);
  assert.deepEqual(collected.cFiles.map((f) => path.basename(f)), ["echo.c"]);
  assert.deepEqual(collected.hFiles.map((f) => path.basename(f)), ["echo.h"]);
  // 头文件变化会反映在锁文件的源码摘要里。
  const digest = () => plugins.readLock(path.join(app, "moonbow.plugins.lock")).plugins["local/app/plugins/echo"].sources.windows;
  const beforeDigest = digest();
  const headerFile = result.plugins[0].files.find((f) => f.endsWith(".h"));
  fs.appendFileSync(headerFile, "// h\n");
  plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  assert.notEqual(digest(), beforeDigest);
});

test("MSVC 构建：include 含框架 include、生成目录、插件源码目录；对象缓存与失败处理", (t) => {
  const { app, framework, tree } = fixture();
  const { result } = plugins.prepare("windows", "main", app, { tree, framework, locked: false });
  fs.mkdirSync(path.join(app, "plugins/echo/native"), { recursive: true });
  fs.writeFileSync(path.join(app, "plugins/echo/native/echo.lib"), "lib");
  const compiled = [];
  const fakeRun = (command, args) => {
    compiled.push({ command, args });
    const fo = args.find((arg) => arg.startsWith("/Fo"));
    assert.ok(fo);
    fs.mkdirSync(path.dirname(fo.slice(3)), { recursive: true });
    fs.writeFileSync(fo.slice(3), "obj");
  };
  const env = plugins.desktopEnv(result, { run: fakeRun, frameworkRoot: framework });
  assert.ok(env.INCLUDE.includes(path.join(framework, "include")));
  assert.ok(env.INCLUDE.includes(path.join(app, "_build/moonbow/windows")));
  assert.ok(env.INCLUDE.includes(path.join(app, "plugins/echo/windows")));
  assert.match(env._LINK_, /GeneratedWindowsPlugins\.obj/);
  assert.match(env._LINK_, /plugin-0-0-echo\.obj/);
  assert.match(env._LINK_, /native[\\/]echo\.lib/);
  assert.equal(compiled.length, 2);
  for (const { args } of compiled) {
    assert.ok(args.includes("/c"));
    assert.ok(args.includes("/utf-8"));
    assert.ok(args.includes("/std:c11"));
    assert.ok(args.includes("/experimental:c11atomics"));
    assert.ok(args.includes(`/I${path.join(framework, "include")}`));
    assert.ok(args.includes(`/I${path.join(app, "_build/moonbow/windows")}`));
    assert.ok(args.includes(`/I${path.join(app, "plugins/echo/windows")}`));
  }
  const generatedObjects = env._LINK_.match(/\.obj/g) || [];
  assert.equal(generatedObjects.length, 2);

  // 缓存：对象已存在时不重新调用编译器。
  fs.rmSync(path.join(app, "_build/moonbow/windows/obj"), { recursive: true, force: true });
  compiled.length = 0;
  const first = windows.desktopEnv(result, { run: fakeRun, staticLibs: [], frameworkRoot: framework });
  assert.equal(compiled.length, 2);
  assert.equal(first.objects.length, 2);
  const secondCompiled = [];
  windows.desktopEnv(result, {
    run: (command, args) => { secondCompiled.push(args); },
    staticLibs: [],
    frameworkRoot: framework,
  });
  assert.equal(secondCompiled.length, 0, "对象已存在时复用缓存");
  // 编译器没有真正生成目标文件时报错。
  fs.rmSync(path.join(app, "_build/moonbow/windows/obj"), { recursive: true, force: true });
  assert.throws(
    () => windows.desktopEnv(result, { run: () => {}, staticLibs: [], frameworkRoot: framework }),
    /没有产生目标文件/,
  );
});

test("mb plugins：报告 Windows 宿主代码，生成 GeneratedWindowsPlugins，无 main 时跳过", (t) => {
  const { app, framework, tree } = fixture();
  assert.equal(fs.existsSync(path.join(app, "_build/moonbow/windows/GeneratedWindowsPlugins.c")), false);
  // 开发模式：更新锁并生成 Windows 注册代码。
  const generated = plugins.report(app, false, tree);
  const text = generated.lines.join("\n");
  assert.match(text, /local\/app\/plugins\/echo/);
  assert.match(text, /Windows：宿主代码 echo_register，源码目录 windows，static_libs native\/echo\.lib/);
  assert.ok(generated.changes.length > 0);
  plugins.generateHosts(app, tree);
  assert.ok(fs.existsSync(path.join(app, "_build/moonbow/windows/GeneratedWindowsPlugins.c")));
  assert.match(fs.readFileSync(path.join(app, "_build/moonbow/windows/GeneratedWindowsPlugins.c"), "utf8"), /echo_register/);
  // --check 只校验，不再写生成文件也不改锁。
  fs.rmSync(path.join(app, "_build/moonbow/windows"), { recursive: true, force: true });
  const checked = plugins.report(app, true, tree);
  assert.deepEqual(checked.changes, []);
  assert.equal(fs.existsSync(path.join(app, "_build/moonbow/windows/GeneratedWindowsPlugins.c")), false);
  // CLI 的 --check 不调用 generateHosts；非 --check 才生成。
  // 没有 main 包时不生成也不报错。
  const other = fixture();
  fs.rmSync(path.join(other.app, "main"), { recursive: true, force: true });
  const emptyTree = { ...other.tree, nodes: [other.tree.nodes[1]], edges: [], root: [0] };
  assert.doesNotThrow(() => plugins.generateHosts(other.app, emptyTree));
});

test("validate：不读写锁文件，清单错误直接给出可读原因", () => {
  const { app, framework, tree, put } = fixture();
  const result = plugins.validate(app, tree);
  assert.equal(result.length, 1);
  assert.equal(fs.existsSync(path.join(app, "moonbow.plugins.lock")), false);
  put("plugins/echo/windows/Bridge.kt", "class Bridge");
  assert.throws(() => plugins.validate(app, tree), /只支持 \.c 和 \.h.*Bridge\.kt/);
});
