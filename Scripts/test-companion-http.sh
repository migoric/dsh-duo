#!/usr/bin/env bash
# 真实 HTTP 验证 companion 后端：启动 mock server，连上去跑 refresh/sendEvent/memories。
set -e
cd "$(dirname "$0")/.."
PYTHON=${PYTHON:-python3}
TMP=$(mktemp -d)
cleanup() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

"$PYTHON" Scripts/mock_dsh_server.py >"$TMP/server.log" 2>&1 &
SERVER_PID=$!
sleep 1

swiftc -O -parse-as-library \
  Sources/DshDuoBridge/DshRestResponse.swift \
  Sources/DshDuoBridge/DshProtocol.swift \
  Sources/DshDuoBridge/CompanionBackend.swift \
  Tests/companion_http_e2e.swift \
  -o "$TMP/e2e" 2>"$TMP/compile.err" || { cat "$TMP/compile.err"; exit 1; }

"$TMP/e2e"
