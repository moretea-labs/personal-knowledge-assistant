import LeafspanShared
import SwiftUI

enum IPadHandwrittenDockLayoutPolicy {
    static let minimumInteractiveTarget: CGFloat = LeafspanDesignMetrics.minimumInteractiveTarget

    static func topToolSpacing(isCompact: Bool) -> CGFloat {
        isCompact ? 2 : 0
    }

    static func toolAccessibilityIdentifier(for kind: LeafspanInkToolKind) -> String {
        "leafspan.handwritten.tool.\(String(describing: kind))"
    }
}

extension View {
    func handwrittenDockTarget(
        minWidth: CGFloat? = IPadHandwrittenDockLayoutPolicy.minimumInteractiveTarget,
        minHeight: CGFloat = IPadHandwrittenDockLayoutPolicy.minimumInteractiveTarget
    ) -> some View {
        frame(minWidth: minWidth, minHeight: minHeight)
            .contentShape(Rectangle())
    }
}

enum IPadHandwrittenPagesPresentationKind: Equatable {
    case sheet
    case popover
}

enum IPadHandwrittenPageConfirmation: Equatable, Identifiable {
    case clearPage
    case deletePage(index: Int)

    var id: String {
        switch self {
        case .clearPage:
            return "clearPage"
        case .deletePage(let index):
            return "deletePage-\(index)"
        }
    }
}

enum IPadHandwrittenPagesFollowUpPolicy {
    struct DeletePagePlan: Equatable {
        let shouldDismissPages: Bool
        let pendingConfirmation: IPadHandwrittenPageConfirmation?
        let shouldSchedulePopoverFollowUp: Bool
    }

    static func presentationKind(isCompact: Bool) -> IPadHandwrittenPagesPresentationKind {
        isCompact ? .sheet : .popover
    }

    static func planDeletePage(
        at index: Int,
        isCompact: Bool
    ) -> DeletePagePlan {
        DeletePagePlan(
            shouldDismissPages: true,
            pendingConfirmation: .deletePage(index: index),
            shouldSchedulePopoverFollowUp: !isCompact
        )
    }

    static func consumePending(
        _ pending: inout IPadHandwrittenPageConfirmation?
    ) -> IPadHandwrittenPageConfirmation? {
        defer { pending = nil }
        return pending
    }
}

@MainActor
final class IPadHandwrittenPagesFollowUpController: ObservableObject {
    private var pendingConfirmation: IPadHandwrittenPageConfirmation?
    private var pendingPresenter: ((IPadHandwrittenPageConfirmation) -> Void)?
    private var popoverFollowUpTask: Task<Void, Never>?

    var hasPendingConfirmation: Bool {
        pendingConfirmation != nil
    }

    func requestDeletePage(
        at index: Int,
        isCompact: Bool,
        dismissPages: () -> Void,
        presentConfirmation: @escaping (IPadHandwrittenPageConfirmation) -> Void
    ) {
        cancelPending()
        let plan = IPadHandwrittenPagesFollowUpPolicy.planDeletePage(at: index, isCompact: isCompact)
        pendingConfirmation = plan.pendingConfirmation
        pendingPresenter = presentConfirmation
        if plan.shouldDismissPages {
            dismissPages()
        }
        if plan.shouldSchedulePopoverFollowUp {
            popoverFollowUpTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.flushPending()
            }
        }
    }

    func handlePagesDismissed() {
        flushPending()
    }

    func cancelPending() {
        popoverFollowUpTask?.cancel()
        popoverFollowUpTask = nil
        pendingConfirmation = nil
        pendingPresenter = nil
    }

    private func flushPending() {
        popoverFollowUpTask?.cancel()
        popoverFollowUpTask = nil
        guard let pending = IPadHandwrittenPagesFollowUpPolicy.consumePending(&pendingConfirmation) else {
            pendingPresenter = nil
            return
        }
        let presenter = pendingPresenter
        pendingPresenter = nil
        presenter?(pending)
    }
}

struct IPadHandwrittenPageConfirmationModifier: ViewModifier {
    @Binding var activeConfirmation: IPadHandwrittenPageConfirmation?
    let onClearPage: () -> Void
    let onDeletePage: (Int) -> Void

    private var dialogTitle: String {
        switch activeConfirmation {
        case .clearPage:
            return String(localized: "Clear Page")
        case .deletePage:
            return String(localized: "Delete Page?")
        case nil:
            return ""
        }
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                dialogTitle,
                isPresented: Binding(
                    get: { activeConfirmation != nil },
                    set: { if !$0 { activeConfirmation = nil } }
                ),
                titleVisibility: .visible,
                presenting: activeConfirmation
            ) { confirmation in
                switch confirmation {
                case .clearPage:
                    Button(String(localized: "Clear Page"), role: .destructive) {
                        activeConfirmation = nil
                        onClearPage()
                    }
                    .accessibilityIdentifier("leafspan.handwritten.clearPage.confirm")
                    Button(String(localized: "Cancel"), role: .cancel) {
                        activeConfirmation = nil
                    }
                    .accessibilityIdentifier("leafspan.handwritten.clearPage.cancel")
                case .deletePage(let index):
                    Button(String(localized: "Delete Page"), role: .destructive) {
                        activeConfirmation = nil
                        onDeletePage(index)
                    }
                    .accessibilityIdentifier("leafspan.handwritten.deletePage.confirm")
                    Button(String(localized: "Cancel"), role: .cancel) {
                        activeConfirmation = nil
                    }
                    .accessibilityIdentifier("leafspan.handwritten.deletePage.cancel")
                }
            } message: { confirmation in
                if case .deletePage = confirmation {
                    Text(String(localized: "This removes all ink and shapes on this page."))
                }
            }
    }
}

struct IPadHandwrittenPagesSheet<Thumb: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let pages: [LeafspanInkPageDescriptor]
    let currentPageIndex: Int
    let isReadOnly: Bool
    let onSelectPage: (Int) -> Void
    let onMovePage: (Int, Int) -> Void
    let onDuplicatePage: (Int) -> Void
    let onDeletePage: (Int) -> Void
    let onAddPage: () -> Void
    let onDone: () -> Void
    @ViewBuilder let pageThumb: (_ page: LeafspanInkPageDescriptor, _ index: Int, _ isCurrent: Bool) -> Thumb

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 14
                ) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        let isCurrent = index == currentPageIndex
                        VStack(spacing: 6) {
                            Button {
                                onSelectPage(index)
                            } label: {
                                pageThumb(page, index, isCurrent)
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 0) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(isCurrent ? .bold : .medium).monospacedDigit())
                                    .foregroundStyle(isCurrent ? appearance.theme.accent : appearance.theme.secondaryInk)
                                    .padding(.leading, 4)
                                Spacer(minLength: 2)
                                if !isReadOnly {
                                    if index > 0 {
                                        Button {
                                            onMovePage(index, index - 1)
                                        } label: {
                                            Image(systemName: "arrow.left")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                                .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Move Page Earlier"))
                                    }
                                    if index + 1 < pages.count {
                                        Button {
                                            onMovePage(index, index + 1)
                                        } label: {
                                            Image(systemName: "arrow.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                                .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Move Page Later"))
                                    }
                                    Button {
                                        onDuplicatePage(index)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(appearance.theme.secondaryInk)
                                            .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Duplicate Page"))

                                    if pages.count > 1 {
                                        Button(role: .destructive) {
                                            onDeletePage(index)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.red.opacity(0.8))
                                                .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Delete Page"))
                                        .accessibilityIdentifier("leafspan.handwritten.pages.delete.\(index)")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Pages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if horizontalSizeClass == .compact {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(String(localized: "Done")) {
                            onDone()
                        }
                        .accessibilityIdentifier("leafspan.handwritten.pages.done")
                    }
                }
                if !isReadOnly {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            onAddPage()
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(String(localized: "Add Page"))
                        .accessibilityIdentifier("leafspan.handwritten.pages.add")
                    }
                }
            }
        }
        .adaptivePopoverFrame(width: 360, height: 460)
    }
}

struct IPadHandwrittenOCRFollowUpRequest: Equatable {
    let draft: String
    let pageIndex: Int
    let expectedWorkspaceRoot: URL?

    init(draft: String, pageIndex: Int, expectedWorkspaceRoot: URL? = nil) {
        self.draft = draft
        self.pageIndex = pageIndex
        self.expectedWorkspaceRoot = expectedWorkspaceRoot
    }
}

/// Coordinates the OCR "Create Linked Note" follow-up so companion drawer presentation
/// or primary document replacement runs only after the Recognized Handwriting sheet finishes dismissing.
@MainActor
final class IPadHandwrittenOCRFollowUpController: ObservableObject {
    private var pendingRequest: IPadHandwrittenOCRFollowUpRequest?
    private var pendingPerform: ((IPadHandwrittenOCRFollowUpRequest) -> Void)?

    var hasPendingRequest: Bool {
        pendingRequest != nil
    }

    func requestCreateLinkedNote(
        draft: String,
        pageIndex: Int,
        expectedWorkspaceRoot: URL? = nil,
        dismissSheet: () -> Void,
        perform: @escaping (IPadHandwrittenOCRFollowUpRequest) -> Void
    ) {
        cancelPending()
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            dismissSheet()
            return
        }
        pendingRequest = IPadHandwrittenOCRFollowUpRequest(
            draft: trimmed,
            pageIndex: pageIndex,
            expectedWorkspaceRoot: expectedWorkspaceRoot?.standardizedFileURL
        )
        pendingPerform = perform
        dismissSheet()
    }

    func handleSheetDismissed() {
        guard let request = pendingRequest else {
            pendingPerform = nil
            return
        }
        let perform = pendingPerform
        pendingRequest = nil
        pendingPerform = nil
        perform?(request)
    }

    func cancelPending() {
        pendingRequest = nil
        pendingPerform = nil
    }
}

enum IPadHandwrittenLinkedNoteOutcome: Equatable {
    case created
    case failed
    case skipped
}

@MainActor
enum IPadHandwrittenOCRActionHelper {
    /// Creates a linked Markdown note from recognized handwriting text while preserving
    /// source AppLock protection and aborting if the source note locks or workspace switches.
    static func createLinkedMarkdownNote(
        draft: String,
        pageIndex: Int,
        sourceURL: URL,
        expectedRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController
    ) -> IPadHandwrittenLinkedNoteOutcome {
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              !appLock.isNoteContentProtected(sourceURL),
              LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
            return .skipped
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let markdown = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: baseName,
            leafnoteFilename: sourceURL.lastPathComponent,
            pageIndex: pageIndex,
            recognizedText: cleaned
        )
        let isPrimary = LeafspanWorkspacePathUtilities.isSamePath(workspace.selectedDocument?.url, sourceURL)
        guard let created = workspace.createNewNote(
            title: baseName + " Notes",
            inDirectory: sourceURL.deletingLastPathComponent(),
            initialContent: markdown,
            selectImmediately: !isPrimary
        ) else {
            return .failed
        }
        appLock.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: created.url)
        IPadShelfThumbnailCache.shared.invalidate(url: created.url)
        if isPrimary {
            foundation.activateCompanion(created)
        }
        return .created
    }
}

struct IPadHandwrittenRecognizedTextSheet: View {
    @Binding var draft: String
    let onCopy: () -> Void
    let onCreateLinkedNote: () -> Void
    let onClose: () -> Void
    let onSave: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    private var hasNonEmptyDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextEditor(text: $draft)
                    .font(.body)
                    .foregroundStyle(appearance.theme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("leafspan.handwritten.ocr.textEditor")

                HStack(spacing: 10) {
                    Button {
                        onCopy()
                    } label: {
                        Label(String(localized: "Copy"), systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("leafspan.handwritten.ocr.copy")

                    Button {
                        onCreateLinkedNote()
                    } label: {
                        Label(String(localized: "Create Linked Note"), systemImage: "doc.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.theme.accent)
                    .disabled(!hasNonEmptyDraft)
                    .accessibilityIdentifier("leafspan.handwritten.ocr.createLinkedNote")
                }
            }
            .padding(16)
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Recognized Handwriting"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) {
                        onClose()
                    }
                    .accessibilityIdentifier("leafspan.handwritten.ocr.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        onSave()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("leafspan.handwritten.ocr.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

enum IPadHandwrittenOCRGeometry {
    static let padding: CGFloat = 24
    static let preferredScale: CGFloat = 2.0
    static let maxPixelDimension: CGFloat = 2400
    static let minPointDimension: CGFloat = 2
    static let maxPointDimension: CGFloat = 20_000

    static func renderSpec(
        for drawingBounds: CGRect,
        padding: CGFloat = padding,
        preferredScale: CGFloat = preferredScale,
        maxPixelDimension: CGFloat = maxPixelDimension,
        maxPointDimension: CGFloat = maxPointDimension
    ) -> (bounds: CGRect, scale: CGFloat)? {
        guard !drawingBounds.isNull,
              !drawingBounds.isInfinite,
              drawingBounds.origin.x.isFinite,
              drawingBounds.origin.y.isFinite,
              drawingBounds.width.isFinite,
              drawingBounds.height.isFinite,
              padding.isFinite, padding >= 0,
              preferredScale.isFinite, preferredScale > 0,
              maxPixelDimension.isFinite, maxPixelDimension > 0,
              maxPointDimension.isFinite, maxPointDimension > 0 else {
            return nil
        }
        let expanded = drawingBounds.standardized.insetBy(dx: -padding, dy: -padding)
        guard expanded.origin.x.isFinite,
              expanded.origin.y.isFinite,
              expanded.width.isFinite,
              expanded.height.isFinite,
              expanded.width > minPointDimension,
              expanded.height > minPointDimension,
              expanded.width <= maxPointDimension,
              expanded.height <= maxPointDimension else {
            return nil
        }
        let longestEdge = max(expanded.width, expanded.height)
        let cappedScale = min(preferredScale, maxPixelDimension / longestEdge)
        guard cappedScale.isFinite, cappedScale > 0 else {
            return nil
        }
        return (bounds: expanded, scale: cappedScale)
    }

    typealias PDFReferenceLink = LeafspanPDFStudyHelper.PDFReferenceLink

    static func extractFirstPDFReference(from text: String) -> PDFReferenceLink? {
        LeafspanPDFStudyHelper.extractFirstPDFReference(from: text)
    }

    private static func truncatePreservingPDFLink(_ text: String, maxLength: Int = 240) -> String {
        LeafspanPDFStudyHelper.truncatePreservingPDFLink(text, maxLength: maxLength)
    }

    static func makeStudyReferenceCard(
        text: String,
        pageID: LeafspanInkPageID,
        existingCount: Int,
        zoomScale: CGFloat,
        contentOffset: CGPoint,
        canvasSize: CGSize,
        isInfiniteCanvas: Bool
    ) -> LeafspanCanvasNode {
        let safeZoom = max(0.25, Double(zoomScale))
        let viewOriginX = max(0, Double(contentOffset.x)) / safeZoom
        let viewOriginY = max(0, Double(contentOffset.y)) / safeZoom
        let rawX = viewOriginX + 180.0 + Double((existingCount % 3) * 195)
        let rawY = viewOriginY + 180.0 + Double(((existingCount / 3) % 4) * 135)
        let maxX = isInfiniteCanvas ? 4500.0 : max(140.0, Double(canvasSize.width) - 140.0)
        let maxY = isInfiniteCanvas ? 3300.0 : max(140.0, Double(canvasSize.height) - 100.0)
        let baseX = min(maxX, max(120.0, rawX))
        let baseY = min(maxY, max(120.0, rawY))
        let cardTitle = truncatePreservingPDFLink(text, maxLength: 240)
        let lineCount = max(2, min(7, cardTitle.split(separator: "\n", omittingEmptySubsequences: false).count + (cardTitle.count / 36)))
        return LeafspanCanvasNode(
            pageID: pageID,
            shape: .sticky,
            title: cardTitle,
            x: baseX,
            y: baseY,
            width: 240,
            height: Double(max(108, min(220, 48 + lineCount * 22))),
            fillStyle: .solid,
            fontFamily: .handwritten,
            roughness: 0.8
        )
    }
}

enum IPadHandwrittenPageOCRLifecyclePolicy {
    static func canCommitBackgroundOCR(
        for layerPageID: LeafspanInkPageID,
        in descriptor: LeafspanInkDocumentDescriptor,
        isContentProtected: Bool
    ) -> Bool {
        !isContentProtected && descriptor.pages.contains(where: { $0.id == layerPageID })
    }

    static func commitBackgroundOCR(
        recognized: String,
        fingerprint: String,
        for layerPageID: LeafspanInkPageID,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        isContentProtected: Bool
    ) -> Bool {
        guard canCommitBackgroundOCR(
            for: layerPageID,
            in: descriptor,
            isContentProtected: isContentProtected
        ) else {
            return false
        }
        let pageKey = layerPageID.rawValue
        LeafspanDiagramMutator.setRecognizedText(recognized, forPageKey: pageKey, in: &descriptor)
        descriptor.ocrSourceHashesByPage[pageKey] = fingerprint
        return true
    }

    static func shouldDiscardRecognizedSheetOnPageRemoval(
        recognizedTextPageID: String?,
        removedPageID: LeafspanInkPageID
    ) -> Bool {
        recognizedTextPageID == removedPageID.rawValue
    }
}
