#!/bin/sh
# mb build apk、mb build appbundle、mb run -d android：为每个 ABI 编译 libmoonbow.so，写入
# android/moonbow.properties，再用应用自己的 android/ Gradle 工程打包。
# 用法：android.sh [run|apk|appbundle] [入口包，默认 cmd/android]
set -eu
. "$(cd "$(dirname "$0")" && pwd -P)/common.sh"
action=${1:-apk}
entry=${2:-cmd/android}
case "$action" in run|apk|appbundle|plugins) ;; *) die "用法：$0 [run|apk|appbundle] [入口包]" ;; esac
check_entry "$entry"
project=$app/android
[ -f "$project/app/build.gradle.kts" ] || [ -f "$project/app/build.gradle" ] \
  || die "缺少 Android 工程 ${project}，请运行 mb create --platforms android ."
node "$root/scripts/lib/plugins-android.cjs" check-project "$project" || exit 1
. "$root/scripts/lib/plugins.sh"
plugins_prepare android "$entry"
abis=${MOONBOW_ANDROID_ABIS:-arm64-v8a}
split=${MOONBOW_ANDROID_SPLIT_PER_ABI:-0}
[ "$split" != 1 ] || [ "$action" = apk ] || die '--split-per-abi 只用于 apk'
lib_name=$(basename "$entry")
jni=$app/_build/android/$lib_name/jniLibs
# 框架宿主和插件放进 Gradle 库模块 :moonbow，应用模块依赖它（见 docs/plugins.md）。
module=$app/_build/android/moonbow
# moonbow.json 声明的链接（见 docs/links.md）写在这个模块的 Manifest 里。
node "$root/scripts/lib/plugins-android.cjs" gradle "$MOONBOW_PLUGINS" "$module" "$root" "$app" || exit 1
# 应用资源也由这个模块带进 APK 和 AAB，应用的 Gradle 工程不用改（见 docs/assets.md）。
node "$root/scripts/lib/assets.cjs" sync "$app" "$module/assets/moonbow_assets" > /dev/null
props=$project/moonbow.properties
if [ "$action" = plugins ]; then
  # 保留上次打包时的 ABI 和版本设置，只刷新生成目录。
  if [ -f "$props" ]; then grep -vE '^moonbow\.(root|module|jniLibs)=' "$props" > "$props.tmp" || :
  else echo '# 由 mb 生成，不要编辑或提交。' > "$props.tmp"; fi
  printf 'moonbow.root=%s\nmoonbow.module=%s\nmoonbow.jniLibs=%s\n' "$root" "$module" "$jni" >> "$props.tmp"
  mv -f "$props.tmp" "$props"
  exit 0
fi

case "$(uname -s)" in
  Darwin) sdk_default=$HOME/Library/Android/sdk ;;
  Linux) sdk_default=$HOME/Android/Sdk ;;
  *) die '请在 macOS 或 Linux 上构建 Android 应用' ;;
esac
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$sdk_default}}"
[ -d "$ANDROID_HOME/platforms" ] || die '请设置 ANDROID_HOME 指向 Android SDK'
if [ -z "${JAVA_HOME:-}" ] && [ "$(uname -s)" = Darwin ]; then
  for jdk in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17; do
    if [ -x "$jdk/libexec/openjdk.jdk/Contents/Home/bin/java" ]; then
      export JAVA_HOME="$jdk/libexec/openjdk.jdk/Contents/Home"
      break
    fi
  done
fi
if [ -n "${JAVA_HOME:-}" ]; then PATH=$JAVA_HOME/bin:$PATH; fi
command -v java >/dev/null || die '请安装 JDK 17 并设置 JAVA_HOME'

# 每个 ABI 编译一份 libmoonbow.so，放进 Gradle 读取的 jniLibs 目录。
old_ifs=$IFS
IFS=,
for abi in $abis; do
  IFS=$old_ifs
  case "$abi" in arm64-v8a|x86_64) ;; *) die "不支持的 ABI ${abi}，可选 arm64-v8a 或 x86_64" ;; esac
  ANDROID_ABI=$abi sh "$root/scripts/android.sh" lib "$entry"
  IFS=,
done
IFS=$old_ifs


# Properties 文件里反斜杠和冒号要转义。
prop() { printf '%s=%s\n' "$1" "$(printf '%s' "$2" | sed -e 's/\\/\\\\/g' -e 's/:/\\:/g')"; }
{
  echo '# 由 mb 生成，不要编辑或提交。'
  prop moonbow.root "$root"
  prop moonbow.module "$module"
  prop moonbow.jniLibs "$jni"
  prop moonbow.abis "$abis"
  prop moonbow.splitPerAbi "$([ "$split" = 1 ] && echo true || echo false)"
  if [ -n "${MOONBOW_BUILD_NAME:-}" ]; then prop moonbow.buildName "$MOONBOW_BUILD_NAME"; fi
  if [ -n "${MOONBOW_BUILD_NUMBER:-}" ]; then prop moonbow.buildNumber "$MOONBOW_BUILD_NUMBER"; fi
} > "$props.tmp"
mv -f "$props.tmp" "$props"

if [ "$mode" = debug ]; then variant=Debug; else variant=Release; fi
type=$(printf '%s' "$variant" | tr 'A-Z' 'a-z')
if [ "$type" = release ] && [ ! -f "$project/key.properties" ]; then
  warn "没有 android/key.properties，$mode 包用 debug 证书签名，不能上架应用商店。配置方法见 README 的“Android 签名”。"
fi
if [ -n "${GRADLE_BIN:-}" ]; then
  gradle=$GRADLE_BIN
elif [ -x "$project/gradlew" ]; then
  gradle=$project/gradlew
else
  gradle=$(command -v gradle) || die '找不到 android/gradlew，也没有安装 Gradle'
fi
if [ "$action" = appbundle ]; then task=bundle$variant; else task=assemble$variant; fi
outputs=$project/app/build/outputs
rm -rf "$outputs/apk/$type" "$outputs/bundle/$type"
"$gradle" --project-dir "$project" ":app:$task"

if [ "$action" = appbundle ]; then
  dest=$app/_build/android/bundle
  mkdir -p "$dest"
  built=$(find "$outputs/bundle/$type" -name '*.aab' | head -1)
  [ -n "$built" ] || die "Gradle 没有产出 .aab"
  cp -f "$built" "$dest/$name-$mode.aab"
  report "$dest/$name-$mode.aab"
  exit 0
fi
dest=$app/_build/android/apk
mkdir -p "$dest"
apk=
for built in "$outputs/apk/$type"/*.apk; do
  [ -f "$built" ] || die "Gradle 没有产出 .apk"
  # app-release.apk、app-arm64-v8a-release.apk 换成应用名和构建模式。
  abi=$(basename "$built" .apk | sed -e 's/^app-//' -e "s/-\{0,1\}$type\$//")
  out=$dest/$name${abi:+-$abi}-$mode.apk
  cp -f "$built" "$out"
  report "$out"
  apk=$out
done

if [ "$action" = run ]; then
  tools=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
  adb=$ANDROID_HOME/platform-tools/adb
  serial=${MOONBOW_DEVICE_ID:-${ANDROID_SERIAL:-}}
  if [ -n "$serial" ]; then set -- -s "$serial"; else set --; fi
  badging=$("$tools/aapt2" dump badging "$apk")
  package=$(printf '%s\n' "$badging" | awk -F"'" '/^package:/{print $2; exit}')
  activity=$(printf '%s\n' "$badging" | awk -F"'" '/^launchable-activity:/{print $2; exit}')
  [ -n "$activity" ] || die '应用清单中没有 MAIN/LAUNCHER 入口'
  "$adb" "$@" install -r "$apk"
  "$adb" "$@" shell am start -W -n "$package/$activity"
fi
