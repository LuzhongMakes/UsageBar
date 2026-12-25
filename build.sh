#!/bin/bash
# 构建 UsageBar.app（状态栏用量小工具）
# 用法：./build.sh                      按当前机器架构编译 + 打包 + ad-hoc 签名
#       ARCH=x86_64 ./build.sh          编译 Intel 版本
#       ARCH=arm64 ./build.sh           编译 Apple Silicon 版本
#       ARCH=universal ./build.sh       编译同时支持两种架构的通用版本
#       ./build.sh run                  构建后立即启动
#       ./build.sh dump                 只编译，跑一次 --dump（示例数据，终端看结果）
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAME="UsageBar"
APP="${APP_DEST:-$HOME/Applications}/$NAME.app"
MIN_MACOS="${MIN_MACOS:-13.0}"
ARCH="${ARCH:-$(uname -m)}"
BUILD="$DIR/build"

case "$ARCH" in
  arm64|x86_64|universal) ;;
  *)
    echo "不支持的架构: $ARCH（可选 arm64 / x86_64 / universal）" >&2
    exit 1
    ;;
esac

mkdir -p "$BUILD"

compile_arch() {
  local arch="$1"
  local output="$2"

  echo "▶ 编译 ${arch}…"
  swiftc -O -swift-version 5 \
        -target "${arch}-apple-macos${MIN_MACOS}" \
        -framework Cocoa -framework Security \
        -o "$output" "$DIR"/Sources/*.swift
}

if [ "$ARCH" = "universal" ]; then
  mkdir -p "$BUILD/arch"
  compile_arch arm64 "$BUILD/arch/$NAME-arm64"
  compile_arch x86_64 "$BUILD/arch/$NAME-x86_64"
  echo "▶ 合并通用二进制…"
  lipo -create \
       "$BUILD/arch/$NAME-arm64" \
       "$BUILD/arch/$NAME-x86_64" \
       -output "$BUILD/$NAME"
else
  compile_arch "$ARCH" "$BUILD/$NAME"
fi

echo "   架构: ${ARCH}"
echo "   最低系统版本: macOS ${MIN_MACOS}"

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
lipo -archs "$APP/Contents/MacOS/$NAME" | awk '{print "   二进制架构: "$0}'

if [ "${1:-}" = "run" ]; then
  echo "▶ 启动…"
  open "$APP"
  sleep 2
  pgrep -f "$NAME.app/Contents/MacOS/$NAME" >/dev/null \
    && echo "✅ 已运行（状态栏应出现仪表图标 + 百分比）" \
    || echo "⚠️ 未检测到进程"
fi
