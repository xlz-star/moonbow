#!/bin/sh
# 在 iOS 模拟器上检查软键盘收起后画布和 insets 回到原样，铺满屏幕和不铺满各跑一遍。
# 用 SIMULATOR_UDID 选模拟器，默认是正在运行的那台。有一项不对时退出码不为 0。
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd -P)
device=${SIMULATOR_UDID:-booted}
bundle=dev.moonbow.ios-keyboard-check
log=$(mktemp "${TMPDIR:-/tmp}/moonbow-keyboard.XXXXXX")
trap 'rm -f "$log"; xcrun simctl uninstall "$device" "$bundle" 2>/dev/null || true' EXIT
"$root/scripts/ios.sh" simulator tools/ios_keyboard_check
xcrun simctl install "$device" "$root/_build/ios/iphonesimulator/ios_keyboard_check.app"
status=0
for edge in 0 1; do
  if [ "$edge" = 1 ]; then echo "== 画布铺满屏幕"; else echo "== 画布在键盘上方"; fi
  SIMCTL_CHILD_KEYBOARD_CHECK_EDGE=$edge SIMCTL_CHILD_NSUnbufferedIO=YES \
    xcrun simctl launch --terminate-running-process --console-pty "$device" "$bundle" > "$log" 2>&1 &
  pid=$!
  waited=0
  until grep -q 'KEYBOARD CHECK' "$log" || [ "$waited" -ge 40 ]; do
    sleep 1
    waited=$((waited + 1))
  done
  xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
  wait "$pid" || true
  grep '通过\|失败\|KEYBOARD CHECK' "$log" || cat "$log"
  grep -q 'KEYBOARD CHECK OK' "$log" || status=1
done
exit "$status"
