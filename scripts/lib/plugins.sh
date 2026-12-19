#!/bin/sh
# 由平台脚本载入，需要 $root（框架目录）和 $app（应用目录）。设计见 docs/plugins.md。
#
# plugins_prepare <平台> <入口包>：收集入口包用到的插件，导出
#   MOONBOW_PLUGINS         结果文件 _build/moonbow/plugins-<平台>.json
#   MOONBOW_PLUGIN_LDFLAGS  插件清单声明的系统库，由编译器包装在最终链接时追加
#   MOONBOW_PLUGIN_MEMBERS  应用工作区里的其他本地模块（moon.work 的 members 写法，逗号分隔），
#                           移动端在 _build 里另建工作区时一起加进去
# 上层脚本已经为同一平台收集过时直接沿用，一次构建只收集一次。
plugins_prepare() {
  case "${MOONBOW_PLUGINS:-}" in
    */plugins-"$1".json) if [ -f "$MOONBOW_PLUGINS" ]; then return 0; fi ;;
  esac
  MOONBOW_PLUGINS=$(MOONBOW_ROOT=$root node "$root/scripts/lib/plugins.cjs" prepare "$1" "$2" "$app") || exit 1
  MOONBOW_PLUGIN_LDFLAGS=$(node "$root/scripts/lib/plugins.cjs" ldflags "$MOONBOW_PLUGINS")
  MOONBOW_PLUGIN_MEMBERS=$(node "$root/scripts/lib/plugins.cjs" members "$MOONBOW_PLUGINS")
  if [ "$1" = ohos ]; then
    MOONBOW_PLUGIN_HMS=$(node "$root/scripts/lib/plugins.cjs" hms "$MOONBOW_PLUGINS")
    export MOONBOW_PLUGIN_HMS
  fi
  export MOONBOW_PLUGINS MOONBOW_PLUGIN_LDFLAGS MOONBOW_PLUGIN_MEMBERS
}
