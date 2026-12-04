import Foundation

// MARK: - 论坛模型（对齐 Discourse 的 TopicListItemSerializer / PostSerializer）

struct ForumTopic: Identifiable, Equatable {
    var id: Int
    var title: String
    var slug: String
    var postsCount: Int
    var views: Int
    var lastActivity: String
    var author: String
    var category: String
    var tags: [String]
    var unread: Bool

    static func from(_ m: [String: Any]) -> ForumTopic {
        let author = (m["last_poster"] as? [String: Any])?["username"] as? String
            ?? m["author_username"] as? String ?? ""
        let tags: [String] = (m["tags"] as? [Any])?.compactMap { t in
            if let s = t as? String { return s }
            if let d = t as? [String: Any] { return d["name"] as? String }
            return nil
        } ?? []
        return ForumTopic(
            id: (m["id"] as? NSNumber)?.intValue ?? 0,
            title: m["title"] as? String ?? "",
            slug: m["slug"] as? String ?? "",
            postsCount: (m["posts_count"] as? NSNumber)?.intValue ?? 0,
            views: (m["views"] as? NSNumber)?.intValue ?? 0,
            lastActivity: m["last_activity_at"] as? String ?? m["bumped_at"] as? String ?? "",
            author: author,
            category: m["category"] as? String ?? "",
            tags: tags,
            unread: m["unread"] as? Bool ?? false
        )
    }
}

struct ForumPost: Identifiable, Equatable {
    var id: Int
    var topicId: Int
    var postNumber: Int
    var username: String
    var cooked: String
    var createdAt: String
    var likeCount: Int

    static func from(_ m: [String: Any]) -> ForumPost {
        ForumPost(
            id: (m["id"] as? NSNumber)?.intValue ?? 0,
            topicId: (m["topic_id"] as? NSNumber)?.intValue ?? 0,
            postNumber: (m["post_number"] as? NSNumber)?.intValue ?? 0,
            username: m["username"] as? String ?? "",
            cooked: m["cooked"] as? String ?? "",
            createdAt: m["created_at"] as? String ?? "",
            likeCount: (m["like_count"] as? NSNumber)?.intValue ?? 0
        )
    }
}

struct ForumUser: Equatable {
    var id: Int
    var username: String
    var name: String

    static func from(_ m: [String: Any]) -> ForumUser {
        ForumUser(
            id: (m["id"] as? NSNumber)?.intValue ?? 0,
            username: m["username"] as? String ?? "",
            name: m["name"] as? String ?? ""
        )
    }
}

enum ForumError: LocalizedError {
    case notConfigured, unauthorized, rejected(String), http(Int), network(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "请先设置论坛地址和 User API Key"
        case .unauthorized: return "论坛密钥无效或已撤销"
        case .rejected(let m): return m
        case .http(let c): return "论坛 HTTP \(c)"
        case .network(let m): return "网络错误：\(m)"
        }
    }
}

/// 自托管 Discourse 客户端。与 dsh 主机无关：地址 + User API Key 独立配置。
/// 地址与凭据存 UserDefaults（自己用、自签分发；如需更强保护可换 Keychain）。
@MainActor
final class ForumBackend: ObservableObject {
    @Published var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: "dsh.duo.forum.base") }
    }
    @Published var apiKey: String {
        didSet { UserDefaults.standard.set(apiKey, forKey: "dsh.duo.forum.key") }
    }
    @Published var clientId: String {
        didSet { UserDefaults.standard.set(clientId, forKey: "dsh.duo.forum.client") }
    }
    @Published private(set) var topics: [ForumTopic] = []
    @Published private(set) var posts: [ForumPost] = []
    @Published private(set) var currentUser: ForumUser?
    @Published private(set) var status = "未登录"

    private let session: URLSession

    init() {
        let defaults = UserDefaults.standard
        self.baseURL = defaults.string(forKey: "dsh.duo.forum.base") ?? "https://forum.dshtui.com"
        self.apiKey = defaults.string(forKey: "dsh.duo.forum.key") ?? ""
        self.clientId = defaults.string(forKey: "dsh.duo.forum.client") ?? ""
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: cfg)
    }

    var configured: Bool { !baseURL.isEmpty && !apiKey.isEmpty }

    private func endpoint(_ path: String, query: [String: String]? = nil) throws -> URL {
        guard var comps = URLComponents(string: baseURL) else { throw ForumError.notConfigured }
        comps.query = nil
        comps.path = comps.path.hasSuffix("/") ? comps.path + String(path.dropFirst()) : comps.path + path
        if let query { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = comps.url else { throw ForumError.notConfigured }
        return url
    }

    @discardableResult
    private func send(_ method: String, _ path: String, query: [String: String]? = nil,
                      form: [String: String]? = nil) async throws -> [String: Any] {
        guard configured else { throw ForumError.notConfigured }
        var req = URLRequest(url: try endpoint(path, query: query))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(apiKey, forHTTPHeaderField: "User-Api-Key")
        req.setValue(clientId, forHTTPHeaderField: "User-Api-Client-Id")
        if let form {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = form.map { key, value in
                "\(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)"
            }.joined(separator: "&").data(using: .utf8)
        }
        let data: Data
        let resp: URLResponse
        do { (data, resp) = try await session.data(for: req) }
        catch { throw ForumError.network(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code == 401 { throw ForumError.unauthorized }
        guard (200..<300).contains(code) else { throw ForumError.http(code) }
        if let errs = json["errors"] as? [String], let first = errs.first {
            throw ForumError.rejected(first)
        }
        return json
    }

    // MARK: 读

    /// `/latest.json` 或 `/top.json`；period 对 top 生效（daily/weekly/monthly/yearly/all）。
    func loadTopics(feed: String = "latest", period: String = "weekly", page: Int = 0) async {
        status = "加载中…"
        do {
            let path = feed == "top" ? "/top.json" : "/latest.json"
            var q = ["page": "\(page)"]
            if feed == "top" { q["period"] = period }
            let json = try await send("GET", path, query: q)
            let list = json["topic_list"] as? [String: Any] ?? [:]
            let topics = (list["topics"] as? [Any]) ?? []
            self.topics = topics.compactMap { ($0 as? [String: Any]).map(ForumTopic.from) }
            status = "已加载 \(self.topics.count) 个主题"
        } catch { status = error.localizedDescription }
    }

    func loadTopic(_ id: Int) async {
        do {
            let json = try await send("GET", "/t/\(id).json")
            let list = json["post_stream"] as? [String: Any] ?? [:]
            let posts = (list["posts"] as? [Any]) ?? []
            self.posts = posts.compactMap { ($0 as? [String: Any]).map(ForumPost.from) }
            status = "已加载 \(posts.count) 条回复"
        } catch { status = error.localizedDescription }
    }

    func search(_ query: String) async {
        guard !query.isEmpty else { return }
        status = "搜索中…"
        do {
            let json = try await send("GET", "/search.json", query: ["q": query, "order": "latest"])
            let posts = (json["posts"] as? [Any]) ?? []
            self.posts = posts.compactMap { ($0 as? [String: Any]).map(ForumPost.from) }
            status = "搜索到 \(posts.count) 条结果"
        } catch { status = error.localizedDescription }
    }

    func loadCurrentUser() async {
        do {
            let json = try await send("GET", "/session/current.json")
            let m = (json["current_user"] as? [String: Any]) ?? json
            currentUser = ForumUser.from(m)
            status = "已登录：\(currentUser?.username ?? "?")"
        } catch { status = error.localizedDescription }
    }

    // MARK: 写

    func createTopic(title: String, raw: String, categoryId: Int? = nil) async {
        do {
            var form = ["title": title, "raw": raw]
            if let categoryId { form["category"] = "\(categoryId)" }
            let json = try await send("POST", "/posts.json", form: form)
            status = json["topic_id"] == nil ? "已发布" : "已发布主题 #\(json["topic_id"]!)"
            await loadTopics()
        } catch { status = error.localizedDescription }
    }

    func reply(topicId: Int, raw: String, replyToPostNumber: Int? = nil) async {
        do {
            var form = ["topic_id": "\(topicId)", "raw": raw]
            if let replyToPostNumber { form["reply_to_post_number"] = "\(replyToPostNumber)" }
            _ = try await send("POST", "/posts.json", form: form)
            status = "回复已发布"
            await loadTopic(topicId)
        } catch { status = error.localizedDescription }
    }

    func like(postId: Int) async {
        do {
            _ = try await send("POST", "/post_actions.json", form: ["id": "\(postId)", "post_action_type_id": "2"])
            await loadCurrentUser()
        } catch { status = error.localizedDescription }
    }
}
