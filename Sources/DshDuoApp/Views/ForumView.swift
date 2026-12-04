import SwiftUI

struct ForumView: View {
    @ObservedObject var backend: ForumBackend
    @State private var feed = "latest"
    @State private var period = "weekly"
    @State private var searchText = ""
    @State private var showSettings = false
    @State private var detailTopic: ForumTopic?

    var body: some View {
        List {
            if !backend.configured {
                Section {
                    Text("请先在设置里填论坛地址和 User API Key（Discourse 用户 API 密钥）")
                    Button("打开论坛设置") { showSettings = true }
                }
            } else {
                Section {
                    Picker("排序", selection: $feed) {
                        Text("最新").tag("latest")
                        Text("热门").tag("top")
                    }.pickerStyle(.segmented)
                    if feed == "top" {
                        Picker("周期", selection: $period) {
                            Text("日").tag("daily"); Text("周").tag("weekly")
                            Text("月").tag("monthly"); Text("年").tag("yearly")
                        }
                    }
                    Button { Task { await backend.loadTopics(feed: feed, period: period) } } label: {
                        Label("刷新主题", systemImage: "arrow.clockwise")
                    }
                }

                Section("主题") {
                    ForEach(backend.topics) { topic in
                        Button {
                            detailTopic = topic
                            Task { await backend.loadTopic(topic.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    if topic.unread { Circle().fill(.blue).frame(width: 6, height: 6) }
                                    Text(topic.title).font(.subheadline.weight(.medium))
                                }
                                HStack(spacing: 10) {
                                    Text("@\(topic.author)").foregroundStyle(.secondary)
                                    Text("\(topic.postsCount) 回复").foregroundStyle(.tertiary)
                                    Text("\(topic.views) 浏览").foregroundStyle(.tertiary)
                                }.font(.caption2)
                                if !topic.tags.isEmpty {
                                    Text(topic.tags.joined(separator: " · ")).font(.caption2).foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }

                if !backend.posts.isEmpty {
                    Section("搜索 / 帖子") {
                        ForEach(backend.posts) { post in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("@\(post.username) · #\(post.postNumber)").font(.caption).foregroundStyle(.secondary)
                                Text(stripHTML(post.cooked)).lineLimit(4).font(.subheadline)
                            }
                        }
                    }
                }

                Section {
                    Text(backend.status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("论坛")
        .searchable(text: $searchText, prompt: "搜索论坛")
        .onSubmit(of: .search) { Task { await backend.search(searchText) } }
        .toolbar {
            ToolbarItem { Button { showSettings = true } label: { Image(systemName: "gear") } }
            ToolbarItem { Button { Task { await backend.loadCurrentUser() } } label: { Image(systemName: "person.circle") } }
        }
        .sheet(isPresented: $showSettings) { forumSettings }
        .sheet(item: $detailTopic) { topic in
            NavigationStack {
                List {
                    Section(topic.title) {
                        ForEach(backend.posts) { post in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("@\(post.username) · #\(post.postNumber)").font(.caption).foregroundStyle(.secondary)
                                Text(stripHTML(post.cooked)).font(.body)
                                Button { Task { await backend.like(postId: post.id) } } label: {
                                    Label("\(post.likeCount)", systemImage: "heart")
                                }.buttonStyle(.borderless)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .navigationTitle("主题 #\(topic.id)")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { detailTopic = nil }
                    }
                }
            }
        }
        .task {
            if backend.configured {
                await backend.loadCurrentUser()
                await backend.loadTopics(feed: feed)
            }
        }
    }

    private var forumSettings: some View {
        NavigationStack {
            Form {
                Section("论坛地址") { TextField("https://forum.dshtui.com", text: $backend.baseURL) }
                Section("User API Key") { SecureField("密钥", text: $backend.apiKey) }
                Section("Client ID") { TextField("client id", text: $backend.clientId) }
                Section {
                    Text("密钥在 Discourse 用户页 → API Keys 生成，需 read/write/notifications/session_info 权限。本 App 只在本地保存。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("论坛设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
    }

    /// 极简 HTML 去标签：Discourse 的 cooked 是富文本，列表里只看正文。
    private func stripHTML(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
