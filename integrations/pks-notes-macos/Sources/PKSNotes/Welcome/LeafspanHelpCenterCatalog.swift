import Foundation

/// Trilingual (EN / ZH-Hans / JA) shortcuts catalog and UI copy for `LeafspanHelpCenterView`.
enum LeafspanHelpCenterCatalog {
    struct ShortcutEntry: Identifiable, Equatable {
        let id: String
        let title: String
        let keys: String
        let detail: String?

        init(id: String? = nil, title: String, keys: String, detail: String?) {
            self.id = id ?? "\(title)|\(keys)"
            self.title = title
            self.keys = keys
            self.detail = detail
        }
    }

    struct ShortcutGroup: Identifiable, Equatable {
        let id: String
        let title: String
        let icon: String
        let items: [ShortcutEntry]
    }

    static func shortcutGroups(for language: AppLanguage) -> [ShortcutGroup] {
        [
            globalGroup(language: language),
            splitGroup(language: language),
            pdfGroup(language: language),
            markdownGroup(language: language),
            mindMapGroup(language: language),
            flowchartGroup(language: language)
        ]
    }

    static func filteredShortcutGroups(
        from groups: [ShortcutGroup],
        query: String
    ) -> [ShortcutGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return groups }
        return groups.compactMap { group in
            let matches = group.items.filter {
                $0.title.lowercased().contains(trimmed)
                    || $0.keys.lowercased().contains(trimmed)
                    || ($0.detail?.lowercased().contains(trimmed) ?? false)
                    || group.title.lowercased().contains(trimmed)
            }
            guard !matches.isEmpty else { return nil }
            return ShortcutGroup(id: group.id, title: group.title, icon: group.icon, items: matches)
        }
    }

    static func searchPlaceholder(language: AppLanguage) -> String {
        language.localized(
            en: "Filter shortcuts or actions…",
            zh: "筛选快捷键或操作…",
            ja: "ショートカットや操作を検索…"
        )
    }

    static func clearFilterLabel(language: AppLanguage) -> String {
        language.localized(en: "Clear filter", zh: "清空筛选词", ja: "検索をクリア")
    }

    static func emptySearchTitle(language: AppLanguage) -> String {
        language.localized(
            en: "No matching shortcuts",
            zh: "未找到匹配的快捷键",
            ja: "一致するショートカットがありません"
        )
    }

    static func clearFilterButtonTitle(language: AppLanguage) -> String {
        language.localized(en: "Clear Filter", zh: "清空筛选词", ja: "検索をクリア")
    }

    static func starterGuideHelpText(hasWorkspace: Bool, language: AppLanguage) -> String {
        if hasWorkspace {
            return language.localized(
                en: "Create a self-contained starter folder in the current workspace",
                zh: "在当前工作区新建独立的「Leafspan 上手指南」示例文件夹（不会覆盖已有文件）",
                ja: "現在のワークスペースに独立したスターターガイド用サンプルフォルダを作成します（既存ファイルは上書きしません）"
            )
        }
        return language.localized(
            en: "Open a local workspace folder first",
            zh: "请先打开一个本地工作区文件夹",
            ja: "先にローカルのワークスペースフォルダを開いてください"
        )
    }

    private static func globalGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "global",
            title: language.localized(en: "Navigation & Files", zh: "全局与导航", ja: "ナビゲーションとファイル"),
            icon: "command",
            items: [
                ShortcutEntry(title: language.localized(en: "Quick Open", zh: "快速打开文件", ja: "クイックオープン"), keys: "⌘P", detail: nil),
                ShortcutEntry(title: language.localized(en: "Search Workspace", zh: "搜索工作区", ja: "ワークスペースを検索"), keys: "⌘⇧F", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "Global Search (System-Wide)", zh: "全局搜索（系统级）", ja: "グローバル検索（システム全体）"),
                    keys: "⌃⌥P",
                    detail: language.localized(
                        en: "Enable in Settings → Search to search notes, PDFs, and apps anywhere",
                        zh: "在「设置 → 搜索」中开启，随时搜索笔记、PDF 与本机应用",
                        ja: "「設定 → 検索」で有効にすると、どこからでもノート・PDF・アプリを検索できます"
                    )
                ),
                ShortcutEntry(title: language.localized(en: "New Note", zh: "新建笔记", ja: "新規ノート"), keys: "⌘N", detail: nil),
                ShortcutEntry(title: language.localized(en: "New Folder", zh: "新建文件夹", ja: "新規フォルダ"), keys: "⇧⌘N", detail: nil),
                ShortcutEntry(title: language.localized(en: "New Mind Map", zh: "新建思维导图", ja: "新規マインドマップ"), keys: "⌥⌘N", detail: nil),
                ShortcutEntry(title: language.localized(en: "New Whiteboard", zh: "新建流程图白板", ja: "新規ホワイトボード"), keys: "⌥⌘W", detail: nil),
                ShortcutEntry(title: language.localized(en: "Help & Shortcuts", zh: "帮助与快捷键", ja: "ヘルプとショートカット"), keys: "⌘/", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "Global Voice Flash Capture", zh: "全局悬浮语音闪记", ja: "グローバル音声フラッシュキャプチャ"),
                    keys: "⌃⌥Space",
                    detail: language.localized(
                        en: "Open the offline voice HUD anywhere; Space pauses or resumes, Esc dismisses",
                        zh: "随时呼出离线语音速记窗；空格暂停或继续，Esc 收起",
                        ja: "どこからでもオフライン音声 HUD を呼び出します。Space で一時停止／再開、Esc で閉じます"
                    )
                )
            ]
        )
    }

    private static func splitGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "split",
            title: language.localized(en: "Unified Split View", zh: "统一分栏视图", ja: "統合分割ビュー"),
            icon: "rectangle.split.2x1",
            items: [
                ShortcutEntry(
                    title: language.localized(en: "Toggle Split View", zh: "智能开关分栏", ja: "分割ビューを切り替え"),
                    keys: "⌘\\",
                    detail: language.localized(
                        en: "Edit+Preview / Mind Map+Source / PDF Study",
                        zh: "Markdown 编辑+预览 / 导图+源码 / PDF 关联笔记",
                        ja: "編集+プレビュー / マインドマップ+ソース / PDF 学習ノート"
                    )
                ),
                ShortcutEntry(title: language.localized(en: "Swap Split Panes", zh: "交换左右分栏", ja: "左右ペインを入れ替え"), keys: "⌥⌘\\", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "Open Sidebar Note Beside", zh: "侧栏快速分栏打开", ja: "サイドバーのノートを横に開く"),
                    keys: language.localized(en: "⌥ + Click", zh: "⌥ + 点击", ja: "⌥ + クリック"),
                    detail: language.localized(
                        en: "Hold Option and click any sidebar note",
                        zh: "按住 Option 点击侧栏任意笔记",
                        ja: "Option キーを押しながらサイドバーの任意のノートをクリック"
                    )
                )
            ]
        )
    }

    private static func pdfGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "pdf",
            title: language.localized(en: "PDF Reading & Annotations", zh: "PDF 精读与批注", ja: "PDF 閲覧と注釈"),
            icon: "doc.richtext",
            items: [
                ShortcutEntry(
                    title: language.localized(en: "Highlight & Add Study Note", zh: "划词 4 色高亮 / 添加批注", ja: "テキスト選択で4色ハイライト／メモ追加"),
                    keys: language.localized(en: "Select Text", zh: "选中文本", ja: "テキスト選択"),
                    detail: language.localized(
                        en: "Pick a highlight color or add a note from the selection bar",
                        zh: "弹出浮条一键高亮或写批注，可在顶栏「批注」抽屉统一管理",
                        ja: "選択バーからハイライト色の選択やメモの追加ができ、上部の注釈パネルで一括管理できます"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Drag Citation to Study Note", zh: "拖拽摘录到 Markdown 笔记", ja: "引用を学習ノートへドラッグ"),
                    keys: language.localized(en: "Select & Drag", zh: "选中并拖拽", ja: "選択してドラッグ"),
                    detail: language.localized(
                        en: "Inserts a page-anchored [p.N][pdf-N] blockquote that jumps back to the source",
                        zh: "自动插入带页码选区锚点的 [p.N][pdf-N] 引文，点击可回跳原文",
                        ja: "ページアンカー付き [p.N][pdf-N] 引用を自動挿入し、クリックで該当箇所へ戻れます"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Export Highlights to Markdown (Pro)", zh: "一键汇总导出批注（Pro）", ja: "ハイライトを Markdown に書き出し（Pro）"),
                    keys: language.localized(en: "Notes → Export", zh: "批注抽屉 → 导出", ja: "注釈 → 書き出し"),
                    detail: language.localized(
                        en: "Compile all PDF highlights and comments into a linked Markdown summary",
                        zh: "将整份 PDF 的高亮与批注汇总生成结构化 Markdown 笔记",
                        ja: "PDF 全体のハイライトとメモをリンク付き Markdown ノートにまとめます"
                    )
                )
            ]
        )
    }

    private static func markdownGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "markdown",
            title: language.localized(en: "Markdown Editing", zh: "Markdown 写作", ja: "Markdown 編集"),
            icon: "doc.text",
            items: [
                ShortcutEntry(
                    title: language.localized(en: "Switch Live Preview / Classic Source", zh: "切换所见即所得 / 经典源码", ja: "ライブプレビュー／クラシックソースを切り替え"),
                    keys: "⌘⇧E",
                    detail: language.localized(
                        en: "Toggle cleanly between Live Preview and Classic Source",
                        zh: "一键在所见即所得与经典源码分栏之间无损切换",
                        ja: "ライブプレビューとクラシックソース分割表示をシームレスに切り替えます"
                    )
                ),
                ShortcutEntry(title: language.localized(en: "Read / Edit / Split Modes", zh: "阅读 / 编辑 / 分栏模式", ja: "閲覧／編集／分割モード"), keys: "⌘1 / ⌘2 / ⌘3", detail: nil),
                ShortcutEntry(title: language.localized(en: "Bold / Italic", zh: "加粗 / 斜体", ja: "太字／斜体"), keys: "⌘B / ⌘I", detail: nil),
                ShortcutEntry(title: language.localized(en: "Inline Code", zh: "行内代码", ja: "インラインコード"), keys: "⌘E", detail: nil),
                ShortcutEntry(title: language.localized(en: "Insert Link", zh: "插入链接", ja: "リンクを挿入"), keys: "⌘K", detail: nil),
                ShortcutEntry(title: language.localized(en: "Save Note", zh: "显式保存", ja: "ノートを保存"), keys: "⌘S", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "Slash Commands (Flowchart / Canvas / Link)", zh: "斜杠快捷插入（流程图/画布/双链）", ja: "スラッシュコマンド（図／キャンバス／リンク）"),
                    keys: "/flow · /canvas · /link",
                    detail: language.localized(
                        en: "Type / at line start for live-filtered templates, canvases, and links",
                        zh: "在行首输入 / 弹出实时过滤浮窗，支持 ↑↓ 选型与 Tab/回车插入",
                        ja: "行頭で / を入力するとテンプレート・キャンバス・リンクをリアルタイム絞り込みで挿入できます"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Visual YAML Tag Editor", zh: "图形化 YAML 标签管理", ja: "ビジュアル YAML タグ編集"),
                    keys: language.localized(en: "Right-Click → Manage Tags…", zh: "右键笔记 → 管理标签…", ja: "右クリック → タグを管理…"),
                    detail: language.localized(
                        en: "Writes tags straight into Markdown YAML frontmatter across all devices",
                        zh: "直接写入原 Markdown 文件顶部 Frontmatter，三端同步生效",
                        ja: "元の Markdown ファイルの YAML Frontmatter に直接書き込み、全デバイスで同期されます"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Mermaid → Interactive Canvas (Pro)", zh: "Mermaid 转交互式流程图画布（Pro）", ja: "Mermaid → 対話型キャンバス変換（Pro）"),
                    keys: language.localized(en: "Mermaid Toolbar", zh: "Mermaid 工具栏按钮", ja: "Mermaid ツールバー"),
                    detail: language.localized(
                        en: "Convert a Mermaid flowchart block into an editable .leafnote canvas",
                        zh: "一键将 Mermaid 流程图转为可拖拽 .leafnote 白板并分屏编辑",
                        ja: "Mermaid フローチャートを編集可能な .leafnote ホワイトボードへワンクリック変換します"
                    )
                )
            ]
        )
    }

    private static func mindMapGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "mindmap",
            title: language.localized(en: "Mind Map", zh: "思维导图", ja: "マインドマップ"),
            icon: "point.3.connected.trianglepath.dotted",
            items: [
                ShortcutEntry(title: language.localized(en: "Add Child / Sibling", zh: "新增子节点 / 同级节点", ja: "子ノード／兄弟ノードを追加"), keys: "Tab / ↩", detail: nil),
                ShortcutEntry(title: language.localized(en: "Delete Branch", zh: "删除选中分支", ja: "選択したブランチを削除"), keys: "⌫", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "Pan / Zoom Canvas", zh: "平移 / 缩放画布", ja: "キャンバスの移動／拡大縮小"),
                    keys: language.localized(en: "Scroll / ⌘+Scroll", zh: "滚轮 / ⌘+滚轮", ja: "スクロール / ⌘+スクロール"),
                    detail: nil
                )
            ]
        )
    }

    private static func flowchartGroup(language: AppLanguage) -> ShortcutGroup {
        ShortcutGroup(
            id: "flowchart",
            title: language.localized(en: "Flowchart Whiteboard", zh: "无限画布流程图", ja: "フローチャートホワイトボード"),
            icon: "square.on.circle",
            items: [
                ShortcutEntry(
                    title: language.localized(en: "Move & Pan / Box Select / Arrow", zh: "自由移动 / 框选多选 / 连线工具", ja: "移動＆パン／範囲選択／矢印ツール"),
                    keys: "H / V / A",
                    detail: language.localized(
                        en: "H (default): drag node to move, empty space to pan; V: marquee multi-select; Hold Space: force pan",
                        zh: "H 默认：拖节点移动、拖空白移画布；V 拖空白框选多选；按住空格随时强制平移画布",
                        ja: "H（既定）: ノード移動・余白でパン／V: ドラッグで複数選択／Space 長押し: 強制パン"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Quick Add Shapes", zh: "快速创建图形", ja: "図形をクイック追加"),
                    keys: "R / D / O / T / S",
                    detail: language.localized(
                        en: "Process / Decision / Start / Text / Sticky, or drag from dock onto canvas",
                        zh: "流程框 / 判断 / 开始结束 / 文本 / 便签；亦可从底栏直接拖到指定位置",
                        ja: "処理／分岐／開始・終了／テキスト／付箋を追加。下部ドックから直接ドラッグも可能です"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Create / Inline Edit", zh: "空白处建节点 / 原位编辑", ja: "空白で新規作成／インライン編集"),
                    keys: language.localized(en: "Double-Click", zh: "双击画布 / 双击节点", ja: "キャンバス／ノードをダブルクリック"),
                    detail: nil
                ),
                ShortcutEntry(
                    title: language.localized(en: "Option-Drag Duplicate", zh: "拖拽复制节点", ja: "Option+ドラッグで複製"),
                    keys: language.localized(en: "⌥ + Drag Node", zh: "⌥ + 拖拽节点", ja: "⌥ + ノードをドラッグ"),
                    detail: nil
                ),
                ShortcutEntry(
                    title: language.localized(en: "Nudge Selected Node", zh: "方向键微调位置", ja: "選択ノードを微調整"),
                    keys: language.localized(en: "↑ ↓ ← → / ⇧+Arrow", zh: "↑ ↓ ← → / ⇧+方向", ja: "↑ ↓ ← → / ⇧+矢印"),
                    detail: language.localized(
                        en: "4pt nudge, 16pt with Shift",
                        zh: "4pt 精细移动，按住 Shift 为 16pt",
                        ja: "4pt 単位で移動、Shift キー併用で 16pt"
                    )
                ),
                ShortcutEntry(
                    title: language.localized(en: "Add Connected Step", zh: "新增相连下一步", ja: "接続された次のステップを追加"),
                    keys: "Tab",
                    detail: language.localized(
                        en: "Or drag any of the 4 edge handles",
                        zh: "或拖拽节点四向锚点直接连线",
                        ja: "またはノード四方のアンカーからドラッグして接続"
                    )
                ),
                ShortcutEntry(title: language.localized(en: "Duplicate / Delete", zh: "复制 / 删除图形", ja: "図形を複製／削除"), keys: "⌘D / ⌫", detail: nil),
                ShortcutEntry(
                    title: language.localized(en: "100% / Fit All / Zoom Selection", zh: "重置 100% / 适配全图 / 聚焦选中", ja: "100%／全体表示／選択にズーム"),
                    keys: "⇧0 / ⇧1 / ⇧2",
                    detail: language.localized(
                        en: "Also supports ⌘0 / ⌘1 / + / -",
                        zh: "同时支持 ⌘0 / ⌘1 / + / -",
                        ja: "⌘0 / ⌘1 / + / - にも対応"
                    )
                ),
                ShortcutEntry(title: language.localized(en: "Undo / Redo", zh: "撤销 / 重做", ja: "取り消す／やり直す"), keys: "⌘Z / ⇧⌘Z", detail: nil)
            ]
        )
    }
}
