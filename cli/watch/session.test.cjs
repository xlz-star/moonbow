"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { prepare, l10nConfigured, l10nEnv } = require("./session.cjs");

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
