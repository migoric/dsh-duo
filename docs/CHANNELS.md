# iOS 原生通道契约

从 `dsh-Go/app/ios/Runner` 实测提取（2026-12-04），与 `tooling/ios/CHANNEL_COVERAGE.md` 交叉核对。

SwiftUI 侧通过 `DshChannelRegistry.shared.invoke(...)` 直接调用下列通道。
`FlutterCompat.swift` 用纯 Swift 实现了 MethodChannel/EventChannel 同签名 API，
`NativeBootstrap.boot()` 在 App 启动时注册全部通道——**不需要 Flutter SDK**。
**方法名以 dsh-go 对应 Swift 文件的 `case "..."` 分支为准**，本表只锁定通道名与归属。

## MethodChannel（27）

| 通道 | 承载文件（dsh-go） | 职责 |
|---|---|---|
| `dsh/app` | DshPlugin | 应用生命周期、时区、打开外部 |
| `dsh/companion_voice` | IOSCompanionVoice | 伙伴语音播放 |
| `dsh/companion_widget` | IOSCompanionWidget | 小组件状态 |
| `dsh/diagnostics` | DiagnosticsChannel | 引擎日志、诊断信息 |
| `dsh/feel` | FeelChannel | 触感与提示音 |
| `dsh/files` | DshPlugin | 文件列表、PDF、下载 |
| `dsh/guest` | GuestChannel | iSH guest 安装/卸载/状态 |
| `dsh/islands` | IslandsChannel | 实时活动 / 灵动岛 |
| `dsh/launch` | LaunchChannel | 启动流程 |
| `dsh/launch_clip` | LaunchChannel | 剪贴板启动 |
| `dsh/launcher_icon` | DshPlugin | 图标切换 |
| `dsh/links` | DshPlugin | 深链 |
| `dsh/media` | NativeMediaChannel | 相册写入/权限 |
| `dsh/native-files` | NativeFilesChannel | 文件选择器、读取 |
| `dsh/native-media` | NativeMediaChannel | 原生播放、画中画 |
| `dsh/notify` | DshPlugin + IOSLiveActivity | 通知与实时活动 |
| `dsh/performance` | PerformanceChannel | 性能指标 |
| `dsh/pet_overlay` | IOSPetOverlay | 桌宠画中画 |
| `dsh/phone` | IOSPhoneBridge | 手机操控状态/开关 |
| `dsh/phone_link` | IOSPhoneLink | 远程配对、app backend |
| `dsh/runtime` | EngineChannel | 本机引擎 install/start/stop/send |
| `dsh/share` | ShareChannel | 分享扩展 |
| `dsh/shortcuts` | DshPlugin | Siri/快捷指令 |
| `dsh/speech` | VoiceChannel | 语音通话、朗读 |
| `dsh/startup` | LaunchChannel | 启动阶段 |
| `dsh/usage` | UsageChannel | 用量统计 |
| `dsh/voice` | VoiceChannel | 语音识别 |

## EventChannel（9）

| 通道 | 职责 |
|---|---|
| `dsh/guest/events` | guest 安装/运行状态 |
| `dsh/native-media/events` | 播放状态 |
| `dsh/notify/actions` | 通知动作（审批快捷操作） |
| `dsh/notify/taps` | 通知点击 |
| `dsh/performance/events` | 性能采样 |
| `dsh/phone/events` | 手机任务进度 |
| `dsh/phone_link/events` | 配对/连接状态 |
| `dsh/runtime/events` | 引擎状态、流、审批事件 |
| `dsh/voice/events` | 识别结果流 |

## DshBackend 映射（当前 UI 用到的方法）

| DshBackend | → Channel | 方法 |
|---|---|---|
| `startEngine()` | `dsh/runtime` | `start` |
| `stopEngine()` | `dsh/runtime` | `stop` |
| `send(_:)` | `dsh/runtime` | `send` |
| `stopGeneration()` | `dsh/runtime` | `stopGeneration` |
| `resolveApproval(_:_:)` | `dsh/runtime` | `resolveApproval` |
| `selectSession(_:)` | `dsh/runtime` | `selectSession` |

事件流（sessions/messages/traces/approvals/engineStatus）由 `dsh/runtime/events` 推送，
`FlutterBackend` 收到后更新 `@Published` 属性，SwiftUI 自动刷新。

## 明确不移植的通道

沿用 dsh-go 官方核对结论（`CHANNEL_COVERAGE.md`）：`dsh/companion_maps`、
`dsh/companion_reminders`、`dsh/companion_embeddings`、`dsh/companion/always_on`、
`dsh/dynamic_color`、`dsh/media_video`、`dsh/paste`、`dsh/phone/preview`、
`dsh/phone/trace`、`dsh/phone/operator`、`dsh/picture_shortcut`、`dsh/secrets`、
`dsh/streaming_asr`、`dsh/update`、`dsh/web-files`、`dsh/attachment-files`、
`dsh/authorized-workspaces`。这些在 Android/OHOS 有实现，iOS 侧按产品决策缺席。
