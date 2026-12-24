#!/bin/sh
# scripts/ohos.sh [hap|lib|run] [相对 MoonBit 模块的可执行包路径]
set -eu
die() { echo "错误：$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$(cd "${GPUI_APP_ROOT:-$root}" && pwd -P)
action=${1:-hap}
package=${2:-examples/ohos_todo}
case "$action" in
  hap|lib|run) ;;
  *) die "用法：$0 [hap|lib|run] [包路径]" ;;
esac
case "/$package/" in */../*|*/./*|*//*) die '请指定相对模块根目录的包路径' ;; esac
[ -f "$app/moon.mod" ] && [ -f "$app/$package/moon.pkg" ] || die "找不到 $app 下的 MoonBit 包 $package"
name=$(basename "$package")
bundle=${BUNDLE_ID:-dev.gpui.$(printf '%s' "$name" | tr -c 'A-Za-z0-9_' '_')}
abi=${OHOS_ABI:-arm64-v8a}
case "$abi" in
  arm64-v8a) export GPUI_OHOS_TRIPLE=aarch64-linux-ohos ;;
  x86_64) export GPUI_OHOS_TRIPLE=x86_64-linux-ohos ;;
  *) die 'OHOS_ABI 仅支持 arm64-v8a 或 x86_64' ;;
esac
sdk=${DEVECO_SDK_HOME:-${HOS_SDK_HOME:-}}
[ -d "$sdk/default/openharmony/native" ] || die '请将 DEVECO_SDK_HOME 指向包含 default 的 HarmonyOS SDK 目录'
export DEVECO_SDK_HOME="$(cd "$sdk" && pwd -P)"
sdk=$DEVECO_SDK_HOME/default
ndk=$sdk/openharmony/native
bin=$ndk/llvm/bin
version=$(node -p 'require(process.argv[1]).data.version' "$sdk/sdk-pkg.json")
export GPUI_MBT_OHOS=1 GPUI_MOBILE_CC="$bin/clang" GPUI_OHOS_SYSROOT="$ndk/sysroot"
mobile_target=ohos
[ -x "$GPUI_MOBILE_CC" ] || die "找不到鸿蒙 NDK 编译器 $GPUI_MOBILE_CC"
work=$app/_build/ohos/$abi
lib=$work/$name/libmoonbow.so
# 插件：上层脚本（mb build hap）已经收集过时沿用；系统库由编译器包装在链接时追加。
. "$root/scripts/lib/plugins.sh"
plugins_prepare ohos "$package"
. "$root/scripts/mobile-lib.sh"
[ "$action" != lib ] || exit 0

# 每个包有独立的 DevEco 工程。使用预编译 .so，无需让 Hvigor 再跑一遍 CMake。
template=$root/templates/ohos
project=$work/$name/project
main=$project/entry/src/main
mkdir -p "$main/ets/gpui" "$main/cpp/types/libmoonbow" "$project/entry/libs/$abi"
rsync -a "$template/" "$project/"
node "$root/scripts/lib/plugins-ohos.cjs" check "$MOONBOW_PLUGINS" "$project"
rsync -a --delete --exclude='types/' --exclude='/plugins/' "$root/ohos/host/" "$main/ets/gpui/"
node "$root/scripts/lib/plugins-ohos.cjs" host "$MOONBOW_PLUGINS" "$main/ets/gpui"
cp "$root/ohos/host/types/"* "$main/cpp/types/libmoonbow/"
cp "$lib" "$project/entry/libs/$abi/"
# 应用自己的 ArkTS：包目录下的 ohos/ 整个复制到 ets/（Services.ets 在根，工厂、组件按相对路径），
# 没有时用模块根目录的 ohos/Services.ets
if [ -d "$app/$package/ohos" ]; then
  rsync -a "$app/$package/ohos/" "$main/ets/"
elif [ -f "$app/ohos/Services.ets" ]; then
  cp "$app/ohos/Services.ets" "$main/ets/"
fi
node "$root/scripts/lib/assets.cjs" sync "$app" "$main/resources/rawfile/moonbow_assets" > /dev/null
node "$root/scripts/lib/links.cjs" ohos "$app" "$project"
mode=unsigned
if [ -n "${OHOS_SIGNING_CONFIG:-}" ]; then
  mode=signed
  # 签名材料只用于本次构建，不保留在生成的工程中。
  trap 'cp "$template/build-profile.json5" "$project/build-profile.json5"' EXIT
  chmod 600 "$project/build-profile.json5"
fi
node - "$project" "$bundle" "${MOONBOW_APP_NAME:-$name}" <<'JS'
const fs = require('fs')
const [, , project, bundle, name] = process.argv
function configure(relative, update) {
  const path = `${project}/${relative}`
  const json = JSON.parse(fs.readFileSync(path, 'utf8'))
  update(json)
  fs.writeFileSync(path, JSON.stringify(json, null, 2) + '\n')
}
configure('AppScope/app.json5', data => data.app.bundleName = bundle)
configure('AppScope/resources/base/element/string.json', data => data.string[0].value = name)
if (process.env.OHOS_SIGNING_CONFIG) {
  const config = JSON.parse(fs.readFileSync(process.env.OHOS_SIGNING_CONFIG, 'utf8'))
  configure('build-profile.json5', data => {
    data.app.signingConfigs = [config]
    data.app.products[0].signingConfig = config.name
  })
}
JS
(
  cd "$project"
  ohpm install --all
  hvigorw --mode module -p module=entry@default -p product=default -p buildMode=release assembleHap --no-daemon
)
hap=$work/$name/$name-$mode.hap
cp "$project/entry/build/default/outputs/default/entry-default-$mode.hap" "$hap"
echo "已生成 $hap"
if [ "$action" = run ]; then
  set -- "$sdk/openharmony/toolchains/hdc"
  if [ -n "${HDC_TARGET:-}" ]; then set -- "$@" -t "$HDC_TARGET"; fi
  result=$("$@" install -r "$hap")
  printf '%s\n' "$result"
  case "$result" in *'install bundle successfully'*|*'install successfully'*) ;; *) die '安装未成功，请检查 hdc 连接和 HAP 签名' ;; esac
  result=$("$@" shell aa start -a EntryAbility -b "$bundle")
  printf '%s\n' "$result"
  case "$result" in *'start ability successfully'*) ;; *) die '无法启动 EntryAbility' ;; esac
fi
