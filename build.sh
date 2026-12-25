#!/bin/bash
# 构建 UsageBar.app（状态栏用量小工具）
# 用法：./build.sh            编译 + 打包 + ad-hoc 签名 → ~/Applications/UsageBar.app
#       ./build.sh run        构建后立即启动
#       ./build.sh dump       只编译，跑一次 --dump（示例数据，终端看结果）
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAME="UsageBar"
APP="${APP_DEST:-$HOME/Applications}/$NAME.app"
TARGET="${TARGET:-arm64-apple-macos13.0}"
BUILD="$DIR/build"

mkdir -p "$BUILD"

echo "▶ 编译源码…"
# shellcheck disable=SC2086
swiftc -O -swift-version 5 -target "$TARGET" -framework Cocoa -framework Security \
      -o "$BUILD/$NAME" "$DIR"/Sources/*.swift
echo "   最低系统版本: ${TARGET}"

if [ "${1:-}" = "dump" ]; then
  echo "▶ dump（示例数据）…"
  "$BUILD/$NAME" --dump --mock
  exit 0
fi

echo "▶ 组装 .app 包…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$NAME" "$APP/Contents/MacOS/"
cp "$DIR/Info.plist" "$APP/Contents/"

echo "▶ ad-hoc 签名…"
codesign --force --deep -s - "$APP" 2>/dev/null || echo "  (签名跳过)"

echo "✅ 构建完成：$APP"
du -sh "$APP" | awk '{print "   体积: "$1}'

if [ "${1:-}" = "run" ]; then
  echo "▶ 启动…"
  open "$APP"
  sleep 2
  pgrep -f "$NAME.app/Contents/MacOS/$NAME" >/dev/null \
    && echo "✅ 已运行（状态栏应出现仪表图标 + 百分比）" \
    || echo "⚠️ 未检测到进程"
fi
