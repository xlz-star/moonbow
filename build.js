// MoonBit native 默认使用构建机平台，移动端交叉编译由 scripts/ 下的脚本指定目标。
const fs = require("fs");
const path = require("path");

// Moon 在 Windows 传入扩展长度路径（`\\?\` 前缀）。cl 和 fxc 的参数不能带这个前缀，
// 转为正斜杠的 //?/ 也不被 cl 的 /I 识别。
const plain = (file) => file.replace(/^\\\\\?\\UNC\\/, "\\\\").replace(/^\\\\\?\\/, "");

// moon 通过环境变量把输入交给预构建脚本：`MOON_MOD` 是 moon.mod 的绝对路径，
// `MOON_BUILD_DIR` 是本模块可写的输出目录（脚本不读 stdin 上已弃用的旧 JSON）。
// dev_build 规则（`node build.js --target`）和编辑器的语言服务不经过预构建协议，
// 没有这些变量，此时以脚本所在目录为模块根目录。
const moduleRoot = process.env.MOON_MOD ? path.dirname(plain(process.env.MOON_MOD)) : __dirname;

function readModuleName() {
  const source = fs.readFileSync(path.join(moduleRoot, "moon.mod"), "utf8");
  const match = source.match(/^name\s*=\s*"([^"]+)"/m);
  if (match === null) {
    throw new Error("moon.mod 里没有 name");
  }
  return match[1];
}

// 把 HLSL 编译为内嵌的 DXBC，应用启动时无需加载着色器编译器。
function d3d11Shaders() {
  const { execFileSync } = require("child_process");
  const source = path.join(moduleRoot, "gpu/d3d11.hlsl");
  const hash = require("crypto").createHash("sha256").update(fs.readFileSync(source)).digest("hex");
  // MOON_BUILD_DIR 同样带扩展长度前缀，下面返回给 cl 的 /I 时去掉。
  const root = process.env.MOON_BUILD_DIR || path.join(moduleRoot, "_build");
  const dir = path.join(root, `dxbc-${hash.slice(0, 16)}`);
  fs.mkdirSync(dir, { recursive: true });
  const kinds = ["quad", "shadow", "sprite", "poly_sprite", "image", "path_sprite", "backdrop",
    "gradient_quad", "gradient_sprite", "path"];
  for (const kind of kinds) {
    for (const stage of ["vs", "ps"]) {
      const entry = `${stage === "vs" ? "vs" : "fs"}_${kind}`;
      const output = path.join(dir, `${entry}.h`);
      if (fs.existsSync(output)) continue;
      const tmp = `${output}.${process.pid}`;
      execFileSync("fxc.exe", ["/nologo", "/O3", "/Qstrip_reflect", "/T", `${stage}_5_0`,
        "/E", entry, "/Vn", entry, "/Fh", tmp, source]);
      fs.renameSync(tmp, output);
    }
  }
  return plain(dir).replaceAll("\\", "/");
}

// 构建脚本在移动端工作区的框架副本里写入此文件。编辑器的语言服务也会在工作区里运行 moon，
// 但没有构建脚本的环境变量，需要据此得到相同的平台，否则会在编译期间把常量改回桌面端。
const marker = path.join(moduleRoot, ".mobile-target");
const platforms = ["ios", "android", "ohos"];
const requested = platforms.filter((name) => process.env[`GPUI_MBT_${name.toUpperCase()}`] === "1");
if (requested.length === 0 && fs.existsSync(marker)) {
  requested.push(fs.readFileSync(marker, "utf8").trim());
  if (!platforms.includes(requested[0])) throw new Error(`${marker} 的内容无效：${requested[0]}`);
}
const mobile = requested.length;
if (mobile > 1) throw new Error("请只指定一个移动平台");
const ios = requested[0] === "ios";
const android = requested[0] === "android";
const ohos = requested[0] === "ohos";
const mac = !mobile && process.platform === "darwin";
const win = !mobile && process.platform === "win32";
if (ios && process.platform !== "darwin") throw new Error("iOS 构建需要 Xcode");
if (!mobile && !mac && !win && process.platform !== "linux") {
  throw new Error(`不支持的桌面平台 ${process.platform}`);
}

// 本地检查由 dev_build 生成。依赖包要在扫描时就带上这些文件（见 host 和 appinfo
// 的 .moonignore），这里在编译前把发布机的平台换成构建机的平台，把 mb 传入的版本、
// 构建模式和常量写进 appinfo。
function writeIfChanged(file, source) {
  if (!fs.existsSync(file) || fs.readFileSync(file, "utf8") !== source) {
    fs.writeFileSync(file, source);
  }
}
// 插件和应用按这些常量选择各平台的实现（见 docs/plugins.md）。
const linux = !mobile && !mac && !win;
const constant = (name, value, doc) => `///|\n/// ${doc}\npub const ${name} : Bool = ${value}\n`;
writeIfChanged(
  path.join(moduleRoot, "host/target.mbt"),
  [
    constant("MACOS", mac, "macOS 桌面。"),
    constant("WINDOWS", win, "Windows 桌面。"),
    constant("LINUX", linux, "Linux 桌面。"),
    constant("IOS", ios, "iOS 和 iPadOS（含模拟器）。"),
    constant("ANDROID", android, "Android。"),
    constant("OHOS", ohos, "HarmonyOS NEXT。"),
    constant("WEB", false, "浏览器（WebAssembly）。原生构建恒为 false，浏览器构建用 host/target_web.mbt。"),
  ].join("\n"),
);
writeIfChanged(
  path.join(moduleRoot, "appinfo/generated.mbt"),
  require("./scripts/lib/appinfo.cjs").appinfoSource(process.env),
);
if (process.argv[2] === "--target") process.exit(0);

const name = readModuleName();
const link_configs = [];
function link(pkg, flags) {
  // 发布包不带 examples/。给不存在的包配链接参数，Moon 会让整个构建失败。
  if (!fs.existsSync(path.join(moduleRoot, pkg))) return;
  link_configs.push({ package: `${name}/${pkg}`, link_flags: flags });
}
const vars = {
  NATIVE_FLAGS: win ? "/utf-8 /std:c11 /experimental:c11atomics" : "",
  // moon 将 stub 参数放到源文件之后，Clang 的 -x 只影响后续输入。
  OBJC_FLAGS: mac || ios ? "-ObjC" : "",
  UIKIT_FLAGS: ios ? "-ObjC -fobjc-arc" : "",
};
// http/cupertino 在 Apple 平台用 NSURLSession，按 ARC 编译。
vars.HTTP_APPLE_FLAGS = mac || ios ? "-ObjC -fobjc-arc" : vars.NATIVE_FLAGS;
// paths 用 Foundation 查询系统目录，同样按 ARC 编译。
vars.PATHS_FLAGS = vars.HTTP_APPLE_FLAGS;
vars.GPU_FLAGS = vars.OBJC_FLAGS;
vars.PLATFORM_FLAGS = mac ? vars.OBJC_FLAGS : vars.NATIVE_FLAGS;
if (ios || mac) {
  link("internal/native_gpu", "-framework Metal -framework QuartzCore -framework Foundation" + (ios ? " -framework UIKit" : " -framework AppKit"));
}
// NSURLSession 和 CoreFoundation 都来自 Foundation。http/cupertino 不依赖 platform，只导入
// http/system 的包（命令行示例及其测试可执行文件）拿不到 native_gpu 等包的链接参数，要自己声明。
if (ios || mac) {
  link("http/cupertino", "-framework Foundation");
  link("paths", "-framework Foundation");
  link("websocket/cupertino", "-framework Foundation");
}
if (ios) {
  link("ios", "-Wl,-dead_strip -framework UIKit -framework QuartzCore -framework Foundation");
  link("text", "-framework CoreText -framework CoreGraphics -framework CoreFoundation -framework Foundation");
  // 原生视图示例里的 WKWebView
  link("examples/ios_embed", "-framework WebKit");
} else if (android) {
  link("android", "-landroid -llog");
  link("internal/native_gpu", "-lEGL -lGLESv3 -landroid -llog");
  link("text", "-landroid");
  link("internal/assets", "-landroid");
} else if (ohos) {
  link("ohos", "-lace_napi.z -lace_ndk.z -lnative_window");
  link("internal/native_gpu", "-lEGL -lGLESv3 -lhilog_ndk.z");
  link("text", "-lnative_drawing");
  link("internal/assets", "-lrawfile.z -lhilog_ndk.z");
} else if (mac) {
  link("vendor/window/macos", "-Wl,-dead_strip -framework AppKit -framework Foundation -framework CoreGraphics -framework CoreVideo -framework ApplicationServices");
  // 系统通知（platform/macos_notify.c）；原生视图示例里的 WKWebView（examples/macos_host）
  // 键盘布局（Carbon 的输入源接口）、文件对话框的类型过滤（platform/macos_transfer.c）
  link("platform", "-framework UserNotifications -framework QuartzCore -framework Carbon -framework UniformTypeIdentifiers");
  link("examples/macos_host", "-framework WebKit");
} else if (win) {
  vars.GPU_FLAGS = `${vars.NATIVE_FLAGS} /I"${d3d11Shaders()}"`;
  link("internal/native_gpu", "d3d11.lib dxgi.lib dxguid.lib");
  const root = process.env.SDL3_DIR?.replaceAll("\\", "/");
  const arch = process.arch === "arm64" ? "arm64" : "x64";
  if (root) vars.PLATFORM_FLAGS += ` /I"${root}/include"`;
  // 插件头（moonbow/plugin.h、channel_codec.h）随框架包发布；生成目录与插件源码目录由
  // plugins.cjs 的 INCLUDE 环境变量补充。
  vars.PLATFORM_FLAGS += ` /I"${plain(path.join(moduleRoot, "include")).replaceAll("\\", "/")}"`;
  const sdl = root ? `"${root}/lib/${arch}/SDL3.lib"` : "SDL3.lib";
  // uiautomationcore：读屏（platform/windows_uia.h.inc），oleaut32：SAFEARRAY 和 BSTR，advapi32：读注册表里的系统设置，
  // uuid、shlwapi：文件对话框和拖放（platform/windows_io.h.inc）
  link("platform", `${sdl} user32.lib shell32.lib gdi32.lib ole32.lib windowscodecs.lib uiautomationcore.lib oleaut32.lib advapi32.lib uuid.lib shlwapi.lib`);
} else {
  // mb build 把 libSDL3 放在应用旁边的 lib/ 里（见 scripts/lib/desktop.cjs）
  link("platform", "-lSDL3 -ldl '-Wl,-rpath,$ORIGIN/lib'");
  link("text", "-lfontconfig");
  link("background", "-pthread");
  // libcurl 由 dlopen 加载（见 http/curl/native.c），不经过 platform 的程序同样要链接 libdl。
  link("http/curl", "-ldl");
  link("websocket/curl", "-ldl");
}
console.log(JSON.stringify({ vars, link_configs }));
