#!/bin/sh
# 创建 Moonbow iOS 应用：MoonBit 应用 + Xcode 工程。
#   <dest>/moon.mod              应用模块，依赖本地框架
#   <dest>/main/                 MoonBit 可执行包（来自 scripts/ios-template/main）
#   <dest>/ios/Runner.xcodeproj  Xcode 工程，scheme 为 Runner
#   <dest>/ios/Runner/           Swift/ObjC/C 源码（来自 scripts/ios-template/ios/Runner），可随意增删文件
#   <dest>/ios/Config/           App.xcconfig（提交）和 Local.xcconfig（本机，含 GPUI_ROOT）
# 模板目录里的文件原样拷贝，只去掉结尾的 .in；_build、.git 等缓存目录不会被拷贝。
set -eu

die() { echo "error: $*" >&2; exit 1; }
usage() {
  echo "用法：$0 <新目录> [--bundle-id ID] [--min-ios 16.0]" >&2
  echo "目录不存在时创建；已有 moon.mod、main、ios 或 moon.work 时拒绝覆盖。" >&2
  exit 2
}

dest=
bundle=dev.moonbow.native-demo
minimum=16.0
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle-id|--min-ios)
      [ $# -ge 2 ] || usage
      if [ "$1" = --bundle-id ]; then bundle=$2; else minimum=$2; fi
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$dest" ] || usage; dest=$1; shift ;;
  esac
done
[ -n "$dest" ] || usage
case "$bundle" in ''|.*|*.|*..*|*[!A-Za-z0-9.-]*) die "Bundle ID 需要非空的标识符段，段内只能含字母、数字和连字符：$bundle" ;; esac
case "$minimum" in ''|.*|*.|*..*|*.*.*.*|*[!0-9.]*) die "最低版本格式应为 16.0：$minimum" ;; esac
[ "${minimum%%.*}" -ge 16 ] || die "最低版本不能低于 16：$minimum"

root=$(cd "$(dirname "$0")/.." && pwd -P)
xcode=$root/templates/ios
template=${GPUI_IOS_TEMPLATE:-$root/scripts/ios-template}
[ -d "$template/main" ] && [ -d "$template/ios/Runner" ] || die "缺少模板目录 $template"

case "$dest" in /*) ;; *) dest=$PWD/$dest ;; esac
mkdir -p "$(dirname "$dest")"
dest=$(cd "$(dirname "$dest")" && pwd -P)/$(basename "$dest")
[ ! -L "$dest" ] || die "应用目录不能是符号链接：$dest"
case "$dest/" in "$root"/*) die "应用目录不能位于框架目录内：$dest" ;; esac
for item in moon.mod main ios moon.work; do
  { [ ! -e "$dest/$item" ] && [ ! -L "$dest/$item" ]; } || die "拒绝覆盖已有的 $dest/$item"
done
name=$(basename "$dest" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9_\n-' '-' | sed 's/^-*//; s/-*$//')
[ -n "$name" ] || die "无法从目录名得到模块名：$dest"
fw_name=$(sed -n 's/^name *= *"\([^"]*\)".*/\1/p' "$root/moon.mod" | head -n 1)
fw_version=$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' "$root/moon.mod" | head -n 1)

# 先在同级临时目录里生成，成功后再移入，失败不留残余。
stage=$(mktemp -d "$(dirname "$dest")/.create-ios.XXXXXX")
trap 'rm -rf "$stage"' EXIT
copy_tree() {
  (
    cd "$1"
    find . \( -name _build -o -name .git -o -name .mooncakes -o -name target -o -name xcuserdata \
      -o -name DerivedData -o -name .build -o -name .swiftpm \) -prune -o \
      -type f ! -name .DS_Store ! -name '*.xcuserstate' ! -name pkg.generated.mbti -print
  ) | while IFS= read -r file; do
    rel=${file#./}
    mkdir -p "$(dirname "$2/${rel%.in}")"
    cp "$1/$rel" "$2/${rel%.in}"
  done
}
mkdir -p "$stage/ios"
cp -R "$xcode/Runner.xcodeproj" "$xcode/Config" "$stage/ios/"
# 先放 Xcode 基础文件，模板里的同名文件（如自定义 Info.plist）覆盖它们。
copy_tree "$xcode/Runner" "$stage/ios/Runner"
copy_tree "$template/ios/Runner" "$stage/ios/Runner"
# 模板自己登记原生通道时，去掉基础工程里空的 registerNativeServices。
if [ -f "$template/ios/Runner/Native.swift" ]; then rm -f "$stage/ios/Runner/NativeServices.swift"; fi
mkdir -p "$stage/main"
copy_tree "$template/main" "$stage/main"
[ -f "$stage/main/moon.pkg" ] || die "模板 main 缺少 moon.pkg（应为 moon.pkg.in）"

config=$stage/ios/Config/App.xcconfig
sed -e "s|^PRODUCT_BUNDLE_IDENTIFIER = .*|PRODUCT_BUNDLE_IDENTIFIER = $bundle|" \
    -e "s|^APP_DISPLAY_NAME = .*|APP_DISPLAY_NAME = $name|" \
    -e "s|^MOON_PACKAGE = .*|MOON_PACKAGE = main|" \
    -e "s|^IPHONEOS_DEPLOYMENT_TARGET = .*|IPHONEOS_DEPLOYMENT_TARGET = $minimum|" "$config" > "$config.tmp"
mv "$config.tmp" "$config"
cat > "$stage/ios/Config/Local.xcconfig" <<EOF
// 本机配置，不要提交，覆盖 App.xcconfig 里的同名设置。
GPUI_ROOT = $root
// 不经过 mb 构建：直接编译框架的 Swift 宿主，不接入插件。
MOONBOW_IOS_HOST = $root/ios/swift
// DEVELOPMENT_TEAM = XXXXXXXXXX
EOF
cat > "$stage/moon.mod" <<EOF
name = "local/$name"

version = "0.1.0"

preferred_target = "native"

import {
  "$fw_name@$fw_version",
}
EOF
# 给编辑器和命令行 moon 使用本地框架。Xcode 构建用的工作区由 ios-build-moon.sh 另行生成。
printf 'members = [\n  ".",\n  "%s",\n]\n' "$root" > "$stage/moon.work"
cat > "$stage/.gitignore" <<'EOF'
_build/
.mooncakes/
target/
# 含本机的框架路径
moon.work
ios/Config/Local.xcconfig
# Xcode
ios/build/
xcuserdata/
*.xcuserstate
DerivedData/
.DS_Store
EOF
plutil -lint "$stage/ios/Runner/Info.plist" "$stage/ios/Runner.xcodeproj/project.pbxproj" >/dev/null

mkdir -p "$dest"
for item in moon.mod moon.work main ios; do mv "$stage/$item" "$dest/$item"; done
if [ -e "$dest/.gitignore" ] || [ -L "$dest/.gitignore" ]; then
  echo "注意：已有 $dest/.gitignore，未修改。请自行忽略 _build/、moon.work 和 ios/Config/Local.xcconfig" >&2
else
  mv "$stage/.gitignore" "$dest/.gitignore"
fi
echo "已创建 $dest"
echo "用 Xcode 打开：open \"$dest/ios/Runner.xcodeproj\""
