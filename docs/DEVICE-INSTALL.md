# 在物理 iPhone Duo 上安装带引擎的 dsh-duo

## 为什么本机引擎在真机上显示"引擎产物：未嵌入 / notInstalled"

`EngineService.isBundled` 检查两个东西：

```swift
Bundle.main.url(forResource: "runtime", withExtension: "zip", subdirectory: "dsh-runtime") != nil
&& FileManager.default.fileExists(atPath: privateFrameworksPath + "/DshNodeHost.framework/DshNodeHost")
```

只有 **Xcode 构建时执行了 `Scripts/embed-engine.sh`** 的包才会带这些文件。这个脚本是 build phase，构建时把 NodeMobile / DshNodeHost / DshFlock / DshRequireBuiltin framework 和 46 MB 的 `runtime.zip` 拷进 app。

- `Scripts/build.sh` 只编 **模拟器**（`-sdk iphonesimulator`）。
- 如果你手机上装的是很早以前、引擎产物还没准备好时的包，或手动 Copy 出来的旧 `.app`，它必然"未嵌入"，本机引擎这条路就是死的。
- 判断是否带引擎：本机引擎面板的"引擎产物"必须显示"已嵌入"，阶段不能是 `notInstalled`。

## 构建带引擎的真机包

前置：上游 `dsh-Go` 的 `tooling/ios/prepare-engine.sh` 已跑过（`app/ios/Engine/.ready` 存在）。本机已就绪。

```bash
cd /Users/migor/Documents/development/software/dsh-duo
xcodebuild -project dsh-duo.xcodeproj -scheme dsh-duo \
  -sdk iphoneos -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath .build-device \
  -allowProvisioningUpdates \
  CODE_SIGNING_ALLOWED=YES build
```

先验证不带签名能否嵌入（`CODE_SIGNING_ALLOWED=NO`），确保引擎真的进包：

```bash
xcodebuild ... CODE_SIGNING_ALLOWED=NO build
Scripts/verify-engine.sh .build-device/Build/Products/Release-iphoneos/dsh-duo.app
# 应输出 6/6 OK + "engine embedded"
```

## 当前这台 Mac 的签障碍（2026-12-04 实测）

`xcodebuild CODE_SIGNING_ALLOWED=YES` 失败：

```
error: No Accounts: Add a new account in Accounts settings.
error: No profiles for 'com.migor.dshduo' were found
```

工程配置本身是正常的：`DEVELOPMENT_TEAM = 6Z56UQ4ZJN`、`CODE_SIGN_STYLE = Automatic`、`PRODUCT_BUNDLE_IDENTIFIER = com.migor.dshduo`。问题是**这台 Mac 的 Xcode 没登录那个 Apple Developer 账号**，自动签名拿不到描述文件。

### 解法 A：在 Xcode 里登录账号后直接 Run（推荐）

1. Xcode → Settings → Accounts → 加 Apple ID（`6Z56UQ4ZJN` 对应的账号）。
2. 打开 `dsh-duo.xcodeproj`，选你的 iPhone Duo 为运行目标。
3. Signing & Capabilities 里确认 Team 选中该账号，勾上 "Automatically manage signing"。
4. ⌘R 直接跑。embed-engine.sh 会在构建阶段自动嵌入引擎，装到手机上的就是完整版。
5. 首次运行可能要在 iPhone 上信任开发者证书：设置 → 通用 → VPN与设备管理 → 信任。

### 解法 B：命令行签名 + 安装

登录账号后重跑上面的 `CODE_SIGNING_ALLOWED=YES` 构建，然后：

```bash
xcrun devicectl device install app \
  --device <你的 iPhone Duo UDID> \
  .build-device/Build/Products/Release-iphoneos/dsh-duo.app
```

设备 UDID 用 `xcrun devicectl list devices` 查。

### 解法 C：用 TestFlight / Ad Hoc 分发

如果只是想"手机上随时能用、不想每次连 Mac 重装"，需要正式签名 + 分发。这是更完整的发布流程，本仓库不含证书和描述文件。

## 验证引擎真的跑起来了

装上后打开 App → 右侧工具栏「⋯」→「本机引擎」：

- 引擎产物 = 已嵌入
- 阶段 = `running`（点"启动并连接本机引擎"后）
- 标题变成「dsh duo · 已连接」

在模拟器上这条链路已验证：`engine=running`、`connected`，`session/list` / `session/create` 返回真实数据。物理真机的三姿态手感仍需你本人确认。

## 不在局域网时怎么连

物理 iPhone 不在 Mac 的局域网时：

- **本机引擎**：完全不依赖网络，装了带引擎的包就能用，走上面的路径。
- **远程连 Mac**：Mac 必须先有从外网可达的地址。见 [`REMOTE-MAC.md`](REMOTE-MAC.md)。最干净的是 Tailscale（本机已装 1.104.7，但未登录），Mac 与 iPhone 登同一 tailnet，dsh web 绑 Tailscale IP（`100.x.y.z`），连接框填 `http://100.x.y.z:3080/?token=...`。
