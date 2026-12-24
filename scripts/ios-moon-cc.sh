#!/bin/sh
# MOON_CC 包装，由 ios-build-moon.sh 配置环境后交给 moon 使用。
#
# moon 把可执行包编译成一个 C 文件再链接成 exe。Xcode 才是最终链接者，所以这里：
#   1. 编译：统一 iOS 目标和 SDK；给运行时 C 和 moonbitlang/async（moonsqlite 等包会带上它）
#      补上 iOS SDK 缺失的头文件；
#      只给 moon 生成的应用 C 文件加 -Dmain=$GPUI_IOS_ENTRY，使入口变成
#      int gpui_moon_main(int, char **)，其它 C（含各包的 stub）不受影响；
#      MoonBit 自己的 C（应用和运行时）经过 worker-cc.cjs，让 @worker 能用线程，见 docs/worker.md；
#   2. 链接：不真的链接。把所有 .o/.a 合并成一个静态库写到 -o 指定的路径，
#      其余链接参数（-framework、-l 等）按原顺序写到同名的 .flags 响应文件，合并前的
#      静态库列表写到 .inputs（analyze-size.cjs 用它查 C 代码来自哪个包）；
#   3. 其余调用（如 -dumpmachine）原样转给 clang。
#
# 环境变量：GPUI_IOS_CLANG  GPUI_IOS_LIBTOOL  GPUI_IOS_TARGET  GPUI_IOS_SDKROOT
#   GPUI_IOS_RUNTIME_INC（scripts/ios-runtime）  GPUI_IOS_GENERATED（moon 的 target 目录，规范化路径）
#   GPUI_IOS_ENTRY（默认 gpui_moon_main）  GPUI_IOS_INCLUDE（框架的公开头文件目录 include）
#   MOONBOW_PLUGIN_STATIC_LIBS（插件自带的静态库，每行一个路径，一起并进合并后的静态库）
set -efu

cc() {
  exec "$GPUI_IOS_CLANG" -target "$GPUI_IOS_TARGET" -isysroot "$GPUI_IOS_SDKROOT" "$@"
}

compile=0
output=
previous=
for arg in "$@"; do
  [ "$previous" = -o ] && output=$arg
  [ "$arg" = -c ] && compile=1
  previous=$arg
done

if [ "$compile" = 1 ]; then
  # 插件的 C 代码用 #include <moonbow/jni.h> 这类写法引用框架的公开头文件。
  if [ -n "${GPUI_IOS_INCLUDE:-}" ]; then set -- "-I$GPUI_IOS_INCLUDE" "$@"; fi
  for arg in "$@"; do
    case "$arg" in
      */lib/runtime/*.c|*/moonbitlang/async/*.c)
        set -- "-I$GPUI_IOS_RUNTIME_INC" "$@"
        break ;;
    esac
  done
  moonbit=0
  for arg in "$@"; do
    case "$arg" in
      "$GPUI_IOS_GENERATED"/*.c)
        moonbit=1
        # worker-cc.cjs 会用同样的参数编译运行时来检查，也要能找到补的头文件。
        set -- "-I$GPUI_IOS_RUNTIME_INC" "-Dmain=${GPUI_IOS_ENTRY:-gpui_moon_main}" "$@"
        break ;;
      */lib/runtime/*.c)
        moonbit=1
        break ;;
    esac
  done
  if [ "$moonbit" = 1 ] && [ -n "${GPUI_IOS_INCLUDE:-}" ]; then
    exec node "$GPUI_IOS_INCLUDE/../scripts/lib/worker-cc.cjs" \
      "$GPUI_IOS_CLANG" -target "$GPUI_IOS_TARGET" -isysroot "$GPUI_IOS_SDKROOT" "$@"
  fi
  cc "$@"
fi
[ -n "$output" ] || cc "$@"

if [ -n "${MOONBOW_PLUGIN_STATIC_LIBS:-}" ]; then
  IFS='
'
  # shellcheck disable=SC2086
  set -- "$@" $MOONBOW_PLUGIN_STATIC_LIBS
  unset IFS
fi
# 链接。轮转参数：输入文件留在 "$@" 末尾，其余写入 flags，-o 及其值丢弃。
flags=$(mktemp "${TMPDIR:-/tmp}/gpui-flags.XXXXXX")
trap 'rm -f "$flags"' EXIT
remaining=$#
while [ "$remaining" -gt 0 ]; do
  arg=$1
  shift
  remaining=$((remaining - 1))
  case "$arg" in
    -o) shift; remaining=$((remaining - 1)) ;;
    *.o|*.a)
      [ -f "$arg" ] || { echo "ios-moon-cc: 找不到链接输入 $arg" >&2; exit 1; }
      set -- "$@" "$arg" ;;
    -O*|-g|-g[0-9]|-gdwarf*) ;;
    *) printf '%s\n' "$arg" >> "$flags" ;;
  esac
done

mkdir -p "$(dirname "$output")"
printf '%s\n' "$@" > "$output.inputs"
# 不同包的归档可能含同名成员，libtool 会警告但仍会保留，链接器按符号表取用。
log=$(mktemp "${TMPDIR:-/tmp}/gpui-libtool.XXXXXX")
trap 'rm -f "$flags" "$log"' EXIT
if ! "$GPUI_IOS_LIBTOOL" -static -no_warning_for_no_symbols -o "$output.tmp" "$@" 2> "$log"; then
  cat "$log" >&2
  rm -f "$output.tmp"
  exit 1
fi
grep -v 'same member name' "$log" >&2 || true
mv -f "$output.tmp" "$output"

# 响应文件：保留 moon 给出的全部参数和顺序，只给含空白或引号的参数加双引号。
awk '{
  t = $0
  if (t ~ /[ \t"\047\\]/) { gsub(/\\/, "\\\\", t); gsub(/"/, "\\\"", t); t = "\"" t "\"" }
  print t
}' "$flags" > "$output.flags"
