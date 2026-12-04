import Foundation
import UIKit

// 编译期 shim：仅保留 EngineService 需要的门面。
// IOSPhoneControl / IOSPhoneLink / EngineChannel 等真实类型已从 dsh-go 搬入，
// 不需要再造替身。

// MARK: - EngineService 的纯 Swift 门面

/// 替代 gated 的 IOSPhoneBridge。真实实现依赖 FlutterBinaryMessenger 与 CoreDevice；
/// 这里提供同签名的最小接口，保证引擎本机启动链路可编译。手机操控真正启用时，
/// 把 gated 层剥壳后替换本类型即可（接口一致）。
final class EnginePhoneBridge {
    private let presenter: () -> UIViewController?
    private let runtimeCurrent: () -> Bool
    private let nativeLibrary: UnsafeMutableRawPointer?

    init(presenter: @escaping () -> UIViewController?,
         runtimeCurrent: @escaping () -> Bool,
         nativeLibrary: UnsafeMutableRawPointer?) {
        self.presenter = presenter
        self.runtimeCurrent = runtimeCurrent
        self.nativeLibrary = nativeLibrary
    }

    func prepare(in cache: URL) throws -> (directory: URL, runId: String) {
        let dir = cache.appendingPathComponent("phone-tools", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (directory: dir, runId: UUID().uuidString)
    }

    func startPolling() {}
    func retire() {}
    func enteredBackground() {}
}
