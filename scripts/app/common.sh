#!/bin/sh
# scripts/app 下各平台脚本共用。由 mb 调用时环境变量都已设好；自定义的 mobile_script
# 也可以在准备好自己的输入后调用这些脚本。变量的含义见 README 的“打包与发布”。
die() { echo "错误：$*" >&2; exit 1; }
warn() { echo "警告：$*" >&2; }

root=$(cd "$(dirname "$0")/../.." && pwd -P)
app=$(cd "${MOONBOW_APP_ROOT:-${GPUI_APP_ROOT:-.}}" && pwd -P)
[ -f "$app/moon.mod" ] || die "$app 不是 MoonBit 应用根目录（缺少 moon.mod）"
mode=${MOONBOW_BUILD_MODE:-release}
case "$mode" in debug|profile|release) ;; *) die "MOONBOW_BUILD_MODE 只能是 debug、profile 或 release：$mode" ;; esac
name=${MOONBOW_APP_NAME:-$(basename "$app")}
export MOONBOW_BUILD_MODE=$mode
# 最终产物的输出根目录，默认 _build。中间文件仍在 _build 下。
case "${MOONBOW_OUTPUT_DIR:-}" in
  '') out_root=$app/_build ;;
  /*) out_root=$MOONBOW_OUTPUT_DIR ;;
  [A-Za-z]:[\\/]*) out_root=$MOONBOW_OUTPUT_DIR ;;
  *) out_root=$app/$MOONBOW_OUTPUT_DIR ;;
esac
export MOONBOW_OUTPUT_DIR=$out_root
# 底层编译脚本沿用旧的变量名。
export GPUI_APP_ROOT=$app GPUI_ROOT=$root MOONBOW_ROOT=$root MOONBOW_APP_ROOT=$app
if [ -n "${MOONBOW_DEFINES_FILE:-}" ]; then
  [ -f "$MOONBOW_DEFINES_FILE" ] || die "找不到常量文件 $MOONBOW_DEFINES_FILE"
fi

# 报告最终产物：mb 在构建结束时统一列出。
report() {
  echo "已生成 $1"
  if [ -n "${MOONBOW_ARTIFACTS:-}" ]; then printf '%s\n' "$1" >> "$MOONBOW_ARTIFACTS"; fi
}

# 检查入口包，取它的目录名（底层脚本用它命名产物目录）。
check_entry() {
  case "/$1/" in */../*|*/./*|*//*) die '请指定相对应用根目录的包路径' ;; esac
  [ -f "$app/$1/moon.pkg" ] || die "找不到入口包 $app/$1"
}
