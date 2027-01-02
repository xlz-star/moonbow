#!/bin/sh
# scripts/web.sh [build|serve] [相对 MoonBit 模块的可执行包路径] [端口]
#
# 把应用编译成 wasm-gc，连同 JS 运行时、WGSL 着色器、字体和应用资源一起放进一个静态目录
# （默认 `_build/web/<包名>/`），可以直接交给任何静态文件服务器。`serve` 先构建，再在本机
# 起一个静态服务器（默认端口 8000，0 为随机端口）。
#
# 环境变量：
#   WEB_PROFILE=release|debug  编译模式，默认 release（moonc 的 wasm-gc 调试构建会在链接时
#                              崩溃，见 docs/host-web.md）
#   MOONBOW_OUTPUT_DIR         最终产物的输出根目录，默认 <应用根目录>/_build；相对路径按应用根目录解析
#   MOONBOW_WEB_OUT            输出目录，默认 <MOONBOW_OUTPUT_DIR>/web/<包名>
#   MOONBOW_WEB_TARGET_DIR     传给 moon 的 --target-dir
#   MOONBOW_WEB_MOON_FLAGS     额外传给 moon build 的参数，例如 --no-strip（保留函数名，分析性能用）
#   MOONBOW_WEB_FONT_DIR       放 NotoSans-Latin-wght.ttf 的目录，默认从 moon_swash 依赖里取
#   MOONBOW_WEB_CJK_FONT       额外打包的中日韩字体（单个 .ttf/.otf）。不设时中日韩文字和 emoji
#                              用浏览器的系统字体画，见 docs/host-web.md
#   MOONBOW_WEB_MONO_FONT      额外打包的等宽字体（族名需带 Mono）
set -eu
die() { echo "错误：$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$(cd "${GPUI_APP_ROOT:-$root}" && pwd -P)
action=${1:-build}
package=${2:-examples/web_counter}
port=${3:-8000}
case "$action" in
  build|serve) ;;
  *) die "用法：$0 [build|serve] [包路径] [端口]" ;;
esac
case "/$package/" in */../*|*/./*|*//*) die '请指定相对模块根目录的包路径' ;; esac
[ -f "$app/moon.mod" ] && [ -f "$app/$package/moon.pkg" ] || die "找不到 ${app} 下的 MoonBit 包 ${package}"
command -v node >/dev/null 2>&1 || die '需要 node（构建时提取着色器、本地服务器）'
profile=${WEB_PROFILE:-release}
case "$profile" in
  release) flag="--release ${MOONBOW_WEB_MOON_FLAGS:-}" ;;
  debug) flag="${MOONBOW_WEB_MOON_FLAGS:-}" ;;
  *) die 'WEB_PROFILE 只能是 release 或 debug' ;;
esac
node "$root/scripts/lib/assets.cjs" check "$app"
name=$(basename "$package")
case "${MOONBOW_OUTPUT_DIR:-}" in
  '') out_root=$app/_build ;;
  /*) out_root=$MOONBOW_OUTPUT_DIR ;;
  [A-Za-z]:[\\/]*) out_root=$MOONBOW_OUTPUT_DIR ;;
  *) out_root=$app/$MOONBOW_OUTPUT_DIR ;;
esac
out=${MOONBOW_WEB_OUT:-$out_root/web/$name}

echo "构建 ${package}（wasm-gc，${profile}）" >&2
log=$(mktemp)
trap 'rm -f "$log"' EXIT
(cd "$app" && moon build --target wasm-gc $flag ${MOONBOW_WEB_TARGET_DIR:+--target-dir "$MOONBOW_WEB_TARGET_DIR"} --no-render "$package") >"$log" 2>&1 \
  || {
    cat "$log" >&2
    if [ "$profile" = debug ] && grep -q 'Basic_hash_int.Key_not_found' "$log"; then
      die 'moonc 的 wasm-gc 调试构建有缺陷（见 docs/host-web.md），请改用 --release 或 --profile（直接用本脚本时去掉 WEB_PROFILE=debug）'
    fi
    die 'moon build 失败'
  }
wasm=$(sed -n 's|.*wasm-gc  *\(/.*\.wasm\)$|\1|p' "$log" | tail -1)
[ -f "$wasm" ] || { cat "$log" >&2; die '没有找到 moon 产出的 wasm'; }

rm -rf "$out"
mkdir -p "$out/fonts"
cp "$wasm" "$out/app.wasm"
cp "$root"/web/runtime/*.js "$out/"
cp "$root/web/template/index.html" "$out/index.html"
node "$root/scripts/lib/web-shaders.cjs" "$out/shaders.wgsl"

# 应用资源（见 docs/assets.md）。没有声明时也写一份空清单，页面启动时要读它。
node "$root/scripts/lib/assets.cjs" sync --always "$app" "$out/moonbow_assets" > /dev/null

# 字体：默认字体用 Noto Sans（SIL OFL 1.1，随 moon_swash 依赖发布，可以再分发）。
fonts=
add_font() { # 源文件 目标文件名
  cp "$1" "$out/fonts/$2"
  fonts="$fonts\"$2\","
}
fontdir=${MOONBOW_WEB_FONT_DIR:-}
if [ -z "$fontdir" ]; then
  for dir in "$app/.mooncakes/Milky2018/moon_swash/docs/assets" "$root/.mooncakes/Milky2018/moon_swash/docs/assets"; do
    if [ -f "$dir/NotoSans-Latin-wght.ttf" ]; then fontdir=$dir; break; fi
  done
fi
[ -f "$fontdir/NotoSans-Latin-wght.ttf" ] || die '找不到 NotoSans-Latin-wght.ttf，请用 MOONBOW_WEB_FONT_DIR 指定'
add_font "$fontdir/NotoSans-Latin-wght.ttf" NotoSans-Latin-wght.ttf
cp "$fontdir/NotoSans-OFL.txt" "$out/fonts/NotoSans-OFL.txt" 2>/dev/null || true
if [ -n "${MOONBOW_WEB_MONO_FONT:-}" ]; then
  [ -f "$MOONBOW_WEB_MONO_FONT" ] || die "找不到 ${MOONBOW_WEB_MONO_FONT}"
  add_font "$MOONBOW_WEB_MONO_FONT" "$(basename "$MOONBOW_WEB_MONO_FONT")"
fi
if [ -n "${MOONBOW_WEB_CJK_FONT:-}" ]; then
  [ -f "$MOONBOW_WEB_CJK_FONT" ] || die "找不到 ${MOONBOW_WEB_CJK_FONT}"
  add_font "$MOONBOW_WEB_CJK_FONT" "$(basename "$MOONBOW_WEB_CJK_FONT")"
fi
printf '[%s]\n' "${fonts%,}" >"$out/fonts/fonts.json"

echo "已生成 ${out}（$(du -sh "$out" | cut -f1)）" >&2
if [ "$action" = serve ]; then
  exec node "$root/scripts/lib/web-serve.cjs" "$out" "$port"
fi
