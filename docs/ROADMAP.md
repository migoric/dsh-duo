# 开发计划

前提：自己用、自签分发、iPhone Duo 真机在手。因此**不做 App Store 裁剪**——完整能力是硬需求。
本机 Xcode 27.2 / iOS 27.2 SDK 支持全部 Duo API；**没有 Flutter/Dart SDK**——但阶段 1 用纯 Swift 直连协议绕过了这个约束。

## 阶段 1：真实后端 + 全量迁移（✅ 已完成，2026-12-04）

- [x] 创建 `dsh-duo` 工程（手写 pbxproj + 生成器）
- [x] 按官方 API 重写布局：`ArrangementView` / `reservedRegions` / `DeviceHinge` / 竖排工具栏
- [x] 搬入 28 个原生 Swift 文件并编译进 target（`BUILD SUCCEEDED`）
- [x] 24 个 Flutter/Glibc 依赖文件就位到 `NativeGated/`，92.7 万行 Dart vendored
- [x] **纯 Swift 协议层 `DshProtocol.swift`**：token 登录、HTTP RPC、WebSocket mux、自动重连
- [x] **真实数据后端 `LiveBackend.swift`**：会话/消息/轨迹/审批/发送/取消，替换假数据
- [x] **连接配置 UI**：粘贴 launch URL、连接状态、会话列表、新建会话
- [x] **端到端验证 15/15 通过**：`Scripts/test-e2e.sh` 启动 mock dsh web 协议服务器，跑真实 Swift 代码
- [x] 通道契约文档 + 设计文档 + NOTICE

## 阶段 2：Embed 引擎产物，跑通本机引擎（✅ 模拟器构建已通过）

**远程模式与本机模式的产物都已就位**。本机引擎链路：

- [x] `dsh-Go/tooling/ios/prepare-engine.sh`：NodeMobile 24.22.1 + runtime.zip（48 MB）落到 `app/ios/Engine/`
- [x] `Scripts/embed-engine.sh` 作为 Xcode build phase：编译 DshNodeHost / DshFlock / DshRequireBuiltin / DshGuest / DshGuestBridge 并嵌入 app
- [x] `Scripts/verify-engine.sh`：6/6 文件校验通过（含 runtime loader 布局检查）
- [x] UI 一键链路：安装 → 启动 → 读取 baseUrl/token → `LiveBackend` 连接本地 `dsh web`
- [x] iPhone Duo 模拟器实测：`engine=running` + `已连接`；真实引擎 `session/list` / `session/create` RPC 成功
- [ ] 真机上完成一个回合并验证三姿态（模拟器只能验证形态与协议）

所需工具：`brew install llvm lld meson ninja`（iSH guest 内核）；核心引擎不依赖这些。

注：此项**不需要 Flutter SDK**。引擎层已剥壳为纯 Swift（`EngineService`），
通道由 `FlutterCompat.swift` 纯 Swift 兼容层承载，67 个 Swift 文件已全部编译通过。

## 阶段 3：真机三姿态验证（需 iPhone Duo）

1. 真机跑 `closed` / `partiallyOpen` / `fullyOpen` 三姿态各一遍"看轨迹 → 点审批"
2. 观察开合时审批按钮是否抖动、`traceDensity` 收敛是否符合预期
3. 验证流式回答、审批卡跨屏切换的状态连续性
4. 验证竖排工具栏项是否都可见、overflow 菜单是否正确
5. **验收**：三姿态下无控件不可达、无折痕遮挡关键按钮

## 阶段 4：追平完整能力

按依赖顺序（每步可独立验证）：

| 顺序 | 能力 | 复用资产 |
|---|---|---|
| 1 | 本机引擎 install/start/stop | `EngineChannel.swift` + `runtime/ios` |
| 2 | 文件、媒体、通知、深链 | `DshPlugin` + `NativeFilesChannel` + gated 层 |
| 3 | 远程本机 | `packages/dsh_remote` Noise IK + WebRTC |
| 4 | 手机操控 | `IOSPhoneScreen` + CoreDevice/XCTest（已搬入纯层） |
| 5 | 语音、桌宠、实时活动、分享扩展、Widget | gated 层对应文件 |
| 6 | 酒馆、伙伴 | `dsh_tavern` + `companion` |

## 阶段 5：持久化与体验打磨

- 会话/审批本地持久化（对齐 dsh-go 的 SQLite）
- iSH guest 安装（`GuestRootfsInstaller`，需切 Darwin 版 Glibc 兼容）
- 错误恢复与 SafeMode（已搬入 `EngineRuntime` 逻辑）
- 性能：冷启动、轨迹渲染、折痕过渡动画

## 时间线（粗估，按代码规模）

| 阶段 | 量级 | 说明 |
|---|---|---|
| 1（已完成） | — | 骨架 + 迁移 |
| 2 | 1-2 天 | 需下载 NodeMobile + runtime.zip、clang 编译原生 framework |
| 3 | 1-2 周 | 真机不可替代 |
| 4 | 3-6 人月 | 48k 协议移植 + gated 层启用 |
| 5 | 持续 | — |

## 风险与对策

| 风险 | 对策 |
|---|---|
| 本机无 Flutter SDK | 已用纯 Swift 兼容层消除依赖；全量原生层可编译 |
| 折叠形态状态连续性 | 真机验证，模拟器只验形状 |
| AGPL 合规 | `NOTICE.md`；换品牌/素材；标注原作者 |
| 引擎版本漂移 | 对齐 `runtime/locks/versions.json` 的 pin |
| 兼容层方法签名漂移 | 通道 E2E 测试验证注册/调用；`docs/CHANNELS.md` 与源码对照 |
