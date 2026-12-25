#!/bin/sh
# 把 macOS 桌面可执行文件包成 .app，并做 ad-hoc 签名。
# 用法：macos.sh <可执行文件> <输出.app> [--id 包标识] [--name 显示名] [--version 版本] [--build 构建号] [--icon 图标.icns]
# mb build 由 scripts/lib/desktop.cjs 调用它。
#
# 为什么要 .app：系统通知（UNUserNotificationCenter）要求进程有 bundle：`Contents/Info.plist`
# 里有 `CFBundleIdentifier`。裸可执行文件里没有，框架退回 osascript 发通知（显示在“脚本编辑器”
# 名下，点击没有回调）。从包里启动时通知显示在应用自己的名字和图标下，点击回到应用。
# ad-hoc 签名（`codesign -s -`）不需要开发者账号，足够本机运行和通知；要分发给别人需要用
# Developer ID 重新签名并公证。
#
# 应用资源（moonbow.json 的 assets 和 fonts，见 docs/assets.md）放进 Contents/Resources：用可执行文件
# 旁边的 moonbow_assets；没有时按当前目录的 moonbow.json 收集。
#
# 自定义协议（moonbow.json 的 links.schemes，见 docs/links.md）按当前目录的 moonbow.json 写进 Info.plist，
# 应用第一次启动或移动位置后系统自动登记。域名关联需要开发者账号的描述文件，ad-hoc 签名用不了，不写。
#
# 包标识默认 `com.example.<可执行文件名>`，显示名默认可执行文件名，版本默认 1.0，构建号默认和版本相同。
# 最低系统版本从可执行文件里读。
set -eu
die() { echo "错误：$*" >&2; exit 1; }
[ $# -ge 2 ] || die "用法：$0 <可执行文件> <输出.app> [--id 包标识] [--name 显示名] [--version 版本] [--build 构建号] [--icon 图标.icns]"
exe=$1
out=$2
shift 2
[ -x "$exe" ] || die "找不到可执行文件 $exe"
case "$out" in *.app) ;; *) die "输出路径要以 .app 结尾：$out" ;; esac
base=$(basename "$exe")
base=${base%.exe}
id="com.example.$base"
name=$base
version=1.0
build=
icon=
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 缺少参数"
  case "$1" in
    --id) id=$2 ;;
    --name) name=$2 ;;
    --version) version=$2 ;;
    --build) build=$2 ;;
    --icon) icon=$2 ;;
    *) die "未知参数 $1" ;;
  esac
  shift 2
done
[ -z "$icon" ] || [ -f "$icon" ] || die "找不到图标 $icon"
minimum=$(otool -l "$exe" | awk '$1 == "minos" { print $2; exit }')
xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
label=$(xml "$name")

rm -rf "$out"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
cp "$exe" "$out/Contents/MacOS/$base"
chmod +x "$out/Contents/MacOS/$base"
assets=$(dirname "$exe")/moonbow_assets
if [ -d "$assets" ]; then
  cp -R "$assets" "$out/Contents/Resources/moonbow_assets"
elif [ -f moonbow.json ]; then
  node "$(dirname "$0")/../lib/assets.cjs" sync . "$out/Contents/Resources/moonbow_assets" > /dev/null
fi
icon_key=
if [ -n "$icon" ]; then
  cp "$icon" "$out/Contents/Resources/AppIcon.icns"
  icon_key="  <key>CFBundleIconFile</key><string>AppIcon</string>"
fi
cat > "$out/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$base</string>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleName</key><string>$label</string>
  <key>CFBundleDisplayName</key><string>$label</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>${build:-$version}</string>
  <key>LSMinimumSystemVersion</key><string>${minimum:-11.0}</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
$icon_key
</dict>
</plist>
EOF
if [ -f moonbow.json ]; then
  node "$(dirname "$0")/../lib/links.cjs" plist . "$out/Contents/Info.plist"
fi
plutil -lint "$out/Contents/Info.plist" > /dev/null || die "Info.plist 不合法"
codesign --force --sign - --timestamp=none "$out" > /dev/null 2>&1 || die "ad-hoc 签名失败：codesign --force --sign - $out"
codesign --verify --strict "$out" || die "签名验证没通过"
echo "已生成 ${out}（${id}，ad-hoc 签名）"
