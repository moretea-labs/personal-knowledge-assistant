import Foundation

public struct LeafspanFeatureGuideCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let titleEN: String
    public let titleZH: String
    public let titleJA: String
    public let summaryEN: String
    public let summaryZH: String
    public let summaryJA: String
    public let badgeEN: String?
    public let badgeZH: String?
    public let badgeJA: String?
    public let isPro: Bool

    public func title(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return titleEN
        case .simplifiedChinese: return titleZH
        case .japanese: return titleJA
        }
    }

    public func summary(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return summaryEN
        case .simplifiedChinese: return summaryZH
        case .japanese: return summaryJA
        }
    }

    public func badge(language: LeafspanStudyLanguage) -> String? {
        switch language {
        case .english: return badgeEN
        case .simplifiedChinese: return badgeZH
        case .japanese: return badgeJA
        }
    }

    public func title(chinese: Bool) -> String { title(language: chinese ? .simplifiedChinese : .english) }
    public func summary(chinese: Bool) -> String { summary(language: chinese ? .simplifiedChinese : .english) }
    public func badge(chinese: Bool) -> String? { badge(language: chinese ? .simplifiedChinese : .english) }
}

/// Shared v1.6 feature guide & What's New catalog rendered across macOS, iPadOS, and iPhone.
public enum LeafspanFeatureGuideCatalog {
    public static let cards: [LeafspanFeatureGuideCard] = [
        LeafspanFeatureGuideCard(
            id: "handwritingNotebooks",
            icon: "pencil.and.outline",
            titleEN: "Notebook Covers, Brush Presets & Audio Sync",
            titleZH: "手写笔记本封面、笔刷预设与伴随录音",
            titleJA: "ノート表紙、ブラシプリセット、音声同期録音",
            summaryEN: "Customize notebook covers and paper templates, save up to 6 favorite brush presets, record portable .m4a audio timelines alongside your ink notes, and search handwritten .leafnote pages offline (handwriting-to-Markdown conversion is included in Pro).",
            summaryZH: "支持精装封面与康奈尔等专业纸张模板、最多 6 组常用笔刷预设一键切换、便携 .m4a 伴随录音与时间戳书签回放，以及 .leafnote 离线全局检索（手写识别转 Markdown 属于 Pro 功能）。",
            summaryJA: "ハードカバーやコーネル式などの用紙テンプレート、最大 6 つのブラシプリセット、手書きノートに連動する .m4a 音声タイムライン録音、.leafnote のオフライン検索に対応しています（手書きの Markdown 変換は Pro 機能です）。",
            badgeEN: "v1.6 New",
            badgeZH: "v1.6 新增",
            badgeJA: "v1.6 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "privacyVersionExport",
            icon: "lock.shield",
            titleEN: "Biometric Lock, Version History & Export Center",
            titleZH: "生物识别锁、版本历史与导出打印中心",
            titleJA: "生体認証ロック、バージョン履歴、書き出しセンター",
            summaryEN: "Lock individual notes or the app with Face ID / Touch ID (automatically paused in Spotlight), browse non-destructive local version snapshots, resolve cloud conflicts visually, and export formatted PDFs, long images, or print via AirPrint.",
            summaryZH: "支持 Face ID / Touch ID 应用锁与单篇笔记锁（自动暂停 Spotlight 索引）、本地历史版本时间线回滚、云盘冲突可视化解决，以及含底纹 PDF / 长图导出与 AirPrint 打印。",
            summaryJA: "Face ID / Touch ID によるアプリロックや個別ノートロック（Spotlight インデックスを自動停止）、ローカルバージョン履歴の復元、クラウド競合のビジュアル解決、背景付き PDF・長画像書き出しや AirPrint 印刷に対応しています。",
            badgeEN: "v1.6 New",
            badgeZH: "v1.6 新增",
            badgeJA: "v1.6 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "nestedTagTaxonomy",
            icon: "tag.square",
            titleEN: "Nested Tags, Frontmatter Filters & Batch Tag Cleanup",
            titleZH: "嵌套标签树、Frontmatter 属性筛选与批量标签治理",
            titleJA: "階層タグツリー・フロントマター絞り込み＆一括タグ整理",
            summaryEN: "Organize notes with #parent/child nested tag trees, filter by YAML frontmatter properties (such as status:active), and safely rename, merge, or delete tags across your entire vault on Mac, iPad, and iPhone.",
            summaryZH: "支持 #父标签/子标签 多级树状浏览、YAML Frontmatter 属性快捷筛选（如 status:active），并在 Mac、iPad 与 iPhone 上安全执行全工作区批量重命名、合并去重与删除标签。",
            summaryJA: "#親タグ/子タグ の階層ツリー表示や YAML フロントマター属性（status:active など）による絞り込みに対応し、Mac・iPad・iPhone でワークスペース全体のタグ一括リネーム・統合・削除を安全に行えます。",
            badgeEN: "v1.6 New",
            badgeZH: "v1.6 新增",
            badgeJA: "v1.6 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "livePreview",
            icon: "sparkles.rectangle.stack",
            titleEN: "Live Preview & Dual-Mode Switch",
            titleZH: "所见即所得与经典源码切换",
            titleJA: "ライブプレビュー＆クラシックソース切替",
            summaryEN: "Write in clean live-rendered Markdown by default—inactive lines hide syntax, active lines reveal markers, GFM callouts ([!TIP]/[!WARNING]), footnotes ([^1]), and aligned tables render inline, and Mermaid/LaTeX blocks support fullscreen zoom & export. Switch to Classic Source & Split in one click.",
            summaryZH: "默认即时所见即所得渲染：非光标行隐藏语法、光标行轻量显现；原生支持 GFM 提示框（[!TIP]/[!WARNING]）、脚注（[^1]）、对齐表格预览，以及 Mermaid/公式全屏缩放与导出；保留「经典源码与分栏」一键无损切换。",
            summaryJA: "標準のライブプレビューでは非カーソル行の記法を隠し、選択行のみ記号を表示します。GFM コールアウト（[!TIP]/[!WARNING]）、脚注（[^1]）、整列テーブル、Mermaid/LaTeX の全画面ズームと書き出しに対応し、クラシックソース＆分割表示へもワンクリックで切り替えられます。",
            badgeEN: "v1.5 New",
            badgeZH: "v1.5 新增",
            badgeJA: "v1.5 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "voiceQuickCapture",
            icon: "mic.fill",
            titleEN: "Offline-First Voice Quick Capture",
            titleZH: "三端离线语音闪记与口述总结",
            titleJA: "オフライン優先の音声クイックキャプチャ",
            summaryEN: "Press ⌃⌥Space on Mac for a floating voice HUD, tap Dictate Summary in iPad/iPhone document & PDF toolbars, or hold to speak in iPhone Quick Capture and save in 1 second.",
            summaryZH: "Mac 支持 ⌃⌥Space 全局悬浮语音闪记，iPad 文档/PDF 工具栏一键口述总结，iPhone 首页与小组件支持 1 秒极速按住说话直存。",
            summaryJA: "Mac では ⌃⌥Space でフローティング音声入力、iPad/iPhone のドキュメントや PDF ツールバーから音声要約の口述入力ができ、iPhone のクイックキャプチャやウィジェットでは長押し録音で 1 秒保存できます。",
            badgeEN: "v1.5 New",
            badgeZH: "v1.5 新增",
            badgeJA: "v1.5 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "pdfStudyLinkage",
            icon: "doc.viewfinder",
            titleEN: "PDF Study Linkage, Box Excerpt & Mistakes",
            titleZH: "PDF 双栏研读、框选摘录与错题本",
            titleJA: "PDF 学習連携、範囲抜粋、復習ノート",
            summaryEN: "Read PDFs side by side with notes or .leafnote canvases, drag-box formulas or problems to insert crisp excerpts with clickable [p.N] backlinks, and collect items into a Mistake Note.",
            summaryZH: "支持左 PDF + 右笔记/画布双栏对照，框选题目与公式自动带可点击 [p.N] 页码回链，并支持一键加入错题本复盘。",
            summaryJA: "PDF とノートや .leafnote キャンバスを並べて学習し、数式や問題をドラッグ選択してクリック可能な [p.N] 逆リンク付き画像として抜粋したり、間違いノートにまとめて復習できます。",
            badgeEN: "v1.5 New",
            badgeZH: "v1.5 新增",
            badgeJA: "v1.5 新機能",
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "slashAndTags",
            icon: "wand.and.stars",
            titleEN: "Slash Commands & Visual YAML Tag Editor",
            titleZH: "斜杠快捷命令与图形化 YAML 标签管理",
            titleJA: "スラッシュコマンド＆ビジュアル YAML タグ管理",
            summaryEN: "Type /flow, /seq, /arch, /canvas, or /link in Markdown for instant templates and cross-document links, and manage YAML frontmatter tags visually on Mac, iPad, and iPhone.",
            summaryZH: "在 Markdown 中输入 /flow、/seq、/arch、/canvas 或 /link 即可插入流程图模板或跨文档双链；三端均支持图形化管理原文件 YAML 标签。",
            summaryJA: "Markdown で /flow、/seq、/arch、/canvas、/link を入力して図表テンプレートやドキュメント間リンクを即座に挿入でき、Mac・iPad・iPhone のすべてで YAML フロントマタータグを直感的に編集できます。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            badgeJA: "v1.4 新機能",
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "mermaidToCanvas",
            icon: "flowchart",
            titleEN: "Mermaid → Draggable Whiteboard (.leafnote)",
            titleZH: "Mermaid 派生可拖拽白板并嵌入",
            titleJA: "Mermaid → ドラッグ可能なホワイトボード (.leafnote)",
            summaryEN: "Click \"Create Draggable Whiteboard & Embed (.leafnote)\" on any Mermaid card to create a draggable whiteboard in the same folder, embed it below the Mermaid block (original code kept), and edit side by side.",
            summaryZH: "在任意 Mermaid 流程图卡片点击「生成可拖拽白板并嵌入 (.leafnote)」，在同目录生成白板并自动嵌入当前笔记下方（原 Mermaid 保留），分屏联动修改。",
            summaryJA: "Mermaid 図カードの「ドラッグ可能なホワイトボードを作成して埋め込む (.leafnote)」から同フォルダにホワイトボードを生成し、元のコードを残したままノート下部に埋め込んで分割編集できます。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            badgeJA: "v1.4 新機能",
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "crossDocLinkage",
            icon: "circle.hexagongrid",
            titleEN: "Cross-Document Backlinks & Local Graph",
            titleZH: "跨文档双向反链与局部知识图谱",
            titleJA: "ドキュメント間バックリンク＆ローカル知識グラフ",
            summaryEN: "Link Markdown notes, .leafnote whiteboards, and PDFs across folders. Inspect incoming backlinks and local knowledge graphs with automatic link maintenance on rename.",
            summaryZH: "自动追踪 Markdown、.leafnote 白板与 PDF 之间的跨文件夹双向反链与局部知识图谱，文件重命名或移动后自动维护引用。",
            summaryJA: "フォルダを跨いで Markdown ノート、.leafnote ホワイトボード、PDF の双方向バックリンクとローカル知識グラフを自動追跡し、名前変更や移動時もリンクを自動で維持します。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增",
            badgeJA: "v1.4 新機能",
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "localFirst",
            icon: "folder",
            titleEN: "Local-First Plain Files Across Mac, iPad & iPhone",
            titleZH: "本地纯文件 · Mac / iPad / iPhone 三端同步",
            titleJA: "ローカルファースト · Mac / iPad / iPhone で標準ファイルを同期",
            summaryEN: "Open any local, iCloud Drive, or system File Provider folder directly. Your Markdown, PDF, and .leafnote files always stay plain files with zero vendor lock-in.",
            summaryZH: "直接打开本地、iCloud Drive 或系统云盘目录，所有 Markdown、PDF 与 .leafnote 始终以标准纯文件保存，零云端锁定。",
            summaryJA: "ローカル、iCloud Drive、またはシステムの File Provider フォルダを直接開けます。Markdown、PDF、.leafnote はすべて標準ファイルのまま保存され、ロックインはありません。",
            badgeEN: nil,
            badgeZH: nil,
            badgeJA: nil,
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "mindMap",
            icon: "point.3.connected.trianglepath.dotted",
            titleEN: "Live Markdown ↔ Mind Map Projection",
            titleZH: "Markdown ↔ 思维导图实时双向同步",
            titleJA: "Markdown ↔ マインドマップのリアルタイム双方向同期",
            summaryEN: "Switch any Markdown note into an interactive mind map—edits write straight back to headings, with MindNode, XMind, and OPML import/export in Pro.",
            summaryZH: "任意 Markdown 一键切换为交互式思维导图，增删节点实时写回标题层级；Pro 支持 MindNode、XMind 与 OPML 无损互通。",
            summaryJA: "あらゆる Markdown ノートをワンクリックでインタラクティブなマインドマップに切り替え、編集内容をそのまま見出し階層に書き戻せます。Pro では MindNode、XMind、OPML の入出力にも対応します。",
            badgeEN: nil,
            badgeZH: nil,
            badgeJA: nil,
            isPro: true
        ),
        LeafspanFeatureGuideCard(
            id: "pdfCitations",
            icon: "doc.richtext",
            titleEN: "PDF Annotations, Drag Citations & Click-Back",
            titleZH: "PDF 精读批注、拖拽引文与页码回跳",
            titleJA: "PDF 注釈、ドラッグ引用、ページジャンプ",
            summaryEN: "Highlight PDFs in 4 colors, add text or Apple Pencil notes, and drag passages into Markdown to generate clickable [p.N] backlinks—free forever.",
            summaryZH: "支持 4 色高亮、文字与手写批注，拖拽摘录自动生成可点击 [p.N] 回跳锚点，基础精读批注永久免费。",
            summaryJA: "PDF を 4 色でハイライトし、テキストや Apple Pencil のメモを追加。抜粋を Markdown にドラッグしてクリック可能な [p.N] 逆リンクを生成できます（基本機能はずっと無料）。",
            badgeEN: nil,
            badgeZH: nil,
            badgeJA: nil,
            isPro: false
        ),
        LeafspanFeatureGuideCard(
            id: "splitAndSearch",
            icon: "rectangle.split.2x1",
            titleEN: "Unified Split View, Offline Math & Instant Search",
            titleZH: "统一分栏、离线公式与毫秒级全文检索",
            titleJA: "統合分割ビュー、オフライン数式、高速全文検索",
            summaryEN: "Edit side by side with preview, PDFs, or embedded whiteboards. Offline KaTeX math, Mermaid diagrams, and fast CJK full-text search across your workspace.",
            summaryZH: "支持编辑+预览、PDF 伴读与嵌入白板分屏；原生离线渲染 KaTeX 公式与 Mermaid 图表，并提供毫秒级中英文全文检索。",
            summaryJA: "プレビュー、PDF、埋め込みホワイトボードを並べて分割編集できます。KaTeX 数式と Mermaid 図表をオフラインで高速描画し、ワークスペース全体の CJK 全文検索を瞬時に実行します。",
            badgeEN: nil,
            badgeZH: nil,
            badgeJA: nil,
            isPro: false
        )
    ]
}
