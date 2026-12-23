#!/bin/sh
# 在宿主机上编译并运行 ohos/accessibility.c 的测试台：ArkUI 接口用假实现，头文件取自鸿蒙 SDK。
set -eu
here=$(cd "$(dirname "$0")" && pwd -P)
sdk=${DEVECO_SDK_HOME:-${HOS_SDK_HOME:-}}
header=$sdk/default/openharmony/native/sysroot/usr/include/arkui/native_interface_accessibility.h
[ -f "$header" ] || { echo "错误：请将 DEVECO_SDK_HOME 指向包含 default 的 HarmonyOS SDK 目录" >&2; exit 1; }
moon=${MOON_HOME:-$HOME/.moon}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/arkui"
cp "$header" "$work/arkui/"
"${CC:-clang}" -std=gnu11 -g -D__OHOS__ -fsanitize=address,undefined -Wall \
  -I "$work" -I "$moon/include" -I "$here/.." \
  "$here/accessibility_test.c" "${A11Y_SOURCE:-$here/../accessibility.c}" "$moon/lib/runtime/runtime.c" \
  -lm -o "$work/test"
"$work/test"
