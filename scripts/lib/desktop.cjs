// 桌面应用打包：把编译出的可执行文件和它需要的文件放在一起，复制到别的电脑上就能运行。mb build 在编译
// 成功后调用，产物和配置见 docs/desktop-release.md。
//
//   node desktop.cjs check [应用目录]
//     只校验 moonbow.json 的 desktop。
//   node desktop.cjs bundle <可执行文件> <应用名> <产物清单>
//     在应用根目录运行，打包到 <输出根>/<系统>/<模式>/，把结果的路径写进产物清单。输出根默认是
//     <应用根>/_build，可用 MOONBOW_OUTPUT_DIR 指定（相对路径按应用根目录解析）。模式和版本从
//     MOONBOW_BUILD_MODE、MOONBOW_BUILD_NAME、MOONBOW_BUILD_NUMBER 读。
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const assets = require("./assets.cjs");
const links = require("./links.cjs");

const SYSTEMS = { darwin: "macos", win32: "windows", linux: "linux" };
const FIELDS = ["name", "id", "icon"];

class DesktopError extends Error {}
const fail = (message) => {
  throw new DesktopError(message);
};

// 出错时才显示工具自己的输出
function run(command, args, options = {}) {
  try {
    return execFileSync(command, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], ...options });
  } catch (error) {
    return fail(`${command} 失败：${(error.stderr || "").trim() || error.message}`);
  }
}

// ---- 配置 ----

// 读 PNG 的尺寸，不是 PNG 时返回 undefined。
function pngSize(file) {
  const data = fs.readFileSync(file);
  if (data.length < 24 || data.readUInt32BE(0) !== 0x89504e47 || data.toString("latin1", 12, 16) !== "IHDR") return undefined;
  return [data.readUInt32BE(16), data.readUInt32BE(20)];
}

// moonbow.json 的 desktop，字段都可以省略。icon 换成绝对路径。
function readConfig(app) {
  const file = path.join(app, "moonbow.json");
  const { desktop: config = {} } = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};
  if (config === null || typeof config !== "object" || Array.isArray(config)) fail("moonbow.json 的 desktop 应当是对象");
  const problems = [];
  const bad = (message) => problems.push(`moonbow.json 的 desktop${message}`);
  for (const key of Object.keys(config)) if (!FIELDS.includes(key)) bad(` 里有未知字段 ${key}，能用的是 ${FIELDS.join("、")}`);
  const { name, id, icon } = config;
  // 名字同时是 .app 的文件名
  if (name !== undefined && (typeof name !== "string" || !/^[^./\\:*?"<>|\s\x00-\x1f]([^/\\:*?"<>|\x00-\x1f]*[^./\\:*?"<>|\s\x00-\x1f])?$/.test(name))) {
    bad('.name 不能为空，不能以点或空格开头、结尾，也不能包含 / \\ : * ? " < > |');
  }
  if (id !== undefined && (typeof id !== "string" || !/^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+$/.test(id))) {
    bad(".id 应当像 com.example.notes，只用字母、数字、连字符和点");
  }
  let image;
  if (icon !== undefined) {
    image = typeof icon === "string" ? path.resolve(app, icon) : "";
    const size = image && fs.existsSync(image) && fs.statSync(image).isFile() ? pngSize(image) : null;
    if (size === null) bad(`.icon 找不到文件 ${icon}`);
    else if (!size) bad(`.icon 应当是 PNG：${icon}`);
    else if (size[0] !== size[1] || size[0] < 256) bad(`.icon 应当是边长至少 256 的正方形，建议 1024：${icon} 是 ${size.join("×")}`);
  }
  if (problems.length) fail(problems.join("\n"));
  return { name, id, icon: image };
}

// ---- macOS ----

function icns(icon, dir) {
  const [width] = pngSize(icon);
  const set = path.join(dir, "AppIcon.iconset");
  fs.mkdirSync(set);
  for (const size of [16, 32, 128, 256, 512]) {
    for (const [scale, suffix] of [[1, ""], [2, "@2x"]]) {
      const pixels = size * scale;
      if (pixels > width) continue;
      run("sips", ["-z", pixels, pixels, icon, "--out", path.join(set, `icon_${size}x${size}${suffix}.png`)]);
    }
  }
  const file = path.join(dir, "AppIcon.icns");
  run("iconutil", ["-c", "icns", set, "-o", file]);
  return file;
}

function macos(info) {
  const target = path.join(info.out, `${info.display}.app`);
  let { id } = info;
  if (!id) {
    // 和 create.cjs 给 iOS 用的规则相同
    id = `com.example.${info.name.toLowerCase().replaceAll("_", "-")}`;
    console.error(`警告：moonbow.json 没有写 desktop.id，这次用 ${id}。发布前请换成自己的标识，发布后不要再改`);
  }
  fs.mkdirSync(info.work, { recursive: true });
  // .app 里的可执行文件用应用名，编译出来的都叫 main
  const exe = path.join(info.work, info.name);
  fs.copyFileSync(info.exe, exe);
  if (info.mode === "release") run("strip", [exe]);
  const args = [path.join(__dirname, "../app/macos.sh"), exe, target,
    "--id", id, "--name", info.display, "--version", info.version, "--build", info.number];
  if (info.icon) args.push("--icon", icns(info.icon, info.work));
  run("sh", args, { cwd: info.app });
  return target;
}

// ---- Windows ----

// VERSIONINFO 资源：一层层的块，每块是长度、值的长度、类型、名字、值和子块，都按 4 字节对齐。
function versionBlock(key, value, children = []) {
  const align = (data) => Buffer.concat([data, Buffer.alloc(-data.length & 3)]);
  const isText = typeof value === "string";
  const bytes = isText ? Buffer.from(`${value}\0`, "utf16le") : value;
  let block = Buffer.concat([align(Buffer.concat([Buffer.alloc(6), Buffer.from(`${key}\0`, "utf16le")])), bytes]);
  for (const child of children) block = Buffer.concat([align(block), child]);
  block.writeUInt16LE(block.length, 0);
  block.writeUInt16LE(isText ? bytes.length / 2 : bytes.length, 2);
  block.writeUInt16LE(isText ? 1 : 0, 4);
  return block;
}

function versionInfo({ display, name, version, number }) {
  // 四段都是 16 位，放不下的构建号只写在下面的文字里
  const [major, minor, patch, build] = [...version.split("."), number].map((part) => (Number(part) <= 0xffff ? Number(part) : 0));
  const numbers = [(major * 0x10000) + minor, (patch * 0x10000) + build];
  const fixed = Buffer.alloc(52);
  // 签名、结构版本、文件版本、产品版本、标志掩码、标志、系统（NT）、类型（应用）
  [0xfeef04bd, 0x10000, ...numbers, ...numbers, 0x3f, 0, 0x40004, 1].forEach((value, i) => fixed.writeUInt32LE(value, i * 4));
  const none = Buffer.alloc(0);
  const strings = {
    FileDescription: display, ProductName: display, FileVersion: `${version}+${number}`, ProductVersion: `${version}+${number}`,
    InternalName: name, OriginalFilename: `${name}.exe`,
  };
  const translation = Buffer.from([0x09, 0x04, 0xb0, 0x04]);
  return versionBlock("VS_VERSION_INFO", fixed, [
    versionBlock("StringFileInfo", none, [
      versionBlock("040904b0", none, Object.entries(strings).map(([key, value]) => versionBlock(key, value))),
    ]),
    versionBlock("VarFileInfo", none, [versionBlock("Translation", translation)]),
  ]);
}

// 把图标和版本信息写进可执行文件。资源管理器、任务栏和任务管理器显示的就是它们；编号 1 的图标也是托盘
// 的默认图标（platform/windows_host.h.inc）。
const WRITE_RESOURCES = String.raw`
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -Namespace Moonbow -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern IntPtr BeginUpdateResourceW(string file, bool discard);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool UpdateResourceW(IntPtr update, IntPtr type, IntPtr name, ushort language, byte[] data, int size);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool EndUpdateResourceW(IntPtr update, bool discard);
'@
function Check($ok) {
  if (!$ok) { throw (New-Object ComponentModel.Win32Exception ([Runtime.InteropServices.Marshal]::GetLastWin32Error())) }
}
$update = [Moonbow.Native]::BeginUpdateResourceW($env:MOONBOW_EXE, $false)
Check ($update -ne [IntPtr]::Zero)
function Put($type, $id, [byte[]]$data) {
  Check ([Moonbow.Native]::UpdateResourceW($update, [IntPtr]$type, [IntPtr]$id, 1033, $data, $data.Length))
}
Put 16 1 ([Convert]::FromBase64String($env:MOONBOW_VERSION_INFO))
if ($env:MOONBOW_ICON) {
  Add-Type -AssemblyName System.Drawing
  $source = [Drawing.Image]::FromFile($env:MOONBOW_ICON)
  $sizes = 16, 24, 32, 48, 64, 256
  $group = New-Object IO.MemoryStream
  $list = New-Object IO.BinaryWriter $group
  $list.Write([uint16]0); $list.Write([uint16]1); $list.Write([uint16]$sizes.Count)
  $id = 1
  foreach ($size in $sizes) {
    $bitmap = New-Object Drawing.Bitmap $size, $size
    $canvas = [Drawing.Graphics]::FromImage($bitmap)
    $canvas.InterpolationMode = 'HighQualityBicubic'
    $canvas.PixelOffsetMode = 'HighQuality'
    $canvas.DrawImage($source, 0, 0, $size, $size)
    $canvas.Dispose()
    $png = New-Object IO.MemoryStream
    $bitmap.Save($png, [Drawing.Imaging.ImageFormat]::Png)
    $data = $png.ToArray()
    Put 3 $id $data
    $list.Write([byte]($size % 256)); $list.Write([byte]($size % 256)); $list.Write([uint16]0)
    $list.Write([uint16]1); $list.Write([uint16]32); $list.Write([uint32]$data.Length); $list.Write([uint16]$id)
    $id++
  }
  $list.Flush()
  Put 14 1 $group.ToArray()
}
Check ([Moonbow.Native]::EndUpdateResourceW($update, $false))
`;

function writeResources(exe, info) {
  run("powershell.exe", ["-NoProfile", "-NonInteractive", "-EncodedCommand", Buffer.from(WRITE_RESOURCES, "utf16le").toString("base64")], {
    env: { ...process.env, MOONBOW_EXE: exe, MOONBOW_ICON: info.icon || "", MOONBOW_VERSION_INFO: versionInfo(info).toString("base64") },
  });
}

// moon 链接出的是控制台程序，双击时会多出一个黑窗口。改成窗口程序只要改 PE 头里的一个字段。
function hideConsole(exe) {
  const data = fs.readFileSync(exe);
  data.writeUInt16LE(2, data.readUInt32LE(0x3c) + 24 + 68);
  fs.writeFileSync(exe, data);
}

function sdlLibrary() {
  const { SDL3_DIR, LIB = "", PATH = "" } = process.env;
  const dirs = SDL3_DIR ? [path.join(SDL3_DIR, "lib", process.arch === "arm64" ? "arm64" : "x64")] : [...LIB.split(";"), ...PATH.split(";")];
  const found = dirs.filter(Boolean).map((dir) => path.join(dir, "SDL3.dll")).find((file) => fs.existsSync(file));
  return found || fail(`找不到 SDL3.dll，应用离不开它。请把 SDL3_DIR 指向 SDL3 VC 开发包${SDL3_DIR ? `（现在是 ${SDL3_DIR}）` : ""}`);
}

function windows(info) {
  const target = path.join(info.out, info.name);
  const exe = path.join(target, `${info.name}.exe`);
  fs.mkdirSync(target, { recursive: true });
  fs.copyFileSync(info.exe, exe);
  writeResources(exe, info);
  // 不用 SDL 的是命令行程序，要留着控制台。debug 也留着，println 的输出在里面
  if (fs.readFileSync(exe).includes("SDL3.dll")) {
    fs.copyFileSync(sdlLibrary(), path.join(target, "SDL3.dll"));
    if (info.mode !== "debug") hideConsole(exe);
  }
  placeFiles(info, target, "windows", path.basename(exe));
  return target;
}

// ---- Linux ----

// `ldd` 的输出里 SDL3 的那一行：[库名, 路径]，找不到库时路径是 "not found"，没用到时返回 undefined。
function sdlFromLdd(output) {
  const line = /^\s*(libSDL3\.so\S*) => (not found|\/.*?)(?: \(0x[0-9a-f]+\))?$/m.exec(output);
  return line ? [line[1], line[2]] : undefined;
}

function linux(info) {
  const target = path.join(info.out, info.name);
  const exe = path.join(target, info.name);
  fs.mkdirSync(target, { recursive: true });
  fs.copyFileSync(info.exe, exe);
  // SDL3 较新，不少发行版没有。build.js 让程序先在旁边的 lib/ 里找
  const sdl = sdlFromLdd(run("ldd", [info.exe], { env: { ...process.env, LC_ALL: "C" } }));
  if (sdl) {
    const [name, file] = sdl;
    if (file === "not found") fail(`找不到 ${name}，请检查 SDL3 是否装好`);
    fs.mkdirSync(path.join(target, "lib"));
    fs.copyFileSync(file, path.join(target, "lib", name));
  }
  if (info.mode === "release") {
    // GNU ld 的 map 只到目标文件，--analyze-size 要从符号表里找各个 MoonBit 包
    const size = process.env.MOONBOW_CODE_SIZE_DIRECTORY;
    if (size) fs.copyFileSync(exe, path.join(size, "main.unstripped"));
    run("strip", [exe]);
  }
  placeFiles(info, target, "linux", info.name);
  return target;
}

// ---- 打包 ----

// 应用资源和链接的注册文件。macOS 的由 macos.sh 放进 .app。
function placeFiles(info, target, system, exe) {
  assets.sync(info.app, path.join(target, assets.DIRECTORY));
  links.desktop(links.collect(info.app), path.join(target, links.DIRECTORY), system, exe);
}

function bundle(app, exe, name, artifacts) {
  const system = SYSTEMS[process.platform];
  const { MOONBOW_BUILD_MODE: mode, MOONBOW_BUILD_NAME: version, MOONBOW_BUILD_NUMBER: number } = process.env;
  const config = readConfig(app);
  const outputRoot = process.env.MOONBOW_OUTPUT_DIR
    ? path.resolve(app, process.env.MOONBOW_OUTPUT_DIR) : path.join(app, "_build");
  const info = {
    app, exe, name, mode, version, number, display: config.name ?? name, id: config.id, icon: config.icon,
    out: path.join(outputRoot, system, mode), work: path.join(path.dirname(artifacts), "app"),
  };
  // 改了名字以后旧的那份也清掉
  fs.rmSync(info.out, { recursive: true, force: true });
  fs.rmSync(info.work, { recursive: true, force: true });
  const target = { macos, windows, linux }[system](info);
  fs.rmSync(info.work, { recursive: true, force: true });
  fs.writeFileSync(artifacts, `${target}\n`);
  return target;
}

module.exports = { DesktopError, readConfig, versionInfo, sdlFromLdd, bundle };

if (require.main === module) {
  const [command, ...args] = process.argv.slice(2);
  try {
    if (command === "check" && args.length <= 1) readConfig(path.resolve(args[0] ?? "."));
    else if (command === "bundle" && args.length === 3) bundle(process.cwd(), ...args);
    else fail("用法：desktop.cjs check [应用目录] | bundle <可执行文件> <应用名> <产物清单>");
  } catch (error) {
    const expected = [DesktopError, assets.AssetError, links.LinkError].some((type) => error instanceof type);
    // 文件被占用等系统错误同样只显示原因
    if (!expected && !error.code) throw error;
    for (const line of error.message.split("\n")) console.error(`错误：${line}`);
    process.exit(1);
  }
}
