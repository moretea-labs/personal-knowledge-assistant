import CoreGraphics
import CoreText
import Foundation

/// Cross-platform (macOS + iPadOS) non-destructive interactive starter guide generator.
/// Always creates a dedicated subfolder (`Leafspan 上手指南` / `Leafspan Starter Guide`,
/// with numeric suffix if needed) so existing workspace files are never overwritten.
public enum LeafspanStarterGuideKit {
    public enum Language: Sendable, Equatable {
        case english
        case simplifiedChinese
        case japanese

        public init(studyLanguage: LeafspanStudyLanguage) {
            switch studyLanguage {
            case .english:
                self = .english
            case .simplifiedChinese:
                self = .simplifiedChinese
            case .japanese:
                self = .japanese
            }
        }

        public static func fromPreferredLanguages(_ languages: [String] = Locale.preferredLanguages) -> Language {
            guard let first = languages.first?.lowercased() else {
                return .english
            }
            if first.hasPrefix("zh") {
                return .simplifiedChinese
            }
            if first.hasPrefix("ja") {
                return .japanese
            }
            return .english
        }
    }

    public struct Result: Sendable, Equatable {
        public let folderURL: URL
        public let welcomeNoteURL: URL
        public let samplePDFURL: URL
        public let studyNoteURL: URL
        public let flowchartURL: URL
        public let shortcutsNoteURL: URL
        public let showcaseNoteURL: URL?

        public init(
            folderURL: URL,
            welcomeNoteURL: URL,
            samplePDFURL: URL,
            studyNoteURL: URL,
            flowchartURL: URL,
            shortcutsNoteURL: URL,
            showcaseNoteURL: URL? = nil
        ) {
            self.folderURL = folderURL
            self.welcomeNoteURL = welcomeNoteURL
            self.samplePDFURL = samplePDFURL
            self.studyNoteURL = studyNoteURL
            self.flowchartURL = flowchartURL
            self.shortcutsNoteURL = shortcutsNoteURL
            self.showcaseNoteURL = showcaseNoteURL
        }
    }

    public enum Error: Swift.Error, LocalizedError {
        case pdfGenerationFailed

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .pdfGenerationFailed:
                return language.localized(
                    en: "Failed to generate the sample starter PDF.",
                    zh: "生成示例入门 PDF 失败。",
                    ja: "サンプルのスタートガイド PDF の生成に失敗しました。"
                )
            }
        }
    }

    public static func createStarterGuide(
        in root: URL,
        language: Language
    ) async throws -> Result {
        let fm = FileManager.default
        let names = StarterGuideFileNames.forLanguage(language)
        let folderURL = try allocateStarterGuideFolder(in: root, baseFolderName: names.folder, fileManager: fm)
        let welcomeName = names.welcome
        let pdfName = names.pdf
        let studyName = names.study
        let flowName = names.flow
        let shortcutsName = names.shortcuts
        let showcaseName = names.showcase
        let welcomeURL = folderURL.appendingPathComponent(welcomeName)
        let pdfURL = folderURL.appendingPathComponent(pdfName)
        let studyURL = folderURL.appendingPathComponent(studyName)
        let flowURL = folderURL.appendingPathComponent(flowName, isDirectory: true)
        let shortcutsURL = folderURL.appendingPathComponent(shortcutsName)
        let showcaseURL = folderURL.appendingPathComponent(showcaseName)

        let welcomeStem = welcomeURL.deletingPathExtension().lastPathComponent
        let studyStem = studyURL.deletingPathExtension().lastPathComponent
        let shortcutsStem = shortcutsURL.deletingPathExtension().lastPathComponent
        let showcaseStem = showcaseURL.deletingPathExtension().lastPathComponent
        let encodedPDFName = encodeRelativeFilename(pdfName)

        let welcomeText = welcomeMarkdown(
            language: language,
            pdfFilename: pdfName,
            encodedPDFName: encodedPDFName,
            studyStem: studyStem,
            flowFilename: flowName,
            shortcutsStem: shortcutsStem,
            showcaseStem: showcaseStem
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(welcomeText.utf8), to: welcomeURL)

        let pdfData = try generateSamplePDFData(language: language)
        try LeafspanCoordinatedFileIO.coordinatedWrite(pdfData, to: pdfURL)

        let studyText = studyNoteMarkdown(
            language: language,
            welcomeStem: welcomeStem,
            shortcutsStem: shortcutsStem,
            pdfFilename: pdfName,
            encodedPDFName: encodedPDFName
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(studyText.utf8), to: studyURL)

        let shortcutsText = shortcutsMarkdown(
            language: language,
            welcomeStem: welcomeStem,
            studyStem: studyStem
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(shortcutsText.utf8), to: shortcutsURL)

        let showcaseText = showcaseMarkdown(
            language: language,
            welcomeStem: welcomeStem,
            flowFilename: flowName
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(showcaseText.utf8), to: showcaseURL)

        let descriptor = starterFlowchartDescriptor(language: language)
        let store = LeafspanInkPackageStore(rootURL: flowURL)
        try await store.createDocument(descriptor)

        return Result(
            folderURL: folderURL,
            welcomeNoteURL: welcomeURL,
            samplePDFURL: pdfURL,
            studyNoteURL: studyURL,
            flowchartURL: flowURL,
            shortcutsNoteURL: shortcutsURL,
            showcaseNoteURL: showcaseURL
        )
    }

    static func entryExists(atPath path: String, fileManager: FileManager) -> Bool {
        if fileManager.fileExists(atPath: path) {
            return true
        }
        // Treat dangling symlinks as occupied so createDirectory never fails or traverses them.
        return (try? fileManager.attributesOfItem(atPath: path)) != nil
    }

    private static func encodeRelativeFilename(_ filename: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "#?%")
        return filename.addingPercentEncoding(withAllowedCharacters: allowed) ?? filename
    }

    // MARK: - Markdown Content

    private static func welcomeMarkdown(
        language: Language,
        pdfFilename: String,
        encodedPDFName: String,
        studyStem: String,
        flowFilename: String,
        shortcutsStem: String,
        showcaseStem: String
    ) -> String {
        if language == .japanese {
            return LeafspanStarterGuideJapaneseContent.japaneseWelcomeMarkdown(
                pdfFilename: pdfFilename,
                encodedPDFName: encodedPDFName,
                studyStem: studyStem,
                flowFilename: flowFilename,
                shortcutsStem: shortcutsStem,
                showcaseStem: showcaseStem
            )
        }
        if language == .simplifiedChinese {
            return """
            # 欢迎使用 Leafspan

            Leafspan 是一个以**本地纯文件**为核心的知识工作台：默认提供**所见即所得**无干扰写作（可一键切换经典源码）、**三端离线语音闪记**（Mac `⌃⌥Space` / iPhone 按住麦克风 1 秒直存）、**PDF 双栏框选摘录**、思维导图与无限画布白板，所有文件都直接保存在你自己的文件夹中，零云端锁定。

            ## 1. 一键体验：Markdown 秒变思维导图
            - 点击顶部工具栏的**思维导图图标**，这篇文档会立刻展开为可交互思维导图。
            - 在导图中按 `Tab` 新增子节点、`Enter` 新增同级节点，修改会实时写回这份 Markdown 源码。

            ### 为什么选择纯文件投影？
            - 零重复维护：大纲、正文与思维导图共用同一份 `.md`
            - 跨工具互通：支持导入/导出 MindNode、XMind 与 OPML
            - 节点联动：可从导图分支直接派生关联笔记

            ## 2. PDF 精读、批注与双向引文闭环
            - 打开本目录中的 `\(pdfFilename)` 即可立刻体验：
              - **选中文本高亮与批注**：支持 4 色高亮与文字批注（iPad 端同时支持下划线、删除线、便利贴与 Apple Pencil 手写 Ink 批注）。
              - **边读边记与拖拽摘录**：开启分栏对照学习，将 PDF 选区直接「添加到学习笔记」或拖拽进 Markdown，自动生成带页码锚点的引用。
              - **点击回跳原文**：点开已准备好的示例笔记 [[\(studyStem)]]，或直接点击下方引文 [p.1][pdf-1]，即可跳回 PDF 对应页码。
              - **一键汇总导出（Pro）**：在 PDF 批注面板中，可将整份文档的高亮与笔记汇总导出为结构化 Markdown。

            > 证据驱动的精读工作流：每一条笔记都能精准追溯到 PDF 原文页码与选区。[p.1][pdf-1]

            ## 3. 富媒体 Markdown：公式、图表与双向链接
            想一眼看全所有排版能力？直接打开 [[\(showcaseStem)]]（包含 5 种提示框、分段函数公式、4 类 Mermaid 图表、3 语言代码高亮与宽表）。

            Leafspan 原生离线渲染数学公式与 Mermaid 图表（无需联网）：

            行内公式如 $E = mc^2$，以及块级公式：

            $$
            \\text{Knowledge} = \\sum_{i=1}^{n} \\text{Evidence}_i \\times \\text{Synthesis}_i
            $$

            ```mermaid
            flowchart LR
                A[PDF 精读批注] --> B[Markdown 笔记与引文]
                B <--> C[思维导图投影]
                B <--> D[无限画布白板]
            ```

            - 在编辑器输入 `/flow`、`/seq`、`/arch`、`/canvas` 或 `/link` 可快速插入流程图模板、交互画布与跨文档双链；在 Mermaid 或公式卡片点击展开即可全屏缩放查看与导出，点击 **生成可拖拽白板并嵌入 (.leafnote)（Pro）** 可在同目录生成白板并嵌入当前笔记（原 Mermaid 保留）。
            - 原生支持 **GFM 提示框**、**脚注**[^1] 与 **对齐表格预览**，三端所见即所得一致渲染。
            - 使用 `[[笔记名]]` 建立双向链接，三端均支持图形化管理 YAML 标签，并在检查器查看**反向链接**与**局部知识图谱**。
            - 文件重命名或移动目录时，Leafspan 会自动维护工作区内的双链引用。

            > [!TIP]
            > 在任意块级提示中使用 `[!NOTE]`、`[!TIP]`、`[!IMPORTANT]`、`[!WARNING]` 或 `[!CAUTION]`，光标移开后会自动呈现彩色语义卡片。

            ## 4. 统一分栏与无限画布白板
            - **统一分栏**：Mac 按 `⌘\\` 一键切换分栏（编辑+预览、导图+源码或 PDF 对照学习），侧栏按住 **`⌥ + 点击`** [[\(shortcutsStem)]] 可直接并排打开；iPad 端可在文档顶栏开启伴读分屏。
            - **无限画布流程图**：打开 `\(flowFilename)`，体验手绘风流程图、11 种图形、四向拖拽连线与 4 套整体风格一键切换（iPad 端支持 Apple Pencil 自由书写与手写 OCR 转 Markdown）。

            | 常用场景 | 推荐入口 | 快捷键（Mac） |
            | --- | --- | --- |
            | 快速打开文件 | 左下角搜索图标 | `⌘P` |
            | 全库检索（含扩展本地目录） | 全局搜索 | `⌘⇧F` |
            | 开关分栏 / PDF 对照学习 | 顶部「分栏视图」图标 | `⌘\\` |
            | 帮助、功能导览与快捷键 | 左下角 `?` 或「帮助」菜单 | `⌘/` |

            - [x] 打开这份上手指南并切换为思维导图看一眼
            - [ ] 打开 `\(pdfFilename)` 试着划一段高亮并添加到 [[\(studyStem)]]
            - [ ] 打开 `\(flowFilename)` 试试切换整体手绘风格，或直接点击下方嵌入画布卡片：

            ![[\(flowFilename)#page-1|产品思考流程]]

            > 提示：本指南存放在独立子文件夹中，熟悉后可随时删除，不会影响你的任何原有文件。

            [pdf-1]: \(encodedPDFName)#page=1
            [^1]: 脚注定义与引用在 macOS、iPadOS 与 iPhone 的所见即所得编辑器中均支持即时解析与轻量样式高亮。
            """
        }

        return """
        # Welcome to Leafspan

        Leafspan is a **local-first** knowledge workspace: write in clean **Live Preview** by default (or switch to Classic Source in one click), capture thoughts with **offline voice quick capture** (Mac `⌃⌥Space` / iPhone hold-to-talk), study PDFs with box excerpts, and sketch on infinite whiteboards—all stored as plain files across Mac, iPad, and iPhone.

        ## 1. One Click: Markdown to Mind Map
        - Click the **Mind Map** icon in the toolbar to project this note into an interactive mind map.
        - Press `Tab` for a child topic or `Enter` for a sibling—every edit syncs straight back to this Markdown file.

        ### Why Plain-File Projection?
        - Single source of truth across Outline, Markdown, and Mind Map
        - Portable interchange with MindNode, XMind, and OPML
        - Create linked sub-notes directly from mind map branches

        ## 2. PDF Reading, Annotations & Evidence Citations
        - Open `\(pdfFilename)` in this folder to try the full PDF study loop:
          - **Highlight & Annotate**: 4 highlight colors plus study comments (iPadOS also supports Underline, StrikeOut, Sticky Notes, and Apple Pencil Ink markup).
          - **Side-by-Side Study & Drag Citations**: Open a companion study note and quote or drag selected PDF text straight into Markdown with page-anchored citations.
          - **Click-Back to Source**: Open [[\(studyStem)]], or click this reference [p.1][pdf-1] to jump directly to Page 1 of the sample PDF.
          - **Highlights Export (Pro)**: Compile all PDF highlights and notes into a structured Markdown summary in one click.

        > Evidence-linked study: every insight in your Markdown notes stays anchored to its exact PDF page and passage.[p.1][pdf-1]

        ## 3. Rich Markdown: Math, Diagrams & Backlinks
        Want to see every formatting capability at a glance? Open [[\(showcaseStem)]] for all 5 callouts, piecewise math, 4 Mermaid diagram types, 3 syntax-highlighted languages, and a wide aligned table.

        Leafspan renders KaTeX math and Mermaid diagrams completely offline:

        Inline math like $E = mc^2$ and display equations:

        $$
        \\text{Knowledge} = \\sum_{i=1}^{n} \\text{Evidence}_i \\times \\text{Synthesis}_i
        $$

        ```mermaid
        flowchart LR
            A[PDF Highlights] --> B[Markdown Study Notes]
            B <--> C[Mind Map Projection]
            B <--> D[Whiteboard Canvas]
        ```

        - Type `/flow`, `/seq`, `/arch`, `/canvas`, or `/link` in Markdown for instant templates and cross-document links. Expand any Mermaid or math block for fullscreen zoom and export, or convert any Mermaid diagram into a draggable `.leafnote` canvas (Pro).
        - Native **GFM callouts**, **footnotes**[^1], and **aligned table previews** render consistently in Live Preview across Mac, iPad & iPhone.
        - Link notes with `[[Note Name]]`, manage YAML tags visually across Mac, iPad & iPhone, and inspect **Backlinks** and the **Local Graph**.
        - Renaming or moving files automatically keeps workspace links intact.

        > [!TIP]
        > Use `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, or `[!CAUTION]` inside any blockquote—Leafspan renders it as a clean semantic callout card as soon as your cursor moves away.

        ## 4. Unified Split View & Infinite Whiteboard
        - **Unified Split View**: On Mac, press `⌘\\` for Edit+Preview, Mind Map+Source, or PDF Study, or hold **`⌥ + Click`** on [[\(shortcutsStem)]] in the sidebar to open beside. On iPad, use the companion split button in the document bar.
        - **Flowchart Whiteboard**: Open `\(flowFilename)` to try Excalidraw-style shapes, drag-to-connect handles, and 4 whole-diagram themes (plus Apple Pencil handwriting & OCR to Markdown on iPad).

        | Workflow | Entry | Shortcut (Mac) |
        | --- | --- | --- |
        | Quick Open | Bottom-left search button | `⌘P` |
        | Global Search (incl. Extra Libraries) | Global Search | `⌘⇧F` |
        | Toggle Split / PDF Study | Toolbar Split View button | `⌘\\` |
        | Help & Shortcuts Center | Bottom-left `?` or Help menu | `⌘/` |

        - [x] Switch this guide into Mind Map view
        - [ ] Open `\(pdfFilename)`, add a highlight, and quote it into [[\(studyStem)]]
        - [ ] Open `\(flowFilename)` and switch the whole-diagram visual theme, or tap the embedded canvas card below:

        ![[\(flowFilename)#page-1|Product Thinking Flow]]

        > Tip: This starter folder is completely self-contained. Delete it anytime when you are done exploring.

        [pdf-1]: \(encodedPDFName)#page=1
        [^1]: Footnote references and definitions render with subtle inline styling in Live Preview across macOS, iPadOS, and iPhone.
        """
    }

    private static func studyNoteMarkdown(
        language: Language,
        welcomeStem: String,
        shortcutsStem: String,
        pdfFilename: String,
        encodedPDFName: String
    ) -> String {
        if language == .japanese {
            return LeafspanStarterGuideJapaneseContent.japaneseStudyNoteMarkdown(
                welcomeStem: welcomeStem,
                shortcutsStem: shortcutsStem,
                pdfFilename: pdfFilename,
                encodedPDFName: encodedPDFName
            )
        }
        if language == .simplifiedChinese {
            return """
            # PDF 阅读学习笔记（示例）

            返回总览：[[\(welcomeStem)]] · 查看快捷键：[[\(shortcutsStem)]]

            这份笔记演示了 Leafspan 的 **PDF ↔ Markdown 双向证据链**：点击下方带页码的引文标签，可直接定位到 `\(pdfFilename)` 的对应页面。

            ## 第 1 页摘录：本地优先的精读闭环

            > Leafspan 将标准 Markdown、PDF 文献与手绘白板统一在同一本地目录中，让每一次划词批注都能沉淀为可检索、可回溯的长期知识。[p.1][pdf-1]

            - **我的批注**：不需要导入专有数据库，原文件始终归自己所有；配合分栏模式可以一边读论文一边写总结。

            ## 第 2 页摘录：从碎片高亮到结构化输出

            > 通过页码引文回跳、已引用区域高亮与一键批注汇总导出，零散的 PDF 划线可以快速转化为结构化笔记与思维导图。[p.2][pdf-2]

            - **动手试一试**：
              1. 在左侧打开 `\(pdfFilename)`，或在当前页面开启分栏对照。
              2. 选中 PDF 第 2 页的任意一句话，尝试添加黄色高亮并写一条批注。
              3. 点击「添加到学习笔记」（或在 Mac 端直接拖拽选区到本文件），观察自动生成的引文锚点。

            [pdf-1]: \(encodedPDFName)#page=1
            [pdf-2]: \(encodedPDFName)#page=2
            """
        }

        return """
        # PDF Study Notes (Sample)

        Back to overview: [[\(welcomeStem)]] · Shortcuts: [[\(shortcutsStem)]]

        This note demonstrates Leafspan's **PDF ↔ Markdown evidence loop**. Click any page reference tag below to jump straight to that page in `\(pdfFilename)`.

        ## Page 1 Excerpt: Local-First Study Loop

        > Leafspan unites plain Markdown, PDFs, and whiteboards inside one local folder so every highlight becomes searchable, verifiable long-term knowledge.[p.1][pdf-1]

        - **Study takeaway**: No proprietary vault import required—your original files stay untouched while split view lets you read and synthesize side by side.

        ## Page 2 Excerpt: From Highlights to Structured Output

        > Page-anchored citations, cited-region highlights on PDF pages, and one-click highlight export turn scattered reading marks into structured notes and mind maps.[p.2][pdf-2]

        - **Try it yourself**:
          1. Open `\(pdfFilename)` side by side with this note.
          2. Select any sentence on Page 2, apply a highlight color, and add a short comment.
          3. Choose **Add to Study Note** (or drag the selection directly into this Markdown file on Mac) to insert a live citation link.

        [pdf-1]: \(encodedPDFName)#page=1
        [pdf-2]: \(encodedPDFName)#page=2
        """
    }

    private static func shortcutsMarkdown(
        language: Language,
        welcomeStem: String,
        studyStem: String
    ) -> String {
        if language == .japanese {
            return LeafspanStarterGuideJapaneseContent.japaneseShortcutsMarkdown(
                welcomeStem: welcomeStem,
                studyStem: studyStem
            )
        }
        if language == .simplifiedChinese {
            return """
            # 快捷键与进阶能力

            返回总览：[[\(welcomeStem)]] · PDF 学习示例：[[\(studyStem)]]

            ## 1. 全局导航与统一分栏（Mac）
            - `⌘P`：快速打开任意笔记、PDF 或白板
            - `⌘⇧F`：全局全文检索（支持中文与扩展本地资料库）
            - `⌘\\`：智能开关分栏（编辑+预览 / 导图+源码 / PDF 对照学习）
            - `⌥⌘\\`：交换左右分栏位置
            - `⌥ + 点击` 侧栏文件：直接在右侧分栏并排打开
            - `⌘/`：随时打开完整「帮助与快捷键」面板

            ## 2. PDF 阅读与批注工作流
            - **划词高亮与批注**：在 PDF 中选中文本弹出浮条，一键 4 色高亮或添加文字批注。
            - **引用到 Markdown**：在浮条点击「添加到学习笔记」，或在 Mac 上直接**按住选区拖拽**到右侧笔记，自动生成 `[p.N][pdf-N]` 引文。
            - **批注面板与汇总导出（Pro）**：点击 PDF 顶栏「批注」按钮集中浏览/跳转/删除批注，并支持一键导出为带页码引文的 Markdown。
            - **iPad Apple Pencil 批注**：支持高亮、下划线、删除线、便利贴与自由手写 Ink 批注，开启「仅 Apple Pencil」后手指可直接翻页缩放不误触。

            ## 3. 思维导图与跨格式互操作
            - `Tab` / `↩`：新增子节点 / 同级节点；`⌫` 删除分支
            - **导入与导出（Pro）**：支持 MindNode（`.mindnode`）、XMind（`.xmind`）与 OPML 导入导出，以及导出高清 PDF。
            - **导图派生笔记**：右键节点可一键新建关联 Markdown 笔记并自动建立双链。

            ## 4. 无限画布流程图白板（`.leafnote`）
            - **双击空白处**：原位新建节点并立即输入；**双击节点**原位编辑
            - `H / V / A`：移动画布 / 框选多选 / 连线工具（按住空格随时平移）
            - `R / D / O / T / S`：快速插入流程框 / 判断 / 起止 / 文本 / 便签
            - `Tab`：从选中节点派生相连下一步；`⌥ + 拖拽` 快速复制节点
            - `⌘0` / `⌘1`：重置 100% / 适配全图；支持导出 Mermaid、PNG、PDF
            - **iPad 手写 OCR（Pro）**：在手写页中可将 Apple Pencil 笔迹一键识别并转为 Markdown 笔记。

            ## 5. 阅读主题与扩展本地知识库
            - **社区阅读主题 v2**：在外观设置中自定义字体、配色与版式，并支持导入/导出分享主题包。
            - **扩展本地检索库（Mac Pro）**：在设置 → 全局搜索中添加额外的本地文件夹，嵌入式 Rust 搜索引擎会离线建立全文索引（无需登录或后台服务）。
            """
        }

        return """
        # Shortcuts & Advanced Workflows

        Back to overview: [[\(welcomeStem)]] · PDF study sample: [[\(studyStem)]]

        ## 1. Navigation & Unified Split View (Mac)
        - `⌘P`: Quick Open any note, PDF, or whiteboard
        - `⌘⇧F`: Full-text global search (including extra local libraries)
        - `⌘\\`: Smart toggle Split View (Edit+Preview / Mind Map+Source / PDF Study)
        - `⌥⌘\\`: Swap left and right split panes
        - `⌥ + Click` in sidebar: Open any file beside the current pane
        - `⌘/`: Open the full Help & Shortcuts Center anytime

        ## 2. PDF Reading & Annotation Workflows
        - **Highlight & Comment**: Select text in any PDF to apply 4 highlight colors or attach a study note.
        - **Cite into Markdown**: Click **Add to Study Note** in the selection popover—or **drag selected PDF text** straight into a Markdown pane on Mac—to insert `[p.N][pdf-N]` citations.
        - **Annotations Drawer & Export (Pro)**: Review, jump to, or delete all highlights from the PDF Notes button, and compile them into a Markdown summary in one click.
        - **iPad Apple Pencil Markup**: Supports Highlight, Underline, StrikeOut, Sticky Notes, and smooth freehand Ink with an Apple Pencil Only toggle for effortless finger scrolling.

        ## 3. Mind Maps & Interchange
        - `Tab` / `↩`: Add child / sibling node; `⌫`: delete branch
        - **Import & Export (Pro)**: Exchange outlines with MindNode (`.mindnode`), XMind (`.xmind`), and OPML, or export vector PDFs.
        - **Linked Notes**: Spawn a linked Markdown note directly from any mind map branch.

        ## 4. Flowchart Whiteboard (`.leafnote`)
        - **Double-click canvas / node**: Create a node at cursor or edit inline
        - `H / V / A`: Move & Pan / Box Select / Arrow (hold Space to pan anytime)
        - `R / D / O / T / S`: Quick-add Process / Decision / Start-End / Text / Sticky
        - `Tab`: Add connected next step; `⌥ + Drag`: duplicate node
        - `⌘0` / `⌘1`: Reset zoom to 100% / Fit all shapes; export Mermaid, PNG, or PDF
        - **Handwriting OCR (iPad Pro)**: Convert Apple Pencil handwritten notes directly into editable Markdown.

        ## 5. Community Themes & Extra Search Libraries
        - **Community Reading Themes v2**: Customize typography and palettes in Appearance settings, and import/export portable theme packs.
        - **Additional Indexed Libraries (Mac Pro)**: Add extra local folders in Search settings to index them offline with the embedded Rust search engine—no account or server required.
        """
    }

    private static func showcaseMarkdown(
        language: Language,
        welcomeStem: String,
        flowFilename: String
    ) -> String {
        if language == .japanese {
            return LeafspanStarterGuideJapaneseContent.japaneseShowcaseMarkdown(
                welcomeStem: welcomeStem,
                flowFilename: flowFilename
            )
        }
        if language == .simplifiedChinese {
            return """
            ---
            tags:
              - Leafspan
              - 排版展示
              - Markdown
            ---

            # 富媒体排版展示厅

            返回总览：[[\(welcomeStem)]]

            这篇文档集中展示了 Leafspan 离线原生渲染的全部富媒体元素：语义提示框、行内与块级公式、4 类 Mermaid 图表、多语言代码高亮、宽对齐表格、嵌套任务清单与嵌入式白板卡片。

            ## 1. 五种 GFM 语义提示框

            > [!NOTE]
            > 用于补充背景说明、术语定义或参考来源。

            > [!TIP]
            > 输入 `/flow`、`/seq` 或 `/canvas` 可快速插入流程图模板与白板。

            > [!IMPORTANT]
            > 所有笔记与白板均以纯本地文件保存，无专有数据库锁定。

            > [!WARNING]
            > 大型 Mermaid 图表支持滚动延迟加载，快速滚动时优先保持文字帧率稳定。

            > [!CAUTION]
            > 移动或重命名文档请尽量在 Leafspan 内操作，以便自动维护双向链接。

            ## 2. 数学公式（KaTeX 离线渲染）

            行内公式采用斜体衬线排版，例如 $E = mc^2$、$\\alpha + \\beta = \\gamma$ 与 $O(n \\log n)$。

            分段函数块级公式：

            $$
            f(x) = \\begin{cases}
            x^2 + 1 & x \\ge 0 \\\\
            -x + 2 & x < 0
            \\end{cases}
            $$

            ## 3. 四类 Mermaid 图表

            ### 流程图（Flowchart）

            ```mermaid
            flowchart TD
                A[PDF 精读] --> B{是否沉淀?}
                B -->|是| C[Markdown 笔记]
                B -->|待整理| D[语音闪记]
                C --> E[思维导图]
                C --> F[.leafnote 白板]
            ```

            ### 时序图（Sequence Diagram）

            ```mermaid
            sequenceDiagram
                participant U as 用户
                participant E as 编辑器
                participant P as 预览引擎
                U->>E: 打开长文档
                E->>P: 首屏渐进渲染
                P-->>U: 秒开文字与大纲
                P->>P: 驻留后按需加载图表
            ```

            ### 状态图（State Diagram）

            ```mermaid
            stateDiagram-v2
                [*] --> 草稿
                草稿 --> 整理中: 补充双链
                整理中 --> 已归档: 导出或引用
                已归档 --> [*]
            ```

            ### 甘特图（Gantt Chart）

            ```mermaid
            gantt
                title 知识项目推进示例
                dateFormat YYYY-MM-DD
                section 收集与阅读
                PDF 文献精读 :a1, 2026-01-01, 5d
                语音闪记整理 :a2, after a1, 3d
                section 输出
                编写专题笔记 :b1, after a2, 4d
                绘制白板总览 :b2, after b1, 2d
            ```

            ## 4. 多语言代码语法高亮

            ```swift
            struct NoteSummary: Identifiable {
                let id: UUID
                let title: String
                let wordCount: Int
            }
            ```

            ```sql
            SELECT folder_name, COUNT(*) AS note_count
            FROM documents
            WHERE updated_at >= DATE('now', '-30 days')
            GROUP BY folder_name
            ORDER BY note_count DESC;
            ```

            ```typescript
            export function formatCitation(file: string, page: number): string {
              return `[p.${page}](${encodeURIComponent(file)}#page=${page})`;
            }
            ```

            ## 5. 对齐宽表格与嵌套清单

            | 模块 | 渲染方式 | 离线可用 | 导出支持 | 适用场景 |
            | :--- | :---: | :---: | :---: | :--- |
            | 语义提示框 | 原生解析 | 是 | Markdown | 结论强调、风险提示 |
            | 数学公式 | KaTeX 离线引擎 | 是 | PDF / PNG | 论文推导、算法分析 |
            | Mermaid 图表 | 本地 SVG 渲染 | 是 | PNG / 画布 | 架构、时序、排期 |
            | `.leafnote` 白板 | 矢量画布 | 是 | PNG / PDF | 自由推演、手绘草图 |

            - [x] 检查 YAML Frontmatter 标签渲染
              - [x] 验证 5 种 GFM 提示框颜色与图标
              - [x] 验证 4 类 Mermaid 图表与滚动流畅度
            - [ ] 尝试把任意 Mermaid 图表转为可拖拽白板

            ## 6. 嵌入式白板画布卡片

            ![[\(flowFilename)#page-1|产品思考流程]]

            ## 7. 三类链接样式与悬停对照

            - 外部网络链接：[Leafspan 官网](https://moretea-lab.tech)（实线下划线，悬停提示在浏览器中打开）
            - 内部文档链接：[[\(welcomeStem)|返回欢迎概览]]（虚线下划线 + 胶囊底色，悬停提示在 Leafspan 中打开）
            - 当前文档锚点：[回到对齐宽表格](#5-对齐宽表格与嵌套清单)（点线下划线，悬停提示跳转到当前文档章节）
            """
        }

        return """
        ---
        tags:
          - Leafspan
          - Showcase
          - Markdown
        ---

        # Rich Formatting Showcase

        Back to overview: [[\(welcomeStem)]]

        This document brings together Leafspan's offline rich Markdown elements in one place: all 5 semantic callouts, inline and piecewise math, 4 Mermaid diagram types, multi-language syntax highlighting, a wide aligned table, nested checklists, and an embedded whiteboard card.

        ## 1. All 5 GFM Semantic Callouts

        > [!NOTE]
        > Use notes for background context, definitions, or references.

        > [!TIP]
        > Type `/flow`, `/seq`, or `/canvas` to insert diagrams and whiteboards instantly.

        > [!IMPORTANT]
        > All notes and canvases live as plain local files with zero database lock-in.

        > [!WARNING]
        > Heavy Mermaid diagrams defer mounting briefly during fast scrolling to keep text smooth.

        > [!CAUTION]
        > Rename or move files inside Leafspan whenever possible so backlinks stay updated.

        ## 2. Math (Offline KaTeX)

        Inline math renders with italic serif typography, such as $E = mc^2$, $\\alpha + \\beta = \\gamma$, and $O(n \\log n)$.

        Piecewise display formula:

        $$
        f(x) = \\begin{cases}
        x^2 + 1 & x \\ge 0 \\\\
        -x + 2 & x < 0
        \\end{cases}
        $$

        ## 3. Four Mermaid Diagram Types

        ### Flowchart

        ```mermaid
        flowchart TD
            A[Read PDF] --> B{Worth keeping?}
            B -->|Yes| C[Markdown Note]
            B -->|Later| D[Voice Capture]
            C --> E[Mind Map]
            C --> F[.leafnote Canvas]
        ```

        ### Sequence Diagram

        ```mermaid
        sequenceDiagram
            participant U as User
            participant E as Editor
            participant P as Preview Engine
            U->>E: Open long note
            E->>P: Progressive head render
            P-->>U: Show text immediately
            P->>P: Hydrate diagrams on dwell
        ```

        ### State Diagram

        ```mermaid
        stateDiagram-v2
            [*] --> Draft
            Draft --> Linked: Add wikilinks
            Linked --> Archived: Cite or export
            Archived --> [*]
        ```

        ### Gantt Chart

        ```mermaid
        gantt
            title Knowledge Project Timeline
            dateFormat YYYY-MM-DD
            section Research
            PDF reading :a1, 2026-01-01, 5d
            Voice capture review :a2, after a1, 3d
            section Synthesis
            Write synthesis note :b1, after a2, 4d
            Sketch overview canvas :b2, after b1, 2d
        ```

        ## 4. Syntax-Highlighted Code Blocks

        ```swift
        struct NoteSummary: Identifiable {
            let id: UUID
            let title: String
            let wordCount: Int
        }
        ```

        ```sql
        SELECT folder_name, COUNT(*) AS note_count
        FROM documents
        WHERE updated_at >= DATE('now', '-30 days')
        GROUP BY folder_name
        ORDER BY note_count DESC;
        ```

        ```typescript
        export function formatCitation(file: string, page: number): string {
          return `[p.${page}](${encodeURIComponent(file)}#page=${page})`;
        }
        ```

        ## 5. Wide Aligned Table & Nested Checklists

        | Feature | Rendering | Offline | Export | Best For |
        | :--- | :---: | :---: | :---: | :--- |
        | Semantic Callouts | Native | Yes | Markdown | Key takeaways, warnings |
        | Math Formulas | Offline KaTeX | Yes | PDF / PNG | Derivations, complexity |
        | Mermaid Diagrams | Local SVG | Yes | PNG / Canvas | Architecture, timelines |
        | `.leafnote` Canvas | Vector whiteboard | Yes | PNG / PDF | Freeform diagramming |

        - [x] Verify YAML frontmatter tags
          - [x] Check all 5 GFM callout colors and icons
          - [x] Verify 4 Mermaid diagram types while scrolling
        - [ ] Try converting any Mermaid diagram into a draggable whiteboard

        ## 6. Embedded Whiteboard Card

        ![[\(flowFilename)#page-1|Product Thinking Flow]]

        ## 7. Link Types & Hover Comparison

        - External web link: [Leafspan Website](https://moretea-lab.tech) (solid underline; hover shows browser action)
        - Internal workspace link: [[\(welcomeStem)|Back to Welcome Overview]] (dashed underline + pill tint; hover shows open-in-Leafspan action)
        - Same-document anchor: [Jump to Wide Aligned Table](#5-wide-aligned-table--nested-checklists) (dotted underline; hover shows in-document jump)
        """
    }

    // MARK: - Runtime 2-Page Sample PDF Generator (CoreGraphics + CoreText)

    public static func generateSamplePDFData(isChinese: Bool) throws -> Data {
        try generateSamplePDFData(language: isChinese ? .simplifiedChinese : .english)
    }

    public static func generateSamplePDFData(language: Language) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4 portrait

        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw Error.pdfGenerationFailed
        }

        let pages = samplePDFPages(language: language)
        for (idx, page) in pages.enumerated() {
            ctx.beginPDFPage(nil)
            drawSamplePDFPage(page, pageNumber: idx + 1, totalPages: pages.count, in: ctx, bounds: mediaBox)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let result = data as Data
        guard result.count > 100 else {
            throw Error.pdfGenerationFailed
        }
        return result
    }

    struct SamplePDFSection {
        let heading: String
        let paragraphs: [String]
        let callout: String?
    }

    struct SamplePDFPage {
        let kicker: String
        let title: String
        let subtitle: String
        let sections: [SamplePDFSection]
        let footer: String
    }

    private static func samplePDFPages(language: Language) -> [SamplePDFPage] {
        if language == .japanese {
            return LeafspanStarterGuideJapaneseContent.japaneseSamplePDFPages()
        }
        if language == .simplifiedChinese {
            return [
                SamplePDFPage(
                    kicker: "LEAFSPAN STARTER SAMPLE · PAGE 1 / 2",
                    title: "PDF 精读、批注与双向引文体验样本",
                    subtitle: "这是一份内置的可选文本 PDF。你可以直接在这里划词高亮、写批注，并练习把摘录引用到 Markdown 学习笔记。",
                    sections: [
                        SamplePDFSection(
                            heading: "1. 试试划词高亮与添加批注",
                            paragraphs: [
                                "请用鼠标或手指选中下面这句话：Leafspan 将标准 Markdown、PDF 文献与手绘白板统一在同一本地目录中，让每一次划词批注都能沉淀为可检索、可回溯的长期知识。",
                                "选中后，点击浮条中的 4 种颜色圆点即可高亮，点击「添加批注」可以记录你的想法。在 iPad 端，还支持下划线、删除线、页面便利贴以及 Apple Pencil 自由手写批注（开启仅限 Pencil 模式后，手指可直接滚动缩放页面）。"
                            ],
                            callout: "小练习：选中上方加粗语义段落并添加黄色高亮，然后点击顶栏「批注」查看刚刚创建的记录。"
                        ),
                        SamplePDFSection(
                            heading: "2. 分栏对照学习与拖拽引文",
                            paragraphs: [
                                "点击工具栏的分栏图标（Mac 快捷键 ⌘\\）或打开同目录中的「03-PDF阅读学习笔记.md」，即可实现左侧读 PDF、右侧记笔记的沉浸式对照布局。",
                                "在 Mac 上，选中任意 PDF 文本后可以直接按住选区拖入右侧 Markdown 编辑器，或在浮条点击「添加到学习笔记」；Leafspan 会自动插入干净的引用块与页码参考链接 [p.1][pdf-1]，随时点击即可精准跳回原文位置。"
                            ],
                            callout: nil
                        )
                    ],
                    footer: "Leafspan · 本地优先个人知识工作台 · 第 1 页"
                ),
                SamplePDFPage(
                    kicker: "LEAFSPAN STARTER SAMPLE · PAGE 2 / 2",
                    title: "从碎片划线到结构化知识沉淀",
                    subtitle: "继续体验第 2 页的跨页回跳、已引用区域回显、一键批注汇总导出与跨设备协作。",
                    sections: [
                        SamplePDFSection(
                            heading: "3. 双向证据链与已引用区域回显",
                            paragraphs: [
                                "当你在 Markdown 笔记中引用了本 PDF 的某一页或某段选区后，点击笔记中的 [p.2][pdf-2] 标签即可直接跳到本页。同时，PDF 页面会自动标记已被笔记引用的区域（Cited Regions），让你一眼分辨哪些重点已经消化沉淀。",
                                "通过页码引文回跳、已引用区域高亮与一键批注汇总导出，零散的 PDF 划线可以快速转化为结构化笔记与思维导图。"
                            ],
                            callout: "小练习：选中上一句并添加到「03-PDF阅读学习笔记.md」，再点击新生成的 [p.2] 链接测试回跳。"
                        ),
                        SamplePDFSection(
                            heading: "4. 一键汇总导出与跨设备同步",
                            paragraphs: [
                                "阅读完一整篇论文或书籍章节后，打开 PDF 顶栏的「批注」抽屉即可按页码浏览所有高亮与想法；解锁 Leafspan Pro 后，点击「导出批注为 Markdown」即可一键生成带完整页码引文的读书摘要，并可随时一键投影为思维导图。",
                                "所有文件均为标准本地 .md / .pdf / .leafnote，只需将工作区放在 iCloud Drive 中，即可在 Mac 与 iPad 之间自然衔接阅读与写作。"
                            ],
                            callout: nil
                        )
                    ],
                    footer: "Leafspan · 本地优先个人知识工作台 · 第 2 页"
                )
            ]
        }

        return [
            SamplePDFPage(
                kicker: "LEAFSPAN STARTER SAMPLE · PAGE 1 / 2",
                title: "PDF Reading, Annotations & Citation Sample",
                subtitle: "This is a real selectable-text PDF generated locally. Try highlighting sentences, adding study comments, and quoting passages into Markdown.",
                sections: [
                    SamplePDFSection(
                        heading: "1. Try Highlighting & Adding a Study Note",
                        paragraphs: [
                            "Select this sentence to try it out: Leafspan unites plain Markdown, PDFs, and whiteboards inside one local folder so every highlight becomes searchable, verifiable long-term knowledge.",
                            "Choose any of the 4 highlight colors from the selection bar, or tap Add Note to record a thought. On iPadOS, you can also add Underlines, StrikeOuts, Sticky Notes, and smooth Apple Pencil Ink markup (enable Pencil Only to scroll effortlessly with your finger)."
                        ],
                        callout: "Try it: Highlight the sentence above in yellow, then open the Notes button in the PDF toolbar to inspect your annotation."
                    ),
                    SamplePDFSection(
                        heading: "2. Side-by-Side Study & Drag Citations",
                        paragraphs: [
                            "Toggle Split View (⌘\\ on Mac) or open 03-PDF Study Notes Sample.md beside this PDF to read on the left and synthesize on the right.",
                            "Click Add to Study Note—or drag selected text directly into the Markdown editor on Mac—to insert a clean blockquote with a page-anchored reference [p.1][pdf-1] that jumps straight back to the source passage."
                        ],
                        callout: nil
                    )
                ],
                footer: "Leafspan · Local-First Knowledge Workspace · Page 1"
            ),
            SamplePDFPage(
                kicker: "LEAFSPAN STARTER SAMPLE · PAGE 2 / 2",
                title: "From Scattered Highlights to Structured Knowledge",
                subtitle: "Explore Page 2 to test cross-page citation jump-back, cited regions, one-click highlight export, and Mac + iPad workflows.",
                sections: [
                    SamplePDFSection(
                        heading: "3. Evidence Loop & Cited Regions",
                        paragraphs: [
                            "Whenever a Markdown note cites a passage in this PDF, clicking [p.2][pdf-2] brings you right back to this page. Leafspan also tracks cited regions so you can immediately see which passages have already been synthesized into notes.",
                            "Page-anchored citations, cited-region highlights on PDF pages, and one-click highlight export turn scattered reading marks into structured notes and mind maps."
                        ],
                        callout: "Try it: Select the sentence above, send it to 03-PDF Study Notes Sample.md, and click the generated [p.2] link to jump back."
                    ),
                    SamplePDFSection(
                        heading: "4. Compile Highlights & Sync Naturally",
                        paragraphs: [
                            "After finishing a paper or chapter, open the PDF Notes drawer to review every highlight in order. With Leafspan Pro, export all annotations into a linked Markdown summary in one click—then toggle Mind Map view to organize your takeaways visually.",
                            "Because everything stays as standard .md, .pdf, and .leafnote files, placing your folder in iCloud Drive keeps your Mac and iPad effortlessly in sync."
                        ],
                        callout: nil
                    )
                ],
                footer: "Leafspan · Local-First Knowledge Workspace · Page 2"
            )
        ]
    }

    private struct SamplePDFPalette {
        let background: CGColor
        let accent: CGColor
        let ink: CGColor
        let muted: CGColor
        let rule: CGColor
        let calloutFill: CGColor

        static let editorial: SamplePDFPalette = {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            return SamplePDFPalette(
                background: CGColor(colorSpace: colorSpace, components: [0.992, 0.988, 0.978, 1.0])!,
                accent: CGColor(colorSpace: colorSpace, components: [0.16, 0.45, 0.36, 1.0])!,
                ink: CGColor(colorSpace: colorSpace, components: [0.12, 0.13, 0.15, 1.0])!,
                muted: CGColor(colorSpace: colorSpace, components: [0.38, 0.41, 0.45, 1.0])!,
                rule: CGColor(colorSpace: colorSpace, components: [0.86, 0.85, 0.82, 1.0])!,
                calloutFill: CGColor(colorSpace: colorSpace, components: [0.94, 0.97, 0.95, 1.0])!
            )
        }()
    }

    private static func drawSamplePDFPage(
        _ page: SamplePDFPage,
        pageNumber: Int,
        totalPages: Int,
        in ctx: CGContext,
        bounds: CGRect
    ) {
        let palette = SamplePDFPalette.editorial
        let marginX: CGFloat = 54
        let contentWidth = bounds.width - marginX * 2

        // Warm editorial paper background and top accent bar
        ctx.setFillColor(palette.background)
        ctx.fill(bounds)
        ctx.setFillColor(palette.accent)
        ctx.fill(CGRect(x: 0, y: bounds.height - 6, width: bounds.width, height: 6))

        var cursorY = drawSamplePDFHeader(
            page,
            in: ctx,
            bounds: bounds,
            marginX: marginX,
            contentWidth: contentWidth,
            palette: palette
        )

        for section in page.sections {
            cursorY = drawSamplePDFSection(
                section,
                in: ctx,
                marginX: marginX,
                topY: cursorY,
                contentWidth: contentWidth,
                palette: palette
            )
        }

        drawSamplePDFFooter(
            page.footer,
            pageNumber: pageNumber,
            totalPages: totalPages,
            in: ctx,
            bounds: bounds,
            marginX: marginX,
            contentWidth: contentWidth,
            palette: palette
        )
    }

    private static func drawSamplePDFHeader(
        _ page: SamplePDFPage,
        in ctx: CGContext,
        bounds: CGRect,
        marginX: CGFloat,
        contentWidth: CGFloat,
        palette: SamplePDFPalette
    ) -> CGFloat {
        var cursorY = bounds.height - 54
        cursorY = drawTextBlock(
            page.kicker,
            font: LeafspanSketchFont.ctFont(for: .sans, size: 9.5, bold: true),
            color: palette.accent,
            lineSpacing: 3,
            in: ctx,
            x: marginX,
            topY: cursorY,
            width: contentWidth
        ) - 10
        cursorY = drawTextBlock(
            page.title,
            font: LeafspanSketchFont.ctFont(for: .sans, size: 22, bold: true),
            color: palette.ink,
            lineSpacing: 5,
            in: ctx,
            x: marginX,
            topY: cursorY,
            width: contentWidth
        ) - 10
        cursorY = drawTextBlock(
            page.subtitle,
            font: LeafspanSketchFont.ctFont(for: .sans, size: 11.5, bold: false),
            color: palette.muted,
            lineSpacing: 5,
            in: ctx,
            x: marginX,
            topY: cursorY,
            width: contentWidth
        ) - 18

        ctx.setStrokeColor(palette.rule)
        ctx.setLineWidth(0.75)
        ctx.move(to: CGPoint(x: marginX, y: cursorY))
        ctx.addLine(to: CGPoint(x: bounds.width - marginX, y: cursorY))
        ctx.strokePath()
        return cursorY - 24
    }

    private static func drawSamplePDFSection(
        _ section: SamplePDFSection,
        in ctx: CGContext,
        marginX: CGFloat,
        topY: CGFloat,
        contentWidth: CGFloat,
        palette: SamplePDFPalette
    ) -> CGFloat {
        var cursorY = drawTextBlock(
            section.heading,
            font: LeafspanSketchFont.ctFont(for: .sans, size: 14.5, bold: true),
            color: palette.ink,
            lineSpacing: 4,
            in: ctx,
            x: marginX,
            topY: topY,
            width: contentWidth
        ) - 10

        for paragraph in section.paragraphs {
            cursorY = drawTextBlock(
                paragraph,
                font: LeafspanSketchFont.ctFont(for: .sans, size: 11.5, bold: false),
                color: palette.ink,
                lineSpacing: 6,
                in: ctx,
                x: marginX,
                topY: cursorY,
                width: contentWidth
            ) - 12
        }

        guard let callout = section.callout else {
            return cursorY - 12
        }

        let calloutPadX: CGFloat = 14
        let calloutPadY: CGFloat = 11
        let calloutFont = LeafspanSketchFont.ctFont(for: .sans, size: 10.5, bold: false)
        let calloutWidth = contentWidth - calloutPadX * 2 - 4
        let calloutHeight = measureTextBlockHeight(
            callout,
            font: calloutFont,
            lineSpacing: 5,
            width: calloutWidth
        )
        let boxHeight = calloutHeight + calloutPadY * 2
        let boxRect = CGRect(x: marginX, y: cursorY - boxHeight, width: contentWidth, height: boxHeight)

        ctx.setFillColor(palette.calloutFill)
        let rounded = CGPath(roundedRect: boxRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(rounded)
        ctx.fillPath()

        ctx.setFillColor(palette.accent)
        ctx.fill(CGRect(x: boxRect.minX, y: boxRect.minY, width: 3.5, height: boxRect.height))

        _ = drawTextBlock(
            callout,
            font: calloutFont,
            color: palette.accent,
            lineSpacing: 5,
            in: ctx,
            x: marginX + calloutPadX + 4,
            topY: cursorY - calloutPadY,
            width: calloutWidth
        )
        return cursorY - (boxHeight + 18)
    }

    private static func drawSamplePDFFooter(
        _ footer: String,
        pageNumber: Int,
        totalPages: Int,
        in ctx: CGContext,
        bounds: CGRect,
        marginX: CGFloat,
        contentWidth: CGFloat,
        palette: SamplePDFPalette
    ) {
        let footerY: CGFloat = 46
        ctx.setStrokeColor(palette.rule)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: marginX, y: footerY + 14))
        ctx.addLine(to: CGPoint(x: bounds.width - marginX, y: footerY + 14))
        ctx.strokePath()

        _ = drawTextBlock(
            "\(footer)   (\(pageNumber)/\(totalPages))",
            font: LeafspanSketchFont.ctFont(for: .sans, size: 9, bold: false),
            color: palette.muted,
            lineSpacing: 2,
            in: ctx,
            x: marginX,
            topY: footerY,
            width: contentWidth
        )
    }

    private static func makeAttributedString(
        _ text: String,
        font: CTFont,
        color: CGColor,
        lineSpacing: CGFloat
    ) -> NSAttributedString {
        var spacing = lineSpacing
        let paragraphStyle: CTParagraphStyle = withUnsafeBytes(of: &spacing) { rawBuffer in
            let setting = CTParagraphStyleSetting(
                spec: .lineSpacingAdjustment,
                valueSize: MemoryLayout<CGFloat>.size,
                value: rawBuffer.baseAddress!
            )
            return withUnsafePointer(to: setting) { ptr in
                CTParagraphStyleCreate(ptr, 1)
            }
        }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(rawValue: kCTParagraphStyleAttributeName as String): paragraphStyle
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }

    private static func measureTextBlockHeight(
        _ text: String,
        font: CTFont,
        lineSpacing: CGFloat,
        width: CGFloat
    ) -> CGFloat {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let black = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 1])!
        let attr = makeAttributedString(text, font: font, color: black, lineSpacing: lineSpacing)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attr.length),
            nil,
            CGSize(width: width, height: 2000),
            nil
        )
        return ceil(suggested.height) + 2
    }

    @discardableResult
    private static func drawTextBlock(
        _ text: String,
        font: CTFont,
        color: CGColor,
        lineSpacing: CGFloat,
        in ctx: CGContext,
        x: CGFloat,
        topY: CGFloat,
        width: CGFloat
    ) -> CGFloat {
        let attr = makeAttributedString(text, font: font, color: color, lineSpacing: lineSpacing)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attr.length),
            nil,
            CGSize(width: width, height: 2000),
            nil
        )
        let height = ceil(suggested.height) + 2
        let rect = CGRect(x: x, y: topY - height, width: width, height: height)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()

        return topY - height
    }

    // MARK: - Starter Flowchart (.leafnote)

    private static func starterFlowchartDescriptor(language: Language) -> LeafspanInkDocumentDescriptor {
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

        let startTitle: String
        let processTitle: String
        let decisionTitle: String
        let dbTitle: String
        let stickyTitle: String
        let mindMapEdge: String
        let whiteboardEdge: String
        switch language {
        case .simplifiedChinese:
            startTitle = "PDF 精读与高亮批注"
            processTitle = "Markdown 笔记与双链"
            decisionTitle = "梳理结构或画图？"
            dbTitle = "一键投影思维导图"
            stickyTitle = "试试顶部「风格」一键换主题！"
            mindMapEdge = "导图大纲"
            whiteboardEdge = "白板推演"
        case .japanese:
            startTitle = "PDF 精読＆ハイライト注釈"
            processTitle = "Markdown ノート＆双方向リンク"
            decisionTitle = "構成整理か図解か？"
            dbTitle = "ワンクリックでマインドマップ投影"
            stickyTitle = "上部「スタイル」で全体テーマを切替！"
            mindMapEdge = "マインドマップ"
            whiteboardEdge = "ホワイトボード"
        case .english:
            startTitle = "Read & Annotate PDFs"
            processTitle = "Synthesize in Markdown"
            decisionTitle = "Structure or Diagram?"
            dbTitle = "Live Mind Map View"
            stickyTitle = "Try switching whole-diagram style in the top bar!"
            mindMapEdge = "Mind Map"
            whiteboardEdge = "Whiteboard"
        }

        let nStart = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .rounded,
            title: startTitle,
            x: cx, y: cy - 190
        )
        let nProcess = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .rectangle,
            title: processTitle,
            x: cx, y: cy - 60
        )
        let nDecision = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .diamond,
            title: decisionTitle,
            x: cx, y: cy + 85
        )
        let nDB = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .database,
            title: dbTitle,
            x: cx - 210, y: cy + 235
        )
        let nSticky = LeafspanDiagramMutator.addNode(
            to: &descriptor, pageID: pageID, shape: .sticky,
            title: stickyTitle,
            x: cx + 220, y: cy + 235
        )

        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: nStart.id, to: nProcess.id, style: .curved)
        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: nProcess.id, to: nDecision.id, style: .curved)
        if let c1 = LeafspanDiagramMutator.connectNodes(
            in: &descriptor, pageID: pageID, from: nDecision.id, to: nDB.id, style: .curved
        ), let idx = descriptor.connectors.firstIndex(where: { $0.id == c1.id }) {
            descriptor.connectors[idx].label = mindMapEdge
        }
        if let c2 = LeafspanDiagramMutator.connectNodes(
            in: &descriptor, pageID: pageID, from: nDecision.id, to: nSticky.id, style: .curved
        ), let idx = descriptor.connectors.firstIndex(where: { $0.id == c2.id }) {
            descriptor.connectors[idx].label = whiteboardEdge
        }

        LeafspanDiagramMutator.applyThemePreset(.colorful, to: &descriptor, pageID: pageID)
        return descriptor
    }
}


private struct StarterGuideFileNames {
    let folder: String
    let welcome: String
    let pdf: String
    let study: String
    let flow: String
    let shortcuts: String
    let showcase: String

    static func forLanguage(_ language: LeafspanStarterGuideKit.Language) -> StarterGuideFileNames {
        switch language {
        case .simplifiedChinese:
            return StarterGuideFileNames(
                folder: "Leafspan 上手指南",
                welcome: "01-欢迎与核心工作流.md",
                pdf: "02-PDF批注与引文样本.pdf",
                study: "03-PDF阅读学习笔记.md",
                flow: "04-产品思考流程.leafnote",
                shortcuts: "05-快捷键与进阶能力.md",
                showcase: "06-富媒体排版展示厅.md"
            )
        case .japanese:
            return StarterGuideFileNames(
                folder: "Leafspan スタートガイド",
                welcome: "01-ようこそ＆基本ワークフロー.md",
                pdf: "02-PDF注釈と引用サンプル.pdf",
                study: "03-PDF学習ノートサンプル.md",
                flow: "04-プロダクト思考フロー.leafnote",
                shortcuts: "05-ショートカット＆応用ワークフロー.md",
                showcase: "06-リッチ書式ショーケース.md"
            )
        case .english:
            return StarterGuideFileNames(
                folder: "Leafspan Starter Guide",
                welcome: "01-Welcome & Core Workflows.md",
                pdf: "02-PDF Annotation & Citation Sample.pdf",
                study: "03-PDF Study Notes Sample.md",
                flow: "04-Product Thinking Flow.leafnote",
                shortcuts: "05-Shortcuts & Advanced Workflows.md",
                showcase: "06-Rich Formatting Showcase.md"
            )
        }
    }
}

private func allocateStarterGuideFolder(
    in root: URL,
    baseFolderName: String,
    fileManager fm: FileManager
) throws -> URL {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    var folderURL = root.appendingPathComponent(baseFolderName, isDirectory: true)
    var suffix = 2
    while true {
        if LeafspanStarterGuideKit.entryExists(atPath: folderURL.path, fileManager: fm) {
            folderURL = root.appendingPathComponent("\(baseFolderName) \(suffix)", isDirectory: true)
            suffix += 1
            continue
        }
        do {
            try fm.createDirectory(at: folderURL, withIntermediateDirectories: false)
            return folderURL
        } catch let error as NSError
            where (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError)
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST)) {
            folderURL = root.appendingPathComponent("\(baseFolderName) \(suffix)", isDirectory: true)
            suffix += 1
        }
    }
}
