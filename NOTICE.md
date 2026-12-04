# 来源与授权声明

本项目基于 `ccch1mneyyy/dsh-Go`（https://github.com/ccch1mneyyy/dsh-Go）衍生。

## 授权义务（AGPL-3.0）

1. **同协议开源**：本项目及其衍生作品必须以 AGPL-3.0 或兼容协议开源。
2. **标注来源**：必须保留原作者 `ccch1mneyyy` 和主仓库地址署名。
3. **源码可得**：如果通过网络提供服务，必须向用户提供对应源码。
4. **标识不得沿用**：DSH Go 名称、标识、Deepy / 鲸娘形象**不在**上游授权范围内（见 `dsh-Go/ASSETS.md`）。本项目必须换名换素材。
5. **非官方声明**：本项目不是 DeepSeek 官方产品。

## 从 dsh-go 复用的内容

| 内容 | 源路径 | 处理方式 |
|---|---|---|
| Swift 原生层 | `app/ios/Runner/*.swift` | 28 个纯 Foundation 文件零改动复制；21 个 Flutter 依赖文件适配 messenger |
| Dart 协议层 | `packages/dsh_client`, `packages/dsh_remote` | 纯 Dart 包，headless engine 复用 |
| 折叠布局模式 | `DuoRemote/Sources/DuoRemoteClient/FoldLayout.swift` | 同一作者项目，模式移植并保留注释 |
| 运行时资产 | `runtime/ios`, `tooling/ios` | 构建时特化，需单独处理 |
| 文档 | `docs/official-parity.md`, `tooling/ios/CHANNEL_COVERAGE.md` | 作为能力对照与迁移清单引用 |

## 本项目名称

`dsh-duo` 是工作代号。分发前需确认不侵犯 DSH Go 标识，必要时改用独立名称与图标。
