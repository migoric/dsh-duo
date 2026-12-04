import Foundation

/// Headless Flutter engine 适配器骨架。
///
/// 设计意图：SwiftUI 只认 `DshBackend` 协议。接入真实 Dart 编排层时，
/// 让 `FlutterBackend` 实现该协议，内部用 MethodChannel 调用 vendored 的
/// `app/lib` + `dsh_client` + `dsh_remote`。本机没有 Flutter SDK，
/// 因此真实实现用 `#if canImport(Flutter)` 保护，默认不参与编译，
/// 保证纯 Xcode 环境下骨架始终 BUILD SUCCEEDED。
///
/// 接入步骤（有 Flutter SDK 的机器上）：
///   1. 在 Xcode target 里引入 Flutter.framework 与 GeneratedPluginRegistrant
///   2. 把 `Vendor/Dart` 作为 Flutter module 的源码路径
///   3. 去掉本文件的 `#if canImport(Flutter)` 包裹条件
///   4. 在 App.swift 里把 FixtureBackend 换成 FlutterBackend 实例
///
/// 通道清单见 docs/CHANNELS.md（27 MethodChannel + 8 EventChannel，从 dsh-go 实测提取）。

#if canImport(Flutter)
import Flutter
import UIKit

@MainActor
final class FlutterBackend: DshBackend, ObservableObject {
    private let engine: FlutterEngine
    private let runtimeChannel: FlutterMethodChannel
    private let events: FlutterEventChannel

    @Published private(set) var sessions: [Session] = []
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var traces: [TraceEvent] = []
    @Published private(set) var approvals: [ApprovalRequest] = []
    @Published private(set) var engineStatus = EngineStatus()

    init(engine: FlutterEngine = FlutterEngine(name: "dsh-duo")) {
        self.engine = engine
        let messenger = engine.binaryMessenger
        self.runtimeChannel = FlutterMethodChannel(name: "dsh/runtime", binaryMessenger: messenger)
        self.events = FlutterEventChannel(name: "dsh/runtime/events", binaryMessenger: messenger)
        engine.run(withEntrypoint: nil)
        GeneratedPluginRegistrant.register(with: engine)
    }

    func startEngine() async throws {
        _ = try await invoke("dsh/runtime", method: "start", args: nil)
    }

    func stopEngine() async throws {
        _ = try await invoke("dsh/runtime", method: "stop", args: nil)
    }

    func send(_ text: String) async throws {
        _ = try await invoke("dsh/runtime", method: "send", args: ["text": text])
    }

    func stopGeneration() async throws {
        _ = try await invoke("dsh/runtime", method: "stopGeneration", args: nil)
    }

    func resolveApproval(id: String, approve: Bool) async throws {
        _ = try await invoke("dsh/runtime", method: "resolveApproval",
                             args: ["id": id, "approve": approve])
    }

    func selectSession(id: String) async throws {
        _ = try await invoke("dsh/runtime", method: "selectSession", args: ["id": id])
    }

    /// 统一的 MethodChannel 调用封装：Dart 侧返回 FlutterError 时转成 Swift Error。
    private func invoke(_ channel: String, method: String, args: [String: Any]?) async throws -> Any? {
        let target = channel == "dsh/runtime" ? runtimeChannel
                                              : FlutterMethodChannel(name: channel, binaryMessenger: engine.binaryMessenger)
        return try await withCheckedThrowingContinuation { cont in
            target.invokeMethod(method, arguments: args) { result in
                if let error = result as? FlutterError {
                    cont.resume(throwing: BridgeError.channel(channel, method, error.message ?? "unknown"))
                } else {
                    cont.resume(returning: result)
                }
            }
        }
    }
}

enum BridgeError: Error {
    case channel(String, String, String)
}
#endif
