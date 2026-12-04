import Foundation

// 验证新增模块的模型解析：用上游真实 wire 格式的 JSON 样本。
// 编译方式与 backend_e2e 一致（Foundation-only，swiftc -parse-as-library）。

@main
struct FeaturesE2E {
    static func main() throws {
        var passed = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "PASS \(name)" : "FAIL \(name)")
            if ok { passed += 1 }
        }

        // MARK: companion snapshot（对齐 dsh_client CompanionSnapshot.fromJson）
        let companionJSON = """
        {"storeId":"store-abc","revision":7,"memoryRevision":3,
         "state":{"valence":0.8,"energy":0.6,"closeness":0.42,"activity":"play","thought":"今天真开心"},
         "capabilities":{"memories":true,"automaticRecall":false},"asOf":1730000000000}
        """.data(using: .utf8)!
        let cmap = (try! JSONSerialization.jsonObject(with: companionJSON) as? [String: Any])!
        let snap = DshCompanionSnapshot.from(cmap)
        check("companion snapshot 解析", snap != nil)
        check("companion storeId", snap?.storeId == "store-abc")
        check("companion revision", snap?.revision == 7)
        check("companion valence clamp", snap?.vitals.valence == 0.8)
        check("companion activity", snap?.vitals.activity == "play")
        check("companion thought", snap?.vitals.thought == "今天真开心")
        check("companion capabilities", snap?.memoriesEnabled == true && snap?.automaticRecall == false)

        // valence 越界要 clamp 到 0–1
        let clampJSON = """
        {"storeId":"s","revision":1,"state":{"valence":1.9,"energy":-0.5}}
        """.data(using: .utf8)!
        let cmap2 = (try! JSONSerialization.jsonObject(with: clampJSON) as? [String: Any])!
        check("companion vitals clamp", DshCompanionSnapshot.from(cmap2)?.vitals.valence == 1
              && DshCompanionSnapshot.from(cmap2)?.vitals.energy == 0)

        // MARK: companion memory
        let memJSON = """
        {"id":"m1","text":"用户喜欢咖啡","kind":"preference","keywords":["咖啡"],"pinned":true}
        """.data(using: .utf8)!
        let mmap = (try! JSONSerialization.jsonObject(with: memJSON) as? [String: Any])!
        let mem = DshCompanionMemory.from(mmap)
        check("companion memory 解析", mem?.id == "m1" && mem?.kind == "preference" && mem?.pinned == true)
        check("companion memory toWrite", mem?.write["text"] as? String == "用户喜欢咖啡")

        // MARK: forum topic（Discourse TopicListItemSerializer）
        let topicJSON = """
        {"id":42,"title":"如何配置 BYOK","slug":"byok","posts_count":9,"views":120,
         "last_activity_at":"2026-12-04T01:00:00Z","last_poster":{"username":"alice"},
         "tags":[{"id":1,"name":"帮助"},{"id":2,"name":"swift"}],"unread":true}
        """.data(using: .utf8)!
        let tmap = (try! JSONSerialization.jsonObject(with: topicJSON) as? [String: Any])!
        let topic = ForumTopic.from(tmap)
        check("forum topic 解析", topic.id == 42 && topic.title == "如何配置 BYOK")
        check("forum topic author", topic.author == "alice")
        check("forum topic tags（对象数组）", topic.tags == ["帮助", "swift"])
        check("forum topic unread", topic.unread)

        // 老 Discourse 的 tags 是纯字符串数组
        let oldTopic = """
        {"id":43,"title":"旧版","tags":["a","b"]}
        """.data(using: .utf8)!
        let ot = (try! JSONSerialization.jsonObject(with: oldTopic) as? [String: Any])!
        check("forum topic tags（字符串数组）", ForumTopic.from(ot).tags == ["a", "b"])

        // MARK: forum post
        let postJSON = """
        {"id":100,"topic_id":42,"post_number":3,"username":"bob","cooked":"<p>你好</p>","like_count":5}
        """.data(using: .utf8)!
        let pmap = (try! JSONSerialization.jsonObject(with: postJSON) as? [String: Any])!
        let post = ForumPost.from(pmap)
        check("forum post 解析", post.id == 100 && post.topicId == 42 && post.username == "bob")
        check("forum post like", post.likeCount == 5)

        // MARK: tavern V3 角色卡
        let cardJSON = """
        {"spec":"chara_card_v3","data":{"name":"小肥鱼","description":"一只爱说话的鱼",
         "first_mes":"你好呀！","alternate_greetings":["今天怎么样？"],"creator":"migor","tags":["fish","friend"]}}
        """.data(using: .utf8)!
        let card = TavernCharacter.fromV3(cardJSON)
        check("tavern V3 卡导入", card?.name == "小肥鱼")
        check("tavern 描述", card?.description == "一只爱说话的鱼")
        check("tavern greetings 合并", card?.greetings == ["你好呀！", "今天怎么样？"])
        check("tavern tags", card?.tags == ["fish", "friend"])

        // 无 data 段的扁平卡也要能读
        let flatCard = """
        {"name":"扁平卡","description":"d","first_mes":"hi"}
        """.data(using: .utf8)!
        check("tavern 扁平卡兼容", TavernCharacter.fromV3(flatCard)?.name == "扁平卡")

        // 坏卡返回 nil
        check("tavern 坏卡拒绝", TavernCharacter.fromV3("not json".data(using: .utf8)!) == nil)

        print("=== \(passed)/23 PASS ===")
        if passed != 23 { exit(1) }
    }
}
