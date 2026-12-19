// mb build ipa 的签名和导出选项。
//
//   node ios-signing.cjs plan <scheme.json> <alltargets.json> <导出方式> <输出目录>
//
// <scheme.json> 是 `xcodebuild -scheme … -showBuildSettings -json`，只列出 scheme 自己的
// target；嵌入的扩展要从工程的 `-alltargets` 里补：Apple 要求扩展的 Bundle ID 以宿主应用的
// Bundle ID 加点开头，按这条认出属于这个应用的扩展（<alltargets.json> 可以是 `-`）。对每个
// 应用和扩展 target，在本机装好的描述
// 文件里为每个 Bundle ID 找和导出方式相符、没过期、证书在钥匙串里的那一个：
// - 全部找到：写 Signing.xcconfig（archive 时用 -xcconfig 改成手动签名，每个 target
//   按自己的 Bundle ID 取描述文件）和手动签名的 ExportOptions.plist，输出 `manual`；
// - 一个都没找到：按工程自己的签名设置 archive，写自动签名的 ExportOptions.plist，
//   输出 `automatic`；
// - 只找到一部分：报错并列出缺的 Bundle ID。
const crypto = require("crypto");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");

// ── 属性列表 ──

function unescapeXml(text) {
  return text
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-fA-F]+);/g, (_, n) => String.fromCodePoint(parseInt(n, 16)))
    .replace(/&amp;/g, "&");
}

// XML 属性列表的最小解析：dict、array、string、integer、real、date、data、true、false。
// date 解析成 Date，data 解析成 Buffer。
function parsePlist(xml) {
  const tokens = xml.replace(/<\?xml[^>]*\?>|<!DOCTYPE[^>]*>|<!--[\s\S]*?-->/g, "")
    .match(/<[^>]+>|[^<]+/g) || [];
  let i = 0;
  const next = () => {
    while (i < tokens.length && !tokens[i].startsWith("<") && tokens[i].trim() === "") i++;
    return tokens[i++];
  };
  const text = (tag) => {
    let out = "";
    while (i < tokens.length && tokens[i] !== `</${tag}>`) out += tokens[i++];
    i++;
    return unescapeXml(out);
  };
  const value = (tag) => {
    if (tag === "<true/>") return true;
    if (tag === "<false/>") return false;
    if (tag === "<string/>") return "";
    if (tag === "<dict/>") return {};
    if (tag === "<array/>") return [];
    if (tag === "<dict>") {
      const out = {};
      for (;;) {
        const t = next();
        if (t === "</dict>") return out;
        if (t !== "<key>") throw new Error(`属性列表格式有误：${t}`);
        const key = text("key");
        out[key] = value(next());
      }
    }
    if (tag === "<array>") {
      const out = [];
      for (;;) {
        const t = next();
        if (t === "</array>") return out;
        out.push(value(t));
      }
    }
    const m = /^<(string|integer|real|date|data)>$/.exec(tag);
    if (!m) throw new Error(`属性列表格式有误：${tag}`);
    const raw = text(m[1]);
    switch (m[1]) {
      case "string": return raw;
      case "integer": return parseInt(raw, 10);
      case "real": return parseFloat(raw);
      case "date": return new Date(raw.trim());
      case "data": return Buffer.from(raw.replace(/\s+/g, ""), "base64");
    }
  };
  let t = next();
  if (t && t.startsWith("<plist")) t = next();
  return value(t);
}

function escapeXml(text) {
  return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function writePlist(object) {
  const lines = [];
  const emit = (v, indent) => {
    const pad = "\t".repeat(indent);
    if (typeof v === "boolean") lines.push(`${pad}<${v}/>`);
    else if (typeof v === "number") lines.push(`${pad}<integer>${v}</integer>`);
    else if (typeof v === "string") lines.push(`${pad}<string>${escapeXml(v)}</string>`);
    else if (Array.isArray(v)) {
      lines.push(`${pad}<array>`);
      for (const item of v) emit(item, indent + 1);
      lines.push(`${pad}</array>`);
    } else {
      lines.push(`${pad}<dict>`);
      for (const key of Object.keys(v)) {
        lines.push(`${pad}\t<key>${escapeXml(key)}</key>`);
        emit(v[key], indent + 1);
      }
      lines.push(`${pad}</dict>`);
    }
  };
  emit(object, 0);
  return '<?xml version="1.0" encoding="UTF-8"?>\n' +
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n' +
    `<plist version="1.0">\n${lines.join("\n")}\n</plist>\n`;
}

// ── 导出方式 ──

// Xcode 15.4 起 app-store、ad-hoc、development 改名为 app-store-connect、release-testing、
// debugging，两种写法都接受。
const METHODS = {
  "app-store": "app-store", "app-store-connect": "app-store",
  "ad-hoc": "ad-hoc", "release-testing": "ad-hoc",
  "development": "development", "debugging": "development",
  "enterprise": "enterprise",
};

function normalizeMethod(method) {
  const kind = METHODS[method];
  if (!kind) throw new Error(`导出方式只能是 app-store、ad-hoc、development 或 enterprise：${method}`);
  return kind;
}

// 写进 ExportOptions.plist 的名字：新版 Xcode 用新名字，免得打印弃用警告。
function exportMethodName(kind, xcodeVersion) {
  const [major, minor = 0] = String(xcodeVersion).split(".").map(Number);
  const modern = major > 15 || (major === 15 && minor >= 4);
  if (!modern) return kind;
  return { "app-store": "app-store-connect", "ad-hoc": "release-testing", development: "debugging" }[kind] || kind;
}

// ── 描述文件 ──

function profileKind(profile) {
  if (profile.ProvisionsAllDevices) return "enterprise";
  if (Array.isArray(profile.ProvisionedDevices)) {
    return profile.Entitlements && profile.Entitlements["get-task-allow"] ? "development" : "ad-hoc";
  }
  return "app-store";
}

function certificateHashes(profile) {
  return (profile.DeveloperCertificates || []).map((der) =>
    crypto.createHash("sha1").update(der).digest("hex").toUpperCase());
}

// 描述文件授权的 App ID 是否覆盖 `bundle`；精确匹配排在通配之前。
function appIdScore(profile, bundle) {
  const id = profile.Entitlements && profile.Entitlements["application-identifier"];
  if (typeof id !== "string") return 0;
  const dot = id.indexOf(".");
  const pattern = id.slice(dot + 1);
  if (pattern === bundle) return 2;
  if (pattern.endsWith("*") && bundle.startsWith(pattern.slice(0, -1))) return 1;
  return 0;
}

// targets：[{ bundle, team }]；profiles：解析好的描述文件；identities：钥匙串里能签名的证书
// SHA-1。返回 { found: Map<bundle, profile>, missing: [bundle], identity, team }。
function matchProfiles(targets, profiles, kind, identities, now = new Date()) {
  const found = new Map();
  const missing = [];
  for (const target of targets) {
    const candidates = profiles
      .filter((p) => (p.Platform || ["iOS"]).includes("iOS"))
      .filter((p) => profileKind(p) === kind)
      .filter((p) => !p.ExpirationDate || p.ExpirationDate > now)
      .filter((p) => !target.team || (p.TeamIdentifier || []).includes(target.team))
      .filter((p) => certificateHashes(p).some((h) => identities.includes(h)))
      .map((p) => ({ p, score: appIdScore(p, target.bundle) }))
      .filter((c) => c.score > 0)
      .sort((a, b) => b.score - a.score || (b.p.CreationDate || 0) - (a.p.CreationDate || 0));
    if (candidates.length) found.set(target.bundle, candidates[0].p);
    else missing.push(target.bundle);
  }
  let identity, team;
  if (found.size) {
    const sets = [...found.values()].map(certificateHashes);
    identity = identities.find((h) => sets.every((s) => s.includes(h)));
    const teams = new Set([...found.values()].map((p) => (p.TeamIdentifier || [])[0]));
    team = teams.size === 1 ? [...teams][0] : undefined;
  }
  return { found, missing, identity, team };
}

// ── 工程 ──

// 要签名的 target：scheme 里的应用和扩展，加上工程里 Bundle ID 以这些应用的 Bundle ID
// 加点开头的扩展（嵌入的 PacketTunnel、Widget 等）。
function signableTargets(schemeSettings, allSettings = []) {
  const out = [];
  const seen = new Set();
  const add = (entry) => {
    const s = entry.buildSettings || {};
    if (!["app", "appex"].includes(s.WRAPPER_EXTENSION)) return;
    const bundle = s.PRODUCT_BUNDLE_IDENTIFIER;
    if (!bundle || seen.has(bundle)) return;
    seen.add(bundle);
    out.push({ target: entry.target, bundle, team: s.DEVELOPMENT_TEAM || "" });
  };
  for (const entry of schemeSettings) add(entry);
  const hosts = out.map((t) => t.bundle + ".");
  for (const entry of allSettings) {
    const bundle = (entry.buildSettings || {}).PRODUCT_BUNDLE_IDENTIFIER || "";
    if (hosts.some((h) => bundle.startsWith(h))) add(entry);
  }
  return out;
}

function signingXcconfig(found, identity, team) {
  const lines = [
    "// 由 mb build ipa 生成：按导出方式手动签名，每个 target 用自己 Bundle ID 的描述文件。",
    "CODE_SIGN_STYLE = Manual",
    `DEVELOPMENT_TEAM = ${team}`,
    `CODE_SIGN_IDENTITY = ${identity}`,
    `CODE_SIGN_IDENTITY[sdk=iphoneos*] = ${identity}`,
    "PROVISIONING_PROFILE_SPECIFIER = $(MOONBOW_PROFILE_$(PRODUCT_BUNDLE_IDENTIFIER:identifier))",
    "PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = $(MOONBOW_PROFILE_$(PRODUCT_BUNDLE_IDENTIFIER:identifier))",
  ];
  for (const [bundle, profile] of found) {
    lines.push(`MOONBOW_PROFILE_${bundle.replace(/[^A-Za-z0-9_]/g, "_")} = ${profile.Name}`);
  }
  return lines.join("\n") + "\n";
}

function exportOptions({ kind, xcodeVersion, team, manual, found, identity }) {
  const options = { method: exportMethodName(kind, xcodeVersion), destination: "export" };
  if (team) options.teamID = team;
  if (manual) {
    options.signingStyle = "manual";
    options.signingCertificate = identity;
    options.provisioningProfiles = Object.fromEntries([...found].map(([b, p]) => [b, p.Name]));
  } else {
    options.signingStyle = "automatic";
  }
  if (kind === "app-store") {
    options.uploadSymbols = true;
    options.manageAppVersionAndBuildNumber = false;
  }
  options.stripSwiftSymbols = true;
  return options;
}

// ── 本机环境 ──

function installedProfiles() {
  const dirs = [
    path.join(os.homedir(), "Library/Developer/Xcode/UserData/Provisioning Profiles"),
    path.join(os.homedir(), "Library/MobileDevice/Provisioning Profiles"),
  ];
  const out = [];
  for (const dir of dirs) {
    if (!fs.existsSync(dir)) continue;
    for (const file of fs.readdirSync(dir)) {
      if (!file.endsWith(".mobileprovision")) continue;
      try {
        const xml = execFileSync("security", ["cms", "-D", "-i", path.join(dir, file)],
          { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
        out.push(parsePlist(xml));
      } catch {
        // 损坏或无法解码的描述文件跳过。
      }
    }
  }
  return out;
}

function keychainIdentities() {
  const text = execFileSync("security", ["find-identity", "-v", "-p", "codesigning"], { encoding: "utf8" });
  return [...text.matchAll(/^\s*\d+\)\s+([0-9A-F]{40})\s/gm)].map((m) => m[1]);
}

function xcodeVersion() {
  const text = execFileSync("xcodebuild", ["-version"], { encoding: "utf8" });
  return (/Xcode\s+([\d.]+)/.exec(text) || [, "0"])[1];
}

function plan(schemeFile, allFile, method, outDir) {
  const kind = normalizeMethod(method);
  const all = allFile === "-" ? [] : JSON.parse(fs.readFileSync(allFile, "utf8"));
  const targets = signableTargets(JSON.parse(fs.readFileSync(schemeFile, "utf8")), all);
  if (!targets.length) throw new Error("scheme 里没有应用 target");
  const result = matchProfiles(targets, installedProfiles(), kind, keychainIdentities());
  fs.mkdirSync(outDir, { recursive: true });
  const version = xcodeVersion();
  const projectTeam = targets.find((t) => t.team)?.team;
  const manual = result.missing.length === 0 && result.identity && result.team;
  if (!manual && result.found.size) {
    const lines = [...result.found].map(([b, p]) => `  ${b}：${p.Name}`);
    throw new Error(
      `只找到部分 target 的 ${kind} 描述文件：\n${lines.join("\n")}\n` +
      `缺少：${result.missing.join("、")}\n` +
      "请安装缺少的描述文件（和已找到的用同一个证书），或用 --export-options-plist 指定导出选项");
  }
  if (manual) fs.writeFileSync(path.join(outDir, "Signing.xcconfig"), signingXcconfig(result.found, result.identity, result.team));
  else fs.rmSync(path.join(outDir, "Signing.xcconfig"), { force: true });
  const options = exportOptions({
    kind, xcodeVersion: version, team: manual ? result.team : projectTeam,
    manual, found: result.found, identity: result.identity,
  });
  fs.writeFileSync(path.join(outDir, "ExportOptions.plist"), writePlist(options));
  if (manual) {
    for (const t of targets) console.error(`  ${t.bundle} → ${result.found.get(t.bundle).Name}`);
  }
  return manual ? "manual" : "automatic";
}

module.exports = {
  parsePlist, writePlist, normalizeMethod, exportMethodName, profileKind, appIdScore,
  matchProfiles, signableTargets, signingXcconfig, exportOptions, certificateHashes,
};

if (require.main === module) {
  const [command, ...args] = process.argv.slice(2);
  try {
    if (command !== "plan" || args.length !== 4) {
      throw new Error("用法：ios-signing.cjs plan <scheme.json> <alltargets.json|-> <导出方式> <输出目录>");
    }
    console.log(plan(...args));
  } catch (error) {
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
