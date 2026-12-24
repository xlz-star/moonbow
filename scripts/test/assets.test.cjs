// node --test scripts/test/*.test.cjs：应用资源的声明解析、校验和打包。
const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const root = path.join(__dirname, "../..");
const tool = path.join(root, "scripts/lib/assets.cjs");
const { collect, storedPath, sync } = require(tool);

const TTF = Buffer.from("00010000deadbeef", "hex");

// 一个应用目录：moonbow.json 和若干文件。目录名带空格，和真实路径一样。
function project(t, config, files = {}) {
  const base = fs.mkdtempSync(path.join(os.tmpdir(), "moonbow assets-"));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  const app = path.join(base, "app");
  fs.mkdirSync(app);
  if (config !== null) fs.writeFileSync(path.join(app, "moonbow.json"), typeof config === "string" ? config : JSON.stringify(config));
  for (const [name, content] of Object.entries(files)) put(app, name, content);
  return app;
}

function put(app, name, content) {
  const file = path.join(app, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
}

const names = (app) => collect(app).entries.map((entry) => entry.name);

// 目录里的全部文件，相对路径。
function tree(dir, base = dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const file = path.join(dir, entry.name);
    return entry.isDirectory() ? tree(file, base) : [path.relative(base, file).split(path.sep).join("/")];
  }).sort();
}

test("声明：目录整个收进来，名字去掉 assets/，别处的文件用相对应用根目录的路径", (t) => {
  const app = project(t, { assets: ["assets/", "./data/list.json"], fonts: [{ family: "Brand", files: ["branding/a.ttf"] }] }, {
    "assets/logo.png": "1", "assets/2.0x/logo.png": "2", "assets/icons/a.svg": "a", "assets/.DS_Store": "x",
    "assets/Thumbs.db": "x", "data/list.json": "[]", "data/other.json": "{}", "branding/a.ttf": TTF,
  });
  assert.deepEqual(names(app), ["2.0x/logo.png", "branding/a.ttf", "data/list.json", "icons/a.svg", "logo.png"]);
  assert.deepEqual(collect(app).fonts, [{ family: "Brand", files: ["branding/a.ttf"] }]);
});

test("声明：没写 assets 和 fonts 时当作没有声明，重复声明同一个文件不算冲突", (t) => {
  assert.equal(collect(project(t, null)), null);
  assert.equal(collect(project(t, { version: "1.0.0+1" })), null);
  const app = project(t, { assets: ["assets", "assets/a.ttf"], fonts: [{ family: "A", files: ["assets/a.ttf"] }] }, { "assets/a.ttf": TTF });
  assert.deepEqual(names(app), ["a.ttf"]);
});

test("声明：格式写错时指出是哪一项", (t) => {
  const cases = [
    ["{坏的", /moonbow\.json 不是有效的 JSON/],
    [{ assets: "assets/" }, /assets 应当是数组/],
    [{ assets: ["assets/", 3] }, /assets\[1\] 应当是目录或文件的路径/],
    [{ assets: [" "] }, /assets\[0\]/],
    [{ fonts: {} }, /fonts 应当是数组/],
    [{ fonts: ["a.ttf"] }, /fonts\[0\] 应当是对象/],
    [{ fonts: [{ files: ["a.ttf"] }] }, /fonts\[0\]\.family/],
    [{ fonts: [{ family: "A", files: [] }] }, /fonts\[0\]\.files/],
    [{ fonts: [{ family: "A", files: ["a.ttf"], weight: 700 }] }, /fonts\[0\]：未知字段 weight/],
    [{ fonts: [{ family: "monospace", files: ["a.ttf"] }] }, /fonts\[0\]\.family 不能是 monospace/],
    [{ fonts: [{ family: "A", files: ["a.ttf"] }, { family: "A", files: ["b.ttf"] }] }, /fonts\[1\] 和 fonts\[0\] 的 family 同名：A/],
  ];
  for (const [config, pattern] of cases) assert.throws(() => collect(project(t, config)), pattern);
});

test("缺失和越界的路径：一次列出全部，每条带着自己的位置", (t) => {
  const app = project(t, {
    assets: ["assets/", "missing/", "../secret.txt", "/etc/hosts", "C:/x.png", "assets\\a.png", ".", "assets/a.txt/", "assets/../../up"],
    fonts: [{ family: "Brand", files: ["gone.ttf", "assets/a.txt", "assets/b.woff2", "assets"] }],
  }, { "assets/a.txt": "hello", "assets/b.woff2": "wOF2....", "../secret.txt": "x" });
  assert.throws(() => collect(app), (error) => {
    const lines = error.message.split("\n");
    const expect = [
      /^moonbow\.json 的 assets\[1\] "missing\/"：找不到 missing$/,
      /^moonbow\.json 的 assets\[2\] "\.\.\/secret\.txt"：路径跑出了应用目录$/,
      /^moonbow\.json 的 assets\[3\] "\/etc\/hosts"：路径要相对应用根目录/,
      /^moonbow\.json 的 assets\[4\] "C:\/x\.png"：路径要相对应用根目录/,
      /^moonbow\.json 的 assets\[5\] .*反斜杠$/,
      /^moonbow\.json 的 assets\[6\] "\."：不能声明整个应用目录$/,
      /^moonbow\.json 的 assets\[7\] "assets\/a\.txt\/"：assets\/a\.txt 是文件，不是目录$/,
      /^moonbow\.json 的 assets\[8\] .*跑出了应用目录$/,
      /^moonbow\.json 的 fonts\[0\]\.files\[0\] "gone\.ttf"：找不到 gone\.ttf$/,
      /^moonbow\.json 的 fonts\[0\]\.files\[1\] .*不是 \.ttf、\.otf 或 \.ttc 字体$/,
      /^moonbow\.json 的 fonts\[0\]\.files\[2\] .*不支持 WOFF/,
      /^moonbow\.json 的 fonts\[0\]\.files\[3\] "assets"：不是字体文件$/,
    ];
    assert.equal(lines.length, expect.length, error.message);
    expect.forEach((pattern, i) => assert.match(lines[i], pattern));
    return true;
  });
});

test("符号链接：指到应用目录以外、指向不存在的文件、指回上级目录都报错，应用内的照常收", { skip: process.platform === "win32" }, (t) => {
  const app = project(t, { assets: ["assets/"] }, { "assets/a.txt": "a", "shared/b.txt": "b", "../secret.txt": "x" });
  fs.symlinkSync("../shared", path.join(app, "assets/shared"));
  assert.deepEqual(names(app), ["a.txt", "shared/b.txt"]);
  fs.symlinkSync("../../secret.txt", path.join(app, "assets/leak.txt"));
  fs.symlinkSync("nowhere", path.join(app, "assets/broken"));
  fs.symlinkSync("..", path.join(app, "shared/loop"));
  assert.throws(() => collect(app), (error) => {
    assert.match(error.message, /leak\.txt 指向应用目录以外/);
    assert.match(error.message, /符号链接 assets\/broken 指向的文件不存在/);
    assert.match(error.message, /符号链接 assets\/shared\/loop 指回了上级目录/);
    return true;
  });
});

test("同名冲突：指出两个来源各是哪一条声明", (t) => {
  const conflict = (config, files, ...patterns) => {
    assert.throws(() => collect(project(t, config, files)), (error) => {
      for (const pattern of patterns) assert.match(error.message, pattern);
      return true;
    });
  };
  conflict({ assets: ["assets/", "data/a.txt"] }, { "assets/data/a.txt": "1", "data/a.txt": "2" },
    /assets\[1\] "data\/a\.txt"：data\/a\.txt 和 assets\/data\/a\.txt（moonbow\.json 的 assets\[0\] "assets\/"）同名冲突，资源名都是 data\/a\.txt/);
  conflict({ assets: ["assets/", "data/A.txt"] }, { "assets/data/a.txt": "1", "data/A.txt": "2" }, /只差大小写/);
  conflict({ assets: ["assets/data", "data/a.txt"] }, { "assets/data": "1", "data/a.txt": "2" }, /data 不能既是文件又是目录/);
  conflict({ assets: ["assets/"] }, { "assets/2x/a.png": "1", "assets/2.0x/a.png": "2" }, /都是 a\.png 的 2 倍图/);
});

test("大小写写错：在不区分大小写的文件系统上也报错", (t) => {
  const app = project(t, { assets: ["Assets/"] }, { "assets/a.txt": "1" });
  assert.throws(() => collect(app), /assets\[0\] "Assets\/"：(大小写和磁盘上的 assets 不一致|找不到 Assets)/);
});

test("非 ASCII 文件名：资源名统一成 NFC，包里用 ASCII 名字，清单记下对应关系", (t) => {
  const nfd = "e\u0301te\u0301.png";
  const app = project(t, { assets: ["assets/"] }, {
    "assets/图标/标志.png": "logo", [`assets/${nfd}`]: "summer", "assets/a b.txt": "space", "assets/plain.txt": "plain",
  });
  const out = path.join(app, "out/moonbow_assets");
  sync(app, out);
  const manifest = JSON.parse(fs.readFileSync(path.join(out, "manifest.json"), "utf8"));
  assert.deepEqual(Object.keys(manifest.files).sort(), ["a b.txt", "plain.txt", "\u00e9t\u00e9.png", "图标/标志.png"].sort());
  for (const [name, content] of [["图标/标志.png", "logo"], ["\u00e9t\u00e9.png", "summer"], ["a b.txt", "space"]]) {
    assert.match(manifest.files[name], /^named\/[0-9a-f]{32}\.(png|txt)$/, name);
    assert.equal(fs.readFileSync(path.join(out, manifest.files[name]), "utf8"), content);
  }
  assert.equal(manifest.files["plain.txt"], "files/plain.txt");
});

test("各平台打包工具会改动或丢掉的名字换成安全的名字", () => {
  for (const name of ["_private/a.png", ".env", "a.tar.gz", "CVS/a", "x.scc", "aux.txt", "con", "trail.", "back~", "a%20b.txt", `${"长".repeat(80)}.txt`, `${"x".repeat(120)}.txt`]) {
    assert.match(storedPath(name), /^named\/[0-9a-f]{32}(\.(png|txt))?$/, name);
  }
  for (const name of ["logo.png", "2.0x/logo.png", "a-b_c.1.json", "console.txt", "auxiliary/a", "x"]) assert.equal(storedPath(name), `files/${name}`);
});

test("同步：清掉上次遗留的文件，内容没变的不重写，去掉声明后删掉整个目录", (t) => {
  const app = project(t, { assets: ["assets/"] }, { "assets/keep.txt": "keep", "assets/old/a.txt": "a", "assets/shape": "file" });
  const out = path.join(app, "_build/moonbow_assets");
  assert.equal(sync(app, out), out);
  assert.deepEqual(tree(out), ["files/keep.txt", "files/old/a.txt", "files/shape", "manifest.json"]);
  const past = new Date("2020-01-01T00:00:00Z");
  fs.utimesSync(path.join(out, "files/keep.txt"), past, past);

  fs.rmSync(path.join(app, "assets/old"), { recursive: true });
  // 文件变成同名目录
  fs.rmSync(path.join(app, "assets/shape"));
  put(app, "assets/shape/b.txt", "b");
  put(out, "files/stray.txt", "x");
  sync(app, out);
  assert.deepEqual(tree(out), ["files/keep.txt", "files/shape/b.txt", "manifest.json"]);
  assert.ok(!fs.existsSync(path.join(out, "files/old")));
  assert.equal(fs.statSync(path.join(out, "files/keep.txt")).mtimeMs, past.getTime());
  put(app, "assets/keep.txt", "next");
  sync(app, out);
  assert.equal(fs.readFileSync(path.join(out, "files/keep.txt"), "utf8"), "next");

  fs.writeFileSync(path.join(app, "moonbow.json"), "{}");
  assert.equal(sync(app, out), null);
  assert.ok(!fs.existsSync(out));
  // Web 的页面总要读清单
  sync(app, out, { always: true });
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(out, "manifest.json"), "utf8")), { version: 1, files: {}, fonts: [] });
});

test("同步：目录有变化时才更新 --touch 指定的文件，去掉声明也算变化", (t) => {
  const app = project(t, { assets: ["assets/"] }, { "assets/a.txt": "a", "lib.a": "x" });
  const out = path.join(app, "x/moonbow_assets");
  const past = new Date("2020-01-01T00:00:00Z");
  const touched = () => {
    fs.utimesSync(path.join(app, "lib.a"), past, past);
    execFileSync("node", [tool, "sync", "--touch", path.join(app, "lib.a"), app, out]);
    return fs.statSync(path.join(app, "lib.a")).mtimeMs !== past.getTime();
  };
  assert.equal(touched(), true);
  assert.equal(touched(), false);
  put(app, "assets/a.txt", "b");
  assert.equal(touched(), true);
  fs.rmSync(path.join(app, "assets/a.txt"));
  assert.equal(touched(), true);
  fs.writeFileSync(path.join(app, "moonbow.json"), "{}");
  assert.equal(touched(), true);
  assert.equal(touched(), false);
});

test("同步只动名叫 moonbow_assets 的目录", (t) => {
  const app = project(t, {}, { "assets/a.txt": "a" });
  assert.throws(() => sync(app, path.join(app, "assets")), /目标目录的名字应当是 moonbow_assets/);
  assert.ok(fs.existsSync(path.join(app, "assets/a.txt")));
});

test("命令行：sync 输出目标目录，没有声明时不输出；错误写到标准错误，退出码非零", (t) => {
  const app = project(t, { assets: ["assets/"] }, { "assets/a.txt": "a" });
  const out = path.join(app, "x/moonbow_assets");
  assert.equal(execFileSync("node", [tool, "sync", app, out], { encoding: "utf8" }), out + "\n");
  fs.writeFileSync(path.join(app, "moonbow.json"), '{"assets": ["nope", "gone"]}');
  const failed = spawnSync("node", [tool, "check", app], { encoding: "utf8" });
  assert.equal(failed.status, 1);
  assert.equal(failed.stdout, "");
  assert.equal(failed.stderr, '错误：moonbow.json 的 assets[0] "nope"：找不到 nope\n错误：moonbow.json 的 assets[1] "gone"：找不到 gone\n');
  fs.writeFileSync(path.join(app, "moonbow.json"), "{}");
  assert.equal(execFileSync("node", [tool, "sync", app, out], { encoding: "utf8" }), "");
});

test("macOS 应用包：带上可执行文件旁边的资源；没有时按当前目录的声明收集", { skip: process.platform !== "darwin" }, (t) => {
  const app = project(t, { assets: ["assets/"] }, { "assets/a.txt": "a" });
  const exe = path.join(app, "bin/main.exe");
  fs.mkdirSync(path.dirname(exe));
  fs.copyFileSync("/usr/bin/true", exe);
  const bundle = path.join(app, "Demo.app");
  const pack = () => execFileSync("sh", [path.join(root, "scripts/app/macos.sh"), exe, bundle], { cwd: app, stdio: "pipe" });
  const resources = path.join(bundle, "Contents/Resources/moonbow_assets");
  pack();
  assert.deepEqual(tree(resources), ["files/a.txt", "manifest.json"]);
  put(app, "bin/moonbow_assets/manifest.json", "built");
  pack();
  assert.deepEqual(tree(resources), ["manifest.json"]);
});
