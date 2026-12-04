import Foundation

// MARK: - dsh web wire protocol (纯 Swift 实现，零 Flutter 依赖)
//
// 对应 dsh-go: packages/dsh_client/lib/src/{connection,carrier,rpc,mux,models}.dart
// 实测 wire（0.2.x）：
//   登录:   GET /?token=<launch> → 303 + Set-Cookie: dsh-auth-...=v1...; Max-Age=...
//   RPC:    POST /api/<ns>/<method>
//           {"type":"client-request","rpcId":"<uuid>","method":"...","payload":{"args":{...}}}
//           ← {"type":"server-response","rpcId":"...","result":{"ok":true,"value":...}}
//   复用连接（mux）: WS /api/remote.mux，首帧必须开 $events，收到 ready 才算一代
//           → {"type":"open","streamId":"<uuid>","endpoint":"...","payload":{"args":{...}}}
//           ← {"type":"item","streamId":"...","value":...} / end / error

nonisolated enum DshWire {
    static func uuid() -> String { UUID().uuidString.lowercased() }

    /// `dsh web: http://127.0.0.1:3080/?token=...` 整行或裸 URL
    static func parseLaunchURL(_ text: String) -> (base: URL, token: String)? {
        guard let range = text.range(of: #"https?://\S+"#, options: .regularExpression) else { return nil }
        guard var comps = URLComponents(string: String(text[range])) else { return nil }
        let token = comps.queryItems?.first(where: { $0.name == "token" })?.value
        guard let token, !token.isEmpty else { return nil }
        comps.query = nil
        comps.fragment = nil
        guard let base = comps.url else { return nil }
        return (base, token)
    }

    static func url(_ base: URL, _ path: String, query: [String: String]? = nil) -> URL {
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        comps.path = path.isEmpty ? "/" : path
        if let query { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return comps.url!
    }

    static func string(_ v: Any?, _ key: String) -> String? { (v as? [String: Any])?[key] as? String }
    static func bool(_ v: Any?, _ key: String) -> Bool { (v as? [String: Any])?[key] as? Bool ?? false }
    static func int(_ v: Any?, _ key: String) -> Int? {
        guard let n = (v as? [String: Any])?[key] else { return nil }
        if let i = n as? Int { return i }
        if let d = n as? Double { return Int(d) }
        if let s = n as? String { return Int(s) }
        return nil
    }
    static func ms(_ v: Any?, _ key: String) -> Date? {
        guard let n = int(v, key) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(n) / 1000)
    }
    static func map(_ v: Any?) -> [String: Any]? { v as? [String: Any] }
    static func array(_ v: Any?) -> [Any]? { v as? [Any] }

    /// Message.content 里所有 TextPart.text 拼起来（reasoning 单独排除）
    static func messageText(_ message: Any?) -> String {
        guard let m = map(message), let parts = array(m["content"]) else { return "" }
        var out = ""
        for p in parts {
            guard let pm = map(p) else { continue }
            let kind = pm["type"] as? String ?? ""
            if kind == "text" || kind == "output_text", let t = pm["text"] as? String {
                out += t
            } else if kind == "input_text", let t = pm["text"] as? String {
                out += t
            }
        }
        return out
    }
}

// MARK: - 错误

enum DshError: LocalizedError {
    case notConnected
    case login(String)
    case http(Int, String)
    case rpc(code: String, message: String)
    case protocolError(String)
    case transport(String)
    case unauthorized

    var errorDescription: String? {
        switch self {
        case .notConnected: return "未连接到 dsh 主机"
        case .login(let m): return "登录失败：\(m)"
        case .http(let c, let m): return "HTTP \(c)：\(m)"
        case .rpc(let c, let m): return "[\(c)] \(m)"
        case .protocolError(let m): return "协议错误：\(m)"
        case .transport(let m): return "网络错误：\(m)"
        case .unauthorized: return "会话已失效，请重新连接"
        }
    }
}

// MARK: - 连接状态

enum DshConnState: String {
    case idle, connecting, connected, reconnecting, unauthorized, closed
}

// MARK: - DshConnection
// 负责登录、cookie、HTTP RPC、WebSocket mux。所有回调切回主线程。

@MainActor
final class DshConnection: NSObject, ObservableObject {
    @Published private(set) var state: DshConnState = .idle
    @Published var statusText = "未连接"
    @Published private(set) var hostHome = ""

    private var base: URL?
    private var token: String?
    private var cookieName = ""
    private var cookieValue = ""
    private var authority = ""

    private var session: URLSession!
    private var wsTask: URLSessionWebSocketTask?
    private var rpcId: Int = 0

    /// streamId → 回调；$events 用固定 key
    private var streams: [String: (Any?) -> Void] = [:]
    private var streamEnds: [String: () -> Void] = [:]
    private(set) var clientId = ""

    private var reconnectWork: Task<Void, Never>?
    private var closed = false
    private var pingTimer: Timer?

    /// 收到主机事件（会话增删、审批 waterfall、取消）时回调
    var onHostFrame: ((String, [String: Any]) -> Void)?

    // MARK: 生命周期

    func connect(launchText: String) async throws {
        guard let parsed = DshWire.parseLaunchURL(launchText) else {
            throw DshError.login("无法解析启动 URL，需要形如 http://host:port/?token=...")
        }
        closed = false
        base = parsed.base
        token = parsed.token
        authority = parsed.base.host.map { "\($0):\(parsed.base.port ?? ($0 == "https" ? 443 : 80))" } ?? ""

        // scheme 判断：URL.host 不含 scheme，这里用原 URL 的 scheme
        let scheme = parsed.base.scheme ?? "http"
        authority = "\(parsed.base.host ?? ""):\(parsed.base.port ?? (scheme == "https" ? 443 : 80))"

        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = nil // 自己管 cookie，绑定到 authority
        cfg.timeoutIntervalForRequest = 30
        cfg.urlCache = nil
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)

        state = .connecting
        statusText = "登录中…"
        try await login()
        try await openMux()
    }

    func disconnect() {
        closed = true
        reconnectWork?.cancel(); reconnectWork = nil
        pingTimer?.invalidate(); pingTimer = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        streams.removeAll(); streamEnds.removeAll()
        clientId = ""
        state = .closed
        statusText = "已断开"
    }

    private func login() async throws {
        guard let base, let token else { throw DshError.notConnected }
        var req = URLRequest(url: DshWire.url(base, "/", query: ["token": token]))
        req.httpMethod = "GET"
        req.setValue(authority, forHTTPHeaderField: "Host")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        // 用 delegate 收集 303，不自动跟随
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DshError.login("无响应") }
        if http.statusCode == 401 { throw DshError.login("token 无效或已过期（可能来自另一个 dsh 进程）") }
        guard http.statusCode == 303 || http.statusCode == 302 else {
            throw DshError.login("意外的 HTTP \(http.statusCode)")
        }
        guard let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
              let name = setCookie.split(separator: "=").first.map(String.init),
              name.hasPrefix("dsh-auth-"),
              let value = setCookie.split(separator: ";").first?.split(separator: "=", maxSplits: 1).last.map(String.init)
        else { throw DshError.login("响应没有 dsh-auth cookie") }
        cookieName = name
        cookieValue = value
        statusText = "已登录，连接中…"
    }

    private var cookieHeader: String { "\(cookieName)=\(cookieValue)" }

    // MARK: 通用 HTTP REST（dsh-go 的 /dsh-go/v1/* 端点，不带 RPC envelope）

    /// 对已登录主机的原始 HTTP 请求。companion 等 dsh-go 专属端点用这套，
    /// 与 `/api/<endpoint>` 的 client-request envelope 是不同的协议面。
    func rest(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> DshRestResponse {
        guard let base, !cookieValue.isEmpty else { throw DshError.notConnected }
        var req = URLRequest(url: DshWire.url(base, path))
        req.httpMethod = method
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(authority, forHTTPHeaderField: "Host")
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DshError.transport("无响应") }
        if http.statusCode == 401 {
            state = .unauthorized
            throw DshError.unauthorized
        }
        return DshRestResponse(status: http.statusCode, data: data)
    }

    // MARK: HTTP RPC

    func call(_ endpoint: String, _ args: [String: Any] = [:]) async throws -> Any? {
        guard let base, !cookieValue.isEmpty else { throw DshError.notConnected }
        rpcId += 1
        let id = "\(rpcId)-\(DshWire.uuid())"
        let envelope: [String: Any] = [
            "type": "client-request",
            "rpcId": id,
            "method": endpoint,
            "payload": ["args": args],
        ]
        var req = URLRequest(url: DshWire.url(base, "/api/\(endpoint)"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(authority, forHTTPHeaderField: "Host")
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: envelope)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DshError.transport("无响应") }
        if http.statusCode == 401 {
            state = .unauthorized
            throw DshError.unauthorized
        }
        guard http.statusCode == 200 else { throw DshError.http(http.statusCode, endpoint) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = DshWire.map(json["result"]) else {
            throw DshError.protocolError("\(endpoint): 响应缺少 result")
        }
        if DshWire.bool(result, "ok") { return result["value"] }
        let err = DshWire.map(result["error"]) ?? [:]
        throw DshError.rpc(
            code: err["code"] as? String ?? "unknown",
            message: err["message"] as? String ?? "调用失败"
        )
    }

    // MARK: WebSocket mux

    private func openMux() async throws {
        guard let base else { throw DshError.notConnected }
        var comps = URLComponents(url: DshWire.url(base, "/api/remote.mux"), resolvingAgainstBaseURL: false)!
        comps.scheme = (base.scheme == "https") ? "wss" : "ws"
        guard let wsURL = comps.url else { throw DshError.protocolError("WS URL 构造失败") }

        var req = URLRequest(url: wsURL)
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        req.setValue(authority, forHTTPHeaderField: "Host")
        let task = session.webSocketTask(with: req)
        wsTask = task
        task.resume()
        state = .connected
        statusText = "已连接"
        receiveLoop()
        startPing()

        // 第一个逻辑流必须开 $events，等 ready
        _ = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let streamId = "$events"
            streams[streamId] = { value in
                let frame = DshWire.map(value) ?? [:]
                if (frame["type"] as? String) == "ready" {
                    self.clientId = frame["clientId"] as? String ?? ""
                    self.hostHome = DshWire.string(frame["host"], "home") ?? ""
                    cont.resume()
                }
                self.onHostFrame?(frame["type"] as? String ?? "", frame)
            }
            self.sendFrame([
                "type": "open", "streamId": streamId, "endpoint": "$events",
                "payload": ["args": [:]],
            ])
        }
    }

    private func receiveLoop() {
        wsTask?.receive { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                guard !self.closed else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message,
                       let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                        self.handleFrame(json)
                    }
                    self.receiveLoop()
                case .failure(let error):
                    self.onSocketClosed(error.localizedDescription)
                }
            }
        }
    }

    private nonisolated func handleFrame(_ frame: [String: Any]) {
        Task { @MainActor in
            guard let type = frame["type"] as? String else { return }
            guard let sid = frame["streamId"] as? String else { return }
            switch type {
            case "item":
                self.streams[sid]?(frame["value"])
            case "end":
                self.streamEnds[sid]?()
                self.streams.removeValue(forKey: sid)
                self.streamEnds.removeValue(forKey: sid)
            case "error":
                let err = DshWire.map(frame["error"]) ?? [:]
                self.statusText = "流错误：\(err["message"] as? String ?? "unknown")"
                self.streamEnds[sid]?()
                self.streams.removeValue(forKey: sid)
            default:
                break
            }
        }
    }

    /// 打开一个逻辑流。onItem 在主线程回调；返回 streamId 用于 cancel。
    @discardableResult
    func openStream(_ endpoint: String, _ args: [String: Any], onItem: @escaping (Any?) -> Void, onEnd: (() -> Void)? = nil) -> String {
        let sid = DshWire.uuid()
        streams[sid] = onItem
        streamEnds[sid] = onEnd ?? {}
        sendFrame([
            "type": "open", "streamId": sid, "endpoint": endpoint,
            "payload": ["args": args],
        ])
        return sid
    }

    func cancelStream(_ sid: String) {
        sendFrame(["type": "cancel", "streamId": sid])
        streams.removeValue(forKey: sid)
        streamEnds.removeValue(forKey: sid)
    }

    private func sendFrame(_ frame: [String: Any]) {
        guard let task = wsTask,
              let data = try? JSONSerialization.data(withJSONObject: frame),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] error in
            if let error {
                Task { @MainActor in self?.statusText = "发送失败：\(error.localizedDescription)" }
            }
        }
    }

    private func startPing() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.wsTask?.sendPing { error in
                    if error != nil {
                        Task { @MainActor in self.wsTask?.cancel(with: .abnormalClosure, reason: nil) }
                    }
                }
            }
        }
    }

    private func onSocketClosed(_ reason: String) {
        guard !closed else { return }
        wsTask = nil
        pingTimer?.invalidate()
        statusText = "连接中断：\(reason)，重连中…"
        state = .reconnecting
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectWork?.cancel()
        reconnectWork = Task { [weak self] in
            guard let self else { return }
            let caps: [Double] = [0.5, 1, 2, 4, 8, 10]
            for i in 0..<caps.count {
                try? await Task.sleep(nanoseconds: UInt64(caps[i] * 1_000_000_000))
                if self.closed { return }
                do {
                    // cookie 在 30 天内仍有效，直接用它重连，不重新登录
                    try await self.openMux()
                    self.statusText = "已重连"
                    return
                } catch {
                    self.statusText = "重连失败：\(error.localizedDescription)"
                }
            }
            self.state = .closed
            self.statusText = "重连失败，请手动重新连接"
        }
    }
}

// MARK: - URLSessionTaskDelegate：阻止自动跟随 303
extension DshConnection: URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
