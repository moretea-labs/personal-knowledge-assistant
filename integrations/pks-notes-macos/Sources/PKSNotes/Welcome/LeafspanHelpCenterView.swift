import Foundation
import LeafspanShared
import SwiftUI

/// Non-destructive interactive starter guide generator for new Leafspan users.
/// Always creates a dedicated subfolder (`Leafspan 上手指南` / `Leafspan Starter Guide`,
/// with numeric suffix if needed) so existing workspace files are never overwritten.
enum LeafspanOnboardingKit {
    struct StarterGuideResult: Sendable {
        let folderURL: URL
        let welcomeNoteURL: URL
        let shortcutsNoteURL: URL
        let flowchartURL: URL
    }

    static func createStarterGuide(
        in root: URL,
        language: AppLanguage
    ) async throws -> StarterGuideResult {
        let fm = FileManager.default
        let isChinese = language.resolved == .simplifiedChinese
        let baseFolderName = isChinese ? "Leafspan 上手指南" : "Leafspan Starter Guide"

        var folderURL = root.appendingPathComponent(baseFolderName, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: folderURL.path) {
            folderURL = root.appendingPathComponent("\(baseFolderName) \(suffix)", isDirectory: true)
            suffix += 1
        }
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let welcomeName = isChinese ? "欢迎使用 Leafspan.md" : "Welcome to Leafspan.md"
        let shortcutsName = isChinese ? "快捷键与高效用法.md" : "Shortcuts & Workflows.md"
        let flowName = isChinese ? "产品思考流程.leafnote" : "Product Thinking Flow.leafnote"

        let welcomeURL = folderURL.appendingPathComponent(welcomeName)
        let shortcutsURL = folderURL.appendingPathComponent(shortcutsName)
        let flowURL = folderURL.appendingPathComponent(flowName, isDirectory: true)

        try welcomeMarkdown(isChinese: isChinese, shortcutsStem: shortcutsURL.deletingPathExtension().lastPathComponent, flowFilename: flowName)
            .write(to: welcomeURL, atomically: true, encoding: .utf8)
        try shortcutsMarkdown(isChinese: isChinese, welcomeStem: welcomeURL.deletingPathExtension().lastPathComponent)
            .write(to: shortcutsURL, atomically: true, encoding: .utf8)

        let descriptor = starterFlowchartDescriptor(isChinese: isChinese)
        let store = LeafspanInkPackageStore(rootURL: flowURL)
        try await store.saveDocument(descriptor)

        return StarterGuideResult(
            folderURL: folderURL,
            welcomeNoteURL: welcomeURL,
            shortcutsNoteURL: shortcutsURL,
            flowchartURL: flowURL
        )
    }

    private static func welcomeMarkdown(
        isChinese: Bool,
        shortcutsStem: String,
        flowFilename: String
    ) -> String {
        if isChinese {
            return """
            # 欢迎使用 Leafspan

            Leafspan 是一个以**本地纯文件**为核心的知识工作台：所有笔记、思维导图、PDF 批注与无限画布流程图都直接保存在你自己的文件夹中。

            ## 1. 一键体验：Markdown 秒变思维导图
            - 点击右上角工具栏的**思维导图图标**，这篇笔记会立刻展开为可交互的思维导图。
            - 在思维导图中按 `Tab` 新增子节点、`Enter` 新增同级节点，修改会实时写回这份 Markdown。

            ### 核心特性一览
            - 零云端锁定：标准 `.md` / `.pdf` / `.leafnote` 文件
            - 双向同步：大纲、正文与思维导图始终共用同一份源码
            - 极速检索：按 `⌘P` 快速打开文件，按 `⌘⇧F` 全库搜索

            ## 2. 统一分栏对照阅读与写作
            - 按 `⌘\\` 一键切换分栏（编辑 + 预览，或导图 + 源码）。
            - 在左侧文件栏按住 **`⌥ (Option) + 点击`** 旁边的 [[\(shortcutsStem)]]，即可直接并排对照阅读。

            ## 3. 无限画布流程图白板
            - 打开本目录中的 `\(flowFilename)`，或随时点击左侧 `+` →「新建流程图白板」：
              - 双击画布空白处快速新建节点，双击节点原位编辑文字；
              - 选中节点后拖拽四向锚点直接连线；
              - 顶部工具栏支持 11 种形状与 4 套**整体风格**一键切换。

            | 场景 | 推荐入口 | 快捷键 |
            | --- | --- | --- |
            | 快速打开文件 | 左下角搜索图标 | `⌘P` |
            | 开关分栏视图 | 顶部「分栏视图」图标 | `⌘\\` |
            | 帮助与快捷键 | 左下角 `?` 或顶部「帮助」菜单 | `⌘/` |

            > 提示：这组示例文件存放在独立子目录中，体验完后随时可以右键移到废纸篓，不会影响你的任何原有文件。
            """
        }

        return """
        # Welcome to Leafspan

        Leafspan is a **local-first** knowledge workspace: every Markdown note, mind map, PDF annotation, and infinite-canvas flowchart lives directly in your own folder.

        ## 1. One Click: Markdown to Mind Map
        - Click the **Mind Map** icon in the top-right toolbar to turn this note into an interactive mind map.
        - Press `Tab` for a child topic or `Enter` for a sibling — edits sync straight back to Markdown.

        ### Core Pillars
        - Plain local files (`.md`, `.pdf`, `.leafnote`) with zero lock-in
        - Single source of truth across Outline, Markdown, and Mind Map
        - Instant navigation with `⌘P` Quick Open and `⌘⇧F` Search

        ## 2. Unified Split View
        - Press `⌘\\` to toggle split view (Edit + Preview, or Mind Map + Source).
        - Hold **`⌥ (Option) + Click`** on [[\(shortcutsStem)]] in the sidebar to open it side by side.

        ## 3. Infinite-Canvas Flowchart Whiteboard
        - Open `\(flowFilename)` in this folder to try the infinite canvas:
          - Double-click empty space to add a node, double-click any node to edit inline;
          - Drag any of the 4 edge handles to connect nodes;
          - Switch all shapes between 4 whole-diagram styles from the top bar.

        | Workflow | Entry | Shortcut |
        | --- | --- | --- |
        | Quick Open | Bottom-left search button | `⌘P` |
        | Toggle Split View | Top toolbar Split View button | `⌘\\` |
        | Help & Shortcuts | Bottom-left `?` or Help menu | `⌘/` |

        > Tip: This starter folder is completely self-contained. Move it to Trash anytime when you are done exploring.
        """
    }

    private static func shortcutsMarkdown(isChinese: Bool, welcomeStem: String) -> String {
        if isChinese {
            return """
            # 快捷键与高效用法

            返回主指南：[[\(welcomeStem)]]

            ## 常用高频快捷键
            - `⌘P`：快速打开任意笔记或文件
            - `⌘⇧F`：全局全文检索
            - `⌘\\`：智能一键开关分栏视图
            - `⌥⌘\\`：交换左右分栏位置
            - `⌥ + 点击` 侧栏文件：直接在右侧分栏并排打开
            - `⌘/`：随时打开完整「帮助与快捷键」面板

            ## 流程图白板快捷键
            - **双击空白处**：在当前位置新建节点并立即输入
            - **双击节点**：原位编辑文字（回车保存、Esc 取消）
            - `Tab`：从选中节点快速派生相连的下一步
            - `⌘D` / `⌫`：复制 / 删除选中节点
            - `⌘0` / `⌘1`：重置 100% / 适配全图到画布
            """
        }

        return """
        # Shortcuts & Workflows

        Back to guide: [[\(welcomeStem)]]

        ## Essential Shortcuts
        - `⌘P`: Quick Open any note or file
        - `⌘⇧F`: Full-text search across workspace
        - `⌘\\`: Smart toggle Split View
        - `⌥⌘\\`: Swap left and right split panes
        - `⌥ + Click` in sidebar: Open note directly in the right split pane
        - `⌘/`: Open the full Help & Shortcuts Center anytime

        ## Flowchart Whiteboard Shortcuts
        - **Double-click canvas**: Create a node at cursor and start typing
        - **Double-click node**: Edit text inline (Return to commit, Esc to cancel)
        - `Tab`: Add a connected next step from the selected node
        - `⌘D` / `⌫`: Duplicate / delete selected node
        - `⌘0` / `⌘1`: Reset zoom to 100% / Fit all shapes to canvas
        """
    }

    private static func starterFlowchartDescriptor(isChinese: Bool) -> LeafspanInkDocumentDescriptor {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layerID = LeafspanInkLayerID(rawValue: "layer-page-1")
        let cx = 2400.0
        let cy = 1800.0

        var descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
                    )
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)
            ]
        )

        let nStart = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .rounded,
            title: isChinese ? "收集灵感与资料" : "Capture Ideas",
            x: cx, y: cy - 190
        )
        let nProcess = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .rectangle,
            title: isChinese ? "Markdown 整理与导图" : "Structure in Markdown",
            x: cx, y: cy - 60
        )
        let nDecision = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .diamond,
            title: isChinese ? "需要可视化流程？" : "Need Visual Flow?",
            x: cx, y: cy + 85
        )
        let nDB = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .database,
            title: isChinese ? "本地知识库沉淀" : "Local Knowledge Base",
            x: cx - 210, y: cy + 235
        )
        let nSticky = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .sticky,
            title: isChinese ? "试试顶部「风格」一键换主题！" : "Try switching whole-diagram style in the top bar!",
            x: cx + 220, y: cy + 235
        )

        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: nStart.id, to: nProcess.id, style: .curved)
        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: nProcess.id, to: nDecision.id, style: .curved)
        if let c1 = LeafspanDiagramMutator.connectNodes(
            in: &descriptor, pageID: pageID, from: nDecision.id, to: nDB.id, style: .curved
        ), let idx = descriptor.connectors.firstIndex(where: { $0.id == c1.id }) {
            descriptor.connectors[idx].label = isChinese ? "沉淀归档" : "Archive"
        }
        if let c2 = LeafspanDiagramMutator.connectNodes(
            in: &descriptor, pageID: pageID, from: nDecision.id, to: nSticky.id, style: .curved
        ), let idx = descriptor.connectors.firstIndex(where: { $0.id == c2.id }) {
            descriptor.connectors[idx].label = isChinese ? "画图推演" : "Diagram"
        }

        LeafspanDiagramMutator.applyThemePreset(.colorful, to: &descriptor, pageID: pageID)
        return descriptor
    }
}

/// System-wide Help, Keyboard Shortcuts, and Feature Overview sheet (`⌘/`).
struct LeafspanHelpCenterView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable {
        case shortcuts
        case features
    }

    struct ShortcutEntry: Identifiable {
        let id = UUID()
        let title: String
        let keys: String
        let detail: String?
    }

    struct ShortcutGroup: Identifiable {
        let id: String
        let title: String
        let icon: String
        let items: [ShortcutEntry]
    }

    struct FeatureCard: Identifiable {
        let id: String
        let icon: String
        let title: String
        let summary: String
    }

    let hasWorkspace: Bool
    let onCreateStarterGuide: () -> Void

    @State private var selectedTab: Tab = .shortcuts
    @State private var searchQuery = ""

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
    }

    private var shortcutGroups: [ShortcutGroup] {
        [
            ShortcutGroup(
                id: "global",
                title: isChinese ? "全局与导航" : "Navigation & Files",
                icon: "command",
                items: [
                    ShortcutEntry(title: isChinese ? "快速打开文件" : "Quick Open", keys: "⌘P", detail: nil),
                    ShortcutEntry(title: isChinese ? "全局搜索" : "Search Workspace", keys: "⌘⇧F", detail: nil),
                    ShortcutEntry(title: isChinese ? "新建笔记" : "New Note", keys: "⌘N", detail: nil),
                    ShortcutEntry(title: isChinese ? "新建文件夹" : "New Folder", keys: "⇧⌘N", detail: nil),
                    ShortcutEntry(title: isChinese ? "新建思维导图" : "New Mind Map", keys: "⌥⌘N", detail: nil),
                    ShortcutEntry(title: isChinese ? "新建流程图白板" : "New Whiteboard", keys: "⌥⌘W", detail: nil),
                    ShortcutEntry(title: isChinese ? "帮助与快捷键" : "Help & Shortcuts", keys: "⌘/", detail: nil),
                ]
            ),
            ShortcutGroup(
                id: "split",
                title: isChinese ? "统一分栏视图" : "Unified Split View",
                icon: "rectangle.split.2x1",
                items: [
                    ShortcutEntry(title: isChinese ? "智能开关分栏" : "Toggle Split View", keys: "⌘\\", detail: isChinese ? "Markdown 编辑+预览 / 导图+源码 / PDF 关联笔记" : "Edit+Preview / Mind Map+Source / PDF Study"),
                    ShortcutEntry(title: isChinese ? "交换左右分栏" : "Swap Split Panes", keys: "⌥⌘\\", detail: nil),
                    ShortcutEntry(title: isChinese ? "侧栏快速分栏打开" : "Open Sidebar Note Beside", keys: "⌥ + 点击", detail: isChinese ? "按住 Option 点击侧栏任意笔记" : "Hold Option and click any sidebar note"),
                ]
            ),
            ShortcutGroup(
                id: "markdown",
                title: isChinese ? "Markdown 写作" : "Markdown Editing",
                icon: "doc.text",
                items: [
                    ShortcutEntry(title: isChinese ? "加粗 / 斜体" : "Bold / Italic", keys: "⌘B / ⌘I", detail: nil),
                    ShortcutEntry(title: isChinese ? "行内代码" : "Inline Code", keys: "⌘E", detail: nil),
                    ShortcutEntry(title: isChinese ? "插入链接" : "Insert Link", keys: "⌘K", detail: nil),
                    ShortcutEntry(title: isChinese ? "显式保存" : "Save Note", keys: "⌘S", detail: nil),
                ]
            ),
            ShortcutGroup(
                id: "mindmap",
                title: isChinese ? "思维导图" : "Mind Map",
                icon: "point.3.connected.trianglepath.dotted",
                items: [
                    ShortcutEntry(title: isChinese ? "新增子节点 / 同级节点" : "Add Child / Sibling", keys: "Tab / ↩", detail: nil),
                    ShortcutEntry(title: isChinese ? "删除选中分支" : "Delete Branch", keys: "⌫", detail: nil),
                    ShortcutEntry(title: isChinese ? "平移 / 缩放画布" : "Pan / Zoom Canvas", keys: isChinese ? "滚轮 / ⌘+滚轮" : "Scroll / ⌘+Scroll", detail: nil),
                ]
            ),
            ShortcutGroup(
                id: "flowchart",
                title: isChinese ? "无限画布流程图" : "Flowchart Whiteboard",
                icon: "square.on.circle",
                items: [
                    ShortcutEntry(title: isChinese ? "自由移动 / 框选多选 / 连线工具" : "Move & Pan / Box Select / Arrow", keys: "H / V / A", detail: isChinese ? "H 默认：拖节点移动、拖空白移画布；V 拖空白框选多选；按住空格随时强制平移画布" : "H (default): drag node to move, empty space to pan; V: marquee multi-select; Hold Space: force pan"),
                    ShortcutEntry(title: isChinese ? "快速创建图形" : "Quick Add Shapes", keys: "R / D / O / T / S", detail: isChinese ? "流程框 / 判断 / 开始结束 / 文本 / 便签；亦可从底栏直接拖到指定位置" : "Process / Decision / Start / Text / Sticky, or drag from dock onto canvas"),
                    ShortcutEntry(title: isChinese ? "空白处建节点 / 原位编辑" : "Create / Inline Edit", keys: isChinese ? "双击画布 / 双击节点" : "Double-Click", detail: nil),
                    ShortcutEntry(title: isChinese ? "拖拽复制节点" : "Option-Drag Duplicate", keys: isChinese ? "⌥ + 拖拽节点" : "⌥ + Drag Node", detail: nil),
                    ShortcutEntry(title: isChinese ? "方向键微调位置" : "Nudge Selected Node", keys: "↑ ↓ ← → / ⇧+方向", detail: isChinese ? "4pt 精细移动，按住 Shift 为 16pt" : "4pt nudge, 16pt with Shift"),
                    ShortcutEntry(title: isChinese ? "新增相连下一步" : "Add Connected Step", keys: "Tab", detail: isChinese ? "或拖拽节点四向锚点直接连线" : "Or drag any of the 4 edge handles"),
                    ShortcutEntry(title: isChinese ? "复制 / 删除图形" : "Duplicate / Delete", keys: "⌘D / ⌫", detail: nil),
                    ShortcutEntry(title: isChinese ? "重置 100% / 适配全图 / 聚焦选中" : "100% / Fit All / Zoom Selection", keys: "⇧0 / ⇧1 / ⇧2", detail: isChinese ? "同时支持 ⌘0 / ⌘1 / + / -" : "Also supports ⌘0 / ⌘1 / + / -"),
                    ShortcutEntry(title: isChinese ? "撤销 / 重做" : "Undo / Redo", keys: "⌘Z / ⇧⌘Z", detail: nil),
                ]
            ),
        ]
    }

    private var filteredGroups: [ShortcutGroup] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return shortcutGroups }
        return shortcutGroups.compactMap { group in
            let matches = group.items.filter {
                $0.title.lowercased().contains(q)
                    || $0.keys.lowercased().contains(q)
                    || ($0.detail?.lowercased().contains(q) ?? false)
                    || group.title.lowercased().contains(q)
            }
            guard !matches.isEmpty else { return nil }
            return ShortcutGroup(id: group.id, title: group.title, icon: group.icon, items: matches)
        }
    }

    private var featureCards: [FeatureCard] {
        [
            FeatureCard(
                id: "local",
                icon: "folder",
                title: isChinese ? "本地目录即工作区" : "Local Folder as Workspace",
                summary: isChinese
                    ? "直接打开任意本地文件夹管理 Markdown、PDF、图片与白板，标准纯文件零锁定，支持多工作区随时切换。"
                    : "Open any local folder to manage Markdown, PDFs, images, and whiteboards as plain files with zero vendor lock-in."
            ),
            FeatureCard(
                id: "mindmap",
                icon: "point.3.connected.trianglepath.dotted",
                title: isChinese ? "Markdown ↔ 思维导图实时同步" : "Live Markdown ↔ Mind Map",
                summary: isChinese
                    ? "任意 Markdown 笔记可一键切换为思维导图，增删节点直接写回标题层级，无需维护两份文件。"
                    : "Turn any Markdown note into an interactive mind map in one click—edits stay synced with the same Markdown source."
            ),
            FeatureCard(
                id: "flowchart",
                icon: "infinity",
                title: isChinese ? "无限画布流程图白板" : "Infinite-Canvas Flowchart",
                summary: isChinese
                    ? "内置 11 种标准流程图与架构形状、4 套整体视觉风格一键切换、四向拖拽连线，并支持一键复制 Mermaid 或导出 PNG/PDF。"
                    : "11 flowchart & architecture shapes, 4 whole-diagram style presets, drag-to-connect handles, and Mermaid / PNG / PDF export."
            ),
            FeatureCard(
                id: "split",
                icon: "rectangle.split.2x1",
                title: isChinese ? "统一分栏与 PDF 对照学习" : "Unified Split & PDF Study",
                summary: isChinese
                    ? "使用顶部「分栏视图」或 ⌘\\ 快速开启编辑+预览、导图+源码、双笔记对照或 PDF 边读边记；侧栏按住 ⌥+点击 即可并排打开。"
                    : "Use Split View (⌘\\) for Edit+Preview, Mind Map+Source, dual notes, or PDF study. Hold ⌥+Click in the sidebar to open beside."
            ),
            FeatureCard(
                id: "search",
                icon: "magnifyingglass",
                title: isChinese ? "极速检索与双向链接" : "Instant Search & Backlinks",
                summary: isChinese
                    ? "支持中文拼音/全文检索（⌘P / ⌘⇧F）、笔记大纲与双向反向链接，文件重命名或移动时自动维护链接。"
                    : "Fast full-text & CJK search (⌘P / ⌘⇧F), live outline, and automatic backlink tracking across folders."
            ),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color.accentColor)
                    Text(language.text("Help & Shortcuts"))
                        .font(.headline)
                }

                Spacer()

                Picker("", selection: $selectedTab) {
                    Text(language.text("Shortcuts")).tag(Tab.shortcuts)
                    Text(language.text("Feature Guide")).tag(Tab.features)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if selectedTab == .shortcuts {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField(
                            isChinese ? "筛选快捷键或操作…" : "Filter shortcuts or actions…",
                            text: $searchQuery
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))
                    )
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 6)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(filteredGroups) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: group.icon)
                                            .font(.system(size: 11.5, weight: .regular))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 15)
                                        Text(group.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }

                                    VStack(spacing: 0) {
                                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                            HStack(alignment: .center, spacing: 10) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(.system(size: 12.5, weight: .medium))
                                                    if let detail = item.detail {
                                                        Text(detail)
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                Spacer(minLength: 12)
                                                Text(item.keys)
                                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055))
                                                    )
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            if index < group.items.count - 1 {
                                                Divider().padding(.leading, 12)
                                            }
                                        }
                                    }
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.028))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(featureCards) { card in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: card.icon)
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.11))
                                    )
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(card.title)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(card.summary)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.028))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
                            )
                        }
                    }
                    .padding(20)
                }
            }

            Divider()

            // Footer with optional one-click starter guide creation
            HStack(spacing: 10) {
                Button {
                    dismiss()
                    onCreateStarterGuide()
                } label: {
                    Label(language.text("Create Starter Guide"), systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                }
                .disabled(!hasWorkspace)
                .help(
                    hasWorkspace
                        ? (isChinese ? "在当前工作区新建独立的「Leafspan 上手指南」示例文件夹（不会覆盖已有文件）" : "Create a self-contained starter folder in the current workspace")
                        : (isChinese ? "请先打开一个本地工作区文件夹" : "Open a local workspace folder first")
                )

                Spacer()

                Button(language.text("Done")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 620, height: 520)
        .accessibilityIdentifier("pks-help-center-sheet")
    }
}
