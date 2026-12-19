// mb create 调用：把 templates/ 下选中平台的原生工程复制到应用根目录。
// 用法：node create.cjs <应用根目录> <应用名> <组织标识> <平台>...
// 平台目录已存在时拒绝覆盖。模板里的 __BUNDLE_ID__、__ANDROID_ID__、__DISPLAY_NAME__
// 换成对应的值。
const fs = require("fs");
const path = require("path");

const PLATFORMS = ["ios", "android", "ohos"];

function identifiers(name, org) {
  if (!/^[A-Za-z][A-Za-z0-9_-]*$/.test(name)) throw new Error(`无效的应用名：${name}`);
  if (!/^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z][A-Za-z0-9_-]*)*$/.test(org)) {
    throw new Error(`无效的组织标识：${org}，应当像 com.example`);
  }
  const lower = name.toLowerCase();
  // iOS 的 Bundle ID 不能有下划线；Android 的包名和鸿蒙的 bundleName 每段不能有连字符。
  return {
    __BUNDLE_ID__: `${org}.${lower.replaceAll("_", "-")}`,
    __ANDROID_ID__: `${org.replaceAll("-", "_")}.${lower.replaceAll("-", "_")}`,
    __OHOS_BUNDLE_ID__: `${org.replaceAll("-", "_")}.${lower.replaceAll("-", "_")}`,
    __DISPLAY_NAME__: name,
  };
}

function substitutions(platform, ids) {
  // 鸿蒙模板沿用 __BUNDLE_ID__，取值和 Android 一样不含连字符。
  if (platform === "ohos") return { ...ids, __BUNDLE_ID__: ids.__OHOS_BUNDLE_ID__ };
  return ids;
}

function copyTree(from, to, values) {
  fs.mkdirSync(to, { recursive: true });
  for (const entry of fs.readdirSync(from, { withFileTypes: true })) {
    if (entry.name === ".DS_Store" || entry.name === "xcuserdata") continue;
    const src = path.join(from, entry.name);
    // 发布包不带隐藏文件，模板里存成 gitignore，复制时改回 .gitignore。
    const dst = path.join(to, entry.name === "gitignore" ? ".gitignore" : entry.name);
    if (entry.isDirectory()) {
      copyTree(src, dst, values);
      continue;
    }
    const data = fs.readFileSync(src);
    const binary = data.includes(0);
    let out = data;
    if (!binary) {
      let text = data.toString("utf8");
      for (const [key, value] of Object.entries(values)) text = text.replaceAll(key, value);
      out = Buffer.from(text, "utf8");
    }
    fs.writeFileSync(dst, out, { flag: "wx", mode: fs.statSync(src).mode & 0o777 });
  }
}

function create(root, name, org, platforms, templates) {
  for (const platform of platforms) {
    if (!PLATFORMS.includes(platform)) throw new Error(`不支持的平台 ${platform}`);
    if (fs.existsSync(path.join(root, platform))) {
      throw new Error(`${path.join(root, platform)} 已存在，不会覆盖`);
    }
  }
  const ids = identifiers(name, org);
  for (const platform of platforms) {
    copyTree(path.join(templates, platform), path.join(root, platform), substitutions(platform, ids));
  }
  return ids;
}

module.exports = { create, identifiers };

if (require.main === module) {
  const [root, name, org, ...platforms] = process.argv.slice(2);
  try {
    create(path.resolve(root), name, org, platforms, path.join(__dirname, "../../templates"));
  } catch (error) {
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
