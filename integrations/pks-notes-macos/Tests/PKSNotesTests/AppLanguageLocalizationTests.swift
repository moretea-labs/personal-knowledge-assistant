import XCTest
@testable import LeafspanShared
@testable import PKSNotes

final class AppLanguageLocalizationTests: XCTestCase {
    func testJapaneseCaseAndLocaleResolution() {
        XCTAssertTrue(AppLanguage.allCases.contains(.japanese))
        XCTAssertEqual(AppLanguage.japanese.rawValue, "ja")
        XCTAssertEqual(AppLanguage.restored("ja"), .japanese)
        XCTAssertEqual(AppLanguage.japanese.locale.identifier, "ja")
    }

    func testResolveSystemLanguagePrioritizesJapaneseAndChinese() {
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["fr-FR"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: []), .english)
    }

    func testJapaneseTranslationsAndFallback() {
        XCTAssertEqual(AppLanguage.japanese.text("Language"), "言語")
        XCTAssertEqual(AppLanguage.japanese.text("Japanese"), "日本語")
        XCTAssertEqual(AppLanguage.japanese.text("Simplified Chinese"), "簡体字中国語")
        XCTAssertEqual(AppLanguage.japanese.text("Command Palette"), "コマンドパレット")
        XCTAssertEqual(AppLanguage.japanese.text("Unknown Key Sentinel"), "Unknown Key Sentinel")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Japanese"), "日本語")
    }

    func testSplitCatalogsPreserveParityAndConstantKeys() {
        let zhKeys = Set(AppLanguage.zhHans.keys)
        let jaKeys = Set(AppLanguage.ja.keys)
        XCTAssertEqual(zhKeys, jaKeys)
        XCTAssertGreaterThan(zhKeys.count, 800)

        // Constant key outside literal verify-localization.py regex must exist in both tables.
        let warningKey = AppLanguage.pdfPageOnlySelectionWarningKey
        XCTAssertNotEqual(AppLanguage.simplifiedChinese.text(warningKey), warningKey)
        XCTAssertNotEqual(AppLanguage.japanese.text(warningKey), warningKey)

        // Core + Feature partition spot checks across both locales.
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Appearance"), "外观")
        XCTAssertEqual(AppLanguage.japanese.text("Appearance"), "外観")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Version History"), "版本历史")
        XCTAssertEqual(AppLanguage.japanese.text("Version History"), "バージョン履歴")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Manual Snapshot"), "手动快照")
        XCTAssertEqual(AppLanguage.japanese.text("Manual Snapshot"), "手動スナップショット")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Before Restore"), "恢复前备份")
        XCTAssertEqual(AppLanguage.japanese.text("Before Restore"), "復元前")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Refresh"), "刷新")
        XCTAssertEqual(AppLanguage.japanese.text("Refresh"), "更新")
    }

    func testLocalizedInlineHelperAndCloudDownloadMenuTitle() {
        XCTAssertEqual(AppLanguage.english.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "Download")
        XCTAssertEqual(AppLanguage.simplifiedChinese.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "下载")
        XCTAssertEqual(AppLanguage.japanese.localized(en: "Download", zh: "下载", ja: "ダウンロード"), "ダウンロード")

        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .english),
            "Download Folder Locally (3)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .simplifiedChinese),
            "下载此文件夹到本地 (3)"
        )
        XCTAssertEqual(
            WorkspaceCloudDownloadActions.folderMenuTitle(for: .knownCount(3), language: .japanese),
            "このフォルダをローカルにダウンロード (3)"
        )
        XCTAssertNil(WorkspaceCloudDownloadActions.folderMenuTitle(for: .hidden, language: .japanese))
    }

    func testMacOSLanguageMapsToProPaywallAndStatusTranslations() {
        XCTAssertEqual(
            LeafspanProAccess.heroHeadline(language: .japanese),
            "買い切り1回で、Mac・iPad・iPhone の全 Pro 機能を開放。"
        )
        XCTAssertEqual(
            LeafspanProPurchaseStatusMessage.noPurchaseFound.localized(language: .japanese),
            AppLanguage.japanese.text(LeafspanProPurchaseStatusMessage.noPurchaseFound.rawValue)
        )
        XCTAssertEqual(
            LeafspanProPurchaseStatusMessage.purchaseFailed.localized(language: .japanese),
            AppLanguage.japanese.text(LeafspanProPurchaseStatusMessage.purchaseFailed.rawValue)
        )

        XCTAssertEqual(AppLanguage.english.studyLanguage, .english)
        XCTAssertEqual(AppLanguage.simplifiedChinese.studyLanguage, .simplifiedChinese)
        XCTAssertEqual(AppLanguage.japanese.studyLanguage, .japanese)
        XCTAssertEqual(LeafspanSlashCommand.heading1.localizedTitle(language: .japanese), "見出し 1")
        XCTAssertEqual(LeafspanMermaidTemplate.flowchart.localizedTitle(language: .japanese), "フローチャート (Flowchart)")
    }

    func testRichBlockDiagramTableAndExportTranslationsAcrossAllLanguages() {
        // Diagram surface & expanded viewer copy
        XCTAssertEqual(LeafspanDiagramCopy.showDiagram(.english), "Show diagram")
        XCTAssertEqual(LeafspanDiagramCopy.showDiagram(.simplifiedChinese), "显示图表")
        XCTAssertEqual(LeafspanDiagramCopy.showDiagram(.japanese), "図を表示")
        XCTAssertEqual(LeafspanDiagramCopy.convertToWhiteboard(.japanese), "ドラッグ可能なホワイトボードを作成して埋め込む (.leafnote)")
        XCTAssertEqual(LeafspanDiagramCopy.exportSVG(.japanese), "SVG を書き出す")
        XCTAssertEqual(LeafspanDiagramCopy.couldNotCopyRenderedDiagram(.japanese), "レンダリングされた図をコピーできませんでした。")
        XCTAssertEqual(DiagramExportError.rendererUnavailable.localizedDescription(language: .simplifiedChinese), "图表渲染器尚未就绪。")
        XCTAssertEqual(DiagramExportError.pngEncodingFailed.localizedDescription(language: .japanese), "レンダリングされた図を PNG にエンコードできませんでした。")

        // Live editor rich-block card & Visual Table Editor copy
        XCTAssertEqual(MacLiveRichBlockCopy.editTable(.english), "Edit Table")
        XCTAssertEqual(MacLiveRichBlockCopy.editTable(.simplifiedChinese), "编辑表格")
        XCTAssertEqual(MacLiveRichBlockCopy.editTable(.japanese), "テーブルを編集")
        XCTAssertEqual(MacLiveRichBlockCopy.defaultColumnTitle(index: 3, language: .japanese), "列 3")
        XCTAssertEqual(MacLiveRichBlockCopy.apply(.japanese), "適用")

        // Whiteboard embed node count & Markdown export copy
        XCTAssertEqual(LocalLeafnoteEmbedPreview.nodeCountLabel(count: 4, language: .english), "4 nodes")
        XCTAssertEqual(LocalLeafnoteEmbedPreview.nodeCountLabel(count: 4, language: .simplifiedChinese), "4 个节点")
        XCTAssertEqual(LocalLeafnoteEmbedPreview.nodeCountLabel(count: 4, language: .japanese), "4 ノード")
        XCTAssertEqual(MarkdownExportCopy.exportHTMLPanelTitle(.japanese), "HTML として書き出す")
        XCTAssertEqual(MarkdownExportCopy.exportPDFPanelTitle(.japanese), "PDF として書き出す")
        XCTAssertEqual(MarkdownExportCopy.untitledNote(.japanese), "無題のノート")
        XCTAssertEqual(MarkdownExportCopy.exportedPDF(filename: "Note.pdf", language: .japanese), "PDF を書き出しました: Note.pdf")
        XCTAssertEqual(MarkdownExportCopy.printFailed(message: "err", language: .japanese), "印刷に失敗しました: err")
        XCTAssertEqual(MarkdownPasteboardHelper.pasteAsPlainTextTitle(language: .english), "Paste as Plain Text")
        XCTAssertEqual(MarkdownPasteboardHelper.pasteAsPlainTextTitle(language: .simplifiedChinese), "粘贴为纯文本")
        XCTAssertEqual(MarkdownPasteboardHelper.pasteAsPlainTextTitle(language: .japanese), "プレーンテキストとしてペースト")
    }

    func testWorkspaceChromeRailStudyNoteAndPDFWorkflowCopyInAllLanguages() {
        // Sidebar rail tabs & Pro tooltip
        XCTAssertEqual(SidebarTab.shortNotes.localizedTitle(language: .english), "Short Notes")
        XCTAssertEqual(SidebarTab.shortNotes.localizedTitle(language: .simplifiedChinese), "短笔记")
        XCTAssertEqual(SidebarTab.shortNotes.localizedTitle(language: .japanese), "ショートノート")
        XCTAssertEqual(SidebarTab.tags.localizedTitle(language: .english), "Tags")
        XCTAssertEqual(SidebarTab.tags.localizedTitle(language: .simplifiedChinese), "标签")
        XCTAssertEqual(SidebarTab.tags.localizedTitle(language: .japanese), "タグ")
        XCTAssertEqual(WorkspaceChromeCopy.proRailTooltip(.japanese), "Leafspan Pro — 買い切りで全デバイス対応")

        // Reading mode picker & split toolbar tooltips
        XCTAssertEqual(
            WorkspaceChromeCopy.splitUnavailableDuringPDFStudy(.japanese),
            "PDF学習モード中は3ペイン分割を利用できません"
        )
        XCTAssertEqual(
            WorkspaceChromeCopy.splitViewToolbarTooltip(.japanese),
            "分割表示（⌘\\ で切り替え、⌥+クリックでサイドバーのノートを横に開く）"
        )

        // Study note header, PDF linked notes menu, & PDF dark filter
        XCTAssertEqual(WorkspaceChromeCopy.revealInSidebar("Papers", language: .japanese), "サイドバーで表示 (Papers)")
        XCTAssertEqual(WorkspaceChromeCopy.newLinkedNoteMenuTitle(.japanese), "新しい関連ノート…")
        XCTAssertEqual(WorkspaceChromeCopy.pdfDarkFilterTitle(enabled: false, language: .japanese), "PDFダークフィルターをオン")
        XCTAssertEqual(WorkspaceChromeCopy.pdfDarkFilterTitle(enabled: true, language: .japanese), "PDFダークフィルターをオフ")
        XCTAssertEqual(WorkspaceChromeCopy.linkedNotesSection(.japanese), "この PDF にリンクされたノート")
        XCTAssertEqual(WorkspaceChromeCopy.newOrLinkAnotherNote(.japanese), "新しいノートを作成またはリンク…")
        XCTAssertEqual(WorkspaceChromeCopy.studyNotesCount(2, language: .japanese), "関連ノート (2)")
        XCTAssertEqual(WorkspaceChromeCopy.studyNotesMenuTooltip(.japanese), "リンクされた学習ノートを開くか、新しく作成します")

        // PDF Quick Capture sheet, sidebar multi-select, PDF->Mind Map & starter templates
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureExistingNote(.japanese), "既存のノート")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureNewNote(.japanese), "新規ノート")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureCommentaryPlaceholder(.japanese), "メモやコメントを追加（任意）…")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureNoteNameLabel(.japanese), "ノート名")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureNoteNamePlaceholder(.japanese), "新しいノート名…")
        XCTAssertEqual(
            WorkspaceChromeCopy.pdfCaptureSavesTo(folderDisplay: "Reading", previewTitle: "Summary", language: .japanese),
            "保存先: Reading/Summary.md"
        )
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureCancel(.japanese), "キャンセル")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureCreateAndAdd(.japanese), "作成して追加")
        XCTAssertEqual(WorkspaceChromeCopy.pdfCaptureQuickAddLinked(.japanese), "関連ノートにクイック追加")
        XCTAssertEqual(WorkspaceChromeCopy.sidebarSelectedCount(3, language: .japanese), "3 件選択中")
        XCTAssertEqual(WorkspaceChromeCopy.pdfMindMapBaseName(pdfStem: "Paper", language: .japanese), "Paper マインドマップ")
        XCTAssertEqual(WorkspaceChromeCopy.seededStarterTemplatesMessage(.japanese), "Templates/ にサンプルテンプレートを作成しました")
    }
}
