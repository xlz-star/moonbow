// node --test scripts/test/*.test.cjs：桌面应用的配置校验和打包。
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const zlib = require("node:zlib");

const { bundle, readConfig, sdlFromLdd, versionInfo } = require("../lib/desktop.cjs");
const { analyze } = require("../lib/analyze-size.cjs");

// 单色 PNG
function png(width, height = width) {
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(zlib.crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(width, 0);
  head.writeUInt32BE(height, 4);
  head.set([8, 2], 8);
  const rows = Buffer.alloc((width * 3 + 1) * height, 0x80);
  for (let y = 0; y < height; y++) rows[y * (width * 3 + 1)] = 0;
  return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", head), chunk("IDAT", zlib.deflateSync(rows)), chunk("IEND", Buffer.alloc(0))]);
}

function project(t, desktop, files = {}) {
  const app = fs.mkdtempSync(path.join(os.tmpdir(), "moonbow desktop-"));
  t.after(() => fs.rmSync(app, { recursive: true, force: true }));
  configure(app, desktop);
  for (const [name, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(app, name)), { recursive: true });
    fs.writeFileSync(path.join(app, name), content);
  }
  return app;
}

function configure(app, desktop) {
  fs.writeFileSync(path.join(app, "moonbow.json"), JSON.stringify({ assets: ["data/"], desktop }));
}

test("桌面配置：都能省略；名字、标识、图标不合法时全部列出来", (t) => {
  const app = project(t, undefined, { "icon.png": png(256), "wide.png": png(512, 256), "small.png": png(64), "fake.png": "不是图片" });
  assert.deepEqual(readConfig(app), { name: undefined, id: undefined, icon: undefined });
  configure(app, { name: "记事本 & 笔记", id: "com.example.my-notes", icon: "icon.png" });
  assert.deepEqual(readConfig(app), { name: "记事本 & 笔记", id: "com.example.my-notes", icon: path.join(app, "icon.png") });
  const reject = (desktop, ...patterns) => {
    configure(app, desktop);
    assert.throws(() => readConfig(app), (error) => patterns.every((pattern) => pattern.test(error.message)), JSON.stringify(desktop));
  };
  for (const name of ["", " ", "a/b", "a:b", ".hidden", "点.", " x", "x ", 1]) reject({ name }, /desktop\.name/);
  for (const id of ["notes", "com.my_app", "com..x", "1com.x", "com.x.", 1]) reject({ id }, /desktop\.id/);
  reject({ icon: "none.png" }, /找不到文件 none\.png/);
  reject({ icon: "fake.png" }, /应当是 PNG/);
  reject({ icon: "wide.png" }, /正方形.*512×256/);
  reject({ icon: "small.png" }, /至少 256.*64×64/);
  reject({ title: "x", id: "x", name: "" }, /未知字段 title/, /desktop\.id/, /desktop\.name/);
  reject([], /应当是对象/);
});

// 按 VERSIONINFO 的规则读回来：{ 名字: 值或子块 }
function readBlock(data, at = 0) {
  const align = (n) => (n + 3) & ~3;
  const [length, valueLength, isText] = [0, 2, 4].map((offset) => data.readUInt16LE(at + offset));
  let end = at + 6;
  while (data.readUInt16LE(end)) end += 2;
  const key = data.toString("utf16le", at + 6, end);
  let next = align(end + 2);
  const bytes = isText ? valueLength * 2 : valueLength;
  const value = data.subarray(next, next + bytes);
  next = align(next + bytes);
  const children = {};
  while (next < at + length) {
    const child = readBlock(data, next);
    children[child.key] = child;
    next = align(next + child.length);
  }
  return { key, length, value: isText ? value.toString("utf16le").replace(/\0$/, "") : value, children };
}

test("Windows 版本信息：块的长度和对齐正确，超过 16 位的构建号只留在文字里", () => {
  const read = (number) => {
    const data = versionInfo({ display: "记事本", name: "notes", version: "1.2.3", number });
    const root = readBlock(data);
    assert.equal(root.length, data.length);
    const strings = root.children.StringFileInfo.children["040904b0"].children;
    const part = (at) => root.value.readUInt16LE(at);
    return { strings, version: [part(10), part(8), part(14), part(12)], translation: root.children.VarFileInfo.children.Translation.value };
  };
  const { strings, version, translation } = read("42");
  assert.deepEqual(version, [1, 2, 3, 42]);
  assert.equal(strings.FileDescription.value, "记事本");
  assert.equal(strings.FileVersion.value, "1.2.3+42");
  assert.equal(strings.OriginalFilename.value, "notes.exe");
  assert.equal(translation.toString("hex"), "0904b004");
  const big = read("2026122501");
  assert.deepEqual(big.version, [1, 2, 3, 0]);
  assert.equal(big.strings.FileVersion.value, "1.2.3+2026122501");
});

test("Linux 依赖：从 ldd 的输出里取 SDL3 的路径，路径可以有空格", () => {
  const output = (line) => `\tlinux-vdso.so.1 (0x00007ffd3c5f2000)\n\tlibm.so.6 => /usr/lib/libm.so.6 (0x00007f0e51a00000)\n${line}\tlibc.so.6 => /usr/lib/libc.so.6 (0x00007f0e51400000)\n`;
  assert.deepEqual(sdlFromLdd(output("\tlibSDL3.so.0 => /usr/lib/libSDL3.so.0 (0x00007f0e51600000)\n")), ["libSDL3.so.0", "/usr/lib/libSDL3.so.0"]);
  assert.deepEqual(sdlFromLdd(output("\tlibSDL3.so.0 => /opt/my libs/libSDL3.so.0 (0x00007f0e51600000)\n")), ["libSDL3.so.0", "/opt/my libs/libSDL3.so.0"]);
  assert.deepEqual(sdlFromLdd(output("\tlibSDL3.so.0 => not found\n")), ["libSDL3.so.0", "not found"]);
  assert.equal(sdlFromLdd(output("")), undefined);
});

test("macOS 打包：名字、版本、最低系统、图标和资源写对，改名后旧的清掉，体积能分析", { skip: process.platform !== "darwin" }, (t) => {
  const app = project(t, { name: "记事本 & 笔记", id: "com.example.notes", icon: "icon.png" }, { "icon.png": png(512), "data/a.txt": "a", "main.c": "int main(void) { return 7; }" });
  const exe = path.join(app, "main.exe");
  execFileSync("cc", ["-mmacosx-version-min=12.3", "-o", exe, path.join(app, "main.c"), `-Wl,-map,${path.join(app, "main.map")}`]);
  const artifacts = path.join(app, "_build/moonbow/desktop/release/artifacts.txt");
  fs.mkdirSync(path.dirname(artifacts), { recursive: true });
  Object.assign(process.env, { MOONBOW_BUILD_MODE: "release", MOONBOW_BUILD_NAME: "1.2.3", MOONBOW_BUILD_NUMBER: "42" });
  const out = path.join(app, "_build/macos/release");

  const target = bundle(app, exe, "notes", artifacts);
  assert.equal(target, path.join(out, "记事本 & 笔记.app"));
  assert.equal(fs.readFileSync(artifacts, "utf8"), `${target}\n`);
  const plist = JSON.parse(execFileSync("plutil", ["-convert", "json", "-o", "-", path.join(target, "Contents/Info.plist")]));
  for (const [key, value] of Object.entries({
    CFBundleDisplayName: "记事本 & 笔记", CFBundleIdentifier: "com.example.notes", CFBundleExecutable: "notes",
    CFBundleShortVersionString: "1.2.3", CFBundleVersion: "42", LSMinimumSystemVersion: "12.3", CFBundleIconFile: "AppIcon",
  })) assert.equal(plist[key], value, key);
  assert.equal(fs.readFileSync(path.join(target, "Contents/Resources/AppIcon.icns")).toString("latin1", 0, 4), "icns");
  assert.equal(fs.readFileSync(path.join(target, "Contents/Resources/moonbow_assets/files/data/a.txt"), "utf8"), "a");
  assert.throws(() => execFileSync(path.join(target, "Contents/MacOS/notes")), (error) => error.status === 7);
  const { tree } = analyze("macos", app, target);
  const binary = tree.children[0].children.find((node) => node.n === "MacOS").children[0];
  assert.equal(binary.value, fs.statSync(path.join(target, "Contents/MacOS/notes")).size);
  assert.equal(binary.children.reduce((sum, node) => sum + node.value, 0), binary.value);

  configure(app, { id: "com.example.notes" });
  bundle(app, exe, "notes", artifacts);
  assert.deepEqual(fs.readdirSync(out), ["notes.app"]);
  assert.deepEqual(fs.readdirSync(path.dirname(artifacts)), ["artifacts.txt"]);

  // 输出根目录：相对路径按应用根目录解析，清单里写最终路径
  process.env.MOONBOW_OUTPUT_DIR = "dist-out";
  const relative = bundle(app, exe, "notes", artifacts);
  assert.equal(relative, path.join(app, "dist-out/macos/release/notes.app"));
  assert.equal(fs.readFileSync(artifacts, "utf8"), `${relative}\n`);
  assert.ok(fs.existsSync(path.join(relative, "Contents/Info.plist")));
  const absoluteRoot = path.join(app, "abs out");
  process.env.MOONBOW_OUTPUT_DIR = absoluteRoot;
  const absolute = bundle(app, exe, "notes", artifacts);
  assert.equal(absolute, path.join(absoluteRoot, "macos/release/notes.app"));
  assert.ok(fs.existsSync(path.join(absolute, "Contents/Info.plist")));
  delete process.env.MOONBOW_OUTPUT_DIR;
});
