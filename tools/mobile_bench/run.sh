#!/bin/sh
# 三个平台共用 shared.mbt.in。鸿蒙默认只构建，提供签名参数后可指定 run。
set -eu
here=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$here/../.." && pwd -P)
platform=${1:-}
case "$platform" in
  ios) exec sh "$root/tools/ios_bench/run.sh" ;;
  android) action=${2:-run} ;;
  ohos) action=${2:-hap} ;;
  *) echo "用法：$0 ios | android [run|apk] | ohos [hap|run]" >&2; exit 2 ;;
esac
app=$root/_build/mobile_bench/$platform
export GPUI_APP_ROOT=$app BUNDLE_ID=${BUNDLE_ID:-dev.gpui.mobilebench}
mkdir -p "$app/main"
version=$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' "$root/moon.mod" | head -1)
cat > "$app/moon.mod" <<EOF
name = "local/bench"
version = "0.1.0"
preferred_target = "native"
import { "xlz-star/moonbow@$version" }
EOF
cat > "$app/main/moon.pkg" <<EOF
import {
  "xlz-star/moonbow/scene",
  "xlz-star/moonbow/$platform" @mobile,
  "xlz-star/moonbow/ui",
}
supported_targets = "native"
pkgtype(kind: "executable")
options("native-stub": [ "direct.c" ])
EOF
cp "$here/direct.c" "$app/main/"
cp "$here/shared.mbt.in" "$app/main/shared.mbt"
cp "$here/todo.mbt.in" "$app/main/todo.mbt"
cp "$here/main.mbt.in" "$app/main/main.mbt"
if [ "$platform" = android ]; then
  main=$app/android/app/src/main
  mkdir -p "$main/java"
  cp "$here/BenchApp.java" "$main/java/"
  sed 's/<application /<application android:name="dev.gpui.bench.BenchApp" /' \
    "$root/android/host/AndroidManifest.xml" > "$main/AndroidManifest.xml"
else
  mkdir -p "$app/ohos"
  cp "$here/Services.ets" "$app/ohos/"
fi
"$root/scripts/$platform.sh" "$action" main
[ "$action" = run ] || exit 0
if [ "$platform" = android ]; then
  pid=$(adb shell pidof "$BUNDLE_ID")
  set -- adb logcat -d --pid="$pid" -s GPUIBench:I
else
  set -- "${DEVECO_SDK_HOME:-$HOS_SDK_HOME}/default/openharmony/toolchains/hdc"
  if [ -n "${HDC_TARGET:-}" ]; then set -- "$@" -t "$HDC_TARGET"; fi
  # aa start 返回时应用进程可能仍在创建。
  for attempt in 1 2 3 4 5; do
    pid=$("$@" shell pidof "$BUNDLE_ID" | tr -d '\r')
    case "$pid" in ''|*[!0-9]*) pid= ;; *) break ;; esac
    sleep 1
  done
  [ -n "$pid" ] || { echo "未找到 $BUNDLE_ID 的进程" >&2; exit 1; }
  set -- "$@" shell hilog -x -T GPUIBench -P "$pid"
fi
[ -n "$pid" ] || exit 1
for n in $(seq 1 60); do
  "$@" > "$app/results.log"
  if grep -q 'GPUI BENCH OK' "$app/results.log"; then cat "$app/results.log"; exit 0; fi
  sleep 1
done
cat "$app/results.log" >&2
echo '没有收到 GPUI BENCH OK' >&2
exit 1
