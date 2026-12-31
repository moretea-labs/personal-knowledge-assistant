import AppKit
import SwiftUI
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
        XCTAssertEqual(NotesGeometry.auxiliaryPanelHeaderHeight, 38)
        XCTAssertEqual(NotesGeometry.secondaryToolbarHeight, 38)
        XCTAssertEqual(NotesGeometry.auxiliaryPanelHeaderHeight, NotesGeometry.secondaryToolbarHeight)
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
        XCTAssertEqual(NotesGeometry.markdownFormattingToolbarHeight, 38)
        XCTAssertEqual(NotesGeometry.markdownFormattingToolbarTarget, 30)
        XCTAssertEqual(NotesGeometry.markdownFormattingSymbolSize, 16)
        XCTAssertEqual(NotesGeometry.editorContentTopInset(showingFormattingToolbar: false),
                       NotesGeometry.documentInset)
        XCTAssertEqual(
            NotesGeometry.editorContentTopInset(showingFormattingToolbar: true),
            18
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
        XCTAssertGreaterThan(
            NotesGeometry.editorContentTopInset(showingFormattingToolbar: true),
            0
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
        XCTAssertEqual(NotesGeometry.documentInset, 24)
        XCTAssertEqual(NotesGeometry.symbolSize, 15)
        XCTAssertEqual(NotesGeometry.railSymbolSize, 15)
        XCTAssertEqual(NotesGeometry.toolbarTarget, 28)
    }

    func testWorkspaceSurfaceEnforcesMaxTwoPanesInPDFStudyMindMapMode() {
        let pdf = URL(fileURLWithPath: "/tmp/paper.pdf")
        let note = URL(fileURLWithPath: "/tmp/paper.md")
        let surface = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: note,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: pdf,
            showingMindMap: true,
            showingMindMapSourcePane: true,
            mindMapAllowed: true,
            mode: .edit
        )
        XCTAssertEqual(surface, .pdfStudy(pdf: pdf, note: note, showingMindMap: true))
        XCTAssertTrue(surface.isDualPane)
        XCTAssertFalse(surface.allowsMindMapSourceSplit)
        XCTAssertEqual(surface.minimumMainWidth, 940)
    }

    func testWorkspaceSurfaceStandaloneMindMapRespectsProGateAndSourceSplit() {
        let note = URL(fileURLWithPath: "/tmp/outline.md")
        let unlocked = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: note,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: true,
            showingMindMapSourcePane: true,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(unlocked, .mindMap(showSource: true))
        XCTAssertTrue(unlocked.allowsMindMapSourceSplit)
        XCTAssertTrue(unlocked.isDualPane)

        let locked = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: note,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: true,
            showingMindMapSourcePane: true,
            mindMapAllowed: false,
            mode: .read
        )
        XCTAssertEqual(locked, .markdown(.read))
    }

    func testWorkspaceSurfaceResolvesWelcomeAndPDFOnlyCleanly() {
        let welcome = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: nil,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: false,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(welcome, .welcome)

        let pdf = URL(fileURLWithPath: "/tmp/book.pdf")
        let pdfOnly = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: nil,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: false,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: pdf,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(pdfOnly, .pdfOnly(pdf))
        XCTAssertFalse(pdfOnly.isDualPane)
    }

    @MainActor
    func testDocumentSessionTracksDirtyRevisionAndSaveLifecycle() {
        let url = URL(fileURLWithPath: "/tmp/session-note.md")
        let session = DocumentSession(fileURL: url, draft: "# Hello")
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(session.revision, 0)
        XCTAssertEqual(session.displayTitle, "session-note")

        session.updateDraft("# Hello World")
        XCTAssertTrue(session.isDirty)
        XCTAssertEqual(session.revision, 1)

        session.markSaved()
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(session.baseline, "# Hello World")
    }

    @MainActor
    func testDualPaneWorkbenchStateEnforcesMaxTwoPanesAndSupportsSwapAndPromote() {
        let state = DualPaneWorkbenchState()
        let noteA = DocumentSession(fileURL: URL(fileURLWithPath: "/tmp/a.md"))
        let noteB = DocumentSession(fileURL: URL(fileURLWithPath: "/tmp/b.md"))
        let pdf = URL(fileURLWithPath: "/tmp/paper.pdf")

        // Opening secondary when empty promotes to primary.
        state.openSecondary(.pdf(pdf))
        XCTAssertEqual(state.primary, .pdf(pdf))
        XCTAssertNil(state.secondary)
        XCTAssertEqual(state.paneCount, 1)

        // Opening second pane creates dual pane (max 2).
        state.openSecondary(.markdown(noteA.id))
        XCTAssertTrue(state.isDualPane)
        XCTAssertEqual(state.paneCount, 2)
        XCTAssertEqual(state.focusedSlot, .secondary)

        // Replacing secondary keeps paneCount strictly <= 2 (enables Note A + Note B too).
        state.openPrimary(.markdown(noteA.id))
        state.openSecondary(.markdown(noteB.id))
        XCTAssertEqual(state.paneCount, 2)
        XCTAssertEqual(state.primary, .markdown(noteA.id))
        XCTAssertEqual(state.secondary, .markdown(noteB.id))

        state.swapPanes()
        XCTAssertEqual(state.primary, .markdown(noteB.id))
        XCTAssertEqual(state.secondary, .markdown(noteA.id))

        state.promoteSecondaryToPrimary()
        XCTAssertEqual(state.primary, .markdown(noteA.id))
        XCTAssertNil(state.secondary)
        XCTAssertFalse(state.isDualPane)
    }

    func testWorkspaceSurfaceResolvesDualMarkdownNoteANoteBAndEnforcesMaxTwoPanes() {
        let noteA = URL(fileURLWithPath: "/tmp/note-a.md")
        let noteB = URL(fileURLWithPath: "/tmp/note-b.md")
        let surface = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: noteA,
            secondaryNoteURL: noteB,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .edit
        )
        XCTAssertEqual(surface, .dualMarkdown(primary: noteA, secondary: noteB))
        XCTAssertTrue(surface.isDualPane)
        XCTAssertFalse(surface.allowsMindMapSourceSplit)
        XCTAssertEqual(surface.minimumMainWidth, 740)

        // Same file on both sides collapses cleanly back to single Markdown.
        let sameFile = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: noteA,
            secondaryNoteURL: noteA,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .edit
        )
        XCTAssertEqual(sameFile, .markdown(.edit))
    }

    func testWorkspaceSurfaceSupportsArbitraryDualPaneCombinations() {
        let noteA = URL(fileURLWithPath: "/tmp/note-a.md")
        let noteB = URL(fileURLWithPath: "/tmp/note-b.md")
        let pdfA = URL(fileURLWithPath: "/tmp/paper-a.pdf")
        let pdfB = URL(fileURLWithPath: "/tmp/paper-b.pdf")
        let board = URL(fileURLWithPath: "/tmp/diagram.leafnote")
        let img = URL(fileURLWithPath: "/tmp/figure.png")

        // Empty right-pane picker
        let emptyPicker = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: noteA,
            secondaryPaneActive: true,
            secondaryPaneURL: nil,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(emptyPicker, .dualPane(secondaryURL: nil))
        XCTAssertTrue(emptyPicker.isDualPane)
        XCTAssertEqual(emptyPicker.minimumMainWidth, 740)

        // PDF + PDF
        let dualPDF = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: nil,
            secondaryPaneActive: true,
            secondaryPaneURL: pdfB,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: false,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: pdfA,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(dualPDF, .dualPane(secondaryURL: pdfB))
        XCTAssertTrue(dualPDF.isDualPane)

        // Whiteboard (.leafnote) + Markdown
        let boardAndNote = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: nil,
            secondaryPaneActive: true,
            secondaryPaneURL: noteB,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: false,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewLeafnote: board,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(boardAndNote, .dualPane(secondaryURL: noteB))
        XCTAssertTrue(boardAndNote.isDualPane)

        // Image + Whiteboard
        let imageAndBoard = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: nil,
            secondaryPaneActive: true,
            secondaryPaneURL: board,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: false,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: img,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(imageAndBoard, .dualPane(secondaryURL: board))
        XCTAssertTrue(imageAndBoard.isDualPane)

        // Markdown + Markdown still resolves to .dualMarkdown
        let dualMD = WorkspaceSurface.resolve(
            loadingNote: false,
            selected: noteA,
            secondaryPaneActive: true,
            secondaryPaneURL: noteB,
            isAnonymousDraft: false,
            hasActiveMarkdownDocument: true,
            externalBody: nil,
            transientExternalURL: nil,
            previewImage: nil,
            previewPDF: nil,
            showingMindMap: false,
            showingMindMapSourcePane: false,
            mindMapAllowed: true,
            mode: .read
        )
        XCTAssertEqual(dualMD, .dualMarkdown(primary: noteA, secondary: noteB))
    }

    func testConnectorHitTesterFindsClosestConnectorWithinTolerance() {
        let routes: [(id: String, waypoints: [CGPoint], labelPoint: CGPoint, hasLabel: Bool)] = [
            (
                id: "c1",
                waypoints: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)],
                labelPoint: CGPoint(x: 50, y: 0),
                hasLabel: false
            ),
            (
                id: "c2",
                waypoints: [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 40)],
                labelPoint: CGPoint(x: 50, y: 40),
                hasLabel: true
            )
        ]

        // Direct click near line c1
        XCTAssertEqual(
            LeafspanConnectorHitTester.closestConnectorID(at: CGPoint(x: 20, y: 8), routes: routes, tolerance: 12),
            "c1"
        )
        // Click near c2 label pill
        XCTAssertEqual(
            LeafspanConnectorHitTester.closestConnectorID(at: CGPoint(x: 55, y: 58), routes: routes, tolerance: 12),
            "c2"
        )
        // Click far away returns nil
        XCTAssertNil(
            LeafspanConnectorHitTester.closestConnectorID(at: CGPoint(x: 50, y: 120), routes: routes, tolerance: 12)
        )
    }

    func testSplitScrollMathMapsProportionalOffsetsAndGuardsZeroOverflow() {
        let mid = SplitScrollMath.targetOriginY(
            sourceOriginY: 500,
            sourceContentHeight: 1500,
            sourceViewportHeight: 500,
            targetContentHeight: 2500,
            targetViewportHeight: 500
        )
        XCTAssertEqual(mid, 1000)

        let end = SplitScrollMath.targetOriginY(
            sourceOriginY: 2000,
            sourceContentHeight: 1500,
            sourceViewportHeight: 500,
            targetContentHeight: 2500,
            targetViewportHeight: 500
        )
        XCTAssertEqual(end, 2000)

        let nonScrollable = SplitScrollMath.targetOriginY(
            sourceOriginY: 0,
            sourceContentHeight: 400,
            sourceViewportHeight: 500,
            targetContentHeight: 2500,
            targetViewportHeight: 500
        )
        XCTAssertNil(nonScrollable)
    }

    func testSplitScrollMathShouldSyncSuppressesZeroDeltaLayoutReflow() {
        XCTAssertFalse(SplitScrollMath.shouldSync(previousOriginY: nil, currentOriginY: 0))
        XCTAssertFalse(SplitScrollMath.shouldSync(previousOriginY: nil, currentOriginY: 0.25))
        XCTAssertTrue(SplitScrollMath.shouldSync(previousOriginY: nil, currentOriginY: 12))
        XCTAssertFalse(SplitScrollMath.shouldSync(previousOriginY: 120, currentOriginY: 120.2))
        XCTAssertTrue(SplitScrollMath.shouldSync(previousOriginY: 120, currentOriginY: 121.0))
    }

    func testSplitScrollMathHandlesContentInsetsAndFlippedCoordinates() {
        // Flipped editor with 32pt top inset: scrollable y in [-32, 1000] (span 1032)
        let editorRange = SplitScrollMath.scrollRange(
            documentMinY: 0,
            documentHeight: 1600,
            viewportHeight: 600,
            topInset: 32,
            bottomInset: 0,
            isFlipped: true
        )
        // Non-flipped preview: scrollable y in [0, 2000], where y=2000 is top (progress 0) and y=0 is bottom (progress 1)
        let previewRange = SplitScrollMath.scrollRange(
            documentMinY: 0,
            documentHeight: 2600,
            viewportHeight: 600,
            topInset: 0,
            bottomInset: 0,
            isFlipped: false
        )

        // Editor at top (y = -32, progress 0) -> Preview at top (y = 2000)
        let topTarget = SplitScrollMath.targetOriginY(
            sourceOriginY: -32,
            sourceRange: editorRange,
            targetRange: previewRange
        )
        XCTAssertEqual(topTarget ?? -1, 2000, accuracy: 0.01)

        // Editor at 25% (y = 226) -> Preview at 25% from top (y = 1500)
        let quarterTarget = SplitScrollMath.targetOriginY(
            sourceOriginY: 226,
            sourceRange: editorRange,
            targetRange: previewRange
        )
        XCTAssertEqual(quarterTarget ?? -1, 1500, accuracy: 0.01)

        // Editor at bottom (y = 1000, progress 1) -> Preview at bottom (y = 0)
        let bottomTarget = SplitScrollMath.targetOriginY(
            sourceOriginY: 1000,
            sourceRange: editorRange,
            targetRange: previewRange
        )
        XCTAssertEqual(bottomTarget ?? -1, 0, accuracy: 0.01)
    }

    func testWindowTitlebarDoubleClickActionRespectsSystemDefaults() {
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: nil), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "Maximize"), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "Minimize"), .minimize)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "None"), .none)
    }

    func testMarkdownFormattingToolbarPDFCitationReadinessMatchesLoadedStandardizedURL() {
        let previewPDF = URL(fileURLWithPath: "/tmp/vault/paper.pdf")
        let matchingSymlinkOrUnstandardized = URL(fileURLWithPath: "/tmp/vault/./paper.pdf")
        let otherPDF = URL(fileURLWithPath: "/tmp/vault/other.pdf")

        XCTAssertTrue(MarkdownFormattingToolbarView.canInsertPDFCitation(
            previewPDF: previewPDF,
            loadedPDFURL: matchingSymlinkOrUnstandardized,
            isLoadingNote: false
        ))
        XCTAssertFalse(MarkdownFormattingToolbarView.canInsertPDFCitation(
            previewPDF: previewPDF,
            loadedPDFURL: matchingSymlinkOrUnstandardized,
            isLoadingNote: true
        ))
        XCTAssertFalse(MarkdownFormattingToolbarView.canInsertPDFCitation(
            previewPDF: previewPDF,
            loadedPDFURL: otherPDF,
            isLoadingNote: false
        ))
        XCTAssertFalse(MarkdownFormattingToolbarView.canInsertPDFCitation(
            previewPDF: previewPDF,
            loadedPDFURL: nil,
            isLoadingNote: false
        ))
        XCTAssertFalse(MarkdownFormattingToolbarView.canInsertPDFCitation(
            previewPDF: nil,
            loadedPDFURL: previewPDF,
            isLoadingNote: false
        ))
    }

    func testWorkspaceDisplayTitleHidesMarkdownExtensionOnly() {
        XCTAssertEqual(
            WorkspaceDisplayTitle.formatted(for: URL(fileURLWithPath: "/vault/05-Spring Batch.md")),
            "05-Spring Batch"
        )
        XCTAssertEqual(
            WorkspaceDisplayTitle.formatted(for: URL(fileURLWithPath: "/vault/Reading Note.MARKDOWN")),
            "Reading Note"
        )
        XCTAssertEqual(
            WorkspaceDisplayTitle.formatted(for: URL(fileURLWithPath: "/vault/paper.pdf")),
            "paper.pdf"
        )
        XCTAssertEqual(
            WorkspaceDisplayTitle.formatted(for: URL(fileURLWithPath: "/vault/sketch.leafnote")),
            "sketch.leafnote"
        )
        XCTAssertEqual(
            WorkspaceDisplayTitle.formatted(for: URL(fileURLWithPath: "/vault/diagram.png")),
            "diagram.png"
        )
    }

    func testSemanticControlTokensDifferentiateActiveStateFromIdleAndHover() {
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            XCTAssertNotEqual(
                LeafspanSemanticTokens.controlForeground(active: true, hovered: false),
                LeafspanSemanticTokens.controlForeground(active: false, hovered: false)
            )
            XCTAssertNotEqual(
                LeafspanSemanticTokens.controlBorder(active: true, for: scheme),
                LeafspanSemanticTokens.controlBorder(active: false, for: scheme)
            )
            XCTAssertNotEqual(
                LeafspanSemanticTokens.controlFill(active: true, hovered: false, for: scheme),
                LeafspanSemanticTokens.controlFill(active: false, hovered: true, for: scheme)
            )
        }
    }
}
