import Foundation

// MARK: - 真实后端
//
// 用 DshConnection 直接说 dsh web 的 wire 协议，把 session/list、session/follow、
// $events 映射到 UI 模型。零 Flutter 依赖——聊天、会话、审批、轨迹全部是真实数据。
// 本机引擎（NodeMobile）另见 engine 说明：协议与通道均为纯 Swift，只差二进制产物 embed，见 docs/ROADMAP.md。

@MainActor
final class LiveBackend: DshBackend, ObservableObject {
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var traces: [TraceEvent] = []
    @Published private(set) var approvals: [ApprovalRequest] = []
    @Published private(set) var engineStatus = EngineStatus(phase: .notInstalled)

    /// 连接层单独暴露给设置 UI
    let connection = DshConnection()

    private var currentSessionId = ""
    private var followSid = ""
    private var lastSeq = -1
    private var pendingApprovals: [String: String] = [:] // eventId → displayReason
    private var streamRevision = 0
    private var seenMessageIds = Set<String>()

    init() {
        connection.onHostFrame = { [weak self] type, frame in
            Task { @MainActor in self?.handleHostFrame(type: type, frame: frame) }
        }
    }

    // MARK: 连接

    func connect(launchText: String) async throws {
        try await connection.connect(launchText: launchText)
        engineStatus = EngineStatus(phase: .running, baseUrl: connection.statusText)
        try await refreshSessions()
        if let first = sessions.first(where: { !$0.title.isEmpty }) ?? sessions.first {
            try await selectSession(id: first.id)
        }
    }

    func disconnect() {
        connection.disconnect()
        followSid = ""
        engineStatus.phase = .exited
    }

    // MARK: DshBackend

    func startEngine() async throws {
        // 本机引擎需要 NodeMobile 运行时；远程模式下这里只做连接检查。
        if connection.state == .connected { return }
        throw DshError.notConnected
    }

    func stopEngine() async throws { disconnect() }

    func refreshSessions() async throws {
        guard let value = try await connection.call("session/list", ["_request": [:]]),
              let list = DshWire.array(value) else { return }
        var result: [Session] = []
        for raw in list {
            guard let s = DshWire.map(raw) else { continue }
            let id = s["sessionId"] as? String ?? ""
            if id.isEmpty { continue }
            if (s["origin"] as? String) == "subagent" { continue }
            let projections = DshWire.map(s["projections"])
            let values = DshWire.map(projections?["values"])
            let title = values?["title"] as? String ?? (s["blank"] as? Bool == true ? "新会话" : String(id.prefix(8)))
            let preview = extractPreview(values: values)
            result.append(Session(
                id: id, title: title,
                updatedAt: DshWire.ms(s, "updatedAt") ?? Date(),
                preview: preview, isActive: id == currentSessionId
            ))
        }
        sessions = result.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func extractPreview(values: [String: Any]?) -> String {
        guard let values else { return "" }
        if let todo = values["todos"] as? [[String: Any]], let last = todo.last,
           let text = last["text"] as? String { return text }
        if let preset = values["agentPreset"] as? String { return "Agent: \(preset)" }
        return ""
    }

    func selectSession(id: String) async throws {
        guard sessions.contains(where: { $0.id == id }) else { return }
        currentSessionId = id
        for i in sessions.indices { sessions[i].isActive = (sessions[i].id == id) }
        messages = []
        traces = []
        seenMessageIds.removeAll()
        lastSeq = -1
        streamRevision = 0

        if !followSid.isEmpty { connection.cancelStream(followSid) }
        let address: [String: Any] = ["kind": "session", "sessionId": id]
        followSid = connection.openStream(
            "session/follow",
            ["request": ["address": address, "assistantStream": true]],
            onItem: { [weak self] item in
                Task { @MainActor in self?.handleFollowItem(item) }
            }
        )
    }

    func send(_ text: String) async throws {
        guard !currentSessionId.isEmpty else { throw DshError.notConnected }
        let requestId = DshWire.uuid()
        _ = try await connection.call("session/prompt", [
            "request": [
                "requestId": requestId,
                "sessionId": currentSessionId,
                "mode": "queue",
                "content": [["type": "text", "text": text]],
            ],
        ])
        // 乐观插入用户消息，follow 流回来时会按 id 去重
        let msg = ChatMessage(id: "local-\(requestId)", role: .user, text: text, createdAt: Date())
        if !messages.contains(where: { $0.id == msg.id }) { messages.append(msg) }
        traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolCall,
                                  title: "发送消息", detail: String(text.prefix(50)),
                                  at: Date(), isMilestone: true))
    }

    func stopGeneration() async throws {
        guard !currentSessionId.isEmpty else { return }
        _ = try? await connection.call("session/cancel", ["request": ["sessionId": currentSessionId]])
        if let idx = messages.firstIndex(where: { $0.isStreaming }) {
            messages[idx].isStreaming = false
            messages[idx].text += "\n[已停止]"
        }
    }

    func resolveApproval(id: String, approve: Bool) async throws {
        // id == eventId；通过 $events/result 回答，outcome.allowOnce / rejected
        _ = try await connection.call("$events/result", [
            "clientId": connection.clientId,
            "eventId": id,
            "outcome": approve
                ? ["kind": "result", "value": ["decision": "allowed-once"]]
                : ["kind": "result", "value": ["decision": "rejected"]],
        ])
        approvals.removeAll { $0.id == id }
        traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolResult,
                                  title: approve ? "审批通过" : "审批拒绝",
                                  detail: pendingApprovals[id] ?? id, at: Date(), isMilestone: true))
        pendingApprovals.removeValue(forKey: id)
    }

    func createSession() async throws {
        guard let value = try await connection.call("session/create", ["request": [:]]),
              let id = DshWire.string(value, "sessionId"), !id.isEmpty else { return }
        try await refreshSessions()
        try await selectSession(id: id)
    }

    // MARK: - follow 帧映射

    private func handleFollowItem(_ item: Any?) {
        guard let frame = DshWire.map(item) else { return }
        let type = frame["type"] as? String ?? ""
        switch type {
        case "snapshot":
            // 首帧：header + cursor + records[] + assistantStream
            lastSeq = DshWire.int(frame, "cursor") ?? -1
            let records = DshWire.array(frame["records"]) ?? []
            for r in records {
                if let ev = DshWire.map(DshWire.map(r)?["event"]) { applySessionEvent(ev) }
            }
            if let stream = DshWire.map(frame["assistantStream"]),
               let active = DshWire.map(stream["activeAttempt"]) {
                applyActiveAttempt(active)
            }
        case "event":
            let seq = DshWire.int(frame, "seq") ?? -1
            if seq > lastSeq {
                lastSeq = seq
                applySessionEvent(frame)
            }
        case "chunk", "delta":
            applyStreamChunk(frame)
        default:
            break
        }
    }

    private func applySessionEvent(_ ev: [String: Any]) {
        let type = ev["type"] as? String ?? ""
        let time = DshWire.ms(ev, "time") ?? Date()
        let data = DshWire.map(ev["data"]) ?? [:]
        switch type {
        case "user/message":
            let text = DshWire.messageText(data)
            appendMessage(id: DshWire.string(data, "id") ?? DshWire.uuid(), role: .user, text: text, at: time)
        case "assistant/message":
            let message = DshWire.map(data["message"]) ?? data
            let text = DshWire.messageText(message)
            appendMessage(id: DshWire.string(message, "id") ?? DshWire.uuid(), role: .assistant, text: text, at: time)
        case "tool/call":
            let name = DshWire.string(data, "name") ?? "tool"
            let args = DshWire.string(data, "arguments") ?? ""
            traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolCall, title: name,
                                      detail: String(args.prefix(160)), at: time, isMilestone: true))
        case "tool/result":
            traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolResult,
                                      title: DshWire.string(data, "name") ?? "工具结果",
                                      detail: String(DshWire.messageText(data["message"]).prefix(160)),
                                      at: time))
        case "turn/start":
            traces.append(TraceEvent(id: DshWire.uuid(), kind: .thought, title: "回合开始",
                                      detail: "turn \(DshWire.int(data, "turn") ?? 0)", at: time, isMilestone: true))
        case "turn/end":
            let reason = DshWire.map(data["reason"])
            traces.append(TraceEvent(id: DshWire.uuid(), kind: .thought, title: "回合结束",
                                      detail: reason?["kind"] as? String ?? "", at: time, isMilestone: true))
        case "approval/decided":
            let outcome = DshWire.map(data["outcome"])
            traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolResult, title: "审批结果",
                                      detail: outcome?["kind"] as? String ?? "", at: time))
        default:
            break
        }
    }

    private func applyActiveAttempt(_ active: [String: Any]) {
        let chunks = DshWire.array(active["stream"]) ?? []
        var text = ""
        for c in chunks {
            if let cm = DshWire.map(c), let t = cm["text"] as? String { text += t }
        }
        guard !text.isEmpty else { return }
        appendMessage(id: "attempt-\(DshWire.string(active, "attemptId") ?? DshWire.uuid())",
                      role: .assistant, text: text, at: Date(), streaming: true)
    }

    private func applyStreamChunk(_ frame: [String: Any]) {
        streamRevision += 1
        let text = frame["text"] as? String ?? ""
        let attemptId = DshWire.string(frame, "attemptId") ?? "current"
        let id = "attempt-\(attemptId)"
        if let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].text += text
            messages[idx].isStreaming = true
        } else {
            appendMessage(id: id, role: .assistant, text: text, at: Date(), streaming: true)
        }
        let isLast = DshWire.bool(frame, "last") || DshWire.bool(frame, "done")
        if isLast, let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].isStreaming = false
        }
    }

    private func appendMessage(id: String, role: MessageRole, text: String, at: Date, streaming: Bool = false) {
        if seenMessageIds.contains(id) { return }
        seenMessageIds.insert(id)
        messages.append(ChatMessage(id: id, role: role, text: text, createdAt: at, isStreaming: streaming))
        trimMessages()
    }

    private func trimMessages() {
        if messages.count > 500 { messages.removeFirst(messages.count - 500) }
        if traces.count > 300 { traces.removeFirst(traces.count - 300) }
    }

    // MARK: - $events 映射

    private func handleHostFrame(type: String, frame: [String: Any]) {
        switch type {
        case "ready":
            break
        case "emit":
            let event = DshWire.string(frame, "event") ?? ""
            let args = DshWire.array(frame["args"]) ?? []
            if event == "api-session/added", !args.isEmpty {
                Task { try? await refreshSessions() }
            } else if event == "api-session/removed", let id = args.first as? String {
                sessions.removeAll { $0.id == id }
            } else if event == "api-session/activity", let id = args.first as? String {
                if let idx = sessions.firstIndex(where: { $0.id == id }) {
                    // 更新时间用于排序，不重建列表避免闪动
                    sessions[idx].updatedAt = Date()
                }
            }
        case "waterfall":
            let event = DshWire.string(frame, "event") ?? ""
            if event == "approval/request" {
                let eventId = DshWire.string(frame, "eventId") ?? DshWire.uuid()
                let request = DshWire.map(frame["request"]) ?? [:]
                let toolName = DshWire.string(request, "toolName") ?? "tool"
                let reason = DshWire.string(request, "reason") ?? ""
                let display = DshWire.map(request["displayReason"])
                let zh = display?["zh"] as? String ?? display?["en"] as? String ?? reason
                pendingApprovals[eventId] = zh
                let target = [
                    DshWire.string(request, "path"),
                    DshWire.string(request, "command"),
                    DshWire.string(request, "url"),
                ].compactMap { $0 }.first ?? toolName
                let risk = riskOf(toolName: toolName)
                if !approvals.contains(where: { $0.id == eventId }) {
                    approvals.append(ApprovalRequest(
                        id: eventId, action: toolName, target: target,
                        risk: risk, createdAt: Date()
                    ))
                    traces.append(TraceEvent(id: DshWire.uuid(), kind: .toolCall,
                                              title: "等待审批 · \(toolName)", detail: zh,
                                              at: Date(), isMilestone: true))
                }
            }
        case "cancel":
            let eventId = DshWire.string(frame, "eventId") ?? ""
            approvals.removeAll { $0.id == eventId }
            pendingApprovals.removeValue(forKey: eventId)
        default:
            break
        }
    }

    private func riskOf(toolName: String) -> ApprovalRisk {
        let n = toolName.lowercased()
        if n.contains("write") || n.contains("edit") || n.contains("apply") { return .medium }
        if n.contains("shell") || n.contains("exec") || n.contains("bash") || n.contains("pay") { return .high }
        return .low
    }
}
