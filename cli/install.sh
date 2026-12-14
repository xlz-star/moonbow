#!/bin/sh
# 从当前仓库安装原生命令。不要抢占用户已有的 mb。
set -eu
cd "$(dirname "$0")"
bin=${MOON_HOME:-$HOME/.moon}/bin
moon install ./cmd/moonbow --bin "$bin"
if command -v mb >/dev/null 2>&1 || [ -e "$bin/mb" ] || [ -L "$bin/mb" ]; then
  echo '检测到已有 mb，保留原命令。请使用 moonbow。'
else
  moon install ./cmd/mb --bin "$bin"
fi
