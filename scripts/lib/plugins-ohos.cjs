// 鸿蒙的插件接入，读 plugins.cjs 写出的 _build/moonbow/plugins-ohos.json。
//
//   node plugins-ohos.cjs host <结果文件> <ets/gpui 目录>
//     把插件的 .ets 复制到 <gpui>/plugins/<插件>/，生成 plugins/GeneratedPlugins.ets。框架宿主
//     由平台脚本另外复制，同步时保留 plugins/。
//   node plugins-ohos.cjs check <结果文件> <ohos 工程目录>
//     检查 module.json5 声明了插件需要的权限、EntryAbility 调用了 GPUIPlugins.attach。只读，
//     不改应用的 JSON5（回写会丢掉注释）。
const fs = require("fs");
const path = require("path");

class OhosError extends Error {}
const fail = (message) => {
  throw new OhosError(message);
};

const GENERATED = "GeneratedPlugins.ets";
const safeName = (id) => id.replace(/[^A-Za-z0-9_.-]/g, "_");

// 每个插件单独 try/catch，一个出错不影响其他插件。主类按名字导入，缺失时 ArkTS 编译失败。
function registrant(plugins) {
  const hosted = plugins.filter((p) => p.plugin);
  const lines = ["// 由 mb 生成，不要编辑。", "import { GPUIPluginRegistry } from '../GPUIPlugin'"];
  hosted.forEach((plugin, index) => {
    const file = plugin.files.find((f) => path.basename(f) === `${plugin.plugin}.ets`);
    const source = plugin.sources.find((dir) => file.startsWith(dir + path.sep));
    const rel = path.relative(source, file).split(path.sep).join("/").replace(/\.ets$/, "");
    lines.push(`import { ${plugin.plugin} as Plugin${index} } from './${safeName(plugin.id)}/${rel}'`);
  });
  lines.push("", "export function registerGeneratedPlugins(registry: GPUIPluginRegistry): void {");
  hosted.forEach((plugin, index) => {
    lines.push(
      "  try {",
      `    registry.add(${JSON.stringify(plugin.id)}, new Plugin${index}())`,
      "  } catch (error) {",
      `    console.error(\`GPUIPlugins: 插件 ${plugin.id} 创建失败 \${String(error)}\`)`,
      "  }",
    );
  });
  lines.push("}", "");
  return lines.join("\n");
}

function hostFiles(result) {
  const files = new Map();
  for (const plugin of result.plugins) {
    for (const file of plugin.files) {
      const source = plugin.sources.find((dir) => file.startsWith(dir + path.sep));
      files.set(path.join(safeName(plugin.id), path.relative(source, file)), fs.readFileSync(file));
    }
  }
  files.set(GENERATED, Buffer.from(registrant(result.plugins)));
  return files;
}

// 只改动内容变化的文件，删掉多余的，保留 hvigor 的增量编译。
function syncDir(dir, files) {
  const keep = new Set();
  for (const [rel, content] of files) {
    const file = path.join(dir, rel);
    keep.add(file);
    if (fs.existsSync(file) && fs.readFileSync(file).equals(content)) continue;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  const prune = (folder) => {
    for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
      const file = path.join(folder, entry.name);
      if (entry.isDirectory()) {
        prune(file);
        if (fs.readdirSync(file).length === 0) fs.rmdirSync(file);
      } else if (!keep.has(file)) fs.rmSync(file);
    }
  };
  if (fs.existsSync(dir)) prune(dir);
}

// 只提取 requestPermissions 数组中各对象自己的 name，忽略注释、reason 和嵌套对象。
function permissions(text) {
  const tokens = text.match(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\/|[\w.$]+|[{}\[\]:,]/g) || [];
  const words = tokens.filter((s) => !s.startsWith("/"));
  const bare = (s) => s?.replace(/^['"]|['"]$/g, "");
  const names = new Set();
  const start = words.findIndex((w, i) => bare(w) === "requestPermissions" && words[i+1] === ":" && words[i+2] === "[");
  if (start < 0) return names;
  let depth = 1;
  for (let i = start + 3; depth && i < words.length; i++) {
    const t = words[i];
    if (t === "[" || t === "{") depth++;
    else if (t === "]" || t === "}") depth--;
    else if (depth === 2 && bare(t) === "name" && words[i+1] === ":") names.add(bare(words[i+2]));
  }
  return names;
}

function check(result, project) {
  const problems = [];
  const main = path.join(project, "entry", "src", "main");
  const moduleFile = path.join(main, "module.json5");
  const moduleText = fs.existsSync(moduleFile) ? fs.readFileSync(moduleFile, "utf8") : "";
  const declared = permissions(moduleText);
  const missing = result.plugins.flatMap((p) => (p.permissions || []).map((name) => [name, p.id]))
    .filter(([name]) => !declared.has(name));
  if (missing.length) {
    problems.push(
      "entry/src/main/module.json5 的 requestPermissions 里缺少插件需要的权限（reason 引用应用自己的字符串资源）：\n" +
        missing.map(([name, id]) => `  - ${name}（${id}）`).join("\n"),
    );
  }
  if (result.plugins.some((p) => p.plugin)) {
    const entry = /["']?srcEntry["']?\s*:\s*["']([^"']+)["']/.exec(moduleText)?.[1] ?? "./ets/entryability/EntryAbility.ets";
    const file = path.join(main, entry);
    const text = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "";
    const code = text.replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, "");
    if (!["attach", "newWant", "foreground", "background"].every((method) => new RegExp(`GPUIPlugins\\.${method}\\s*\\(`).test(code))) {
      problems.push(
        `${path.relative(project, file)} 还没有接入插件。加上导入，并在 onCreate 里调用 attach、转发生命周期：\n\n` +
          "import { AbilityConstant, Want } from '@kit.AbilityKit'\n" +
          "import { GPUIPlugins } from '../gpui/GPUIPlugins'\n\n" +
          "  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {\n" +
          "    GPUIPlugins.attach(this.context)\n" +
          "  }\n\n" +
          "  onNewWant(want: Want): void { GPUIPlugins.newWant(want) }\n\n" +
          "  // 已有的 onForeground、onBackground 里分别加上：\n" +
          "  GPUIPlugins.foreground()\n" +
          "  GPUIPlugins.background()",
      );
    }
  }
  return problems;
}

function main(argv) {
  const [command, ...args] = argv;
  const load = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
  if (command === "host") syncDir(path.join(path.resolve(args[1]), "plugins"), hostFiles(load(args[0])));
  else if (command === "check") {
    const problems = check(load(args[0]), path.resolve(args[1]));
    if (problems.length) fail(`鸿蒙工程还不满足插件的要求：\n\n${problems.join("\n\n")}`);
  } else fail("用法：plugins-ohos.cjs host|check ...");
}

module.exports = { registrant, hostFiles, check, OhosError };

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof OhosError)) throw error;
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
