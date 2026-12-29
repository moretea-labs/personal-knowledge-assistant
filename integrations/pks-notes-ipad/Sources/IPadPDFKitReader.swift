import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

enum IPadPDFPageLayoutMode: String, CaseIterable, Identifiable {
    case singlePage
    case twoPageSpread
    case bookMode

    var id: String { rawValue }
}

enum IPadPDFScrollDirection: String, CaseIterable, Identifiable {
    case vertical
    case horizontal

    var id: String { rawValue }
}

enum IPadPDFDisplayConfiguration {
    static func resolve(
        layoutMode: IPadPDFPageLayoutMode,
        scrollDirection: IPadPDFScrollDirection,
        isCompact: Bool
    ) -> (displayMode: PDFDisplayMode, displayDirection: PDFDisplayDirection, displaysAsBook: Bool) {
        let direction: PDFDisplayDirection = scrollDirection == .horizontal ? .horizontal : .vertical
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        switch effectiveLayout {
        case .singlePage:
            return (
                displayMode: scrollDirection == .horizontal ? .singlePage : .singlePageContinuous,
                displayDirection: direction,
                displaysAsBook: false
            )
        case .twoPageSpread:
            return (
                displayMode: scrollDirection == .horizontal ? .twoUp : .twoUpContinuous,
                displayDirection: direction,
                displaysAsBook: false
            )
        case .bookMode:
            return (
                displayMode: scrollDirection == .horizontal ? .twoUp : .twoUpContinuous,
                displayDirection: direction,
                displaysAsBook: true
            )
        }
    }

    static func pageStep(
        layoutMode: IPadPDFPageLayoutMode,
        isCompact: Bool,
        currentPage: Int,
        pageCount: Int,
        forward: Bool
    ) -> Int {
        guard pageCount > 0 else { return 1 }
        let clampedCurrent = min(max(1, currentPage), pageCount)
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        let delta: Int
        switch effectiveLayout {
        case .singlePage:
            delta = 1
        case .twoPageSpread:
            delta = 2
        case .bookMode:
            if forward {
                delta = clampedCurrent == 1 ? 1 : 2
            } else {
                delta = clampedCurrent <= 2 ? 1 : 2
            }
        }
        return forward
            ? min(pageCount, clampedCurrent + delta)
            : max(1, clampedCurrent - delta)
    }

    static func pageIndicatorText(
        currentPage: Int,
        pageCount: Int,
        layoutMode: IPadPDFPageLayoutMode,
        isCompact: Bool
    ) -> String {
        guard pageCount > 0 else { return "0 / 0" }
        let clamped = min(max(1, currentPage), pageCount)
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        guard pageCount > 1 else { return "\(clamped) / \(pageCount)" }

        switch effectiveLayout {
        case .singlePage:
            return "\(clamped) / \(pageCount)"
        case .twoPageSpread:
            let left = clamped % 2 == 1 ? clamped : clamped - 1
            let right = min(pageCount, left + 1)
            return right > left ? "\(left)–\(right) / \(pageCount)" : "\(left) / \(pageCount)"
        case .bookMode:
            if clamped == 1 {
                return "1 / \(pageCount)"
            }
            let left = clamped % 2 == 0 ? clamped : clamped - 1
            let right = min(pageCount, left + 1)
            return right > left ? "\(left)–\(right) / \(pageCount)" : "\(left) / \(pageCount)"
        }
    }
}

struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var focusedSelection: PDFSelection?
    var displayMode: PDFDisplayMode = .singlePageContinuous
    var displayDirection: PDFDisplayDirection = .vertical
    var displaysAsBook: Bool = false
    var selectedAnnotationBounds: (PDFPage, CGRect)? = nil
    var isInkMode: Bool = false
    var inkTool: IPadPDFInkTool = .pen
    var inkColor: UIColor = .label
    var inkLineWidth: CGFloat = 2.5
    var pencilOnly: Bool = false
    var isRegionExcerptMode: Bool = false
    var citedRegionsRevision: UInt64 = 0
    var documentMutationRevision: UInt64 = 0
    var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)? = nil
    var onTapCitedRegion: ((String) -> Void)? = nil
    var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)? = nil
    var onCaptureRegionExcerpt: ((UIImage, Int) -> Void)? = nil

    func makeCoordinator() -> IPadPDFKitReaderCoordinator {
        IPadPDFKitReaderCoordinator(
            currentPage: $currentPage,
            onSelectAnnotation: onSelectAnnotation,
            onDidAnnotate: onDidAnnotate
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = displayMode
        view.displayDirection = displayDirection
        view.displaysAsBook = displaysAsBook
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        syncCoordinator(context.coordinator)

        context.coordinator.beginProgrammaticUpdate()
        defer { context.coordinator.endProgrammaticUpdate() }

        syncDocumentOrLayout(in: view, coordinator: context.coordinator)
        syncNavigationOrSelection(in: view, coordinator: context.coordinator)

        if let request = highlightRequest {
            applyHighlightRequest(request, in: view)
        }
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: IPadPDFKitReaderCoordinator) {
        coordinator.detach()
    }

    private func syncCoordinator(_ coordinator: IPadPDFKitReaderCoordinator) {
        coordinator.currentPage = $currentPage
        coordinator.onSelectAnnotation = onSelectAnnotation
        coordinator.onTapCitedRegion = onTapCitedRegion
        coordinator.onDidAnnotate = onDidAnnotate
        coordinator.onCaptureRegionExcerpt = onCaptureRegionExcerpt
        coordinator.updateRegionExcerptMode(isRegionExcerptMode)
        coordinator.updateInkOverlay(
            enabled: isInkMode,
            tool: inkTool,
            color: inkColor,
            lineWidth: inkLineWidth,
            pencilOnly: pencilOnly
        )
        coordinator.updateSelectionHighlight(selectedAnnotationBounds)
    }

    private func syncDocumentOrLayout(in view: PDFView, coordinator: IPadPDFKitReaderCoordinator) {
        if view.document !== document {
            coordinator.flushPendingInkIfNeeded()
            view.document = document
            view.displayMode = displayMode
            view.displayDirection = displayDirection
            view.displaysAsBook = displaysAsBook
            view.autoScales = true
            coordinator.lastPublishedPage = nil
            coordinator.pendingTargetPage = currentPage
            coordinator.lastCitedRegionsRevision = citedRegionsRevision
            coordinator.lastDocumentMutationRevision = documentMutationRevision
            return
        }

        if coordinator.lastDocumentMutationRevision != documentMutationRevision {
            coordinator.lastDocumentMutationRevision = documentMutationRevision
            coordinator.refreshAfterDocumentMutation(
                in: view,
                document: document,
                targetPageNumber: currentPage,
                selectionBounds: selectedAnnotationBounds
            )
        }

        let layoutChanged = view.displayMode != displayMode
            || view.displayDirection != displayDirection
            || view.displaysAsBook != displaysAsBook
        if layoutChanged {
            coordinator.flushPendingInkIfNeeded()
            let anchorPageIndex = min(
                max(0, currentPage - 1),
                max(0, document.pageCount - 1)
            )
            view.displayMode = displayMode
            view.displayDirection = displayDirection
            view.displaysAsBook = displaysAsBook
            view.autoScales = true
            if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
                view.layoutDocumentView()
                if let anchorPage = document.page(at: anchorPageIndex) {
                    view.go(to: anchorPage)
                }
                coordinator.updateSelectionHighlight(selectedAnnotationBounds)
            }
            coordinator.pendingTargetPage = currentPage
        }
        if coordinator.lastCitedRegionsRevision != citedRegionsRevision {
            coordinator.lastCitedRegionsRevision = citedRegionsRevision
            view.setNeedsDisplay()
            view.documentView?.setNeedsDisplay()
        }
    }

    private func syncNavigationOrSelection(in view: PDFView, coordinator: IPadPDFKitReaderCoordinator) {
        let targetIndex = min(
            max(0, currentPage - 1),
            max(0, document.pageCount - 1)
        )
        if let selection = focusedSelection {
            coordinator.pendingTargetPage = nil
            coordinator.lastPublishedPage = currentPage
            DispatchQueue.main.async {
                focusedSelection = nil
            }
            if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
                view.layoutDocumentView()
                if let targetPage = selection.pages.first {
                    view.go(to: targetPage)
                }
                view.go(to: selection)
                view.setCurrentSelection(selection, animate: true)
            } else {
                coordinator.scheduleDeferredSelectionNavigation(selection, expectedPage: currentPage, in: view)
            }
            return
        }

        guard coordinator.lastPublishedPage != currentPage || coordinator.pendingTargetPage == currentPage,
              let targetPage = document.page(at: targetIndex) else {
            return
        }
        if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
            if view.currentPage !== targetPage {
                view.layoutDocumentView()
                view.go(to: targetPage)
            }
            if view.currentPage === targetPage {
                coordinator.pendingTargetPage = nil
                coordinator.lastPublishedPage = currentPage
            } else {
                coordinator.scheduleDeferredNavigation(
                    to: targetIndex,
                    expectedPage: currentPage,
                    in: view
                )
            }
        } else {
            coordinator.scheduleDeferredNavigation(
                to: targetIndex,
                expectedPage: currentPage,
                in: view
            )
        }
    }

    private func applyHighlightRequest(_ request: IPadPDFHighlightRequest, in view: PDFView) {
        switch request.action {
        case .clearSelection:
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
            }
        case .add(let color, let subtype):
            guard let selection = view.currentSelection else {
                DispatchQueue.main.async {
                    highlightRequest = nil
                    onDidAnnotate?(nil, String(localized: "Select text first to highlight"))
                }
                return
            }
            let created = addMarkupAnnotations(for: selection, color: color, subtype: subtype)
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
                if !created.isEmpty {
                    let label: String
                    switch subtype {
                    case .underline: label = String(localized: "Underlined")
                    case .strikeOut: label = String(localized: "Strikethrough added")
                    default: label = String(localized: "Highlighted")
                    }
                    onDidAnnotate?(.added(created), label)
                }
            }
        case .removeInSelection:
            guard let selection = view.currentSelection else {
                DispatchQueue.main.async {
                    highlightRequest = nil
                    onDidAnnotate?(nil, String(localized: "Select highlighted text or tap a highlight directly"))
                }
                return
            }
            let removed = removeMarkupAnnotations(in: selection)
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
                if !removed.isEmpty {
                    onDidAnnotate?(.removed(removed), String(localized: "Markup removed"))
                } else {
                    onDidAnnotate?(nil, String(localized: "No highlight found in selection"))
                }
            }
        }
    }

    private func addMarkupAnnotations(
        for selection: PDFSelection,
        color: UIColor,
        subtype: PDFAnnotationSubtype
    ) -> [(PDFPage, PDFAnnotation)] {
        var created: [(PDFPage, PDFAnnotation)] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 1, bounds.height > 1 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = color
                page.addAnnotation(annotation)
                created.append((page, annotation))
            }
        }
        return created
    }

    private func removeMarkupAnnotations(in selection: PDFSelection) -> [(PDFPage, PDFAnnotation)] {
        IPadPDFCitedOverlayRenderer.removeUserMarkupAnnotations(in: selection)
    }
}
