import Foundation

public struct LeafspanFeatureGuideCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let titleEN: String
    public let titleZH: String
    public let summaryEN: String
    public let summaryZH: String
    public let badgeEN: String?
    public let badgeZH: String?
    public let isPro: Bool

    public func title(chinese: Bool) -> String { chinese ? titleZH : titleEN }
    public func summary(chinese: Bool) -> String { chinese ? summaryZH : summaryEN }
    public func badge(chinese: Bool) -> String? { chinese ? badgeZH : badgeEN }
}

/// Shared v1.4 feature guide catalog rendered across macOS, iPadOS, and iPhone.
public enum LeafspanFeatureGuideCatalog {
    public static let cards: [LeafspanFeatureGuideCard] = [
        LeafspanFeatureGuideCard(
            id: "slashAndTags",
            icon: "wand.and.stars",
            titleEN: "Slash Commands & Visual YAML Tag Editor",
            titleZH: "斜杠快捷命令与图形化 YAML 标签管理",
            summaryEN: "Type /flow, /seq, /arch, /canvas, or /link in Markdown for instant templates and cross-document links, and manage YAML frontmatter tags visually on Mac, iPad, and iPhone.",
            summaryZH: "在 Markdown 中输入 /flow、/seq、/arch、/canvas 或 /link 即可插入流程图模板或跨文档双链；三端均支持图形化管理原文件 YAML 标签。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "mermaidToCanvas",
            icon: "flowchart",
            titleEN: "Mermaid → Interactive Flowchart Canvas",
            titleZH: "Mermaid 一键转为交互式流程图画布",
            summaryEN: "Turn any Mermaid flowchart block into a draggable .leafnote infinite canvas in one click, embed it back as ![[...]], and edit it side by side with your note.",
            summaryZH: "在任意 Mermaid 流程图卡片点击「转为交互式流程图画布」，一键生成可拖拽编辑的 .leafnote 白板并自动嵌入当前笔记、分屏联动修改。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "crossDocLinkage",
            icon: "circle.hexagongrid",
            titleEN: "Cross-Document Backlinks & Local Graph",
            titleZH: "跨文档双向反链与局部知识图谱",
            summaryEN: "Link Markdown notes, .leafnote whiteboards, and PDFs across folders. Inspect incoming backlinks and local knowledge graphs with automatic link maintenance on rename.",
            summaryZH: "自动追踪 Markdown、.leafnote 白板与 PDF 之间的跨文件夹双向反链与局部知识图谱，文件重命名或移动后自动维护引用。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "localFirst",
            icon: "folder",
            titleEN: "Local-First Plain Files Across Mac, iPad & iPhone",
            titleZH: "本地纯文件 · Mac / iPad / iPhone 三端同步",
            summaryEN: "Open any local, iCloud Drive, or system File Provider folder directly. Your Markdown, PDF, and .leafnote files always stay plain files with zero vendor lock-in.",
            summaryZH: "直接打开本地、iCloud Drive 或系统云盘目录，所有 Markdown、PDF 与 .leafnote 始终以标准纯文件保存，零云端锁定。",
            badgeEN: nil,
            badgeZH: nil,
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "mindMap",
            icon: "point.3.connected.trianglepath.dotted",
            titleEN: "Live Markdown ↔ Mind Map Projection",
            titleZH: "Markdown ↔ 思维导图实时双向同步",
            summaryEN: "Switch any Markdown note into an interactive mind map—edits write straight back to headings, with MindNode, XMind, and OPML import/export in Pro.",
            summaryZH: "任意 Markdown 一键切换为交互式思维导图，增删节点实时写回标题层级；Pro 支持 MindNode、XMind 与 OPML 无损互通。",
            badgeEN: nil,
            badgeZH: nil,
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "pdfCitations",
            icon: "doc.richtext",
            titleEN: "PDF Annotations, Drag Citations & Click-Back",
            titleZH: "PDF 精读批注、拖拽引文与页码回跳",
            summaryEN: "Highlight PDFs in 4 colors, drag passages into Markdown to generate [p.N] click-back anchors, and export all study highlights to Markdown in one click with Pro.",
            summaryZH: "支持 4 色高亮与文字/手写批注，拖拽摘录自动生成 [p.N] 回跳锚点；Pro 支持将整份 PDF 批注一键汇总导出为 Markdown。",
            badgeEN: nil,
            badgeZH: nil,
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "splitAndSearch",
            icon: "rectangle.split.2x1",
            titleEN: "Unified Split View, Offline Math & Instant Search",
            titleZH: "统一分栏、离线公式与毫秒级全文检索",
            summaryEN: "Edit side by side with preview, PDFs, or embedded whiteboards. Offline KaTeX math, Mermaid diagrams, and fast CJK full-text search across your workspace.",
            summaryZH: "支持编辑+预览、PDF 伴读与嵌入白板分屏；原生离线渲染 KaTeX 公式与 Mermaid 图表，并提供毫秒级中英文全文检索。",
            badgeEN: nil,
            badgeZH: nil,
            isPro: false
        )
    ]
}
