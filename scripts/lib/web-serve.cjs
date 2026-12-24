// 本地静态文件服务器，只给 `scripts/web.sh serve` 用。wasm 要有 application/wasm 的
// MIME 类型才能流式编译；缓存一律关掉，改完重新构建后刷新即可。
// 用法：node scripts/lib/web-serve.cjs <目录> [端口，0 为随机]
// MOONBOW_WEB_ISOLATED=1 时开启跨源隔离，@worker 的处理函数才看得到取消（见 docs/worker.md）。
const http = require("http");
const fs = require("fs");
const path = require("path");

const root = path.resolve(process.argv[2] || ".");
const port = Number(process.argv[3] || 8000);
const isolation = process.env.MOONBOW_WEB_ISOLATED === "1"
  ? { "cross-origin-opener-policy": "same-origin", "cross-origin-embedder-policy": "require-corp" }
  : {};
const types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".json": "application/json",
  ".wgsl": "text/plain; charset=utf-8",
  ".ttf": "font/ttf",
  ".otf": "font/otf",
  ".txt": "text/plain; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".svg": "image/svg+xml",
};

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://localhost");
  let file = path.join(root, decodeURIComponent(url.pathname));
  if (!file.startsWith(root)) {
    res.writeHead(403).end();
    return;
  }
  if (fs.existsSync(file) && fs.statSync(file).isDirectory()) file = path.join(file, "index.html");
  fs.readFile(file, (error, data) => {
    if (error) {
      res.writeHead(404, { "content-type": "text/plain" }).end("not found");
      return;
    }
    res.writeHead(200, {
      "content-type": types[path.extname(file)] || "application/octet-stream",
      "cache-control": "no-store",
      ...isolation,
    });
    res.end(data);
  });
});
server.listen(port, "127.0.0.1", () => {
  console.log(`Moonbow Web：http://127.0.0.1:${server.address().port}/`);
});
