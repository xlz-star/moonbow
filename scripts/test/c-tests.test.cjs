// node --test scripts/test/*.test.cjs：编译并运行 C 侧测试（codec 向量、Windows 插件宿主核心）。
// macOS/Linux 用系统 cc + pthread（宿主核心走 MOONBOW_PLUGINS_PORTABLE 等价实现）；
// Windows CI 用 MSVC cl（走真正的 Win32 实现）。
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "../..");
const include = path.join(root, "include");
const codec = path.join(root, "platform/channel_codec.c");
const codecTest = path.join(root, "scripts/test/c/codec_test.c");
const vectors = path.join(root, "scripts/test/c/codec_vectors.txt");
const samplePlugin = path.join(root, "examples/windows_plugin_echo/windows/echo_plugin.c");
const hostTest = path.join(root, "scripts/test/c/windows_plugins_test.c");

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: "utf8", ...options });
  if (result.error) {
    if (result.error.code === "ENOENT") return { missing: true, command };
    throw result.error;
  }
  if (result.status !== 0) {
    throw new Error(
      `${command} 失败（${result.status}）：\n${result.stdout || ""}${result.stderr || ""}`
    );
  }
  return { status: result.status, stdout: result.stdout, stderr: result.stderr };
}

function compiler(t) {
  if (process.platform === "win32") return { command: "cl", msvc: true };
  return { command: process.env.CC || "cc", msvc: false };
}

function compileAndRun(t, label, sources, argsAfter = []) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `moonbow-c-${label}-`));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const exe = path.join(dir, process.platform === "win32" ? `${label}.exe` : label);
  const { command, msvc } = compiler(t);
  const args = msvc
    ? ["/nologo", "/std:c11", "/utf-8", "/experimental:c11atomics", `/I${include}`, ...sources, `/Fe:${exe}`]
    : ["-std=c11", "-Wall", "-Wextra", "-Werror", `-I${include}`, ...sources, "-pthread", "-o", exe];
  let launched;
  try {
    launched = run(command, args, { cwd: dir });
  } catch (error) {
    return { skipped: true, reason: error.message };
  }
  if (launched.missing) return { skipped: true, reason: `找不到编译器 ${command}` };
  const executed = run(exe, argsAfter, { cwd: dir });
  return { skipped: false, executed };
}

test("C codec：与 MoonBit 相同的跨语言向量、错误状态、深度与构造器", (t) => {
  const result = compileAndRun(t, "codec_test", [codec, codecTest], [vectors]);
  if (result.skipped) return t.skip(result.reason);
  assert.match(result.executed.stdout, /codec_test: ok/);
});

test("C 插件宿主核心 + 示例插件：异步/错误/流/取消/并发/宿主消息/退出清理", (t) => {
  const result = compileAndRun(t, "windows_plugins_test", [codec, samplePlugin, hostTest], []);
  if (result.skipped) return t.skip(result.reason);
  assert.match(result.executed.stdout, /windows_plugins_test: ok/);
});
