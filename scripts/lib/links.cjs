// moonbow.json 的 links：应用能打开的自定义协议和关联域名，写进各平台。校验规则只有这一份，见
// docs/links.md。
//
//   node links.cjs check [应用目录]
//     只校验声明，有问题时列出每一条并失败。
//   node links.cjs ios-needed <应用目录> <ios 工程目录>
//     声明了链接、或工程里还留着上次写入的内容时输出 1，脚本才去查 Xcode 的构建设置。
//   node links.cjs ios <应用目录> <ios 工程目录> <showBuildSettings 的 JSON>
//     写进工程的 Info.plist 和 entitlements。工程没有 entitlements 文件时建一份，输出要追加到
//     Moonbow.xcconfig 的设置。
//   node links.cjs ios-check <应用目录> <Info.plist> [entitlements 文件]
//     直接在 Xcode 里构建时，检查工程里的两个文件和声明是否一致，不改文件。
//   node links.cjs plist <应用目录> <Info.plist>
//   node links.cjs entitlements <应用目录> <entitlements 文件>
//     写进脚本自己生成的属性列表。
//   node links.cjs ohos <应用目录> <ohos 工程目录>
//     写进 module.json5，并检查 EntryAbility 转发了链接。
//   node links.cjs desktop <应用目录> <目标目录> <windows|linux> <可执行文件名>
//     目标目录（名字必须是 moonbow_links）放协议列表和注册脚本，输出它的路径。没有声明协议时
//     删除它，什么也不输出。
// Android 由 plugins-android.cjs 写进生成的 :moonbow 模块。
//
// 写进应用自己的工程文件时，内容放在一对标记之间，每次构建整段换掉，声明去掉以后整段删除，标记
// 以外的一个字节也不动。工程里已经手写的协议和域名不重复写。
const fs = require("fs");
const path = require("path");
const url = require("url");
const { syncDir } = require("./sync-dir.cjs");

const DIRECTORY = "moonbow_links";
const NOTE = "由 mb 按 moonbow.json 的 links 写入，不要手改";
const XML_MARK = { open: `<!-- moonbow:links ${NOTE} -->`, close: "<!-- /moonbow:links -->" };
const JSON5_MARK = { open: `/* moonbow:links ${NOTE} */`, close: "/* /moonbow:links */" };
const URL_TYPES = "CFBundleURLTypes";
const URL_NAME = "moonbow.links";
const DOMAINS = "com.apple.developer.associated-domains";

class LinkError extends Error {}
const fail = (message) => {
  throw new LinkError(message);
};

// ── 声明 ──

// 系统和浏览器自己处理的协议，应用抢不到，或者会让别的应用打不开。
const SYSTEM_SCHEMES = new Set(`http https ws wss ftp ftps file data blob about javascript view-source
  content intent market android-app package resource mailto tel sms mms smsto mmsto callto geo maps
  facetime facetime-audio facetime-prompt itms itms-apps itms-appss itms-beta itms-books itms-services
  app-settings prefs shareddocuments photos-redirect calshow webcal feed message shortcuts store settings
  ability dataability datashare storage shell search search-ms chrome edge rtsp ssh vnc smb afp x-man-page
  help sdk urn`.split(/\s+/));
const systemScheme = (scheme) => SYSTEM_SCHEMES.has(scheme) || /^(?:ms-|x-apple|com\.apple\.)/.test(scheme);

function schemeProblem(scheme) {
  if (/:|\//.test(scheme)) return "只写协议名，不要带 :// 和后面的部分";
  if (!/^[a-z][a-z0-9+.-]*$/i.test(scheme)) return "协议名以英文字母开头，只能有字母、数字、+、- 和 .（不能有下划线和中文）";
  if (scheme !== scheme.toLowerCase()) return "协议名要小写，系统按小写比较";
  if (scheme.length < 2) return "协议名太短，Windows 会当成盘符";
  if (scheme.length > 64) return "协议名不能超过 64 个字符";
  if (systemScheme(scheme)) {
    return scheme === "https" || scheme === "http"
      ? "这是系统的协议。要用网址打开应用，把域名写进 domains" : "这是系统的协议，请换成应用自己的，例如反写的域名 com.example.app";
  }
  return null;
}

function domainProblem(domain) {
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(domain)) return "只写域名，不要带 https://";
  if (/[/?#]/.test(domain)) return "只写域名，不要带路径。能打开哪些路径由网站上的关联文件决定";
  if (domain.includes(":")) return "只写域名，不要带端口";
  if (domain.includes("*")) return "不支持通配符，请逐个写出";
  if (/[^\x00-\x7f]/.test(domain)) {
    const ascii = url.domainToASCII(domain);
    return `国际化域名要写成 Punycode${ascii ? `：${ascii}` : ""}`;
  }
  if (domain !== domain.toLowerCase()) return "域名要小写";
  if (domain.length > 253 || !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$/.test(domain)) {
    return "不是有效的域名，应当像 example.com";
  }
  return null;
}

// 校验并返回 { schemes, domains }；没有声明时返回 null，有问题时一次列出全部。
function collect(app) {
  const file = path.join(app, "moonbow.json");
  if (!fs.existsSync(file)) return null;
  let config;
  try {
    config = JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    fail(`moonbow.json 不是有效的 JSON：${error.message}`);
  }
  const links = config?.links;
  if (links === undefined) return null;
  if (links === null || typeof links !== "object" || Array.isArray(links)) {
    fail('moonbow.json 的 links 应当是对象，例如 { "schemes": ["com.example.app"], "domains": ["example.com"] }');
  }
  const problems = [];
  for (const key of Object.keys(links)) {
    if (key !== "schemes" && key !== "domains") problems.push(`moonbow.json 的 links：未知字段 ${key}，只有 schemes 和 domains`);
  }
  const read = (key, check, example) => {
    const list = links[key];
    if (list === undefined) return [];
    if (!Array.isArray(list)) {
      problems.push(`moonbow.json 的 links.${key} 应当是数组，例如 ["${example}"]`);
      return [];
    }
    const seen = new Map();
    list.forEach((item, i) => {
      const at = `moonbow.json 的 links.${key}[${i}]`;
      if (typeof item !== "string" || item === "") {
        problems.push(`${at} 应当是非空的字符串`);
        return;
      }
      const problem = check(item);
      const same = item.toLowerCase();
      if (problem) problems.push(`${at} "${item}"：${problem}`);
      else if (seen.has(same)) problems.push(`${at} "${item}"：和 links.${key}[${seen.get(same)}] 重复`);
      else seen.set(same, i);
    });
    return [...seen.keys()];
  };
  const schemes = read("schemes", schemeProblem, "com.example.app");
  const domains = read("domains", domainProblem, "example.com");
  if (problems.length) fail(problems.join("\n"));
  return schemes.length || domains.length ? { schemes, domains } : null;
}

const NONE = { schemes: [], domains: [] };

// ── 标记 ──

// 去掉两个标记之间的内容，连同标记。标记以外原样保留。
function strip(text, mark, where) {
  for (;;) {
    const start = text.indexOf(mark.open);
    if (start < 0) {
      if (text.includes(mark.close)) fail(`${where} 里的 ${mark.close} 没有开头，请删掉它再构建`);
      return text;
    }
    const end = text.indexOf(mark.close, start);
    if (end < 0) fail(`${where} 里的 ${mark.open} 没有结尾，请删掉这一段再构建`);
    text = text.slice(0, start) + text.slice(end + mark.close.length);
  }
}

const insert = (text, at, region) => text.slice(0, at) + region + text.slice(at);

function writeIfChanged(file, text) {
  if (fs.existsSync(file) && fs.readFileSync(file, "utf8") === text) return false;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
  return true;
}

// ── XML ──

const TOKEN = /<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!\[CDATA\[[\s\S]*?\]\]>|<![A-Z][^>]*>|<(\/)?([A-Za-z_][\w:.-]*)((?:[^>"']|"[^"]*"|'[^']*')*?)(\/)?>/g;

const unescape = (text) =>
  text.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(lt|gt|quot|apos|amp));/gi, (_, hex, dec, name) =>
    name ? { lt: "<", gt: ">", quot: '"', apos: "'", amp: "&" }[name.toLowerCase()] : String.fromCodePoint(parseInt(hex ?? dec, hex ? 16 : 10)));

// 带位置的元素树。每个元素：name、attrs（原文）、start、end、inner（内容的起点）、close（结束标签的
// 起点，自闭合时等于 end）、children、selfClosing。
function parseXml(text, where) {
  const root = { name: "", children: [] };
  const stack = [root];
  const token = new RegExp(TOKEN.source, "g");
  let match;
  while ((match = token.exec(text))) {
    const [whole, closing, name, attrs, self] = match;
    if (!name) continue;
    if (closing) {
      const open = stack.pop();
      if (!open || open.name !== name) fail(`${where} 的 XML 标签不配对：</${name}>`);
      open.close = match.index;
      open.end = token.lastIndex;
      continue;
    }
    const element = { name, attrs, start: match.index, inner: token.lastIndex, children: [], selfClosing: Boolean(self) };
    stack[stack.length - 1].children.push(element);
    if (self) element.close = element.end = match.index + whole.length;
    else stack.push(element);
  }
  if (stack.length !== 1) fail(`${where} 的 XML 标签不配对：<${stack.pop().name}>`);
  return root;
}

const content = (text, element) => (element.selfClosing ? "" : unescape(text.slice(element.inner, element.close).trim()));

// ── 属性列表 ──

function plistDict(text, where) {
  const plist = text.startsWith("bplist") ? null : parseXml(text, where).children.find((e) => e.name === "plist");
  const dict = plist?.children[0];
  if (dict?.name !== "dict") fail(`${where} 不是 XML 格式的属性列表，先用 plutil -convert xml1 转换`);
  return dict;
}

function plistValue(text, dict, name) {
  for (let i = 0; i + 1 < dict.children.length; i += 2) {
    if (content(text, dict.children[i]) === name) return { key: dict.children[i], value: dict.children[i + 1] };
  }
  return null;
}

// 在 `name` 对应的数组末尾加上 `items`（每项是一段 XML），没有这个键时连键一起加。
function addToPlist(text, name, items, where) {
  if (!items.length) return text;
  const dict = plistDict(text, where);
  const found = plistValue(text, dict, name);
  const lines = (indent, list) => list.flatMap((item) => item.split("\n")).map((line) => `\n${indent}${line}`).join("");
  if (found) {
    const { value } = found;
    if (value.name !== "array") fail(`${where} 的 ${name} 应当是数组`);
    const region = `${XML_MARK.open}${lines("\t\t", items)}\n\t\t${XML_MARK.close}`;
    if (value.selfClosing) return text.slice(0, value.start) + `<array>${region}</array>` + text.slice(value.end);
    return insert(text, value.children.at(-1)?.end ?? value.inner, region);
  }
  const region = `${XML_MARK.open}\n\t<key>${name}</key>\n\t<array>${lines("\t\t", items)}\n\t</array>\n\t${XML_MARK.close}`;
  if (dict.selfClosing) return text.slice(0, dict.start) + `<dict>${region}</dict>` + text.slice(dict.end);
  return insert(text, dict.children.at(-1)?.end ?? dict.inner, region);
}

// Xcode 的属性列表编辑器保存时会丢掉注释。丢了标记的协议按名字认出来，去掉再重新写。
function stripUrlTypes(text, where) {
  text = strip(text, XML_MARK, where);
  if (!text.includes(URL_NAME)) return text;
  const found = plistValue(text, plistDict(text, where), URL_TYPES);
  if (found?.value.name !== "array") return text;
  const mine = found.value.children.filter((type) => {
    const name = type.name === "dict" && plistValue(text, type, "CFBundleURLName");
    return name && content(text, name.value) === URL_NAME;
  });
  if (!mine.length) return text;
  const cut = (from, to) => {
    while (from > 0 && /\s/.test(text[from - 1])) from--;
    text = text.slice(0, from) + text.slice(to);
  };
  if (mine.length === found.value.children.length) cut(found.key.start, found.value.end);
  else for (const type of mine.reverse()) cut(type.start, type.end);
  return text;
}

function infoPlist(text, links, where) {
  text = stripUrlTypes(text, where);
  if (!links.schemes.length) return text;
  const written = new Set();
  const types = plistValue(text, plistDict(text, where), URL_TYPES)?.value;
  for (const type of types?.children ?? []) {
    const schemes = type.name === "dict" && plistValue(text, type, "CFBundleURLSchemes")?.value;
    for (const scheme of schemes?.children ?? []) written.add(content(text, scheme).toLowerCase());
  }
  const schemes = links.schemes.filter((scheme) => !written.has(scheme));
  if (!schemes.length) return text;
  return addToPlist(text, URL_TYPES, [[
    "<dict>",
    "\t<key>CFBundleTypeRole</key>",
    "\t<string>Editor</string>",
    "\t<key>CFBundleURLName</key>",
    `\t<string>${URL_NAME}</string>`,
    "\t<key>CFBundleURLSchemes</key>",
    "\t<array>",
    ...schemes.map((scheme) => `\t\t<string>${scheme}</string>`),
    "\t</array>",
    "</dict>",
  ].join("\n")], where);
}

function entitlements(text, links, where) {
  text = strip(text, XML_MARK, where);
  if (!links.domains.length) return text;
  const written = plistValue(text, plistDict(text, where), DOMAINS)?.value;
  const have = new Set((written?.children ?? []).map((item) => content(text, item).toLowerCase()));
  const domains = links.domains.map((domain) => `applinks:${domain}`).filter((domain) => !have.has(domain));
  return addToPlist(text, DOMAINS, domains.map((domain) => `<string>${domain}</string>`), where);
}

// 按 `edit` 改一个文件，内容没变时不写。
function editFile(file, edit) {
  const text = fs.readFileSync(file);
  const where = path.basename(file);
  const source = text.toString("utf8");
  if (!Buffer.from(source, "utf8").equals(text)) fail(`${where} 不是 XML 格式的属性列表，先用 plutil -convert xml1 转换`);
  return writeIfChanged(file, edit(source, where));
}

// ── iOS ──

const OWN_ENTITLEMENTS = "Config/Moonbow.entitlements";
const EMPTY_PLIST = '<?xml version="1.0" encoding="UTF-8"?>\n' +
  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n' +
  '<plist version="1.0">\n<dict>\n</dict>\n</plist>\n';

function findFiles(dir, matches) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    if (["build", "DerivedData", "Pods", "_build"].includes(entry.name) || entry.name.startsWith(".")) return [];
    const file = path.join(dir, entry.name);
    return entry.isDirectory() ? findFiles(file, matches) : matches.test(entry.name) ? [file] : [];
  });
}

function iosNeeded(links, project) {
  return Boolean(links) || findFiles(project, /\.(?:plist|entitlements)$/)
    .some((file) => /moonbow[:.]links/.test(fs.readFileSync(file, "latin1")));
}

const IOS_FORWARD = `应用要转发收到的链接，SceneDelegate 里还没有。在 ios/Runner/AppDelegate.swift 里加上：

    // scene(_:willConnectTo:options:) 里，创建 GPUIViewController 之前
    GPUIEngine.shared.connect(session, connectionOptions)

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        GPUIEngine.shared.open(contexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        GPUIEngine.shared.open(userActivity)
    }

原来有 GPUIEngine.shared.plugins.open(...) 的，换成上面的写法，它会先交给插件。`;

// 返回要追加到 Moonbow.xcconfig 的行。
function ios(links, project, settings) {
  const declared = links ?? NONE;
  if (links) {
    const code = findFiles(project, /\.(?:swift|m|mm)$/)
      .map((file) => fs.readFileSync(file, "utf8").replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, "")).join("\n");
    if (!/gpui_ios_open_link\s*\(/.test(code) &&
        !(/\.connect\s*\(/.test(code) && (!links.schemes.length || /openURLContexts/.test(code)) &&
          (!links.domains.length || /continue\s+\w+\s*:\s*NSUserActivity/.test(code)))) {
      fail(IOS_FORWARD);
    }
  }
  const base = settings.PROJECT_DIR || project;
  const resolve = (value) => (value ? path.resolve(base, value) : null);
  const info = resolve(settings.INFOPLIST_FILE);
  if (info && fs.existsSync(info)) {
    if (editFile(info, (text, where) => infoPlist(text, declared, where))) console.error(`已按 moonbow.json 的 links 更新 ${settings.INFOPLIST_FILE}，请一起提交`);
  } else if (declared.schemes.length) {
    fail("工程没有设置 INFOPLIST_FILE，无法写入自定义协议。请在工程里加一份 Info.plist 并设置它");
  }
  const theirs = resolve(settings.CODE_SIGN_ENTITLEMENTS);
  const own = path.join(project, OWN_ENTITLEMENTS);
  if (theirs && theirs !== path.resolve(own)) {
    if (fs.existsSync(theirs)) {
      if (editFile(theirs, (text, where) => entitlements(text, declared, where))) console.error(`已按 moonbow.json 的 links 更新 ${settings.CODE_SIGN_ENTITLEMENTS}，请一起提交`);
    } else if (declared.domains.length) fail(`找不到 CODE_SIGN_ENTITLEMENTS 指定的 ${settings.CODE_SIGN_ENTITLEMENTS}`);
    return "";
  }
  // 工程没有自己的 entitlements：用 Config 里的一份。之后在 Xcode 里加的能力也写在它里面，照样保留。
  if (!fs.existsSync(own) && !declared.domains.length) return "";
  const text = entitlements(fs.existsSync(own) ? fs.readFileSync(own, "utf8") : EMPTY_PLIST, declared, OWN_ENTITLEMENTS);
  if (!plistDict(text, OWN_ENTITLEMENTS).children.length) {
    fs.rmSync(own, { force: true });
    return "";
  }
  if (writeIfChanged(own, text)) console.error(`已按 moonbow.json 的 links 更新 ${OWN_ENTITLEMENTS}，请一起提交`);
  // 只给应用自己的 target，扩展会继承工程级的设置
  const target = settings.TARGET_NAME || "Runner";
  return `MOONBOW_ENTITLEMENTS_${target.replace(/[^A-Za-z0-9_]/g, "_")} = ${OWN_ENTITLEMENTS}\n` +
    "CODE_SIGN_ENTITLEMENTS = $(MOONBOW_ENTITLEMENTS_$(TARGET_NAME:c99extidentifier))";
}

// ── Android ──

const attribute = (element, name) => {
  const match = new RegExp(`(?:^|\\s)${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`).exec(element.attrs);
  return match ? unescape(match[1] ?? match[2]) : undefined;
};

// 桌面图标启动的界面：{ name（完整类名）, element }。别名换成它指向的界面。
function launcherActivity(manifest, pkg, where) {
  const application = parseXml(manifest, where).children.find((e) => e.name === "manifest")
    ?.children.find((e) => e.name === "application");
  const list = (application?.children ?? []).filter((e) => e.name === "activity" || e.name === "activity-alias");
  const launcher = list.find((activity) => activity.children.some((filter) => {
    const names = filter.children.map((e) => attribute(e, "android:name"));
    return filter.name === "intent-filter" && names.includes("android.intent.action.MAIN") && names.includes("android.intent.category.LAUNCHER");
  }));
  if (!launcher) fail(`${where} 里没有 MAIN/LAUNCHER 的 activity，无法写入 moonbow.json 的 links`);
  const name = attribute(launcher, launcher.name === "activity" ? "android:name" : "android:targetActivity") ?? "";
  const element = launcher.name === "activity" ? launcher : list.find((e) => e.name === "activity" && attribute(e, "android:name") === name);
  return { name: name.startsWith(".") ? pkg + name : name.includes(".") ? name : `${pkg}.${name}`, element };
}

function androidFilters(links) {
  const filter = (attrs, data) => [
    `<intent-filter${attrs}>`,
    '    <action android:name="android.intent.action.VIEW" />',
    '    <category android:name="android.intent.category.DEFAULT" />',
    '    <category android:name="android.intent.category.BROWSABLE" />',
    ...data.map((item) => `    <data ${item} />`),
    "</intent-filter>",
  ];
  return [
    ...(links.schemes.length ? filter("", links.schemes.map((scheme) => `android:scheme="${scheme}"`)) : []),
    ...(links.domains.length ? filter(' android:autoVerify="true"', ['android:scheme="https"', ...links.domains.map((domain) => `android:host="${domain}"`)]) : []),
  ];
}

const reuses = (element) => /^(?:singleTop|singleTask|singleInstance|singleInstancePerTask)$/.test(attribute(element, "android:launchMode") ?? "");

// 生成的 :moonbow 模块的 Manifest 里要加的 activity，AGP 把它的 intent-filter 合并进应用的同名界面。
function androidComponent(app) {
  const links = collect(app);
  if (!links) return null;
  const project = path.join(app, "android");
  const file = path.join(project, "app/src/main/AndroidManifest.xml");
  if (!fs.existsSync(file)) fail(`找不到 ${file}，无法写入 moonbow.json 的 links`);
  const text = fs.readFileSync(file, "utf8");
  const gradle = ["build.gradle.kts", "build.gradle"].map((name) => path.join(project, "app", name)).find((f) => fs.existsSync(f));
  const pkg = /\bnamespace\s*=?\s*["']([^"']+)["']/.exec(gradle ? fs.readFileSync(gradle, "utf8") : "")?.[1] ??
    /<manifest\b[^>]*\spackage\s*=\s*["']([^"']+)["']/.exec(text)?.[1] ?? "";
  const { name, element } = launcherActivity(text, pkg, "AndroidManifest.xml");
  if (element && !reuses(element)) {
    fail(`AndroidManifest.xml 里 ${name} 的 android:launchMode 要设为 singleTask，否则每个链接都会再开一个界面`);
  }
  return [`<activity android:name="${name}" android:exported="true">`, ...androidFilters(links).map((line) => "    " + line), "</activity>"];
}

// 独立 APK：直接加进 Manifest 副本里的启动界面。
function androidManifest(app, manifest) {
  const links = collect(app);
  if (!links) return manifest;
  const { element } = launcherActivity(manifest, "", "AndroidManifest.xml");
  if (!element || element.selfClosing) fail("AndroidManifest.xml 里启动界面的写法不支持写入 moonbow.json 的 links");
  return insert(manifest, element.children.at(-1).end, androidFilters(links).map((line) => `\n            ${line}`).join(""));
}

// ── 鸿蒙 ──

// 带位置的 JSON5 解析，只取需要的部分：对象、数组、字符串，其余的值按原文保留。
function parseJson5(text, where) {
  let at = 0;
  const bad = () => fail(`${where} 不是有效的 JSON5（第 ${text.slice(0, at).split("\n").length} 行）`);
  const skip = () => {
    const space = /(?:\s|\/\/[^\n]*|\/\*[\s\S]*?\*\/)*/y;
    space.lastIndex = at;
    space.exec(text);
    at = space.lastIndex;
  };
  const string = () => {
    const literal = /"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'/y;
    literal.lastIndex = at;
    const match = literal.exec(text);
    if (!match) bad();
    at = literal.lastIndex;
    return match[0].slice(1, -1).replace(/\\(?:u([0-9a-fA-F]{4})|(\r\n|[\s\S]))/g, (_, hex, c) =>
      hex ? String.fromCharCode(parseInt(hex, 16)) : ({ n: "\n", r: "\r", t: "\t", b: "\b", f: "\f", v: "\v", "\n": "", "\r\n": "" }[c] ?? c));
  };
  const word = () => {
    const literal = /[^\s,:{}[\]"'/]+/y;
    literal.lastIndex = at;
    const match = literal.exec(text);
    if (!match) bad();
    at = literal.lastIndex;
    return match[0];
  };
  const value = () => {
    skip();
    const start = at;
    const open = text[at];
    if (open === '"' || open === "'") return { type: "string", value: string(), start, end: at };
    if (open !== "{" && open !== "[") return { type: "word", value: word(), start, end: at };
    const shut = open === "{" ? "}" : "]";
    const node = { type: open === "{" ? "object" : "array", items: [], start, end: 0, last: ++at, comma: true };
    for (;;) {
      skip();
      if (text[at] === shut) break;
      if (!node.comma) bad();
      let key;
      if (open === "{") {
        key = /["']/.test(text[at] ?? "") ? string() : word();
        skip();
        if (text[at++] !== ":") bad();
      }
      const item = value();
      node.items.push(key === undefined ? item : { key, value: item });
      node.last = item.end;
      skip();
      node.comma = text[at] === ",";
      if (node.comma) node.last = ++at;
    }
    node.end = ++at;
    return node;
  };
  const root = value();
  skip();
  if (at !== text.length) bad();
  return root;
}

const member = (node, key) => (node?.type === "object" ? node.items.find((item) => item.key === key)?.value : undefined);

// 往对象或数组末尾加内容：前面没有逗号时补上，逗号也算在标记里，去掉时不留痕迹。
const append = (text, node, body) => insert(text, node.last, `${JSON5_MARK.open}${node.comma ? "" : ","}${body} ${JSON5_MARK.close}`);

function moduleJson(text, links, where) {
  text = strip(text, JSON5_MARK, where);
  if (!links.schemes.length && !links.domains.length) return text;
  const module = member(parseJson5(text, where), "module");
  const main = member(module, "mainElement")?.value;
  const abilities = member(module, "abilities")?.items ?? [];
  const ability = abilities.find((item) => member(item, "name")?.value === main) ?? abilities[0];
  if (!ability) fail(`${where} 里没有 abilities，无法写入 moonbow.json 的 links`);
  const skills = member(ability, "skills");
  const written = (skills?.items ?? []).flatMap((skill) => (member(skill, "uris")?.items ?? []).map((uri) => ({
    scheme: member(uri, "scheme")?.value, host: member(uri, "host")?.value, verify: member(skill, "domainVerify")?.value === "true",
  })));
  const schemes = links.schemes.filter((scheme) => !written.some((uri) => uri.scheme === scheme && uri.host === undefined));
  const domains = links.domains.filter((domain) => !written.some((uri) => uri.scheme === "https" && uri.host === domain && uri.verify));
  const skill = (uris, verify) => JSON.stringify({
    entities: ["entity.system.browsable"], actions: ["ohos.want.action.viewData"], uris, ...(verify ? { domainVerify: true } : {}),
  });
  const added = [
    ...(schemes.length ? [skill(schemes.map((scheme) => ({ scheme })), false)] : []),
    ...(domains.length ? [skill(domains.map((host) => ({ scheme: "https", host })), true)] : []),
  ].map((line) => `\n        ${line}`).join(",");
  if (!added) return text;
  return skills ? append(text, skills, added) : append(text, ability, `\n      "skills": [${added}\n      ]`);
}

function ohos(links, project) {
  const main = path.join(project, "entry/src/main");
  const file = path.join(main, "module.json5");
  if (!fs.existsSync(file)) {
    if (links) fail(`找不到 ${file}，无法写入 moonbow.json 的 links`);
    return;
  }
  const text = fs.readFileSync(file, "utf8");
  if (links) {
    const entry = /["']?srcEntry["']?\s*:\s*["']([^"']+)["']/.exec(text)?.[1] ?? "./ets/entryability/EntryAbility.ets";
    const ability = path.join(main, entry);
    const code = (fs.existsSync(ability) ? fs.readFileSync(ability, "utf8") : "").replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, "");
    if (!["create", "newWant"].every((method) => new RegExp(`GPUIAbility\\.${method}\\s*\\(`).test(code))) {
      fail(`应用要转发收到的链接，${path.relative(project, ability)} 里还没有。加上导入，并在 onCreate 和 onNewWant 里调用：

  import { GPUIAbility } from '../gpui/GPUIAbility'

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    GPUIPlugins.attach(this.context)
    GPUIAbility.create(this.context, want)
  }

  onNewWant(want: Want): void {
    if (!GPUIPlugins.newWant(want)) GPUIAbility.newWant(want)
  }`);
    }
  }
  if (writeIfChanged(file, moduleJson(text, links ?? NONE, "module.json5"))) {
    console.error("已按 moonbow.json 的 links 更新 entry/src/main/module.json5，请一起提交");
  }
}

// ── Windows、Linux ──

const WINDOWS_KEY = (scheme) => `HKCU\\Software\\Classes\\${scheme}`;

function windowsFiles(schemes, exe) {
  // 批处理里 % 要写两遍
  const name = exe.replace(/%/g, "%%");
  const script = (lines) => Buffer.from(["@echo off", `rem ${NOTE}`, "chcp 65001 > nul", ...lines, ""].join("\r\n"));
  return [
    ["register.cmd", script([
      `for %%I in ("%~dp0..\\${name}") do set "MOONBOW_EXE=%%~fI"`,
      ...schemes.flatMap((scheme) => [
        `reg add "${WINDOWS_KEY(scheme)}" /ve /d "URL:${scheme}" /f > nul || exit /b 1`,
        `reg add "${WINDOWS_KEY(scheme)}" /v "URL Protocol" /d "" /f > nul || exit /b 1`,
        `reg add "${WINDOWS_KEY(scheme)}\\DefaultIcon" /ve /d "\\"%MOONBOW_EXE%\\",0" /f > nul || exit /b 1`,
        `reg add "${WINDOWS_KEY(scheme)}\\shell\\open\\command" /ve /d "\\"%MOONBOW_EXE%\\" \\"%%1\\"" /f > nul || exit /b 1`,
      ]),
      `echo 已为当前用户注册 ${schemes.join("、")}`,
    ])],
    ["unregister.cmd", script(schemes.map((scheme) => `reg delete "${WINDOWS_KEY(scheme)}" /f > nul 2>&1`))],
  ];
}

const shellQuote = (text) => `'${text.replace(/'/g, "'\\''")}'`;

function linuxFiles(schemes, exe) {
  const name = exe.replace(/\.exe$/, "");
  const id = `${schemes[0]}.desktop`;
  const types = schemes.map((scheme) => `x-scheme-handler/${scheme}`);
  const desktop = [
    "[Desktop Entry]", "Type=Application", "Version=1.0", `Name=${name}`, 'Exec="@EXEC@" %u',
    "Terminal=false", "NoDisplay=true", `MimeType=${types.join(";")};`, "",
  ].join("\n");
  const head = ["#!/bin/sh", `# ${NOTE}`, "set -eu", 'here=$(cd "$(dirname "$0")" && pwd -P)',
    'apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications', `id=${shellQuote(id)}`];
  const refresh = 'if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q "$apps" || :; fi';
  return [
    [id, Buffer.from(desktop)],
    ["register.sh", Buffer.from([...head,
      `exe=$(dirname "$here")/${shellQuote(exe)}`,
      '[ -x "$exe" ] || { echo "错误：找不到可执行文件 $exe" >&2; exit 1; }',
      "# Exec 里这些字符有特殊含义",
      "case \"$exe\" in *[\\\"\\`\\$\\\\]*) echo \"错误：安装路径里不能有引号、反引号、反斜杠和 \\$：$exe\" >&2; exit 1 ;; esac",
      'mkdir -p "$apps"',
      "exec=$(printf '%s' \"$exe\" | sed -e 's/%/%%/g' -e 's/[&|]/\\\\&/g')",
      'sed "s|@EXEC@|$exec|" "$here/$id" > "$apps/$id"',
      refresh,
      `for type in ${types.join(" ")}; do xdg-mime default "$id" "$type"; done`,
      `echo ${shellQuote(`已为当前用户注册 ${schemes.join("、")}`)}`, "",
    ].join("\n"))],
    ["unregister.sh", Buffer.from([...head, 'rm -f "$apps/$id"', refresh, ""].join("\n"))],
  ];
}

function desktop(links, dest, system, exe) {
  const target = path.resolve(dest);
  // 同步会删掉目标目录里多余的文件，名字不对时不动手
  if (path.basename(target) !== DIRECTORY) fail(`目标目录的名字应当是 ${DIRECTORY}：${dest}`);
  if (links?.domains.length) console.error("警告：moonbow.json 的 links.domains 在 Windows 和 Linux 上不起作用，这两个系统没有把域名关联到桌面程序的机制");
  if (!links?.schemes.length) {
    fs.rmSync(target, { recursive: true, force: true });
    return null;
  }
  const { schemes } = links;
  const files = new Map(system === "windows" ? windowsFiles(schemes, exe) : linuxFiles(schemes, exe));
  files.set("links.json", Buffer.from(JSON.stringify({ version: 1, schemes }) + "\n"));
  syncDir(target, files);
  return target;
}

// ── 命令行 ──

function main(argv) {
  const [command, ...args] = argv;
  const usage = (count) => args.length === count || fail(`${command} 需要 ${count} 个参数，见 links.cjs 开头的说明`);
  if (command === "check") {
    collect(path.resolve(args[0] ?? "."));
    return;
  }
  const links = args.length ? collect(path.resolve(args[0])) : null;
  switch (command) {
    case "ios-needed":
      usage(2);
      console.log(iosNeeded(links, args[1]) ? "1" : "0");
      break;
    case "ios": {
      usage(3);
      const list = JSON.parse(fs.readFileSync(args[2], "utf8"));
      const entry = list.find((item) => item.target === "Runner") ?? list[0];
      const lines = ios(links, path.resolve(args[1]), entry?.buildSettings ?? {});
      if (lines) console.log(lines);
      break;
    }
    case "ios-check": {
      const current = [infoPlist, entitlements].every((edit, i) => {
        const file = args[i + 1];
        if (!file) return i === 0 || !links?.domains.length;
        const text = fs.readFileSync(file, "utf8");
        if (!links && !/moonbow[:.]links/.test(text)) return true;
        return edit(text, links ?? NONE, path.basename(file)) === text;
      });
      if (!current) fail("工程里的 Info.plist 或 entitlements 和 moonbow.json 的 links 不一致，请先运行一次 mb build ios 更新它们");
      break;
    }
    case "plist":
      usage(2);
      editFile(args[1], (text, where) => infoPlist(text, links ?? NONE, where));
      break;
    case "entitlements":
      usage(2);
      editFile(args[1], (text, where) => entitlements(text, links ?? NONE, where));
      break;
    case "ohos":
      usage(2);
      ohos(links, path.resolve(args[1]));
      break;
    case "desktop": {
      usage(4);
      if (!["windows", "linux"].includes(args[2])) fail(`不支持的系统 ${args[2]}`);
      const target = desktop(links, args[1], args[2], args[3]);
      if (target) console.log(target);
      break;
    }
    default:
      fail("用法：links.cjs check|ios-needed|ios|ios-check|plist|entitlements|ohos|desktop ...");
  }
}

module.exports = {
  DIRECTORY, LinkError, collect, infoPlist, entitlements, ios, iosNeeded, androidComponent, androidManifest,
  moduleJson, ohos, desktop,
};

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof LinkError)) throw error;
    // 迁移说明里有要照抄的代码，只在第一行前面加“错误”
    const lines = error.message.split("\n");
    const listed = lines.every((line) => line.startsWith("moonbow.json 的 "));
    console.error(listed ? lines.map((line) => `错误：${line}`).join("\n") : `错误：${error.message}`);
    process.exit(1);
  }
}
