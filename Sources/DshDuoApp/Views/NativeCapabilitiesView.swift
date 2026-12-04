import SwiftUI

struct NativeCapabilitiesView: View {
    @ObservedObject var backend: NativeCapabilitiesBackend

    var body: some View {
        List {
            Section {
                Text("这些是 dsh-go 搬入的真实原生实现，通过纯 Swift 兼容层调用。返回值如实呈现；未授权/未实现会明确显示。")
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink("已注册通道 \(backend.registered.count)") {
                    List(backend.registered, id: \.self) { name in
                        Text(name).font(.system(.caption, design: .monospaced))
                    }
                    .navigationTitle("已注册通道")
                }
            }

            ForEach(backend.groups) { group in
                Section(group.title) {
                    ForEach(group.items) { cap in
                        Button {
                            Task { await backend.invoke(cap) }
                        } label: {
                            HStack {
                                Text(cap.label)
                                Spacer()
                                Text(cap.method).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .disabled(backend.busy)
                    }
                }
            }

            Section("最近返回") {
                Text(backend.lastResult)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("原生能力")
    }
}
