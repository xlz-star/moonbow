"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { execFile } = require("node:child_process");
const { promisify } = require("node:util");
const execute = promisify(execFile);

// 只处理已知方法的第一个完整实参。用名称和字面量类型同时约束，避免改动 ID、
// 模式、表达式、命名参数和未确定数值类型的调用。
const textMethods = new Set([
  "child", "label", "note", "text", "styled_text", "title", "subtitle", "caption",
  "description", "placeholder", "tooltip", "hint", "ok_text", "cancel_text",
  "accessibility_label", "font_family",
]);
const floatMethods = new Set([
  "text_size", "line_height", "letter_spacing", "gap", "gap_x", "gap_y",
  "w", "h", "size", "min_w", "min_h", "max_w", "max_h", "w_relative", "h_relative",
  "p", "px", "py", "pt", "pb", "pl", "pr", "ps", "pe",
  "m", "mx", "my", "mt", "mb", "ml", "mr", "ms", "me",
  "top", "bottom", "left", "right", "left_relative", "right_relative",
  "border", "border_t", "border_b", "border_l", "border_r", "border_s", "border_e",
  "rounded", "rounded_l", "rounded_r", "rounded_s", "rounded_e",
  "opacity", "group_opacity", "backdrop_blur", "rotate", "scale",
]);

function argumentType(pkg, name) {
  if (pkg === "scene" && (name === "rgb" || name === "rgba")) return "uint";
  if (pkg && pkg !== "ui" && pkg !== "kit") return;
  if (textMethods.has(name)) return "text";
  if (pkg) return;
  if (floatMethods.has(name)) return "float";
  if (name === "font_weight") return "int";
}

const argumentsByType = {
  text: /\s*\(\s*("[^"\\\r\n]*")(?=\s*[,)])/y,
  float: /\s*\(\s*(-?\d(?:_?\d)*(?:\.\d(?:_?\d)*(?:[eE][+-]?\d+)?|[eE][+-]?\d+))(?=\s*[,)])/y,
  int: /\s*\(\s*(-?\d(?:_?\d)*)(?=\s*[,)])/y,
  uint: /\s*\(\s*((?:0x[\da-fA-F](?:_?[\da-fA-F])*|\d(?:_?\d)*)U)(?=\s*[,)])/y,
};

function decode(type, literal) {
  if (type === "text") return literal.slice(1, -1);
  const number = Number(literal.replace(/_|U$/g, ""));
  if (type === "uint" && number > 0xffffffff) return;
  if (type === "int" && (number < -0x80000000 || number > 0x7fffffff)) return;
  if (type === "float" && !Number.isFinite(Math.fround(number))) return;
  return number;
}

// 词法扫描只返回作用域、函数声明和调用所需的记号。字符串插值可以嵌套
// 字符串、注释和代码块，不能简单地找到下一个双引号就恢复扫描。
function scanner(start) {
  const tokens = /\/\/[^\r\n]*|[#$]\|[^\r\n]*|\/\*|"|'(?:\\(?:u\{[\da-fA-F]+\}|u[\da-fA-F]{4}|x[\da-fA-F]{2}|.)|[^'\\\r\n])'|[{}()[\]=]|\bfn\b|@ui\.Window::set_root\b|(?:@(\w+))?\.([a-z_]\w*)(?=\s*\()/gu;
  tokens.lastIndex = start;
  return tokens;
}

function nextToken(source, tokens) {
  let token;
  while ((token = tokens.exec(source))) {
    if (token[0] === '"') {
      let i = tokens.lastIndex;
      while (i < source.length) {
        const ch = source[i++];
        if (ch === '"') break;
        if (ch === "\\") {
          if (source[i++] === "{") {
            const close = closingBrace(source, i);
            if (close < 0) return;
            i = close + 1;
          }
        }
      }
      tokens.lastIndex = i;
    } else if (token[0] === "/*") {
      const comments = /\/\*|\*\//g;
      comments.lastIndex = tokens.lastIndex;
      let depth = 1;
      while (depth) {
        const next = comments.exec(source);
        if (!next) return;
        depth += next[0] === "/*" ? 1 : -1;
      }
      tokens.lastIndex = comments.lastIndex;
    } else {
      return token;
    }
  }
}

function closingBrace(source, start) {
  const tokens = scanner(start);
  let depth = 1;
  let token;
  while ((token = nextToken(source, tokens))) {
    if (token[0] === "{") depth++;
    if (token[0] === "}" && --depth === 0) return token.index;
  }
  return -1;
}

const liveHeader = /fn[ \t]+([a-z_]\w*)\s*\(([^()]*)\)\s*->\s*(Json|String|Int32|Int|Bool|Double|Array\s*\[\s*String\s*\])\s*\{/y;
const functionHeader = /\s*(?:\[|(?!init\b)[A-Za-z_])/y;

// 带参数的组件把首参作为当前状态。执行失败时原样返回它，避免清空实体。
function parameters(source, type) {
  if (!source.trim()) return ["String", "Json", "Array[String]"].includes(type) ? [] : null;
  const params = [];
  for (const part of source.trim().replace(/,$/, "").split(",")) {
    const m = /^\s*([a-z_]\w*)\s*:\s*(Json|String|Int32|Int|Bool|Double|Array\s*\[\s*String\s*\])\s*$/.exec(part);
    if (!m) return null;
    params.push({ name: m[1], type: m[2].replace(/\s/g, "") });
  }
  return params[0].type === type ? params : null;
}

// JS is a fast path only for closed expressions. Unknown identifiers, method
// calls and captures stay in the native module with the rest of the render tree.
function closedExpression(body, params) {
  if (/\\\{|[#$]\||\/\*|\/\/|@|\b(?:fn|async|try|raise)\b/.test(body)) return false;
  const code = body.replace(/"(?:[^"\\]|\\.)*"/g, '""');
  if (!params.length) return !/[^\s"[\],{}:0-9.+-]/.test(code);
  if (params.some(p => p.type === 'Json' || p.type === 'Array[String]')) return false;
  const allowed = new Set(['if', 'else', 'true', 'false', 'let', 'mut', 'while', 'return', 'abort', ...params.map(p => p.name)]);
  for (const [, local] of code.matchAll(/\blet\s+(?:mut\s+)?([a-z_]\w*)/g)) allowed.add(local);
  return !/\.\s*[a-z_]|\b(?!abort\b|if\b|while\b)\w+\s*\(/i.test(code) &&
    (code.match(/\b[a-z_]\w*/gi) || []).every(word => allowed.has(word));
}

// Preserve all type, storage, startup and FFI declarations. Implementations
// may span many lines and contain nested functions, patterns and interpolation.
function declarations(source) {
  const tokens = scanner(0);
  const parts = [];
  let token, depth = 0, fn = -1, cursor = 0;
  while ((token = nextToken(source, tokens))) {
    const word = token[0];
    if (word === 'fn' && !depth) fn = token.index;
    else if (word === '=' && !depth) fn = -1;
    else if (word === '{' && !depth && fn !== -1) {
      const signature = source.slice(fn, token.index);
      const close = closingBrace(source, tokens.lastIndex);
      if (close < 0) throw Error('函数缺少结束大括号');
      if (!/^fn\s+(?:main|init|mount)\b/.test(signature)) {
        // A private helper may be introduced or removed by a Render edit.
        const start = /^fn\s+[a-z_]\w*\s*\(/.test(signature) &&
          !source.slice(source.lastIndexOf('\n', fn - 1) + 1, fn).trim() ? fn : token.index;
        parts.push(source.slice(cursor, start));
        cursor = close + 1;
      }
      tokens.lastIndex = close + 1;
      fn = -1;
    } else if (['{', '(', '['].includes(word)) depth++;
    else if (['}', ')', ']'].includes(word)) depth--;
  }
  parts.push(source.slice(cursor));
  return parts.join('').replace(/^\s*\/\/\/\|\s*$/gm, '').replace(/\n\s*\n/g, '\n').trim();
}

function nativeBody(type, key, params) {
  if (params.length) {
    const args = params.map(p => jsonResult(p.type, p.name));
    return ` @mbwatch.invoke("${key}", [${args.join(", ")}], ${params[0].name}) `;
  }
  if (type === "String") return ` @mbwatch.text("${key}") `;
  if (type === "Json") return ` @mbwatch.value("${key}") `;
  return `
  match @mbwatch.value("${key}") {
    Array(items) => items.filter_map(item => {
      match item {
        String(text) => Some(text)
        _ => None
      }
    })
    _ => []
  }
`;
}

function jsonResult(type, call) {
  if (type === "String") return `Json::string(${call})`;
  if (type === "Json") return call;
  if (type === "Int" || type === "Int32") return `Json::number(${call}.to_double())`;
  if (type === "Double") return `Json::number(${call})`;
  if (type === "Bool") return `Json::boolean(${call})`;
  return `Json::array(${call}.map(item => Json::string(item)))`;
}

function transform(file, source, keys) {
  const values = {};
  const components = [];
  const tokens = scanner(0);
  const pieces = [];
  let cursor = 0;
  let depth = 0;
  let header = false;
  let body = false;
  let ordinal = 0;
  const roots = [];
  let id;

  // 文件标识也用作临时包名。路径和源码中的用户文本都不会拼进生成的标识符。
  function fileId() {
    if (id) return id;
    const relative = path.normalize(file).split(path.sep).join("/");
    id = "f" + createHash("sha256").update(relative).digest("hex").slice(0, 24);
    return id;
  }

  function replace(start, end, replacement) {
    pieces.push(source.slice(cursor, start), replacement);
    cursor = end;
  }

  let token;
  while ((token = nextToken(source, tokens))) {
    const [word, pkg, method] = token;
    if (!depth && word === "fn") {
      functionHeader.lastIndex = tokens.lastIndex;
      header = functionHeader.test(source);
      liveHeader.lastIndex = token.index;
      const live = liveHeader.exec(source);
      const before = source.slice(source.lastIndexOf("\n", token.index - 1) + 1, token.index).trim();
      if (!live || (before && before !== 'pub')) continue;
      const name = live[1];
      const type = live[3].replace(/\s/g, "");
      const params = parameters(live[2], type);
      if (!params) continue;
      const start = liveHeader.lastIndex;
      const close = closingBrace(source, start);
      if (close < 0) throw new Error(`${file} 中的实时组件 ${name} 缺少结束大括号`);
      if (!closedExpression(source.slice(start, close), params)) continue;
      const key = `${fileId()}.live.${name}`;
      if (keys && !keys.has(key)) continue;
      components.push({ file, id, key, name, type, params, body: source.slice(start, close) });
      replace(start, close, nativeBody(type, key, params));
      tokens.lastIndex = close + 1;
      header = false;
    } else if (!depth && word === "=") {
      header = false;
    } else if (word === "@ui.Window::set_root") {
      replace(token.index, tokens.lastIndex, "@mbwatch.set_root");
    } else if (method === 'set_root' && !pkg) {
      // Wrap only the argument. Keep the receiver, nested calls, comments and
      // optional trailing comma intact, including a multi-line mount.
      const open = source.indexOf('(', tokens.lastIndex);
      replace(open + 1, open + 1, '@mbwatch.root(');
      roots.push(depth + 1);
    } else if (word === "{" || word === "(" || word === "[") {
      if (!depth && word === "{") {
        body = header;
        header = false;
      }
      depth++;
    } else if (word === "}" || word === ")" || word === "]") {
      if (word === ')' && roots.at(-1) === depth) {
        roots.pop();
        replace(token.index, token.index, ')');
      }
      if (--depth === 0) body = false;
    } else if (body && method) {
      const type = argumentType(pkg, method);
      if (!type) continue;
      const pattern = argumentsByType[type];
      pattern.lastIndex = tokens.lastIndex;
      const match = pattern.exec(source);
      if (!match) continue;
      const value = decode(type, match[1]);
      if (value === undefined) continue;
      const key = `${fileId()}.${type}.${ordinal++}`;
      values[key] = value;
      replace(pattern.lastIndex - match[1].length, pattern.lastIndex, `@mbwatch.${type}("${key}")`);
    }
  }
  if (cursor) {
    pieces.push(source.slice(cursor));
    source = pieces.join("");
  }
  return { source, values, components };
}

function writeChanged(dir, name, content) {
  const target = path.join(dir, name);
  if (!fs.existsSync(target) || fs.readFileSync(target, "utf8") !== content) {
    fs.writeFileSync(target, content);
  }
}

async function run(dir, groups, stage, program, args, timeout) {
  try {
    const result = await execute(program, args, {
      cwd: dir, timeout, killSignal: "SIGKILL", maxBuffer: 8 * 1024 * 1024,
    });
    return result.stdout;
  } catch (error) {
    const detail = error.killed && error.signal === "SIGKILL"
      ? `超过 ${timeout / 1000} 秒，已终止`
      : (error.stderr || error.message).trim();
    let origins = "";
    for (const [id, group] of groups) {
      if (groups.size === 1 || detail.includes(id)) {
        origins += `${group[0].file} (${group.map(c => c.name).join(", ")})\n`;
      }
    }
    throw new Error(`${origins}实时组件 ${stage}失败\n${detail}`, { cause: error });
  }
}

async function compile(components, dir) {
  if (!components.length) return "";
  const groups = new Map();
  for (const component of components) {
    if (!groups.has(component.id)) groups.set(component.id, []);
    groups.get(component.id).push(component);
  }

  // 每个来源文件单独成包，保留同文件调用关系，允许跨文件重名。只重写发生
  // 变化的文件，复用该目录的 MoonBit 增量构建缓存。
  fs.mkdirSync(dir, { recursive: true });
  writeChanged(dir, "moon.mod", 'name = "local/mbwatch"\n');
  const imports = [];
  const entries = [];
  const handlers = [];
  for (const [id, group] of groups) {
    const subdir = path.join(dir, id);
    fs.mkdirSync(subdir, { recursive: true });
    imports.push(`  "local/mbwatch/${id}",`);
    const functions = [];
    for (const { key, name, type, params, body } of group) {
      const signature = params.map(p => `${p.name} : ${p.type}`).join(", ");
      functions.push(`pub fn ${name}(${signature}) -> ${type} {${body}}\n`);
      const args = params.map((_, i) => `(try! @json.from_json(args[${i}]))`).join(", ");
      const result = jsonResult(type, `@${id}.${name}(${args})`);
      if (params.length) {
        handlers.push(`  register("${key}", raw => {
    guard (try! @json.parse(raw)) is Array(args) else { abort("Invalid event") }
    ${result}.stringify()
  })`);
      } else entries.push(`    "${key}": ${result},`);
    }
    const source = functions.join("\n");
    writeChanged(subdir, "moon.pkg", source.includes("@json.") ? 'import { "moonbitlang/core/json", }\n' : "");
    writeChanged(subdir, "live.mbt", source);
  }
  if (handlers.length) imports.push('  "moonbitlang/core/json",');
  writeChanged(dir, "moon.pkg", `import {\n${imports.join("\n")}\n}\npkgtype(kind: "executable")\n`);
  const register = handlers.length ? `extern "js" fn register(key : String, handler : (String) -> String) -> Unit =
  #| (key, handler) => { globalThis.__moonbow[key] = handler }
` : "";
  const values = entries.length ? `{\n${entries.join("\n")}\n  }` : "Json::object(Map([]))";
  writeChanged(dir, "main.mbt", `${register}
extern "js" fn publish(value : String) -> Unit =
  #| value => { globalThis.__moonbow.values = value }

fn main {
${handlers.join("\n")}
  let values : Json = ${values}
  publish(values.stringify())
}
`);

  const build = await run(dir, groups, "MoonBit 编译", "moon", [
    "run", "--target", "js", "--quiet", "--build-only", ".",
  ], 30000);
  const artifact = JSON.parse(build).artifacts_path?.[0];
  if (!artifact) throw new Error("实时组件编译未返回 JavaScript 产物路径");
  const init = "globalThis.__moonbow = Object.create(null);";
  // 预检使用独立进程，避免组件中的死循环阻塞文件监听。
  const output = await run(dir, groups, "JavaScript 执行", process.execPath, [
    "-e", `${init} require(process.argv[1]); JSON.parse(globalThis.__moonbow.values)`, artifact,
  ], 3000);
  if (output) throw new Error("实时组件必须是无额外输出的纯函数");
  return `${init}\n${fs.readFileSync(artifact, "utf8")}\nglobalThis.__moonbow.values`;
}

module.exports = { transform, compile, declarations };
