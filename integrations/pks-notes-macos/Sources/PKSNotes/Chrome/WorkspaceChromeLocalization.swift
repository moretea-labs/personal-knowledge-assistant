import Foundation

/// Trilingual EN/ZH/JA copy helpers for the macOS workspace chrome, sidebar rail,
/// reading mode picker, PDF study note header, quick capture sheet, and split toolbar.
enum WorkspaceChromeCopy {
    static func proRailTooltip(_ language: AppLanguage) -> String {
        language.localized(
            en: "Leafspan Pro — One-Time Purchase",
            zh: "Leafspan Pro · 一次买断解锁三端",
            ja: "Leafspan Pro — 買い切りで全デバイス対応"
        )
    }

    static func splitUnavailableDuringPDFStudy(_ language: AppLanguage) -> String {
        language.localized(
            en: "Split is unavailable while PDF Study is open",
            zh: "PDF 学习模式下不提供第三栏分屏",
            ja: "PDF学習モード中は3ペイン分割を利用できません"
        )
    }

    static func revealInSidebar(_ folderHint: String, language: AppLanguage) -> String {
        language.localized(
            en: "Reveal in sidebar (\(folderHint))",
            zh: "在侧边栏定位（\(folderHint)）",
            ja: "サイドバーで表示 (\(folderHint))"
        )
    }

    static func newLinkedNoteMenuTitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "New Linked Note…",
            zh: "新建关联笔记…",
            ja: "新しい関連ノート…"
        )
    }

    static func pdfDarkFilterTitle(enabled: Bool, language: AppLanguage) -> String {
        if enabled {
            return language.localized(
                en: "Disable PDF Dark Filter",
                zh: "关闭 PDF 暗色护眼",
                ja: "PDFダークフィルターをオフ"
            )
        }
        return language.localized(
            en: "Enable PDF Dark Filter",
            zh: "开启 PDF 暗色护眼",
            ja: "PDFダークフィルターをオン"
        )
    }

    static func splitViewToolbarTooltip(_ language: AppLanguage) -> String {
        language.localized(
            en: "Split View (⌘\\ toggle, ⌥+Click sidebar note to open beside)",
            zh: "分栏视图（⌘\\ 快捷开关，⌥+点击侧栏文件直接分栏）",
            ja: "分割表示（⌘\\ で切り替え、⌥+クリックでサイドバーのノートを横に開く）"
        )
    }

    static func linkedNotesSection(_ language: AppLanguage) -> String {
        language.localized(
            en: "Linked Notes",
            zh: "已关联到此 PDF 的笔记",
            ja: "この PDF にリンクされたノート"
        )
    }

    static func newOrLinkAnotherNote(_ language: AppLanguage) -> String {
        language.localized(
            en: "New or Link Another Note…",
            zh: "新建或关联其他笔记…",
            ja: "新しいノートを作成またはリンク…"
        )
    }

    static func studyNotesCount(_ count: Int, language: AppLanguage) -> String {
        language.localized(
            en: "Study Notes (\(count))",
            zh: "关联笔记 (\(count))",
            ja: "関連ノート (\(count))"
        )
    }

    static func studyNotesMenuTooltip(_ language: AppLanguage) -> String {
        language.localized(
            en: "Open a linked study note or create a new one",
            zh: "快速打开已关联的学习笔记，或新建笔记",
            ja: "リンクされた学習ノートを開くか、新しく作成します"
        )
    }

    static func sidebarSelectedCount(_ count: Int, language: AppLanguage) -> String {
        language.localized(
            en: "\(count) selected",
            zh: "已选 \(count) 个文件",
            ja: "\(count) 件選択中"
        )
    }

    static func pdfMindMapBaseName(pdfStem: String, language: AppLanguage) -> String {
        language.localized(
            en: "\(pdfStem) - Mind Map",
            zh: "\(pdfStem) 思维导图",
            ja: "\(pdfStem) マインドマップ"
        )
    }

    static func seededStarterTemplatesMessage(_ language: AppLanguage) -> String {
        language.localized(
            en: "Created starter templates in Templates/",
            zh: "已在 Templates/ 创建示例模板",
            ja: "Templates/ にサンプルテンプレートを作成しました"
        )
    }

    static func pdfCaptureExistingNote(_ language: AppLanguage) -> String {
        language.localized(en: "Existing Note", zh: "加入已有笔记", ja: "既存のノート")
    }

    static func pdfCaptureNewNote(_ language: AppLanguage) -> String {
        language.localized(en: "New Note", zh: "新建笔记", ja: "新規ノート")
    }

    static func pdfCaptureCommentaryPlaceholder(_ language: AppLanguage) -> String {
        language.localized(
            en: "Add your commentary (optional)…",
            zh: "写下你的批注或想法（可选）…",
            ja: "メモやコメントを追加（任意）…"
        )
    }

    static func pdfCaptureNoteNameLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Note Name", zh: "新笔记名称", ja: "ノート名")
    }

    static func pdfCaptureNoteNamePlaceholder(_ language: AppLanguage) -> String {
        language.localized(en: "New note name…", zh: "输入新笔记名称…", ja: "新しいノート名…")
    }

    static func pdfCaptureSavesTo(folderDisplay: String, previewTitle: String, language: AppLanguage) -> String {
        language.localized(
            en: "Saves to: \(folderDisplay)/\(previewTitle).md",
            zh: "保存位置：\(folderDisplay)/\(previewTitle).md",
            ja: "保存先: \(folderDisplay)/\(previewTitle).md"
        )
    }

    static func pdfCaptureCancel(_ language: AppLanguage) -> String {
        language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")
    }

    static func pdfCaptureCreateAndAdd(_ language: AppLanguage) -> String {
        language.localized(en: "Create & Add", zh: "新建并加入", ja: "作成して追加")
    }

    static func pdfCaptureQuickAddLinked(_ language: AppLanguage) -> String {
        language.localized(
            en: "Quick-add to Linked Notes",
            zh: "点击直接加入已关联笔记",
            ja: "関連ノートにクイック追加"
        )
    }
}
