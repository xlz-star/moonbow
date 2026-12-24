#!/bin/sh
# mb build hap、mb build app、mb run -d ohos：为每个 ABI 编译 libmoonbow.so，连同框架的
# ArkTS 宿主放进应用自己的 ohos/ 工程，写入版本号，再用 hvigor 打包。
# 用法：ohos.sh [run|hap|app] [入口包，默认 cmd/ohos]
# 签名用 ohos/build-profile.json5 里的 signingConfigs（DevEco 的签名配置写在这里）；设置
# OHOS_SIGNING_CONFIG 时改用这个 JSON 文件里的一份配置，只写进临时副本，不改动工程。
set -eu
. "$(cd "$(dirname "$0")" && pwd -P)/common.sh"
action=${1:-hap}
entry=${2:-cmd/ohos}
case "$action" in run|hap|app|plugins) ;; *) die "用法：$0 [run|hap|app] [入口包]" ;; esac
check_entry "$entry"
project=$app/ohos
[ -f "$project/build-profile.json5" ] && [ -f "$project/AppScope/app.json5" ] \
  || die "缺少鸿蒙工程 ${project}，请运行 mb create --platforms ohos ."
abis=${MOONBOW_OHOS_ABIS:-arm64-v8a}
# 插件：先检查工程满足插件的要求（权限、EntryAbility 接入），再编译。
. "$root/scripts/lib/plugins.sh"
plugins_prepare ohos "$entry"
node "$root/scripts/lib/plugins-ohos.cjs" check "$MOONBOW_PLUGINS" "$project" || exit 1
node "$root/scripts/lib/plugins-ohos.cjs" migrate "$project" || exit 1
main=$project/entry/src/main
mkdir -p "$main/ets/gpui" "$main/cpp/types/libmoonbow"
rsync -a --delete --exclude='/types/' --exclude='/plugins/' "$root/ohos/host/" "$main/ets/gpui/"
node "$root/scripts/lib/plugins-ohos.cjs" host "$MOONBOW_PLUGINS" "$main/ets/gpui"
rsync -a --delete "$root/ohos/host/types/" "$main/cpp/types/libmoonbow/"
# moonbow.json 声明的链接写进 module.json5（见 docs/links.md）。
node "$root/scripts/lib/links.cjs" ohos "$app" "$project" || exit 1
[ "$action" != plugins ] || exit 0

# 应用资源放进 rawfile（见 docs/assets.md）。旧工程的 .gitignore 没有这一项，提示加上。
assets=$(node "$root/scripts/lib/assets.cjs" sync "$app" "$main/resources/rawfile/moonbow_assets")
if [ -n "$assets" ] && ! grep -qs 'rawfile/moonbow_assets' "$project/.gitignore"; then
  warn '应用资源每次构建时复制到 ohos/entry/src/main/resources/rawfile/moonbow_assets/，请把 entry/src/main/resources/rawfile/moonbow_assets/ 加进 ohos/.gitignore'
fi

# 命令行工具的布局为 <tools>/{bin,sdk}，DevEco Studio 的布局为 Contents/{sdk,tools}。
sdk=${DEVECO_SDK_HOME:-${HOS_SDK_HOME:-}}
if [ -z "$sdk" ]; then
  for candidate in "$HOME/Applications/harmonyos-commandline-tools/command-line-tools/sdk" \
    /Applications/DevEco-Studio.app/Contents/sdk; do
    if [ -d "$candidate/default/openharmony/native" ]; then sdk=$candidate; break; fi
  done
fi
[ -d "$sdk/default/openharmony/native" ] || die '请将 DEVECO_SDK_HOME 指向包含 default/ 的 HarmonyOS SDK 目录'
DEVECO_SDK_HOME=$(cd "$sdk" && pwd -P)
tools=$(dirname "$DEVECO_SDK_HOME")
PATH="$tools/bin:$tools/tools/ohpm/bin:$tools/tools/hvigor/bin:$tools/tools/node/bin:$PATH"
export PATH DEVECO_SDK_HOME
for tool in node ohpm hvigorw; do
  command -v "$tool" >/dev/null 2>&1 || die "找不到 ${tool}，请检查 HarmonyOS 命令行工具"
done
command -v unzip >/dev/null 2>&1 || die '找不到 unzip，打包后要用它核对包里的 .so'

# 每个 ABI 编译一份 libmoonbow.so，和框架的宿主一起放进工程（这些文件不提交，见 ohos/.gitignore）。
# 应用自带的 .so 也在 entry/libs/<ABI>/ 里，只清掉上次放进去的 libmoonbow.so，包括这次不编译的 ABI。
lib_name=$(basename "$entry")
rm -f "$project"/entry/libs/*/libmoonbow.so
rmdir "$project"/entry/libs/* 2>/dev/null || :
old_ifs=$IFS
IFS=,
for abi in $abis; do
  IFS=$old_ifs
  case "$abi" in arm64-v8a|x86_64) ;; *) die "不支持的 ABI ${abi}，可选 arm64-v8a 或 x86_64" ;; esac
  OHOS_ABI=$abi sh "$root/scripts/ohos.sh" lib "$entry"
  mkdir -p "$project/entry/libs/$abi"
  cp -f "$app/_build/ohos/$abi/$lib_name/libmoonbow.so" "$project/entry/libs/$abi/"
  IFS=,
done
IFS=$old_ifs

# 版本号写进 AppScope/app.json5（和 flutter-ohos 一样改工程文件，只改这两个值）。
node - "$project/AppScope/app.json5" <<'JS'
const fs = require('fs')
const file = process.argv[2]
let text = fs.readFileSync(file, 'utf8')
const set = (key, value) => {
  const pattern = new RegExp(`("${key}"\\s*:\\s*)("[^"]*"|\\d+)`)
  if (!pattern.test(text)) throw new Error(`${file} 里没有 ${key}`)
  text = text.replace(pattern, (_, head) => head + value)
}
const { MOONBOW_BUILD_NAME: name, MOONBOW_BUILD_NUMBER: number } = process.env
if (name) set('versionName', JSON.stringify(name))
if (number) set('versionCode', String(Number(number)))
fs.writeFileSync(file, text)
JS

build_dir=$project
if [ -n "${OHOS_SIGNING_CONFIG:-}" ]; then
  [ -f "$OHOS_SIGNING_CONFIG" ] || die "找不到 $OHOS_SIGNING_CONFIG"
  build_dir=$app/_build/ohos/signed-project
  rm -rf "$build_dir"
  mkdir -p "$build_dir"
  trap 'rm -rf "$build_dir"' EXIT
  rsync -a --exclude=build/ --exclude=.hvigor/ --exclude=oh_modules/ --exclude=.cxx/ "$project/" "$build_dir/"
  chmod 600 "$build_dir/build-profile.json5"
  node - "$build_dir/build-profile.json5" "$OHOS_SIGNING_CONFIG" <<'JS'
const fs = require('fs')
const [, , file, config] = process.argv
const profile = JSON.parse(fs.readFileSync(file, 'utf8'))
const signing = JSON.parse(fs.readFileSync(config, 'utf8'))
profile.app.signingConfigs = [signing]
profile.app.products[0].signingConfig = signing.name
fs.writeFileSync(file, JSON.stringify(profile, null, 2) + '\n')
JS
fi

if [ "$mode" = debug ]; then build_mode=debug; else build_mode=release; fi
(
  cd "$build_dir"
  ohpm install --all
  if [ "$action" = app ]; then
    hvigorw --mode project -p product=default -p buildMode="$build_mode" assembleApp --no-daemon
  else
    hvigorw --mode module -p module=entry@default -p product=default -p buildMode="$build_mode" assembleHap --no-daemon
  fi
)

if [ "$action" = app ]; then
  built=$(find "$build_dir/build/outputs/default" -maxdepth 1 -name '*.app' | head -1)
  [ -n "$built" ] || die 'hvigor 没有产出 .app'
  dest=$app/_build/ohos/app
else
  built=$(ls "$build_dir"/entry/build/default/outputs/default/entry-default-signed.hap 2>/dev/null \
    || ls "$build_dir"/entry/build/default/outputs/default/entry-default-unsigned.hap)
  dest=$app/_build/ohos/hap
fi
# 库没打进包时要到运行才崩，所以打包后就核对：entry/libs 里的 .so 都要在包里。.app 里面套着 HAP。
if [ "$action" = app ]; then
  haps=$app/_build/ohos/app-haps
  rm -rf "$haps"
  unzip -qo "$built" '*.hap' -d "$haps"
  packed=$(find "$haps" -name '*.hap' -exec unzip -Z1 {} \;)
  rm -rf "$haps"
else
  packed=$(unzip -Z1 "$built")
fi
for lib in "$project"/entry/libs/*/*.so; do
  lib=${lib#"$project/entry/"}
  printf '%s\n' "$packed" | grep -Fxq "$lib" || die "$(basename "$built") 里缺少 ${lib}，请检查 build-profile.json5 的 abiFilters 和打包选项"
  [ -f "$project/entry/${lib%/*}/libmoonbow.so" ] \
    || warn "包里有 ${lib}，但这次没有编译这个 ABI 的 libmoonbow.so，在这种设备上无法启动。用 MOONBOW_OHOS_ABIS 加上这个 ABI，或者移走这个文件。"
done
case "$built" in *-unsigned.*) suffix=-unsigned ;; *) suffix= ;; esac
mkdir -p "$dest"
out=$dest/$name-$mode$suffix.${built##*.}
cp -f "$built" "$out"
report "$out"
[ -z "$suffix" ] || warn '没有签名配置，产物未签名，只能安装到模拟器。签名见 README 的“鸿蒙签名”。'

if [ "$action" = run ]; then
  set -- "$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc"
  target=${MOONBOW_DEVICE_ID:-${HDC_TARGET:-}}
  if [ -n "$target" ]; then set -- "$@" -t "$target"; fi
  if [ -n "$suffix" ]; then
    # 模拟器接受未签名的包，真机不接受
    case "$("$@" shell param get const.product.software.version)" in
      emulator*) ;;
      *) die '安装到真机需要签名' ;;
    esac
  fi
  bundle=$(node -e 'const t=require("fs").readFileSync(process.argv[1],"utf8");console.log(/"bundleName"\s*:\s*"([^"]+)"/.exec(t)[1])' "$project/AppScope/app.json5")
  result=$("$@" install -r "$out")
  printf '%s\n' "$result"
  case "$result" in *'install bundle successfully'*|*'install successfully'*) ;; *) die '安装未成功，请检查 hdc 连接和签名' ;; esac
  result=$("$@" shell aa start -a EntryAbility -b "$bundle")
  printf '%s\n' "$result"
  case "$result" in *'start ability successfully'*) ;; *) die '无法启动 EntryAbility' ;; esac
fi
