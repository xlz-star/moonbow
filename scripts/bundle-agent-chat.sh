#!/bin/sh
# 把 examples/agent_chat 打包成 macOS 应用 dist/Agent Chat.app：release 构建，
# 写 Info.plist，ad-hoc 签名。从访达打开时程序自己从登录 shell 取 PATH，能找到
# 装在 ~/.bun/bin、Homebrew 里的 agent。
#
# 用法：scripts/bundle-agent-chat.sh
set -eu
cd "$(dirname "$0")/.."

moon build --target native --release examples/agent_chat
exe=$(find _build/native/release/build -name agent_chat.exe -not -path '*.dSYM*' | head -n 1)
if [ -z "$exe" ]; then
  echo "没找到 agent_chat.exe" >&2
  exit 1
fi

version=$(sed -n 's/^version = "\(.*\)"$/\1/p' moon.mod)
app="dist/Agent Chat.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# 只精简应用副本，保留构建目录里的调试符号。
strip -o "$app/Contents/MacOS/agent_chat" "$exe"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>dev.moonbow.agent-chat</string>
  <key>CFBundleName</key>
  <string>Agent Chat</string>
  <key>CFBundleDisplayName</key>
  <string>Agent Chat</string>
  <key>CFBundleExecutable</key>
  <string>agent_chat</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${version}</string>
  <key>CFBundleVersion</key>
  <string>${version}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

codesign --force --sign - "$app"
echo "已生成 $app"
