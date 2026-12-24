// node --test scripts/test/*.test.cjs：链接声明的校验，写进各平台工程，去掉声明后的清理。
const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const root = path.join(__dirname, "../..");
const tool = path.join(root, "scripts/lib/links.cjs");
const links = require(tool);
const android = require("../lib/plugins-android.cjs");
const LINKS = { schemes: ["reader", "com.example.reader"], domains: ["reader.example.com"] };

function temp(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "moonbow links-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

function declare(app, value) {
  fs.writeFileSync(path.join(app, "moonbow.json"), JSON.stringify(value === undefined ? { version: "1.0.0+1" } : { links: value }));
  return app;
}

function problems(t, value) {
  const app = declare(temp(t), value);
  try {
    links.collect(app);
  } catch (error) {
    assert.ok(error instanceof links.LinkError, String(error));
    return error.message.split("\n");
  }
  return [];
}

test("声明：没有 links 或两项都空时当作没有声明", (t) => {
  assert.equal(links.collect(temp(t)), null);
  assert.equal(links.collect(declare(temp(t), undefined)), null);
  assert.equal(links.collect(declare(temp(t), { schemes: [], domains: [] })), null);
  assert.deepEqual(links.collect(declare(temp(t), LINKS)), LINKS);
});

test("声明：非法、重复、和系统冲突的逐条指出", (t) => {
  const schemes = [
    ["reader://", /不要带 :\/\//], ["my_app", /不能有下划线/], ["阅读", /英文字母开头/], ["1app", /英文字母开头/],
    ["Reader", /要小写/], ["c", /盘符/], ["a".repeat(65), /64/], ["https", /写进 domains/], ["mailto", /系统的协议/],
    ["ms-settings", /系统的协议/], ["x-apple.systempreferences", /系统的协议/],
  ];
  const domains = [
    ["https://a.com", /不要带 https/], ["a.com/path", /不要带路径/], ["a.com:8080", /不要带端口/], ["*.a.com", /通配符/],
    ["例子.com", /xn--fsqu00a\.com/], ["A.com", /要小写/], ["localhost", /不是有效的域名/], ["10.0.0.1", /不是有效的域名/],
  ];
  for (const [key, cases] of [["schemes", schemes], ["domains", domains]]) {
    const found = problems(t, { [key]: cases.map(([value]) => value) });
    assert.equal(found.length, cases.length, found.join("\n"));
    cases.forEach(([value, expected], i) => {
      assert.ok(found[i].startsWith(`moonbow.json 的 links.${key}[${i}] "${value}"：`), found[i]);
      assert.match(found[i], expected);
    });
  }
  assert.match(problems(t, { schemes: ["reader", "book", "reader"] })[0], /schemes\[2\] "reader"：和 links\.schemes\[0\] 重复/);
  assert.match(problems(t, { schemes: [3] })[0], /schemes\[0\] 应当是非空的字符串/);
  assert.match(problems(t, { schemes: "reader" })[0], /应当是数组/);
  assert.match(problems(t, { scheme: ["reader"] })[0], /未知字段 scheme/);
  assert.match(problems(t, ["reader"])[0], /应当是对象/);
});

const INFO = fs.readFileSync(path.join(root, "templates/ios/Runner/Info.plist"), "utf8");
// 手写过协议的 Info.plist，注释、缩进和空行都要留着
const HANDWRITTEN = INFO.replace("<key>LSRequiresIPhoneOS</key>", `<!-- 手写 -->
  <key>CFBundleURLTypes</key>
	<array>
		<dict><key>CFBundleURLSchemes</key><array><string>reader</string><string>mine</string></array></dict>

	</array>
	<key>LSRequiresIPhoneOS</key>`);

test("Info.plist：手写的内容一个字节不动，已有的协议不重复，去掉声明后恢复原样", () => {
  for (const source of [INFO, HANDWRITTEN, INFO.replace("<key>LSRequires", "<key>CFBundleURLTypes</key>\n<array>\n</array>\n\t<key>LSRequires")]) {
    const once = links.infoPlist(source, LINKS, "Info.plist");
    assert.equal(links.infoPlist(once, LINKS, "Info.plist"), once);
    assert.equal((once.match(/<string>reader<\/string>/g) || []).length, 1);
    assert.match(once, /<string>com\.example\.reader<\/string>/);
    assert.equal(links.infoPlist(once, { schemes: [], domains: [] }, "Info.plist"), source);
  }
  assert.throws(() => links.infoPlist("bplist00", LINKS, "Info.plist"), /plutil -convert xml1/);
  assert.throws(() => links.infoPlist(links.infoPlist(INFO, LINKS, "Info.plist").replace("<!-- /moonbow:links -->", ""), LINKS, "Info.plist"), /没有结尾/);
});

test("Info.plist：Xcode 保存时丢掉标记的注释以后，仍能认出来更换和清理", () => {
  for (const source of [INFO, HANDWRITTEN]) {
    const saved = links.infoPlist(source, LINKS, "Info.plist").replace(/<!-- \/?moonbow:links.*?-->/g, "");
    const next = links.infoPlist(saved, { schemes: ["other"], domains: [] }, "Info.plist");
    assert.doesNotMatch(next, /com\.example\.reader/);
    assert.equal((next.match(/moonbow\.links/g) || []).length, 1);
    const clean = links.infoPlist(saved, { schemes: [], domains: [] }, "Info.plist");
    assert.equal(clean.replace(/\s/g, ""), source.replace(/\s/g, ""));
  }
});

test("iOS：写进构建设置指定的文件；没有 entitlements 时建一份，之后手写的能力保留", (t) => {
  const project = path.join(temp(t), "ios");
  fs.cpSync(path.join(root, "templates/ios"), project, { recursive: true });
  const info = path.join(project, "Runner/Info.plist");
  const own = path.join(project, "Config/Moonbow.entitlements");
  const settings = { PROJECT_DIR: project, INFOPLIST_FILE: "Runner/Info.plist", TARGET_NAME: "Runner" };
  assert.equal(links.iosNeeded(null, project), false);
  const lines = links.ios(LINKS, project, settings);
  assert.match(lines, /^MOONBOW_ENTITLEMENTS_Runner = Config\/Moonbow\.entitlements$/m);
  assert.match(fs.readFileSync(info, "utf8"), /com\.example\.reader/);
  assert.match(fs.readFileSync(own, "utf8"), /<string>applinks:reader\.example\.com<\/string>/);
  if (process.platform === "darwin") execFileSync("plutil", ["-lint", info, own]);
  // 在 Xcode 里给同一份文件加了能力
  fs.writeFileSync(own, fs.readFileSync(own, "utf8").replace("<dict>", "<dict>\n\t<key>aps-environment</key>\n\t<string>development</string>"));
  assert.equal(links.iosNeeded(null, project), true);
  assert.notEqual(links.ios(null, project, settings), "");
  assert.match(fs.readFileSync(own, "utf8"), /aps-environment/);
  assert.doesNotMatch(fs.readFileSync(own, "utf8"), /applinks|moonbow/);
  assert.equal(fs.readFileSync(info, "utf8"), INFO);
  // 工程自己有 entitlements 时写进它，手写的域名不重复
  const theirs = path.join(project, "Runner/App.entitlements");
  const source = '<plist version="1.0"><dict><key>com.apple.developer.associated-domains</key><array><string>webcredentials:a.com</string></array></dict></plist>';
  fs.writeFileSync(theirs, source);
  assert.equal(links.ios(LINKS, project, { ...settings, CODE_SIGN_ENTITLEMENTS: "Runner/App.entitlements" }), "");
  assert.match(fs.readFileSync(theirs, "utf8"), /webcredentials:a\.com<\/string>.*applinks:reader\.example\.com/s);
  links.ios(null, project, { ...settings, CODE_SIGN_ENTITLEMENTS: "Runner/App.entitlements" });
  assert.equal(fs.readFileSync(theirs, "utf8"), source);
});

test("iOS：SceneDelegate 没有转发链接时报错并给出代码，注释里写的不算", (t) => {
  const project = temp(t);
  fs.writeFileSync(path.join(project, "AppDelegate.swift"), "// GPUIEngine.shared.connect(session, options)\nengine.plugins.open(contexts)");
  assert.throws(() => links.ios(LINKS, project, {}), /GPUIEngine\.shared\.connect\(session, connectionOptions\)/);
});

test("Android：写在生成的模块里，合并进应用的启动界面，不改应用的 Manifest", (t) => {
  const app = declare(temp(t), LINKS);
  const manifest = path.join(app, "android/app/src/main/AndroidManifest.xml");
  fs.cpSync(path.join(root, "templates/android"), path.join(app, "android"), { recursive: true });
  const write = (text) => fs.writeFileSync(manifest, text);
  const source = fs.readFileSync(manifest, "utf8");
  const library = () => android.libraryManifest([], links.androidComponent(app));
  assert.match(library(), /<activity android:name="dev\.gpui\.GPUIActivity" android:exported="true">/);
  assert.match(library(), /<intent-filter android:autoVerify="true">[\s\S]*android:scheme="https"[\s\S]*android:host="reader\.example\.com"/);
  assert.equal(fs.readFileSync(manifest, "utf8"), source);
  // 换成应用自己的子类，名字按 namespace 补全
  fs.writeFileSync(path.join(app, "android/app/build.gradle.kts"), 'android {\n    namespace = "com.acme.reader"\n}');
  write(source.replace("dev.gpui.GPUIActivity\" android:exported", ".MainActivity\" android:exported"));
  assert.match(library(), /<activity android:name="com\.acme\.reader\.MainActivity"/);
  write(source.replace('android:launchMode="singleTask"', ""));
  assert.throws(library, /launchMode 要设为 singleTask/);
  // 独立 APK 直接加进副本
  const merged = links.androidManifest(app, source);
  assert.match(merged, /LAUNCHER" \/>\s*<\/intent-filter>\s*<intent-filter>[\s\S]*android:scheme="reader"[\s\S]*<\/intent-filter>\s*<\/activity>/);
  declare(app, undefined);
  assert.equal(links.androidComponent(app), null);
  assert.equal(links.androidManifest(app, source), source);
});

const MODULE = path.join(root, "templates/ohos/entry/src/main/module.json5");

test("鸿蒙：加进主界面的 skills，注释、单引号和尾逗号保留，去掉声明后恢复原样", () => {
  const sources = [
    fs.readFileSync(MODULE, "utf8"),
    `{ module: { mainElement: 'Main', abilities: [
    { name: 'Other', skills: [] },
    { name: 'Main', // 主界面 [{
      skills: [{ actions: ['a'] }, ], },
  ] } }`,
    `{ module: { mainElement: 'Main', abilities: [{ name: 'Main' }] } }`,
    `{ module: { mainElement: 'Main', abilities: [{ name: 'Main', skills: [ { uris: [{ scheme: 'reader' }] } ] }] } }`,
  ];
  for (const source of sources) {
    const once = links.moduleJson(source, LINKS, "module.json5");
    assert.equal(links.moduleJson(once, LINKS, "module.json5"), once);
    const { module } = new Function(`return (${once})`)();
    const ability = module.abilities.find((item) => item.name === module.mainElement);
    const uris = ability.skills.flatMap((skill) => (skill.uris ?? []).map((uri) => ({ ...uri, verify: skill.domainVerify })));
    assert.equal(uris.filter((uri) => uri.scheme === "reader").length, 1);
    assert.deepEqual(uris.filter((uri) => uri.host), [{ scheme: "https", host: "reader.example.com", verify: true }]);
    assert.equal(links.moduleJson(once, { schemes: [], domains: [] }, "module.json5"), source);
  }
  assert.throws(() => links.moduleJson("{ module: ", LINKS, "module.json5"), /不是有效的 JSON5/);
});

test("鸿蒙：EntryAbility 没有转发链接时报错，模板自带转发", (t) => {
  const project = temp(t);
  const main = path.join(project, "entry/src/main");
  fs.cpSync(path.join(root, "templates/ohos/entry/src/main"), main, { recursive: true });
  links.ohos(LINKS, project);
  assert.match(fs.readFileSync(path.join(main, "module.json5"), "utf8"), /domainVerify/);
  fs.writeFileSync(path.join(main, "ets/entryability/EntryAbility.ets"), "onNewWant(want) { GPUIPlugins.newWant(want) }");
  assert.throws(() => links.ohos(LINKS, project), /GPUIAbility\.create\(this\.context, want\)/);
});

test("桌面：没有声明协议时删掉目录；Linux 的注册脚本按实际位置写 .desktop", (t) => {
  const base = temp(t);
  const dest = path.join(base, "安装 100%/moonbow_links");
  const exe = path.join(base, "安装 100%/reader.exe");
  assert.throws(() => links.desktop(LINKS, path.join(base, "other"), "linux", "reader.exe"), /moonbow_links/);
  assert.equal(links.desktop(LINKS, dest, "linux", "reader.exe"), dest);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dest, "links.json"), "utf8")), { version: 1, schemes: LINKS.schemes });
  fs.writeFileSync(exe, "", { mode: 0o755 });
  // 用替身记下 xdg-mime 的调用
  const bin = path.join(base, "bin");
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, "xdg-mime"), `#!/bin/sh\necho "$*" >> "${base}/calls"\n`, { mode: 0o755 });
  const env = { ...process.env, PATH: `${bin}:${process.env.PATH}`, XDG_DATA_HOME: path.join(base, "data") };
  const run = (script) => spawnSync("sh", [path.join(dest, script)], { env, encoding: "utf8" });
  const result = run("register.sh");
  assert.equal(result.status, 0, result.stderr);
  const installed = path.join(base, "data/applications/reader.desktop");
  const text = fs.readFileSync(installed, "utf8");
  assert.ok(text.includes(`Exec="${fs.realpathSync(path.dirname(exe)).replaceAll("%", "%%")}/reader.exe" %u\n`), text);
  assert.match(text, /MimeType=x-scheme-handler\/reader;x-scheme-handler\/com\.example\.reader;/);
  assert.equal(fs.readFileSync(path.join(base, "calls"), "utf8"),
    "default reader.desktop x-scheme-handler/reader\ndefault reader.desktop x-scheme-handler/com.example.reader\n");
  assert.equal(run("unregister.sh").status, 0);
  assert.equal(fs.existsSync(installed), false);
  // Windows：命令行里的引号和 %1 按批处理转义
  links.desktop(LINKS, dest, "windows", "reader.exe");
  const batch = fs.readFileSync(path.join(dest, "register.cmd"), "utf8");
  assert.ok(batch.includes('reg add "HKCU\\Software\\Classes\\reader\\shell\\open\\command" /ve /d "\\"%MOONBOW_EXE%\\" \\"%%1\\"" /f'), batch);
  assert.equal(fs.existsSync(path.join(dest, "register.sh")), false);
  assert.equal(links.desktop({ schemes: [], domains: ["a.com"] }, dest, "windows", "reader.exe"), null);
  assert.equal(fs.existsSync(dest), false);
});

test("命令行：声明有误时逐条列出并失败；直接在 Xcode 里构建时检查两份文件是否一致", (t) => {
  const app = declare(temp(t), { schemes: ["my_app", "https"] });
  const run = (...args) => spawnSync(process.execPath, [tool, ...args], { cwd: app, encoding: "utf8" });
  const failed = run("check");
  assert.equal(failed.status, 1);
  assert.equal(failed.stderr.match(/^错误：moonbow\.json 的 links\.schemes\[\d\]/gm).length, 2);
  const info = path.join(app, "Info.plist");
  fs.writeFileSync(info, INFO);
  declare(app, undefined);
  assert.equal(run("ios-check", ".", info).status, 0);
  declare(app, { schemes: ["reader"] });
  assert.match(run("ios-check", ".", info).stderr, /先运行一次 mb build ios/);
  assert.equal(run("plist", ".", info).status, 0);
  assert.equal(run("ios-check", ".", info).status, 0);
  declare(app, undefined);
  assert.equal(run("ios-check", ".", info).status, 1);
});
