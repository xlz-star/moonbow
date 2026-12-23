// 从 gpu/shaders.mbt 提取 WGSL 着色器源码：Web 的 WebGPU 渲染器和原生后端共用同一份。
// 用法：node scripts/lib/web-shaders.cjs <输出文件>
const fs = require("fs");
const path = require("path");

const source = fs.readFileSync(path.join(__dirname, "../../gpu/shaders.mbt"), "utf8");
const lines = source.split("\n");
const start = lines.findIndex((line) => line.startsWith("let shaders_wgsl"));
if (start < 0) throw new Error("gpu/shaders.mbt 里找不到 shaders_wgsl");
const out = [];
for (let i = start + 1; i < lines.length; i++) {
  const match = lines[i].match(/^\s*#\|(.*)$/);
  if (match === null) {
    if (lines[i].trim() === "") continue;
    break;
  }
  out.push(match[1]);
}
const output = process.argv[2];
if (!output) throw new Error("用法：web-shaders.cjs <输出文件>");
fs.writeFileSync(output, out.join("\n") + "\n");
