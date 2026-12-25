// mb build --analyze-size：列出产物里每个文件占多大，再把应用的二进制按 MoonBit 包和 C 目标文件展开。
//
//   node analyze-size.cjs <类型> <中间文件目录> <产物> [和桌面程序一起分发的目录...]
//
// 类型是 apk、aab、hap、ios、macos、linux 或 windows。中间文件目录里的 <ABI>.map（桌面是 main.map，
// iOS 是 <可执行文件>.map）由链接器写出，结果 <类型>-code-size-analysis.json 也放在那里，格式和 Flutter 的
// 相同，可以用 `dart devtools --appSizeBase=<文件>` 打开。
//
// 大小按产物里那个文件的字节算：先从文件头取每个段的大小，再用 map 把段里的地址分给符号和目标文件，
// 剩下的归到 [文件头和对齐] 等方括号里的几项，所以各项相加一定等于文件大小。
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");

const WIDTH = 80;
// 小于它的文件不在终端里列出，JSON 里仍然有
const MIN_SHOWN = 1000;
const MAX_OWNERS = 20;
const LIBRARY = "libmoonbow.so";

function fail(message) {
  throw new Error(message);
}

// ---- 文件格式 ----

// ZIP 的中央目录。大小只看它：流式写出的本地文件头里可能是 0。
function readZip(buffer) {
  let end = buffer.length - 22;
  while (end >= 0 && buffer.readUInt32LE(end) !== 0x06054b50) end--;
  if (end < 0) fail("不是 ZIP 文件");
  const entries = [];
  let at = buffer.readUInt32LE(end + 16);
  for (let i = buffer.readUInt16LE(end + 10); i > 0; i--) {
    if (buffer.readUInt32LE(at) !== 0x02014b50) fail("ZIP 的中央目录损坏");
    const method = buffer.readUInt16LE(at + 10);
    const compressed = buffer.readUInt32LE(at + 20);
    const nameLength = buffer.readUInt16LE(at + 28);
    const header = buffer.readUInt32LE(at + 42);
    const name = buffer.toString("utf8", at + 46, at + 46 + nameLength);
    if (!name.endsWith("/")) {
      entries.push({
        path: name,
        size: compressed,
        read() {
          const start = header + 30 + buffer.readUInt16LE(header + 26) + buffer.readUInt16LE(header + 28);
          const data = buffer.subarray(start, start + compressed);
          return method === 0 ? data : zlib.inflateRawSync(data);
        },
      });
    }
    at += 46 + nameLength + buffer.readUInt16LE(at + 30) + buffer.readUInt16LE(at + 32);
  }
  return entries;
}

function text(buffer, start, limit = buffer.length) {
  let end = start;
  while (end < limit && buffer[end] !== 0) end++;
  return buffer.toString("utf8", start, end);
}

// 各格式都读成 { total, sections, symbols }。段的 size 是在文件里占的字节数，不占文件的段（.bss）不列；
// addr 是运行时地址，不映射到内存的段没有 addr。
function readElf(buffer) {
  if (buffer[4] !== 2 || buffer[5] !== 1) fail("只支持 64 位小端 ELF");
  const number = (at) => Number(buffer.readBigUInt64LE(at));
  const table = number(40);
  const entry = buffer.readUInt16LE(58);
  const count = buffer.readUInt16LE(60);
  const header = (i) => {
    const at = table + i * entry;
    return {
      nameAt: buffer.readUInt32LE(at), type: buffer.readUInt32LE(at + 4), flags: number(at + 8),
      addr: number(at + 16), offset: number(at + 24), size: number(at + 32), link: buffer.readUInt32LE(at + 40),
    };
  };
  const headers = Array.from({ length: count }, (_, i) => header(i));
  const names = headers[buffer.readUInt16LE(62)].offset;
  const sections = [];
  const symbols = [];
  for (const h of headers) {
    // 0 是空表项，8 是 SHT_NOBITS
    if (h.type === 0 || h.type === 8) continue;
    sections.push({ name: text(buffer, names + h.nameAt), size: h.size, addr: h.flags & 2 ? h.addr : undefined });
    if (h.type !== 2) continue;
    const strings = headers[h.link].offset;
    for (let at = h.offset; at < h.offset + h.size; at += 24) {
      const size = number(at + 16);
      // 函数和数据
      if (size > 0 && [1, 2].includes(buffer[at + 4] & 15)) {
        symbols.push({ addr: number(at + 8), size, name: text(buffer, strings + buffer.readUInt32LE(at)) });
      }
    }
  }
  return { total: buffer.length, sections, symbols };
}

function readMachO(buffer) {
  if (buffer.readUInt32LE(0) !== 0xfeedfacf) fail("只支持单一架构的 64 位 Mach-O");
  const number = (at) => Number(buffer.readBigUInt64LE(at));
  const sections = [];
  let linkedit = 0;
  let at = 32;
  for (let i = buffer.readUInt32LE(16); i > 0; i--) {
    const command = buffer.readUInt32LE(at) & 0x7fffffff;
    if (command === 0x19) {
      const segment = text(buffer, at + 8, at + 24);
      if (segment === "__LINKEDIT") linkedit += number(at + 48);
      for (let s = at + 72, n = buffer.readUInt32LE(at + 64); n > 0; n--, s += 80) {
        const type = buffer.readUInt32LE(s + 64) & 0xff;
        // S_ZEROFILL、S_GB_ZEROFILL、S_THREAD_LOCAL_ZEROFILL 不占文件
        if ([0x1, 0xc, 0x12].includes(type)) continue;
        sections.push({ name: `${segment},${text(buffer, s, s + 16)}`, size: number(s + 40), addr: number(s + 32) });
      }
    } else if (command === 0x2) {
      const size = buffer.readUInt32LE(at + 12) * 16 + buffer.readUInt32LE(at + 20);
      sections.push({ name: "__LINKEDIT,symtab", size });
      linkedit -= size;
    } else if (command === 0x1d) {
      const size = buffer.readUInt32LE(at + 12);
      sections.push({ name: "__LINKEDIT,signature", size });
      linkedit -= size;
    }
    at += buffer.readUInt32LE(at + 4);
  }
  sections.push({ name: "__LINKEDIT", size: linkedit });
  return { total: buffer.length, sections, symbols: [] };
}

function readPe(buffer) {
  const header = buffer.readUInt32LE(0x3c);
  const optional = header + 24;
  if (buffer.readUInt16LE(optional) !== 0x20b) fail("只支持 64 位 PE");
  const base = Number(buffer.readBigUInt64LE(optional + 24));
  const table = optional + buffer.readUInt16LE(header + 20);
  const sections = Array.from({ length: buffer.readUInt16LE(header + 6) }, (_, i) => {
    const at = table + i * 40;
    return { name: text(buffer, at, at + 8), size: buffer.readUInt32LE(at + 16), addr: base + buffer.readUInt32LE(at + 12) };
  });
  return { total: buffer.length, sections, symbols: [] };
}

function readImage(buffer) {
  if (buffer.readUInt32BE(0) === 0x7f454c46) return readElf(buffer);
  if (buffer.toString("latin1", 0, 2) === "MZ") return readPe(buffer);
  return readMachO(buffer);
}

// ---- 链接器的 map ----

// 链接器自己生成的内容，不属于哪个目标文件
const INTERNAL = "<internal>";

// 都读成 [{ section, addr, size, object, symbols }]：目标文件的一段内容，和落在里面的符号。section 是
// ELF 的输出段：调试信息这些不映射到内存的段地址从 0 开始，会和别的段重叠，要靠它分开。part 是 PE 的段里
// 更细的一块，例如 .rdata 里的 .xdata。
function parseLldMap(source) {
  const pieces = [];
  let section;
  let piece;
  for (const line of source.split("\n")) {
    const match = /^ *([0-9a-f]+) +[0-9a-f]+ +([0-9a-f]+) +\d+ (\s*)(\S.*)$/.exec(line);
    if (!match) continue;
    const addr = parseInt(match[1], 16);
    const size = parseInt(match[2], 16);
    // 缩进：输出段没有，输入段 8 格，符号 16 格
    if (match[3].length === 0) {
      section = match[4];
      piece = undefined;
    } else if (match[3].length === 8) {
      const object = /^(.*):\([^()]*\)$/.exec(match[4]);
      piece = { section, addr, size, object: object ? object[1] : match[4], symbols: [] };
      if (size > 0) pieces.push(piece);
    } else if (piece && size > 0) piece.symbols.push({ addr, size, name: match[4] });
  }
  return pieces;
}

// GNU ld 的 map 不写局部符号和符号的大小，符号从 ELF 的符号表取，见 allocate。
function parseGnuMap(source) {
  const pieces = [];
  let section;
  let piece;
  for (const line of source.slice(source.indexOf(GNU_HEADING)).split("\n")) {
    const output = /^([^\s*()]+)(?:\s+0x|$)/.exec(line);
    if (output) section = output[1];
    // 段名太长时地址写在下一行；`*fill*` 是对齐，没有目标文件
    const match = /^ (?:\S+)? +0x([0-9a-f]+) +0x([0-9a-f]+) (\S.*)$/.exec(line);
    if (match) {
      const size = parseInt(match[2], 16);
      piece = { section, addr: parseInt(match[1], 16), size, object: match[3], symbols: [] };
      if (size > 0) pieces.push(piece);
    } else if (piece && /^ +0x[0-9a-f]+ \(size before relaxing\)$/.test(line)) {
      // 合并过的常量，写的是第一个目标文件，其实来自很多个
      piece.object = INTERNAL;
    }
  }
  return pieces;
}

function parseAppleMap(source) {
  const objects = [];
  const pieces = [];
  let part = "";
  for (const line of source.split("\n")) {
    if (line.startsWith("# ")) {
      const heading = /^# (Object files|Sections|Symbols|Dead Stripped Symbols):/.exec(line);
      if (heading) part = heading[1];
      continue;
    }
    if (part === "Object files") {
      const match = /^\[ *(\d+)\] (.*)$/.exec(line);
      if (match) objects[Number(match[1])] = match[2];
    } else if (part === "Symbols") {
      const match = /^0x([0-9A-F]+)\t0x([0-9A-F]+)\t\[ *(\d+)\] (.*)$/.exec(line);
      if (!match) continue;
      const addr = parseInt(match[1], 16);
      const size = parseInt(match[2], 16);
      const object = objects[Number(match[3])];
      pieces.push({
        addr, size, object: object === "linker synthesized" ? INTERNAL : object, symbols: [{ addr, size, name: match[4] }],
      });
    }
  }
  return pieces;
}

// link.exe 的 map 列出全部函数和数据，但不写大小，按到下一个地址的距离算，后面的对齐也算在里面。段的
// 编号是 PE 里的第几个段。
function parseMsvcMap(source, image) {
  const parts = [];
  const symbols = [];
  for (const line of source.split(/\r?\n/)) {
    const part = /^ ([0-9a-f]{4}):([0-9a-f]{8}) ([0-9a-f]{8})H (\S+) +(CODE|DATA)$/.exec(line);
    if (part) {
      const section = image.sections[parseInt(part[1], 16) - 1];
      const size = parseInt(part[3], 16);
      if (section && size > 0) parts.push({ addr: section.addr + parseInt(part[2], 16), size, name: part[4] });
      continue;
    }
    const symbol = /^ [0-9a-f]{4}:[0-9a-f]{8} +(\S+) +([0-9a-f]{16}) [fi ]* (\S.*)$/.exec(line);
    if (symbol) symbols.push({ addr: parseInt(symbol[2], 16), name: symbol[1], object: symbol[3] });
  }
  parts.sort((a, b) => a.addr - b.addr);
  symbols.sort((a, b) => a.addr - b.addr);
  const pieces = [];
  let at = 0;
  for (const { addr, size, name } of parts) {
    const end = addr + size;
    while (at < symbols.length && symbols[at].addr < addr) at++;
    // 没有名字的开头
    const first = at < symbols.length ? Math.min(symbols[at].addr, end) : end;
    if (first > addr) pieces.push({ part: name, addr, size: first - addr, object: INTERNAL, symbols: [] });
    for (; at < symbols.length && symbols[at].addr < end; at++) {
      const symbol = symbols[at];
      const next = at + 1 < symbols.length ? Math.min(symbols[at + 1].addr, end) : end;
      // 内容相同、合并成一份的函数地址相同，只算最后一个名字
      if (next === symbol.addr) continue;
      const length = next - symbol.addr;
      const object = symbol.object.startsWith("<") ? INTERNAL : symbol.object;
      pieces.push({ part: name, addr: symbol.addr, size: length, object, symbols: [{ addr: symbol.addr, size: length, name: symbol.name }] });
    }
  }
  return pieces;
}

const GNU_HEADING = "\nLinker script and memory map\n";

function parseMap(source, image) {
  if (/^ *VMA +LMA +Size +Align +Out +In +Symbol/.test(source)) return parseLldMap(source);
  if (source.startsWith("# Path:")) return parseAppleMap(source);
  if (source.includes(GNU_HEADING)) return parseGnuMap(source);
  if (/^ +Address +Publics by Value +Rva\+Base +Lib:Object/m.test(source)) return parseMsvcMap(source, image);
  fail("认不出链接器写的 map");
}

// ---- 归类 ----

const SECTION_KINDS = [
  ["[重定位表]", /^\.(rela?|relr|reloc)\b/],
  ["[栈展开表]", /^\.(eh_frame|gcc_except_table|pdata|xdata)|,__(unwind_info|eh_frame|gcc_except_tab)$/],
  ["[动态符号表]", /^\.(dynsym|dynstr|hash|gnu\.)/],
  ["[符号表]", /^\.(symtab|strtab|shstrtab)$|^__LINKEDIT,symtab$/],
  ["[调试信息]", /^\.debug_/],
  ["[签名]", /^__LINKEDIT,signature$/],
  ["[重定位和导出信息]", /^__LINKEDIT$/],
  ["[跳转表和其他链接信息]", /^\.(plt|got|dynamic|init|fini|note|comment|interp|idata|edata|00cfg|CRT)|,__(stubs|stub_helper|auth_stubs|got|auth_got|la_symbol_ptr)$/],
];
// 链接器把各个目标文件里相同的浮点常量、短字符串合并成一份，查不到原来属于谁；还有它自己生成的内容
const MERGED = "[链接器合并或生成的数据]";
const HEADERS = "[文件头和对齐]";
// 段里没有目标文件认领的字节，几乎都是函数之间的对齐
const UNKNOWN = "[对齐和未归类]";
// MoonBit 编译成一个 C 文件，里面不带包名的符号
const MOONBIT_KINDS = [
  ["字符串", /string_literal/],
  ["字节串", /bytes_literal/],
  ["静态对象", /moonbit_(static|constant|large_enum|layout)_/],
  ["初始化代码", /^_?(moonbit_init|gpui_moon_main|main)$/],
];

// 把每个段里的字节分给符号和目标文件，交给 add(段名, 目标文件, 符号, 字节数)。同一地址的几个符号只算
// 一次。返回没有分出去的字节数。
function allocate(image, pieces, add) {
  const mapped = image.sections.filter((s) => s.addr !== undefined).sort((a, b) => a.addr - b.addr);
  const loaded = new Set(mapped.map((section) => section.name));
  const sorted = pieces.filter((piece) => piece.section === undefined || loaded.has(piece.section))
    .sort((a, b) => a.addr - b.addr || b.size - a.size);
  const symbols = image.symbols.slice().sort((a, b) => a.addr - b.addr || b.size - a.size);
  let rest = image.total;
  let next = 0;
  let nextSymbol = 0;
  for (const section of image.sections) {
    rest -= section.size;
    if (section.addr === undefined && section.size > 0) add(section.name, undefined, undefined, section.size);
  }
  for (const section of mapped) {
    const end = section.addr + section.size;
    let cursor = section.addr;
    while (next < sorted.length && sorted[next].addr < section.addr) next++;
    for (; next < sorted.length && sorted[next].addr < end; next++) {
      const piece = sorted[next];
      const name = piece.part || section.name;
      const stop = Math.min(piece.addr + piece.size, end);
      if (stop <= cursor) continue;
      if (piece.addr > cursor) {
        add(section.name, undefined, undefined, piece.addr - cursor);
        cursor = piece.addr;
      }
      let inside = piece.symbols;
      if (symbols.length) {
        inside = [];
        while (nextSymbol < symbols.length && symbols[nextSymbol].addr < cursor) nextSymbol++;
        while (nextSymbol < symbols.length && symbols[nextSymbol].addr < stop) inside.push(symbols[nextSymbol++]);
      } else {
        inside.sort((a, b) => a.addr - b.addr || b.size - a.size);
      }
      let named = 0;
      for (const symbol of inside) {
        const from = Math.max(symbol.addr, cursor);
        const to = Math.min(symbol.addr + symbol.size, stop);
        if (to <= from) continue;
        named += from - cursor;
        add(name, piece.object, symbol.name, to - from);
        cursor = to;
      }
      // 目标文件里没有名字的部分：合并的字符串、对齐
      named += stop - cursor;
      if (named > 0) add(name, piece.object, undefined, named);
      cursor = stop;
    }
    if (cursor < end) add(section.name, undefined, undefined, end - cursor);
  }
  return rest;
}

// Mach-O 的符号多一个前导下划线；`$` 后面是 moonc 加的种类，编译器还可能接上 .cold 之类的后缀。
function moonbitSymbol(name) {
  const match = name && /^_?(_M0\w+)/.exec(name);
  return match ? match[1] : undefined;
}

// 用 moon 自带的工具还原 MoonBit 的符号名，没有还原的保留原样。
function demangle(names) {
  const moon = process.env.MOON_HOME ? path.join(process.env.MOON_HOME, "bin", "moon") : "moon";
  const result = new Map();
  const batch = [];
  let length = 0;
  const flush = () => {
    if (!batch.length) return;
    const run = spawnSync(moon, ["tool", "demangle", ...batch], { encoding: "utf8", maxBuffer: 1 << 28 });
    const lines = run.status === 0 ? run.stdout.trimEnd().split(/\r?\n/) : [];
    if (lines.length === batch.length) batch.forEach((name, i) => result.set(name, lines[i]));
    batch.length = 0;
    length = 0;
  };
  for (const name of names) {
    // Windows 的命令行最长 32767 个字符
    if (length + name.length > 24000) flush();
    batch.push(name);
    length += name.length + 1;
  }
  flush();
  return result;
}

const PACKAGE = /@([\w\-/]+)\./;

// 还原后的符号属于哪个包，和去掉包名以后的名字。给类型实现特征的算在类型的包里；给核心库的类型实现
// 应用的特征，算在特征的包里。
function splitName(name) {
  const impl = /^impl (.+?) for (.+) with /.exec(name);
  if (impl) {
    const of = (part) => (PACKAGE.exec(part) || [])[1];
    const [trait, type] = [of(impl[1]), of(impl[2])];
    const core = (pkg) => !pkg || pkg.startsWith("moonbitlang/core/");
    return { pkg: core(type) && !core(trait) ? trait : type || trait, name };
  }
  // 特征对象的方法表：`包/类型.as_@特征...`
  const table = /^([\w\-/]+)\/\w+\.as_@/.exec(name);
  if (table) return { pkg: table[1], name: name.slice(table[1].length + 1) };
  const match = PACKAGE.exec(name);
  if (!match || match[1] === "Error") return { pkg: undefined, name };
  return { pkg: match[1], name: match.index === 0 ? name.slice(match[0].length) : name };
}

// C 代码按来源归类：包自带的 C 用包名，静态库用文件名。
function objectOwner(object) {
  // link.exe 的 map 只写库名：`libimage:native.obj`
  const library = /^([^:/\\]+):[^:]+$/.exec(object);
  if (library) return `C：${library[1] === "libruntime" ? "MoonBit 运行时" : library[1]}`;
  const file = object.replace(/\\/g, "/");
  if (/(^|\/)(libruntime\.a|libmoonbitrun\.\w+|libbacktrace\.a|runtime[\w-]*\.o)\b/.test(file)) return "C：MoonBit 运行时";
  const stub = /\/build\/(?:\.mooncakes\/)?([^()]+)\/lib[^/()]+\.a\(/.exec(file);
  if (stub) return `C：${stub[1]}`;
  const xcode = /\/([^/]+)\.build\/Objects-normal\//.exec(file);
  if (xcode) return `Swift、ObjC：${xcode[1]}`;
  const archive = /([^/()]+)(?:\[\d+\])?\([^()]*\)$/.exec(file);
  return `C：${archive ? archive[1] : path.posix.basename(file)}`;
}

// iOS 的 C 代码都合并在 libmoonbow.a 里，看不出原来的包。moonbow.inputs 记着合并前的静态库，按成员名
// 找回去，几个包有同名文件时再看符号。返回给目标文件归类的函数。
function mergedOwner(pieces) {
  const merged = pieces.find((piece) => /\/libmoonbow\.a(\[\d+\])?\(/.test(piece.object || ""));
  const list = merged && path.join(merged.object.replace(/\/libmoonbow\.a.*$/, ""), "moonbow.inputs");
  if (!list || !fs.existsSync(list)) return objectOwner;
  const archives = fs.readFileSync(list, "utf8").split("\n").filter((file) => file.endsWith(".a"));
  const nm = spawnSync("nm", ["-A", "-j", ...archives], { encoding: "utf8", maxBuffer: 1 << 28 });
  // 成员名 -> 静态库 -> 符号
  const members = new Map();
  for (const line of nm.stdout.split("\n")) {
    const match = /^(.+\.a):([^:]+\.o): (.+)$/.exec(line);
    if (!match) continue;
    const [, archive, member, symbol] = match;
    if (!members.has(member)) members.set(member, new Map());
    const found = members.get(member);
    if (!found.has(archive)) found.set(archive, new Set());
    found.get(archive).add(symbol);
  }
  const owners = new Map();
  for (const { object, symbols } of pieces) {
    const member = /\/libmoonbow\.a(?:\[\d+\])?\(([^()]*)\)$/.exec(object || "");
    const found = member && members.get(member[1]);
    if (!found) continue;
    if (!owners.has(object)) owners.set(object, found.size === 1 ? [...found.keys()][0] : undefined);
    if (owners.get(object)) continue;
    const match = [...found].filter(([, names]) => symbols.some((symbol) => names.has(symbol.name)));
    if (match.length === 1) owners.set(object, match[0][0]);
  }
  return (object) => objectOwner(owners.get(object) ? `${owners.get(object)}(${objectMember(object)})` : object);
}

function objectMember(object) {
  const member = /\(([^()]*)\)$|^[^:/\\]+:([^:]+)$/.exec(object);
  return member ? member[1] || member[2] : path.posix.basename(object);
}

// 应用的二进制按来源展开：[{ n, value, children }]，从大到小。
function analyzeImage(image, pieces) {
  const owner = mergedOwner(pieces);
  const rows = [];
  const rest = allocate(image, pieces, (section, object, symbol, size) => rows.push({ section, object, symbol, size }));
  const names = demangle(new Set(rows.map((row) => moonbitSymbol(row.symbol)).filter(Boolean)));
  const counts = new Map();
  for (const { object, symbol } of rows) {
    if (moonbitSymbol(symbol)) counts.set(object, (counts.get(object) || 0) + 1);
  }
  const main = [...counts].sort((a, b) => b[1] - a[1])[0]?.[0];
  const owners = new Map();
  const put = (group, name, size) => {
    if (!owners.has(group)) owners.set(group, new Map());
    const members = owners.get(group);
    members.set(name, (members.get(name) || 0) + size);
  };
  for (const { section, object, symbol, size } of rows) {
    const kind = SECTION_KINDS.find(([, pattern]) => pattern.test(section));
    const mangled = moonbitSymbol(symbol);
    if (kind) put(kind[0], section, size);
    else if (mangled) {
      const { pkg, name } = splitName(names.get(mangled) || mangled);
      put(pkg || "MoonBit 其他", name, size);
    } else if (object === INTERNAL) put(MERGED, section, size);
    else if (object !== undefined && object === main) {
      const part = MOONBIT_KINDS.find(([, pattern]) => pattern.test(symbol || ""));
      put("MoonBit 常量和初始化", part ? part[0] : "其他", size);
    } else if (object !== undefined) put(owner(object), symbol || `${objectMember(object)} ${section}`, size);
    else put(UNKNOWN, section, size);
  }
  if (rest !== 0) put(HEADERS, "文件头和对齐", rest);
  return [...owners].map(([n, members]) => {
    const children = [...members].map(([name, value]) => ({ n: name, value })).sort((a, b) => b.value - a.value);
    return { n, value: children.reduce((sum, child) => sum + child.value, 0), children };
  }).sort((a, b) => b.value - a.value);
}

// ---- 文件树和输出 ----

// 路径列表变成目录树，目录的大小是里面的文件之和。
function buildTree(files) {
  const root = { n: "Root", value: 0, children: [] };
  for (const file of files) {
    let node = root;
    node.value += file.size;
    for (const part of file.path.split("/")) {
      node.children ||= [];
      let child = node.children.find((c) => c.n === part);
      if (!child) node.children.push((child = { n: part, value: 0 }));
      child.value += file.size;
      node = child;
    }
    file.node = node;
  }
  return root;
}

function listFiles(dir, prefix) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((item) => {
    const file = path.join(dir, item.name);
    const name = prefix ? `${prefix}/${item.name}` : item.name;
    if (item.isDirectory()) return listFiles(file, name);
    return [{ path: name, size: fs.lstatSync(file).size, read: () => fs.readFileSync(file) }];
  });
}

function formatSize(bytes) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

// 中文和全角标点占两列
function columns(string) {
  let width = 0;
  for (const c of string) width += /[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6]/.test(c) ? 2 : 1;
  return width;
}

function report(title, tree, libraries, zipped, color) {
  const paint = (code, string) => (color ? `\x1b[${code}m${string}\x1b[0m` : string);
  const lines = [];
  const row = (level, name, bytes, bold) => {
    const size = formatSize(bytes);
    const room = WIDTH - level * 2 - size.length - 1;
    if (columns(name) > room) {
      let head = "";
      for (const c of name) {
        if (columns(head) + columns(c) > room - 1) break;
        head += c;
      }
      name = `${head}…`;
    }
    const gap = " ".repeat(Math.max(1, WIDTH - level * 2 - columns(name) - size.length));
    const code = size.endsWith("MB") ? 36 : size.endsWith("KB") ? 33 : 32;
    lines.push("  ".repeat(level) + (bold ? paint(1, name) : name) + gap + paint(code, size));
  };
  const owners = (level, library) => {
    row(level, zipped ? "解压后的大小，按包和来源" : "按包和来源", library.total, true);
    const [headers, others] = [library.owners.filter((o) => o.n === HEADERS), library.owners.filter((o) => o.n !== HEADERS)];
    for (const owner of others.slice(0, MAX_OWNERS)) row(level + 1, owner.n, owner.value);
    const more = others.slice(MAX_OWNERS);
    if (more.length) row(level + 1, `其余 ${more.length} 项`, more.reduce((sum, o) => sum + o.value, 0));
    for (const owner of headers) row(level + 1, owner.n, owner.value);
  };
  const walk = (node, level) => {
    const children = (node.children || []).slice().sort((a, b) => (a.n < b.n ? -1 : 1));
    for (const child of children) {
      const library = libraries.get(child);
      const inside = [...libraries.keys()].some((file) => contains(child, file));
      if (child.value < MIN_SHOWN && !inside) continue;
      if (!library && child.children && (level < 2 || inside)) {
        lines.push("  ".repeat(level) + paint(1, `${child.n}/`));
        walk(child, level + 1);
      } else {
        row(level, child.n, child.value, Boolean(library));
        if (library) owners(level + 1, library);
      }
    }
  };
  lines.push("▒".repeat(WIDTH));
  row(0, title, tree.value, true);
  lines.push("━".repeat(WIDTH));
  walk(tree, 1);
  lines.push("▒".repeat(WIDTH));
  return lines.join("\n");
}

function contains(node, target) {
  return node === target || (node.children || []).some((child) => contains(child, target));
}

function analyze(type, directory, artifact) {
  const zipped = ["apk", "aab", "hap"].includes(type);
  // mb build ipa 的第一个产物是归档，应用在里面
  if (artifact.endsWith(".xcarchive")) {
    const dir = path.join(artifact, "Products/Applications");
    artifact = path.join(dir, fs.readdirSync(dir).find((name) => name.endsWith(".app")) || "");
  }
  const base = path.basename(artifact);
  let files;
  // 应用的二进制在包里的路径 -> map 的文件名
  let mapOf;
  if (zipped) {
    const buffer = fs.readFileSync(artifact);
    files = readZip(buffer);
    const other = buffer.length - files.reduce((sum, file) => sum + file.size, 0);
    files.push({ path: "[ZIP 目录、对齐和签名]", size: other });
    mapOf = (file) => (path.posix.basename(file) === LIBRARY ? path.posix.basename(path.posix.dirname(file)) : undefined);
  } else {
    files = listFiles(artifact, "");
    const name = path.basename(artifact, ".app");
    if (type === "ios") mapOf = (file) => (file === name ? name : undefined);
    // 桌面应用见 desktop.cjs。.app 的名字是显示名，和里面的可执行文件不一定相同
    else mapOf = (file) => (file === name || file === `${name}.exe` || file.startsWith("Contents/MacOS/") ? "main" : undefined);
  }
  const tree = buildTree(files);
  const libraries = new Map();
  for (const file of files) {
    const name = file.read && mapOf(file.path);
    if (!name) continue;
    const map = path.join(directory, `${name}.map`);
    if (!fs.existsSync(map)) fail(`找不到 ${map}：这次构建没有链接出 ${file.path}`);
    const image = readImage(file.read());
    // desktop.cjs 留的去符号之前的程序，地址相同
    const unstripped = path.join(directory, `${name}.unstripped`);
    if (fs.existsSync(unstripped)) image.symbols = readImage(fs.readFileSync(unstripped)).symbols;
    libraries.set(file.node, { total: image.total, owners: analyzeImage(image, parseMap(fs.readFileSync(map, "utf8"), image)) });
  }
  if (!libraries.size) fail(`${base} 里没有找到应用的二进制`);
  const title = zipped ? `${base} (total compressed)` : base;
  const table = report(title, tree, libraries, zipped, process.stdout.isTTY && !process.env.NO_COLOR);
  for (const [node, library] of libraries) {
    node.n += " (MoonBit)";
    node.children = library.owners;
  }
  const json = path.join(directory, `${type}-code-size-analysis.json`);
  // DevTools 只认 Flutter 的几种类型。HAP 和 APK 一样是 ZIP，写成 apk 才打得开
  fs.writeFileSync(json, JSON.stringify({ ...tree, type: type === "hap" ? "apk" : type }));
  return { table, json, tree };
}

module.exports = { readZip, readImage, parseMap, splitName, objectOwner, analyzeImage, buildTree, formatSize, report, analyze };

if (require.main === module) {
  try {
    const [type, directory, artifact] = process.argv.slice(2);
    if (!artifact) fail("用法：analyze-size.cjs <类型> <中间文件目录> <产物>");
    const { table, json } = analyze(type, directory, artifact);
    console.log(`\n${table}\n\n完整的分析结果在 ${json}`);
  } catch (error) {
    console.error(`错误：体积分析失败：${error.message}`);
    process.exit(1);
  }
}
