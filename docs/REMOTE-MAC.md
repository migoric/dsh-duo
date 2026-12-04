# 用 dsh-duo 远程连接 Mac 上的官方 dsh

**结论：能，且不需要改 dsh-duo 代码。** 官方 `dsh web` 支持绑定到具体网卡 IP（局域网可达），dsh-duo 的连接层接受任意 `http(s)://host:port/?token=...`。

## 原理

1. 官方 `dsh-host-webserver` 的 `host` 配置接受本机任一具体 IPv4/IPv6 字面量。绑 `127.0.0.1` 只在本机；绑 Mac 的局域网 IP（如 `192.168.1.23`）就把同一套 HTTP/WS 服务暴露到局域网。它**拒绝** `0.0.0.0` 通配，必须写具体地址。
2. `dsh-host-authentication-token` 负责启动 URL：给根路径带上 launch token query，访问后换发 Cookie（303 + `Set-Cookie`）；API 客户端用同一个 token 走 `/connect` 换独立凭据，`/api/remote.mux` 承载实时流。
3. dsh-duo 的 `DshProtocol.parseLaunchURL` 从整行文本里正则取出 `http(s)://...?token=...`，用它的 authority 作为 base URL——没有硬编码 host。所以远程 Mac 和本机引擎走的是同一条代码路径。

## Mac 端步骤

1. 查 Mac 的局域网 IP：
   ```bash
   ipconfig getifaddr en0    # 通常 192.168.x.x
   ```

2. 让 dsh web 绑到该 IP。查看官方生成配置找到 webserver 段：
   ```bash
   dsh --profile web --dump-config | grep -A6 'host-webserver'
   ```
   把 `config.host` 从 `127.0.0.1` 改成你的局域网 IP（如 `192.168.1.23`），端口保持默认或用 `--port` 指定。这是 profile 的 `cordis.patch.yml` 覆盖层，具体字段位置以 `--dump-config-schema` 为准。

3. 启动（任选其一）：
   ```bash
   dsh web --port 3080
   # 官方桌面：设置里打开 Browser access + local-network access
   ```

4. 启动后终端会打印带 token 的 launch URL（官方叫 `webserver/entry-url`），形如：
   ```
   http://192.168.1.23:3080/?token=xxxxx
   ```
   复制**整行**。

## iPhone Duo 端步骤

1. 打开 dsh-duo → 点「连接…」
2. 粘贴整行 launch URL（含 token）
3. 连接。之后会话、消息、流式回复、审批、轨迹都是真实数据，走的就是 Mac 上的引擎。

## 安全边界

- **只在可信局域网用**。官方默认 HTTP（明文），要跨网络必须配 `tls` 证书（`packages/host/webserver` 支持 certFile/keyFile，不自带证书、不自动续期）。
- token 等价于一次性登录凭据，别转发；启动 URL 里的 token 会换发长期 Cookie。
- 官方 token 插件限制：一个浏览器对同一 hostname 最多签 17 个 authority；同一个 API Peer 只允许一条 `/api/remote.mux` 连接。
- 若把 host 绑到非回环地址又想本地访问，记得本机也用该 IP（或另开一个回环实例）。

## 与本机引擎的关系

两条路共用 `DshProtocol` / `LiveBackend`：

- **远程**：连 Mac/NAS 上的 dsh web → 算力、工具、文件系统都在 Mac，iPhone 是双屏控制端。
- **本机**：iPhone 自己跑 NodeMobile → 不依赖 Mac 常开。

所以不需要为"远程"单独维护一套协议代码；这也是之前否决"删掉远程客户端"建议的原因。
