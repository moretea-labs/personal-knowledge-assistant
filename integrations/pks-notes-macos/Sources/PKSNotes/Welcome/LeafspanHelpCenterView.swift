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
        let samplePDFURL: URL
        let studyNoteURL: URL
        let shortcutsNoteURL: URL
        let flowchartURL: URL
    }

    static func createStarterGuide(
        in root: URL,
        language: AppLanguage
    ) async throws -> StarterGuideResult {
        let sharedLanguage: LeafspanStarterGuideKit.Language =
            language.resolved == .simplifiedChinese ? .simplifiedChinese : .english
        let result = try await LeafspanStarterGuideKit.createStarterGuide(
            in: root,
            language: sharedLanguage
        )
        return StarterGuideResult(
            folderURL: result.folderURL,
            welcomeNoteURL: result.welcomeNoteURL,
            samplePDFURL: result.samplePDFURL,
            studyNoteURL: result.studyNoteURL,
            shortcutsNoteURL: result.shortcutsNoteURL,
            flowchartURL: result.flowchartURL
        )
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
                id: "pdf",
                title: isChinese ? "PDF 精读与批注" : "PDF Reading & Annotations",
                icon: "doc.richtext",
                items: [
                    ShortcutEntry(title: isChinese ? "划词 4 色高亮 / 添加批注" : "Highlight & Add Study Note", keys: isChinese ? "选中文本" : "Select Text", detail: isChinese ? "弹出浮条一键高亮或写批注，可在顶栏「批注」抽屉统一管理" : "Pick a highlight color or add a note from the selection bar"),
                    ShortcutEntry(title: isChinese ? "拖拽摘录到 Markdown 笔记" : "Drag Citation to Study Note", keys: isChinese ? "选中并拖拽" : "Select & Drag", detail: isChinese ? "自动插入带页码选区锚点的 [p.N][pdf-N] 引文，点击可回跳原文" : "Inserts a page-anchored [p.N][pdf-N] blockquote that jumps back to the source"),
                    ShortcutEntry(title: isChinese ? "一键汇总导出批注（Pro）" : "Export Highlights to Markdown (Pro)", keys: isChinese ? "批注抽屉 → 导出" : "Notes → Export", detail: isChinese ? "将整份 PDF 的高亮与批注汇总生成结构化 Markdown 笔记" : "Compile all PDF highlights and comments into a linked Markdown summary"),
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
                id: "pdf",
                icon: "doc.richtext",
                title: isChinese ? "PDF 批注、拖拽引文与双向回跳" : "PDF Annotations & Evidence Citations",
                summary: isChinese
                    ? "支持 4 色高亮、文字批注与批注抽屉管理；选中文本可直接拖拽或添加到 Markdown 笔记生成 [p.N] 回跳锚点，并支持 Pro 一键汇总导出。"
                    : "4-color highlights, study comments, drag-to-cite into Markdown with [p.N] click-back anchors, and one-click Pro highlights export."
            ),
            FeatureCard(
                id: "split",
                icon: "rectangle.split.2x1",
                title: isChinese ? "统一分栏与富媒体 Markdown" : "Unified Split & Rich Markdown",
                summary: isChinese
                    ? "按 ⌘\\ 快速开启编辑+预览、导图+源码或 PDF 边读边记（侧栏 ⌥+点击并排打开）；原生离线渲染 KaTeX 公式、Mermaid 图表与社区阅读主题 v2。"
                    : "Press ⌘\\ for Edit+Preview, Mind Map+Source, or PDF study (⌥+Click in sidebar to open beside), with offline KaTeX, Mermaid, and Community Themes."
            ),
            FeatureCard(
                id: "search",
                icon: "magnifyingglass",
                title: isChinese ? "极速检索、扩展知识库与双向链接" : "Instant Search, Libraries & Backlinks",
                summary: isChinese
                    ? "支持中文全文检索（⌘P / ⌘⇧F）、笔记大纲与双向反向链接，文件移动/重命名自动修复链接；Pro 支持添加额外本地目录到嵌入式 Rust 索引。"
                    : "Fast full-text & CJK search (⌘P / ⌘⇧F), live outline, automatic backlink maintenance, and extra local indexed libraries in Pro."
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
