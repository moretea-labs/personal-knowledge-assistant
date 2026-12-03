import AppKit
import XCTest
@testable import PKSNotes

final class WorkspaceChromeTests: XCTestCase {
    func testCompactFormattingMenuHasLocalizedVisibleActionLabel() {
        XCTAssertEqual(AppLanguage.english.text("Format"), "Format")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Format"), "格式")
    }

    func testPDFPageOnlyFallbackWarningExplainsQuoteIsNotSaved() {
        let warning = AppLanguage.pdfPageOnlySelectionWarningKey
        XCTAssertEqual(AppLanguage.english.text(warning), warning)
        XCTAssertEqual(
            AppLanguage.simplifiedChinese.text(warning),
            "此 PDF 选区无法精确高亮。只会保存指向所选内容起始页的链接，不会包含所选引文。请在单页中选择更短的内容，以启用精确高亮。"
        )
    }

    func testSplitPaneChromeKeepsHeadersCompactAndDistinct() {
        XCTAssertEqual(NotesGeometry.auxiliaryPanelHeaderHeight, 40)
    }

    func testCompactWindowKeepsPDFAndNoteWidthInsteadOfForcingInlineInspector() {
        let splitWidth = NotesGeometry.studySplitThreshold(showingMindMap: false)
        XCTAssertEqual(splitWidth, 820)
        XCTAssertFalse(NotesGeometry.fitsInlineAuxiliary(
            availableWidth: 852, minimumMainWidth: splitWidth
        ))
        XCTAssertTrue(NotesGeometry.fitsInlineAuxiliary(
            availableWidth: 1_200, minimumMainWidth: splitWidth
        ))
    }

    func testMindMapStudySplitNeedsMoreWidthBeforeShowingInspectorInline() {
        let splitWidth = NotesGeometry.studySplitThreshold(showingMindMap: true)
        XCTAssertEqual(splitWidth, 940)
        XCTAssertFalse(NotesGeometry.fitsInlineAuxiliary(
            availableWidth: 1_200, minimumMainWidth: splitWidth
        ))
        XCTAssertTrue(NotesGeometry.fitsInlineAuxiliary(
            availableWidth: 1_300, minimumMainWidth: splitWidth
        ))
    }

    func testMarkdownFormattingToolbarUsesTheDocumentTopInset() {
        XCTAssertEqual(NotesGeometry.markdownFormattingToolbarHeight, 32)
        XCTAssertEqual(NotesGeometry.markdownFormattingToolbarTarget, 30)
        XCTAssertEqual(NotesGeometry.markdownFormattingSymbolSize, 16)
        XCTAssertEqual(NotesGeometry.editorContentTopInset(showingFormattingToolbar: false),
                       NotesGeometry.documentInset)
        XCTAssertEqual(
            NotesGeometry.markdownFormattingToolbarHeight
                + NotesGeometry.editorContentTopInset(showingFormattingToolbar: true),
            NotesGeometry.documentInset
        )
        XCTAssertEqual(
            NotesGeometry.editorContentTopInset(showingFormattingToolbar: true),
            0
        )
    }

    @MainActor
    func testMarkdownEditorNativeTextMetricsAlignWithReadModeContentOrigin() {
        let textView = NSTextView()
        let initialLineFragmentPadding = textView.textContainer?.lineFragmentPadding
        XCTAssertEqual(initialLineFragmentPadding, 5)

        NotesGeometry.configureMarkdownEditorTextView(textView)

        let configuredTextContainerInset = textView.textContainerInset
        let configuredLineFragmentPadding = textView.textContainer?.lineFragmentPadding
        XCTAssertEqual(configuredTextContainerInset,
                       NSSize(width: 0, height: NotesGeometry.markdownSectionVerticalInset))
        XCTAssertEqual(configuredLineFragmentPadding,
                       NotesGeometry.markdownLineFragmentPadding)

        let previewContentTop = NotesGeometry.documentInset
            + NotesGeometry.markdownSectionVerticalInset
        XCTAssertEqual(
            NotesGeometry.editorContentTopInset(showingFormattingToolbar: false)
                + textView.textContainerInset.height,
            previewContentTop
        )
        XCTAssertEqual(
            NotesGeometry.markdownFormattingToolbarHeight
                + NotesGeometry.editorContentTopInset(showingFormattingToolbar: true)
                + textView.textContainerInset.height,
            previewContentTop
        )
    }

    func testStudyPaneChromeSurfaceAdaptsToSystemAppearance() throws {
        let color = NotesGeometry.toolbarSurfaceColor
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))

        var lightColor: NSColor?
        light.performAsCurrentDrawingAppearance {
            lightColor = color.usingColorSpace(.deviceRGB)
        }
        var darkColor: NSColor?
        dark.performAsCurrentDrawingAppearance {
            darkColor = color.usingColorSpace(.deviceRGB)
        }

        XCTAssertFalse(
            try XCTUnwrap(lightColor).isEqual(try XCTUnwrap(darkColor))
        )
    }

    func testWorkspaceSelectionAndFolderStateLabelsAreLocalized() {
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("New"), "新建")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("New Note…"), "新建笔记…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("New Mind Map…"), "新建思维导图…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("New Mind Map"), "新建思维导图")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("New Folder…"), "新建文件夹…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Workspace"), "工作区")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Choose Workspace…"), "选择工作区…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Add Workspace…"), "添加工作区…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Manage Workspaces…"), "管理工作区…")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Switch Workspace"), "切换工作区")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Workspace Actions"), "工作区操作")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Manage Workspaces"), "管理工作区")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Copy File Name"), "复制文件名")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Copy Absolute Path"), "复制绝对路径")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("More Actions"), "更多操作")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("File Actions"), "文件操作")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Rename Note"), "重命名笔记")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Double-click to rename"), "双击重命名")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Location"), "位置")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Expanded"), "已展开")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Collapsed"), "已折叠")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Activate to expand or collapse"), "激活以展开或折叠")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Draft"), "草稿")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Drafts"), "草稿")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Untitled"), "未命名")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("Save As…"), "另存为…")
        XCTAssertEqual(
            AppLanguage.simplifiedChinese.text("Save the mind map before using note links or source navigation."),
            "请先保存思维导图，再使用笔记链接或源位置跳转。"
        )
    }

    func testDocumentAndActionIconDimensionsUseStableDesignTokens() {
        XCTAssertEqual(NotesGeometry.documentInset, 32)
        XCTAssertEqual(NotesGeometry.symbolSize, 14)
        XCTAssertEqual(NotesGeometry.railSymbolSize, 19.5)
        XCTAssertEqual(NotesGeometry.toolbarTarget, 28)
    }
}
