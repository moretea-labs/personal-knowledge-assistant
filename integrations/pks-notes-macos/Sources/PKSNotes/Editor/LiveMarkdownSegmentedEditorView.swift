import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownSegmentedEditorView: View {
    @Binding var text: String
    let segments: [MacLiveDocumentSegment]
    let referenceDefinitions: [String: String]
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let language: AppLanguage
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let effectiveDocumentIdentity: String
    let layoutInsets: LiveMarkdownEditorLayoutInsets?
    let cachedSegments: [MacLiveDocumentSegment]
    let cachedSegmentsDocumentIdentity: String
    let cachedSegmentsVersion: UInt64
    let jumpRequest: LiveMarkdownJumpRequest?
    let lastHandledJumpSequence: UInt64
    let findJumpRequest: LiveMarkdownJumpRequest?
    let pendingSegmentFocus: LiveMarkdownSegmentFocus?
    let showingFindBar: Bool
    let findMatches: [NSRange]
    let findMatchIndex: Int
    let editingBlockIDs: Set<String>
    let highlightedJumpBlockID: String?
    let onOpenLink: ((URL) -> Bool)?
    let onResolveDroppedFileURLs: (([URL]) -> String?)?
    let onFocusDidBegin: (() -> Void)?
    let onSpliceSegment: (NSRange, String) -> Void
    let onToggleEditSource: (String) -> Void
    let onUpdateBlockSource: (LeafspanLiveRichBlock, String) -> Void
    var onDuplicateBlock: ((LeafspanLiveRichBlock) -> Void)? = nil
    let onEditTable: (LeafspanLiveMarkdownTable) -> Void
    let onApplyJumpRequest: (LiveMarkdownJumpRequest, [MacLiveDocumentSegment], ScrollViewProxy) -> Void
    let onApplyFindJumpRequest: (LiveMarkdownJumpRequest?, [MacLiveDocumentSegment], ScrollViewProxy) -> Void
    let onInvalidateScrollGuard: () -> Void
    @State private var enclosingScrollView: NSScrollView?

    var body: some View {
        let indexedSegments = segments.enumerated().map {
            (ordinal: $0.offset, segment: $0.element, stableID: MacLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset))
        }
        let ns = text as NSString
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                Group {
                    if indexedSegments.count <= LiveMarkdownTextEditor.eagerSegmentThreshold {
                        VStack(alignment: .leading, spacing: 8) {
                            segmentRows(indexedSegments, ns: ns)
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            segmentRows(indexedSegments, ns: ns)
                        }
                    }
                }
                .frame(maxWidth: layoutInsets?.contentWidth ?? .infinity, alignment: .leading)
                .clipped()
                .padding(.leading, layoutInsets?.horizontalInset ?? 0)
                .padding(.trailing, layoutInsets.map { max($0.horizontalInset, $0.trailingMinimumInset) } ?? 0)
                .padding(.top, layoutInsets?.topInset ?? 0)
                .padding(.bottom, max(layoutInsets?.bottomInset ?? 0, 32))
                .frame(maxWidth: .infinity, alignment: .top)
                .background {
                    EnclosingScrollViewProbe { scrollView in
                        scrollView.hasHorizontalScroller = false
                        LeafspanScrollChrome.apply(to: scrollView)
                        if enclosingScrollView !== scrollView {
                            DispatchQueue.main.async { enclosingScrollView = scrollView }
                        }
                    }
                    .frame(width: 0, height: 0)
                }
            }
            .onAppear {
                let targetSegments = cachedSegments.isEmpty ? segments : cachedSegments
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    onApplyJumpRequest(req, targetSegments, proxy)
                }
                onApplyFindJumpRequest(findJumpRequest, targetSegments, proxy)
            }
            .onChange(of: effectiveDocumentIdentity) { oldID, newID in
                if let sv = enclosingScrollView {
                    let previousY = Double(max(0, sv.contentView.bounds.origin.y))
                    if !oldID.isEmpty {
                        let existing = DocumentEditorPositionStore.position(for: oldID)
                        DocumentEditorPositionStore.set(
                            DocumentEditorPosition(
                                selectionLocation: existing?.selectionLocation ?? 0,
                                selectionLength: existing?.selectionLength ?? 0,
                                scrollY: previousY
                            ),
                            for: oldID
                        )
                    }
                }
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    onApplyJumpRequest(req, cachedSegments, proxy)
                } else if let sv = enclosingScrollView {
                    let storedY = CGFloat(DocumentEditorPositionStore.position(for: newID)?.scrollY ?? 0)
                    let maxY = sv.documentView.map { max(0, $0.bounds.height - sv.contentView.bounds.height) } ?? storedY
                    let targetY = min(max(0, storedY), maxY)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    sv.contentView.scroll(to: NSPoint(x: sv.contentView.bounds.origin.x, y: targetY))
                    sv.reflectScrolledClipView(sv.contentView)
                    CATransaction.commit()
                }
                onApplyFindJumpRequest(findJumpRequest, cachedSegments, proxy)
            }
            .onChange(of: cachedSegmentsDocumentIdentity) { _, _ in
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    onApplyJumpRequest(req, cachedSegments, proxy)
                }
                onApplyFindJumpRequest(findJumpRequest, cachedSegments, proxy)
            }
            .onChange(of: cachedSegmentsVersion) { _, _ in
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    onApplyJumpRequest(req, cachedSegments, proxy)
                }
                onApplyFindJumpRequest(findJumpRequest, cachedSegments, proxy)
            }
            .onChange(of: jumpRequest) { _, req in
                guard let req, req.sequence != lastHandledJumpSequence else { return }
                onApplyJumpRequest(req, cachedSegments, proxy)
            }
            .onChange(of: findJumpRequest) { _, req in
                onApplyFindJumpRequest(req, cachedSegments, proxy)
            }
            .onDisappear {
                if let sv = enclosingScrollView, !effectiveDocumentIdentity.isEmpty {
                    let currentY = Double(max(0, sv.contentView.bounds.origin.y))
                    let existing = DocumentEditorPositionStore.position(for: effectiveDocumentIdentity)
                    DocumentEditorPositionStore.set(
                        DocumentEditorPosition(
                            selectionLocation: existing?.selectionLocation ?? 0,
                            selectionLength: existing?.selectionLength ?? 0,
                            scrollY: currentY
                        ),
                        for: effectiveDocumentIdentity
                    )
                }
                onInvalidateScrollGuard()
            }
        }
    }

    @ViewBuilder
    private func segmentRows(
        _ indexedSegments: [(ordinal: Int, segment: MacLiveDocumentSegment, stableID: String)],
        ns: NSString
    ) -> some View {
        ForEach(indexedSegments, id: \.stableID) { item in
            VStack(alignment: .leading, spacing: 0) {
                switch item.segment {
                case .text(_, let range, let slice):
                    let segmentFocus = (pendingSegmentFocus?.stableID == item.stableID) ? pendingSegmentFocus : nil
                    let hasFollowingRichBlock: Bool = {
                        let nextIndex = item.ordinal + 1
                        guard indexedSegments.indices.contains(nextIndex) else { return false }
                        if case .rich = indexedSegments[nextIndex].segment { return true }
                        return false
                    }()
                    let cachedMinHeight: CGFloat? = (indexedSegments.count > LiveMarkdownTextEditor.eagerSegmentThreshold)
                        ? LiveMarkdownSegmentHeightCache.height(
                            documentIdentity: effectiveDocumentIdentity,
                            stableID: item.stableID,
                            text: slice
                        )
                        : nil
                    LiveMarkdownInlineNSTextViewRepresentable(
                        text: Binding(
                            get: { slice },
                            set: { newSlice in onSpliceSegment(range, newSlice) }
                        ),
                        theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, language: language,
                        externalReferenceDefinitions: referenceDefinitions, pendingFocus: segmentFocus,
                        hasFollowingRichBlock: hasFollowingRichBlock, currentNoteURL: currentNoteURL,
                        documentIdentity: effectiveDocumentIdentity, segmentStableID: item.stableID,
                        onOpenLink: onOpenLink, onResolveDroppedFileURLs: onResolveDroppedFileURLs, onFocusDidBegin: onFocusDidBegin
                    )
                    .frame(minHeight: cachedMinHeight)
                case .rich(let block):
                    let safeLoc = min(max(0, block.range.location), ns.length)
                    let safeLen = min(max(0, block.range.length), ns.length - safeLoc)
                    let rawSlice = ns.substring(with: NSRange(location: safeLoc, length: safeLen))
                    let activeFindMatch = (showingFindBar && findMatches.indices.contains(findMatchIndex)) ? findMatches[findMatchIndex] : nil
                    let isBlockFindHighlighted = activeFindMatch.map { $0.location >= block.range.location && $0.location < NSMaxRange(block.range) } ?? false
                    MacLiveInlineRichBlockCard(
                        block: block, rawSource: rawSlice, isEditingSource: editingBlockIDs.contains(block.id),
                        isFindHighlighted: isBlockFindHighlighted || highlightedJumpBlockID == block.id, theme: theme, isChinese: language.resolved == .simplifiedChinese,
                        workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL,
                        onToggleEditSource: { onToggleEditSource(block.id) },
                        onUpdateSource: { updatedBlockSource in onUpdateBlockSource(block, updatedBlockSource) },
                        onEditTable: onEditTable,
                        onDuplicateBlock: onDuplicateBlock.map { handler in { handler(block) } }
                    )
                }
            }
            .id(item.stableID)
        }
    }
}
