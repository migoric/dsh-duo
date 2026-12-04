#!/bin/zsh
# dsh-duo 构建脚本（模拟器）。本机引擎产物就绪时会自动嵌入。
set -euo pipefail
cd "$(dirname "$0")/.."

echo "→ 生成 Xcode 工程"
python3 Scripts/gen-xcodeproj.py

echo "→ 编译 (iOS Simulator)"
xcodebuild -project dsh-duo.xcodeproj -scheme dsh-duo \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build > /tmp/dsh-duo-build.log 2>&1 || {
  tail -80 /tmp/dsh-duo-build.log
  exit 1
}
grep -E 'error:|warning:|BUILD' /tmp/dsh-duo-build.log | tail -40 || true

APP=.build/Build/Products/Debug-iphonesimulator/dsh-duo.app
echo "→ 校验引擎嵌入"
Scripts/verify-engine.sh "$APP" || echo "note: 当前为远程模式构建（引擎产物未就绪）"
echo "→ 完成。产物：$APP"
