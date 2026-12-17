#!/bin/sh
# scripts/android.sh [run|apk|lib] [相对 MoonBit 模块的可执行包路径]
# 用 NDK 交叉编译，直接用 Android SDK Build Tools 打包调试 APK。
set -eu
die() { echo "错误：$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$(cd "${GPUI_APP_ROOT:-$root}" && pwd -P)
action=${1:-apk}
package=${2:-examples/android_todo}
case "$action" in
  run|apk|lib) ;;
  *) die "用法：$0 [run|apk|lib] [包路径]" ;;
esac
case "/$package/" in */../*|*/./*|*//*) die '请指定相对模块根目录的包路径' ;; esac
[ -f "$app/moon.mod" ] && [ -f "$app/$package/moon.pkg" ] || die "找不到 $app 下的 MoonBit 包 $package"
name=$(basename "$package")
bundle=${BUNDLE_ID:-dev.gpui.$(printf '%s' "$name" | tr -c 'A-Za-z0-9_' '_')}
abi=${ANDROID_ABI:-arm64-v8a}
case "$abi" in
  arm64-v8a) triple=aarch64-linux-android ;;
  x86_64) triple=x86_64-linux-android ;;
  *) die "ANDROID_ABI 仅支持 arm64-v8a 或 x86_64" ;;
esac
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) die '请在 macOS 或 Linux 上运行' ;;
esac
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[ -d "$sdk" ] || die '请设置 ANDROID_HOME 指向 Android SDK'
sdk=$(cd "$sdk" && pwd -P)
ndk=${ANDROID_NDK_HOME:-}
if [ -z "$ndk" ]; then
  # SDK Manager 会保留未完成安装的版本目录，只考虑含编译器的工具链。
  ndk=$(for dir in "$sdk"/ndk/*; do
    if [ -x "$dir/toolchains/llvm/prebuilt/$host/bin/${triple}29-clang" ]; then printf '%s\n' "$dir"; fi
  done | sort -V | tail -1)
fi
bin=$ndk/toolchains/llvm/prebuilt/$host/bin
export GPUI_MOBILE_CC="$bin/${triple}29-clang" GPUI_MBT_ANDROID=1
mobile_target=android
[ -x "$GPUI_MOBILE_CC" ] || die '请安装 Android NDK 或设置 ANDROID_NDK_HOME'
out=$app/_build/android
work=$out/$abi
version=$(basename "$ndk")
lib=$out/$name/jniLibs/$abi/libgpui.so
. "$root/scripts/mobile-lib.sh"
[ "$action" != lib ] || exit 0

sdkjar=$sdk/platforms/android-36/android.jar
tools=$sdk/build-tools/${ANDROID_BUILD_TOOLS:-36.0.0}
[ -f "$sdkjar" ] && [ -x "$tools/d8" ] || die '请安装 Android SDK Platform 36 和 Build Tools 36.0.0'
[ -z "${JAVA_HOME:-}" ] || PATH=$JAVA_HOME/bin:$PATH
host_src=$root/android/host
main_src=$app/android/app/src/main
manifest=$host_src/AndroidManifest.xml
if [ -f "$main_src/AndroidManifest.xml" ]; then
  manifest=$main_src/AndroidManifest.xml
elif [ -n "${MOONBOW_APP_NAME:-}" ]; then
  case "$MOONBOW_APP_NAME" in *[!A-Za-z0-9_-]*) die '应用名只能包含字母、数字、连字符和下划线' ;; esac
  sed "s/android:label=\"Moonbow\"/android:label=\"$MOONBOW_APP_NAME\"/" "$manifest" > "$work/AndroidManifest.xml"
  manifest=$work/AndroidManifest.xml
fi
stage=$(mktemp -d "$work/apk.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cd "$stage"
mkdir -p classes "lib/$abi"
cp "$lib" "lib/$abi/libgpui.so"
set -- "$host_src"/dev/gpui/*.java
if [ -d "$main_src/java" ]; then
  find "$main_src/java" -name '*.java' -type f -print > sources
  while IFS= read -r src; do set -- "$@" "$src"; done < sources
fi
javac -encoding UTF-8 --release 17 -classpath "$sdkjar" -d classes "$@"
jar --create --file classes.jar -C classes .
"$tools/d8" --release --lib "$sdkjar" --min-api 29 --output . classes.jar
"$tools/aapt2" link -I "$sdkjar" --manifest "$manifest" \
  --rename-manifest-package "$bundle" -o unsigned.apk
zip -q -0 unsigned.apk classes.dex "lib/$abi/libgpui.so"
"$tools/zipalign" -P 16 -f 4 unsigned.apk aligned.apk
# 使用本地生成的测试密钥。发布时由应用自己的 Android 工程负责签名。
key=$out/debug.keystore
if [ -n "${MOONBOW_APP_NAME:-}" ]; then
  # clean 之后仍能覆盖安装同一个调试应用。
  mkdir -p "$app/.moonbow"
  key=$app/.moonbow/debug.keystore
fi
if [ ! -f "$key" ]; then
  keytool -genkeypair -keystore debug.keystore -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
    -dname 'CN=Android Debug,O=Android,C=US'
  # 两个 ABI 同时首次打包时共用先生成的密钥。
  ln debug.keystore "$key" || [ -f "$key" ]
fi
apk=$work/$name.apk
"$tools/apksigner" sign --ks "$key" --ks-key-alias androiddebugkey \
  --ks-pass pass:android --key-pass pass:android --out "$apk" aligned.apk
"$tools/apksigner" verify "$apk"
echo "已生成 $apk"
if [ "$action" = run ]; then
  adb=$sdk/platform-tools/adb
  # 仅声明 LAUNCHER 的 Activity 不匹配隐式启动所需的 DEFAULT，显式启动清单中的入口。
  entry=$("$tools/aapt2" dump badging "$apk" | awk -F"'" '/^launchable-activity:/{print $2; exit}')
  [ -n "$entry" ] || die '应用清单中没有 MAIN/LAUNCHER 入口'
  "$adb" install -r "$apk"
  "$adb" shell am start -W -n "$bundle/$entry"
fi
