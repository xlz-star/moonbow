// 让手机上的工作端能在线程里执行 MoonBit 代码（原理见 docs/worker.md）。
//
// MoonBit 的引用计数不是原子操作，两个线程不能碰同一个对象。这里在编译之前改写 moonc 生成的 C：
// 把会在运行中改变的全局变量变成线程局部变量，于是每个线程调用一次入口就得到一份自己的全局状态，
// 对象都从自己的全局变量和栈出发，不会和别的线程共用。代码和只读数据仍然只有一份。
//
// 用法（由 mobile-moon-cc.sh、ios-moon-cc.sh 代替编译器调用）：
//   node worker-cc.cjs <编译器> <编译参数，含 -c、-o 和一个 .c 文件>
//
// 只处理用到 `@worker.serve` 的应用和 MoonBit 运行时里有全局状态的文件，其他输入原样交给编译器。
// moonc 或运行时换了写法、出现没见过的可变全局变量时，构建报错，不会产出有数据竞争的程序。
"use strict";
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

const TLS = "_Thread_local ";
const IDENT = /[\w$]/;
// 局部变量的声明在变量名之前的部分
const DECLARATION = /^\s+(?!return\b)[\w$]+(\s+[\w$]+)*[\s*]+$/;

// `NAME[...]` 的右括号后面的位置。
function closeBracket(src, open) {
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    const c = src.charCodeAt(i);
    if (c === 91) depth++;
    else if (c === 93 && --depth === 0) return i + 1;
  }
  throw new Error("生成的 C 里括号不配对");
}

function skipSpace(src, i) {
  while (src.charCodeAt(i) <= 32) i++;
  return i;
}

const isAssign = (src, i) => src[i] === "=" && src[i + 1] !== "=";

/**
 * `name` 出现在 `start`..`end`（标识符的范围）这一处是不是只读：取下标的值、取长度、改引用计数（静态对象
 * 的引用计数不变），或者赋给一个同样只读的局部变量。看不出来的都算可能被改。
 */
function readOnlyUse(src, start, end) {
  const next = skipSpace(src, end);
  if (src[next] === "[") return !isAssign(src, skipSpace(src, closeBracket(src, next)));
  const before = src.slice(Math.max(0, start - 160), start);
  if (src[next] === ")") return /\b(Moonbit_array_length|moonbit_(incref|decref)\w*)\(\s*$/.test(before);
  const local = src[next] === ";" && before.match(/\n\s*(_M0L[\w$]+)\s*=\s*$/)?.[1];
  if (!local) return false;
  // 整个函数都要看：循环里，前面的语句也会在这次赋值之后执行
  const assigned = src.lastIndexOf(local, start);
  const close = src.indexOf("\n}", next);
  for (let at = src.lastIndexOf("\n}", start) + 1; (at = src.indexOf(local, at)) >= 0 && at < close; at += local.length) {
    if (at === assigned || IDENT.test(src[at - 1]) || IDENT.test(src[at + local.length])) continue;
    if (src[at + local.length] === ";" && DECLARATION.test(src.slice(src.lastIndexOf("\n", at) + 1, at))) continue;
    if (!readOnlyUse(src, at, at + local.length)) return false;
  }
  return true;
}

/** 应用用到了工作端：只有 `@worker.serve` 会引用这个函数。 */
const usesWorker = (src) => /\bgpui_worker_next\s*\(/.test(src);

/**
 * 改写 moonc 生成的 C。返回新的源码、线程局部变量的名字，以及有初值的全局变量。
 *
 * 全局变量有三种：
 * - 没有初值的 `static T NAME;`：在 `moonbit_init` 里赋值，全部变成线程局部。
 * - 有初值的 `static T NAME = ...;`：常量，只有在函数里被赋值的才变成线程局部。
 * - 静态对象 `static struct {...} NAME$object = {...};`：引用计数是负数，永远不变，可以共用。例外是
 *   顶层的标量 `FixedArray` 字面量，元素可以改；除非能看出只被读取，否则每个线程一份。
 */
function transform(src) {
  const edits = []; // [起点, 终点, 新内容]
  const uninit = new Map();
  const init = new Map(); // 名字 -> { start, end }
  const arrays = new Map(); // 名字（不含 $object）-> 起点
  const declaration = /^static (?!const\b|inline\b)([^;={(]*)([;={(])/gm;
  for (let m; (m = declaration.exec(src)); ) {
    const [, head, end] = m;
    const name = head.match(/([\w$]+)\s*(?:\[\d+\]\s*)?$/)?.[1];
    if (end === ";") {
      uninit.set(name, m.index);
    } else if (end === "=") {
      init.set(name, { start: m.index, end: src.indexOf(";", declaration.lastIndex) + 1 });
    } else if (end === "{") {
      const object = /static struct \{\s*int32_t rc;\s*uint32_t meta;\s*([^;]*?)\s*\bdata(?:\[(\d+)\])?;\s*\}\s*(const )?([\w$]+)\s*=/y;
      object.lastIndex = m.index;
      const o = object.exec(src);
      if (!o) {
        // 没有数据的枚举常量等，都声明成 const
        if (/^[^}]*\} const /.test(src.slice(m.index, m.index + 400))) continue;
        throw new Error(`没见过的静态对象：${src.slice(m.index, m.index + 160)}`);
      }
      const [, type, length, constant, object_name] = o;
      const scalar = !type.endsWith("*") && !/^moonbit_(string|bytes)_t$/.test(type) && !type.includes("const");
      if (!constant && length !== undefined && scalar && object_name.endsWith("$object")) {
        arrays.set(object_name.slice(0, -"$object".length), m.index);
      }
      declaration.lastIndex = object.lastIndex;
    } else if (src[declaration.lastIndex] === "*") {
      // 函数指针类型的全局变量
      const close = src.indexOf(")", declaration.lastIndex);
      const pointer = src.slice(declaration.lastIndex + 1, close).trim();
      const after = src.slice(close, src.indexOf("\n", close));
      if (!/^[\w$]+$/.test(pointer)) continue;
      if (after.trimEnd().endsWith(";") && !after.includes("=")) uninit.set(pointer, m.index);
      else throw new Error(`没见过的函数指针变量：${pointer}`);
    }
  }

  // 看每个名字怎么用：有没有被赋值，数组有没有可能被改。
  const assigned = new Set();
  const mutable = new Set();
  const embedded = new Set(); // 别的静态对象引用了它，说明类型不可变
  const token = /_M0[\w$]+/g;
  for (let m; (m = token.exec(src)); ) {
    let name = m[0];
    if (name.endsWith("$object")) {
      const owner = name.slice(0, -"$object".length);
      // `NAME = NAME$object.data` 之外的引用
      if (arrays.has(owner)) {
        const at = arrays.get(owner);
        const pointer = init.get(owner);
        const inside = (range) => range && m.index >= range.start && m.index < range.end;
        const own = src.slice(at, m.index).search(/\n\n/) < 0;
        if (!own && !inside(pointer)) embedded.add(owner);
      }
      continue;
    }
    const known = init.get(name);
    if (!known) continue;
    if (m.index >= known.start && m.index < known.end) continue;
    const next = skipSpace(src, token.lastIndex);
    if (isAssign(src, next)) assigned.add(name);
    if (!arrays.has(name) || mutable.has(name)) continue;
    if (!readOnlyUse(src, m.index, token.lastIndex)) mutable.add(name);
  }

  const names = new Set(uninit.keys());
  for (const start of uninit.values()) edits.push([start + 7, start + 7, TLS]);
  for (const name of assigned) {
    if (mutable.has(name)) throw new Error(`静态数组 ${name} 又被整体赋值`);
    names.add(name);
    edits.push([init.get(name).start + 7, init.get(name).start + 7, TLS]);
  }
  for (const name of mutable) {
    if (embedded.has(name)) continue;
    const start = arrays.get(name);
    const pointer = init.get(name);
    names.add(`${name}$object`);
    edits.push([start + 7, start + 7, TLS]);
    // 线程局部变量的地址不是常量，不能当初值，改成直接引用
    edits.push([pointer.start, pointer.end, `#define ${name} (${name}$object.data)`]);
  }

  // 入口：主线程照常初始化运行时并登记入口，工作线程只初始化自己的全局变量。
  const once = (text, replacement) => {
    const at = src.indexOf(text);
    if (at < 0 || src.indexOf(text, at + 1) >= 0) throw new Error(`生成的 C 里应该恰好有一处 ${text}`);
    edits.push([at, at + text.length, replacement]);
  };
  once("\n  moonbit_runtime_init(argc, argv);", "\n  if (gpui_worker_enter(main)) moonbit_runtime_init(argc, argv);");
  once("\n  moonbit_layout_table = moonbit_layout_table_data;",
    "\n  if (moonbit_layout_table != moonbit_layout_table_data) moonbit_layout_table = moonbit_layout_table_data;");
  once("\nint main(int argc, char** argv) {",
    "\nint32_t gpui_worker_enter(int (*entry)(int, char**));\n\nint main(int argc, char** argv) {");

  edits.sort((a, b) => a[0] - b[0]);
  const parts = [];
  let at = 0;
  for (const [start, end, text] of edits) {
    parts.push(src.slice(at, start), text);
    at = end;
  }
  parts.push(src.slice(at));
  return { source: parts.join(""), names, shared: init };
}

// 应用代码里的 moonbit_panic（越界、abort 等）改由 worker.c 处理：工作线程上只结束那个线程。
const PANIC = "#define moonbit_panic gpui_worker_panic\n";

/**
 * 应用的代码会直接用到的运行时文件里，哪些全局状态要改成线程局部（`local`，按源码里的写法），哪些可以
 * 共用（`shared`）：`moonbit_layout_table` 所有线程写同一个值，入口里只写一次；命令行参数只有主线程写；
 * 其余的只在整个进程中止时用。别的运行时文件属于 `moonbitlang/core/async` 的事件循环，工作端里不能用它。
 */
const RUNTIME = {
  // 循环引用回收的候选表和工作栈
  "runtime.c": {
    local: ["static struct {\n  root_list *root;", "static struct {\n  root_list *top;"],
    shared: /^(moonbit_layout_table|moonbit_empty_\w+_object)$/,
  },
  "env.c": { local: [], shared: /^__moonbit_internal_arg[cv]$/ },
  "backtrace.c": { local: [], shared: /^(moonbit__bt_level|moonbit_panic\.\w+)$/ },
};

/** 改写运行时的源码。写法对不上时，`strict` 为真报错，否则原样返回。 */
function transformRuntime(name, src, strict) {
  for (const text of RUNTIME[name]?.local ?? []) {
    if (src.split(text).length === 2) src = src.replace(text, () => text.replace("static ", `static ${TLS}`));
    else if (strict) throw new Error(`MoonBit 运行时的 ${name} 换了写法，找不到 ${JSON.stringify(text)}`);
  }
  return src;
}

/** 目标文件里可写、又不是线程局部的符号。 */
function writableSymbols(compiler, object) {
  const dir = path.dirname(compiler);
  const tool = ["llvm-nm", "nm"].map((name) => path.join(dir, name)).find((file) => fs.existsSync(file)) ?? "nm";
  // -m 是 Mach-O 的格式，带段名；ELF 用 posix 格式的类型字母（线程局部的 T/B 和普通的分不开，看段名）
  const magic = fs.readFileSync(object).subarray(0, 4);
  const elf = magic.toString("latin1") === "\x7fELF";
  const run = spawnSync(tool, elf ? ["--format=sysv", object] : ["-m", object], {
    encoding: "utf8", maxBuffer: 1 << 30,
  });
  if (run.status !== 0) throw new Error(`${tool} 读不了 ${object}：${run.stderr}`);
  const names = [];
  for (const line of run.stdout.split("\n")) {
    if (elf) {
      const cells = line.split("|").map((cell) => cell.trim());
      if (/^\.(data|bss)(\.(?!rel\.ro)|$)/.test(cells[6] ?? "") && /^(OBJECT|NOTYPE)$/.test(cells[3]) && cells[0]) {
        names.push(cells[0]);
      }
    } else if (/\(__DATA,__(data|bss|common)\)|\(common\)/.test(line)) {
      const name = line.trim().split(" ").pop().replace(/^_/, "");
      // 编译器自己的局部标号
      if (!/^(ltmp|l_|_MergedGlobals)/.test(name)) names.push(name);
    }
  }
  // 鸿蒙的编译器模拟线程局部变量，每个变量有一个共用的控制块 `__emutls_v.名字`
  return names.filter((name) => !/^__emutls_[vt]\.|^_*(asan|tsan)_/.test(name));
}

function compile(compiler, args) {
  const run = spawnSync(compiler, args, { stdio: "inherit" });
  if (run.error) throw run.error;
  if (run.status !== 0) process.exit(run.status ?? 1);
}

/** 用改写后的源码 `file` 编译 `source`。源码换了目录，照旧能找到原来同目录的头文件。 */
function compileAs(compiler, args, source, file, object) {
  const list = args.map((arg) => (arg === source ? file : arg));
  list[list.indexOf("-o") + 1] = object;
  compile(compiler, [`-I${path.dirname(source)}`, ...list]);
}

/** 确认运行时没有新出现的全局状态。运行时单独编译，和应用的先后不定，所以这里自己编译一份来看。 */
function checkRuntime(compiler, args, source, output) {
  const include = args.map((arg) => arg.replace(/^-I/, "")).find((dir) => fs.existsSync(path.join(dir, "moonbit.h")));
  const dir = path.join(include ?? "", "../lib/runtime");
  if (!include || !fs.existsSync(dir)) throw new Error("找不到 MoonBit 运行时的源码");
  for (const [name, { shared }] of Object.entries(RUNTIME)) {
    const file = `${output}.check-${name}`;
    const object = `${file}.o`;
    fs.writeFileSync(file, transformRuntime(name, fs.readFileSync(path.join(dir, name), "latin1"), true), "latin1");
    compileAs(compiler, [`-I${dir}`, ...args], source, file, object);
    const unknown = writableSymbols(compiler, object).filter((symbol) => !shared.test(symbol));
    fs.rmSync(file);
    fs.rmSync(object);
    if (unknown.length > 0) {
      throw new Error(`MoonBit 运行时的 ${name} 有没见过的全局状态 ${unknown.join("、")}，工作端和主线程会同时改它`);
    }
  }
}

function main([compiler, ...args]) {
  const source = args.find((arg) => arg.endsWith(".c"));
  const output = args[args.indexOf("-o") + 1];
  const src = fs.readFileSync(source, "latin1");
  const runtime = path.basename(source);
  if (/[\\/]lib[\\/]runtime[\\/][^\\/]+$/.test(source)) {
    const changed = transformRuntime(runtime, src, false);
    if (changed === src) {
      compile(compiler, args);
      return;
    }
    const file = `${output}.worker.c`;
    fs.writeFileSync(file, changed, "latin1");
    compileAs(compiler, args, source, file, output);
    return;
  }
  if (!usesWorker(src)) {
    compile(compiler, args);
    return;
  }
  checkRuntime(compiler, args, source, output);
  const { source: changed, names, shared } = transform(src);
  const file = source.replace(/\.c$/, ".worker.c");
  fs.writeFileSync(file, PANIC + changed, "latin1");
  compileAs(compiler, args, source, file, output);
  // 漏掉的变量会让两个线程共用同一个对象，宁可构建失败
  // 编译器会把一个结构体拆成几个变量，名字后面加 `.0`、`.1`
  const missed = writableSymbols(compiler, output)
    .map((symbol) => symbol.replace(/\.\d+$/, ""))
    .filter((name) => name.startsWith("_M0") && !name.endsWith("$object") && (names.has(name) || !shared.has(name)));
  if (missed.length > 0) throw new Error(`这些全局变量没有变成线程局部：${missed.slice(0, 5).join("、")}`);
}

module.exports = { transform, transformRuntime, usesWorker };

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    console.error(`错误：不能为工作端（@worker）处理生成的 C 代码。${error.message}。请更新 Moonbow，或者换回它支持的 MoonBit 版本`);
    process.exit(1);
  }
}
