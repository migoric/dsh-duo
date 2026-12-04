import Foundation

// MARK: - 酒馆模型（对齐 dsh_tavern TavernCharacter / TavernMessage 的核心字段）

struct TavernCharacter: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var description: String = ""
    var firstMes: String = ""
    var alternateGreetings: [String] = []
    var creator: String = ""
    var tags: [String] = []
    var avatarPath: String?
    var importedAt: Date = Date()

    var greetings: [String] { ([firstMes] + alternateGreetings).filter { !$0.isEmpty } }

    /// 解析标准 SillyTavern V3 角色卡（JSON，data 段）。
    static func fromV3(_ data: Data) -> TavernCharacter? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let d = (root["data"] as? [String: Any]) ?? root
        guard let name = d["name"] as? String, !name.isEmpty else { return nil }
        return TavernCharacter(
            id: UUID().uuidString,
            name: name,
            description: d["description"] as? String ?? "",
            firstMes: d["first_mes"] as? String ?? "",
            alternateGreetings: d["alternate_greetings"] as? [String] ?? [],
            creator: d["creator"] as? String ?? "",
            tags: d["tags"] as? [String] ?? []
        )
    }
}

enum TavernRole: String, Codable { case user, character, narrator, system }

struct TavernMessage: Identifiable, Codable, Equatable {
    var id: String
    var role: TavernRole
    var speaker: String
    var text: String
    var at: Date = Date()

    init(id: String = UUID().uuidString, role: TavernRole, speaker: String, text: String, at: Date = Date()) {
        self.id = id; self.role = role; self.speaker = speaker; self.text = text; self.at = at
    }
}

struct TavernChat: Identifiable, Codable, Equatable {
    var id: String
    var characterId: String
    var title: String
    var messages: [TavernMessage] = []
    var updatedAt: Date = Date()
}

/// 酒馆本地引擎（Swift 重写核心闭环）。
/// 上游 `dsh_tavern` 是 13k+ 行 Dart + SQLite + 脚本宿主；这里落的是可用的主干：
/// 角色卡导入/存储（SillyTavern V3 JSON）+ 多会话聊天 + Chat Completions BYOK + 本地持久化。
/// 脚本/正则/变量/Live2D 等分支能力未迁移（见 docs/ROADMAP.md）。
@MainActor
final class TavernBackend: ObservableObject {
    @Published private(set) var characters: [TavernCharacter] = []
    @Published private(set) var chats: [TavernChat] = []
    @Published var apiKey: String {
        didSet { defaults.set(apiKey, forKey: "dsh.duo.tavern.key") }
    }
    @Published var model: String {
        didSet { defaults.set(model, forKey: "dsh.duo.tavern.model") }
    }
    @Published var baseURL: String {
        didSet { defaults.set(baseURL, forKey: "dsh.duo.tavern.base") }
    }
    @Published private(set) var status = "未加载"
    @Published private(set) var streaming = false

    private let defaults = UserDefaults.standard
    private let storeURL: URL
    private let session: URLSession

    init() {
        self.apiKey = defaults.string(forKey: "dsh.duo.tavern.key") ?? ""
        self.model = defaults.string(forKey: "dsh.duo.tavern.model") ?? "deepseek-chat"
        self.baseURL = defaults.string(forKey: "dsh.duo.tavern.base") ?? "https://api.deepseek.com"
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dsh-duo/tavern", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storeURL = dir.appendingPathComponent("tavern.json")
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        self.session = URLSession(configuration: cfg)
        load()
    }

    private struct Store: Codable { var characters: [TavernCharacter]; var chats: [TavernChat] }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else {
            status = "酒馆为空，导入角色卡开始"
            return
        }
        characters = store.characters
        chats = store.chats
        status = "\(characters.count) 个角色，\(chats.count) 段对话"
    }

    private func persist() {
        let store = Store(characters: characters, chats: chats)
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    // MARK: 角色卡

    /// 导入 SillyTavern V3 角色卡（JSON data 段）。PNG 卡里的 base64 注释暂不解析。
    @discardableResult
    func importCard(_ data: Data, fileName: String? = nil) -> Bool {
        guard var card = TavernCharacter.fromV3(data) else {
            status = "导入失败：不是有效的 V3 角色卡"
            return false
        }
        if let name = fileName, card.name.isEmpty { card.name = name }
        characters.append(card)
        persist()
        status = "已导入角色「\(card.name)」"
        return true
    }

    /// 手动新建角色（无卡文件也能用）。
    @discardableResult
    func createCharacter(name: String, description: String, firstMes: String) -> TavernCharacter {
        let card = TavernCharacter(id: UUID().uuidString, name: name, description: description, firstMes: firstMes)
        characters.append(card)
        persist()
        status = "已创建角色「\(name)」"
        return card
    }

    func deleteCharacter(_ id: String) {
        characters.removeAll { $0.id == id }
        chats.removeAll { $0.characterId == id }
        persist()
        status = "角色已删除"
    }

    // MARK: 会话

    @discardableResult
    func openChat(characterId: String) -> TavernChat {
        if let existing = chats.first(where: { $0.characterId == characterId }) { return existing }
        let card = characters.first { $0.id == characterId }
        var chat = TavernChat(id: UUID().uuidString, characterId: characterId, title: card?.name ?? "新对话")
        if let greeting = card?.greetings.first {
            chat.messages.append(TavernMessage(role: .character, speaker: card?.name ?? "角色", text: greeting))
        }
        chats.append(chat)
        persist()
        return chat
    }

    func deleteChat(_ id: String) {
        chats.removeAll { $0.id == id }
        persist()
    }

    // MARK: 生成（OpenAI 兼容 Chat Completions，BYOK）

    /// 以角色设定 + 历史消息为上下文，流式生成角色回复。
    func send(_ text: String, in chatId: String) async {
        guard let idx = chats.firstIndex(where: { $0.id == chatId }),
              let card = characters.first(where: { $0.id == chats[idx].characterId }) else { return }
        chats[idx].messages.append(TavernMessage(role: .user, speaker: "你", text: text))
        let replyId = UUID().uuidString
        chats[idx].messages.append(TavernMessage(id: replyId, role: .character, speaker: card.name, text: ""))
        persist()
        guard !apiKey.isEmpty else {
            setReply(chatId, replyId, "[未设置模型 API Key。请在酒馆设置里填 BYOK 密钥]")
            return
        }

        streaming = true
        status = "生成中…"
        defer { streaming = false }

        var messages: [[String: String]] = [
            ["role": "system", "content": "你是\(card.name)。\(card.description)\n请以角色身份用中文对话，保持人设。"],
        ]
        for msg in chats[idx].messages where !msg.text.isEmpty && msg.id != replyId {
            let role = msg.role == .user ? "user" : "assistant"
            messages.append(["role": role, "content": msg.text])
        }
        let url = URL(string: baseURL.hasSuffix("/") ? baseURL + "v1/chat/completions" : baseURL + "/v1/chat/completions")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": model, "messages": messages, "stream": false,
        ])

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                setReply(chatId, replyId, "[模型请求失败 HTTP \(code)]")
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                setReply(chatId, replyId, "[模型响应格式无法解析]")
                return
            }
            setReply(chatId, replyId, content)
            status = "生成完成"
        } catch {
            setReply(chatId, replyId, "[网络错误：\(error.localizedDescription)]")
        }
    }

    private func setReply(_ chatId: String, _ replyId: String, _ text: String) {
        guard let ci = chats.firstIndex(where: { $0.id == chatId }),
              let mi = chats[ci].messages.firstIndex(where: { $0.id == replyId }) else { return }
        chats[ci].messages[mi].text = text
        chats[ci].updatedAt = Date()
        persist()
    }
}
