#!/bin/sh
# 由 android.sh 和 ohos.sh 载入。只在副本中生成平台常量，保留应用自己的依赖版本。
(
  mkdir -p "$work/ws/gpui"
  # 先写标记再复制框架，编辑器的语言服务在工作区里运行 moon 时也能得到正确的平台。
  echo "$mobile_target" > "$work/ws/gpui/.mobile-target"
  rsync -a --delete --exclude='/.git' --exclude='/cli' --exclude='/dist' --exclude='_build/' --exclude='target/' \
    --exclude='.mooncakes/' --exclude='/internal/host/target.mbt' --exclude='/.mobile-target' "$root/" "$work/ws/gpui/"
  # Mooncakes 解压后脚本可能没有可执行位，只修改工作区内的副本。
  export MOON_CC=mobile-moon-cc.sh MOON_AR="$bin/llvm-ar"
  chmod +x "$work/ws/gpui/scripts/$MOON_CC"
  export GPUI_MOBILE_BUILD="$work/build-$version"
  cd "$work/ws"
  if [ "$app" = "$root" ]; then
    rm -f moon.work
    cd gpui
    target=$package
    artifact=$package
  else
    [ "$(readlink app || true)" = "$app" ] || ln -sfn "$app" app
    printf 'members = ["app", "gpui"]\n' > moon.work
    module=$(sed -n 's/^name *= *"\([^"]*\)".*/\1/p' "$app/moon.mod" | head -1)
    target=app/$package
    artifact=$module/$package
  fi
  PATH="$work/ws/gpui/scripts:$PATH" moon build --release --target native --target-dir "$GPUI_MOBILE_BUILD" "$target"
  # .exe 是 Moon 对可执行包的命名，链接器在这里产出的是 ELF 共享库。
  exe=$GPUI_MOBILE_BUILD/native/release/build/$artifact/$name.exe
  mkdir -p "$(dirname "$lib")"
  "$bin/llvm-strip" --strip-unneeded -o "$lib" "$exe"
  echo "已生成 $lib"
)
