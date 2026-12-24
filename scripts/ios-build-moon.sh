#!/bin/sh
# 把 MoonBit 应用和 Moonbow 编译为 Xcode 链接用的静态库。
# 由 Xcode 工程的 "Build MoonBit" 脚本阶段调用，输入全部来自构建设置：
#   GPUI_ROOT                   Moonbow 目录
#   PROJECT_DIR                 含 Runner.xcodeproj 的目录；应用根目录（含 moon.mod）是它的上一级
#   MOON_PACKAGE                相对应用根目录的可执行包（main）
#   MOONBOW_BUILD_MODE          debug、profile 或 release（mb 写进 Moonbow.xcconfig）；没有时看
#                               MOON_PROFILE（release 或 debug）。profile 和 release 一样优化编译
#   MOONBOW_BUILD_NAME、MOONBOW_BUILD_NUMBER、MOONBOW_DEFINES_FILE
#                               写进 appinfo 的版本和编译期常量，见 README 的“打包与发布”
#   MOON_HOME                   MoonBit 安装目录（~/.moon）
#   PLATFORM_NAME、IPHONEOS_DEPLOYMENT_TARGET（不低于 16）、ARCHS（arm64）、
#   PROJECT_TEMP_DIR、BUILT_PRODUCTS_DIR、ACTION
# 产物写入 $BUILT_PRODUCTS_DIR：
#   libmoonbow.a      MoonBit 运行时、框架和应用，入口 int gpui_moon_main(int, char **)
#   gpui_moon.flags   MoonBit 依赖需要的 -framework、-l 等链接参数（响应文件）
#   moonbow.inputs    合并进 libmoonbow.a 的静态库，mb build ios --analyze-size 用
# moonbow.json 声明的应用资源放进当前 target 的包（TARGET_BUILD_DIR、UNLOCALIZED_RESOURCES_FOLDER_PATH）。
set -eu

die() { echo "error: $*" >&2; exit 1; }

case ${ACTION:-build} in
  build|install) ;;
  *) exit 0 ;;  # clean、indexbuild 等不需要构建
esac

[ -n "${GPUI_ROOT:-}" ] && [ -n "${PROJECT_DIR:-}" ] && [ -n "${BUILT_PRODUCTS_DIR:-}" ] \
  || die "需要在 Xcode 的构建阶段中运行（缺少 GPUI_ROOT、PROJECT_DIR 或 BUILT_PRODUCTS_DIR）"
here=$(cd "$(dirname "$0")" && pwd -P)
GPUI_ROOT=$(cd "$GPUI_ROOT" 2>/dev/null && pwd -P) || die "GPUI_ROOT 不存在：$GPUI_ROOT"
[ -f "$GPUI_ROOT/build.js" ] || die "GPUI_ROOT 不是 Moonbow 目录：$GPUI_ROOT"
app=$(cd "$PROJECT_DIR/.." && pwd -P)
[ -f "$app/moon.mod" ] || die "$app 里没有 moon.mod"
package=${MOON_PACKAGE:-main}
case "${MOONBOW_BUILD_MODE:-}" in
  '') profile=${MOON_PROFILE:-release} ;;
  debug) profile=debug ;;
  profile|release) profile=release ;;
  *) die "MOONBOW_BUILD_MODE 只能是 debug、profile 或 release：$MOONBOW_BUILD_MODE" ;;
esac
platform=${PLATFORM_NAME:-iphonesimulator}
minimum=${IPHONEOS_DEPLOYMENT_TARGET:-16.0}

case "$profile" in
  release) profile_flag=--release ;;
  debug) profile_flag=--debug ;;
  *) die "MOON_PROFILE 只能是 release 或 debug：$profile" ;;
esac
case "${minimum%%.*}" in ''|*[!0-9]*) die "最低系统版本无效：$minimum" ;; esac
[ "${minimum%%.*}" -ge 16 ] || die "最低系统版本不能低于 16：$minimum"
case " ${ARCHS:-arm64} " in *" arm64 "*) ;; *) die "只支持 arm64（ARCHS=${ARCHS}）" ;; esac
case "$platform" in
  iphonesimulator) target=arm64-apple-ios$minimum-simulator ;;
  iphoneos) target=arm64-apple-ios$minimum ;;
  *) die "不支持的平台 $platform" ;;
esac

# Xcode 脚本阶段的 PATH 很短，补上 moon 和 node 的常见位置，仍找不到时借用登录 shell 的 PATH。
moon_home=${MOON_HOME:-$HOME/.moon}
PATH=$moon_home/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.bun/bin:$PATH
if ! command -v moon >/dev/null 2>&1 || ! command -v node >/dev/null 2>&1; then
  PATH=$PATH:$("${SHELL:-/bin/zsh}" -l -c 'printf %s "$PATH"' 2>/dev/null || true)
fi
command -v moon >/dev/null 2>&1 || die "找不到 moon，请安装 MoonBit 或在 Local.xcconfig 设置 MOON_HOME"
command -v node >/dev/null 2>&1 || die "找不到 node（Moonbow 的 build.js 需要）"

sdkroot=$(xcrun --sdk "$platform" --show-sdk-path)
out=${PROJECT_TEMP_DIR:-$app/_build/ios}/GPUIMoon/$platform-$minimum-$profile
mkdir -p "$out/ws/gpui"
out=$(cd "$out" && pwd -P)

# 暂存目录里放框架副本和指向应用的链接，由 moon.work 组成工作区。框架的 build.js 会改写
# host/target.mbt，写在副本里就不影响桌面构建，每种 SDK 也各有独立的增量构建目录。
# 先写平台标记再复制框架，编辑器的语言服务在工作区里运行 moon 时也能得到正确的平台。
echo ios > "$out/ws/gpui/.mobile-target"
rsync -a --delete \
  --exclude='/.git' --exclude='/cli' --exclude='/dist' --exclude='/_build' --exclude='target/' \
  --exclude='/.mooncakes' --exclude='/host/target.mbt' --exclude='/.mobile-target' --exclude='.DS_Store' \
  --exclude='/scripts/ios-template' --exclude='/templates' \
  "$GPUI_ROOT/" "$out/ws/gpui/"
[ "$(readlink "$out/ws/app" 2>/dev/null || true)" = "$app" ] || ln -sfn "$app" "$out/ws/app"
# 插件：mb 收集的结果（MOONBOW_PLUGINS，写在 Moonbow.xcconfig 里）给出应用工作区里的其他本地
# 模块和插件要链接的系统库。没有用 mb 构建过时两者都为空。
members=
plugin_flags=
static_libs=
if [ -n "${MOONBOW_PLUGINS:-}" ] && [ -f "$MOONBOW_PLUGINS" ]; then
  members=$(node "$GPUI_ROOT/scripts/lib/plugins.cjs" members "$MOONBOW_PLUGINS")
  plugin_flags=$(node "$GPUI_ROOT/scripts/lib/plugins.cjs" ldflags "$MOONBOW_PLUGINS")
  static_libs=$(node "$GPUI_ROOT/scripts/lib/plugins.cjs" static "$MOONBOW_PLUGINS" "$platform" "$out/_build")
fi
printf 'members = [\n  "app",\n  "gpui",%s\n]\n' "${members:+
  $members,}" > "$out/ws/moon.work.tmp"
if [ -f "$out/ws/moon.work" ] && cmp -s "$out/ws/moon.work.tmp" "$out/ws/moon.work"; then
  rm -f "$out/ws/moon.work.tmp"
else
  mv -f "$out/ws/moon.work.tmp" "$out/ws/moon.work"
fi
# MOON_CC 包装脚本复制到输出目录，路径稳定，也不依赖框架目录。
if ! { [ -f "$out/cc" ] && cmp -s "$here/ios-moon-cc.sh" "$out/cc"; }; then
  cp "$here/ios-moon-cc.sh" "$out/cc.tmp"
  chmod +x "$out/cc.tmp"
  mv -f "$out/cc.tmp" "$out/cc"
fi

# moonbow.json 声明的链接由 mb build ios 写进工程。直接在 Xcode 里构建时声明可能已经改过，不一致就停下。
if [ -n "${INFOPLIST_FILE:-}" ] && [ -f "$PROJECT_DIR/$INFOPLIST_FILE" ]; then
  node "$GPUI_ROOT/scripts/lib/links.cjs" ios-check "$app" "$PROJECT_DIR/$INFOPLIST_FILE" \
    ${CODE_SIGN_ENTITLEMENTS:+"$PROJECT_DIR/$CODE_SIGN_ENTITLEMENTS"} || exit 1
fi

# 只传必要的环境，避免 Xcode 设置的 CC、LD、SDKROOT 等干扰 moon。
set -- env -i PATH="$PATH" HOME="$HOME" \
  GPUI_MBT_IOS=1 SDKROOT="$sdkroot" MOON_CC="$out/cc" MOON_AR="$(xcrun --sdk "$platform" --find ar)" \
  GPUI_IOS_CLANG="$(xcrun --sdk "$platform" --find clang)" \
  GPUI_IOS_LIBTOOL="$(xcrun --sdk "$platform" --find libtool)" \
  GPUI_IOS_TARGET="$target" GPUI_IOS_SDKROOT="$sdkroot" \
  GPUI_IOS_RUNTIME_INC="$GPUI_ROOT/scripts/ios-runtime" GPUI_IOS_GENERATED="$out/_build" \
  GPUI_IOS_INCLUDE="$out/ws/gpui/include" MOONBOW_PLUGIN_STATIC_LIBS="$static_libs"
for name in USER TMPDIR LANG DEVELOPER_DIR MOON_HOME http_proxy https_proxy all_proxy no_proxy \
  HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY \
  MOONBOW_BUILD_MODE MOONBOW_BUILD_NAME MOONBOW_BUILD_NUMBER MOONBOW_DEFINES_FILE; do
  eval "[ -z \"\${$name+x}\" ] || set -- \"\$@\" $name=\"\${$name}\""
done

module=$(sed -n 's/^name *= *"\([^"]*\)".*/\1/p' "$app/moon.mod" | head -n 1)
exe=$out/_build/native/$profile/build/$module/$package/$(basename "$package").exe
# 0.11.2 和更早的包装不写 .inputs，这时删掉旧产物，让 moon 重新链接。
[ -f "$exe.inputs" ] || rm -f "$exe"

cd "$out/ws"
"$@" moon build "$profile_flag" --target native --target-dir "$out/_build" "app/$package"
{ [ -f "$exe" ] && [ -f "$exe.flags" ]; } || die "moon 没有产出 $exe 和 $exe.flags"
# 插件的系统库接在 moon 给出的链接参数后面，每个参数一行。
cp -f "$exe.flags" "$out/gpui_moon.flags"
# shellcheck disable=SC2086 # 清单里的库名和框架名不含空白
for flag in $plugin_flags; do printf '%s\n' "$flag" >> "$out/gpui_moon.flags"; done

mkdir -p "$BUILT_PRODUCTS_DIR"
# 内容没变就不动文件，免得 Xcode 无谓地重新链接。
for file in "$exe:libmoonbow.a" "$out/gpui_moon.flags:gpui_moon.flags" "$exe.inputs:moonbow.inputs"; do
  dest=$BUILT_PRODUCTS_DIR/${file##*:}
  if [ ! -f "$dest" ] || ! cmp -s "${file%:*}" "$dest"; then
    cp -f "${file%:*}" "$dest.tmp"
    mv -f "$dest.tmp" "$dest"
  fi
done

# 应用资源（见 docs/assets.md）。这个脚本阶段排在签名之前，但 Xcode 不知道它改了应用包：只改资源的
# 增量构建不会重新签名，装到真机上会被拒绝。资源有变化时更新静态库的时间，让 Xcode 重新链接和签名。
if [ -n "${UNLOCALIZED_RESOURCES_FOLDER_PATH:-}" ]; then
  node "$GPUI_ROOT/scripts/lib/assets.cjs" sync --touch "$BUILT_PRODUCTS_DIR/libmoonbow.a" "$app" \
    "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/moonbow_assets" > /dev/null
else
  assets=$(node "$GPUI_ROOT/scripts/lib/assets.cjs" sync "$app" "$out/moonbow_assets")
  if [ -n "$assets" ]; then
    echo "warning: 这个 target 没有资源目录，请自己把 $assets 复制到应用包的根目录"
  fi
fi
