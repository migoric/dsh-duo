import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WebKit)
import WebKit
#endif

// MARK: - Flutter API 兼容层（纯 Swift，零 Flutter SDK 依赖）
//
// dsh-go 的原生通道层围绕 Flutter MethodChannel/EventChannel 设计，但其中
// 99% 是纯 Swift 业务逻辑（实测 EngineChannel 1546 行只有 22 行 Flutter 相关）。
// 本文件提供与 Flutter/FlutterMacOS 同名同签名的类型，使 21 个 gated 源文件
// 无需修改即可编译进 dsh-duo。这是"完整迁移"的关键：保真度 100%，
// 不用逐条重写 27 个通道。
//
// 语义：channel 注册只记录 handler；SwiftUI 侧通过 DshChannelRegistry 直接
// 调用 invokeMethod，等价于 Flutter engine 发来的调用。

// MARK: 基础类型

/// 与 FlutterMethodCall 同签名。
struct FlutterMethodCall {
    let method: String
    let arguments: Any?
}

/// 与 FlutterResult 同签名。
typealias FlutterResult = (Any?) -> Void

/// 与 FlutterEventSink 同签名。
typealias FlutterEventSink = (Any?) -> Void

/// 与 FlutterError 同签名（class，部分 Swift 代码用 is/as 判断）。
final class FlutterError: Error {
    let code: String
    let message: String?
    let details: Any?

    init(code: String, message: String?, details: Any?) {
        self.code = code
        self.message = message
        self.details = details
    }
}

/// FlutterMethodNotImplemented 哨兵值。必须是具体 class 实例：
/// 通道代码用 `as? NSObject` 与 `===` 判断它。
final class FlutterMethodNotImplementedMarker: NSObject {}
let FlutterMethodNotImplemented: Any = FlutterMethodNotImplementedMarker()

/// 与 FlutterStandardTypedData 同签名（文件/媒体通道传二进制）。
struct FlutterStandardTypedData {
    enum FlutterStandardDataType: UInt8 {
        case bytes = 1
    }
    let type: FlutterStandardDataType
    let data: Data

    init(bytes: Data) {
        self.type = .bytes
        self.data = bytes
    }
}

// MARK: Messenger / Registrar

/// 与 FlutterBinaryMessenger 同签名。兼容层内部用它作为 channel 标识。
protocol FlutterBinaryMessenger: AnyObject {}

/// 默认 messenger：一个进程级实例，通道注册表挂在它上面。
final class DshBinaryMessenger: FlutterBinaryMessenger {
    static let shared = DshBinaryMessenger()
    private init() {}
}

/// 与 FlutterPluginRegistrar 同签名。
protocol FlutterPluginRegistrar: AnyObject {
    func messenger() -> FlutterBinaryMessenger
    func register(_ plugin: FlutterPlugin)
    func addSceneDelegate(_ delegate: FlutterSceneLifeCycleDelegate)
    func lookupKey(forAsset asset: String) -> String
    func textures() -> FlutterTextureRegistry
}

/// 与 FlutterPlugin 同签名。
protocol FlutterPlugin: AnyObject {
    static func register(with registrar: FlutterPluginRegistrar)
}

/// 与 FlutterStreamHandler 同签名。
protocol FlutterStreamHandler: AnyObject {
    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError?
    func onCancel(withArguments arguments: Any?) -> FlutterError?
}

/// 与 FlutterSceneLifeCycleDelegate 同签名。
protocol FlutterSceneLifeCycleDelegate: AnyObject {}

/// 与 FlutterTexture / FlutterTextureRegistry 同签名（桌宠画中画用）。
protocol FlutterTexture: AnyObject {}
extension FlutterTexture {
    var pixelBuffer: CVPixelBuffer? { nil }
}

protocol FlutterTextureRegistry: AnyObject {
    func register(_ texture: FlutterTexture) -> Int64
    func unregisterTexture(_ textureId: Int64)
    func textureFrameAvailable(_ textureId: Int64)
}

// MARK: Channel 注册表

/// 全局通道注册表。SwiftUI 侧通过它直接调用原生通道，等价于 Flutter engine 调用。
final class DshChannelRegistry {
    static let shared = DshChannelRegistry()

    private struct Entry {
        weak var handler: AnyObject?
        let invoke: (FlutterMethodCall, @escaping FlutterResult) -> Void
    }

    private let lock = NSLock()
    private var methods: [String: Entry] = [:]
    private var streams: [String: WeakHandler] = [:]

    private final class WeakHandler {
        weak var value: FlutterStreamHandler?
        init(_ value: FlutterStreamHandler) { self.value = value }
    }

    // MARK: MethodChannel

    func registerMethod(_ name: String, handler: AnyObject,
                        invoke: @escaping (FlutterMethodCall, @escaping FlutterResult) -> Void) {
        lock.lock(); defer { lock.unlock() }
        methods[name] = Entry(handler: handler, invoke: invoke)
    }

    func invoke(_ channel: String, method: String, arguments: Any? = nil,
                completion: @escaping FlutterResult = { _ in }) {
        let entry: Entry? = {
            lock.lock(); defer { lock.unlock() }
            return methods[channel]
        }()
        guard let entry, entry.handler != nil else {
            completion(FlutterMethodNotImplemented)
            return
        }
        entry.invoke(FlutterMethodCall(method: method, arguments: arguments), completion)
    }

    func hasChannel(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return methods[name]?.handler != nil
    }

    /// 当前已注册的所有通道名（诊断用）。
    var registeredChannels: [String] {
        lock.lock(); defer { lock.unlock() }
        return methods.filter { $0.value.handler != nil }.map(\.key).sorted()
    }

    // MARK: EventChannel

    func registerStream(_ name: String, handler: FlutterStreamHandler) {
        lock.lock(); defer { lock.unlock() }
        streams[name] = WeakHandler(handler)
    }

    /// 当前已注册且持有者的事件通道名（诊断用）。
    var registeredStreams: [String] {
        lock.lock(); defer { lock.unlock() }
        return streams.filter { $0.value.value != nil }.map(\.key).sorted()
    }

    func listen(_ channel: String, sink: @escaping FlutterEventSink) -> FlutterError? {
        let handler: FlutterStreamHandler? = {
            lock.lock(); defer { lock.unlock() }
            return streams[channel]?.value
        }()
        return handler?.onListen(withArguments: nil, eventSink: sink)
    }

    func cancel(_ channel: String) {
        let handler: FlutterStreamHandler? = {
            lock.lock(); defer { lock.unlock() }
            return streams[channel]?.value
        }()
        _ = handler?.onCancel(withArguments: nil)
    }
}

// MARK: - FlutterMethodChannel（兼容 API）

final class FlutterMethodChannel {
    let name: String
    private let messenger: FlutterBinaryMessenger

    init(name: String, binaryMessenger: FlutterBinaryMessenger) {
        self.name = name
        self.messenger = binaryMessenger
    }

    /// 兼容层实现：把 handler 登记到全局注册表。
    func setMethodCallHandler(_ handler: ((FlutterMethodCall, @escaping FlutterResult) -> Void)?) {
        if let handler {
            DshChannelRegistry.shared.registerMethod(name, handler: self) { call, result in
                handler(call, result)
            }
        }
    }

    /// SwiftUI 侧主动调用（等价于 Flutter engine 发来的 invokeMethod）。
    func invokeMethod(_ method: String, arguments: Any?,
                      result: @escaping FlutterResult = { _ in }) {
        DshChannelRegistry.shared.invoke(name, method: method, arguments: arguments, completion: result)
    }

    func invokeMethod(_ method: String, arguments: Any?, result: FlutterResult?) {
        invokeMethod(method, arguments: arguments, result: result ?? { _ in })
    }
}

// MARK: - FlutterEventChannel（兼容 API）

final class FlutterEventChannel {
    let name: String
    private let messenger: FlutterBinaryMessenger

    init(name: String, binaryMessenger: FlutterBinaryMessenger) {
        self.name = name
        self.messenger = binaryMessenger
    }

    func setStreamHandler(_ handler: FlutterStreamHandler?) {
        if let handler {
            DshChannelRegistry.shared.registerStream(name, handler: handler)
        }
    }

    /// SwiftUI 侧订阅事件流。
    func receiveBroadcastStream() -> AsyncStream<Any?> {
        AsyncStream { continuation in
            _ = DshChannelRegistry.shared.listen(name) { event in
                continuation.yield(event)
            }
            continuation.onTermination = { @Sendable _ in
                DshChannelRegistry.shared.cancel(self.name)
            }
        }
    }
}


/// webview_flutter_wkwebview 的外部访问 API（兼容层 stub）。
/// IslandsChannel 用它按 id 找到 WKWebView；SwiftUI 场景下返回 nil，
/// 需要内嵌浏览器时可接 DshChannelRegistry 提供真实 view。
enum FWFWebViewFlutterWKWebViewExternalAPI {
    #if canImport(WebKit)
    static var webViewProvider: ((Int64) -> WKWebView?)?
    static func webView(forIdentifier id: Int64,
                       withPluginRegistrar registrar: FlutterPluginRegistrar) -> WKWebView? {
        webViewProvider?(id)
    }
    #else
    static func webView(forIdentifier id: Int64,
                       withPluginRegistrar registrar: FlutterPluginRegistrar) -> Any? { nil }
    #endif
}

#if canImport(UIKit)
/// FlutterViewController 的兼容门面。dsh-duo 用 SwiftUI，根控制器不是它，
/// 因此 isDisplayingFlutterUI 恒为 true（避免误报"启动卡死"）。
/// 需要真实 Flutter view 时可替换为 UIHostingController 的子类。
final class FlutterViewController: UIViewController {
    var isDisplayingFlutterUI: Bool { true }
    var engine: Any? { nil }
}
#endif


/// 兼容层 registrar 实现。SwiftUI 启动时不经过 FlutterAppDelegate，
/// 由 DshNativeBootstrap 创建并注册各插件。
final class DshPluginRegistrar: FlutterPluginRegistrar {
    static let shared = DshPluginRegistrar()
    let textureRegistry = DshTextureRegistry()
    func textures() -> FlutterTextureRegistry { textureRegistry }
    func messenger() -> FlutterBinaryMessenger { DshBinaryMessenger.shared }
    func register(_ plugin: FlutterPlugin) { type(of: plugin).register(with: self) }
    func addSceneDelegate(_ delegate: FlutterSceneLifeCycleDelegate) {}
    func lookupKey(forAsset asset: String) -> String { asset }
}

final class DshTextureRegistry: FlutterTextureRegistry {
    private var textures: [Int64: FlutterTexture] = [:]
    private let lock = NSLock()
    private var nextId: Int64 = 1

    func register(_ texture: FlutterTexture) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let id = nextId; nextId += 1
        textures[id] = texture
        return id
    }
    func unregisterTexture(_ textureId: Int64) {
        lock.lock(); defer { lock.unlock() }
        textures.removeValue(forKey: textureId)
    }
    func textureFrameAvailable(_ textureId: Int64) {}
}
