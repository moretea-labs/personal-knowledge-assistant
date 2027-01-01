import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

/// Coordinates mutually exclusive PDF action-pill modals through SwiftUI bindings.
enum IPadPDFActionPillModalBridge {
    static func preparePresentation(
        for active: IPadPDFModalKind,
        isOutlinePresented: Binding<Bool>,
        showsHighlights: Binding<Bool>,
        showsSearch: Binding<Bool>,
        showsDictation: Binding<Bool>
    ) {
        var outline = isOutlinePresented.wrappedValue
        var highlights = showsHighlights.wrappedValue
        var search = showsSearch.wrappedValue
        var dictation = showsDictation.wrappedValue

        IPadPDFModalCoordinationPolicy.clearCompetingModals(
            for: active,
            isOutlinePresented: &outline,
            showsHighlights: &highlights,
            showsSearch: &search,
            showsDictation: &dictation
        )

        if outline != isOutlinePresented.wrappedValue {
            isOutlinePresented.wrappedValue = outline
        }
        if highlights != showsHighlights.wrappedValue {
            showsHighlights.wrappedValue = highlights
        }
        if search != showsSearch.wrappedValue {
            showsSearch.wrappedValue = search
        }
        if dictation != showsDictation.wrappedValue {
            showsDictation.wrappedValue = dictation
        }
    }
}

/// Color preset metadata for PDF highlight markup actions.
struct IPadPDFHighlightPreset: Identifiable {
    let key: String
    let title: String
    let color: UIColor

    var id: String { key }

    static var defaults: [IPadPDFHighlightPreset] {
        [
            IPadPDFHighlightPreset(
                key: "yellow",
                title: String(localized: "Yellow"),
                color: UIColor.systemYellow.withAlphaComponent(0.45)
            ),
            IPadPDFHighlightPreset(
                key: "green",
                title: String(localized: "Green"),
                color: UIColor.systemGreen.withAlphaComponent(0.38)
            ),
            IPadPDFHighlightPreset(
                key: "blue",
                title: String(localized: "Blue"),
                color: UIColor.systemBlue.withAlphaComponent(0.32)
            ),
            IPadPDFHighlightPreset(
                key: "pink",
                title: String(localized: "Pink"),
                color: UIColor.systemPink.withAlphaComponent(0.36)
            ),
        ]
    }
}

/// Shared Study Note and PDF export menu items reused by both compact and regular action pills.
struct IPadPDFStudyNoteMenuItems: View {
    @EnvironmentObject private var purchases: LeafspanProPurchases
    let hasStudyNote: Bool
    let showsStudyNote: Bool
    let hasPageReference: Bool
    let exportAccessibilityIdentifier: String
    let onToggleStudyNote: () -> Void
    let onChooseStudyNote: () -> Void
    let onCreateStudyNote: () -> Void
    let onCreateHandwrittenStudyNote: () -> Void
    let onCreateMindMapFromPDF: () -> Void
    let onInsertTaskExcerpt: () -> Void
    let onShowExport: (() -> Void)?
    let onInsertPageReference: () -> Void

    var body: some View {
        if hasStudyNote {
            Button(action: onToggleStudyNote) {
                Label(
                    showsStudyNote
                        ? String(localized: "Hide Study Note")
                        : String(localized: "Show Study Note"),
                    systemImage: showsStudyNote ? "rectangle" : "rectangle.split.2x1"
                )
            }
        }
        Button(action: onChooseStudyNote) {
            Label(String(localized: "Choose Study Note"), systemImage: "doc.text")
        }
        Button(action: onCreateStudyNote) {
            Label(String(localized: "New Study Note"), systemImage: "doc.badge.plus")
        }
        Button(action: onCreateHandwrittenStudyNote) {
            Label(String(localized: "New Handwritten Study Note"), systemImage: "pencil.and.scribble")
        }
        Button(action: onCreateMindMapFromPDF) {
            Label(LeafspanProAccess.menuTitle(String(localized: "Project to Mind Map"), for: .pdfStudyExport, unlocked: purchases.allows(.pdfStudyExport)), systemImage: "point.3.connected.trianglepath.dotted")
        }
        .accessibilityIdentifier("leafspan.pdf.projectMindMap")
        Button(action: onInsertTaskExcerpt) {
            Label(String(localized: "Add as Task"), systemImage: "checklist")
        }
        if let onShowExport {
            Divider()
            Button(action: onShowExport) {
                Label(String(localized: "Export & Print"), systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier(exportAccessibilityIdentifier)
        }
        if hasStudyNote, hasPageReference {
            Divider()
            Button(action: onInsertPageReference) {
                Label(String(localized: "Insert Page Reference"), systemImage: "text.badge.plus")
            }
        }
    }
}

/// Compact-width overflow menu for PDF reading, markup, layout, and study-note actions.
struct IPadPDFCompactMoreMenu: View {
    @EnvironmentObject private var purchases: LeafspanProPurchases
    let hasPageReference: Bool
    let copiedReference: Bool
    let hasOutlineItems: Bool
    let isOutlinePresented: Binding<Bool>
    @Binding var showsPDFHighlights: Bool
    @Binding var showsPDFSearch: Bool
    @Binding var showsPDFDictation: Bool
    let highlightsCount: Int
    let citedRegionsCount: Int
    let isPDFInkMode: Bool
    let isRegionExcerptMode: Bool
    let pdfDarkComfort: Bool
    let scrollDirection: IPadPDFScrollDirection
    let hasStudyNote: Bool
    let showsStudyNote: Bool
    let theme: IPadActiveTheme
    let onCiteAction: () -> Void
    let onShowPageManager: (() -> Void)?
    let onToggleOutline: () -> Void
    let onShowHighlights: () -> Void
    let onPrimaryHighlight: () -> Void
    let onAddStickyNote: () -> Void
    let onToggleRegionExcerpt: () -> Void
    let onToggleInkMode: () -> Void
    let onToggleDarkComfort: () -> Void
    let onSelectScrollDirection: ((IPadPDFScrollDirection) -> Void)?
    let onToggleStudyNote: () -> Void
    let onChooseStudyNote: () -> Void
    let onCreateStudyNote: () -> Void
    let onCreateHandwrittenStudyNote: () -> Void
    let onCreateMindMapFromPDF: () -> Void
    let onInsertTaskExcerpt: () -> Void
    let onShowExport: (() -> Void)?
    let onInsertPageReference: () -> Void

    var body: some View {
        Menu {
            if hasPageReference {
                Button(action: onCiteAction) {
                    Label(
                        copiedReference ? String(localized: "Copied") : String(localized: "Cite"),
                        systemImage: copiedReference ? "checkmark" : (showsStudyNote ? "text.badge.plus" : "quote.opening")
                    )
                }
            }
            if let onShowPageManager {
                Button(action: onShowPageManager) {
                    Label(String(localized: "Pages & Bookmarks"), systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("leafspan.pdf.pageManager.menuItem")
            }
            if hasOutlineItems {
                Button {
                    IPadPDFActionPillModalBridge.preparePresentation(
                        for: .outline,
                        isOutlinePresented: isOutlinePresented,
                        showsHighlights: $showsPDFHighlights,
                        showsSearch: $showsPDFSearch,
                        showsDictation: $showsPDFDictation
                    )
                    onToggleOutline()
                } label: {
                    Label(String(localized: "Outline"), systemImage: "list.bullet.indent")
                }
            }
            Button {
                IPadPDFActionPillModalBridge.preparePresentation(
                    for: .highlights,
                    isOutlinePresented: isOutlinePresented,
                    showsHighlights: $showsPDFHighlights,
                    showsSearch: $showsPDFSearch,
                    showsDictation: $showsPDFDictation
                )
                onShowHighlights()
            } label: {
                let totalCount = highlightsCount + citedRegionsCount
                Label(
                    totalCount == 0
                        ? String(localized: "Highlights")
                        : "\(String(localized: "Highlights")) (\(totalCount))",
                    systemImage: "list.bullet.rectangle"
                )
            }
            Divider()
            Button(action: onPrimaryHighlight) {
                Label(String(localized: "Highlight"), systemImage: "highlighter")
            }
            Button(action: onAddStickyNote) {
                Label(String(localized: "Add Note"), systemImage: "note.text.badge.plus")
            }
            Button(action: onToggleRegionExcerpt) {
                Label(LeafspanProAccess.menuTitle(String(localized: "Box Excerpt"), for: .pdfStudyExport, unlocked: purchases.allows(.pdfStudyExport)), systemImage: isRegionExcerptMode ? "crop.rotate" : "crop")
            }
            Button(action: onToggleInkMode) {
                Label(
                    String(localized: "Draw on PDF"),
                    systemImage: isPDFInkMode ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle"
                )
            }
            Button(action: onToggleDarkComfort) {
                Label(
                    String(localized: "PDF Dark Comfort"),
                    systemImage: pdfDarkComfort ? "moon.stars.fill" : "moon.stars"
                )
            }
            .accessibilityIdentifier("leafspan.pdf.darkComfort")
            if let onSelectScrollDirection {
                Menu {
                    Button {
                        onSelectScrollDirection(.vertical)
                    } label: {
                        Label(
                            String(localized: "Vertical Scroll"),
                            systemImage: scrollDirection == .vertical ? "checkmark" : "arrow.up.and.down"
                        )
                    }
                    Button {
                        onSelectScrollDirection(.horizontal)
                    } label: {
                        Label(
                            String(localized: "Horizontal Paging"),
                            systemImage: scrollDirection == .horizontal ? "checkmark" : "arrow.left.and.right"
                        )
                    }
                } label: {
                    Label(
                        String(localized: "Page Layout"),
                        systemImage: scrollDirection == .horizontal ? "arrow.left.and.right" : "arrow.up.and.down"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.displayMode.compact")
            }
            Divider()
            IPadPDFStudyNoteMenuItems(
                hasStudyNote: hasStudyNote,
                showsStudyNote: showsStudyNote,
                hasPageReference: hasPageReference,
                exportAccessibilityIdentifier: "leafspan.pdf.export.menuItem",
                onToggleStudyNote: onToggleStudyNote,
                onChooseStudyNote: onChooseStudyNote,
                onCreateStudyNote: onCreateStudyNote,
                onCreateHandwrittenStudyNote: onCreateHandwrittenStudyNote,
                onCreateMindMapFromPDF: onCreateMindMapFromPDF,
                onInsertTaskExcerpt: onInsertTaskExcerpt,
                onShowExport: onShowExport,
                onInsertPageReference: onInsertPageReference
            )
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle((isPDFInkMode || isRegionExcerptMode || showsStudyNote) ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .accessibilityLabel(String(localized: "More Actions"))
        .accessibilityIdentifier("leafspan.pdf.more")
    }
}

/// Highlight and text-markup menu with modal coordination for the Highlights popover.
struct IPadPDFHighlightMenu<HighlightsPopover: View>: View {
    let isCompact: Bool
    let isOutlinePresented: Binding<Bool>
    @Binding var showsPDFHighlights: Bool
    @Binding var showsPDFSearch: Bool
    @Binding var showsPDFDictation: Bool
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var pdfLastMarkupTypeKey: String
    @Binding var pdfLastMarkupColorKey: String
    let hasSelectedAnnotation: Bool
    let canUndo: Bool
    let canRedo: Bool
    let highlightsCount: Int
    let citedRegionsCount: Int
    let theme: IPadActiveTheme
    let onPrimaryInteraction: (() -> Void)?
    let onPrimaryHighlight: () -> Void
    let onAddStickyNote: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClearSelection: () -> Void
    let onShowHighlights: () -> Void
    @ViewBuilder let highlightsPopover: () -> HighlightsPopover

    var body: some View {
        Menu {
            ForEach(IPadPDFHighlightPreset.defaults) { preset in
                Button {
                    pdfLastMarkupTypeKey = "highlight"
                    pdfLastMarkupColorKey = preset.key
                    highlightRequest = .add(color: preset.color, subtype: .highlight)
                } label: {
                    Label(preset.title, systemImage: "highlighter")
                }
            }
            Divider()
            Button {
                pdfLastMarkupTypeKey = "underline"
                highlightRequest = .add(color: UIColor.systemBlue.withAlphaComponent(0.85), subtype: .underline)
            } label: {
                Label(String(localized: "Underline"), systemImage: "underline")
            }
            Button {
                pdfLastMarkupTypeKey = "strikeOut"
                highlightRequest = .add(color: UIColor.systemRed.withAlphaComponent(0.82), subtype: .strikeOut)
            } label: {
                Label(String(localized: "Strikethrough"), systemImage: "strikethrough")
            }
            Button(action: onAddStickyNote) {
                Label(String(localized: "Add Note"), systemImage: "note.text.badge.plus")
            }
            Divider()
            Button(role: .destructive) {
                highlightRequest = .removeInSelection
            } label: {
                Label(String(localized: "Remove Highlight on Selection"), systemImage: "eraser")
            }
            if canUndo {
                Button(action: onUndo) {
                    Label(String(localized: "Undo Last Markup"), systemImage: "arrow.uturn.backward")
                }
            }
            if canRedo {
                Button(action: onRedo) {
                    Label(String(localized: "Redo"), systemImage: "arrow.uturn.forward")
                }
            }
            Button(action: onClearSelection) {
                Label(String(localized: "Clear Selection"), systemImage: "xmark.circle")
            }
            Divider()
            Button {
                IPadPDFActionPillModalBridge.preparePresentation(
                    for: .highlights,
                    isOutlinePresented: isOutlinePresented,
                    showsHighlights: $showsPDFHighlights,
                    showsSearch: $showsPDFSearch,
                    showsDictation: $showsPDFDictation
                )
                onShowHighlights()
            } label: {
                let totalCount = highlightsCount + citedRegionsCount
                Label(
                    totalCount == 0
                        ? String(localized: "Highlights")
                        : "\(String(localized: "Highlights")) (\(totalCount))",
                    systemImage: "list.bullet.rectangle"
                )
            }
        } label: {
            Image(systemName: "highlighter")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(hasSelectedAnnotation ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        } primaryAction: {
            onPrimaryInteraction?()
            onPrimaryHighlight()
        }
        .accessibilityLabel(String(localized: "Highlight"))
        .accessibilityIdentifier("leafspan.pdf.highlight")
        .popover(
            isPresented: Binding(
                get: {
                    IPadPDFHighlightsFollowUpPolicy.presentationKind(isCompact: isCompact) == .popover
                        && showsPDFHighlights
                },
                set: { showsPDFHighlights = $0 }
            )
        ) {
            highlightsPopover().adaptivePopoverFrame(width: 340, height: 420)
        }
    }
}

enum IPadPDFMindMapSyncError: LocalizedError, Equatable {
    case nonMarkdownTarget
    case symbolicLinkNotAllowed
    case cloudPlaceholderNotDownloaded
    case missingTargetFile
    case unreadableTargetFile

    init(_ shared: LeafspanPDFMindMapSyncError) {
        switch shared {
        case .nonMarkdownTarget: self = .nonMarkdownTarget
        case .symbolicLinkNotAllowed: self = .symbolicLinkNotAllowed
        case .cloudPlaceholderNotDownloaded: self = .cloudPlaceholderNotDownloaded
        case .missingTargetFile: self = .missingTargetFile
        case .unreadableTargetFile: self = .unreadableTargetFile
        }
    }

    var errorDescription: String? {
        switch self {
        case .nonMarkdownTarget:
            return String(localized: "Only Markdown notes can be synced as a Mind Map.")
        case .symbolicLinkNotAllowed:
            return String(localized: "Symbolic link targets cannot be modified.")
        case .cloudPlaceholderNotDownloaded:
            return String(localized: "This note is in iCloud Drive and not downloaded yet.")
        case .missingTargetFile:
            return String(localized: "The target study note could not be found.")
        case .unreadableTargetFile:
            return String(localized: "Could not read the target study note.")
        }
    }
}

enum IPadPDFMindMapSyncCoordinator {
    static func eligibleMarkdownStudyNoteURL(from studyNoteURL: URL?) -> URL? {
        guard LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(studyNoteURL) else {
            return nil
        }
        return studyNoteURL
    }

    @MainActor
    static func syncMindMapAnnotationsSafely(
        mindMapURL: URL,
        pdfURL: URL,
        workspaceRoot: URL?,
        document: PDFDocument?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english,
        canMutate: (@MainActor () -> Bool)? = nil
    ) async throws -> LeafspanPDFMindMapSyncResult {
        let targetDoc = LeafspanDocument(url: mindMapURL, kind: .markdown)
        await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: targetDoc)
        if Task.isCancelled || (canMutate.map { !$0() } ?? false) {
            throw CancellationError()
        }
        let resolvedSidecar = sidecarRecords ?? LeafspanPDFAnnotationInterop.loadSidecarRecords(
            for: pdfURL,
            in: workspaceRoot
        )
        let embedded = document.map {
            LeafspanPDFMindMapProjector.extractProjectionInputs(
                from: $0,
                pdfURL: pdfURL,
                workspaceRoot: workspaceRoot,
                options: options
            ).embeddedAnnotations
        } ?? []
        var merged = resolvedSidecar
        let existingIDs = Set(merged.map(\.id))
        for item in embedded where !existingIDs.contains(item.id) {
            merged.append(item)
        }
        if Task.isCancelled || (canMutate.map { !$0() } ?? false) {
            throw CancellationError()
        }
        let result = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
            at: mindMapURL.standardizedFileURL
        ) { serializedURL in
            try Task.checkCancellation()
            do {
                return try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                    mindMapURL: serializedURL,
                    pdfURL: pdfURL,
                    workspaceRoot: workspaceRoot,
                    annotations: merged,
                    options: options,
                    language: language
                )
            } catch let sharedError as LeafspanPDFMindMapSyncError {
                throw IPadPDFMindMapSyncError(sharedError)
            }
        }
        if result.addedCount > 0 {
            IPadMarkdownMemoryCache.shared.invalidate(url: mindMapURL)
        }
        return result
    }
}

extension IPadPDFDocumentHelpers {

    static func syncMindMapAnnotations(
        mindMapURL: URL,
        pdfURL: URL,
        workspaceRoot: URL?,
        document: PDFDocument?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english
    ) throws -> LeafspanPDFMindMapSyncResult {
        let resolvedSidecar = sidecarRecords ?? LeafspanPDFAnnotationInterop.loadSidecarRecords(
            for: pdfURL,
            in: workspaceRoot
        )
        let embedded = document.map {
            LeafspanPDFMindMapProjector.extractProjectionInputs(
                from: $0,
                pdfURL: pdfURL,
                workspaceRoot: workspaceRoot,
                options: options
            ).embeddedAnnotations
        } ?? []
        var merged = resolvedSidecar
        let existingIDs = Set(merged.map(\.id))
        for item in embedded where !existingIDs.contains(item.id) {
            merged.append(item)
        }
        do {
            return try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: mindMapURL,
                pdfURL: pdfURL,
                workspaceRoot: workspaceRoot,
                annotations: merged,
                options: options,
                language: language
            )
        } catch let sharedError as LeafspanPDFMindMapSyncError {
            throw IPadPDFMindMapSyncError(sharedError)
        }
    }
}

struct IPadPDFMindMapProjectionModifier: ViewModifier {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @Binding var isPresented: Bool
    let pdfURL: URL
    let studyNoteURL: URL?
    let document: PDFDocument?
    let workspaceRoot: URL?
    let appLock: IPadAppLockController
    @Binding var studyNoteError: String?
    let onOpenCreated: (LeafspanPDFMindMapProjectionOptions) -> Void
    let onSynced: (URL) -> Void
    let onShowStatus: (String) -> Void

    private var isPDFProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            pdfURL,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    isPresented = false
                }
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isPDFProtectionActive {
                    isPresented = false
                }
            }
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                isPresented = false
            }
            .sheet(isPresented: $isPresented) {
                let markdownNote = IPadPDFMindMapSyncCoordinator.eligibleMarkdownStudyNoteURL(from: studyNoteURL)
                IPadPDFMindMapProjectionSheet(
                    pdfTitle: pdfURL.deletingPathExtension().lastPathComponent,
                    activeStudyNoteTitle: markdownNote?.deletingPathExtension().lastPathComponent,
                    onCreate: { options in
                        isPresented = false
                        guard !isPDFProtectionActive else { return }
                        onOpenCreated(options)
                    },
                    onSyncExisting: markdownNote.map { noteURL in
                        { options in
                            isPresented = false
                            let doc = document, targetPDF = pdfURL, root = workspaceRoot
                            let expectedRoot = workspace.root?.standardizedFileURL
                            let lang = IPadPDFDocumentHelpers.resolvedDigestLanguage()
                            guard !isPDFProtectionActive else { return }
                            let expectedEpoch = appLock.protectionEpoch
                            let reason = String(
                                format: String(localized: "Unlock “%@” to view its contents."),
                                noteURL.deletingPathExtension().lastPathComponent
                            )
                            IPadPDFStudyNoteActionSupport.performWithOneShotNoteAuthorization(at: noteURL, appLock: appLock, reason: reason) {
                                guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                                      !appLock.isLocked,
                                      appLock.protectionEpoch == expectedEpoch,
                                      !appLock.isNoteContentProtected(targetPDF) else { return }
                                Task { @MainActor in
                                    do {
                                        let result = try await IPadPDFMindMapSyncCoordinator.syncMindMapAnnotationsSafely(
                                            mindMapURL: noteURL,
                                            pdfURL: targetPDF,
                                            workspaceRoot: root,
                                            document: doc,
                                            options: options,
                                            language: lang,
                                            canMutate: {
                                                !Task.isCancelled
                                                    && LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot)
                                                    && !appLock.isLocked
                                                    && appLock.protectionEpoch == expectedEpoch
                                                    && !appLock.isNoteContentProtected(targetPDF)
                                            }
                                        )
                                        guard !Task.isCancelled,
                                              LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                                              !appLock.isLocked,
                                              appLock.protectionEpoch == expectedEpoch,
                                              !appLock.isNoteContentProtected(targetPDF) else { return }
                                        studyNoteError = nil
                                        if result.addedCount > 0 {
                                            NotificationCenter.default.post(
                                                name: .leafspanDocumentDidRestore,
                                                object: noteURL.standardizedFileURL
                                            )
                                            onSynced(noteURL)
                                            onShowStatus(
                                                String.localizedStringWithFormat(
                                                    String(localized: "Synced %lld new highlights to Mind Map"),
                                                    Int64(result.addedCount)
                                                )
                                            )
                                        } else {
                                            onShowStatus(String(localized: "No new PDF highlights to sync."))
                                        }
                                    } catch is CancellationError {
                                        return
                                    } catch {
                                        if !Task.isCancelled,
                                           LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                                           !appLock.isLocked,
                                           appLock.protectionEpoch == expectedEpoch,
                                           !appLock.isNoteContentProtected(targetPDF) {
                                            studyNoteError = error.localizedDescription
                                        }
                                    }
                                }
                            }
                        }
                    },
                    onCancel: { isPresented = false }
                )
            }
    }
}

struct IPadPDFMindMapProjectionSheet: View {
    let pdfTitle: String
    let activeStudyNoteTitle: String?
    let onCreate: (LeafspanPDFMindMapProjectionOptions) -> Void
    let onSyncExisting: ((LeafspanPDFMindMapProjectionOptions) -> Void)?
    let onCancel: () -> Void

    @State private var includeOutline = true
    @State private var includeAnnotations = true
    @State private var includeFrontmatter = true
    @State private var maxQuoteLength = 140
    @State private var tagsText = "pdf-mindmap"

    private var options: LeafspanPDFMindMapProjectionOptions {
        LeafspanPDFMindMapProjectionOptions(
            includeOutline: includeOutline,
            includeAnnotations: includeAnnotations,
            maxQuoteLength: maxQuoteLength,
            includeFrontmatter: includeFrontmatter,
            tags: LeafspanPDFMindMapProjectionOptions.parseTags(tagsText)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "Include PDF outline"), isOn: $includeOutline)
                        .accessibilityIdentifier("leafspan.pdf.projectMindMap.includeOutline")
                    Toggle(String(localized: "Include highlights & notes"), isOn: $includeAnnotations)
                        .accessibilityIdentifier("leafspan.pdf.projectMindMap.includeAnnotations")
                    Toggle(String(localized: "Include YAML frontmatter"), isOn: $includeFrontmatter)
                        .accessibilityIdentifier("leafspan.pdf.projectMindMap.includeFrontmatter")
                } header: {
                    Text(pdfTitle)
                        .lineLimit(1)
                }

                Section {
                    Picker(String(localized: "Max quote length"), selection: $maxQuoteLength) {
                        ForEach(LeafspanPDFMindMapProjectionOptions.maxQuoteLengthPresets, id: \.self) { preset in
                            Text("\(preset)").tag(preset)
                        }
                    }
                    .disabled(!includeAnnotations)

                    TextField(String(localized: "Tags (comma-separated)"), text: $tagsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(!includeFrontmatter)
                }

                if let onSyncExisting, let activeStudyNoteTitle {
                    Section {
                        Button {
                            onSyncExisting(options)
                        } label: {
                            Label(
                                String(localized: "Sync New Highlights"),
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                        }
                        .disabled(!includeAnnotations)
                        .accessibilityIdentifier("leafspan.pdf.projectMindMap.syncExisting")
                    } footer: {
                        Text(activeStudyNoteTitle)
                    }
                }
            }
            .navigationTitle(String(localized: "Project to Mind Map"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), role: .cancel) {
                        onCancel()
                    }
                    .accessibilityIdentifier("leafspan.pdf.projectMindMap.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Create Mind Map")) {
                        onCreate(options)
                    }
                    .accessibilityIdentifier("leafspan.pdf.projectMindMap.create")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
