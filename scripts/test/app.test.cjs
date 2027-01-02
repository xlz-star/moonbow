// node --test scripts/test/*.test.cjs：打包脚本的纯函数（版本和常量写进 appinfo、平台工程模板、
// iOS 签名和导出选项）。
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { appinfoSource, literal } = require("../lib/appinfo.cjs");
const { create, identifiers } = require("../app/create.cjs");
const signing = require("../app/ios-signing.cjs");

test("appinfo：mb 传入的版本、模式和常量写进生成的 MoonBit 源码，字符串安全转义", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "appinfo-"));
  const defines = path.join(dir, "defines.json");
  fs.writeFileSync(defines, JSON.stringify({ URL: "https://a/?q=\\{x}", B: 'say "hi"\n' }));
  const source = appinfoSource({
    MOONBOW_BUILD_MODE: "profile",
    MOONBOW_BUILD_NAME: "0.0.2",
    MOONBOW_BUILD_NUMBER: "32321",
    MOONBOW_DEFINES_FILE: defines,
  });
  assert.match(source, /generated_mode : BuildMode = Profile\n/);
  assert.match(source, /generated_version : String = "0\.0\.2"\n/);
  assert.match(source, /generated_build_number : String = "32321"\n/);
  // 按名字排序；`\{` 的反斜杠被转义，不会变成插值
  assert.ok(source.includes('  ("B", "say \\"hi\\"\\n"),\n  ("URL", "https://a/?q=\\\\{x}"),\n'));
  const fallback = appinfoSource({});
  assert.match(fallback, /= Debug\n/);
  assert.match(fallback, /"0\.0\.0"/);
  assert.match(fallback, /Map\[String, String\] = Map\(\[\n\]\)/);
  assert.equal(literal("\u0001"), '"\\u{1}"');
  assert.throws(() => appinfoSource({ MOONBOW_BUILD_MODE: "beta" }), /debug、profile 或 release/);
  fs.writeFileSync(defines, JSON.stringify({ N: 3 }));
  assert.throws(() => appinfoSource({ MOONBOW_DEFINES_FILE: defines }), /不是字符串/);
});

test("平台工程模板：各平台的应用标识合法，已有的平台目录不覆盖", () => {
  assert.deepEqual(identifiers("My_App-2", "com.acme-corp"), {
    __BUNDLE_ID__: "com.acme-corp.my-app-2",
    __ANDROID_ID__: "com.acme_corp.my_app_2",
    __OHOS_BUNDLE_ID__: "com.acme_corp.my_app_2",
    __DISPLAY_NAME__: "My_App-2",
  });
  assert.throws(() => identifiers("app", "com..x"), /组织标识/);
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "create-"));
  const templates = path.join(__dirname, "../../templates");
  create(root, "demo_app", "com.example", ["ios", "android", "ohos"], templates);
  const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
  assert.match(read("ios/Config/App.xcconfig"), /^PRODUCT_BUNDLE_IDENTIFIER = com\.example\.demo-app$/m);
  assert.match(read("android/app/build.gradle.kts"), /applicationId = "com\.example\.demo_app"/);
  assert.match(read("ohos/AppScope/app.json5"), /"bundleName": "com\.example\.demo_app"/);
  // 二进制文件原样复制，可执行位保留
  assert.deepEqual(
    fs.readFileSync(path.join(root, "android/gradle/wrapper/gradle-wrapper.jar")),
    fs.readFileSync(path.join(templates, "android/gradle/wrapper/gradle-wrapper.jar")),
  );
  assert.ok(fs.statSync(path.join(root, "android/gradlew")).mode & 0o100);
  for (const file of ["ios/Config/App.xcconfig", "android/app/src/main/AndroidManifest.xml", "ohos/AppScope/resources/base/element/string.json"]) {
    assert.doesNotMatch(read(file), /__[A-Z_]+__/, file);
  }
  for (const platform of ["ios", "android", "ohos"]) {
    assert.ok(fs.existsSync(path.join(root, platform, ".gitignore")), platform);
    assert.ok(!fs.existsSync(path.join(root, platform, "gitignore")), platform);
  }
  assert.throws(() => create(root, "demo_app", "com.example", ["android"], templates), /已存在/);
});

// 用假的 hvigorw 和编译脚本跑真正的 scripts/app/ohos.sh，不需要鸿蒙 SDK，也不编译 MoonBit。
test("鸿蒙打包：保留应用自带的 .so，清掉旧的框架库，旧工程改用新库名，库没进包时构建失败", () => {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "ohos-")));
  const repo = path.join(__dirname, "../..");
  const [root, app, tools] = ["root", "app", "tools"].map((name) => path.join(dir, name));
  const write = (file, text, mode) => {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, text, { mode });
  };
  for (const file of ["ohos.sh", "common.sh"]) {
    write(path.join(root, "scripts/app", file), fs.readFileSync(path.join(repo, "scripts/app", file)));
  }
  fs.symlinkSync(path.join(repo, "scripts/lib"), path.join(root, "scripts/lib"));
  fs.mkdirSync(path.join(root, "ohos"));
  fs.symlinkSync(path.join(repo, "ohos/host"), path.join(root, "ohos/host"));
  write(path.join(root, "scripts/ohos.sh"),
    'out=$GPUI_APP_ROOT/_build/ohos/$OHOS_ABI/$(basename "$2"); mkdir -p "$out"; echo new > "$out/libmoonbow.so"\n');
  fs.mkdirSync(path.join(tools, "sdk/default/openharmony/native"), { recursive: true });
  write(path.join(tools, "bin/ohpm"), "#!/bin/sh\n", 0o755);
  write(path.join(tools, "bin/hvigorw"), `#!/bin/sh
set -e
out=entry/build/default/outputs/default
rm -rf build entry/build && mkdir -p "$out" build/outputs/default
(cd entry && zip -qr "../$out/entry-default-unsigned.hap" libs $FAKE_ZIP_ARGS)
case "$*" in *assembleApp*) zip -qj build/outputs/default/demo-default-unsigned.app "$out/entry-default-unsigned.hap" ;; esac
`, 0o755);
  create(app, "demo", "com.example", ["ohos"], path.join(repo, "templates"));
  write(path.join(app, "moon.mod"), 'name = "demo/app"\n');
  write(path.join(app, "cmd/ohos/moon.pkg"), "");
  const plugins = path.join(app, "_build/moonbow/plugins-ohos.json");
  write(plugins, JSON.stringify({ version: 1, platform: "ohos", plugins: [], ldflags: [], workspace: [] }));
  const libs = path.join(app, "ohos/entry/libs");
  write(path.join(libs, "arm64-v8a/libengine.so"), "engine");
  write(path.join(libs, "arm64-v8a/libmoonbow.so"), "old");
  write(path.join(libs, "x86_64/libmoonbow.so"), "old");
  // 0.11.2 建的工程：库叫 libgpui.so，注释和别的依赖保留
  write(path.join(libs, "arm64-v8a/libgpui.so"), "old");
  const entry = path.join(app, "ohos/entry");
  const page = path.join(entry, "src/main/ets/pages/Index.ets");
  write(path.join(entry, "src/main/cpp/types/libgpui/Index.d.ts"), "old");
  write(path.join(entry, "oh-package.json5"),
    '{ "dependencies": { // 类型声明\n "libgpui.so": "file:./src/main/cpp/types/libgpui", "libengine.so": "file:./x" } }');
  write(path.join(app, "ohos/.gitignore"), "/entry/libs/*/libgpui.so\n/entry/src/main/cpp/types/libgpui/\n");
  const template = fs.readFileSync(page, "utf8");
  write(page, template.replace("libraryname: 'moonbow'", "libraryname: 'gpui'").replaceAll("libmoonbow", "libgpui"));
  const build = (action, args = "", env = {}) => {
    const run = spawnSync("sh", [path.join(root, "scripts/app/ohos.sh"), action], {
      encoding: "utf8",
      env: {
        // macOS 的 sh 在 UTF-8 环境里会把紧跟在 $name 后面的全角标点当成变量名
        LANG: "en_US.UTF-8",
        PATH: process.env.PATH, HOME: dir, DEVECO_SDK_HOME: path.join(tools, "sdk"),
        MOONBOW_APP_ROOT: app, MOONBOW_PLUGINS: plugins, FAKE_ZIP_ARGS: args,
        ...env,
      },
    });
    return { status: run.status, output: run.stdout + run.stderr };
  };
  const hap = build("hap");
  assert.equal(hap.status, 0, hap.output);
  // 默认输出布局不变；设置 MOONBOW_OUTPUT_DIR 后最终产物放到输出根目录下，路径可以带空格
  assert.ok(fs.existsSync(path.join(app, "_build/ohos/hap/app-release-unsigned.hap")));
  const dist = path.join(app, "dist out");
  const moved = build("hap", "", {
    MOONBOW_OUTPUT_DIR: dist, MOONBOW_APP_NAME: "demo", MOONBOW_BUILD_MODE: "release",
  });
  assert.equal(moved.status, 0, moved.output);
  assert.ok(fs.existsSync(path.join(dist, "ohos/hap/demo-release-unsigned.hap")));
  assert.match(hap.output, /改名为 libmoonbow\.so，已更新 ohos\/ 里的 \.gitignore、entry\/oh-package\.json5、entry\/src\/main\/ets\/pages\/Index\.ets/);
  assert.equal(fs.readFileSync(page, "utf8"), template);
  assert.equal(fs.readFileSync(path.join(entry, "oh-package.json5"), "utf8"),
    '{ "dependencies": { // 类型声明\n "libmoonbow.so": "file:./src/main/cpp/types/libmoonbow", "libengine.so": "file:./x" } }');
  assert.equal(fs.readFileSync(path.join(app, "ohos/.gitignore"), "utf8"),
    "/entry/libs/*/libmoonbow.so\n/entry/src/main/cpp/types/libmoonbow/\n");
  assert.ok(!fs.existsSync(path.join(entry, "src/main/cpp/types/libgpui")));
  assert.ok(!fs.existsSync(path.join(libs, "arm64-v8a/libgpui.so")));
  assert.equal(fs.readFileSync(path.join(libs, "arm64-v8a/libengine.so"), "utf8"), "engine");
  assert.equal(fs.readFileSync(path.join(libs, "arm64-v8a/libmoonbow.so"), "utf8"), "new\n");
  assert.ok(!fs.existsSync(path.join(libs, "x86_64")));
  assert.doesNotMatch(hap.output, /无法启动/);
  const bundle = build("app");
  assert.equal(bundle.status, 0, bundle.output);
  assert.doesNotMatch(bundle.output, /改名/);
  const movedApp = build("app", "", {
    MOONBOW_OUTPUT_DIR: dist, MOONBOW_APP_NAME: "demo", MOONBOW_BUILD_MODE: "release",
  });
  assert.equal(movedApp.status, 0, movedApp.output);
  assert.ok(fs.existsSync(path.join(dist, "ohos/app/demo-release-unsigned.app")));
  for (const action of ["hap", "app"]) {
    const missing = build(action, "-x libs/arm64-v8a/libengine.so");
    assert.notEqual(missing.status, 0);
    assert.match(missing.output, /缺少 libs\/arm64-v8a\/libengine\.so/);
  }
  // 应用的库比框架多一个 ABI：能打包，但要提醒
  write(path.join(libs, "x86_64/libengine.so"), "engine");
  const extra = build("hap");
  assert.equal(extra.status, 0, extra.output);
  assert.match(extra.output, /libs\/x86_64\/libengine\.so.*无法启动/);
  fs.rmSync(dir, { recursive: true });
});

test("属性列表：读得出描述文件里的字典、数组、日期、数据和布尔，写出的能读回来", () => {
  const der = Buffer.from("certificate");
  const xml = signing.writePlist({ Name: "A & <B>", Count: 2, Flag: true, List: ["x"], Nested: { k: false } })
    .replace("<key>Count</key>", `<key>Data</key>\n\t<data>${der.toString("base64")}</data>\n\t<key>When</key>\n\t<date>2027-10-12T08:00:00Z</date>\n\t<key>Count</key>`);
  const parsed = signing.parsePlist(xml);
  assert.equal(parsed.Name, "A & <B>");
  assert.equal(parsed.Count, 2);
  assert.equal(parsed.Flag, true);
  assert.deepEqual(parsed.List, ["x"]);
  assert.deepEqual(parsed.Nested, { k: false });
  assert.deepEqual(parsed.Data, der);
  assert.equal(parsed.When.toISOString(), "2027-10-12T08:00:00.000Z");
});

// 测试用的描述文件和证书。
const certA = Buffer.from("distribution cert A");
const certB = Buffer.from("development cert B");
const sha = (der) => crypto.createHash("sha1").update(der).digest("hex").toUpperCase();
function profile(name, appId, extra = {}) {
  return {
    Name: name,
    Platform: ["iOS"],
    TeamIdentifier: ["TEAM123456"],
    CreationDate: new Date("2026-12-19T00:00:00Z"),
    ExpirationDate: new Date("2027-12-19T00:00:00Z"),
    DeveloperCertificates: [certA],
    Entitlements: { "application-identifier": `TEAM123456.${appId}` },
    ...extra,
  };
}

test("描述文件的类型：App Store、Ad Hoc、开发、企业；导出方式的新旧名字都认", () => {
  assert.equal(signing.profileKind(profile("s", "x")), "app-store");
  assert.equal(signing.profileKind(profile("a", "x", { ProvisionedDevices: ["u"] })), "ad-hoc");
  assert.equal(
    signing.profileKind(profile("d", "x", {
      ProvisionedDevices: ["u"],
      Entitlements: { "application-identifier": "TEAM123456.x", "get-task-allow": true },
    })),
    "development",
  );
  assert.equal(signing.profileKind(profile("e", "x", { ProvisionsAllDevices: true })), "enterprise");
  assert.equal(signing.normalizeMethod("app-store-connect"), "app-store");
  assert.equal(signing.normalizeMethod("release-testing"), "ad-hoc");
  assert.throws(() => signing.normalizeMethod("store"), /导出方式/);
  assert.equal(signing.exportMethodName("app-store", "27.3"), "app-store-connect");
  assert.equal(signing.exportMethodName("ad-hoc", "15.4"), "release-testing");
  assert.equal(signing.exportMethodName("app-store", "15.3"), "app-store");
  assert.equal(signing.exportMethodName("enterprise", "27.3"), "enterprise");
});

test("签名：主程序和扩展各自找到描述文件，精确匹配优先，过期、类型不符、证书不在钥匙串的不选", () => {
  const targets = [
    { bundle: "com.acme.app", team: "TEAM123456" },
    { bundle: "com.acme.app.Tunnel", team: "TEAM123456" },
  ];
  const profiles = [
    profile("Wildcard Store", "com.acme.*", { CreationDate: new Date("2027-01-01T00:00:00Z") }),
    profile("App Store", "com.acme.app"),
    profile("Tunnel Store Old", "com.acme.app.Tunnel", { CreationDate: new Date("2026-01-01T00:00:00Z") }),
    profile("Tunnel Store", "com.acme.app.Tunnel"),
    profile("Tunnel Expired", "com.acme.app.Tunnel", {
      CreationDate: new Date("2027-06-01T00:00:00Z"),
      ExpirationDate: new Date("2026-01-01T00:00:00Z"),
    }),
    profile("Tunnel AdHoc", "com.acme.app.Tunnel", { ProvisionedDevices: ["u"], CreationDate: new Date("2027-06-01T00:00:00Z") }),
    profile("Tunnel Other Cert", "com.acme.app.Tunnel", { DeveloperCertificates: [certB], CreationDate: new Date("2027-06-01T00:00:00Z") }),
  ];
  const now = new Date("2026-12-19T12:00:00Z");
  const result = signing.matchProfiles(targets, profiles, "app-store", [sha(certA)], now);
  assert.deepEqual(result.missing, []);
  assert.equal(result.found.get("com.acme.app").Name, "App Store");
  assert.equal(result.found.get("com.acme.app.Tunnel").Name, "Tunnel Store");
  assert.equal(result.identity, sha(certA));
  assert.equal(result.team, "TEAM123456");
  // 没有精确匹配的扩展落到通配描述文件上
  const wildcard = signing.matchProfiles([{ bundle: "com.acme.other", team: "" }], profiles, "app-store", [sha(certA)], now);
  assert.equal(wildcard.found.get("com.acme.other").Name, "Wildcard Store");
  // 换一个团队就都找不到
  const none = signing.matchProfiles([{ bundle: "com.acme.app", team: "OTHERTEAM1" }], profiles, "app-store", [sha(certA)], now);
  assert.deepEqual(none.missing, ["com.acme.app"]);
});

test("签名：每个 target 按 Bundle ID 取描述文件的 xcconfig，导出选项覆盖所有 target", () => {
  const settings = [
    { target: "Runner", buildSettings: { WRAPPER_EXTENSION: "app", PRODUCT_BUNDLE_IDENTIFIER: "com.acme.app", DEVELOPMENT_TEAM: "TEAM123456" } },
    { target: "Tunnel", buildSettings: { WRAPPER_EXTENSION: "appex", PRODUCT_BUNDLE_IDENTIFIER: "com.acme.app.Tunnel" } },
    { target: "Engine", buildSettings: { WRAPPER_EXTENSION: "framework", PRODUCT_BUNDLE_IDENTIFIER: "com.acme.engine" } },
  ];
  assert.deepEqual(signing.signableTargets(settings), [
    { target: "Runner", bundle: "com.acme.app", team: "TEAM123456" },
    { target: "Tunnel", bundle: "com.acme.app.Tunnel", team: "" },
  ]);
  // scheme 的设置只有主程序：嵌入的扩展按 Bundle ID 前缀从全部 target 里补，别的应用不算
  const all = [
    ...settings,
    { target: "Widget", buildSettings: { WRAPPER_EXTENSION: "appex", PRODUCT_BUNDLE_IDENTIFIER: "com.acme.app.Widget" } },
    { target: "Other", buildSettings: { WRAPPER_EXTENSION: "app", PRODUCT_BUNDLE_IDENTIFIER: "com.acme.application" } },
  ];
  assert.deepEqual(signing.signableTargets([settings[0]], all).map((t) => t.bundle), [
    "com.acme.app", "com.acme.app.Tunnel", "com.acme.app.Widget",
  ]);
  const found = new Map([
    ["com.acme.app", { Name: "App Store" }],
    ["com.acme.app.Tunnel", { Name: "Tunnel Store" }],
  ]);
  const xcconfig = signing.signingXcconfig(found, "ABC", "TEAM123456");
  assert.match(xcconfig, /^CODE_SIGN_STYLE = Manual$/m);
  assert.match(xcconfig, /^PROVISIONING_PROFILE_SPECIFIER = \$\(MOONBOW_PROFILE_\$\(PRODUCT_BUNDLE_IDENTIFIER:identifier\)\)$/m);
  assert.match(xcconfig, /^MOONBOW_PROFILE_com_acme_app = App Store$/m);
  assert.match(xcconfig, /^MOONBOW_PROFILE_com_acme_app_Tunnel = Tunnel Store$/m);
  const manual = signing.parsePlist(signing.writePlist(signing.exportOptions({
    kind: "app-store", xcodeVersion: "27.3", team: "TEAM123456", manual: true, found, identity: "ABC",
  })));
  assert.equal(manual.method, "app-store-connect");
  assert.equal(manual.signingStyle, "manual");
  assert.equal(manual.signingCertificate, "ABC");
  assert.deepEqual(manual.provisioningProfiles, { "com.acme.app": "App Store", "com.acme.app.Tunnel": "Tunnel Store" });
  assert.equal(manual.uploadSymbols, true);
  assert.equal(manual.manageAppVersionAndBuildNumber, false);
  const automatic = signing.exportOptions({ kind: "ad-hoc", xcodeVersion: "27.3", team: "TEAM123456", manual: false, found: new Map() });
  assert.equal(automatic.signingStyle, "automatic");
  assert.equal(automatic.method, "release-testing");
  assert.equal(automatic.provisioningProfiles, undefined);
});
