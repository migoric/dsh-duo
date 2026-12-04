import SwiftUI

/// 官方 `ArrangementView` 薄封装。
///
/// 苹果要求：排列视图要放在导航容器外层，不能塞进 `NavigationSplitView` / `List`
/// / `ScrollView`，否则某些姿态下部分视图不可达。`RootView` 遵守这一约束。
///
/// - `.split`：宽 > 高时并排，高 > 宽时上下；自动绕开折痕等 reserved region。
/// - `.overlay`：无活跃 division 时层叠；半折时把主视图放到远离折痕的一侧。
struct WorkspaceLayout<Primary: View, Secondary: View>: View {
    enum Style {
        case split
        case overlay
    }

    let primary: Primary
    let secondary: Secondary
    let style: Style

    init(
        style: Style = .split,
        @ViewBuilder primary: () -> Primary,
        @ViewBuilder secondary: () -> Secondary
    ) {
        self.style = style
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        switch style {
        case .split:
            ArrangementView {
                primary
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.split)
        case .overlay:
            ArrangementView {
                primary
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.overlay)
        }
    }
}
