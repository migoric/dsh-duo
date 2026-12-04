// 端到端验证：真实 wire 数据 → LiveBackend → UI 模型（会话/消息/轨迹/审批）。
// 编译：见 Scripts/test-e2e.sh。
import Foundation

@main
struct BackendE2E {
    static func main() async {
        let launch = "http://127.0.0.1:19765/?token=TESTTOKEN"
        let backend = LiveBackend()

        do {
            try await backend.connect(launchText: launch)
        } catch {
            print("FAIL connect: \(error.localizedDescription)")
            exit(1)
        }
        // 让 WS 帧（ready/waterfall/snapshot/chunk）落地
        try? await Task.sleep(nanoseconds: 800_000_000)

        check("会话列表", backend.sessions.count == 2, "count=\(backend.sessions.count)")
        check("会话标题", backend.sessions.first?.title == "整理 Q4 财报",
              "title=\(backend.sessions.first?.title ?? "?")")

        let texts = backend.messages.map(\.text).joined(separator: "|")
        check("用户消息映射", texts.contains("你好"), "messages=\(texts)")
        check("助手消息映射", texts.contains("收到"), "messages=\(texts)")
        check("流式片段映射", texts.contains("流式片段"), "messages=\(texts)")

        check("审批映射", backend.approvals.count == 1,
              "approvals=\(backend.approvals.map(\.action).joined(separator: ","))")
        check("审批风险", backend.approvals.first?.risk == .medium,
              "risk=\(backend.approvals.first?.risk.rawValue ?? "?")")

        check("轨迹映射", backend.traces.contains { $0.title == "write_file" },
              "traces=\(backend.traces.map(\.title).joined(separator: ","))")

        // 审批回答
        if let approval = backend.approvals.first {
            do {
                try await backend.resolveApproval(id: approval.id, approve: true)
                check("审批回答", backend.approvals.isEmpty, "remaining=\(backend.approvals.count)")
            } catch {
                print("FAIL resolveApproval: \(error.localizedDescription)")
            }
        }

        backend.disconnect()
        print("DONE")
        exit(0)
    }

    static func check(_ name: String, _ cond: Bool, _ detail: String = "") {
        print(cond ? "PASS \(name) \(detail)" : "FAIL \(name) \(detail)")
    }
}
