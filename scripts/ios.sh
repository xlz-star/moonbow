#!/bin/sh
# 用法：scripts/ios.sh [run|simulator|device|ipa] [相对 MoonBit 模块的可执行包路径]
set -eu
die() { echo "错误：$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$(cd "${GPUI_APP_ROOT:-$root}" && pwd -P)
action=${1:-simulator}
if [ "$app" = "$root" ]; then
  package=${2:-examples/ios_todo}
else
  package=${2:-cmd/ios}
fi
minimum=16.0
case "$action" in
  run|simulator) sdk=iphonesimulator; target=arm64-apple-ios$minimum-simulator ;;
  device|ipa) sdk=iphoneos; target=arm64-apple-ios$minimum ;;
  *) echo "用法：$0 [run|simulator|device|ipa] [包路径]" >&2; exit 2 ;;
esac
case "/$package/" in */../*|*/./*|*//*) die '请指定相对模块根目录的包路径' ;; esac
[ -f "$app/moon.mod" ] && [ -f "$app/$package/moon.pkg" ] || die "找不到 $app 下的 MoonBit 包 $package"
name=$(basename "$package")
display_name=${MOONBOW_APP_NAME:-$name}
case "$display_name" in [!A-Za-z]*|*[!A-Za-z0-9_-]*) die "无效的应用名：$display_name" ;; esac
bundle=${BUNDLE_ID:-dev.moonbow.$(printf '%s' "$name" | tr _ -)}
case "$bundle" in .*|*.|*..*|*[!A-Za-z0-9.-]*) die "无效的 BUNDLE_ID：$bundle" ;; esac
out=$app/_build/ios/$sdk
identity=${IOS_SIGN_IDENTITY:-}
profile=${IOS_PROVISIONING_PROFILE:-}
if [ "$sdk" = iphoneos ] && [ -n "$identity$profile" ]; then
  [ -n "$identity" ] && [ -n "$profile" ] || die '真机签名需要同时设置 IOS_SIGN_IDENTITY 和 IOS_PROVISIONING_PROFILE'
  [ "$identity" != - ] || die '真机签名需要有效的 IOS_SIGN_IDENTITY'
  [ -f "$profile" ] || die "找不到描述文件 $profile"
fi

. "$root/scripts/lib/plugins.sh"
plugins_prepare ios "$package"
node -e 'if (require(process.argv[1]).plugins.some(p => p.files.length || p.entitlements || p.info_plist || p.hooks)) process.exit(1)' "$MOONBOW_PLUGINS" || die '此插件需要 Xcode 宿主，请使用 mb build ios'
SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path)
GPUI_CLANG=$(xcrun --sdk "$sdk" --find clang)
MOON_AR=$(xcrun --sdk "$sdk" --find ar)
export SDKROOT GPUI_CLANG MOON_AR GPUI_MBT_IOS=1 GPUI_IOS_TARGET="$target"
# Moon 的 C 运行时、依赖包的桩和最终链接都必须使用同一个 SDK。运行时和 moonbitlang/async
# （moonsqlite 等包会带上它）引用了 iOS SDK 没有的头文件，用 ios-runtime 里的垫片补上。
mkdir -p "$out/bin" "$out/ws/gpui"
export MOON_CC=moonbow-ios-clang
export GPUI_IOS_RUNTIME_INC="$out/ws/gpui/scripts/ios-runtime" GPUI_IOS_GENERATED="$out/_build"
cat > "$out/bin/$MOON_CC" <<'EOF'
#!/bin/sh
for arg in "$@"; do
  case "$arg" in
    -c) compile=1 ;;
    # 应用的 C 也带上垫片：worker-cc.cjs 会用同样的参数编译运行时来检查。
    "$GPUI_IOS_GENERATED"/*.c|*/lib/runtime/*.c) moonbit=1; set -- "-I$GPUI_IOS_RUNTIME_INC" "$@"; break ;;
    */moonbitlang/async/*.c) set -- "-I$GPUI_IOS_RUNTIME_INC" "$@"; break ;;
  esac
done
if [ "${compile:-0}" = 1 ]; then
  set -- -I"$GPUI_IOS_RUNTIME_INC/../../include" "$@"
  # MoonBit 自己的 C 代码先为工作线程改写，见 docs/worker.md。
  if [ "${moonbit:-0}" = 1 ]; then
    exec node "$GPUI_IOS_RUNTIME_INC/../lib/worker-cc.cjs" \
      "$GPUI_CLANG" -target "$GPUI_IOS_TARGET" -isysroot "$SDKROOT" "$@"
  fi
else
  if [ -n "${MOONBOW_PLUGIN_STATIC_LIBS:-}" ]; then
    IFS='
'
    set -- "$@" $MOONBOW_PLUGIN_STATIC_LIBS
    unset IFS
  fi
  set -- "$@" ${MOONBOW_PLUGIN_LDFLAGS:-}
fi
exec "$GPUI_CLANG" -target "$GPUI_IOS_TARGET" -isysroot "$SDKROOT" "$@"
EOF
chmod +x "$out/bin/$MOON_CC"

# 只复制框架，避免把应用里的 .mooncakes 或构建目录递归带入工作区。
# build.js 在每个 SDK 的副本中改写 host/target.mbt，不改动已安装的依赖。
# 先写平台标记再复制框架，编辑器的语言服务在工作区里运行 moon 时也能得到正确的平台。
echo ios > "$out/ws/gpui/.mobile-target"
rsync -a --delete --exclude='/.git' --exclude='/cli' --exclude='/dist' --exclude='_build/' --exclude='target/' \
  --exclude='.mooncakes/' --exclude='/host/target.mbt' --exclude='/.mobile-target' "$root/" "$out/ws/gpui/"
if [ "$app" = "$root" ]; then
  work=$out/ws/gpui
  entry=$package
  artifact=$package
else
  work=$out/ws
  module=$(sed -n 's/^name *= *"\([^"]*\)".*/\1/p' "$app/moon.mod" | head -1)
  [ -n "$module" ] || die "无法读取 $app/moon.mod 的模块名"
  [ "$(readlink "$work/app" || true)" = "$app" ] || ln -sfn "$app" "$work/app"
  printf 'members = ["app", "gpui"%s]\n' "${MOONBOW_PLUGIN_MEMBERS:+, $MOONBOW_PLUGIN_MEMBERS}" > "$work/moon.work"
  entry=app/$package
  artifact=$module/$package
fi
MOONBOW_PLUGIN_STATIC_LIBS=$(node "$root/scripts/lib/plugins.cjs" static "$MOONBOW_PLUGINS" "$sdk" "$out/_build")
export MOONBOW_PLUGIN_STATIC_LIBS
(cd "$work" && PATH="$out/bin:$PATH" moon build --release --target native --target-dir "$out/_build" "$entry")
exe=$out/_build/native/release/build/$artifact/$name.exe

# 始终从空目录打包，避免上一次真机签名的描述文件和签名混入未签名包。
stage=$(mktemp -d "$out/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
product=$stage/Payload/$name.app
mkdir -p "$product"
cp "$exe" "$product/$name"
cat > "$product/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$bundle</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$display_name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>$minimum</string>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>CADisableMinimumFrameDurationOnPhone</key><true/>
  <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key><dict>
    <key>UIApplicationSupportsMultipleScenes</key><false/>
    <key>UISceneConfigurations</key><dict>
      <key>UIWindowSceneSessionRoleApplication</key><array><dict>
        <key>UISceneConfigurationName</key><string>GPUI</string>
        <key>UISceneDelegateClassName</key><string>GPUIWindowSceneDelegate</string>
      </dict></array>
    </dict>
  </dict>
  <key>UISupportedInterfaceOrientations</key><array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
</dict></plist>
EOF
node "$root/scripts/lib/links.cjs" plist "$app" "$product/Info.plist"
plutil -lint "$product/Info.plist"
node "$root/scripts/lib/assets.cjs" sync "$app" "$product/moonbow_assets" > /dev/null
if [ "$sdk" = iphonesimulator ]; then
  codesign --force --sign - "$product"
elif [ -n "$identity" ]; then
  cp "$profile" "$product/embedded.mobileprovision"
  security cms -D -i "$product/embedded.mobileprovision" -o "$stage/profile.plist"
  # 描述文件可授权通配 App ID，签名时必须换成带实际 Bundle ID 的标识符。
  allowed=$(plutil -extract Entitlements.application-identifier raw "$stage/profile.plist")
  app_id=${allowed%%.*}.$bundle
  if [ "$app_id" != "$allowed" ]; then
    prefix=${allowed%\*}
    [ "$prefix" != "$allowed" ] && [ "${app_id#"$prefix"}" != "$app_id" ] \
      || die "描述文件的 App ID $allowed 与 BUNDLE_ID $bundle 不匹配"
  fi
  # 只取应用所需的基础权限，不直接照搬描述文件中授权的通配权限。
  entitlements=$stage/entitlements.plist
  plutil -create xml1 "$entitlements"
  plutil -insert application-identifier -string "$app_id" "$entitlements"
  team=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.team-identifier' "$stage/profile.plist")
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $team" "$entitlements"
  for key in get-task-allow beta-reports-active; do
    if value=$(plutil -extract "Entitlements.$key" raw "$stage/profile.plist" 2>/dev/null); then
      plutil -insert "$key" -bool "$value" "$entitlements"
    fi
  done
  node "$root/scripts/lib/links.cjs" entitlements "$app" "$entitlements"
  codesign --force --sign "$identity" --entitlements "$entitlements" --generate-entitlement-der "$product"
  codesign --verify --strict "$product"
else
  echo '真机应用未签名，无法直接安装。签名请同时设置 IOS_SIGN_IDENTITY 和 IOS_PROVISIONING_PROFILE。' >&2
fi
if [ "$action" = ipa ]; then
  archive=$name.ipa
  if [ -z "$identity" ]; then archive=$name-unsigned.ipa; fi
  ditto -c -k --norsrc --keepParent "$stage/Payload" "$stage/$archive"
  mv -f "$stage/$archive" "$out/$archive"
  echo "已生成 $out/$archive"
  exit 0
fi
rm -rf "$out/$name.app"
mv "$product" "$out/$name.app"
echo "已生成 $out/$name.app"
if [ "$action" = run ]; then
  device=${SIMULATOR_UDID:-booted}
  xcrun simctl install "$device" "$out/$name.app"
  xcrun simctl launch --terminate-running-process "$device" "$bundle"
fi
