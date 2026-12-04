import Foundation

/// 原生通道启动引导。
///
/// SwiftUI 不经过 FlutterAppDelegate，因此由这里显式注册 dsh-go 的全部原生通道。
/// 调用后 `DshChannelRegistry` 即拥有 27 个 MethodChannel 与 9 个 EventChannel，
/// UI 侧通过 `DshChannelRegistry.shared.invoke(...)` 直接调用，无需 Flutter engine。
enum NativeBootstrap {
    private static var booted = false
    /// 通道处理器必须比注册点活得更久；这些对象持有着 method/event handler。
    private static var retained: [AnyObject] = []

    /// 注册所有通道（幂等）。返回注册到的通道名列表。
    @discardableResult
    static func boot() -> [String] {
        guard !booted else { return DshChannelRegistry.shared.registeredChannels }
        booted = true

        // DshPlugin 一次性注册 app / links / shortcuts / files / media / notify /
        // voice / speech / companion_widget / launcher_icon / performance / feel /
        // diagnostics / usage / launch / startup / launch_clip / native-files /
        // native-media / islands / guest / share / runtime（22 个 MethodChannel）。
        DshPlugin.register(with: DshPluginRegistrar.shared)

        // 另外四个插件自带注册入口（companion_voice / pet_overlay / phone / phone_link），
        // DshPlugin.register 不包括它们；补上后 27 Method + 8 Event 才全部在线。
        MainActor.assumeIsolated {
            let registrar = DshPluginRegistrar.shared
            IOSPhoneControl.shared.register(messenger: registrar.messenger())
            IOSPhoneLink.shared.register(messenger: registrar.messenger(), presenter: { topViewController() })
            IOSPetOverlay.shared.register(registrar: registrar)
            retained.append(IOSCompanionVoice(messenger: registrar.messenger(), pipAudioConfigured: { false }))
        }

        return DshChannelRegistry.shared.registeredChannels
    }

    /// 已注册的通道数（诊断用）。
    static var channelCount: Int { boot().count }
}
