import Foundation

/// 一个可调用的原生通道方法：点击后在面板里显示真实返回值。
struct NativeCapability: Identifiable, Equatable {
    var id: String { "\(channel).\(method)" }
    let channel: String
    let method: String
    let label: String
    let args: [String: Any]?

    init(_ channel: String, _ method: String, _ label: String, args: [String: Any]? = nil) {
        self.channel = channel; self.method = method; self.label = label; self.args = args
    }

    static func == (a: NativeCapability, b: NativeCapability) -> Bool { a.id == b.id }
}

struct NativeCapabilityGroup: Identifiable {
    var id: String { title }
    let title: String
    let items: [NativeCapability]
}

/// 原生能力面板后端：对已通过 FlutterCompat 注册的通道直接 invokeMethod。
/// 这些是 dsh-go 搬入的真实原生实现（不是占位），调用结果如实展示——
/// 例如未授权时会拿到 permission denied，而不是伪装成功。
@MainActor
final class NativeCapabilitiesBackend: ObservableObject {
    @Published private(set) var lastResult = "点按任一能力查看原生通道返回值。"
    @Published private(set) var busy = false

    let groups: [NativeCapabilityGroup] = [
        .init(title: "诊断", items: [
            NativeCapability("dsh/diagnostics", "info", "设备与引擎信息"),
            NativeCapability("dsh/diagnostics", "engineLog", "引擎日志"),
        ]),
        .init(title: "文件", items: [
            NativeCapability("dsh/native-files", "capabilities", "文件Capabilities"),
            NativeCapability("dsh/files", "capabilities", "旧文件通道能力"),
        ]),
        .init(title: "媒体与语音", items: [
            NativeCapability("dsh/native-media", "capabilities", "媒体能力"),
            NativeCapability("dsh/voice", "capabilities", "语音能力"),
            NativeCapability("dsh/voice", "permission", "麦克风权限"),
            NativeCapability("dsh/speech", "capabilities", "语音识别能力"),
        ]),
        .init(title: "触感与启动", items: [
            NativeCapability("dsh/feel", "patterns", "触感模式清单"),
            NativeCapability("dsh/feel", "probe", "触感探测"),
            NativeCapability("dsh/launch", "probe", "启动屏探测"),
        ]),
        .init(title: "灵岛 / 实时活动", items: [
            NativeCapability("dsh/islands", "device", "设备信息"),
            NativeCapability("dsh/islands", "appPss", "App 内存占用"),
        ]),
        .init(title: "伙伴与分享", items: [
            NativeCapability("dsh/companion_voice", "capabilities", "伙伴语音能力"),
            NativeCapability("dsh/share", "capabilities", "分享能力"),
        ]),
    ]

    /// 通道是否已在 NativeBootstrap 注册（诊断面板会列出全部通道名）。
    var registered: [String] { DshChannelRegistry.shared.registeredChannels }

    func invoke(_ cap: NativeCapability) async {
        busy = true
        defer { busy = false }
        let channel = FlutterMethodChannel(name: cap.channel, binaryMessenger: DshPluginRegistrar.shared.messenger())
        let value = await withCheckedContinuation { (cont: CheckedContinuation<Any?, Never>) in
            channel.invokeMethod(cap.method, arguments: cap.args) { result in
                if let marker = result as? FlutterMethodNotImplementedMarker {
                    cont.resume(returning: "未实现（FlutterMethodNotImplemented）")
                } else {
                    cont.resume(returning: result)
                }
            }
        }
        lastResult = "\(cap.channel).\(cap.method)\n→ \(format(value))"
    }

    private func format(_ value: Any?) -> String {
        guard let value else { return "nil" }
        if let s = value as? String { return s }
        if let dict = value as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) { return text }
        if let arr = value as? [Any],
           let data = try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted]),
           let text = String(data: data, encoding: .utf8) { return text }
        return String(describing: value)
    }
}
