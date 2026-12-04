import Foundation

// MARK: - 会话与消息

struct Session: Identifiable, Equatable {
    let id: String
    var title: String
    var updatedAt: Date
    var preview: String
    var isActive: Bool
}

enum MessageRole: String, Codable {
    case user
    case assistant
    case tool
    case system
}

struct ChatMessage: Identifiable, Equatable {
    let id: String
    let role: MessageRole
    var text: String
    var createdAt: Date
    var isStreaming: Bool = false
}

// MARK: - 引擎轨迹

enum TraceKind: String, Codable {
    case thought
    case toolCall
    case toolResult
    case fileRead
    case remote
}

struct TraceEvent: Identifiable, Equatable {
    let id: String
    let kind: TraceKind
    let title: String
    let detail: String
    let at: Date
    /// 关键节点：铰链折得深时只显示这些
    var isMilestone: Bool = false
}

// MARK: - 审批

enum ApprovalRisk: String, Codable {
    case low
    case medium
    case high
}

struct ApprovalRequest: Identifiable, Equatable {
    let id: String
    let action: String
    let target: String
    let risk: ApprovalRisk
    let createdAt: Date
    /// 密码/敏感字段已被 SafetyGate 替换为 ••••
    var redactedFields: [String] = []
}

// MARK: - 引擎状态（对齐 dsh-go 的 dsh/runtime getStatus）

enum EnginePhase: String, Codable {
    case notInstalled
    case installed
    case starting
    case running
    case stopping
    case exited
    case error
}

struct EngineStatus: Equatable {
    var phase: EnginePhase = .notInstalled
    var baseUrl: String?
    var errorMessage: String?
    var generation: Int = 0
}

// MARK: - 假数据（骨架阶段用，接入引擎后删除）

enum Fixtures {
    static let sessions: [Session] = [
        Session(id: "s1", title: "整理 Q4 财报", updatedAt: Date(), preview: "已读取 12 个文件，正在汇总…", isActive: true),
        Session(id: "s2", title: "修复登录态竞态", updatedAt: Date().addingTimeInterval(-3600), preview: "重连后创建了 seeded 副本", isActive: false),
        Session(id: "s3", title: "周末旅行规划", updatedAt: Date().addingTimeInterval(-86400), preview: "已保存 3 个候选方案", isActive: false),
    ]

    static let messages: [ChatMessage] = [
        ChatMessage(id: "m1", role: .user, text: "帮我把三种姿态下的审批流跑一遍，重点看半折时轨迹还能不能看清。", createdAt: Date().addingTimeInterval(-120)),
        ChatMessage(id: "m2", role: .assistant, text: "收到。我先读取会话上下文，然后在半折姿态下逐项验证审批卡与轨迹的布局。当前进度：已定位 ApprovalCard 与折痕的冲突。", createdAt: Date().addingTimeInterval(-100)),
        ChatMessage(id: "m3", role: .assistant, text: "正在检查 reservedRegions 的 division 区域…", createdAt: Date().addingTimeInterval(-10), isStreaming: true),
    ]

    static let traces: [TraceEvent] = [
        TraceEvent(id: "t1", kind: .thought, title: "分析任务", detail: "用户要求验证三姿态审批流", at: Date().addingTimeInterval(-118), isMilestone: true),
        TraceEvent(id: "t2", kind: .toolCall, title: "读取会话", detail: "dsh/session/list", at: Date().addingTimeInterval(-110), isMilestone: true),
        TraceEvent(id: "t3", kind: .fileRead, title: "读取布局契约", detail: "docs/DUO-DESIGN.md", at: Date().addingTimeInterval(-95)),
        TraceEvent(id: "t4", kind: .toolCall, title: "查询折痕区域", detail: "reservedRegions(kind: .division)", at: Date().addingTimeInterval(-80)),
        TraceEvent(id: "t5", kind: .toolResult, title: "折痕位置", detail: "纵向 40pt，居中 x=455.5", at: Date().addingTimeInterval(-78), isMilestone: true),
        TraceEvent(id: "t6", kind: .remote, title: "远程主机连接", detail: "Noise IK 通道已建立", at: Date().addingTimeInterval(-50), isMilestone: true),
        TraceEvent(id: "t7", kind: .toolCall, title: "验证审批卡避让", detail: "将卡片推离折痕右半区", at: Date().addingTimeInterval(-20)),
        TraceEvent(id: "t8", kind: .thought, title: "下一步", detail: "在真机半折姿态下确认点击热区", at: Date().addingTimeInterval(-8)),
    ]

    static let approvals: [ApprovalRequest] = [
        ApprovalRequest(id: "a1", action: "写入文件", target: "~/dsh-duo/docs/DUO-DESIGN.md", risk: .low, createdAt: Date().addingTimeInterval(-30)),
        ApprovalRequest(id: "a2", action: "发送 POST 请求", target: "https://api.example.com/transfer", risk: .high, createdAt: Date().addingTimeInterval(-12), redactedFields: ["Authorization"]),
    ]
}
