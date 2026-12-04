# dsh-duo

面向 **iPhone Duo** 的原生 Swift DSH 客户端。用双屏/折叠形态承载"Agent 执行 vs 人监督"的交互，直连 dsh web 的 HTTP/WebSocket 协议——**聊天、会话、审批、轨迹全部是真实数据，不是假数据**。

> 状态：**真实后端 + 本机引擎 + 扩展模块（伙伴/论坛/酒馆/原生能力）全部接入**。76 个 Swift 文件构建 `BUILD SUCCEEDED`；协议后端 E2E 15/15、通道层 3/3、新模块模型 23/23、伙伴真实 HTTP 10/10 全部通过。真机三姿态仍待 iPhone Duo 验证。

iPhone Duo 模拟器实测（2026-12-04）：

| 验证项 | 结果 |
|---|---|
| 引擎嵌入 | 6/6 文件校验通过（DshNodeHost / NodeMobile / DshFlock / DshRequireBuiltin / runtime.zip / loader） |
| 一键链路 | `engine=installing → running`，App 显示「已连接」 |
| 真实引擎 RPC | token 登录 303 + cookie；`session/list` → `ok:true`；`session/create` → 返回 `sessionId` |
| 原生通道 | 启动日志确认 **27 MethodChannel + 9 EventChannel**，无需 Flutter SDK |
| 构建 | `BUILD SUCCEEDED`，app 147 MB |

## 已经能用的功能

| 能力 | 实现 | 验证 |
|---|---|---|
| 连接 dsh 主机 | launch token 登录换 cookie（303 + Set-Cookie），绑定 authority | ✅ E2E |
| 会话列表 | `session/list`，过滤 subagent，按 updatedAt 排序 | ✅ E2E 2 会话 |
| 切换/新建会话 | `session/follow` 逻辑流 + `session/create` | ✅ |
| 对话 | `session/prompt` 发送；follow 流实时映射 user/assistant 消息与流式 chunk | ✅ E2E 消息 + 片段 |
| 引擎轨迹 | `tool/call` / `tool/result` / `turn/*` → 时间线 | ✅ E2E |
| 审批 | `$events` waterfall `approval/request` → 审批卡；`$events/result` 回答 allow/reject | ✅ E2E |
| 取消生成 | `session/cancel` | ✅ |
| 断线重连 | mux 自动重连 + 退避（cookie 30 天内复用） | 代码就位 |
| 本机引擎 | NodeMobile 同进程启动 | ✅ 纯 Swift EngineService + 二进制 embed |
| 远程 Mac dsh web | 任意 `http(s)://host:port/?token=...`，局域网/远程 | ✅ 见 [`docs/REMOTE-MAC.md`](docs/REMOTE-MAC.md) |
| 伙伴 | `/dsh-go/v1/companion` snapshot/events/memories | ✅ 真实 HTTP E2E 10/10 |
| 论坛 | 自托管 Discourse REST（主题/搜索/回复/点赞），BYOK User API Key | ✅ 模型 E2E |
| 酒馆 | 本地引擎：V3 角色卡 + 多会话 + Chat Completions BYOK | ✅ 模型 E2E |
| 原生能力 | 27 通道真实调用面板（文件/媒体/语音/触感/诊断…） | ✅ 通道 E2E |

**扩展模块边界**：伙伴需要 dsh-go 主机（本机引擎或远程 Mac 的 dsh-Go），官方 harness 没有 `/dsh-go/v1/*` 端点会如实提示；论坛对接 Discourse 而非 dsh 后端；酒馆是 Swift 重写的核心闭环（角色卡/会话/生成），**未迁移**上游的角色脚本、正则替换、变量、世界书、Live2D。

**关键**：协议层（`DshProtocol.swift`）是纯 Swift `URLSession` 实现——HTTP JSON RPC + WebSocket mux，**不依赖 Flutter/Dart SDK**。之前那版空壳（FixtureBackend 假数据）已被 `LiveBackend` 完全替换。

## 设计要点（官方 Duo API）

- `ArrangementView` 自动排主/次视图，不手写 frame；三姿态来自 `DeviceHinge.Status`（`.closed` / `.partiallyOpen` / `.fullyOpen`）
- **监督模式**：半折时上半屏看轨迹、下半屏批审批——单屏做不到的核心体验
- 铰链角度只驱动轨迹密度，不驱动布局（遵循 Apple "Don't use hinge updates for layout"）
- `reservedRegions(kind: .division, options: [.includeInactive])` 决定审批卡是否推离折痕
- `toolbarVerticalBehavior` + `visibilityPriority` + `ToolbarOverflowMenu`，图标标题齐全

详见 [`docs/DUO-DESIGN.md`](docs/DUO-DESIGN.md)。

## 快速开始

```bash
cd /Users/migor/Documents/development/software/dsh-duo

# 增删 Swift 文件后重新生成工程（DshDuoNative 组自动扫描）
python3 Scripts/gen-xcodeproj.py

# 编译（模拟器）
./Scripts/build.sh
# 或
xcodebuild -project dsh-duo.xcodeproj -scheme dsh-duo \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build

# 端到端验证协议层（启动 mock dsh web，跑真实 Swift 代码）
./Scripts/test-e2e.sh
```

用 Xcode 打开 `dsh-duo.xcodeproj` 直接 Run。首次启动会弹连接面板——粘贴 `dsh web` 打印的那一行（含 token），例如：

```
dsh web: http://127.0.0.1:3080/?token=abc123
```

launchText 会存到 UserDefaults，之后自动重连。模拟器不报 hinge，用环境变量强制姿态：

```
DSH_DUO_POSE=partiallyOpen    # closed | partiallyOpen | fullyOpen
```

在 Xcode Scheme → Run → Arguments → Environment Variables 里加。

## 架构

```
SwiftUI UI  →  LiveBackend  →  DshConnection  →  dsh web (HTTP / WS)
                │                  │
           UI 模型映射        token 登录 / cookie / RPC / mux
                              纯 Swift，零 Flutter 依赖

DshDuoNative/   28 个从 dsh-go 搬入的原生 Swift 文件（手机操控/桌宠/系统工具）
DshDuoNativeGated/ 24 个 Flutter/Glibc 依赖文件（源码就位，待接 SDK 启用）
Vendor/Dart/    92.7 万行 Dart 源码（dsh_client / dsh_remote / app/lib 等）
```

UI 与后端通过 `DshBackend` 协议解耦。详见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)。

## 本机引擎的说明（诚实交代）

dsh 的"本机引擎"是在手机上同进程跑 NodeMobile（`dsh web`）。原生 Swift 代码（`EngineService.swift`、`EngineRuntime.swift` 等）和插件通道（`FlutterCompat.swift` 纯 Swift 实现）都已编入 target，**不依赖 Flutter/Dart SDK**：

- ✅ **远程模式完全可用**：连任意一台跑着 `dsh web` 的机器（Mac / PC / NAS），聊天+审批+轨迹+会话都是真实数据
- ✅ **本机模式产物已嵌入**：上游 `tooling/ios/prepare-engine.sh` 已生成 NodeMobile + runtime.zip；构建时 `Scripts/embed-engine.sh` 自动编译并嵌入 DshNodeHost / DshFlock / DshRequireBuiltin / DshGuest / DshGuestBridge。用 `Scripts/verify-engine.sh` 校验产物（6/6 OK）。面板里点「启动并连接本机引擎」即可 install → start → 连接本地 `dsh web`；诊断开关 `DSH_DUO_AUTOSTART_ENGINE=1` 可自动跑通同一链路。见 [`docs/ROADMAP.md`](docs/ROADMAP.md) 阶段 2
- ⚠️ **真机必须装"带引擎的新包"**：模拟器编排的 `build.sh` 只编模拟器；物理 iPhone 上若显示"引擎产物：未嵌入 / notInstalled"，说明是旧包，需重新用 Xcode 构建安装。本机 Xcode 目前未登录 `6Z56UQ4ZJN` 账号，物理机签名构建会报 `No Accounts`。完整步骤见 [`docs/DEVICE-INSTALL.md`](docs/DEVICE-INSTALL.md)

模拟器已验证：`engine=running` + `connected` + `session/list/create` 真实数据；**物理真机三姿态手感待你本人确认**。不在局域网时，本机引擎不依赖网络可直接用；远程连 Mac 见 [`docs/REMOTE-MAC.md`](docs/REMOTE-MAC.md)。对你自己用的场景，`dsh web` 跑在一台常开的机器上、iPhone Duo 通过局域网连它，是最省电也最稳的配置。

## 目录

```
Sources/
  DshDuoCore/       数据模型
  DshDuoApp/        SwiftUI UI + 官方 Duo 布局
  DshDuoBridge/     DshBackend 协议 + LiveBackend（真实）+ DshProtocol（纯 Swift 协议层）
  DshDuoNative/     28 个从 dsh-go 搬入的可编译 Swift 文件
  DshDuoNativeGated/ 24 个 Flutter/Glibc 依赖文件
Vendor/Dart/        92.7 万行 Dart 源码
docs/
  ARCHITECTURE.md / MIGRATION.md / DUO-DESIGN.md / ROADMAP.md / CHANNELS.md
Scripts/
  gen-xcodeproj.py / build.sh / test-e2e.sh / mock_dsh_server.py
Tests/
  protocol_e2e.swift / backend_e2e.swift
```

## 授权

基于 `ccch1mneyyy/dsh-Go`（AGPL-3.0）衍生。使用前请阅读 [`NOTICE.md`](NOTICE.md) 的授权义务，特别是标识替换要求。
