#!/bin/sh
# 只在最终链接阶段添加库，库名在插件收集时校验。自带的静态库每行一个路径，可以有空格，要排在它
# 依赖的系统库前面。
set -efu
for arg in "$@"; do
  case "$arg" in
    -c|-E|-S) exec "$MOONBOW_DESKTOP_CC" -I"$MOONBOW_ROOT/include" "$@" ;;
  esac
done
if [ -n "${MOONBOW_PLUGIN_STATIC_LIBS:-}" ]; then
  IFS='
'
  # shellcheck disable=SC2086
  set -- "$@" $MOONBOW_PLUGIN_STATIC_LIBS
  unset IFS
fi
# shellcheck disable=SC2086
exec "$MOONBOW_DESKTOP_CC" -I"$MOONBOW_ROOT/include" "$@" ${MOONBOW_PLUGIN_LDFLAGS:-}
