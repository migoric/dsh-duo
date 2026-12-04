#!/usr/bin/env bash
# 验证：纯 Swift 通道层能真实注册并响应调用，不依赖 Flutter。
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/main.swift" <<'SWIFT'
import Foundation

final class Holder: NSObject {}

let registry = DshChannelRegistry.shared
let holder = Holder()
registry.registerMethod("dsh/test", handler: holder) { call, reply in
    reply("pong:\(call.arguments as? String ?? "none")")
}
print("PASS: registered channels =", registry.registeredChannels)

let sem = DispatchSemaphore(value: 0)
var got: Any?
registry.invoke("dsh/test", method: "ping", arguments: "hello") { got = $0; sem.signal() }
_ = sem.wait(timeout: .now() + 2)
guard let text = got as? String, text == "pong:hello" else {
    print("FAIL: got \(String(describing: got))")
    exit(1)
}
print("PASS: channel round-trip")
print("PASS: Flutter-free channel layer works")
SWIFT

SOURCES="Sources/DshDuoNative/FlutterCompat.swift"
swiftc -swift-version 5 "$TMP/main.swift" $SOURCES -o "$TMP/channels" 2>&1 | head -20
"$TMP/channels"
