import SwiftUI

// MARK: - 会话列表

struct SessionList: View {
    let sessions: [Session]
    let onSelect: (String) -> Void

    var body: some View {
        List(sessions) { session in
            Button {
                onSelect(session.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(session.title).font(.headline)
                        if session.isActive {
                            Spacer()
                            Circle().fill(.tint).frame(width: 6, height: 6)
                        }
                    }
                    Text(session.preview).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
    }
}

// MARK: - 对话

struct ConversationPane: View {
    let messages: [ChatMessage]
    let canSend: Bool
    let onSend: (String) -> Void
    let onStop: () -> Void

    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(messages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }

            HStack(spacing: 8) {
                TextField("给 dsh 发消息…", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                if messages.contains(where: \.isStreaming) {
                    Button("停止", action: onStop).buttonStyle(.bordered)
                }
                Button("发送", action: send).buttonStyle(.borderedProminent)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || !canSend)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        draft = ""
        onSend(text)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                Text(roleLabel).font(.caption2).foregroundStyle(.secondary)
                Text(message.text.isEmpty ? "…" : message.text)
                    .font(.body)
                    .textSelection(.enabled)
                if message.isStreaming {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(10)
            .background(message.role == .user ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if message.role != .user { Spacer(minLength: 40) }
        }
    }

    private var roleLabel: String {
        switch message.role {
        case .user: return "你"
        case .assistant: return "dsh"
        case .tool: return "工具"
        case .system: return "系统"
        }
    }
}

// MARK: - 轨迹

struct TracePane: View {
    let events: [TraceEvent]
    /// 0=全部节点，1=仅里程碑。由铰链角度驱动。
    var density: CGFloat = 0

    private var visible: [TraceEvent] {
        density > 0.55 ? events.filter(\.isMilestone) : events
    }

    var body: some View {
        List(visible) { event in
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon(for: event.kind))
                    .foregroundStyle(.tint)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.subheadline.weight(.medium))
                    Text(event.detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if event.isMilestone {
                    Circle().fill(.tint).frame(width: 5, height: 5).padding(.top, 6)
                }
            }
            .padding(.vertical, 2)
        }
        .listStyle(.plain)
    }

    private func icon(for kind: TraceKind) -> String {
        switch kind {
        case .thought: return "brain"
        case .toolCall: return "hammer"
        case .toolResult: return "checkmark.circle"
        case .fileRead: return "doc.text"
        case .remote: return "network"
        }
    }
}

// MARK: - 审批栈

struct ApprovalStack: View {
    let approvals: [ApprovalRequest]
    /// stand 姿态下要 pushed away from crease
    var compact: Bool = false
    let onResolve: (String, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if approvals.isEmpty {
                Label("没有待确认的操作", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(approvals) { approval in
                    ApprovalCard(approval: approval, compact: compact) { approve in
                        onResolve(approval.id, approve)
                    }
                }
            }
        }
    }
}

private struct ApprovalCard: View {
    let approval: ApprovalRequest
    let compact: Bool
    let onResolve: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(approval.action, systemImage: riskIcon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(riskColor)
                Spacer()
                Text(approval.risk.rawValue.uppercased())
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text(approval.target)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(compact ? 1 : 2)
            if !approval.redactedFields.isEmpty {
                Text(approval.redactedFields.map { "\($0): ••••" }.joined(separator: " "))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("拒绝") { onResolve(false) }
                    .buttonStyle(.bordered)
                Button("允许") { onResolve(true) }
                    .buttonStyle(.borderedProminent)
                    .tint(approval.risk == .high ? .red : .accentColor)
            }
            .buttonStyle(.borderless)
        }
        .padding(compact ? 8 : 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(riskColor.opacity(0.4), lineWidth: 0.5))
    }

    private var riskIcon: String {
        switch approval.risk {
        case .low: return "checkmark.circle"
        case .medium: return "exclamationmark.triangle"
        case .high: return "hand.raised"
        }
    }

    private var riskColor: Color {
        switch approval.risk {
        case .low: return .green
        case .medium: return .orange
        case .high: return .red
        }
    }
}
