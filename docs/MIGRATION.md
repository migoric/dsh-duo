# 从 dsh-go 迁移的模块清单

源仓库：`/Users/migor/Documents/development/software/dsh-Go`（`ccch1mneyyy/dsh-Go`，AGPL-3.0）
本地路径：`/Users/migor/Documents/development/software/dsh-duo`

## 迁移原则

1. **能力层全量搬运，UI 层全部重写**。dsh-go 最值钱的部分（引擎、SafetyGate、系统动作、远程链路、失败恢复）与 UI 无关，逐字复用。
2. **Flutter 依赖用纯 Swift 兼容层替代**。实测 21 个 gated 文件 99% 是纯 Swift 业务逻辑；`FlutterCompat.swift` 提供同名 API（MethodChannel/EventChannel/Registrar/Error/TypedData），文件只需删掉 `import Flutter` 即零改动纳入编译。
3. **通道契约以源码为准**。27 MethodChannel + 8 EventChannel 见 `docs/CHANNELS.md`。

## 已完成（2026-12-04）

### Swift 原生层：28 个文件已编译进 target

从 `app/ios/Runner` 搬入的纯 Foundation/UIKit 文件（无 Flutter/Glibc 依赖），全部编入 `DshDuoNative` target，`BUILD SUCCEEDED`：

```
ContinuedRun          EngineRuntime         EngineSkills
IOSAudioSessionCoordinator  IOSBackgroundProtection  IOSBrowser
IOSPhoneActions       IOSPhoneClipboard     IOSPhoneCoreActions
IOSPhoneCoreDevice    IOSPhoneDDI           IOSPhoneOperation
IOSPhonePairingStore  IOSPhoneRPCDispatch   IOSPhoneResultEnvelope
IOSPhoneRunner        IOSPhoneScreen        IOSPhoneSelfRunner
IOSPhoneTaskConsent   IOSSystemTools        SiriIntents
PetOverlay/{FrameRenderer, Pack, PictureInPicture, State}
```

额外从 `app/ios/PhoneRunner` 搬入：
- `PhoneRunnerBootstrap.swift`（`PhoneRunnerEndpoint` / `PhoneRunnerHandshake`）
- `PhoneRunnerObservation.swift`（观测/输出预算/文本规则）

新增 `BridgeShims.swift`：提供 `IOSPhoneControl` / `IOSPhoneLink` 的 UserDefaults 门面，
让 `IOSPhoneRunner` / `IOSPhoneSelfRunner` 在无 Flutter 环境下编译。接入真实层时删除该文件即可。

### gated 层：21 个文件已全量纳入编译（零 Flutter SDK）

`Sources/DshDuoNativeGated/` 保留了全部需 Flutter 或 Glibc 的文件，源码完整：

- **Flutter 依赖（21）**：`EngineChannel`（1546 行，本机引擎全部逻辑）、`DshPlugin`、
  `VoiceChannel`、`NativeFilesChannel`、`NativeMediaChannel`、`IOSPhoneBridge`、
  `IOSPhoneLink`、`IOSPetOverlay`、`ShareChannel`、`LaunchChannel`、`FeelChannel`、
  `IslandsChannel`、`DiagnosticsChannel`、`PerformanceChannel`、`UsageChannel`、
  `GuestChannel`、`IOSCompanionVoice`、`IOSLiveActivity`、`AppDelegate`、`SceneDelegate` 等
- **Glibc/macOS-only（3）**：`GuestKernelAccess`、`GuestRootfsArchive`、`GuestRootfsInstaller`

实现方式：`FlutterCompat.swift` 以纯 Swift 实现 Flutter API 同签名类型，
`DshPluginRegistrar` 提供注册入口，`NativeBootstrap.boot()` 在 App 启动时注册全部通道。
`EngineChannel` 已剥壳为 `EngineService`（1554 行，async API），`FlutterBackend` 骨架作废。

### Dart 侧：vendored 92.7 万行

`Vendor/Dart/` 完整复制自 dsh-go：

| 资产 | 用途 |
|---|---|
| `app/lib`（含 state 43k、ui 262k、phone 7k、remote 4k 等） | 编排层与 UI 参考；headless 运行时 |
| `packages/dsh_client`（39k） | HTTP/SSE、会话流、审批事件，纯 Dart |
| `packages/dsh_remote`（8.6k） | Noise IK + WebRTC/Relay，纯 Dart |
| `packages/dsh_tavern` / `dartssh2` | 酒馆与 SSH |

`app/pubspec.yaml` 同步复制，路径依赖保持相对结构。

## 桥接层

- `Sources/DshDuoBridge/Bridge.swift`：`DshBackend` 协议（UI 唯一契约）
- `Sources/DshDuoBridge/DshProtocol.swift`：**纯 Swift 实现的 dsh web wire 协议**（token 登录、HTTP RPC、WebSocket mux、重连）——零 Flutter 依赖，是阶段 1 真实后端的基础
- `Sources/DshDuoBridge/LiveBackend.swift`：**真实数据后端**，实现 DshBackend 全部方法，`session/list` / `session/follow` / `$events` / `session/prompt` / `session/cancel` 映射到 UI 模型；端到端 15/15 通过
- `Sources/DshDuoBridge/FlutterEngineBridge.swift`：`FlutterBackend` 骨架，`#if canImport(Flutter)` 保护，阶段 2 接本机引擎时用
- `docs/CHANNELS.md`：27 MethodChannel + 8 EventChannel 清单（阶段 2 参考）
- `Scripts/test-e2e.sh` + `Scripts/mock_dsh_server.py` + `Tests/*_e2e.swift`：协议层端到端验证

## 明确不移植

沿用 dsh-go 官方 `CHANNEL_COVERAGE.md` 结论：`dsh/companion_maps`、`dsh/companion_reminders`、
`dsh/companion_embeddings`、`dsh/companion/always_on`、`dsh/dynamic_color`、`dsh/media_video`、
`dsh/paste`、`dsh/phone/preview`、`dsh/phone/trace`、`dsh/phone/operator`、`dsh/picture_shortcut`、
`dsh/secrets`、`dsh/streaming_asr`、`dsh/update`、`dsh/web-files`、`dsh/attachment-files`、
`dsh/authorized-workspaces`。

## 验收标准

- ✅ `python3 Scripts/gen-xcodeproj.py` 后工程可打开
- ✅ `xcodebuild ... build` 返回 `BUILD SUCCEEDED`
- ✅ 28 个原生文件全部参与编译
- ✅ 21 个 gated 文件已删 `import Flutter` 后全量编译
- ✅ 92.7 万行 Dart 源码 vendored 完整
- ⏳ 引擎产物（NodeMobile.framework + runtime.zip）embed 后跑通本机引擎
- ⏳ iPhone Duo 真机验证三姿态状态连续性
