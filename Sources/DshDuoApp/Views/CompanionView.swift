import SwiftUI

struct CompanionView: View {
    @ObservedObject var backend: CompanionBackend

    var body: some View {
        List {
            if !backend.supported {
                Section {
                    Text(backend.status).foregroundStyle(.secondary)
                    Text("伙伴能力由 dsh-go 引擎提供。请连接本机引擎或远程 Mac 上跑着 dsh-Go 的 dsh web；官方 harness 没有这些端点。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if let snap = backend.snapshot {
                Section("她现在") {
                    HStack(spacing: 16) {
                        VStack {
                            Text(activityEmoji(snap.vitals.activity)).font(.system(size: 44))
                            Text(snap.vitals.activity).font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Gauge(value: snap.vitals.closeness, label: { Text("亲密度") })
                            Gauge(value: snap.vitals.energy, label: { Text("活力") })
                            Gauge(value: snap.vitals.valence, label: { Text("心情") })
                        }
                    }
                    if let thought = snap.vitals.thought {
                        Text("“\(thought)”").italic().foregroundStyle(.secondary)
                    }
                    Text("store \(snap.storeId) · rev \(snap.revision)").font(.caption2).foregroundStyle(.tertiary)
                }

                Section("互动") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 10) {
                        ForEach(["visit", "snack", "play", "rest", "talk"], id: \.self) { type in
                            Button(typeLabel(type)) { Task { await backend.sendEvent(type) } }
                                .buttonStyle(.bordered)
                        }
                    }
                }

                Section("记忆 \(backend.memories.count)") {
                    ForEach(backend.memories) { memory in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading) {
                                Text(memory.text)
                                Text(memory.kind).font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if memory.pinned { Image(systemName: "pin.fill").foregroundStyle(.orange) }
                            Button(role: .destructive) {
                                Task { await backend.deleteMemory(memory.id) }
                            } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                    }
                    Button("新增记忆…") { showAdd = true }
                }
            } else {
                ContentUnavailableView("没有伙伴数据", systemImage: "heart", description: Text(backend.status))
            }

            Section {
                Text(backend.status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("伙伴")
        .toolbar { ToolbarItem { Button { Task { await backend.refresh() } } label: { Image(systemName: "arrow.clockwise") } } }
        .task { await backend.refresh() }
        .sheet(isPresented: $showAdd) { addMemorySheet }
    }

    @State private var showAdd = false
    @State private var newText = ""
    @State private var newKind = "fact"

    private var addMemorySheet: some View {
        NavigationStack {
            Form {
                Section("内容") { TextEditor(text: $newText).frame(minHeight: 100) }
                Section("类型") {
                    Picker("类型", selection: $newKind) {
                        Text("事实").tag("fact")
                        Text("偏好").tag("preference")
                        Text("经历").tag("episode")
                    }
                }
            }
            .navigationTitle("新增记忆")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let id = "m-\(UUID().uuidString.prefix(8))"
                        Task {
                            await backend.saveMemory(DshCompanionMemory(id: id, text: newText, kind: newKind))
                            newText = ""; showAdd = false
                        }
                    }.disabled(newText.trim.isEmpty)
                }
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showAdd = false } }
            }
        }
    }

    private func activityEmoji(_ a: String) -> String {
        switch a { case "snack": return "🍪"; case "play": return "🎮"; case "rest": return "😴"; default: return "🐟" }
    }
    private func typeLabel(_ t: String) -> String {
        switch t { case "visit": return "来访"; case "snack": return "零食"; case "play": return "玩耍"; case "rest": return "休息"; default: return "聊天" }
    }
}

private extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
