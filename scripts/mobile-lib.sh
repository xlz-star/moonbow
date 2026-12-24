#!/bin/sh
# 由 android.sh 和 ohos.sh 载入。只在副本中生成平台常量，保留应用自己的依赖版本。
(
  mkdir -p "$work/ws/gpui"
  # 先写标记再复制框架，编辑器的语言服务在工作区里运行 moon 时也能得到正确的平台。
  echo "$mobile_target" > "$work/ws/gpui/.mobile-target"
  rsync -a --delete --exclude='/.git' --exclude='/cli' --exclude='/dist' --exclude='/templates' --exclude='_build/' --exclude='target/' \
    --exclude='.mooncakes/' --exclude='/host/target.mbt' --exclude='/.mobile-target' "$root/" "$work/ws/gpui/"
  # Mooncakes 解压后脚本可能没有可执行位，只修改工作区内的副本。
  export MOON_CC=mobile-moon-cc.sh MOON_AR="$bin/llvm-ar"
  chmod +x "$work/ws/gpui/scripts/$MOON_CC"
  export GPUI_MOBILE_BUILD="$work/build-$version"
  MOONBOW_PLUGIN_STATIC_LIBS=$(node "$root/scripts/lib/plugins.cjs" static "$MOONBOW_PLUGINS" "$abi" "$GPUI_MOBILE_BUILD")
  export MOONBOW_PLUGIN_STATIC_LIBS
  cd "$work/ws"
  if [ "$app" = "$root" ]; then
    rm -f moon.work
    cd gpui
    target=$package
    artifact=$package
  else
    [ "$(readlink app || true)" = "$app" ] || ln -sfn "$app" app
    # 应用工作区里的其他本地模块（本地开发的插件等）一起加进来，见 scripts/lib/plugins.sh。
    printf 'members = ["app", "gpui"%s]\n' "${MOONBOW_PLUGIN_MEMBERS:+, $MOONBOW_PLUGIN_MEMBERS}" > moon.work
    module=$(sed -n 's/^name *= *"\([^"]*\)".*/\1/p' "$app/moon.mod" | head -1)
    target=app/$package
    artifact=$module/$package
  fi
  # mb 传入构建模式；单独运行脚本时按 release 编译。profile 和 release 一样优化编译，
  # 区别只在 appinfo 里的模式。
  case "${MOONBOW_BUILD_MODE:-release}" in
    debug) profile=debug ;;
    profile|release) profile=release ;;
    *) echo "错误：MOONBOW_BUILD_MODE 只能是 debug、profile 或 release" >&2; exit 1 ;;
  esac
  # .exe 是 Moon 对可执行包的命名，链接器在这里产出的是 ELF 共享库。
  exe=$GPUI_MOBILE_BUILD/native/$profile/build/$artifact/$name.exe
  if [ -n "${MOONBOW_CODE_SIZE_DIRECTORY:-}" ]; then
    # 链接时才写得出 map：删掉上次的产物，让 moon 重新链接。
    export MOONBOW_LINK_MAP="$MOONBOW_CODE_SIZE_DIRECTORY/$abi.map"
    rm -f "$exe"
  fi
  PATH="$work/ws/gpui/scripts:$PATH" moon build "--$profile" --target native --target-dir "$GPUI_MOBILE_BUILD" "$target"
  mkdir -p "$(dirname "$lib")"
  "$bin/llvm-strip" --strip-unneeded -o "$lib" "$exe"
  echo "已生成 $lib"
)
