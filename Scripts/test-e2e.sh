#!/usr/bin/env bash
# 端到端验证 dsh-duo 协议层。启动 mock server，编译真实 Swift 协议代码并跑一遍。
set -e
cd "$(dirname "$0")/.."

PYTHON=${PYTHON:-python3}
TMP=$(mktemp -d)
PORT=19765

cleanup() {
  if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

echo "==> 启动 mock dsh web (127.0.0.1:$PORT)"
"$PYTHON" Scripts/mock_dsh_server.py >"$TMP/server.log" 2>&1 &
SERVER_PID=$!
sleep 1
cat "$TMP/server.log"

echo "==> 编译协议层 + E2E harness"
swiftc -O \
  -parse-as-library \
  Sources/DshDuoBridge/DshProtocol.swift \
  Sources/DshDuoBridge/DshRestResponse.swift \
  Tests/protocol_e2e.swift \
  -o "$TMP/e2e"

echo "==> 运行协议层端到端验证"
"$TMP/e2e"

echo "==> 编译完整后端 + E2E harness"
swiftc -O \
  -parse-as-library \
  Sources/DshDuoCore/Models.swift \
  Sources/DshDuoBridge/Bridge.swift \
  Sources/DshDuoBridge/DshProtocol.swift \
  Sources/DshDuoBridge/DshRestResponse.swift \
  Sources/DshDuoBridge/LiveBackend.swift \
  Tests/backend_e2e.swift \
  -o "$TMP/backend"

echo "==> 运行真实数据后端端到端验证"
"$TMP/backend"
