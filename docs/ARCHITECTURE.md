# dsh-duo 架构

面向 iPhone Duo 的原生 Swift DSH 客户端。目标：在完整还原 dsh 能力的前提下，用双屏/折叠形态承载"Agent 执行 vs 人监督"的交互。

## 分层（当前状态：真实后端已接入）

```
┌───────────────────────────────────────────────────────┐
│ DshDuoApp —— SwiftUI UI（新写，官方 Duo API）          │
│   RootView / WorkspaceLayout(ArrangementView)          │
│   DuoPose(DeviceHinge) / Views: Chat/Trace/Approval    │
│   ★ 只依赖 DshBackend 协议，不知道后端是谁             │
└──────────────────────┬────────────────────────────────┘
                       │ DshBackend 协议（@MainActor）
┌──────────────────────▼────────────────────────────────┐
│ DshDuoBridge —— 桥接层（当前：LiveBackend 真实数据）    │
│   LiveBackend: session/list、session/follow、            │
│     $events waterfall、prompt、cancel、审批             │
│   DshProtocol: 纯 Swift URLSession 实现的 dsh web 协议  │
│     ├ login: token → 303 Set-Cookie（绑定 authority）   │
│     ├ RPC: POST /api/<ns>/<method> client-request 信封  │
│     └ mux: WS /api/remote.mux，$events + 逻辑流 + 重连  │
└──────────────────────┬────────────────────────────────┘
                       │ HTTP / WebSocket（明文 JSON）
┌──────────────────────▼────────────────────────────────┐
│ dsh web Host（Mac / PC / NAS / 本机 NodeMobile）        │
│   会话、引擎、轨迹、审批都由 Host 提供                   │
└───────────────────────────────────────────────────────┘

旁路（本机引擎，已全量编译，零 Flutter SDK）：
┌───────────────────────────────────────────────────────┐
│ DshDuoNative —— 55 个 Swift 文件（全部编入 target）     │
│   EngineService: EngineChannel 剥壳后的纯 Swift 引擎层  │
│     install/start/stop/reset/status/events 全是 async   │
│   EngineRuntime / 系统工具 / 手机操控 / 桌宠 / 语音     │
│   FlutterCompat: 纯 Swift 实现的 Flutter API 兼容层     │
│     └ MethodChannel/EventChannel/Registrar/Error 等价物 │
│   NativeBootstrap: 启动时注册全部 27+8 通道             │
│ DshDuoNativeGated —— 已清空（全部移入编译目标）         │
│ Vendor/Dart —— 92.7 万行 vendored，参考用（不参与编译）  │
└───────────────────────────────────────────────────────┘

## 为什么这样分

- **UI 必须原生**：Duo 的核心 API（`ArrangementView`、`reservedRegions`、`onHingeChange`、竖排工具栏）全是 SwiftUI/UIKit 一等公民。Flutter 没有对应 widget，桥接会永远慢一拍，且视图层级/手势/折痕避让全是坑。
- **协议直连而非绕 Flutter**：dsh web 的 wire 是明文 JSON RPC + WebSocket mux（`packages/dsh_client/lib/src/{connection,carrier,rpc,mux}.dart` 有完整定义），用 Swift `URLSession` 直接实现即可，不需要 Flutter SDK 就能跑通聊天/会话/审批/轨迹。`DshProtocol.swift` 是该实现的单一来源。
- **零 Flutter 依赖**：实测 dsh-go 原生层 99% 是纯 Swift（`EngineChannel` 1546 行只有 22 行 Flutter 相关）。用 `FlutterCompat.swift` 以纯 Swift 实现同名 API，21 个 gated 文件零改动纳入编译；`EngineService` 则从 `EngineChannel` 剥壳为 async Swift 接口。全项目不需要 Flutter SDK。
- **UI 与后端解耦**：`DshBackend` 是唯一的 UI→后端契约。换后端不改 UI。

## 关键设计决策（已按官方 API 修正）

### 1. 布局交给 ArrangementView，不手写 frame

`WorkspaceLayout` 是 `ArrangementView` 的薄封装（`.split` / `.overlay` 两种样式）。
系统按姿态自动排主/次视图、自动绕开折痕。

**不采用** DuoRemote 式的手写 `compute(viewport:)` 算 frame——那套在真机上出现过"画面一条缝、键盘条压画面、点了没反应"三类不一致，且重新发明了系统已有的能力。

Apple 明确要求：排列视图放在导航容器内，但不能塞进 `NavigationSplitView` / `List` / `ScrollView`，否则某些姿态下部分视图不可达。`RootView` 遵守。

### 2. 姿态来自 DeviceHinge，不来自屏幕尺寸

`DuoPoseState.apply(_:)` 从 `onHingeChange` 给的 `DeviceHingeContext` 读取：

- `DeviceHinge.status` → `.closed` / `.partiallyOpen` / `.fullyOpen`（对应外屏 / 半折 / 全展）
- `DeviceHinge.angle.degrees` → 只写入 `hingeAngle` 供视觉效果

**不用** `userInterfaceIdiom` / `UIInterfaceOrientation` / 设备尺寸判断布局（Apple 明确反对）。

### 3. 铰链角度只驱动效果，不驱动布局

`hingeAngle` 映射到 `traceDensity ∈ [0.25, 1]`：折得越深，轨迹越收敛到关键节点。
布局位置完全由 `ArrangementView` + `reservedRegions` 决定，角度变化不移动任何控件——避免开合时逐度抖动。

Apple 原话："Don't use hinge updates for layout."

### 4. reservedRegions 区分折痕与遮挡

- `geo.reservedRegions(kind: .division, options: [.includeInactive])`：`isActive` 表示"现在正在折"。`.includeInactive` 让布局在开合过渡中保持占位。
- `geo.reservedRegions(kind: .occlusion)`：外屏前摄常驻遮挡、内屏前摄启用时遮挡。

`RootView` 用 `division.contains(where: \.isActive)` 决定审批卡是否 compact（推离折痕）。

### 5. 工具栏交给系统

用 `NavigationStack` 的 `toolbar(content:)` + `.toolbarVerticalBehavior(.automatic)`。
工具栏项同时给图标和标题（只有标题的项在竖排时不显示）。
`.visibilityPriority(.high)` / `.axisBehavior(.verticalPreferred)` 控制竖排与溢出；次要项进 `ToolbarOverflowMenu`。
`sheet` 用 `.presentationPlacement(.center)`，避免外屏默认竖排导致位置跳变。

## 工程约束

- 本机没有 Flutter/Dart SDK。`FlutterBackend` 用 `#if canImport(Flutter)` 保护，默认不编译；纯 Xcode 环境下始终 `BUILD SUCCEEDED`。
- `DshDuoNative` 按 Swift 5 并发语义编译（对齐 dsh-go），保留迁移保真；并发/弃用警告是原文件固有，不掩盖。
- 增删 Swift 文件后重跑 `Scripts/gen-xcodeproj.py`：`DshDuoNative` 组自动扫描目录，App/Bridge/Core 需手动列。

## 目录职责

| 目录 | 职责 | 状态 |
|---|---|---|
| `Sources/DshDuoCore` | 共享数据模型 | 完成 |
| `Sources/DshDuoApp` | SwiftUI UI、官方 Duo 布局 | 完成 |
| `Sources/DshDuoBridge` | DshBackend 协议、LiveBackend 真实后端、DshProtocol 纯 Swift 协议层 | 完成，E2E 15/15 |
| `Sources/DshDuoNative` | 28 个从 dsh-go 搬入的可编译 Swift 文件 | 完成 |
| `Sources/DshDuoNativeGated` | 24 个 Flutter/Glibc 依赖文件，待接 SDK 后启用 | 已就位 |
| `Vendor/Dart` | 92.7 万行 Dart 源码，vendored | 已就位 |
| `Resources` | Info.plist、Assets | 完成 |
| `docs` | 架构、迁移、设计、路线图、通道契约 | 完成 |

## 编译

```bash
cd /Users/migor/Documents/development/software/dsh-duo
python3 Scripts/gen-xcodeproj.py
xcodebuild -project dsh-duo.xcodeproj -scheme dsh-duo \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
```

模拟器诊断：`DSH_DUO_POSE=closed|partiallyOpen|fullyOpen` 强制姿态（模拟器不报 hinge）。

## 授权

基于 `ccch1mneyyy/dsh-Go`（AGPL-3.0）衍生。详见根目录 `NOTICE.md`：必须同协议开源、标注原作者、不得使用 DSH Go / Deepy / 鲸娘标识。
