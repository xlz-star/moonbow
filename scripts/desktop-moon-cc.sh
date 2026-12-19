#!/bin/sh
# 只在最终链接阶段添加库，库名在插件收集时校验。
set -efu
for arg in "$@"; do
  case "$arg" in
    -c|-E|-S) exec "$MOONBOW_DESKTOP_CC" -I"$MOONBOW_ROOT/include" "$@" ;;
  esac
done
# shellcheck disable=SC2086
exec "$MOONBOW_DESKTOP_CC" -I"$MOONBOW_ROOT/include" "$@" ${MOONBOW_PLUGIN_LDFLAGS:-}
