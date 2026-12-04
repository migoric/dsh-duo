import Foundation

// MARK: - 伙伴模型（对齐 dsh_client DshCompanionSnapshot / DshCompanionMemory）

struct DshCompanionVitals: Equatable {
    var valence: Double = 0.25
    var energy: Double = 0.75
    var closeness: Double = 0
    var activity: String = "idle"
    var thought: String?

    static func from(_ m: [String: Any]) -> DshCompanionVitals {
        func unit(_ k: String, _ fallback: Double) -> Double {
            let v = (m[k] as? NSNumber)?.doubleValue ?? fallback
            return min(1, max(0, v))
        }
        return DshCompanionVitals(
            valence: unit("valence", 0.25),
            energy: unit("energy", 0.75),
            closeness: unit("closeness", 0),
            activity: m["activity"] as? String ?? "idle",
            thought: m["thought"] as? String
        )
    }
}

struct DshCompanionSnapshot: Equatable {
    var storeId: String
    var revision: Int
    var memoryRevision: Int = 0
    var vitals: DshCompanionVitals
    var memoriesEnabled: Bool = false
    var automaticRecall: Bool = false

    static func from(_ m: [String: Any]) -> DshCompanionSnapshot? {
        guard let storeId = m["storeId"] as? String,
              let revision = (m["revision"] as? NSNumber)?.intValue else { return nil }
        let caps = m["capabilities"] as? [String: Any] ?? [:]
        return DshCompanionSnapshot(
            storeId: storeId,
            revision: revision,
            memoryRevision: (m["memoryRevision"] as? NSNumber)?.intValue ?? 0,
            vitals: DshCompanionVitals.from(m["state"] as? [String: Any] ?? [:]),
            memoriesEnabled: caps["memories"] as? Bool ?? false,
            automaticRecall: caps["automaticRecall"] as? Bool ?? false
        )
    }
}

struct DshCompanionMemory: Identifiable, Equatable {
    var id: String
    var text: String
    var kind: String = "fact"
    var keywords: [String] = []
    var pinned: Bool = false

    static func from(_ m: [String: Any]) -> DshCompanionMemory? {
        guard let id = m["id"] as? String, let text = m["text"] as? String else { return nil }
        return DshCompanionMemory(
            id: id, text: text,
            kind: m["kind"] as? String ?? "fact",
            keywords: m["keywords"] as? [String] ?? [],
            pinned: m["pinned"] as? Bool ?? false
        )
    }

    /// 对齐上游 DshCompanionMemory.toWrite()：服务端拥有时间戳。
    var write: [String: Any] {
        [
            "id": id, "kind": kind, "text": text,
            "keywords": keywords, "pinned": pinned,
            "source": ["kind": "manual"],
        ]
    }
}

/// 伙伴页后端。走 `/dsh-go/v1/companion/*`，只在 dsh-go 主机（本机引擎 / 远程 Mac 的 dsh web）上存在；
/// 官方 harness 没有这些端点，调用会得到 404 —— UI 据此显示"主机不支持伙伴"。
@MainActor
final class CompanionBackend: ObservableObject {
    @Published private(set) var snapshot: DshCompanionSnapshot?
    @Published private(set) var memories: [DshCompanionMemory] = []
    @Published private(set) var status = "未加载"
    @Published private(set) var supported = true

    private let connection: DshConnection
    init(connection: DshConnection) { self.connection = connection }

    private let base = "/dsh-go/v1/companion"

    /// GET /dsh-go/v1/companion → snapshot；404 表示主机不带 dsh-go 伙伴插件。
    func refresh() async {
        do {
            let resp = try await connection.rest("GET", base)
            if resp.status == 404 {
                supported = false
                status = "主机不支持伙伴（需要 dsh-go）"
                return
            }
            supported = true
            guard resp.status == 200 else {
                status = "读取失败：HTTP \(resp.status) \(resp.errorCode ?? "")"
                return
            }
            snapshot = DshCompanionSnapshot.from(resp.map)
            await loadMemories()
            status = snapshot == nil ? "主机未启用伙伴" : "已同步"
        } catch {
            status = "读取失败：\(error.localizedDescription)"
        }
    }

    /// POST /dsh-go/v1/companion/events { storeId, expectedRevision, type }。
    /// type 对齐上游：visit / snack / play / rest / talk 等。
    func sendEvent(_ type: String) async {
        guard let read = snapshot else { return }
        do {
            let resp = try await connection.rest("POST", "\(base)/events", body: [
                "storeId": read.storeId,
                "expectedRevision": read.revision,
                "type": type,
            ])
            guard resp.status == 200 else {
                status = "互动失败：HTTP \(resp.status) \(resp.errorCode ?? "")"
                return
            }
            snapshot = DshCompanionSnapshot.from(resp.map) ?? snapshot
            status = "已互动：\(type)"
        } catch {
            status = "互动失败：\(error.localizedDescription)"
        }
    }

    /// GET /dsh-go/v1/companion/memories。
    func loadMemories() async {
        do {
            let resp = try await connection.rest("GET", "\(base)/memories")
            guard resp.status == 200 else { return }
            let root = resp.map
            let list = (root["memories"] as? [Any]) ?? (root["items"] as? [Any]) ?? []
            memories = list.compactMap { ($0 as? [String: Any]).flatMap(DshCompanionMemory.from) }
        } catch { /* 记忆读取失败不阻断主状态 */ }
    }

    /// POST /dsh-go/v1/companion/memories（新增/替换），返回新 revision。
    func saveMemory(_ memory: DshCompanionMemory) async {
        guard let read = snapshot else { return }
        do {
            let resp = try await connection.rest("POST", "\(base)/memories", body: [
                "storeId": read.storeId,
                "expectedRevision": read.revision,
                "memory": memory.write,
            ])
            guard resp.status == 200 else {
                status = "保存记忆失败：HTTP \(resp.status) \(resp.errorCode ?? "")"
                return
            }
            if let rev = (resp.map["revision"] as? NSNumber)?.intValue {
                var next = read; next.revision = rev; snapshot = next
            }
            await loadMemories()
            status = "记忆已保存"
        } catch {
            status = "保存记忆失败：\(error.localizedDescription)"
        }
    }

    /// POST /dsh-go/v1/companion/memories/delete。
    func deleteMemory(_ id: String) async {
        guard let read = snapshot else { return }
        do {
            let resp = try await connection.rest("POST", "\(base)/memories/delete", body: [
                "storeId": read.storeId,
                "expectedRevision": read.revision,
                "id": id,
            ])
            guard resp.status == 200 else {
                status = "删除记忆失败：HTTP \(resp.status)"
                return
            }
            if let rev = (resp.map["revision"] as? NSNumber)?.intValue {
                var next = read; next.revision = rev; snapshot = next
            }
            await loadMemories()
            status = "记忆已删除"
        } catch {
            status = "删除记忆失败：\(error.localizedDescription)"
        }
    }
}
