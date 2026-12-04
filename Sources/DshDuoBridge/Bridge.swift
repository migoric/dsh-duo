import Foundation

/// SwiftUI 与后端（阶段 1：假数据；阶段 2：headless Flutter engine；阶段 3：Swift 原生层）之间的唯一契约。
///
/// 设计原则：UI 永远不知道后端是 Dart 还是 Swift。这样阶段 2→3 的迁移不改一行 UI 代码。
/// 每个方法都对应 dsh-go 已注册的 dsh/* channel 中的一个调用，命名保持一一对应，
/// 未来生成 MethodChannel 适配层时可以机械映射。
@MainActor
protocol DshBackend: AnyObject {
    var sessions: [Session] { get }
    var messages: [ChatMessage] { get }
    var traces: [TraceEvent] { get }
    var approvals: [ApprovalRequest] { get }
    var engineStatus: EngineStatus { get }

    /// 对应 dsh/runtime → start
    func startEngine() async throws
    /// 对应 dsh/runtime → stop
    func stopEngine() async throws
    /// 发送消息并建立流式回复
    func send(_ text: String) async throws
    /// 停止当前流式回复
    func stopGeneration() async throws
    /// 审批确认：允许 / 拒绝
    func resolveApproval(id: String, approve: Bool) async throws
    /// 切换会话
    func selectSession(id: String) async throws
}

// MARK: - 阶段 1 实现：假数据后端

@MainActor
final class FixtureBackend: DshBackend, ObservableObject {
    @Published private(set) var sessions: [Session] = Fixtures.sessions
    @Published private(set) var messages: [ChatMessage] = Fixtures.messages
    @Published private(set) var traces: [TraceEvent] = Fixtures.traces
    @Published private(set) var approvals: [ApprovalRequest] = Fixtures.approvals
    @Published private(set) var engineStatus = EngineStatus(phase: .running, baseUrl: "http://127.0.0.1:19765")

    func startEngine() async throws {
        engineStatus.phase = .starting
        try await Task.sleep(nanoseconds: 400_000_000)
        engineStatus.phase = .running
    }

    func stopEngine() async throws {
        engineStatus.phase = .stopping
        try await Task.sleep(nanoseconds: 200_000_000)
        engineStatus.phase = .exited
    }

    func send(_ text: String) async throws {
        messages.append(ChatMessage(id: UUID().uuidString, role: .user, text: text, createdAt: Date()))
        let replyId = UUID().uuidString
        messages.append(ChatMessage(id: replyId, role: .assistant, text: "", createdAt: Date(), isStreaming: true))
        traces.append(TraceEvent(id: UUID().uuidString, kind: .toolCall, title: "处理消息", detail: String(text.prefix(40)), at: Date(), isMilestone: true))
        try await Task.sleep(nanoseconds: 600_000_000)
        if let idx = messages.firstIndex(where: { $0.id == replyId }) {
            messages[idx].text = "已收到「\(text)」。这是骨架阶段的假回复；接入引擎后这里会变成真实的流式响应。"
            messages[idx].isStreaming = false
        }
    }

    func stopGeneration() async throws {
        if let idx = messages.firstIndex(where: { $0.isStreaming }) {
            messages[idx].isStreaming = false
            messages[idx].text += "\n[已停止]"
        }
    }

    func resolveApproval(id: String, approve: Bool) async throws {
        guard let idx = approvals.firstIndex(where: { $0.id == id }) else { return }
        approvals.remove(at: idx)
        traces.append(TraceEvent(id: UUID().uuidString, kind: .toolResult,
                                 title: approve ? "审批通过" : "审批拒绝",
                                 detail: id, at: Date(), isMilestone: true))
    }

    func selectSession(id: String) async throws {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        for i in sessions.indices { sessions[i].isActive = (i == idx) }
    }
}
