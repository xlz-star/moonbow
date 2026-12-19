#!/bin/sh
# Moon 的可执行包生成 int main(int, char **)。由移动端宿主加载 .so 后调用它。
# 插件的 C 代码用 #include <moonbow/jni.h> 引用框架的公开头文件；插件清单声明的系统库
# 由 scripts/lib/plugins.sh 放进 MOONBOW_PLUGIN_LDFLAGS，在最终链接时追加。
set -eu
compile=0
output=0
for arg in "$@"; do
  case "$arg" in
    -c) compile=1 ;;
    -o) output=1 ;;
    "$GPUI_MOBILE_BUILD"/*.c) set -- -Dmain=gpui_moon_main "$@" ;;
  esac
done
ws=${GPUI_MOBILE_BUILD%/*}/ws/gpui
if [ "$compile" = 1 ]; then
  set -- -I"$ws/ios/buffer" -I"$ws/include" -fPIC -ffunction-sections -fdata-sections -fvisibility=hidden "$@"
elif [ "$output" = 1 ]; then
  # shellcheck disable=SC2086 # 清单里的库名和框架名不含空白，按词拆开
  set -- -shared -Wl,-soname,libgpui.so -Wl,-z,defs -Wl,-z,max-page-size=16384 \
    -Wl,--gc-sections "$@" ${MOONBOW_PLUGIN_LDFLAGS:-} -lm
fi
if [ "${GPUI_MBT_OHOS:-}" = 1 ]; then
  if [ "${MOONBOW_PLUGIN_HMS:-}" = 1 ]; then
    hms=$DEVECO_SDK_HOME/default/hms/native/sysroot/usr
    if [ "$compile" = 1 ]; then
      set -- -I"$hms/include" "$@"
    elif [ "$output" = 1 ]; then
      set -- -L"$hms/lib/$GPUI_OHOS_TRIPLE" "$@"
    fi
  fi
  set -- --target="$GPUI_OHOS_TRIPLE" --sysroot="$GPUI_OHOS_SYSROOT" "$@"
fi
exec "$GPUI_MOBILE_CC" "$@"
