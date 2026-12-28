import LeafspanShared
import PDFKit
import SwiftUI

enum IPadPDFCitedOverlayRenderer {
    @MainActor
    static func scanAndApplyCitedRegions(
        pdfURL: URL,
        workspaceRoot: URL,
        noteSources: [(url: URL, title: String)],
        protectedNotePaths: Set<String> = [],
        document: PDFDocument,
        isCurrentDocument: () -> Bool,
        applyResult: ([LeafspanPDFCitedRegion], [Int: Int]) -> Void
    ) async {
        let safeSources = IPadLockedNotePrivacyPolicy.filterNoteSources(
            noteSources,
            protectedPaths: protectedNotePaths
        )
        let regions = await Task.detached(priority: .utility) {
            LeafspanPDFCitedRegionScanner.extractCitedRegions(
                for: pdfURL,
                in: workspaceRoot,
                noteSources: safeSources,
                isCancelled: { Task.isCancelled }
            )
        }.value
        guard !Task.isCancelled, isCurrentDocument() else { return }
        let pageCounts = sync(citedRegions: regions, in: document)
        applyResult(regions, pageCounts)
    }

    @discardableResult
    static func sync(
        citedRegions: [LeafspanPDFCitedRegion],
        in document: PDFDocument
    ) -> [Int: Int] {
        for pageIdx in 0..<document.pageCount {
            guard let page = document.page(at: pageIdx) else { continue }
            for existing in page.annotations {
                if let tag = existing.userName,
                   tag.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) {
                    page.removeAnnotation(existing)
                }
            }
        }
        var pageCounts: [Int: Int] = [:]
        for region in citedRegions {
            pageCounts[region.anchor.page, default: 0] += 1
            let pageIdx = region.anchor.page - 1
            guard pageIdx >= 0, pageIdx < document.pageCount,
                  let page = document.page(at: pageIdx) else { continue }
            let pageBounds = page.bounds(for: .cropBox)
            let tag = "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)\(region.id)"
            for rect in region.anchor.rects(in: pageBounds) {
                let wash = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
                wash.color = UIColor.tintColor.withAlphaComponent(0.18)
                wash.userName = tag
                wash.contents = nil
                wash.popup = nil
                page.addAnnotation(wash)

                let underline = PDFAnnotation(bounds: rect, forType: .underline, withProperties: nil)
                underline.color = UIColor.tintColor.withAlphaComponent(0.85)
                underline.userName = tag
                underline.contents = nil
                underline.popup = nil
                page.addAnnotation(underline)
            }
        }
        return pageCounts
    }

    static func removeUserMarkupAnnotations(in selection: PDFSelection) -> [(PDFPage, PDFAnnotation)] {
        var removed: [(PDFPage, PDFAnnotation)] = []
        var seen = Set<ObjectIdentifier>()
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let selRect = line.bounds(for: page).insetBy(dx: -2, dy: -2)
                for ann in page.annotations {
                    guard !IPadPDFDocumentHelpers.isTransientOverlayAnnotation(ann),
                          ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" else { continue }
                    if ann.bounds.intersects(selRect), seen.insert(ObjectIdentifier(ann)).inserted {
                        page.removeAnnotation(ann)
                        removed.append((page, ann))
                    }
                }
            }
        }
        return removed
    }
}

enum IPadPDFJumpResolution: Equatable {
    case matchedAnchor(page: Int)
    case movedFallback(page: Int)
    case pageOnly(page: Int)
    case invalidPage(requestedPage: Int)
}

enum IPadPDFAnchorHelper {
    static func sourceAnchor(
        for page: PDFPage,
        bounds: CGRect,
        pageNumber: Int
    ) -> LeafspanPDFSourceAnchor? {
        guard pageNumber > 0,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        let pageBounds = page.bounds(for: .cropBox)
        guard pageBounds.width.isFinite, pageBounds.height.isFinite,
              pageBounds.width > 0, pageBounds.height > 0 else {
            return nil
        }
        let clipped = bounds.intersection(pageBounds)
        guard !clipped.isNull, !clipped.isEmpty,
              clipped.width > 0, clipped.height > 0 else {
            return nil
        }
        guard let selectedText = page.selection(for: clipped)?.string,
              let fingerprint = LeafspanPDFSourceAnchor.fingerprint(for: selectedText) else {
            return nil
        }
        let normX = max(0, min(1, (clipped.minX - pageBounds.minX) / pageBounds.width))
        let normY = max(0, min(1, (clipped.minY - pageBounds.minY) / pageBounds.height))
        let normW = min(1 - normX, clipped.width / pageBounds.width)
        let normH = min(1 - normY, clipped.height / pageBounds.height)
        guard normW > 0, normH > 0 else { return nil }
        return LeafspanPDFSourceAnchor(
            page: pageNumber,
            normalizedRects: [CGRect(x: normX, y: normY, width: normW, height: normH)],
            fingerprint: fingerprint
        )
    }

    static func resolveNavigationTarget(
        _ target: LeafspanPDFNavigationTarget,
        in document: PDFDocument
    ) -> (resolution: IPadPDFJumpResolution, selection: PDFSelection?) {
        guard target.page >= 1,
              target.page <= document.pageCount,
              let page = document.page(at: target.page - 1) else {
            return (.invalidPage(requestedPage: target.page), nil)
        }
        guard let anchor = target.anchor else {
            return (.pageOnly(page: target.page), nil)
        }
        let pageBounds = page.bounds(for: .cropBox)
        let selections = anchor.rects(in: pageBounds).compactMap { page.selection(for: $0) }
        guard selections.count == anchor.normalizedRects.count,
              let combined = selections.first else {
            return (.movedFallback(page: target.page), nil)
        }
        for selection in selections.dropFirst() {
            combined.add(selection)
        }
        guard let resolvedText = combined.string,
              anchor.matches(text: resolvedText) else {
            return (.movedFallback(page: target.page), nil)
        }
        combined.color = UIColor.systemYellow.withAlphaComponent(0.45)
        return (.matchedAnchor(page: target.page), combined)
    }

    @MainActor
    static func resolveStudyNoteJump(
        for link: URL,
        pdfURL: URL,
        studyNoteURL: URL?,
        workspaceRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        document: PDFDocument?
    ) -> (page: Int, selection: PDFSelection?, resolution: IPadPDFJumpResolution)? {
        guard let target = IPadPDFDocumentHelpers.matchingStudyNotePDFTarget(
            for: link,
            pdfURL: pdfURL,
            studyNoteURL: studyNoteURL,
            workspaceRoot: workspaceRoot,
            workspace: workspace
        ) else { return nil }
        guard let document else {
            let page = max(1, target.page)
            return (page, nil, .pageOnly(page: page))
        }
        let resolved = resolveNavigationTarget(target, in: document)
        switch resolved.resolution {
        case .matchedAnchor(let page):
            return (page, resolved.selection, resolved.resolution)
        case .movedFallback(let page), .pageOnly(let page):
            return (page, nil, resolved.resolution)
        case .invalidPage:
            return (max(1, min(target.page, max(1, document.pageCount))), nil, resolved.resolution)
        }
    }

    static func jumpResolution(
        for region: LeafspanPDFCitedRegion,
        in document: PDFDocument
    ) -> (page: Int, selection: PDFSelection?, resolution: IPadPDFJumpResolution)? {
        guard let target = LeafspanPDFNavigationTarget(page: region.anchor.page, anchor: region.anchor) else {
            return nil
        }
        let resolved = resolveNavigationTarget(target, in: document)
        let page = resolved.resolution == .invalidPage(requestedPage: target.page) ? nil : target.page
        return (page ?? target.page, resolved.selection, resolved.resolution)
    }

    static func bannerMessage(for resolution: IPadPDFJumpResolution) -> (message: String, symbolName: String, isWarning: Bool) {
        switch resolution {
        case .matchedAnchor(let page):
            return (
                String(format: String(localized: "Jumped to cited passage · p. %d"), page),
                "mappin.and.ellipse",
                false
            )
        case .movedFallback(let page):
            return (
                String(format: String(localized: "Cited passage moved · p. %d"), page),
                "exclamationmark.triangle",
                true
            )
        case .pageOnly(let page):
            return (
                String(format: String(localized: "Jumped to p. %d"), page),
                "arrow.turn.down.right",
                false
            )
        case .invalidPage(let requestedPage):
            return (
                String(format: String(localized: "Page %d is out of range"), requestedPage),
                "exclamationmark.triangle",
                true
            )
        }
    }
}

struct IPadPDFJumpPulseOverlay: View {
    let active: Bool

    var body: some View {
        if active {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.accentColor.opacity(0.65), lineWidth: 2.5)
                .padding(4)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

struct IPadPDFJumpArrivalBanner: View {
    let message: String
    let symbolName: String
    let isWarning: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isWarning ? Color.orange : Color.accentColor)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                (isWarning ? Color.orange : Color.accentColor).opacity(0.28),
                lineWidth: 0.8
            )
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        .padding(.top, 12)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .accessibilityIdentifier("leafspan.pdf.jumpBanner")
    }
}

struct IPadPDFJumpFeedbackModifier: ViewModifier {
    let url: URL
    let loadedDocumentURL: URL?
    let document: PDFDocument
    let pendingNavigation: IPadPendingPDFNavigation?
    @Binding var appliedNavigationToken: UInt64
    @Binding var currentPage: Int
    @Binding var focusedSelection: PDFSelection?
    @Binding var resolution: IPadPDFJumpResolution?
    @Binding var navigationToken: UInt64
    let onConsumeNavigation: ((UInt64) -> Void)?

    @State private var bannerInfo: (message: String, symbolName: String, isWarning: Bool)?
    @State private var jumpPulseActive = false
    @State private var feedbackTask: Task<Void, Never>?
    @State private var lastPresentedToken: UInt64 = 0

    private var pendingNavigationTaskID: String {
        let loadedPath = loadedDocumentURL?.standardizedFileURL.path ?? ""
        return "\(loadedPath)#\(pendingNavigation?.token ?? 0)"
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                IPadPDFJumpPulseOverlay(active: jumpPulseActive)
            }
            .overlay(alignment: .top) {
                if let bannerInfo {
                    IPadPDFJumpArrivalBanner(
                        message: bannerInfo.message,
                        symbolName: bannerInfo.symbolName,
                        isWarning: bannerInfo.isWarning
                    )
                }
            }
            .animation(.easeOut(duration: 0.22), value: bannerInfo?.message)
            .animation(.easeOut(duration: 0.25), value: jumpPulseActive)
            .task(id: pendingNavigationTaskID) {
                applyPendingNavigationIfNeeded()
            }
            .onAppear {
                presentFeedbackIfNeeded()
            }
            .onChange(of: navigationToken) { _, _ in
                presentFeedbackIfNeeded()
            }
            .onChange(of: url) { _, _ in
                feedbackTask?.cancel()
                feedbackTask = nil
                bannerInfo = nil
                jumpPulseActive = false
                lastPresentedToken = 0
            }
            .onDisappear {
                feedbackTask?.cancel()
                feedbackTask = nil
            }
    }

    private func applyPendingNavigationIfNeeded() {
        guard let pendingNavigation,
              loadedDocumentURL?.standardizedFileURL.path == url.standardizedFileURL.path,
              appliedNavigationToken != pendingNavigation.token else {
            return
        }
        appliedNavigationToken = pendingNavigation.token
        let resolved = IPadPDFAnchorHelper.resolveNavigationTarget(pendingNavigation.target, in: document)
        if resolved.resolution != .invalidPage(requestedPage: pendingNavigation.target.page) {
            currentPage = min(max(1, pendingNavigation.target.page), document.pageCount)
        }
        focusedSelection = resolved.selection
        resolution = resolved.resolution
        navigationToken &+= 1
        onConsumeNavigation?(pendingNavigation.token)
    }

    private func presentFeedbackIfNeeded() {
        guard navigationToken > 0,
              navigationToken != lastPresentedToken,
              let resolution else {
            return
        }
        lastPresentedToken = navigationToken
        presentFeedback(for: resolution)
    }

    private func presentFeedback(for resolution: IPadPDFJumpResolution) {
        feedbackTask?.cancel()
        bannerInfo = IPadPDFAnchorHelper.bannerMessage(for: resolution)
        if case .invalidPage = resolution {
            jumpPulseActive = false
        } else {
            jumpPulseActive = true
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            jumpPulseActive = false
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            bannerInfo = nil
        }
    }
}

enum IPadPDFCitedRegionsSyncPolicy {
    static func shouldRescan(savedURL: URL?, workspaceRoot: URL?) -> Bool {
        guard let savedURL, let workspaceRoot else { return false }
        guard case .success = LeafspanPathSecurity.validateContainedURL(
            savedURL,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return false
        }
        return true
    }
}

struct IPadPDFCitedRegionsSyncModifier: ViewModifier {
    let url: URL
    let loadedDocumentURL: URL?
    let document: PDFDocument?
    let workspaceRoot: URL?
    let pdfReloadToken: Int
    let libraryRevision: Int
    let markdownDocuments: [LeafspanDocument]
    let protectedNotePaths: Set<String>
    @ObservedObject var annotations: IPadPDFAnnotationSession
    @State private var markdownSaveToken: UInt64 = 0
    @State private var protectionToken: UInt64 = 0

    private var taskID: String {
        let loadedPath = loadedDocumentURL?.standardizedFileURL.path ?? ""
        return "\(loadedPath)#\(pdfReloadToken)#\(libraryRevision)#\(markdownDocuments.count)#\(markdownSaveToken)#\(protectionToken)"
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: protectedNotePaths) { _, _ in
                protectionToken &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanMarkdownDidSave)) { notification in
                if IPadPDFCitedRegionsSyncPolicy.shouldRescan(
                    savedURL: notification.object as? URL,
                    workspaceRoot: workspaceRoot
                ) {
                    markdownSaveToken &+= 1
                }
            }
            .task(id: taskID) {
                guard let doc = document,
                      loadedDocumentURL?.standardizedFileURL.path == url.standardizedFileURL.path,
                      let root = workspaceRoot else {
                    if !annotations.citedRegions.isEmpty || !annotations.citedPageCounts.isEmpty {
                        annotations.citedRegions = []
                        annotations.citedPageCounts = [:]
                        annotations.citedRegionsRevision &+= 1
                    }
                    return
                }
                let targetURL = url.standardizedFileURL
                let rawSources = markdownDocuments.map {
                    ($0.url, $0.url.deletingPathExtension().lastPathComponent)
                }
                await IPadPDFCitedOverlayRenderer.scanAndApplyCitedRegions(
                    pdfURL: targetURL,
                    workspaceRoot: root,
                    noteSources: rawSources,
                    protectedNotePaths: protectedNotePaths,
                    document: doc,
                    isCurrentDocument: { document === doc }
                ) { regions, pageCounts in
                    annotations.citedRegions = regions
                    annotations.citedPageCounts = pageCounts
                    annotations.citedRegionsRevision &+= 1
                }
            }
    }
}

enum IPadPDFOutlineAndSearchPopovers {
    @MainActor
    static func outline(
        items: [IPadPDFOutlineItem],
        theme: IPadActiveTheme,
        onSelectPage: @escaping (Int) -> Void
    ) -> some View {
        IPadPDFOutlineSheet(items: items, theme: theme, onSelectPage: onSelectPage)
    }

    @MainActor
    static func search(
        query: Binding<String>,
        hits: [IPadPDFSearchHit],
        theme: IPadActiveTheme,
        onSearch: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onSelectHit: @escaping (IPadPDFSearchHit) -> Void
    ) -> some View {
        IPadPDFSearchSheet(
            query: query,
            hits: hits,
            theme: theme,
            onSearch: onSearch,
            onClear: onClear,
            onSelectHit: onSelectHit
        )
    }
}

struct IPadPDFHighlightsPopoverContent: View {
    let document: PDFDocument
    let pdfURL: URL
    let workspaceRoot: URL?
    @ObservedObject var annotations: IPadPDFAnnotationSession
    @ObservedObject var highlightsFollowUp: IPadPDFHighlightsFollowUpController
    @Binding var currentPage: Int
    @Binding var showsPDFHighlights: Bool
    let isCompact: Bool
    let theme: IPadActiveTheme
    let onPresentNoteEditor: (IPadPDFNoteDraft, String) -> Void
    let onSave: (PDFDocument) -> Void
    let onQuoteToNote: (String, Int, LeafspanPDFSourceAnchor?) -> Void
    let onCopyAll: () -> Void
    var onExportDigest: (() -> Void)? = nil
    var onStartReview: (() -> Void)? = nil
    var onSelectCitedRegion: (LeafspanPDFCitedRegion) -> Void = { _ in }
    var onOpenCitingNote: (LeafspanPDFCitedRegion) -> Void = { _ in }

    var body: some View {
        IPadPDFHighlightsSheet(
            highlights: annotations.highlights,
            citedRegions: annotations.citedRegions,
            isInPopover: !isCompact,
            theme: theme,
            formatCitation: { item in
                let anchor = item.annotation.type == "Text"
                    ? nil
                    : IPadPDFAnchorHelper.sourceAnchor(
                        for: item.page,
                        bounds: item.annotation.bounds,
                        pageNumber: item.pageNumber
                    )
                return IPadPDFDocumentHelpers.formattedCitation(
                    url: pdfURL,
                    workspaceRoot: workspaceRoot,
                    excerpt: item.excerpt,
                    pageNumber: item.pageNumber,
                    anchor: anchor
                )
            },
            onSelectHighlight: { item in
                highlightsFollowUp.cancelPending()
                currentPage = item.pageNumber
                annotations.selectedAnnotation = IPadSelectedPDFAnnotation(
                    page: item.page,
                    annotation: item.annotation,
                    excerpt: item.excerpt
                )
                showsPDFHighlights = false
            },
            onEditNote: { item in
                highlightsFollowUp.requestNoteEdit(
                    for: item,
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    presentNoteEditor: onPresentNoteEditor
                )
            },
            onQuoteToNote: { item in
                let anchor = item.annotation.type == "Text"
                    ? nil
                    : IPadPDFAnchorHelper.sourceAnchor(
                        for: item.page,
                        bounds: item.annotation.bounds,
                        pageNumber: item.pageNumber
                    )
                highlightsFollowUp.requestDeferredAction(
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    perform: { onQuoteToNote(item.excerpt, item.pageNumber, anchor) }
                )
            },
            onDeleteHighlight: { item in
                annotations.removeAnnotation(
                    page: item.page,
                    annotation: item.annotation,
                    in: document,
                    onSave: onSave
                )
            },
            onCopyAll: {
                highlightsFollowUp.requestDeferredAction(
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    perform: onCopyAll
                )
            },
            onExportDigest: onExportDigest.map { action in
                {
                    highlightsFollowUp.requestDeferredAction(
                        isCompact: isCompact,
                        dismissHighlights: { showsPDFHighlights = false },
                        perform: action
                    )
                }
            },
            onStartReview: onStartReview.map { action in
                {
                    highlightsFollowUp.requestDeferredAction(
                        isCompact: isCompact,
                        dismissHighlights: { showsPDFHighlights = false },
                        perform: action
                    )
                }
            },
            onSelectCitedRegion: { region in
                highlightsFollowUp.cancelPending()
                showsPDFHighlights = false
                onSelectCitedRegion(region)
            },
            onOpenCitingNote: { region in
                highlightsFollowUp.requestDeferredAction(
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    perform: { onOpenCitingNote(region) }
                )
            }
        )
    }
}

enum IPadPDFActionPillVisibilityPolicy {
    static func shouldShow(
        isCompact: Bool,
        isCompactHUDVisible: Bool,
        isPDFInkMode: Bool,
        isRegionExcerptMode: Bool,
        hasSelectedAnnotation: Bool,
        isSearchPresented: Bool,
        isHighlightsPresented: Bool,
        isOutlinePresented: Bool,
        isDictationPresented: Bool = false
    ) -> Bool {
        guard isCompact else { return true }
        return isCompactHUDVisible
            || isPDFInkMode
            || isRegionExcerptMode
            || hasSelectedAnnotation
            || isSearchPresented
            || isHighlightsPresented
            || isOutlinePresented
            || isDictationPresented
    }
}

enum IPadPDFModalKind: Equatable {
    case outline
    case highlights
    case search
    case dictation
}

enum IPadPDFModalCoordinationPolicy {
    static func clearCompetingModals(
        for active: IPadPDFModalKind,
        isOutlinePresented: inout Bool,
        showsHighlights: inout Bool,
        showsSearch: inout Bool,
        showsDictation: inout Bool
    ) {
        if active != .outline && isOutlinePresented { isOutlinePresented = false }
        if active != .highlights && showsHighlights { showsHighlights = false }
        if active != .search && showsSearch { showsSearch = false }
        if active != .dictation && showsDictation { showsDictation = false }
    }

    static func resetAll(
        showsHighlights: inout Bool,
        showsSearch: inout Bool,
        showsDictation: inout Bool
    ) {
        showsHighlights = false
        showsSearch = false
        showsDictation = false
    }
}
