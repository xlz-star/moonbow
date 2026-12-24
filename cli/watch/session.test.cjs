"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { prepare, declaredAssets, l10nConfigured, l10nEnv } = require("./session.cjs");

const entry = (text) => {
  const bytes = Buffer.from(text);
  return { bytes, hash: createHash("sha256").update(bytes).digest("hex"), mode: 0o644 };
};

const files = (extra) =>
  new Map([
    ["moon.mod", entry('name = "local/app"\n')],
    ["main/moon.pkg", entry('import {\n  "xlz-star/moonbow/ui",\n}\n')],
    ["main/main.mbt", entry("///|\nfn main {\n  let app = @ui.App::new()\n  ignore(app)\n}\n")],
    ["app/l10n/moon.pkg", entry('import {\n  "xlz-star/moonbow/i18n",\n}\n')],
    ["app/l10n/app_localizations.mbt", entry('///|\npub fn text() -> String {\n  "你好"\n}\n')],
    ...Object.entries(extra).map(([name, text]) => [name, entry(text)]),
  ]);

test("ARB 和 l10n.yaml 的改动不改变构建形状，其他数据文件的改动会", () => {
  const base = prepare(files({ "app/l10n/app_en.arb": '{"a": "A"}', "l10n.yaml": "arb-dir: app/l10n\n", "notes.txt": "1" }), "main", "local/app");
  const arb = prepare(files({ "app/l10n/app_en.arb": '{"a": "B"}', "l10n.yaml": "arb-dir: app/l10n\n", "notes.txt": "1" }), "main", "local/app");
  const yaml = prepare(files({ "app/l10n/app_en.arb": '{"a": "A"}', "l10n.yaml": "arb-dir: other\n", "notes.txt": "1" }), "main", "local/app");
  const data = prepare(files({ "app/l10n/app_en.arb": '{"a": "A"}', "l10n.yaml": "arb-dir: app/l10n\n", "notes.txt": "2" }), "main", "local/app");
  assert.equal(arb.shape, base.shape);
  assert.equal(yaml.shape, base.shape);
  assert.notEqual(data.shape, base.shape);
  // 文件仍进入开发副本，原生构建的指纹随内容变化
  assert.notEqual(arb.native, base.native);
  assert.equal(arb.staged.get("app/l10n/app_en.arb").toString(), '{"a": "B"}');
});

test("有 l10n.yaml 或 moonbow.json 的 l10n 对象才重新生成", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "mbl10n-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  assert.equal(l10nConfigured(root), false);
  fs.writeFileSync(path.join(root, "moonbow.json"), '{"version": "1.0.0+1"}');
  assert.equal(l10nConfigured(root), false);
  fs.writeFileSync(path.join(root, "moonbow.json"), "{坏的");
  assert.equal(l10nConfigured(root), false);
  fs.writeFileSync(path.join(root, "moonbow.json"), '{"l10n": {"arb-dir": "app/l10n"}}');
  assert.equal(l10nConfigured(root), true);
  fs.writeFileSync(path.join(root, "moonbow.json"), '{"version": "1.0.0+1"}');
  fs.writeFileSync(path.join(root, "l10n.yaml"), "arb-dir: app/l10n\n");
  assert.equal(l10nConfigured(root), true);
});

test("生成器的环境不带编译钩子变量，其余原样保留", () => {
  const env = { PATH: "/bin", MOONBOW_CLI: "/x/mb", MOONBOW_COMPILER: "a", MOONBOW_RECORD: "b", MOONBOW_MODULE: "c" };
  assert.deepEqual(l10nEnv(env), { PATH: "/bin", MOONBOW_CLI: "/x/mb" });
  assert.equal(env.MOONBOW_COMPILER, "a");
});

// 把测试用的文件表写到磁盘上，再按声明收集资源，和开发会话的一轮更新相同。
function round(root, extra) {
  const map = files(extra);
  fs.rmSync(root, { recursive: true, force: true });
  for (const [name, file] of map) {
    fs.mkdirSync(path.dirname(path.join(root, name)), { recursive: true });
    fs.writeFileSync(path.join(root, name), file.bytes);
  }
  const assets = declaredAssets(root, JSON.parse(extra["moonbow.json"]), path.join(__dirname, "../../scripts/lib/assets.cjs"));
  return prepare(map, "main", "local/app", undefined, assets);
}

test("声明的资源随数据更新，不触发构建；换字体要重启，资源名和 @mbwatch 的规则一致", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "mbassets-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const font = Buffer.from("0001000000", "hex").toString("latin1");
  const project = {
    "moonbow.json": '{"version": "1.0.0+1", "assets": ["assets/", "data/list.json"], "fonts": [{"family": "Brand", "files": ["branding/a.ttf"]}]}',
    "assets/图标/a.txt": "一", "assets/raw.bin": "ok", "data/list.json": "[1]", "data/other.json": "{}", "branding/a.ttf": font,
  };
  const base = round(root, project);
  const files = { "branding/a.ttf": "branding/a.ttf", "data/list.json": "data/list.json", "raw.bin": "raw.bin", "图标/a.txt": "图标/a.txt" };
  assert.deepEqual(base.values[":assets"].files, files);
  assert.deepEqual(base.values[":assets"].fonts, [{ family: "Brand", files: ["branding/a.ttf"] }]);
  assert.equal(base.values["raw:图标/a.txt"], "一");
  assert.deepEqual(base.values["asset:data/list.json"], [1]);
  assert.equal(base.values["raw:data/list.json"], "[1]");
  assert.equal(base.values["asset:branding/a.ttf"], Buffer.from(font).toString("base64"));
  // 开发副本里没有声明的文件，也就不留声明；没声明的数据文件照旧
  assert.deepEqual(JSON.parse(base.staged.get("moonbow.json")), { version: "1.0.0+1" });
  assert.ok(!base.staged.has("data/list.json") && !base.staged.has("branding/a.ttf"));
  assert.ok(base.staged.has("data/other.json"));

  const edited = round(root, { ...project, "data/list.json": "[1, 2]", "assets/new.txt": "新" });
  assert.equal(edited.native, base.native);
  assert.equal(edited.shape, base.shape);
  assert.notEqual(edited.values[":assets"].content, base.values[":assets"].content);
  const same = round(root, project);
  assert.deepEqual(same.values[":assets"], base.values[":assets"]);
  const swapped = round(root, { ...project, "branding/a.ttf": font + "2" });
  assert.notEqual(swapped.native, base.native);
  assert.notEqual(swapped.shape, base.shape);
  assert.throws(() => round(root, { ...project, "moonbow.json": '{"assets": ["gone/"]}' }), /assets\[0\] "gone\/"：找不到 gone/);
});

test("二进制资源原样交给应用，不经过文字转换；没有声明时开发数据里没有资源清单", () => {
  const bytes = Buffer.from([0xff, 0x00, 0xc3, 0x28]);
  const map = files({});
  map.set("assets/blob.dat", { bytes, hash: "h", mode: 0o644 });
  const result = prepare(map, "main", "local/app");
  assert.equal(result.values["asset:blob.dat"], bytes.toString("base64"));
  assert.equal(result.values["raw:blob.dat"], undefined);
  assert.equal(result.values[":assets"], undefined);
  assert.equal(declaredAssets("/nowhere", {}, undefined), undefined);
  assert.throws(() => declaredAssets("/nowhere", { assets: [] }, "/nowhere/assets.cjs"), /mb upgrade/);
});
