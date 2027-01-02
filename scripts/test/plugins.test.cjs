// node --test scripts/test/*.test.cjs：插件收集（依赖闭包、清单校验、版本范围、锁文件）和 Android 生成。
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const plugins = require("../lib/plugins.cjs");
const android = require("../lib/plugins-android.cjs");

// 一个应用：入口包 cmd/android 依赖 app，app 依赖框架装在 .mooncakes 里的 http/okhttp；
// 测试专用的导入（kinds 只有 blackbox-test）指向另一个插件。
function fixture() {
  const app = fs.mkdtempSync(path.join(os.tmpdir(), "plugins app-"));
  fs.writeFileSync(path.join(app, "moon.mod"), 'name = "local/app"\nversion = "0.1.0"\n');
  const framework = path.join(app, ".mooncakes/xlz-star/moonbow");
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(framework, rel)), { recursive: true });
    fs.writeFileSync(path.join(framework, rel), text);
  };
  put("moon.mod", 'name = "xlz-star/moonbow"\nversion = "0.8.0"\n');
  put("http/okhttp/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.8.0 <0.9.0",
    android: { permissions: ["android.permission.INTERNET"], maven: [{ coordinate: "com.squareup.okhttp3:okhttp:4.12.0" }] },
  }));
  put("testonly/moonbow-plugin.json", JSON.stringify({ moonbow: ">=0.8.0", android: { permissions: ["android.permission.CAMERA"] } }));
  const tree = {
    version: 3,
    root: [0, 1],
    nodes: [
      { module: "local/app", rel: "cmd/android", source: { kind: "local", path: app } },
      { module: "local/app", rel: "app", source: { kind: "local", path: app } },
      { module: "xlz-star/moonbow", rel: "http/okhttp", source: { kind: "registry" } },
      { module: "xlz-star/moonbow", rel: "testonly", source: { kind: "registry" } },
    ],
    edges: [
      { from: 0, to: 1, kinds: ["source"] },
      { from: 1, to: 2, kinds: ["source", "whitebox-test"] },
      { from: 1, to: 3, kinds: ["blackbox-test"] },
    ],
  };
  return { app, framework, tree, put };
}

test("插件收集：沿源码导入找到装在 .mooncakes 里的框架插件，测试专用的导入不算", () => {
  const { app, framework, tree } = fixture();
  const { result, changes } = plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false });
  assert.deepEqual(result.plugins.map((p) => p.id), ["xlz-star/moonbow/http/okhttp"]);
  assert.equal(result.plugins[0].dir, path.join(framework, "http/okhttp"));
  assert.equal(changes.length, 1);
  assert.match(changes[0], /新增插件 xlz-star\/moonbow\/http\/okhttp/);
  // 全部包（mb plugins）时测试导入也算
  const all = plugins.discover(tree, app, "local/app", "*");
  assert.deepEqual(all.map((p) => p.id), ["xlz-star/moonbow/http/okhttp", "xlz-star/moonbow/testonly"]);
});

test("锁文件：锁定时拒绝版本、权限和移除差异，并保留原文件", () => {
  const { app, framework, tree, put } = fixture();
  plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false });
  // 只改版本号和版本范围
  put("moon.mod", 'name = "xlz-star/moonbow"\nversion = "0.8.1"\n');
  put("http/okhttp/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.8.1 <0.9.0",
    android: { permissions: ["android.permission.INTERNET"], maven: [{ coordinate: "com.squareup.okhttp3:okhttp:4.12.0" }] },
  }));
  assert.throws(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: true }), /0\.8\.0 → 0\.8\.1/);
  // 新增权限
  put("http/okhttp/moonbow-plugin.json", JSON.stringify({
    moonbow: ">=0.8.0 <0.9.0",
    android: { permissions: ["android.permission.INTERNET", "android.permission.CAMERA"], maven: [{ coordinate: "com.squareup.okhttp3:okhttp:4.12.0" }] },
  }));
  assert.throws(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: true }),
    /Android 新增 permissions android\.permission\.CAMERA/);
  // 开发构建更新锁文件后一致
  plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false });
  assert.doesNotThrow(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: true }));
  const lock = path.join(app, "moonbow.plugins.lock");
  const before = fs.readFileSync(lock, "utf8");
  const without = { ...tree, edges: tree.edges.filter((e) => e.to !== 2) };
  assert.throws(() => plugins.prepare("android", "cmd/android", app, { tree: without, framework, locked: true }), /移除插件/);
  assert.equal(fs.readFileSync(lock, "utf8"), before);
  plugins.prepare("android", "cmd/android", app, { tree: without, framework, locked: false });
  assert.deepEqual(plugins.readLock(lock).plugins, {});
});

test("清单校验：版本范围、未知字段、Android 只收 Java、同一构件的两个版本", () => {
  assert.equal(plugins.satisfies("0.8.3", ">=0.8.0 <0.9.0"), true);
  assert.equal(plugins.satisfies("0.9.0", ">=0.8.0 <0.9.0"), false);
  assert.equal(plugins.satisfies("0.8.0-rc1", ">=0.8.0"), true);
  assert.throws(() => plugins.parseManifest({ android: {} }, "x"), /moonbow 字段必填/);
  assert.throws(() => plugins.parseManifest({ moonbow: ">=0.8.0", android: { permisions: [] } }, "x"), /未知字段 permisions/);
  assert.throws(() => plugins.parseManifest({ moonbow: ">=0.8.0", windows: { libs: ["a"] } }, "x"), /未知字段 libs/);
  const { app, framework, tree, put } = fixture();
  put("http/okhttp/android/Hello.kt", "class Hello");
  put("http/okhttp/moonbow-plugin.json", JSON.stringify({ moonbow: ">=0.8.0", android: { sources: ["android"] } }));
  assert.throws(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false }), /只支持 Java/);
  const a = { id: "a", version: "1", manifest: { moonbow: ">=0.8.0", platforms: { android: { maven: [{ coordinate: "g:x:1" }] } } } };
  const b = { id: "b", version: "1", manifest: { moonbow: ">=0.8.0", platforms: { android: { maven: [{ coordinate: "g:x:2" }] } } } };
  assert.throws(() => plugins.checkConflicts([a, b], "0.8.0"), /g:x 有两个版本：1（a）和 2（b）/);
});

test("框架自带的插件升版后不因旧范围报错，第三方插件照常比较范围", () => {
  const { app, framework, tree, put } = fixture();
  // 自带的 http/okhttp 清单写着 >=0.8.0 <0.9.0，框架升到 0.10.0 后应用的插件检查仍要通过
  put("moon.mod", 'name = "xlz-star/moonbow"\nversion = "0.10.0"\n');
  assert.doesNotThrow(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false }));
  const third = { id: "acme/camera", module: "acme/camera", version: "1.0.0", manifest: { moonbow: ">=0.8.0 <0.9.0", platforms: {} } };
  assert.throws(() => plugins.checkConflicts([third], "0.9.0"), /acme\/camera 要求 Moonbow >=0\.8\.0 <0\.9\.0，当前是 0\.9\.0/);
  assert.doesNotThrow(() => plugins.checkConflicts([third], "0.8.4"));
});

test("仓库里自带的 http/* 清单合法，范围包含 moon.mod 的当前版本", () => {
  const root = path.resolve(__dirname, "../..");
  const version = /^version\s*=\s*"([^"]+)"/m.exec(fs.readFileSync(path.join(root, "moon.mod"), "utf8"))[1];
  const files = fs.readdirSync(path.join(root, "http"))
    .map((name) => path.join(root, "http", name, "moonbow-plugin.json"))
    .filter((file) => fs.existsSync(file));
  assert.ok(files.length > 0, "没有找到自带的插件清单");
  for (const file of files) {
    const manifest = plugins.parseManifest(JSON.parse(fs.readFileSync(file, "utf8")), file);
    // mb 不比较自带插件的范围，这里只防清单上写着和当前框架对不上的版本
    assert.equal(plugins.satisfies(version, manifest.moonbow), true, `${file} 的 moonbow ${manifest.moonbow} 不包含框架版本 ${version}`);
  }
});

test("Android：注册类逐个 try/catch，Manifest 片段只收权限和组件并合并进基础 Manifest", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "android-"));
  const fragment = path.join(dir, "AndroidManifest.xml");
  fs.writeFileSync(fragment, `<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <!-- 注释 -->
  <uses-permission android:name="android.permission.BIND_VPN_SERVICE" />
  <application>
    <activity android:name="dev.x.Consent" android:exported="false" />
    <service android:name="dev.x.Tunnel"><intent-filter><action android:name="a" /></intent-filter></service>
  </application>
</manifest>`);
  const list = [
    { id: "a/b", plugin: "dev.a.A", files: [], sources: [] },
    { id: "c/d", files: [], sources: [], permissions: ["android.permission.INTERNET"], manifest: fragment },
  ];
  const java = android.registrant(list);
  assert.equal((java.match(/try \{/g) || []).length, 1);
  assert.match(java, /registry\.add\("a\/b", new dev\.a\.A\(\)\);/);
  const base = `<manifest xmlns:android="x" package="p">
    <uses-permission android:name="android.permission.INTERNET" />
    <application android:label="L">
        <activity android:name="dev.gpui.GPUIActivity" />
    </application>
</manifest>`;
  const merged = android.mergeManifest(base, list);
  assert.equal((merged.match(/android\.permission\.INTERNET/g) || []).length, 1);
  assert.match(merged, /BIND_VPN_SERVICE/);
  assert.match(merged, /<service android:name="dev\.x\.Tunnel"><intent-filter>[\s\S]*<\/service>\s*<\/application>/);
  fs.writeFileSync(fragment, '<manifest><uses-sdk android:minSdkVersion="35" /></manifest>');
  assert.throws(() => android.libraryManifest(list), /不能有 <uses-sdk>/);
});

test("Android 权限片段和混淆规则改动不能绕过锁定", () => {
  const { app, framework, tree, put } = fixture();
  const folder = "http/okhttp/";
  put(folder + "moonbow-plugin.json", JSON.stringify({ moonbow: ">=0.8.0", android: { manifest: "extra.xml", proguard: ["rules.pro"] } }));
  put(folder + "extra.xml", "<manifest></manifest>");
  put(folder + "rules.pro", "");
  const prepare = locked => plugins.prepare("android", "cmd/android", app, { tree, framework, locked });
  prepare(false);
  put(folder + "extra.xml", '<manifest><uses-permission android:name="android.permission.CAMERA" /></manifest>');
  assert.throws(() => prepare(true), /android.permission.CAMERA/);
  prepare(false);
  put(folder + "rules.pro", "-keep class dev.example.** { *; }");
  assert.throws(() => prepare(true), /宿主源码有变化/);
});

test("鸿蒙只承认 requestPermissions 里的权限和实际转发的生命周期", t => {
  const ohos = require("../lib/plugins-ohos.cjs");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ohos-plugin-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const main = path.join(dir, "entry/src/main");
  fs.mkdirSync(main, { recursive: true });
  const mod = path.join(main, "module.json5");
  const p = { plugins: [{ id: "a/b", plugin: "Example", permissions: ["ohos.permission.INTERNET"] }] };
  fs.writeFileSync(mod, `{ module: { srcEntry: './Ability.ets', requestPermissions: [
    // { name: 'ohos.permission.INTERNET' },
    { name: 'other', reason: 'ohos.permission.INTERNET' } ] } }`);
  fs.writeFileSync(path.join(main, "Ability.ets"), "// GPUIPlugins.attach(this.context)");
  assert.match(ohos.check(p, dir).join("\n"), /INTERNET[\s\S]*Ability\.ets/);
  fs.writeFileSync(mod, `{module: {srcEntry:'./Ability.ets',requestPermissions:[{name:'ohos.permission.INTERNET'},],}}`);
  fs.copyFileSync(path.join(__dirname, "../../templates/ohos/entry/src/main/ets/entryability/EntryAbility.ets"), path.join(main, "Ability.ets"));
  assert.deepEqual(ohos.check(p, dir), []);
});

test("iOS 拒绝重复的 Swift 文件名和缺少的权限说明，迁移只改唯一同步组", t => {
  const ios = require("../lib/plugins-ios.cjs");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ios-plugin-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "Engine.swift");
  fs.writeFileSync(file, "class Engine {}");
  const p = { plugins: [{ id: "a/b", files: [file], sources: [dir], info_plist: ["NSCameraUsageDescription"], hooks: ["open_url"] }] };
  assert.throws(() => ios.hostFiles(p, dir), /Engine.swift/);
  assert.match(ios.check(p, dir, {}).join("\n"), /NSCameraUsageDescription[\s\S]*openURLContexts/);
  const proj = path.join(dir, "project.pbxproj");
  const old = 'path = "$(GPUI_ROOT)/ios/swift";';
  fs.writeFileSync(proj, old + old);
  assert.throws(() => ios.migrate(proj), /同步组/);
  assert.equal(fs.readFileSync(proj, "utf8"), old + old);
  fs.writeFileSync(proj, `${old} libgpui_moon.a libgpui_moon.a gpui_moon.flags`);
  assert.equal(ios.migrate(proj).length, 2);
  assert.equal(fs.readFileSync(proj, "utf8"), 'path = "$(MOONBOW_IOS_HOST)"; libmoonbow.a libmoonbow.a gpui_moon.flags');
  assert.deepEqual(ios.migrate(proj), []);
  // 同步组已经是新的，只剩库名要改
  fs.writeFileSync(proj, 'path = "$(MOONBOW_IOS_HOST)"; libgpui_moon.a');
  assert.equal(ios.migrate(proj).length, 1);
  assert.equal(fs.readFileSync(proj, "utf8"), 'path = "$(MOONBOW_IOS_HOST)"; libmoonbow.a');
});

test("自带的静态库：路径从包目录算，按目标换占位符，找不到时报错，内容变了才重新链接", () => {
  const { app, framework, tree } = fixture();
  const dir = path.join(app, "app");
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(app, rel)), { recursive: true });
    fs.writeFileSync(path.join(app, rel), text);
  };
  // 应用自己的包不必写 moonbow 版本范围
  put("app/moonbow-plugin.json", JSON.stringify({
    android: { static_libs: ["../native/android/{target}/libx.a"], libs: ["z"] },
    macos: { static_libs: ["../native/macos/libx.a"] },
  }));
  const { result } = plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false });
  const own = result.plugins.find((p) => p.id === "local/app/app");
  assert.equal(own.dir, dir);
  assert.throws(() => plugins.staticLibs(result.plugins, "x86_64"), /找不到 .*native[\\/]android[\\/]x86_64[\\/]libx\.a，请先编译/);
  put("native/android/x86_64/libx.a", "one");
  const lib = path.join(app, "native/android/x86_64/libx.a");
  const libs = plugins.staticLibs(result.plugins, "x86_64");
  assert.deepEqual(libs, [lib]);

  const build = path.join(app, "_build/android");
  const exe = path.join(build, "native/release/build/main/main.exe");
  const link = () => put(path.relative(app, exe), "linked");
  link();
  plugins.relinkIfChanged(build, libs);
  assert.equal(fs.existsSync(exe), false);
  link();
  plugins.relinkIfChanged(build, libs);
  assert.equal(fs.existsSync(exe), true);
  fs.writeFileSync(lib, "two!");
  plugins.relinkIfChanged(build, libs);
  assert.equal(fs.existsSync(exe), false);
  link();
  plugins.relinkIfChanged(build, []);
  assert.equal(fs.existsSync(exe), false);
  // 没有静态库的应用不留记录、不动产物
  const other = path.join(app, "_build/other");
  put("_build/other/main.exe", "linked");
  plugins.relinkIfChanged(other, []);
  assert.deepEqual(fs.readdirSync(other), ["main.exe"]);
});

test("macOS 最低版本：只删掉要求更高系统的目标文件和程序", { skip: process.platform !== "darwin" }, (t) => {
  const build = fs.mkdtempSync(path.join(os.tmpdir(), "macos target-"));
  t.after(() => fs.rmSync(build, { recursive: true, force: true }));
  const source = path.join(build, "main.c");
  fs.writeFileSync(source, "int main(void) { return 0; }");
  const compile = (version) => {
    execFileSync("cc", [`-mmacosx-version-min=${version}`, "-c", source, "-o", path.join(build, `${version}.o`)]);
    execFileSync("cc", [`-mmacosx-version-min=${version}`, source, "-o", path.join(build, `${version}.exe`)]);
  };
  for (const version of ["11.0", "12.0", "12.4"]) compile(version);
  const left = () => fs.readdirSync(build).filter((name) => !name.endsWith(".c")).sort();
  const before = process.env.MACOSX_DEPLOYMENT_TARGET;
  t.after(() => {
    if (before === undefined) delete process.env.MACOSX_DEPLOYMENT_TARGET;
    else process.env.MACOSX_DEPLOYMENT_TARGET = before;
  });
  process.env.MACOSX_DEPLOYMENT_TARGET = "12.3";
  assert.deepEqual(plugins.macosTarget(build), { MACOSX_DEPLOYMENT_TARGET: "12.3" });
  assert.deepEqual(left(), ["11.0.exe", "11.0.o", "12.0.exe", "12.0.o"]);
  delete process.env.MACOSX_DEPLOYMENT_TARGET;
  assert.deepEqual(plugins.macosTarget(build), { MACOSX_DEPLOYMENT_TARGET: "11.0" });
  assert.deepEqual(left(), ["11.0.exe", "11.0.o"]);
});

test("自带的静态库：清单校验", () => {
  const parse = (section, own) => plugins.parseManifest({ ...(own ? {} : { moonbow: ">=0.8.0" }), ...section }, "x", own);
  assert.throws(() => parse({ macos: { static_libs: ["libx.dylib"] } }), /只能写 \.a 或 \.lib/);
  assert.throws(() => parse({ macos: { static_libs: ["{target}/libx.a"] } }), /能用 \{target\}/);
  assert.doesNotThrow(() => parse({ windows: { static_libs: ["x.lib"] } }, true));
  assert.throws(() => plugins.parseManifest({ macos: {} }, "x"), /moonbow 字段必填/);
  const { app, framework, tree } = fixture();
  fs.mkdirSync(path.join(app, "app"), { recursive: true });
  fs.writeFileSync(path.join(app, "app/moonbow-plugin.json"), JSON.stringify({ android: { static_libs: ["../../libx.a"] } }));
  assert.throws(() => plugins.prepare("android", "cmd/android", app, { tree, framework, locked: false }), /不在模块目录里/);
});
