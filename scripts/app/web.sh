#!/bin/sh
# mb build web、mb run -d web：把入口包编译成 wasm-gc，连同 JS 运行时、着色器和字体放进静态目录
# `<输出目录>/web/<应用名>/`（默认 `_build/web/<应用名>/`）；run 再在本机起静态服务器。
# 实际的构建在 scripts/web.sh。
# 用法：web.sh [run|build] [入口包，默认 cmd/web]
#
# 环境变量（mb 设置或自己指定）：
#   MOONBOW_BUILD_MODE   debug | profile | release：debug 不优化；profile 优化并保留函数名；
#                        release 优化并去掉调试信息
#   MOONBOW_WEB_PORT     run 的端口，默认 8000（0 为随机端口）
#   MOONBOW_WEB_CJK_FONT、MOONBOW_WEB_MONO_FONT、MOONBOW_WEB_FONT_DIR  字体，见 docs/host-web.md
set -eu
. "$(cd "$(dirname "$0")" && pwd -P)/common.sh"
action=${1:-build}
entry=${2:-cmd/web}
case "$action" in run|build) ;; *) die "用法：$0 [run|build] [入口包]" ;; esac
check_entry "$entry"
out=${MOONBOW_WEB_OUT:-$out_root/web/$name}
export MOONBOW_WEB_OUT=$out
case "$mode" in
  debug) export WEB_PROFILE=debug ;;
  profile) export WEB_PROFILE=release MOONBOW_WEB_MOON_FLAGS="--no-strip ${MOONBOW_WEB_MOON_FLAGS:-}" ;;
  release) export WEB_PROFILE=release ;;
esac
if [ "$action" = run ]; then
  exec sh "$root/scripts/web.sh" serve "$entry" "${MOONBOW_WEB_PORT:-8000}"
fi
sh "$root/scripts/web.sh" build "$entry"
report "$out"
