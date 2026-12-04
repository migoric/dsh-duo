import SwiftUI
import UniformTypeIdentifiers

struct TavernView: View {
    @ObservedObject var backend: TavernBackend
    @State private var showCreate = false
    @State private var showSettings = false
    @State private var activeChatId: String?
    @State private var input = ""
    @State private var importing = false

    var body: some View {
        Group {
            if let chatId = activeChatId,
               let chat = backend.chats.first(where: { $0.id == chatId }),
               let card = backend.characters.first(where: { $0.id == chat.characterId }) {
                chatView(chat: chat, card: card)
            } else {
                libraryView
            }
        }
        .navigationTitle("酒馆")
        .toolbar {
            ToolbarItem {
                Button { showSettings = true } label: { Image(systemName: "gear") }
            }
            if activeChatId != nil {
                ToolbarItem {
                    Button("返回") { activeChatId = nil }
                }
            }
        }
        .sheet(isPresented: $showCreate) { createCharacterSheet }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            if case .success(let url) = result,
               let data = try? Data(contentsOf: url) {
                _ = backend.importCard(data, fileName: url.lastPathComponent)
            }
        }
    }

    // MARK: 角色库

    private var libraryView: some View {
        List {
            Section {
                if backend.characters.isEmpty {
                    ContentUnavailableView {
                        Label("酒馆为空", systemImage: "books.vertical")
                    } description: {
                        Text("导入 SillyTavern V3 角色卡（JSON），或手动新建角色。")
                    }
                }
                ForEach(backend.characters) { card in
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.purple)
                        VStack(alignment: .leading) {
                            Text(card.name).font(.headline)
                            Text(card.description).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { activeChatId = backend.openChat(characterId: card.id).id } label: {
                            Image(systemName: "bubble.right")
                        }.buttonStyle(.borderless)
                    }
                    .swipeActions {
                        Button(role: .destructive) { backend.deleteCharacter(card.id) } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }

            Section {
                Button("导入角色卡（V3 JSON）") { importing = true }
                Button("手动新建角色") { showCreate = true }
            }

            Section {
                Text(backend.status).font(.caption).foregroundStyle(.secondary)
                Text("本地引擎：角色卡与对话存在 App 沙盒 `Application Support/dsh-duo/tavern/`。")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: 对话

    private func chatView(chat: TavernChat, card: TavernCharacter) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(chat.messages) { msg in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(msg.speaker).font(.caption).foregroundStyle(.secondary)
                                Text(msg.text.isEmpty ? "…" : msg.text)
                                    .padding(10)
                                    .background(msg.role == .user ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .frame(maxWidth: .infinity, alignment: msg.role == .user ? .trailing : .leading)
                            .id(msg.id)
                        }
                    }
                    .padding()
                }
                .onChange(of: chat.messages.count) { _, _ in
                    withAnimation { proxy.scrollTo(chat.messages.last?.id, anchor: .bottom) }
                }
            }

            Divider()
            HStack {
                TextField("对 \(card.name) 说…", text: $input, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                Button {
                    let text = input
                    input = ""
                    Task { await backend.send(text, in: chat.id) }
                } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(input.trim.isEmpty || backend.streaming)
            }
            .padding()
            Text(backend.status).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: 表单

    @State private var newName = ""
    @State private var newDesc = ""
    @State private var newFirstMes = ""

    private var createCharacterSheet: some View {
        NavigationStack {
            Form {
                Section("名字") { TextField("角色名", text: $newName) }
                Section("设定") { TextEditor(text: $newDesc).frame(minHeight: 120) }
                Section("开场白") { TextEditor(text: $newFirstMes).frame(minHeight: 80) }
            }
            .navigationTitle("新建角色")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        let card = backend.createCharacter(name: newName, description: newDesc, firstMes: newFirstMes)
                        activeChatId = backend.openChat(characterId: card.id).id
                        newName = ""; newDesc = ""; newFirstMes = ""; showCreate = false
                    }.disabled(newName.trim.isEmpty)
                }
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showCreate = false } }
            }
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("模型") {
                    TextField("Base URL", text: $backend.baseURL)
                    TextField("Model", text: $backend.model)
                    SecureField("API Key（BYOK）", text: $backend.apiKey)
                }
                Section {
                    Text("使用 OpenAI 兼容的 Chat Completions 接口。密钥只存本地，不随对话上传。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("已迁移：V3 角色卡、开场白、多会话、本地持久化、流式位。未迁移：角色脚本、正则替换、变量、世界书、Live2D（见 docs/ROADMAP.md）。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .navigationTitle("酒馆设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } }
            }
        }
    }
}

private extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
