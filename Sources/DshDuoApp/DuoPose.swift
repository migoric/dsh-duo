import SwiftUI

/// 设备姿态。唯一来源是官方 `DeviceHinge.Status`（iOS 27.1+）。
///
/// Apple 明确禁止用 `userInterfaceIdiom` / `UIInterfaceOrientation` / 设备尺寸推断布局。
/// 这里只把 hinge 状态映射成"内容如何分区"的语义；具体几何由 `ArrangementView`
/// 和 `reservedRegions` 决定，本类型不产生任何 frame。
enum DuoPose: String, Sendable {
    case closed          // 外屏（合盖）
    case partiallyOpen   // 半折：监督模式
    case fullyOpen       // 内屏全展：工作台

    var label: String {
        switch self {
        case .closed: return "外屏"
        case .partiallyOpen: return "半折"
        case .fullyOpen: return "全展"
        }
    }
}

/// 由 `onHingeChange` 驱动的姿态状态。
/// 注意：hinge 角度只写入 `hingeAngle` 供视觉效果使用（轨迹密度），
/// 从不用于决定视图摆放，避免开合时逐度重排导致抖动。
@MainActor
final class DuoPoseState: ObservableObject {
    @Published var pose: DuoPose
    @Published private(set) var hingeAngle: Double?
    @Published private(set) var hasHinge = false

    init() {
        // 模拟器诊断：DSH_DUO_POSE=closed|partiallyOpen|fullyOpen
        if let override = ProcessInfo.processInfo.environment["DSH_DUO_POSE"],
           let forced = DuoPose(rawValue: override) {
            pose = forced
        } else {
            pose = .fullyOpen
        }
    }

    func apply(_ new: DeviceHingeContext) {
        guard let hinge = new.hinge else { return }
        hasHinge = true
        hingeAngle = hinge.angle.degrees
        let mapped: DuoPose
        switch hinge.status {
        case .closed: mapped = .closed
        case .partiallyOpen: mapped = .partiallyOpen
        case .fullyOpen: mapped = .fullyOpen
        default: mapped = .fullyOpen
        }
        if mapped != pose { pose = mapped }
    }

    /// 折得越深（角度越小），轨迹越收敛到关键节点。纯视觉效果，不触碰布局。
    var traceDensity: Double {
        guard let angle = hingeAngle else { return 1 }
        let closed = 0.0, open = 180.0
        let t = min(1, max(0, (angle - closed) / (open - closed)))
        return 0.25 + 0.75 * t
    }

    /// 诊断用：回到默认姿态并清掉角度，避免开合后卡在中间态。
    func reset() {
        hingeAngle = nil
        hasHinge = false
        pose = ProcessInfo.processInfo.environment["DSH_DUO_POSE"]
            .flatMap(DuoPose.init(rawValue:)) ?? .fullyOpen
    }
}
