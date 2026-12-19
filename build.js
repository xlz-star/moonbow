// MoonBit native 默认使用构建机平台，移动端交叉编译由 scripts/ 下的脚本指定目标。
const fs = require("fs");
const path = require("path");

function readModuleName() {
  const source = fs.readFileSync(path.join(__dirname, "moon.mod"), "utf8");
  const match = source.match(/^name\s*=\s*"([^"]+)"/m);
  if (match === null) {
    throw new Error("moon.mod 里没有 name");
  }
  return match[1];
}

// 把 HLSL 编译为内嵌的 DXBC，应用启动时无需加载着色器编译器。
function d3d11Shaders() {
  const { execFileSync } = require("child_process");
  const source = path.join(__dirname, "gpu/d3d11.hlsl");
  const hash = require("crypto").createHash("sha256").update(fs.readFileSync(source)).digest("hex");
  // Moon 在 Windows 传入扩展长度路径。cl 的 /I 不能识别转为正斜杠的 //?/ 前缀。
  const root = process.env.MOON_BUILD_DIR || path.join(__dirname, "_build");
  const dir = path.join(root, `dxbc-${hash.slice(0, 16)}`);
  fs.mkdirSync(dir, { recursive: true });
  for (const kind of ["quad", "shadow", "sprite", "poly_sprite", "image", "path_sprite", "backdrop"]) {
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
  return dir.replace(/^\\\\\?\\UNC\\/, "\\\\").replace(/^\\\\\?\\/, "").replaceAll("\\", "/");
}

// 构建脚本在移动端工作区的框架副本里写入此文件。编辑器的语言服务也会在工作区里运行 moon，
// 但没有构建脚本的环境变量，需要据此得到相同的平台，否则会在编译期间把常量改回桌面端。
const marker = path.join(__dirname, ".mobile-target");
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

// 本地检查由 dev_build 生成。依赖包要在扫描时就带上这些文件（见 internal/host 和 appinfo
// 的 .moonignore），这里在编译前把发布机的平台换成构建机的平台，把 mb 传入的版本、
// 构建模式和常量写进 appinfo。
function writeIfChanged(file, source) {
  if (!fs.existsSync(file) || fs.readFileSync(file, "utf8") !== source) {
    fs.writeFileSync(file, source);
  }
}
writeIfChanged(
  path.join(__dirname, "internal/host/target.mbt"),
  `///|\npub const MACOS : Bool = ${mac}\n\n///|\npub const WINDOWS : Bool = ${win}\n\n///|\npub const IOS : Bool = ${ios}\n\n///|\npub const ANDROID : Bool = ${android}\n\n///|\npub const OHOS : Bool = ${ohos}\n`,
);
writeIfChanged(
  path.join(__dirname, "appinfo/generated.mbt"),
  require("./scripts/lib/appinfo.cjs").appinfoSource(process.env),
);
if (process.argv[2] === "--target") process.exit(0);

const name = readModuleName();
const link_configs = [];
function link(pkg, flags) {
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
vars.HTTP_RCP_FLAGS = vars.NATIVE_FLAGS;
vars.GPU_FLAGS = vars.OBJC_FLAGS;
vars.PLATFORM_FLAGS = mac ? vars.OBJC_FLAGS : vars.NATIVE_FLAGS;
if (ios || mac) {
  link("internal/native_gpu", "-framework Metal -framework QuartzCore -framework Foundation" + (ios ? " -framework UIKit" : " -framework AppKit"));
  link("http/cupertino", "-framework Foundation");
}
if (ios) {
  link("ios", "-Wl,-dead_strip -framework UIKit -framework QuartzCore -framework Foundation");
  link("text", "-framework CoreText -framework CoreGraphics -framework CoreFoundation -framework Foundation");
} else if (android) {
  link("android", "-landroid -llog");
  link("internal/native_gpu", "-lEGL -lGLESv3 -landroid -llog");
  link("text", "-landroid");
} else if (ohos) {
  link("ohos", "-lace_napi.z -lnative_window");
  link("internal/native_gpu", "-lEGL -lGLESv3 -lhilog_ndk.z");
  link("text", "-lnative_drawing");
  // http/rcp 用 HMS 的 Remote Communication Kit，头文件和库不在 OpenHarmony 的 sysroot 里
  const hms = `${process.env.DEVECO_SDK_HOME}/default/hms/native/sysroot/usr`;
  vars.HTTP_RCP_FLAGS = `-I"${hms}/include"`;
  link("http/rcp", `-L"${hms}/lib/${process.env.GPUI_OHOS_TRIPLE}" -lrcp_c -lbundle_ndk.z -ldeviceinfo_ndk.z`);
} else if (mac) {
  link("vendor/window/macos", "-Wl,-dead_strip -framework AppKit -framework Foundation -framework CoreGraphics -framework CoreVideo -framework ApplicationServices");
} else if (win) {
  vars.GPU_FLAGS = `${vars.NATIVE_FLAGS} /I"${d3d11Shaders()}"`;
  link("internal/native_gpu", "d3d11.lib dxgi.lib dxguid.lib");
  const root = process.env.SDL3_DIR?.replaceAll("\\", "/");
  const arch = process.arch === "arm64" ? "arm64" : "x64";
  if (root) vars.PLATFORM_FLAGS += ` /I"${root}/include"`;
  const sdl = root ? `"${root}/lib/${arch}/SDL3.lib"` : "SDL3.lib";
  link("platform", `${sdl} user32.lib shell32.lib gdi32.lib ole32.lib windowscodecs.lib`);
  link("http/winhttp", "winhttp.lib");
} else {
  link("platform", "-lSDL3 -ldl");
  link("text", "-lfontconfig");
  link("background", "-pthread");
  // libcurl 在运行时加载，没有安装时请求返回不可用
  link("http/curl", "-ldl -pthread");
}
console.log(JSON.stringify({ vars, link_configs }));
