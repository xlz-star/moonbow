#!/bin/sh
# mb build ios、mb build ipa、mb run -d ios：用应用自己的 ios/ Xcode 工程构建。
# 用法：ios.sh [run|build|ipa] [入口包，默认 cmd/ios]
# - build：Runner.app，MOONBOW_IOS_SIMULATOR=1 时为模拟器；MOONBOW_IOS_CODESIGN=0 时不签名
# - ipa：xcodebuild archive 后 -exportArchive。导出方式 MOONBOW_IOS_EXPORT_METHOD（默认
#   app-store），或用 MOONBOW_IOS_EXPORT_OPTIONS_PLIST 指定完整的导出选项
# - run：模拟器构建，安装并启动
# MOONBOW_XCODE_<名字>=<值> 原样作为 Xcode 构建设置 <名字>=<值> 传给 xcodebuild。
set -eu
. "$(cd "$(dirname "$0")" && pwd -P)/common.sh"
action=${1:-build}
entry=${2:-cmd/ios}
case "$action" in run|build|ipa|plugins) ;; *) die "用法：$0 [run|build|ipa] [入口包]" ;; esac
check_entry "$entry"
project=$app/ios
scheme=${MOONBOW_IOS_SCHEME:-Runner}
if [ -d "$project/$scheme.xcworkspace" ]; then
  set -- -workspace "$project/$scheme.xcworkspace"
elif [ -d "$project/$scheme.xcodeproj" ]; then
  set -- -project "$project/$scheme.xcodeproj"
else
  die "缺少 iOS 工程 $project/$scheme.xcodeproj，请运行 mb create --platforms ios ."
fi
set -- "$@" -scheme "$scheme"
codesign=${MOONBOW_IOS_CODESIGN:-1}
simulator=${MOONBOW_IOS_SIMULATOR:-0}
[ "$action" != run ] || simulator=1
if [ "$mode" = debug ]; then configuration=Debug; else configuration=Release; fi
build=$app/_build/ios
mkdir -p "$build"

# 插件：框架宿主、插件的 Swift 源码和注册代码汇集到 _build/ios/host，Xcode 的同步组指向它
# （见 docs/plugins.md）。旧工程的同步组还指向框架的 ios/swift，这里改过来。
. "$root/scripts/lib/plugins.sh"
plugins_prepare ios "$entry"
if [ -d "$project/$scheme.xcodeproj" ]; then
  node "$root/scripts/lib/plugins-ios.cjs" migrate "$project/$scheme.xcodeproj/project.pbxproj"
fi
ios_host=$build/host
node "$root/scripts/lib/plugins-ios.cjs" host "$MOONBOW_PLUGINS" "$ios_host" "$root/ios/swift"

# Moonbow.xcconfig：Xcode 在展开命令行设置之前就要用 MOONBOW_IOS_HOST 枚举宿主的 Swift 源码，
# 所以这些路径只能写在文件里。版本号也写进去，之后直接在 Xcode 里构建时沿用。
mkdir -p "$project/Config"
config=$project/Config/Moonbow.xcconfig
{
  echo '// 由 mb 生成，不要编辑或提交。'
  echo "GPUI_ROOT = $root"
  echo "MOONBOW_IOS_HOST = $ios_host"
  echo "MOONBOW_PLUGINS = $MOONBOW_PLUGINS"
  if [ "$action" = plugins ] && [ -f "$config" ]; then
    grep -vE '^(//|GPUI_ROOT |MOONBOW_IOS_HOST |MOONBOW_PLUGINS )' "$config" || :
  fi
  if [ -n "${MOONBOW_BUILD_NAME:-}" ]; then
    echo "MOONBOW_BUILD_NAME = $MOONBOW_BUILD_NAME"
    echo "MARKETING_VERSION = $MOONBOW_BUILD_NAME"
  fi
  if [ -n "${MOONBOW_BUILD_NUMBER:-}" ]; then
    echo "MOONBOW_BUILD_NUMBER = $MOONBOW_BUILD_NUMBER"
    echo "CURRENT_PROJECT_VERSION = $MOONBOW_BUILD_NUMBER"
  fi
  if [ -n "${MOONBOW_DEFINES_FILE:-}" ]; then echo "MOONBOW_DEFINES_FILE = $MOONBOW_DEFINES_FILE"; fi
} > "$config.tmp"
if cmp -s "$config.tmp" "$config"; then rm -f "$config.tmp"; else mv -f "$config.tmp" "$config"; fi
[ "$action" != plugins ] || exit 0
[ "$(uname -s)" = Darwin ] || die 'iOS 需要 macOS 和 Xcode'

# 命令行上的构建设置作用于 scheme 里的所有 target，主程序和扩展的版本号一致。
set -- "$@" -configuration "$configuration" -derivedDataPath "$build/DerivedData" \
  "MOONBOW_BUILD_MODE=$mode" "MOON_PACKAGE=$entry"
if [ -n "${MOONBOW_BUILD_NAME:-}" ]; then
  set -- "$@" "MARKETING_VERSION=$MOONBOW_BUILD_NAME" "MOONBOW_BUILD_NAME=$MOONBOW_BUILD_NAME"
fi
if [ -n "${MOONBOW_BUILD_NUMBER:-}" ]; then
  set -- "$@" "CURRENT_PROJECT_VERSION=$MOONBOW_BUILD_NUMBER" "MOONBOW_BUILD_NUMBER=$MOONBOW_BUILD_NUMBER"
fi
if [ -n "${MOONBOW_DEFINES_FILE:-}" ]; then set -- "$@" "MOONBOW_DEFINES_FILE=$MOONBOW_DEFINES_FILE"; fi
# mb build --analyze-size：让链接器写出 map，见 scripts/lib/analyze-size.cjs。
if [ -n "${MOONBOW_CODE_SIZE_DIRECTORY:-}" ]; then
  set -- "$@" LD_GENERATE_MAP_FILE=YES "LD_MAP_FILE_PATH=$MOONBOW_CODE_SIZE_DIRECTORY/\$(EXECUTABLE_NAME).map"
fi
passthrough=$build/xcode-settings
env | sed -n 's/^MOONBOW_XCODE_\([A-Za-z_][A-Za-z0-9_]*=.*\)$/\1/p' > "$passthrough"
while IFS= read -r setting; do set -- "$@" "$setting"; done < "$passthrough"
rm -f "$passthrough"

# moonbow.json 声明的链接写进工程的 Info.plist 和 entitlements（见 docs/links.md）。用哪两个文件由 Xcode 的
# 构建设置决定；工程没有 entitlements 时用生成的一份，设置接在 Moonbow.xcconfig 后面。
if [ "$(node "$root/scripts/lib/links.cjs" ios-needed "$app" "$project")" = 1 ]; then
  xcodebuild "$@" -sdk iphoneos -showBuildSettings -json 2>/dev/null > "$build/link-settings.json"
  node "$root/scripts/lib/links.cjs" ios "$app" "$project" "$build/link-settings.json" >> "$config" || exit 1
fi

# 插件要求的 entitlements、Info.plist 键和链接转发：只检查，不改应用的文件。
check_args=
if [ "$(node "$root/scripts/lib/plugins-ios.cjs" needs-settings "$MOONBOW_PLUGINS")" = 1 ]; then
  check_args=$build/plugin-settings.json
  xcodebuild "$@" -sdk iphoneos -showBuildSettings -json 2>/dev/null > "$check_args"
fi
node "$root/scripts/lib/plugins-ios.cjs" check "$MOONBOW_PLUGINS" "$project" $check_args

if [ "$action" != ipa ]; then
  if [ "$simulator" = 1 ]; then
    sdk=iphonesimulator
    set -- "$@" -sdk "$sdk" -destination 'generic/platform=iOS Simulator'
  else
    sdk=iphoneos
    set -- "$@" -sdk "$sdk" -destination 'generic/platform=iOS'
    [ "$codesign" = 1 ] || set -- "$@" CODE_SIGNING_ALLOWED=NO
  fi
  xcodebuild "$@" build
  products=$build/DerivedData/Build/Products/$configuration-$sdk
  dest=$out_root/ios/$sdk
  mkdir -p "$dest"
  built=
  for bundle in "$products"/*.app; do
    [ -d "$bundle" ] || die "xcodebuild 没有产出 .app"
    rm -rf "$dest/$(basename "$bundle")"
    ditto "$bundle" "$dest/$(basename "$bundle")"
    built=$dest/$(basename "$bundle")
    report "$built"
  done
  if [ "$action" = run ]; then
    device=${MOONBOW_DEVICE_ID:-${SIMULATOR_UDID:-booted}}
    bundle_id=$(plutil -extract CFBundleIdentifier raw "$built/Info.plist")
    xcrun simctl install "$device" "$built"
    xcrun simctl launch --terminate-running-process "$device" "$bundle_id"
  fi
  exit 0
fi

# ── ipa：archive，再 -exportArchive ──
set -- "$@" -sdk iphoneos -destination 'generic/platform=iOS'
archive=$out_root/ios/archive/$scheme.xcarchive
export_dir=$out_root/ios/ipa
signing=$build/signing
rm -rf "$archive" "$export_dir"
mkdir -p "$out_root/ios/archive" "$out_root/ios/ipa" "$signing"
options=${MOONBOW_IOS_EXPORT_OPTIONS_PLIST:-}
style=project
if [ "$codesign" = 0 ]; then
  set -- "$@" CODE_SIGNING_ALLOWED=NO
elif [ -z "$options" ]; then
  xcodebuild "$@" -showBuildSettings -json 2>/dev/null > "$signing/settings.json"
  # scheme 的设置里没有嵌入的扩展，再查一遍工程的全部 target（扩展按 Bundle ID 前缀认）。
  all=-
  if [ -d "$project/$scheme.xcodeproj" ]; then
    all=$signing/all-targets.json
    xcodebuild -project "$project/$scheme.xcodeproj" -alltargets -configuration "$configuration" \
      -sdk iphoneos -showBuildSettings -json 2>/dev/null > "$all"
  fi
  style=$(node "$root/scripts/app/ios-signing.cjs" plan "$signing/settings.json" "$all" \
    "${MOONBOW_IOS_EXPORT_METHOD:-app-store}" "$signing")
  options=$signing/ExportOptions.plist
  if [ "$style" = manual ]; then
    echo "按导出方式 ${MOONBOW_IOS_EXPORT_METHOD:-app-store} 使用本机的描述文件手动签名"
    set -- "$@" -xcconfig "$signing/Signing.xcconfig"
  else
    echo "本机没有相符的描述文件，按工程的签名设置自动签名"
  fi
else
  [ -f "$options" ] || die "找不到导出选项 $options"
fi
xcodebuild "$@" archive -archivePath "$archive"
report "$archive"
if [ "$codesign" = 0 ]; then
  warn '没有签名，只生成 xcarchive。签名导出请去掉 --no-codesign'
  exit 0
fi
set -- -exportArchive -archivePath "$archive" -exportPath "$export_dir" -exportOptionsPlist "$options"
if [ "$style" = automatic ] && [ "${MOONBOW_IOS_ALLOW_PROVISIONING_UPDATES:-0}" = 1 ]; then
  set -- "$@" -allowProvisioningUpdates
fi
xcodebuild "$@"
found=0
for ipa in "$export_dir"/*.ipa; do
  [ -f "$ipa" ] || continue
  found=1
  # Xcode 按产品名（Runner）命名，换成应用名，路径固定为 <输出目录>/ios/ipa/<应用名>.ipa。
  if [ "$ipa" != "$export_dir/$name.ipa" ]; then mv -f "$ipa" "$export_dir/$name.ipa"; fi
  report "$export_dir/$name.ipa"
done
[ "$found" = 1 ] || die "导出没有产出 .ipa，见 $export_dir"
