import SwiftUI

@main
struct DshDuoApp: App {
    @StateObject private var backend = LiveBackend()
    /// 本机引擎（纯 Swift EngineService，零 Flutter）。
    @StateObject private var engine = LocalEngineController()
    /// 扩展模块：论坛 / 酒馆 / 原生能力（伙伴在 RootView 内，共用主连接）。
    @StateObject private var forum = ForumBackend()
    @StateObject private var tavern = TavernBackend()
    @StateObject private var nativeCaps = NativeCapabilitiesBackend()

    init() {
        // 注册 dsh-go 的全部原生通道（27 Method + 9 Event，启动日志会核对）。
        // 兼容层让它们在无 Flutter SDK 的环境里也能工作。
        let channels = NativeBootstrap.boot()
        let streams = DshChannelRegistry.shared.registeredStreams
        NSLog("[dsh-duo] registered %d method + %d event channels: %@", channels.count, streams.count, channels.joined(separator: ", "))
        NSLog("[dsh-duo] event channels: %@", streams.joined(separator: ", "))
    }

    var body: some Scene {
        WindowGroup {
            RootView(backend: backend)
                .environmentObject(engine)
                .environmentObject(forum)
                .environmentObject(tavern)
                .environmentObject(nativeCaps)
        }
    }
}
