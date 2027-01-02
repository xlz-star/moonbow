// Windows 桌面的插件注册代码生成与 MSVC 构建集成。读 plugins.cjs 写出的
// _build/moonbow/plugins-windows.json 的结果（或 prepare 返回的 result）。
//
//   node plugins-windows.cjs generate <结果文件> <输出目录>
//   node plugins-windows.cjs build <结果文件> <框架目录> [应用目录]
//
// 生成的 GeneratedWindowsPlugins.c/.h 按插件 id 排序，每个入口独立失败隔离（入口返回非零
// 或抛出结构化异常时记日志并继续）；不执行插件提供的任何脚本。
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { execFileSync } = require("child_process");

class WindowsPluginError extends Error {}
const fail = (message) => {
  throw new WindowsPluginError(message);
};

const GENERATED_C = "GeneratedWindowsPlugins.c";
const GENERATED_H = "GeneratedWindowsPlugins.h";
const C_IDENTIFIER = /^[A-Za-z_][A-Za-z0-9_]*$/;
const cString = (text) => JSON.stringify(text);

function writeIfChanged(file, text) {
  if (fs.existsSync(file) && fs.readFileSync(file, "utf8") === text) return false;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
  return true;
}

function hostedPlugins(plugins) {
  return plugins
    .filter((plugin) => plugin && plugin.plugin)
    .slice()
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

function generatedHeader() {
  return [
    "// 由 mb 生成，不要编辑。",
    "#ifndef MOONBOW_GENERATED_WINDOWS_PLUGINS_H",
    "#define MOONBOW_GENERATED_WINDOWS_PLUGINS_H",
    "",
    "#include <stdint.h>",
    "#include <moonbow/plugin.h>",
    "",
    "#ifdef __cplusplus",
    'extern "C" {',
    "#endif",
    "",
    "int32_t moonbow_generated_windows_plugins_count(void);",
    "int32_t moonbow_generated_windows_plugins_register(const MoonbowPluginApi *api);",
    "",
    "#ifdef __cplusplus",
    "}",
    "#endif",
    "",
    "#endif",
    "",
  ].join("\n");
}

function generatedSource(plugins) {
  const hosted = hostedPlugins(plugins);
  for (const plugin of hosted) {
    if (typeof plugin.plugin !== "string" || !C_IDENTIFIER.test(plugin.plugin)) {
      fail(`${plugin.id}：windows.plugin 不是合法的 C 标识符：${plugin.plugin}`);
    }
  }
  const lines = [
    "// 由 mb 生成，不要编辑。",
    "#include <stdint.h>",
    "#include <stdio.h>",
    "#include <moonbow/plugin.h>",
    "",
  ];
  for (const plugin of hosted) {
    lines.push(`extern int32_t ${plugin.plugin}(const MoonbowPluginApi *api);`);
  }
  if (!hosted.length) {
    lines.push("", "int32_t moonbow_generated_windows_plugins_count(void) { return 0; }", "");
    lines.push("int32_t moonbow_generated_windows_plugins_register(const MoonbowPluginApi *api) {");
    lines.push("  (void)api;");
    lines.push("  return 0;");
    lines.push("}");
    lines.push("");
    return lines.join("\n");
  }
  lines.push(
    "",
    `int32_t moonbow_generated_windows_plugins_count(void) { return ${hosted.length}; }`,
    "",
    "int32_t moonbow_generated_windows_plugins_register(const MoonbowPluginApi *api) {",
    `  static MoonbowPluginApi plugin_apis[${hosted.length}];`,
    "  int32_t ok = 0;",
    "  char message[256];",
    "  if (!api || !api->host) return 0;",
  );
  hosted.forEach((plugin, index) => {
    lines.push(
      "  {",
      `    plugin_apis[${index}] = *api;`,
      `    plugin_apis[${index}].plugin_id = ${cString(plugin.id)};`,
      "    int32_t rc = -1;",
      "#if defined(_MSC_VER) && !defined(__clang__)",
      "    __try {",
      `      rc = ${plugin.plugin}(&plugin_apis[${index}]);`,
      "    } __except (1) {",
      "      rc = -1;",
      "    }",
      "#else",
      `    rc = ${plugin.plugin}(&plugin_apis[${index}]);`,
      "#endif",
      "    if (rc == 0) {",
      "      ok += 1;",
      "    } else {",
      `      snprintf(message, sizeof(message), "插件 ${plugin.id} 注册失败（返回 %d）", (int)rc);`,
      "      if (api->log) api->log(api->host, MOONBOW_PLUGIN_LOG_ERROR, message);",
      "    }",
      "  }",
    );
  });
  lines.push("  return ok;", "}", "");
  return lines.join("\n");
}

// 收集一个平台结果里所有需要编译的 Windows 宿主 C 源和头文件。
function sourceFiles(plugins) {
  const cFiles = [];
  const hFiles = [];
  const seen = new Set();
  for (const plugin of plugins) {
    for (const file of plugin.files || []) {
      const resolved = path.resolve(file);
      if (seen.has(resolved)) continue;
      seen.add(resolved);
      const ext = path.extname(resolved).toLowerCase();
      if (ext === ".c") cFiles.push(resolved);
      else if (ext === ".h") hFiles.push(resolved);
    }
  }
  return { cFiles: cFiles.sort(), hFiles: hFiles.sort() };
}

function includeDirectories(result, frameworkRoot) {
  const dirs = [
    path.join(frameworkRoot, "include"),
    path.join(result.app, "_build", "moonbow", "windows"),
  ];
  for (const plugin of result.plugins) {
    for (const dir of plugin.sources || []) dirs.push(path.resolve(dir));
    for (const file of plugin.files || []) dirs.push(path.dirname(path.resolve(file)));
  }
  const unique = [];
  for (const dir of dirs) if (!unique.includes(dir)) unique.push(dir);
  return unique;
}

function writeFiles(result, outDir) {
  const output = path.resolve(outDir || path.join(result.app, "_build", "moonbow", "windows"));
  fs.mkdirSync(output, { recursive: true });
  const source = generatedSource(result.plugins || []);
  const header = generatedHeader();
  const changed = [];
  if (writeIfChanged(path.join(output, GENERATED_C), source)) changed.push(GENERATED_C);
  if (writeIfChanged(path.join(output, GENERATED_H), header)) changed.push(GENERATED_H);
  return {
    dir: output,
    cFile: path.join(output, GENERATED_C),
    hFile: path.join(output, GENERATED_H),
    changed,
    hosted: hostedPlugins(result.plugins || []),
  };
}

function sanitize(name) {
  return name.replace(/[^A-Za-z0-9_.-]/g, "_");
}

// 构造编译任务和对象文件路径。run 可注入用于测试。
function prepareObjects(result, options = {}) {
  const frameworkRoot = path.resolve(options.frameworkRoot || process.env.MOONBOW_ROOT || path.resolve(__dirname, "../.."));
  const generated = writeFiles(result);
  const sources = sourceFiles(result.plugins || []);
  const includeDirs = includeDirectories(result, frameworkRoot);
  const includeFlags = includeDirs.map((dir) => `/I${dir}`);
  const plugins = hostedPlugins(result.plugins || []);
  const compileInputs = [
    { file: generated.cFile, name: "GeneratedWindowsPlugins.obj", kind: "generated" },
  ];
  let pluginIndex = 0;
  const sortedPlugins = [...(result.plugins || [])].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  for (const plugin of sortedPlugins) {
    const files = (plugin.files || []).filter((file) => path.extname(file).toLowerCase() === ".c").map((file) => path.resolve(file)).sort();
    files.forEach((file, fileIndex) => {
      compileInputs.push({
        file,
        name: `plugin-${pluginIndex}-${fileIndex}-${sanitize(path.basename(file, path.extname(file)))}.obj`,
        kind: "plugin",
      });
    });
    if (files.length || plugin.plugin) pluginIndex += 1;
  }
  // 去重（同一 C 源被多个插件引用时只编一次）。
  const uniqueInputs = [];
  const seen = new Set();
  for (const input of compileInputs) {
    if (seen.has(input.file)) continue;
    seen.add(input.file);
    uniqueInputs.push(input);
  }
  const hash = crypto.createHash("sha256");
  hash.update("moonbow-windows-plugins-v1\0");
  hash.update(JSON.stringify({ includeFlags, flags: ["/nologo", "/c", "/utf-8", "/std:c11", "/experimental:c11atomics"] }));
  hash.update("\0");
  const frameworkHeaders = [
    path.join(frameworkRoot, "include", "moonbow", "plugin.h"),
    path.join(frameworkRoot, "include", "moonbow", "channel_codec.h"),
  ];
  for (const file of [generated.cFile, generated.hFile, ...frameworkHeaders, ...sources.cFiles, ...sources.hFiles]) {
    hash.update(path.basename(file));
    hash.update("\0");
    hash.update(fs.existsSync(file) ? fs.readFileSync(file) : Buffer.alloc(0));
    hash.update("\0");
  }
  const digest = hash.digest("hex").slice(0, 16);
  const objectDir = path.join(result.app, "_build", "moonbow", "windows", "obj", digest);
  const objects = uniqueInputs.map((input) => path.join(objectDir, input.name));
  const compiler = options.cl || process.env.MOONBOW_WINDOWS_CL || process.env.MOONBOW_CL || (process.platform === "win32" ? "cl.exe" : "cl");
  const commands = uniqueInputs.map((input, index) => ({
    command: compiler,
    args: [
      "/nologo",
      "/c",
      "/utf-8",
      "/std:c11",
      "/experimental:c11atomics",
      ...includeFlags,
      `/Fo${objects[index]}`,
      input.file,
    ],
  }));
  return { generated, sources, includeDirs, objectDir, objects, commands, compiler, digest, hosted: plugins };
}

function defaultRun(command, args, options = {}) {
  try {
    return execFileSync(command, args, {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
      ...options,
    });
  } catch (error) {
    const output = [error.stdout, error.stderr].filter(Boolean).join("").trim();
    fail(`编译 Windows 插件失败（${command}）：${output || error.message}`);
  }
}

// 生成并（必要时）用 MSVC 编译 GeneratedWindowsPlugins.c 与插件 C 源为 .obj。
function build(result, options = {}) {
  const prepared = prepareObjects(result, options);
  const run = options.run || defaultRun;
  const stale = prepared.objects.some((obj) => !fs.existsSync(obj));
  if (stale) {
    fs.mkdirSync(prepared.objectDir, { recursive: true });
    for (const { command, args } of prepared.commands) {
      run(command, args, { cwd: result.app });
    }
    const missing = prepared.objects.filter((obj) => !fs.existsSync(obj));
    if (missing.length) {
      fail(`Windows 插件编译没有产生目标文件（编译器未真正执行？）：${missing.join("、")}`);
    }
  }
  return prepared;
}

function desktopEnv(result, options = {}) {
  if (result.platform !== "windows") fail("desktopEnv 只处理 windows 平台结果");
  const built = build(result, options);
  const env = {
    INCLUDE: [...built.includeDirs, options.env?.INCLUDE || process.env.INCLUDE].filter(Boolean).join(";"),
  };
  return { env, objects: built.objects, includeDirs: built.includeDirs, generated: built.generated, compileCount: built.commands.length };
}

function main(argv) {
  const [command, ...args] = argv;
  if (command === "generate" && args.length >= 2) {
    const result = JSON.parse(fs.readFileSync(args[0], "utf8"));
    const out = writeFiles(result, args[1]);
    console.log(out.dir);
    return;
  }
  if (command === "build" && args.length >= 2) {
    const result = JSON.parse(fs.readFileSync(args[0], "utf8"));
    const built = build(result, { frameworkRoot: args[1], app: args[2] || result.app });
    console.log(JSON.stringify({ objects: built.objects, includeDirs: built.includeDirs }));
    return;
  }
  fail("用法：plugins-windows.cjs generate <结果文件> <输出目录> | build <结果文件> <框架目录> [应用目录]");
}

module.exports = {
  WindowsPluginError,
  GENERATED_C,
  GENERATED_H,
  generatedHeader,
  generatedSource,
  hostedPlugins,
  sourceFiles,
  includeDirectories,
  writeFiles,
  prepareObjects,
  build,
  desktopEnv,
};

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof WindowsPluginError)) throw error;
    console.error(`错误：${error.message}`);
    process.exit(1);
  }
}
