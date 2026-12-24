// 体积分析：用手写的小 ELF、Mach-O 和 map 检查归类，以及各项之和等于文件大小。
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const zlib = require("node:zlib");

const { readZip, readImage, parseMap, splitName, objectOwner, analyzeImage, analyze } = require("../lib/analyze-size.cjs");

// 段：[名字, 地址（没有时不映射到内存）, 大小, 类型]。symbols 写进 .symtab。
function elf(sections, symbols = []) {
  const strings = (names) => {
    let text = "\0";
    const at = names.map((name) => {
      const offset = Buffer.byteLength(text);
      text += `${name}\0`;
      return offset;
    });
    return [Buffer.from(text), at];
  };
  const [strtab, symbolNames] = strings(symbols.map((s) => s.name));
  const symtab = Buffer.alloc(24 * symbols.length);
  symbols.forEach((s, i) => {
    symtab.writeUInt32LE(symbolNames[i], i * 24);
    symtab[i * 24 + 4] = 2;
    symtab.writeBigUInt64LE(BigInt(s.addr), i * 24 + 8);
    symtab.writeBigUInt64LE(BigInt(s.size), i * 24 + 16);
  });
  const all = sections.map(([name, addr, size, type = 1]) => ({ name, addr, type, data: Buffer.alloc(type === 8 ? 0 : size), size }));
  if (symbols.length) {
    all.push({ name: ".symtab", type: 2, data: symtab, size: symtab.length, link: all.length + 2 });
    all.push({ name: ".strtab", type: 3, data: strtab, size: strtab.length });
  }
  const [names, nameAt] = strings([...all.map((s) => s.name), ".shstrtab"]);
  all.push({ name: ".shstrtab", type: 3, data: names, size: names.length });
  const header = Buffer.alloc(64);
  header.write("\x7fELF\x02\x01", "latin1");
  let offset = 64;
  const table = Buffer.alloc(64 * (all.length + 1));
  all.forEach((s, i) => {
    const at = 64 * (i + 1);
    table.writeUInt32LE(nameAt[i], at);
    table.writeUInt32LE(s.type, at + 4);
    table.writeBigUInt64LE(s.addr === undefined ? 0n : 2n, at + 8);
    table.writeBigUInt64LE(BigInt(s.addr || 0), at + 16);
    table.writeBigUInt64LE(BigInt(offset), at + 24);
    table.writeBigUInt64LE(BigInt(s.size), at + 32);
    table.writeUInt32LE(s.link || 0, at + 40);
    offset += s.data.length;
  });
  header.writeBigUInt64LE(BigInt(offset), 40);
  header.writeUInt16LE(64, 58);
  header.writeUInt16LE(all.length + 1, 60);
  header.writeUInt16LE(all.length, 62);
  return Buffer.concat([header, ...all.map((s) => s.data), table]);
}

const sizes = (owners) => Object.fromEntries(owners.map((owner) => [owner.n, owner.value]));
const total = (owners) => owners.reduce((sum, owner) => sum + owner.value, 0);

const MAIN = "/w/_build/native/release/build/app/cmd/android/__moonbit_link_core__/android.o";
const STUB = "/w/_build/native/release/build/.mooncakes/xlz-star/moonbow/image/libimage.a(native.o)";
const UI = "_M0MP310xlz_2dstar7moonbow2ui10AnyElement5place";
const LLD = `             VMA              LMA     Size Align Out     In      Symbol
            1000             1000      100     4 .text
            1000             1000       40     4         ${MAIN}:(.text)
            1000             1000       30     1                 ${UI}
            1000             1000       30     1                 ${UI}$alias
            1030             1030       10     1                 moonbit_init
            1040             1040       20     4         ${STUB}:(.text.decode)
            1040             1040       20     1                 gpui_image_file_job
            1070             1070       10     4         /ndk/lib/libc++_static.a(new.o):(.text)
            2000             2000       50     4 .rodata
            2000             2000       20     4         ${MAIN}:(.rodata.moonbit_string_literal_1)
            2000             2000       20     1                 moonbit_string_literal_1
            2020             2020       30     8         <internal>:(.rodata.cst16)
            3000             3000     1000     8 .bss
            3000             3000     1000     8         ${STUB}:(.bss)
               0                0     1080     1 .debug_info
               0                0     1080     1         ${STUB}:(.debug_info)
`;

test("lld 的 map：按包和目标文件归类，重名和重叠的调试段不重复计算，总和等于文件大小", () => {
  const file = elf([[".text", 0x1000, 0x100], [".rodata", 0x2000, 0x50], [".rela.dyn", 0x100, 0x18], [".bss", 0x3000, 0x1000, 8]]);
  const owners = analyzeImage(readImage(file), parseMap(LLD));
  const { "[文件头和对齐]": headers, ...rest } = sizes(owners);
  assert.deepEqual(rest, {
    "xlz-star/moonbow/ui": 0x30,
    "MoonBit 常量和初始化": 0x10 + 0x20,
    "C：xlz-star/moonbow/image": 0x20,
    "C：libc++_static.a": 0x10,
    "[链接器合并或生成的数据]": 0x30,
    "[重定位表]": 0x18,
    // 0x1060-0x1070 和 0x1080-0x1100 没有目标文件认领
    "[对齐和未归类]": 0x10 + 0x80,
    "[符号表]": rest["[符号表]"],
  });
  assert.ok(headers > 0);
  assert.equal(total(owners), file.length);
});

test("GNU ld 的 map：符号从 ELF 的符号表取，换行的段名和合并过的常量都认得", () => {
  const map = `Archive member included to satisfy reference by file (symbol)

Discarded input sections

 .text          0x0000000000000000       0x40 ${STUB}

Linker script and memory map

.text           0x0000000000001000      0x100
 *(.text.unlikely .text.*_unlikely)
 .text          0x0000000000001000       0x40 ${MAIN}
 *fill*         0x0000000000001040       0x10 
 .text.gpui_image_decode_a_very_long_name
                0x0000000000001050       0x20 ${STUB}
                0x0000000000001050                gpui_image_file_job
.rodata         0x0000000000002000       0x30
 .rodata.cst4   0x0000000000002000       0x30 /usr/lib/Scrt1.o
                                          0x4 (size before relaxing)
.debug_info     0x0000000000000000     0x2000
 .debug_info    0x0000000000000000     0x2000 ${STUB}
`;
  const file = elf(
    [[".text", 0x1000, 0x70], [".rodata", 0x2000, 0x30], [".debug_info", undefined, 0x2000]],
    [{ name: UI, addr: 0x1000, size: 0x38 }, { name: "gpui_image_file_job", addr: 0x1050, size: 0x20 }],
  );
  const owners = analyzeImage(readImage(file), parseMap(map));
  const result = sizes(owners);
  assert.equal(result["xlz-star/moonbow/ui"], 0x38);
  assert.equal(result["MoonBit 常量和初始化"], 8);
  assert.equal(result["C：xlz-star/moonbow/image"], 0x20);
  assert.equal(result["[链接器合并或生成的数据]"], 0x30);
  assert.equal(result["[对齐和未归类]"], 0x10);
  assert.equal(result["[调试信息]"], 0x2000);
  assert.equal(total(owners), file.length);
});

// 段：[名字, 地址, 大小]，地址相对映像基址 0x140000000
function pe(sections) {
  const file = Buffer.alloc(0x400);
  file.write("MZ", "latin1");
  file.writeUInt32LE(0x80, 0x3c);
  file.write("PE\0\0", 0x80, "latin1");
  file.writeUInt16LE(sections.length, 0x86);
  file.writeUInt16LE(0xf0, 0x94);
  file.writeUInt16LE(0x20b, 0x98);
  file.writeBigUInt64LE(0x140000000n, 0xb0);
  sections.forEach(([name, addr, size], i) => {
    const at = 0x98 + 0xf0 + i * 40;
    file.write(name, at, "latin1");
    file.writeUInt32LE(size, at + 8);
    file.writeUInt32LE(addr, at + 12);
    file.writeUInt32LE(size, at + 16);
  });
  return Buffer.concat([file, ...sections.map(([, , size]) => Buffer.alloc(size))]);
}

test("link.exe 的 map：大小按到下一个地址的距离算，合并的函数只算一次，段里的展开表单独一项", () => {
  const map = ` main

 Start         Length     Name                   Class
 0001:00000000 00000100H .text$mn                CODE
 0002:00000000 00000040H .rdata                  DATA
 0002:00000040 000000c0H .xdata                  DATA

  Address         Publics by Value              Rva+Base               Lib:Object

 0000:00000000       __AbsoluteZero             0000000000000000     <absolute>
 0001:000000a0       gpui_image_file_job        00000001400010a0 f   libimage:native.obj
 0002:00000000       ??_C@_01@                  0000000140002000     libruntime:runtime-utf.obj

 entry point at        0001:00000000

 Static symbols

 0001:00000010       ${UI}                      0000000140001010 f   main.obj
 0001:00000010       ${UI}C12l3                 0000000140001010 f   main.obj
 0001:00000060       moonbit_init               0000000140001060 f i main.obj
 0002:00000010       moonbit_string_literal_1   0000000140002010     main.obj
 0002:00000040       $unwind$${UI}              0000000140002040     main.obj
`;
  const file = pe([[".text", 0x1000, 0x200], [".rdata", 0x2000, 0x100]]);
  const image = readImage(file);
  const owners = analyzeImage(image, parseMap(map.replaceAll("\n", "\r\n"), image));
  assert.deepEqual(sizes(owners), {
    "[文件头和对齐]": 0x400,
    "[对齐和未归类]": 0x100,
    "[栈展开表]": 0xc0,
    "C：libimage": 0x60,
    "xlz-star/moonbow/ui": 0x50,
    "MoonBit 常量和初始化": 0x40 + 0x30,
    "[链接器合并或生成的数据]": 0x10,
    "C：MoonBit 运行时": 0x10,
  });
  assert.equal(total(owners), file.length);
});

test("符号归到哪个包：特征实现算在类型的包里，给核心类型实现的算在特征的包里", () => {
  const pkg = (name) => splitName(name).pkg;
  assert.deepEqual(splitName("@xlz-star/moonbow/ui.AnyElement::place"), { pkg: "xlz-star/moonbow/ui", name: "AnyElement::place" });
  assert.equal(pkg("@moonbitlang/core/builtin.Map::set[Int, @xlz-star/moonbow/ui.Timer]"), "moonbitlang/core/builtin");
  assert.equal(pkg("impl @xlz-star/moonbow/ui.Element for @app/view.Card with paint"), "app/view");
  assert.equal(pkg("impl @moonbitlang/core/builtin.Show for @app/view.Card with to_string"), "app/view");
  assert.equal(pkg("impl @xlz-star/swash.Codepoint for @moonbitlang/core/char.Char with decompose"), "xlz-star/swash");
  assert.equal(pkg("impl @moonbitlang/core/builtin.Show for @moonbitlang/core/int.Int with to_string"), "moonbitlang/core/int");
  assert.equal(pkg("xlz-star/moonbow/ui/Div.as_@xlz-star/moonbow/ui.Element.static_method_table_id"), "xlz-star/moonbow/ui");
  assert.equal(pkg("@Error.*methods"), undefined);
});

test("C 代码的来源：包自带的 C、运行时、应用的静态库、Xcode 的目标文件", () => {
  assert.equal(objectOwner(STUB), "C：xlz-star/moonbow/image");
  assert.equal(objectOwner("/w/build/release/build/libruntime.a(runtime-utf.o)"), "C：MoonBit 运行时");
  assert.equal(objectOwner("/app/native/libengine.a(go.o)"), "C：libengine.a");
  assert.equal(objectOwner("/x/Runner.build/Release-iphoneos/Runner.build/Objects-normal/arm64/AppDelegate.o"), "Swift、ObjC：Runner");
});

// 存储和压缩各一个文件
function zip(entries) {
  const locals = [];
  const central = [];
  let offset = 0;
  for (const [name, data, compress] of entries) {
    const body = compress ? zlib.deflateRawSync(data) : data;
    const local = Buffer.alloc(30 + name.length);
    local.writeUInt32LE(0x04034b50);
    local.writeUInt16LE(name.length, 26);
    local.write(name, 30);
    const entry = Buffer.alloc(46 + name.length);
    entry.writeUInt32LE(0x02014b50);
    entry.writeUInt16LE(compress ? 8 : 0, 10);
    entry.writeUInt32LE(body.length, 20);
    entry.writeUInt32LE(data.length, 24);
    entry.writeUInt16LE(name.length, 28);
    entry.writeUInt32LE(offset, 42);
    entry.write(name, 46);
    locals.push(local, body);
    central.push(entry);
    offset += local.length + body.length;
  }
  const directory = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50);
  end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, directory, end]);
}

test("安装包：表格按压缩后的大小列文件，应用的库按解压后的大小展开，JSON 是完整的树", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "analyze-size-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const library = elf([[".text", 0x1000, 0x100], [".rodata", 0x2000, 0x50]]);
  const file = path.join(dir, "demo-release.apk");
  const data = zip([
    ["classes.dex", Buffer.alloc(3000, 1), false],
    ["res/small.xml", Buffer.alloc(10), false],
    ["lib/arm64-v8a/libengine.so", Buffer.alloc(5000, 2), false],
    ["lib/arm64-v8a/libmoonbow.so", library, true],
  ]);
  fs.writeFileSync(file, data);
  assert.deepEqual(readZip(data)[3].read(), library);
  assert.throws(() => analyze("apk", dir, file), /arm64-v8a\.map/);
  fs.writeFileSync(path.join(dir, "arm64-v8a.map"), LLD);
  const { table, json } = analyze("apk", dir, file);
  assert.match(table, /demo-release\.apk \(total compressed\) +\d/);
  assert.match(table, /\n {2}lib\/\n {4}arm64-v8a\/\n {6}libengine\.so +4\.9 KB\n {6}libmoonbow\.so /);
  assert.match(table, /xlz-star\/moonbow\/ui +48 B/);
  assert.doesNotMatch(table, /small\.xml/);
  const tree = JSON.parse(fs.readFileSync(json, "utf8"));
  assert.equal(tree.type, "apk");
  assert.equal(tree.value, data.length);
  const child = (node, name) => node.children.find((c) => c.n === name);
  assert.equal(child(child(tree, "res"), "small.xml").value, 10);
  const lib = child(child(child(tree, "lib"), "arm64-v8a"), "libmoonbow.so (MoonBit)");
  assert.equal(total(lib.children), library.length);
});
