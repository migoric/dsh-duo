import SwiftUI
import Combine

/// 本机引擎的 SwiftUI 可观察包装。
///
/// 直接驱动纯 Swift 的 `EngineService`（从 dsh-go EngineChannel 剥壳而来），
/// 不经过 Flutter。引擎产物（NodeMobile.framework + runtime.zip）由
/// `tooling/ios/prepare-engine.sh` 生成并 embed 后才可 install/start。
@MainActor
final class LocalEngineController: ObservableObject {
    @Published private(set) var status: [String: Any?] = [:]
    @Published private(set) var events: [EngineEvent] = []
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false

    /// 引擎产物是否已嵌入 App bundle。
    var isBundled: Bool { EngineService.isBundled }

    private let service = EngineService()
    private var cancellable: AnyCancellable?

    var phase: String { status["phase"] as? String ?? (isBundled ? "idle" : "未嵌入引擎") }
    var baseUrl: String? { status["baseUrl"] as? String }
    var token: String? { status["token"] as? String }

    init() {
        service.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        service.connect()
    }

    /// 安装运行时（解压 runtime.zip 到 App 沙盒）。首次启动或版本升级后调用。
    func install() async {
        guard isBundled else {
            lastError = "引擎产物未嵌入。请在 dsh-Go 执行 prepare-engine.sh + embed-engine.sh 后重建。"
            return
        }
        busy = true; defer { busy = false }
        do {
            try await service.install()
            lastError = nil
            await refresh()
        } catch {
            lastError = String(describing: error)
            print("[dsh-duo] engine install failed: \(lastError ?? "")")
        }
    }

    /// 启动本机引擎。
    func start() async {
        guard isBundled else {
            lastError = "引擎产物未嵌入，无法启动本机引擎。"
            return
        }
        busy = true; defer { busy = false }
        do {
            try await service.start(env: nil, phoneStorage: false, mode: nil, visualReplies: true)
            lastError = nil
            await refresh()
        } catch {
            lastError = String(describing: error)
            print("[dsh-duo] engine start failed: \(lastError ?? "")")
        }
    }

    func stop() {
        service.stopEngine()
        Task { await refresh() }
    }

    func reset() async {
        busy = true; defer { busy = false }
        do {
            try await service.reset(keep: [])
            await refresh()
        } catch { lastError = String(describing: error) }
    }

    func refresh() async {
        status = await service.getStatus()
    }

    // MARK: - 事件

    struct EngineEvent: Identifiable {
        let id = UUID()
        let type: String
        let text: String
    }

    private func handle(_ event: [String: Any?]) {
        let type = event["type"] as? String ?? "unknown"
        if type == "status", let s = event["status"] as? [String: Any?] {
            status = s
        }
        if let error = event["error"] as? String { lastError = error }
        let text = event["text"] as? String
            ?? event["step"] as? String
            ?? event["message"] as? String
            ?? type
        events.append(EngineEvent(type: type, text: text))
        if events.count > 200 { events.removeFirst(events.count - 200) }
    }
}
