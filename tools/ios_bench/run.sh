#!/bin/sh
# 用和应用相同的 Swift 宿主、静态库和 Release 编译选项测量。
set -eu
here=$(cd "$(dirname "$0")" && pwd -P)
device=${SIMULATOR_UDID:-booted}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/gpui-bench.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
bundle=dev.moonbow.bench.$$
GPUI_IOS_TEMPLATE="$here" "$here/../../scripts/create-ios.sh" "$tmp/bench" --bundle-id "$bundle"
cp "$here/../mobile_bench/shared.mbt.in" "$tmp/bench/main/shared.mbt"
cp "$here/../mobile_bench/todo.mbt.in" "$tmp/bench/main/todo.mbt"
xcodebuild -quiet -project "$tmp/bench/ios/Runner.xcodeproj" -scheme Runner \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$tmp/DerivedData" build
xcrun simctl install "$device" "$tmp/DerivedData/Build/Products/Release-iphonesimulator/Runner.app"
trap 'xcrun simctl uninstall "$device" "$bundle"; rm -rf "$tmp"' EXIT
SIMCTL_CHILD_NSUnbufferedIO=YES xcrun simctl launch --console-pty "$device" "$bundle" > "$tmp/results" || {
  cat "$tmp/results"
  exit 1
}
cat "$tmp/results"
grep -q '^GPUI BENCH OK' "$tmp/results"
