#!/usr/bin/env bash
# 端到端验证新模块（伙伴/论坛/酒馆/原生能力）的模型映射。
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "==> 编译新模块模型 + E2E harness"
swiftc -O \
  -parse-as-library \
  Sources/DshDuoBridge/DshRestResponse.swift \
  Sources/DshDuoBridge/DshProtocol.swift \
  Sources/DshDuoBridge/CompanionBackend.swift \
  Sources/DshDuoBridge/ForumBackend.swift \
  Sources/DshDuoBridge/TavernBackend.swift \
  Tests/features_e2e.swift \
  -o "$TMP/features" 2>"$TMP/compile.err" || { cat "$TMP/compile.err"; exit 1; }

echo "==> 运行新模块端到端验证"
"$TMP/features"
