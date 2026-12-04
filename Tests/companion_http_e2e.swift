import Foundation

// 走真实 HTTP：连接 mock dsh web → CompanionBackend.refresh/sendEvent/memories。
// 验证 DshConnection.rest() 的 cookie、路径与 CompanionBackend 的端到端映射。

@main
struct CompanionHTTPE2E {
    static func main() async throws {
        var passed = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "PASS \(name)" : "FAIL \(name)")
            if ok { passed += 1 }
        }

        let conn = DshConnection()
        try await conn.connect(launchText: "http://127.0.0.1:19765/?token=TESTTOKEN")
        check("连接成功", conn.state == .connected)

        let backend = CompanionBackend(connection: conn)
        await backend.refresh()
        check("companion 支持检测", backend.supported)
        check("companion 快照 storeId", backend.snapshot?.storeId == "store-test")
        check("companion 快照 revision", backend.snapshot?.revision == 7)
        check("companion valence", backend.snapshot?.vitals.valence == 0.8)
        check("companion 记忆加载", backend.memories.count == 1 && backend.memories[0].text == "用户喜欢咖啡")

        await backend.sendEvent("snack")
        check("companion 互动后 revision 递增", backend.snapshot?.revision == 8)
        check("companion 互动反映到 activity", backend.snapshot?.vitals.activity == "snack")

        await backend.saveMemory(DshCompanionMemory(id: "m2", text: "新记忆", kind: "fact"))
        check("companion 保存记忆后 revision", backend.snapshot?.revision == 9)

        await backend.deleteMemory("m1")
        check("companion 删除记忆后 revision", backend.snapshot?.revision == 10)

        conn.disconnect()
        print("=== \(passed)/10 PASS ===")
        if passed != 10 { exit(1) }
    }
}
