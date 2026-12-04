# iPhone Duo 交互设计

## 核心命题

dsh 的本质张力是"Agent 在自主执行 vs 人要看得住"。单屏上这是标签页切换，Duo 上可以变成物理分区——这是本项目真正值得做的理由，不是"把屏幕拉宽"。

## 姿态与能力映射（官方 DeviceHinge.Status）

| 姿态 | `DeviceHinge.status` | 交互定位 | 布局机制 |
|---|---|---|---|
| 外屏 | `.closed` | 快速审批通道：待确认卡、最近会话、语音输入 | `ArrangementView.split`：高 > 宽，主对话在上、监督面板在下 |
| 半折 | `.partiallyOpen` | **监督模式（杀手锏）**：上半屏轨迹/工具调用，下半屏审批+输入 | `ArrangementView` 按折痕 division 自动分区，`reservedRegions` 避让 |
| 全展 | `.fullyOpen` | 工作台：对话 + 监督面板并排 | `ArrangementView.split`：宽 > 高，主/次并排 |

DuoRemote 历史上的 `book`（纵向折痕）/ `stand`（横向折痕）四态划分不再手写——`ArrangementView` 根据包含视图宽高比和 division 区域自动处理，这正是官方 API 的价值。

## 监督模式是杀手锏

半折时你在**看得见 Agent 正在做什么**的前提下点确认，而不是盲批。`SafetyGate` 那些密码框 `••••`、支付/转账确认，配上实时轨迹，才叫"监督"而不是"弹窗点同意"。

实现要点：
- 主视图 = 对话；次视图 = 轨迹 + 审批（`supervisionSide`）
- `division.contains(where: \.isActive)` 为真时审批卡进入 compact，按钮推离折痕
- 轨迹按 `traceDensity` 收敛到里程碑节点，避免折痕附近信息过载

## 铰链角度的正确用法

`onHingeChange` 回调给 `DeviceHingeContext(old, new)`，其中 `hinge.angle.degrees`：

- ✅ 映射到 `traceDensity ∈ [0.25, 1]`：折得越深，轨迹越收敛
- ✅ 写入 `DuoPoseState.hingeAngle` 供诊断显示
- ❌ 不用于决定任何控件位置或 frame——Apple: "Don't use hinge updates for layout"
- 退出半折时 `reset()` 清掉角度，避免卡在中间态

## Apple API 使用对照

| 官方 API | 本项目位置 | 用途 |
|---|---|---|
| `ArrangementView` + `.arrangementViewStyle(.split)` | `WorkspaceLayout.swift` | 按姿态排主/次视图，自动避折痕 |
| `.overlay` 样式 | `WorkspaceLayout.Style.overlay` | 无活跃 division 时层叠，备用 |
| `DeviceHinge.Status` | `DuoPose.swift` | 三态姿态来源 |
| `onHingeChange(isEnabled:_:)` | `RootView.body` | 驱动 `traceDensity`，不驱动布局 |
| `GeometryProxy.reservedRegions(kind: .division, options: [.includeInactive])` | `RootView.supervisionSide` | 判断折痕 active，决定审批卡 compact |
| `GeometryProxy.reservedRegions(kind: .occlusion)` | 待用（前摄避让） | 外屏前摄常驻遮挡 |
| `toolbarVerticalBehavior(.automatic)` | `RootView` | 让系统决定竖排 |
| `ToolbarItem` + `visibilityPriority(.high)` + `axisBehavior(.verticalPreferred)` | `RootView.toolbarContent` | 高频操作竖排保留 |
| `ToolbarOverflowMenu` | `RootView.toolbarContent` | 次要操作进溢出菜单 |
| `@Environment(\.toolbarVerticalEdge)` | `RootView.traceHeader` | 感知系统是否竖排工具栏 |
| `presentationPlacement(.center)` | `RootView` sheet | 避免外屏下拉菜单默认竖排跳位 |
| `backgroundExtensionEffect()` | `RootView` workspace | 背景延伸到竖排栏下方 |

## 五条硬性纪律

1. **`ArrangementView` 放在导航容器外层**：不能塞进 `NavigationSplitView` / `List` / `ScrollView`，否则某些姿态下部分视图不可达。
2. **不用 `userInterfaceIdiom` / 方向 / 设备尺寸**判断布局；用 `DeviceHinge.status` + size class + `GeometryReader`。
3. **`onHingeChange` 只驱动效果**，不驱动布局。
4. **工具栏项必须同时给图标和标题**：只有标题的项竖排时不显示；自定义视图项不竖排。
5. **审批卡永远离折痕**：用 `.includeInactive` 保持开合过渡中的占位，避免按钮来回跳。

## 模拟器诊断

模拟器不报 hinge，`DuoPoseState` 默认 `.fullyOpen`。用环境变量强制：

```bash
DSH_DUO_POSE=closed xcodebuild ...          # 外屏
DSH_DUO_POSE=partiallyOpen xcodebuild ...   # 半折
DSH_DUO_POSE=fullyOpen xcodebuild ...       # 全展
```

真机不可替代：折叠形态的状态连续性（流式回答、审批卡跨屏切换）必须用 iPhone Duo 真机验证。
