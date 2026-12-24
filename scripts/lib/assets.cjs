// 应用资源：读 moonbow.json 的 `assets` 和 `fonts`，校验声明，把文件放进安装包里的
// moonbow_assets 目录。各平台的脚本、mb 和开发会话都用这一份规则，约定见 docs/assets.md。
//
// 用法：
//   node assets.cjs check [应用目录]                     只校验声明
//   node assets.cjs sync [--always] [--touch 文件] <应用目录> <目标目录>
//     把目标目录（名字必须是 moonbow_assets）同步成声明的内容，清掉上次遗留的文件，输出它的
//     路径。没有声明时删除目标目录，什么也不输出；--always 时写一份空清单（Web 用）。目标目录有
//     变化时更新 --touch 指定的文件的时间（iOS 据此重新链接和签名）。
//
// 目标目录里 manifest.json 是清单，files/ 按资源名放文件，named/ 放名字不适合直接进安装包的
// 文件（非 ASCII、点或下划线开头等），名字和位置的对应写在清单里。
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { syncDir } = require("./sync-dir.cjs");

const DIRECTORY = "moonbow_assets";

class AssetError extends Error {}
const fail = (message) => {
  throw new AssetError(message);
};

// 系统和编辑器留下的文件，声明目录时跳过。点开头的文件同样跳过，要打包就单独声明那个文件。
const LITTER = /^(?:\.|thumbs\.db$|desktop\.ini$)/i;

// 能原样放进各平台安装包的路径段。Android 的打包工具会丢掉下划线开头的目录、CVS 和 *.scc，
// 把 *.gz 解压改名；Windows 不接受设备名和结尾的点；部分工具和网页服务器处理不好非 ASCII 名字。
const SAFE = /^(?!(?:con|prn|aux|nul|com\d|lpt\d)(?:\.|$)|cvs$|picasa\.ini$|thumbs\.db$)[a-z0-9-](?:[a-z0-9_.-]{0,98}[a-z0-9_-])?$/i;

function storedPath(name) {
  if (name.split("/").every((part) => SAFE.test(part)) && !/\.(?:gz|scc)$/i.test(name)) return `files/${name}`;
  const ext = path.posix.extname(name).toLowerCase();
  const digest = crypto.createHash("sha256").update(name).digest("hex").slice(0, 32);
  return `named/${digest}${/^\.[a-z0-9]{1,8}$/.test(ext) && ext !== ".gz" && ext !== ".scc" ? ext : ""}`;
}

// 资源名：相对应用根目录的路径，去掉开头的 assets/，和 @mbwatch 的规则一致。macOS 上的文件名
// 可能是分解形式（NFD），统一成 NFC，才和源码里写的名字对得上。
const assetName = (rel) => rel.replace(/^assets\//, "").normalize("NFC");

// 分辨率目录里的文件（`a/2.0x/b.png`）对应的主资源名和倍率。
function variantOf(name) {
  const match = /^((?:.*\/)?)(\d+(?:\.\d+)?)x\/([^/]+)$/.exec(name);
  return match && Number(match[2]) > 0 ? { main: match[1] + match[3], scale: Number(match[2]) } : null;
}

function readDeclaration(app) {
  const file = path.join(app, "moonbow.json");
  if (!fs.existsSync(file)) return null;
  let config;
  try {
    config = JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    fail(`moonbow.json 不是有效的 JSON：${error.message}`);
  }
  const { assets, fonts } = config ?? {};
  if (assets === undefined && fonts === undefined) return null;
  const text = (value) => typeof value === "string" && value.trim() !== "";
  if (assets !== undefined && !Array.isArray(assets)) fail('moonbow.json 的 assets 应当是数组，例如 ["assets/"]');
  (assets ?? []).forEach((item, i) => {
    if (!text(item)) fail(`moonbow.json 的 assets[${i}] 应当是目录或文件的路径`);
  });
  if (fonts !== undefined && !Array.isArray(fonts)) {
    fail('moonbow.json 的 fonts 应当是数组，例如 [{ "family": "Brand", "files": ["assets/fonts/brand.ttf"] }]');
  }
  const families = new Map();
  (fonts ?? []).forEach((font, i) => {
    const at = `moonbow.json 的 fonts[${i}]`;
    if (font === null || typeof font !== "object" || Array.isArray(font)) fail(`${at} 应当是对象`);
    for (const key of Object.keys(font)) {
      if (key !== "family" && key !== "files") fail(`${at}：未知字段 ${key}，只有 family 和 files`);
    }
    if (!text(font.family)) fail(`${at}.family 应当是字体族名`);
    if (font.family === "monospace") fail(`${at}.family 不能是 monospace，它表示系统的等宽字体`);
    if (!Array.isArray(font.files) || !font.files.length || !font.files.every(text)) {
      fail(`${at}.files 应当是字体文件路径的数组，至少一个`);
    }
    if (families.has(font.family)) {
      fail(`${at} 和 fonts[${families.get(font.family)}] 的 family 同名：${font.family}，请合并成一条`);
    }
    families.set(font.family, i);
  });
  return { assets: assets ?? [], fonts: fonts ?? [] };
}

const FONT_MAGIC = new Set(["00010000", "4f54544f", "74727565", "74746366"]); // TrueType、OTTO、true、ttcf

function fontProblem(file) {
  const head = Buffer.alloc(4);
  const fd = fs.openSync(file, "r");
  try {
    fs.readSync(fd, head, 0, 4, 0);
  } finally {
    fs.closeSync(fd);
  }
  if (FONT_MAGIC.has(head.toString("hex"))) return null;
  return /^wOF[F2]$/.test(head.toString("latin1")) ? "不支持 WOFF，请换成 .ttf、.otf 或 .ttc" : "不是 .ttf、.otf 或 .ttc 字体";
}

// 声明的全部资源：`entries` 每项是资源名、包内位置、相对应用根目录的源路径和源文件，按名字
// 排序；`fonts` 的 files 换成资源名。没有声明时返回 null，有问题时一次列出全部。
function collect(app) {
  const declared = readDeclaration(app);
  if (!declared) return null;
  const root = fs.realpathSync.native(app);
  const problems = [];
  const entries = new Map(); // 小写的资源名 → 条目

  const add = (rel, from) => {
    const name = assetName(rel);
    const other = entries.get(name.toLowerCase());
    if (!other) {
      entries.set(name.toLowerCase(), { name, stored: storedPath(name), rel, file: path.join(root, rel), from });
    } else if (other.rel !== rel) {
      const why = other.name === name ? `资源名都是 ${name}` : "资源名只差大小写，在 macOS 和 Windows 上会互相覆盖";
      problems.push(`${from}：${rel} 和 ${other.rel}（${other.from}）同名冲突，${why}`);
    }
  };

  // 解析一条路径。返回真实路径的状态；不能打包时记下原因，返回 null。
  const inspect = (rel, from) => {
    const file = path.join(root, rel);
    let real;
    try {
      real = fs.realpathSync.native(file);
    } catch (error) {
      if (error.code !== "ENOENT" && error.code !== "ENOTDIR" && error.code !== "ELOOP") throw error;
      const link = fs.lstatSync(file, { throwIfNoEntry: false })?.isSymbolicLink();
      problems.push(`${from}：${link ? `符号链接 ${rel} 指向的文件不存在` : `找不到 ${rel}`}`);
      return null;
    }
    const inside = path.relative(root, real);
    if (inside.startsWith(".." + path.sep) || inside === ".." || path.isAbsolute(inside)) {
      problems.push(`${from}：${rel} 指向应用目录以外的 ${real}`);
      return null;
    }
    return { real, inside: inside.split(path.sep).join("/"), stat: fs.statSync(real) };
  };

  const walk = (rel, from, parents) => {
    for (const child of fs.readdirSync(path.join(root, rel)).sort()) {
      if (LITTER.test(child)) continue;
      const item = `${rel}/${child}`;
      const found = inspect(item, from);
      if (!found) continue;
      if (found.stat.isFile()) add(item, from);
      else if (!found.stat.isDirectory()) problems.push(`${from}：${item} 不是普通文件`);
      else if (parents.includes(found.real)) problems.push(`${from}：符号链接 ${item} 指回了上级目录`);
      else walk(item, from, [...parents, found.real]);
    }
  };

  // 一条声明的路径，规范成相对应用根目录、用 / 分隔的写法。
  const declare = (text, from) => {
    if (text.includes("\\")) problems.push(`${from}：路径用 / 分隔，不用反斜杠`);
    else if (text.startsWith("/") || /^[A-Za-z]:/.test(text)) problems.push(`${from}：路径要相对应用根目录，不能是绝对路径`);
    else {
      const rel = path.posix.normalize(text).replace(/\/$/, "");
      if (rel === ".." || rel.startsWith("../")) problems.push(`${from}：路径跑出了应用目录`);
      else if (rel === ".") problems.push(`${from}：不能声明整个应用目录`);
      else {
        const found = inspect(rel, from);
        if (!found) return null;
        if (found.real === root) {
          problems.push(`${from}：不能声明整个应用目录`);
          return null;
        }
        // 大小写不敏感的文件系统上写错大小写也找得到，换到 Linux 上构建就找不到了。
        const same = (a, b) => a.normalize("NFC") === b.normalize("NFC");
        if (!same(found.inside, rel) && same(found.inside.toLowerCase(), rel.toLowerCase())) {
          problems.push(`${from}：大小写和磁盘上的 ${found.inside} 不一致`);
          return null;
        }
        return { rel, ...found };
      }
    }
    return null;
  };

  declared.assets.forEach((text, i) => {
    const from = `moonbow.json 的 assets[${i}] "${text}"`;
    const found = declare(text, from);
    if (!found) return;
    if (found.stat.isDirectory()) walk(found.rel, from, [root, found.real]);
    else if (text.endsWith("/")) problems.push(`${from}：${found.rel} 是文件，不是目录`);
    else if (found.stat.isFile()) add(found.rel, from);
    else problems.push(`${from}：${found.rel} 不是普通文件`);
  });
  const fonts = declared.fonts.map((font, i) => ({
    family: font.family,
    files: font.files.flatMap((text, j) => {
      const from = `moonbow.json 的 fonts[${i}].files[${j}] "${text}"`;
      const found = declare(text, from);
      if (!found) return [];
      const problem = found.stat.isFile() ? fontProblem(found.real) : "不是字体文件";
      if (problem) {
        problems.push(`${from}：${problem}`);
        return [];
      }
      add(found.rel, from);
      return [assetName(found.rel)];
    }),
  }));

  // 一个资源的名字不能同时是另一个资源的目录，同一张图的一个倍率也只能有一份。
  const scales = new Map();
  for (const entry of entries.values()) {
    const parts = entry.name.toLowerCase().split("/");
    for (let n = 1; n < parts.length; n++) {
      const other = entries.get(parts.slice(0, n).join("/"));
      if (other) problems.push(`${entry.from}：${entry.rel} 和 ${other.rel}（${other.from}）同名冲突，${other.name} 不能既是文件又是目录`);
    }
    const variant = variantOf(entry.name);
    if (!variant) continue;
    const key = `${variant.scale}x ${variant.main}`;
    const other = scales.get(key);
    if (other) problems.push(`${entry.from}：${entry.rel} 和 ${other.rel}（${other.from}）同名冲突，都是 ${variant.main} 的 ${variant.scale} 倍图`);
    scales.set(key, entry);
  }
  if (problems.length) fail([...new Set(problems)].join("\n"));
  const sorted = [...entries.values()].sort((a, b) => (a.name < b.name ? -1 : 1));
  return { entries: sorted, fonts };
}

// 清单，运行时的 @assets 按它找文件。`where` 给出一个条目的位置，默认是安装包里的路径。
function manifest(bundle, where = (entry) => entry.stored) {
  return {
    version: 1,
    files: Object.fromEntries(bundle.entries.map((entry) => [entry.name, where(entry)])),
    fonts: bundle.fonts,
  };
}

function sync(app, dest, { always = false, touch } = {}) {
  const target = path.resolve(dest);
  // 同步会删掉目标目录里多余的文件，名字不对时不动手。
  if (path.basename(target) !== DIRECTORY) fail(`目标目录的名字应当是 ${DIRECTORY}：${dest}`);
  const bundle = collect(app) ?? (always ? { entries: [], fonts: [] } : null);
  const changed = () => touch && fs.utimesSync(touch, new Date(), new Date());
  if (!bundle) {
    if (fs.existsSync(target)) {
      fs.rmSync(target, { recursive: true });
      changed();
    }
    return null;
  }
  const files = new Map(bundle.entries.map((entry) => [entry.stored, () => fs.readFileSync(entry.file)]));
  files.set("manifest.json", Buffer.from(JSON.stringify(manifest(bundle)) + "\n"));
  if (syncDir(target, files)) changed();
  return target;
}

function main(argv) {
  const [command, ...args] = argv;
  if (command === "check" && args.length <= 1) collect(path.resolve(args[0] ?? "."));
  else if (command === "sync") {
    const options = {};
    while (args[0]?.startsWith("--")) {
      const option = args.shift();
      if (option === "--always") options.always = true;
      else if (option === "--touch") options.touch = args.shift();
      else fail(`未知选项 ${option}`);
    }
    const [app, dest] = args;
    if (!app || !dest) fail("用法：assets.cjs sync [--always] [--touch 文件] <应用目录> <目标目录>");
    const target = sync(path.resolve(app), dest, options);
    if (target) console.log(target);
  } else fail("用法：assets.cjs check [应用目录] | sync [--always] [--touch 文件] <应用目录> <目标目录>");
}

module.exports = { DIRECTORY, AssetError, assetName, collect, manifest, storedPath, sync, variantOf };

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof AssetError)) throw error;
    for (const line of error.message.split("\n")) console.error(`错误：${line}`);
    process.exit(1);
  }
}
