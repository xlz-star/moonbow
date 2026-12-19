// 由 build.js 在编译前调用：按 mb 传入的环境变量生成 appinfo/generated.mbt。
// 变量和取值见 README 的“打包与发布”一节。
const fs = require("fs");

const MODES = ["debug", "profile", "release"];

// MoonBit 字符串字面量：反斜杠、引号和控制字符转义，`\{` 不会被当成插值。
function literal(text) {
  let out = '"';
  for (const ch of text) {
    const code = ch.codePointAt(0);
    if (ch === "\\") out += "\\\\";
    else if (ch === '"') out += '\\"';
    else if (ch === "\n") out += "\\n";
    else if (ch === "\r") out += "\\r";
    else if (ch === "\t") out += "\\t";
    else if (code < 0x20 || code === 0x7f) out += `\\u{${code.toString(16)}}`;
    else out += ch;
  }
  return out + '"';
}

function readDefines(file) {
  if (!file) return {};
  const data = JSON.parse(fs.readFileSync(file, "utf8"));
  if (data === null || typeof data !== "object" || Array.isArray(data)) {
    throw new Error(`${file} 应当是 JSON 对象`);
  }
  for (const [key, value] of Object.entries(data)) {
    if (typeof value !== "string") throw new Error(`${file} 中 ${key} 的值不是字符串`);
  }
  return data;
}

function appinfoSource(env) {
  const mode = env.MOONBOW_BUILD_MODE || "debug";
  if (!MODES.includes(mode)) throw new Error(`MOONBOW_BUILD_MODE 只能是 debug、profile 或 release：${mode}`);
  const defines = readDefines(env.MOONBOW_DEFINES_FILE);
  const keys = Object.keys(defines).sort();
  const entries = keys.map((key) => `  (${literal(key)}, ${literal(defines[key])}),\n`).join("");
  const name = mode[0].toUpperCase() + mode.slice(1);
  return (
    "// 由 build.js 生成，不要编辑。\n\n" +
    `///|\nlet generated_mode : BuildMode = ${name}\n\n` +
    `///|\nlet generated_version : String = ${literal(env.MOONBOW_BUILD_NAME || "0.0.0")}\n\n` +
    `///|\nlet generated_build_number : String = ${literal(env.MOONBOW_BUILD_NUMBER || "0")}\n\n` +
    `///|\nlet generated_constants : Map[String, String] = Map([\n${entries}])\n`
  );
}

module.exports = { appinfoSource, literal };
