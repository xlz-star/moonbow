// node --test scripts/test：打包脚本的纯函数（版本和常量写进 appinfo、平台工程模板、
// iOS 签名和导出选项）。
const assert = require("node:assert/strict");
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

test("android-deps.txt：框架作为 .mooncakes 依赖时也能找到它自己的声明，应用里别的副本和构建目录不算", () => {
  const { execFileSync } = require("node:child_process");
  const app = fs.mkdtempSync(path.join(os.tmpdir(), "deps app-"));
  const put = (rel) => {
    fs.mkdirSync(path.dirname(path.join(app, rel)), { recursive: true });
    fs.writeFileSync(path.join(app, rel), "maven x:y:1\n");
  };
  const root = path.join(app, ".mooncakes/xlz-star/moonbow");
  put(".mooncakes/xlz-star/moonbow/http/okhttp/android-deps.txt");
  put(".mooncakes/xlz-star/moonbow/_build/ws/gpui/http/okhttp/android-deps.txt");
  put(".mooncakes/someone/other/android-deps.txt");
  put("_build/android/ws/gpui/http/okhttp/android-deps.txt");
  put("native/android-deps.txt");
  const list = (frameworkRoot) => execFileSync("sh", ["-c",
    '. "$0"; android_deps_lists "$1" "$2"',
    path.join(__dirname, "../lib/android-deps.sh"), frameworkRoot, app], { encoding: "utf8" })
    .trim().split("\n").map((file) => path.relative(app, file));
  assert.deepEqual(list(root).sort(), [
    ".mooncakes/xlz-star/moonbow/http/okhttp/android-deps.txt",
    "native/android-deps.txt",
  ]);
  // 应用就是框架本身（框架仓库里的示例）时不重复
  assert.deepEqual(list(app), ["native/android-deps.txt"]);
});
