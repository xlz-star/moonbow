// node --test scripts/test/*.test.cjs：Web 目标的构建脚本（着色器提取、静态服务器、脚本语法）。
const assert = require("node:assert/strict");
const { execFileSync, spawn } = require("node:child_process");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const root = path.join(__dirname, "../..");

test("着色器提取：WGSL 和 gpu/shaders.mbt 里的一致，所有入口函数都在，没有 MoonBit 的 #| 前缀", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "web-shaders-"));
  const out = path.join(dir, "shaders.wgsl");
  execFileSync("node", [path.join(root, "scripts/lib/web-shaders.cjs"), out]);
  const wgsl = fs.readFileSync(out, "utf8");
  for (const name of ["quad", "shadow", "sprite", "path_sprite", "poly_sprite", "image", "backdrop"]) {
    assert.match(wgsl, new RegExp(`fn vs_${name}\\(`), `缺少 vs_${name}`);
    assert.match(wgsl, new RegExp(`fn fs_${name}\\(`), `缺少 fs_${name}`);
  }
  assert.ok(!wgsl.includes("#|"));
  assert.match(wgsl, /^struct Globals \{/);
});

test("构建脚本语法正确", () => {
  for (const file of ["scripts/web.sh", "scripts/app/web.sh"]) {
    execFileSync("sh", ["-n", path.join(root, file)]);
  }
});

test("web.sh 拒绝不合法的包路径和动作", () => {
  const run = (...args) => {
    try {
      execFileSync("sh", [path.join(root, "scripts/web.sh"), ...args], { stdio: "pipe", env: { ...process.env, GPUI_APP_ROOT: root } });
      return "";
    } catch (error) {
      return String(error.stderr);
    }
  };
  assert.match(run("deploy", "examples/web_counter"), /用法/);
  assert.match(run("build", "../etc"), /相对模块根目录/);
  assert.match(run("build", "examples/nope"), /找不到/);
});

test("静态服务器：wasm 用 application/wasm，目录给 index.html，不允许跳出根目录", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "web-serve-"));
  fs.writeFileSync(path.join(dir, "index.html"), "<p>hi</p>");
  fs.writeFileSync(path.join(dir, "app.wasm"), Buffer.from([0, 0x61, 0x73, 0x6d]));
  const child = spawn("node", [path.join(root, "scripts/lib/web-serve.cjs"), dir, "0"]);
  try {
    const port = await new Promise((resolve, reject) => {
      child.stdout.on("data", (chunk) => {
        const match = /:(\d+)\//.exec(String(chunk));
        if (match) resolve(Number(match[1]));
      });
      child.on("error", reject);
    });
    const get = (url) =>
      new Promise((resolve, reject) => {
        http.get({ host: "127.0.0.1", port, path: url }, (res) => {
          const chunks = [];
          res.on("data", (c) => chunks.push(c));
          res.on("end", () => resolve({ status: res.statusCode, type: res.headers["content-type"], body: Buffer.concat(chunks).toString() }));
        }).on("error", reject);
      });
    assert.equal((await get("/app.wasm")).type, "application/wasm");
    const index = await get("/");
    assert.equal(index.status, 200);
    assert.equal(index.body, "<p>hi</p>");
    assert.equal((await get("/missing")).status, 404);
    assert.equal((await get("/..%2f..%2fetc/passwd")).status, 403);
  } finally {
    child.kill();
  }
});
