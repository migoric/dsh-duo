import SwiftUI

struct RootView: View {
    @ObservedObject var backend: LiveBackend
    @EnvironmentObject var engine: LocalEngineController
    @EnvironmentObject var forum: ForumBackend
    @EnvironmentObject var tavern: TavernBackend
    @EnvironmentObject var nativeCaps: NativeCapabilitiesBackend
    @StateObject private var poseState = DuoPoseState()
    /// 伙伴共用主后端那条已登录连接（companion 走 /dsh-go/v1/companion）。
    @StateObject private var companion: CompanionBackend
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    @State private var showDiagnostics = false
    @State private var showActivity = false
    @State private var showConnect = false
    @State private var showSessions = false
    @State private var showLocalEngine = false
    @State private var showCompanion = false
    @State private var showForum = false
    @State private var showTavern = false
    @State private var showNativeCaps = false

    init(backend: LiveBackend) {
        self.backend = backend
        _companion = StateObject(wrappedValue: CompanionBackend(connection: backend.connection))
    }

    /// 上次用的启动 URL（含 token 的整行），存在 UserDefaults。token 每次进程启动会变，
    /// 但用户习惯直接粘 `dsh web` 打印的那一行，记下来省得重复粘贴。
    @AppStorage("dsh.duo.launchText") private var launchText = ""

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                WorkspaceLayout {
                    conversationSide
                } secondary: {
                    supervisionSide(geo: geo)
                }
                .backgroundExtensionEffect()
            }
            .navigationTitle(backend.connection.state == .connected ? "dsh duo · 已连接" : "dsh duo · 未连接")
            .toolbar { toolbarContent }
            .toolbarVerticalBehavior(.automatic)
            .sheet(isPresented: $showConnect) { connectSheet }
            .sheet(isPresented: $showActivity) {
                engineActivity.presentationPlacement(.center)
            }
            .sheet(isPresented: $showSessions) { sessionsSheet }
            .sheet(isPresented: $showLocalEngine) { localEngineSheet }
            .sheet(isPresented: $showCompanion) {
                NavigationStack { CompanionView(backend: companion) }
            }
            .sheet(isPresented: $showForum) {
                NavigationStack { ForumView(backend: forum) }
            }
            .sheet(isPresented: $showTavern) {
                NavigationStack { TavernView(backend: tavern) }
            }
            .sheet(isPresented: $showNativeCaps) {
                NavigationStack { NativeCapabilitiesView(backend: nativeCaps) }
            }
            .task {
                // 诊断条只在显式开启时显示，避免日常界面被调试信息占据。
                if ProcessInfo.processInfo.environment["DSH_DUO_AUTOSTART_ENGINE"] == "1" {
                    showDiagnostics = true
                }
                guard backend.connection.state == .idle else { return }
                let saved = launchText.trimmingCharacters(in: .whitespacesAndNewlines)

                // 保存的是远程地址（含远程 Mac / Tailscale IP）时，优先直连，不抢本地引擎。
                if !saved.isEmpty, !Self.isLocalEngineURL(saved) {
                    await connect()
                    if backend.connection.state == .connected { return }
                }

                // 否则默认自动完成「安装 → 启动 → 连接」本机引擎，不再要求手动点按钮。
                if engine.isBundled {
                    await startLocalEngineAndConnect()
                    if backend.connection.state == .connected { return }
                }

                // 有地址但都失败了 / 没地址：弹出连接面板让用户填地址。
                showConnect = true
            }
        }
        .onHingeChange { _, new in
            Task { @MainActor in poseState.apply(new) }
        }
        .environmentObject(poseState)
        .overlay(alignment: .top) { diagnosticBar.padding(.top, 4) }
    }

    private func connect() async {
        do {
            try await backend.connect(launchText: launchText)
            showConnect = false
        } catch {
            backend.connection.statusText = "连接失败：\(error.localizedDescription)"
        }
    }

    /// 本机引擎完整链路：按需安装 → 启动 → 等它给出 URL/token → 用同一个 LiveBackend 连接。
    private func startLocalEngineAndConnect() async {
        await engine.refresh()
        print("[dsh-duo] local engine start: bundled=\(engine.isBundled) phase=\(engine.phase)")
        // install() 自己会比对 manifest，已安装时是 no-op；先装再启动可避免漏判初始 phase。
        // 每帧 refresh 会更新 status，isBundled 只反映随包产物，不能代替运行时安装状态。
        if engine.phase != "running" && engine.phase != "starting" {
            await engine.install()
            if engine.lastError != nil {
                print("[dsh-duo] install error: \(engine.lastError ?? "")")
                return
            }
        }
        if engine.phase != "running" && engine.phase != "starting" {
            await engine.start()
            if engine.lastError != nil {
                print("[dsh-duo] start error: \(engine.lastError ?? "")")
                return
            }
        }
        for i in 0..<40 {
            await engine.refresh()
            if let url = engine.baseUrl, let token = engine.token {
                print("[dsh-duo] engine ready: \(url) token=\(token.prefix(6))…")
                launchText = "\(url)?token=\(token)"
                await connect()
                print("[dsh-duo] backend state=\(backend.connection.state)")
                if backend.connection.state == .connected { showLocalEngine = false }
                return
            }
            if i == 39 { print("[dsh-duo] engine timeout: phase=\(engine.phase) status=\(engine.status)") }
            try? await Task.sleep(for: .milliseconds(500))
        }
        backend.connection.statusText = "本机引擎已启动，但还没有给出访问地址。"
    }

    /// 本机引擎给出的地址是 127.0.0.1 / localhost；其余（含远程 Mac、Tailscale IP）算远程。
    private static func isLocalEngineURL(_ text: String) -> Bool {
        guard let parsed = DshWire.parseLaunchURL(text) else { return false }
        guard let host = parsed.base.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    // MARK: - 主视图：对话

    @ViewBuilder
    private var conversationSide: some View {
        ConversationPane(
            messages: backend.messages,
            canSend: backend.connection.state == .connected,
            onSend: { text in Task { try? await backend.send(text) } },
            onStop: { Task { try? await backend.stopGeneration() } }
        )
        .overlay {
            if backend.connection.state != .connected {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.slash").font(.largeTitle).foregroundStyle(.secondary)
                    Text("未连接到 dsh 主机").font(.headline)
                    Text(backend.connection.statusText).font(.caption).foregroundStyle(.secondary)
                    Button("连接…") { showConnect = true }.buttonStyle(.borderedProminent)
                }
            } else if backend.messages.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.largeTitle).foregroundStyle(.secondary)
                    Text("选一个会话开始").font(.headline)
                    Button("新建会话") { Task { try? await backend.createSession() } }
                }
            }
        }
    }

    // MARK: - 次视图：轨迹 + 审批

    @ViewBuilder
    private func supervisionSide(geo: GeometryProxy) -> some View {
        let divisions = geo.reservedRegions(kind: .division, options: [.includeInactive])
        let creaseActive = divisions.contains(where: \.isActive)

        VStack(spacing: 10) {
            traceHeader(creaseActive: creaseActive)
            TracePane(events: backend.traces, density: CGFloat(poseState.traceDensity))
            ApprovalStack(approvals: backend.approvals, compact: creaseActive) { id, ok in
                Task { try? await backend.resolveApproval(id: id, approve: ok) }
            }
        }
        .padding(12)
    }

    private func traceHeader(creaseActive: Bool) -> some View {
        HStack {
            Label("引擎轨迹", systemImage: "waveform.path.ecg")
                .font(.caption.weight(.medium))
            if creaseActive && poseState.traceDensity > 0.55 {
                Text("关键节点").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if toolbarVerticalEdge != nil {
                Image(systemName: "ellipsis.circle").font(.caption2).foregroundStyle(.secondary)
            }
            Text(backend.connection.state.rawValue)
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { showSessions = true } label: {
                Label("会话", systemImage: "bubble.left.and.bubble.right")
            }
        }
        .visibilityPriority(.high)
        .axisBehavior(.verticalPreferred)

        ToolbarItem(placement: .topBarTrailing) {
            Button { showConnect = true } label: {
                Label("连接", systemImage: "server.rack")
            }
        }
        .visibilityPriority(.high)

        ToolbarOverflowMenu {
            Button { showLocalEngine = true } label: {
                Label("本机引擎", systemImage: "cpu")
            }
            Button { showCompanion = true } label: {
                Label("伙伴", systemImage: "heart")
            }
            Button { showForum = true } label: {
                Label("论坛", systemImage: "bubble.left.and.bubble.right")
            }
            Button { showTavern = true } label: {
                Label("酒馆", systemImage: "books.vertical")
            }
            Button { showNativeCaps = true } label: {
                Label("原生能力", systemImage: "wrench.curly")
            }
            Button { showActivity = true } label: {
                Label("活动", systemImage: "waveform.path.ecg")
            }
            Button { showDiagnostics.toggle() } label: {
                Label("诊断", systemImage: "hammer")
            }
            Button { poseState.reset() } label: {
                Label("重置姿态", systemImage: "arrow.counterclockwise")
            }
        }
    }

    // MARK: - 连接面板

    private var connectSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Text("粘贴 `dsh web` 打印的那一行（含 token），或手动填 URL。")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("dsh web: http://127.0.0.1:3080/?token=…", text: $launchText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("启动地址")
                }
                Section {
                    LabeledContent("状态", value: backend.connection.state.rawValue)
                    LabeledContent("详情", value: backend.connection.statusText)
                    if !backend.connection.hostHome.isEmpty {
                        LabeledContent("主机目录", value: backend.connection.hostHome)
                    }
                } header: {
                    Text("连接状态")
                }
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        Label("连接并加载会话", systemImage: "bolt")
                    }
                    .disabled(launchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if backend.connection.state == .connected {
                        Button(role: .destructive) { backend.disconnect() } label: {
                            Label("断开", systemImage: "wifi.slash")
                        }
                    }
                }
                Section {
                    Text("远程模式直连 dsh web 的 HTTP/WS 协议；本机引擎使用纯 Swift 通道 + NodeMobile，需先嵌入引擎产物。详见 docs/ROADMAP.md。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("连接 dsh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showConnect = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 会话列表

    private var sessionsSheet: some View {
        NavigationStack {
            List {
                ForEach(backend.sessions) { s in
                    Button {
                        Task {
                            try? await backend.selectSession(id: s.id)
                            showSessions = false
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(s.title.isEmpty ? "新会话" : s.title).font(.body)
                                if s.isActive { Spacer(); Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            Text(s.preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text(s.updatedAt, style: .relative).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .navigationTitle("会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { try? await backend.createSession() }
                    } label: { Label("新建", systemImage: "plus") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSessions = false }
                }
            }
            .refreshable { try? await backend.refreshSessions() }
        }
    }

    // MARK: - 活动页 / 诊断条

    /// 本机引擎面板：从 dsh-go 剥壳的纯 Swift EngineService，零 Flutter。
    private var localEngineSheet: some View {
        NavigationStack {
            List {
                Section("状态") {
                    LabeledContent("引擎产物", value: engine.isBundled ? "已嵌入" : "未嵌入")
                    LabeledContent("阶段", value: engine.phase)
                    if let url = engine.baseUrl { LabeledContent("本地地址", value: url) }
                    if let error = engine.lastError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }
                Section("控制") {
                    Button {
                        Task { await startLocalEngineAndConnect() }
                    } label: {
                        Label("启动并连接本机引擎", systemImage: "bolt.fill")
                    }
                    .disabled(!engine.isBundled || engine.busy)
                    Button {
                        Task { await engine.install() }
                    } label: {
                        Label("安装运行时", systemImage: "square.and.arrow.down")
                    }
                    .disabled(!engine.isBundled || engine.busy)
                    Button {
                        Task { await engine.start() }
                    } label: {
                        Label("启动引擎", systemImage: "play.circle")
                    }
                    .disabled(!engine.isBundled || engine.busy)
                    Button {
                        engine.stop()
                    } label: {
                        Label("停止", systemImage: "stop.circle")
                    }
                    Button {
                        Task { await engine.reset() }
                    } label: {
                        Label("重置运行时", systemImage: "arrow.counterclockwise")
                    }
                }
                Section("原生通道") {
                    LabeledContent("已注册", value: "\(NativeBootstrap.channelCount)")
                    Text("27 MethodChannel + 9 EventChannel 由纯 Swift 兼容层承载，无需 Flutter SDK。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !engine.events.isEmpty {
                    Section("事件") {
                        ForEach(engine.events.suffix(20)) { event in
                            LabeledContent(event.type, value: event.text)
                        }
                    }
                }
            }
            .navigationTitle("本机引擎")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showLocalEngine = false }
                }
            }
            .task { await engine.refresh() }
        }
    }

    private var engineActivity: some View {
        NavigationStack {
            List {
                Section("连接") {
                    LabeledContent("状态", value: backend.connection.state.rawValue)
                    LabeledContent("详情", value: backend.connection.statusText)
                    LabeledContent("主机目录", value: backend.connection.hostHome.isEmpty ? "—" : backend.connection.hostHome)
                    LabeledContent("会话", value: String(backend.sessions.count))
                }
                Section("轨迹") {
                    ForEach(backend.traces) { event in
                        LabeledContent(event.title, value: event.detail)
                    }
                }
            }
            .navigationTitle("引擎活动")
        }
    }

    @ViewBuilder
    private var diagnosticBar: some View {
        if showDiagnostics {
            HStack(spacing: 10) {
                Text(poseState.pose.label)
                if let angle = poseState.hingeAngle {
                    Text("\(Int(angle))°")
                } else {
                    Text("no hinge")
                }
                Text(String(format: "density %.2f", poseState.traceDensity))
                Text(backend.connection.state.rawValue)
                Text("engine=\(engine.phase)")
                if let error = engine.lastError {
                    Text(error).font(.caption2).foregroundStyle(.red)
                }
            }
            .font(.caption2.monospaced())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
        }
    }
}
