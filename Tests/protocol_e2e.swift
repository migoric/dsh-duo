// 端到端验证：用真实的 DshProtocol.swift / LiveBackend 逻辑说 dsh web 协议。
// 编译：见 Scripts/test-e2e.sh。需要 mock_dsh_server.py 先跑起来。
import Foundation

@main
struct E2E {
    static func main() async {
        let launch = "dsh web: http://127.0.0.1:19765/?token=TESTTOKEN"
        guard let parsed = DshWire.parseLaunchURL(launch) else {
            fail("parseLaunchURL")
            return
        }
        ok("parseLaunchURL", "\(parsed.base.absoluteString) token=\(parsed.token)")
        guard parsed.token == "TESTTOKEN" else { fail("token"); return }

        let conn = DshConnection()
        do {
            try await conn.connect(launchText: launch)
            ok("connect", "state=\(conn.state.rawValue) home=\(conn.hostHome)")
        } catch {
            fail("connect: \(error.localizedDescription)")
            return
        }

        // RPC: session/list
        do {
            let value = try await conn.call("session/list", ["_request": [:]])
            guard let list = value as? [[String: Any]], list.count == 2 else {
                fail("session/list count"); return
            }
            let title = ((list[0]["projections"] as? [String: Any])?["values"] as? [String: Any])?["title"] as? String
            ok("session/list", "count=\(list.count) first=\(title ?? "?")")
        } catch { fail("session/list: \(error.localizedDescription)") }

        // RPC: session/prompt
        do {
            _ = try await conn.call("session/prompt", ["request": ["requestId": "r1", "sessionId": "sess-aaa", "mode": "queue", "content": [["type": "text", "text": "hi"]]]])
            ok("session/prompt", "accepted")
        } catch { fail("session/prompt: \(error.localizedDescription)") }

        // 等 WebSocket 帧（ready + waterfall + snapshot + chunk）到达
        try? await Task.sleep(nanoseconds: 600_000_000)

        // 审批：$events/result
        do {
            _ = try await conn.call("$events/result", [
                "clientId": conn.clientId, "eventId": "evt-1",
                "outcome": ["kind": "result", "value": ["decision": "allowed-once"]],
            ])
            ok("approval $events/result", "clientId=\(conn.clientId)")
        } catch { fail("approval: \(error.localizedDescription)") }

        // messageText 提取
        let msg: [String: Any] = ["content": [["type": "text", "text": "你好"], ["type": "text", "text": "世界"]]]
        let text = DshWire.messageText(msg)
        guard text == "你好世界" else { fail("messageText=\(text)"); return }
        ok("messageText", text)

        conn.disconnect()
        print("DONE")
        exit(0)
    }

    static func ok(_ name: String, _ detail: String = "") {
        print("PASS \(name) \(detail)")
    }
    static func fail(_ msg: String) {
        print("FAIL \(msg)")
    }
}
