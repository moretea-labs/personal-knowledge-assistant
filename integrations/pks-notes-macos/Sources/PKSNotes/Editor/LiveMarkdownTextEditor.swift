import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownTextEditor: View {
    @Binding var text: String
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let onOpenTags: (() -> Void)?
    let onOpenLink: ((URL) -> Bool)?
    let onConfigureTextView: ((NSTextView, NSScrollView) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var jumpRequest: LiveMarkdownJumpRequest? = nil
    var findRequestSequence: UInt64 = 0
    var onFocusDidBegin: (() -> Void)? = nil

    @AppStorage(AppLanguage.defaultsKey) private var languageRaw = AppLanguage.system.rawValue
    @State private var requestedFocusRange: NSRange?
    @State private var requestedFocusClaimsFirstResponder = true
    @State private var pendingSegmentFocus: LiveMarkdownSegmentFocus?
    @State private var cachedFrontmatter: LeafspanLiveFrontmatterSummary?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var cachedSegments: [MacLiveDocumentSegment] = []
    @State private var cachedReferenceDefinitions: [String: String] = [:]
    @State private var lastSplicedTextHash: Int = 0
    @State private var lastSplicedTextLength: Int = -1
    @State private var richBlockRefreshTask: Task<Void, Never>?
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var showingFindBar = false
    @State private var findQuery = ""
    @State private var findMatches: [NSRange] = []
    @State private var findMatchIndex = 0
    @State private var findJumpRequest: LiveMarkdownJumpRequest?
    @State private var findJumpSequence: UInt64 = 0
    @State private var segmentFocusSequence: UInt64 = 0

    private var isChinese: Bool {
        (AppLanguage(rawValue: languageRaw) ?? .system).resolved == .simplifiedChinese
    }

    private func mightContainRichBlock(_ value: String) -> Bool {
        value.contains("![") || value.contains("$$") || value.contains("```") || value.contains("~~~") || value.contains("|")
    }

    private func refreshDocumentStructure(source: String? = nil) {
        let current = source ?? text
        let nextFrontmatter = current.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: current) : nil
        if cachedFrontmatter != nextFrontmatter { cachedFrontmatter = nextFrontmatter }

        guard mightContainRichBlock(current) else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            if !cachedSegments.isEmpty { cachedSegments = [] }
            if !cachedReferenceDefinitions.isEmpty { cachedReferenceDefinitions = [:] }
            return
        }
        let parsedBlocks = LeafspanLiveMarkdownEngine.parse(current).richBlocks
        if parsedBlocks != cachedRichBlocks { cachedRichBlocks = parsedBlocks }
        let nextSegments = parsedBlocks.isEmpty ? [] : MacLiveDocumentSegment.split(text: current, richBlocks: parsedBlocks)
        if nextSegments != cachedSegments { cachedSegments = nextSegments }
        let nextRefs = current.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: current) : [:]
        if nextRefs != cachedReferenceDefinitions { cachedReferenceDefinitions = nextRefs }
    }

    private func scheduleDebouncedStructureRefresh() {
        richBlockRefreshTask?.cancel()
        richBlockRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            refreshDocumentStructure()
        }
    }

    private func shiftRichBlocks(_ blocks: [LeafspanLiveRichBlock], after editEnd: Int, by delta: Int) -> [LeafspanLiveRichBlock] {
        LeafspanLiveMarkdownEngine.shiftingRichBlocks(blocks, after: editEnd, by: delta)
    }

    private func spliceSegment(_ range: NSRange, with replacement: String) {
        let ns = text as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let updated = ns.replacingCharacters(in: safeRange, with: replacement)
        guard updated != text else { return }
        let delta = (replacement as NSString).length - safeLen
        let shifted = shiftRichBlocks(cachedRichBlocks, after: NSMaxRange(safeRange), by: delta)
        cachedRichBlocks = shifted
        cachedSegments = shifted.isEmpty ? [] : MacLiveDocumentSegment.split(text: updated, richBlocks: shifted)
        lastSplicedTextHash = updated.hashValue
        lastSplicedTextLength = (updated as NSString).length
        text = updated
        if updated.hasPrefix("---") || cachedFrontmatter != nil {
            let nextFM = updated.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updated) : nil
            if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
        }
        if !cachedReferenceDefinitions.isEmpty || replacement.contains("]:") {
            let nextRefs = updated.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updated) : [:]
            if cachedReferenceDefinitions != nextRefs { cachedReferenceDefinitions = nextRefs }
        }
        if mightContainRichBlock(replacement) {
            scheduleDebouncedStructureRefresh()
        }
    }

    private func updateFindMatches(jumpToFirst: Bool) {
        findMatches = LiveMarkdownFindMatcher.matchRanges(for: findQuery, in: text)
        if findMatches.isEmpty { findMatchIndex = 0; return }
        if jumpToFirst || !findMatches.indices.contains(findMatchIndex) { findMatchIndex = 0 }
        if jumpToFirst { navigateToCurrentFindMatch() }
    }

    private func stepFindMatch(delta: Int) {
        guard !findMatches.isEmpty else { return }
        findMatchIndex = (findMatchIndex + delta + findMatches.count) % findMatches.count
        navigateToCurrentFindMatch()
    }

    private func navigateToCurrentFindMatch() {
        guard findMatches.indices.contains(findMatchIndex) else { return }
        let match = findMatches[findMatchIndex]
        if cachedRichBlocks.isEmpty {
            requestedFocusClaimsFirstResponder = false
            requestedFocusRange = match
        } else {
            findJumpSequence &+= 1
            findJumpRequest = LiveMarkdownJumpRequest(utf16Offset: match.location, length: match.length, claimFocus: false, sequence: findJumpSequence)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showingFindBar {
                LiveMarkdownFindBar(
                    query: $findQuery, matchCount: findMatches.count, currentIndex: findMatchIndex,
                    theme: theme, isChinese: isChinese, focusTrigger: findRequestSequence,
                    onPrevious: { stepFindMatch(delta: -1) }, onNext: { stepFindMatch(delta: 1) },
                    onDismiss: { showingFindBar = false }
                )
            }
            if let frontmatter = cachedFrontmatter {
                LiveMarkdownTagCapsuleBar(frontmatter: frontmatter, accentColor: theme.linkColor, inkColor: theme.ink, surfaceColor: theme.codeBackground, onTap: onOpenTags)
            }
            if cachedRichBlocks.isEmpty {
                LiveMarkdownNSTextViewRepresentable(
                    text: $text, requestedFocusRange: $requestedFocusRange,
                    requestedFocusClaimsFirstResponder: requestedFocusClaimsFirstResponder,
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, isChinese: isChinese,
                    currentNoteURL: currentNoteURL,
                    onOpenLink: onOpenLink, onConfigureTextView: onConfigureTextView, onResolveDroppedFileURLs: onResolveDroppedFileURLs
                )
            } else {
                segmentedLiveEditor
            }
        }
        .onAppear { refreshDocumentStructure() }
        .onDisappear { richBlockRefreshTask?.cancel() }
        .onChange(of: text) { _, newValue in
            let len = (newValue as NSString).length
            if newValue.hashValue == lastSplicedTextHash && len == lastSplicedTextLength {
                lastSplicedTextLength = -1
            } else if !cachedRichBlocks.isEmpty || mightContainRichBlock(newValue) {
                scheduleDebouncedStructureRefresh()
            } else {
                let nextFM = newValue.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: newValue) : nil
                if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
            }
            if showingFindBar { updateFindMatches(jumpToFirst: false) }
        }
        .onChange(of: currentNoteURL) { _, _ in
            richBlockRefreshTask?.cancel()
            editingBlockIDs.removeAll()
            editingTable = nil
            pendingSegmentFocus = nil
            requestedFocusRange = nil
            findJumpRequest = nil
            refreshDocumentStructure()
            if showingFindBar { updateFindMatches(jumpToFirst: false) }
        }
        .onChange(of: findRequestSequence) { _, seq in guard seq > 0 else { return }; showingFindBar = true; updateFindMatches(jumpToFirst: !findQuery.isEmpty) }
        .onChange(of: findQuery) { _, _ in updateFindMatches(jumpToFirst: true) }
        .onChange(of: jumpRequest) { _, req in
            guard let req, cachedRichBlocks.isEmpty else { return }
            requestedFocusClaimsFirstResponder = req.claimFocus
            requestedFocusRange = NSRange(location: max(0, req.utf16Offset), length: max(0, req.length))
        }
        .sheet(
            isPresented: Binding(
                get: { editingTable != nil },
                set: { if !$0 { editingTable = nil } }
            )
        ) {
            if let table = editingTable {
                LiveMarkdownTableEditorSheet(
                    initialTable: table,
                    theme: theme,
                    isChinese: isChinese,
                    onSave: { updated in
                        text = updated.replacing(in: text)
                        editingTable = nil
                        refreshDocumentStructure()
                    },
                    onCancel: { editingTable = nil }
                )
            }
        }
    }

    static let eagerSegmentThreshold = 36

    private var segmentedLiveEditor: some View {
        let segments = cachedSegments.isEmpty ? MacLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks) : cachedSegments
        let indexedSegments = segments.enumerated().map { (ordinal: $0.offset, segment: $0.element, stableID: MacLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset)) }
        let referenceDefinitions = cachedReferenceDefinitions
        let ns = text as NSString
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                Group {
                    if indexedSegments.count <= Self.eagerSegmentThreshold {
                        VStack(alignment: .leading, spacing: 8) {
                            segmentRows(indexedSegments, ns: ns, referenceDefinitions: referenceDefinitions)
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            segmentRows(indexedSegments, ns: ns, referenceDefinitions: referenceDefinitions)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 32)
            }
            .onChange(of: jumpRequest) { _, req in applySegmentedJump(req, in: segments, proxy: proxy) }
            .onChange(of: findJumpRequest) { _, req in applySegmentedJump(req, in: segments, proxy: proxy) }
        }
    }

    @ViewBuilder
    private func segmentRows(
        _ indexedSegments: [(ordinal: Int, segment: MacLiveDocumentSegment, stableID: String)],
        ns: NSString,
        referenceDefinitions: [String: String]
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
                    LiveMarkdownInlineNSTextViewRepresentable(
                        text: Binding(
                            get: { slice },
                            set: { newSlice in spliceSegment(range, with: newSlice) }
                        ),
                        theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, isChinese: isChinese,
                        externalReferenceDefinitions: referenceDefinitions, pendingFocus: segmentFocus,
                        hasFollowingRichBlock: hasFollowingRichBlock, currentNoteURL: currentNoteURL,
                        onOpenLink: onOpenLink, onResolveDroppedFileURLs: onResolveDroppedFileURLs, onFocusDidBegin: onFocusDidBegin
                    )
                case .rich(let block):
                    let safeLoc = min(max(0, block.range.location), ns.length)
                    let safeLen = min(max(0, block.range.length), ns.length - safeLoc)
                    let rawSlice = ns.substring(with: NSRange(location: safeLoc, length: safeLen))
                    let activeFindMatch = (showingFindBar && findMatches.indices.contains(findMatchIndex)) ? findMatches[findMatchIndex] : nil
                    let isBlockFindHighlighted = activeFindMatch.map { $0.location >= block.range.location && $0.location < NSMaxRange(block.range) } ?? false
                    MacLiveInlineRichBlockCard(
                        block: block, rawSource: rawSlice, isEditingSource: editingBlockIDs.contains(block.id),
                        isFindHighlighted: isBlockFindHighlighted, theme: theme, isChinese: isChinese,
                        workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL,
                        onToggleEditSource: {
                            if editingBlockIDs.contains(block.id) { editingBlockIDs.remove(block.id) } else { editingBlockIDs.insert(block.id) }
                        },
                        onUpdateSource: { updatedBlockSource in
                            let prevBlocks = cachedRichBlocks
                            var remaining = editingBlockIDs
                            remaining.remove(block.id)
                            spliceSegment(block.range, with: updatedBlockSource)
                            refreshDocumentStructure()
                            editingBlockIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(remaining, previousBlocks: prevBlocks, editedBlock: block, updatedBlocks: cachedRichBlocks, replacementUTF16Length: (updatedBlockSource as NSString).length)
                        },
                        onEditTable: { editingTable = $0 }
                    )
                }
            }
            .id(item.stableID)
        }
    }

    private func applySegmentedJump(_ req: LiveMarkdownJumpRequest?, in segments: [MacLiveDocumentSegment], proxy: ScrollViewProxy) {
        guard let req, let target = MacLiveDocumentSegment.targetSegment(forUTF16Offset: req.utf16Offset, in: segments) else { return }
        proxy.scrollTo(target.stableID, anchor: .top)
        if let localOffset = target.localOffset {
            segmentFocusSequence &+= 1
            pendingSegmentFocus = LiveMarkdownSegmentFocus(
                stableID: target.stableID, localOffset: localOffset, length: req.length,
                claimFocus: req.claimFocus, sequence: segmentFocusSequence
            )
        } else {
            pendingSegmentFocus = nil
        }
    }
}

struct LiveMarkdownInlineNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let isChinese: Bool
    let externalReferenceDefinitions: [String: String]
    var pendingFocus: LiveMarkdownSegmentFocus? = nil
    var hasFollowingRichBlock: Bool = false
    var currentNoteURL: URL? = nil
    let onOpenLink: ((URL) -> Bool)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil
    var onFocusDidBegin: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> LiveMarkdownNSTextView {
        let textView = LiveMarkdownNSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude)
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.isChineseLocale = isChinese
        textView.registerForDraggedTypes([.fileURL, .string])
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs
        textView.onCheckboxToggled = { [weak coordinator = context.coordinator] result in
            coordinator?.parent.text = result.text
            coordinator?.restyle(textView)
        }
        textView.onFocusChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.restyleIfNeeded(textView, isFocusedOverride: focused)
            coordinator?.revalidateTrailingBlankHeightIfNeeded(textView)
            if focused { coordinator?.parent.onFocusDidBegin?() }
        }

        textView.string = text
        context.coordinator.textView = textView
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.applyInitialStyling(textView)
        if let pendingFocus {
            context.coordinator.applyPendingFocusIfNeeded(pendingFocus, in: textView)
        }
        return textView
    }

    func updateNSView(_ textView: LiveMarkdownNSTextView, context: Context) {
        context.coordinator.parent = self
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.isChineseLocale = isChinese
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
        if noteChanged {
            context.coordinator.lastNoteURL = currentNoteURL
            context.coordinator.isProgrammaticUpdate = true
            textView.applyNoteSwitchText(text)
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.lastMeasuredTextLength = -1
            context.coordinator.restyle(textView)
            textView.invalidateIntrinsicContentSize()
        } else if !textView.hasMarkedText() {
            if textView.string != text {
                context.coordinator.isProgrammaticUpdate = true
                textView.applyExternalTextPreservingUndo(text, selection: textView.selectedRange())
                context.coordinator.isProgrammaticUpdate = false
                context.coordinator.lastMeasuredTextLength = -1
                context.coordinator.restyle(textView)
                textView.invalidateIntrinsicContentSize()
            } else {
                context.coordinator.restyleIfThemeChanged(textView)
            }
        }

        if let pendingFocus {
            context.coordinator.applyPendingFocusIfNeeded(pendingFocus, in: textView)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LiveMarkdownNSTextView, context: Context) -> CGSize? {
        let targetWidth = max(200, proposal.width ?? max(nsView.bounds.width, 640))
        let coord = context.coordinator
        let current = nsView.string
        let h = current.hashValue
        let len = (current as NSString).length
        let sig = coord.themeSignature()
        let caretInTrailingBlank = hasFollowingRichBlock && nsView.isCaretInTrailingSeparatorBlankLines
        let containerWidthMatches = nsView.textContainer.map { abs($0.containerSize.width - targetWidth) <= 0.5 } ?? false
        if containerWidthMatches,
           abs(targetWidth - coord.lastMeasuredWidth) <= 0.5,
           h == coord.lastMeasuredTextHash,
           len == coord.lastMeasuredTextLength,
           sig == coord.lastMeasuredThemeSig,
           hasFollowingRichBlock == coord.lastMeasuredTrimmedTrailing,
           caretInTrailingBlank == coord.lastMeasuredCaretInTrailingBlank {
            return CGSize(width: targetWidth, height: coord.lastMeasuredHeight)
        }
        let height = nsView.measureInlineContentHeight(targetWidth: targetWidth, trimTrailingSeparatorBlankLines: hasFollowingRichBlock)
        coord.lastMeasuredWidth = targetWidth
        coord.lastMeasuredTextHash = h
        coord.lastMeasuredTextLength = len
        coord.lastMeasuredThemeSig = sig
        coord.lastMeasuredTrimmedTrailing = hasFollowingRichBlock
        coord.lastMeasuredCaretInTrailingBlank = caretInTrailingBlank
        coord.lastMeasuredHeight = height
        return CGSize(width: targetWidth, height: height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownInlineNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var lastNoteURL: URL?
        var isProgrammaticUpdate = false
        var lastMeasuredWidth: CGFloat = -1
        var lastMeasuredTextHash: Int = 0
        var lastMeasuredTextLength: Int = -1
        var lastMeasuredThemeSig: String = ""
        var lastMeasuredTrimmedTrailing: Bool = false
        var lastMeasuredCaretInTrailingBlank: Bool = false
        var lastMeasuredHeight: CGFloat = 28
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledSelection = NSRange(location: 0, length: 0)
        private var lastStyledIsFocused: Bool = false
        private var cachedDocument: LeafspanLiveMarkdownDocument?
        private var lastAppliedJumpSequence: UInt64 = 0

        init(parent: LiveMarkdownInlineNSTextViewRepresentable) {
            self.parent = parent
        }

        func applyPendingFocusIfNeeded(_ focus: LiveMarkdownSegmentFocus, in textView: LiveMarkdownNSTextView) {
            guard focus.sequence != lastAppliedJumpSequence else { return }
            lastAppliedJumpSequence = focus.sequence
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak textView] in
                guard let self, let textView else { return }
                let maxLen = (textView.string as NSString).length
                let safeLoc = min(max(0, focus.localOffset), maxLen)
                let safeLen = min(max(0, focus.length), maxLen - safeLoc)
                let targetRange = NSRange(location: safeLoc, length: safeLen)
                if focus.claimFocus { textView.window?.makeFirstResponder(textView) }
                textView.setSelectedRange(targetRange)
                self.restyleIfNeeded(textView)
                if safeLen > 0 { textView.showFindIndicator(for: targetRange) }
                guard let lm = textView.layoutManager, let tc = textView.textContainer else {
                    textView.scrollRangeToVisible(targetRange); return
                }
                lm.ensureLayout(for: tc)
                let totalGlyphs = lm.numberOfGlyphs
                var rect = (totalGlyphs > 0 && maxLen > 0)
                    ? lm.lineFragmentUsedRect(forGlyphAt: min(lm.glyphIndexForCharacter(at: min(safeLoc, maxLen - 1)), totalGlyphs - 1), effectiveRange: nil)
                    : NSRect(x: 0, y: 0, width: max(textView.bounds.width, 120), height: 28)
                rect.origin = NSPoint(x: rect.origin.x + textView.textContainerOrigin.x, y: rect.origin.y + textView.textContainerOrigin.y)
                rect.size.height = max(rect.size.height, 36)
                if let sv = textView.enclosingScrollView, let docView = sv.documentView {
                    let rectInDoc = textView.convert(rect, to: docView)
                    let clipBounds = sv.contentView.bounds
                    let maxY = max(0, docView.bounds.height - clipBounds.height)
                    let rawY = docView.isFlipped ? (rectInDoc.minY - 28) : (rectInDoc.maxY - clipBounds.height + 28)
                    sv.contentView.scroll(to: NSPoint(x: clipBounds.origin.x, y: min(max(0, rawY), maxY)))
                    sv.reflectScrolledClipView(sv.contentView)
                } else {
                    textView.scrollToVisible(rect.insetBy(dx: 0, dy: -28))
                }
            }
        }

        func applyInitialStyling(_ textView: LiveMarkdownNSTextView) {
            restyle(textView)
            lastThemeSignature = themeSignature()
        }

        func restyleIfThemeChanged(_ textView: LiveMarkdownNSTextView) {
            let sig = themeSignature()
            if sig != lastThemeSignature {
                lastThemeSignature = sig
                lastMeasuredTextLength = -1
                restyle(textView)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else { return }
            let updated = tv.string
            if parent.text != updated { parent.text = updated }
            restyle(tv)
            let targetWidth = max(200, tv.bounds.width > 1 ? tv.bounds.width : (lastMeasuredWidth > 0 ? lastMeasuredWidth : 640))
            let newHeight = tv.measureInlineContentHeight(targetWidth: targetWidth, trimTrailingSeparatorBlankLines: parent.hasFollowingRichBlock)
            if abs(newHeight - lastMeasuredHeight) > 0.5 {
                lastMeasuredWidth = targetWidth
                lastMeasuredHeight = newHeight
                lastMeasuredTextHash = updated.hashValue
                lastMeasuredTextLength = (updated as NSString).length
                lastMeasuredThemeSig = themeSignature()
                lastMeasuredTrimmedTrailing = parent.hasFollowingRichBlock
                lastMeasuredCaretInTrailingBlank = parent.hasFollowingRichBlock && tv.isCaretInTrailingSeparatorBlankLines
                tv.invalidateIntrinsicContentSize()
            }
        }

        func revalidateTrailingBlankHeightIfNeeded(_ tv: LiveMarkdownNSTextView) {
            guard parent.hasFollowingRichBlock else { return }
            let caretInTrailingBlank = tv.isCaretInTrailingSeparatorBlankLines
            if caretInTrailingBlank != lastMeasuredCaretInTrailingBlank {
                lastMeasuredTextLength = -1
                tv.invalidateIntrinsicContentSize()
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else { return }
            restyleIfNeeded(tv)
            revalidateTrailingBlankHeightIfNeeded(tv)
            SlashCommandPopoverController.shared.revalidateCaret(in: tv)
            WikiLinkPopoverController.shared.revalidateCaret(in: tv)
        }

        func textDidEndEditing(_ notification: Notification) {
            SlashCommandPopoverController.shared.dismiss()
            WikiLinkPopoverController.shared.dismiss()
            if let tv = notification.object as? LiveMarkdownNSTextView {
                revalidateTrailingBlankHeightIfNeeded(tv)
            }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL, let handler = parent.onOpenLink {
                if url.scheme == LeafspanWikiLinkCodec.scheme,
                   let relativeURL = LeafspanWikiLinkCodec.relativeURL(fromWikiLink: url) {
                    return handler(relativeURL)
                }
                return handler(url)
            }
            return false
        }

        func restyleIfNeeded(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            let currentText = textView.string
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            let savedSelection = textView.selectedRange()
            let activeBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               isFocused == lastStyledIsFocused,
               activeBounds == lastStyledActiveBounds,
               sig == lastThemeSignature {
                return
            }
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               sig == lastThemeSignature,
               let doc = cachedDocument,
               let storage = textView.textStorage,
               MacLiveMarkdownStyler.applySelectionChangeStyling(
                to: storage,
                document: doc,
                oldSelection: lastStyledSelection,
                oldIsFocused: lastStyledIsFocused,
                newSelection: savedSelection,
                newIsFocused: isFocused,
                theme: LiveMarkdownCoordinatorSupport.makeLiveTheme(parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
               ) {
                lastStyledIsFocused = isFocused
                lastStyledActiveBounds = activeBounds
                lastStyledSelection = savedSelection
                LiveMarkdownCoordinatorSupport.applyTypingAttributes(to: textView, storage: storage, savedSelection: savedSelection, theme: parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
                return
            }
            restyle(textView, isFocusedOverride: isFocused)
        }

        func restyle(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            guard let storage = textView.textStorage else { return }
            let savedSelection = textView.selectedRange()
            let currentText = textView.string
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledIsFocused = isFocused
            lastStyledSelection = savedSelection
            lastStyledActiveBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            lastThemeSignature = themeSignature()
            let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
            let result = MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: savedSelection,
                theme: liveTheme,
                externalReferenceDefinitions: parent.externalReferenceDefinitions,
                isFocused: isFocused
            )
            cachedDocument = result?.document
            textView.activeDecorations = result?.presentDecorations ?? []
            LiveMarkdownCoordinatorSupport.applyTypingAttributes(to: textView, storage: storage, savedSelection: savedSelection, theme: parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
            textView.refreshCodeBlockCopyButtons(precomputedBlocks: result?.fencedCodeBlocks ?? [])
            textView.needsDisplay = true
        }

        func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.isChinese)"
        }
    }
}


private struct LiveMarkdownNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var requestedFocusRange: NSRange?
    var requestedFocusClaimsFirstResponder: Bool = true
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let isChinese: Bool
    var currentNoteURL: URL? = nil
    let onOpenLink: ((URL) -> Bool)?
    let onConfigureTextView: ((NSTextView, NSScrollView) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = LiveMarkdownNSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.isChineseLocale = isChinese

        textView.registerForDraggedTypes([.fileURL, .string])
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs
        textView.onCheckboxToggled = { [weak coordinator = context.coordinator] result in
            coordinator?.parent.text = result.text
            coordinator?.restyle(textView)
        }
        textView.onFocusChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.restyleIfNeeded(textView, isFocusedOverride: focused)
        }

        textView.string = text
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.applyInitialStyling(textView)
        onConfigureTextView?(textView, scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? LiveMarkdownNSTextView else { return }
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.isChineseLocale = isChinese
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
        if noteChanged || (!textView.hasMarkedText() && textView.string != text) {
            if noteChanged { context.coordinator.lastNoteURL = currentNoteURL }
            context.coordinator.isProgrammaticUpdate = true
            if noteChanged { textView.applyNoteSwitchText(text) } else { textView.applyExternalTextPreservingUndo(text, selection: textView.selectedRange()) }
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
        } else if !textView.hasMarkedText() {
            context.coordinator.restyleIfThemeChanged(textView)
        }

        if let focusRange = requestedFocusRange {
            let maxLen = (textView.string as NSString).length
            let safeLoc = min(max(0, focusRange.location), maxLen)
            let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
            let clamped = NSRange(location: safeLoc, length: safeLen)
            if requestedFocusClaimsFirstResponder { textView.window?.makeFirstResponder(textView) }
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
            if safeLen > 0 { textView.showFindIndicator(for: clamped) }
            context.coordinator.restyleIfNeeded(textView)
            DispatchQueue.main.async {
                requestedFocusRange = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var lastNoteURL: URL?
        var isProgrammaticUpdate = false
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledSelection = NSRange(location: 0, length: 0)
        private var lastStyledIsFocused: Bool = false
        private var cachedDocument: LeafspanLiveMarkdownDocument?

        init(parent: LiveMarkdownNSTextViewRepresentable) {
            self.parent = parent
        }

        func applyInitialStyling(_ textView: LiveMarkdownNSTextView) {
            restyle(textView)
            lastThemeSignature = themeSignature()
        }

        func restyleIfThemeChanged(_ textView: LiveMarkdownNSTextView) {
            let sig = themeSignature()
            if sig != lastThemeSignature {
                lastThemeSignature = sig
                restyle(textView)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else { return }
            let updated = tv.string
            if parent.text != updated { parent.text = updated }
            restyle(tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else { return }
            restyleIfNeeded(tv)
            SlashCommandPopoverController.shared.revalidateCaret(in: tv)
            WikiLinkPopoverController.shared.revalidateCaret(in: tv)
        }

        func textDidEndEditing(_ notification: Notification) {
            SlashCommandPopoverController.shared.dismiss()
            WikiLinkPopoverController.shared.dismiss()
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL, let handler = parent.onOpenLink {
                if url.scheme == LeafspanWikiLinkCodec.scheme,
                   let relativeURL = LeafspanWikiLinkCodec.relativeURL(fromWikiLink: url) {
                    return handler(relativeURL)
                }
                return handler(url)
            }
            return false
        }

        func restyleIfNeeded(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            let currentText = textView.string
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            let savedSelection = textView.selectedRange()
            let activeBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               isFocused == lastStyledIsFocused,
               activeBounds == lastStyledActiveBounds,
               sig == lastThemeSignature {
                return
            }
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               sig == lastThemeSignature,
               let doc = cachedDocument,
               let storage = textView.textStorage,
               MacLiveMarkdownStyler.applySelectionChangeStyling(
                to: storage,
                document: doc,
                oldSelection: lastStyledSelection,
                oldIsFocused: lastStyledIsFocused,
                newSelection: savedSelection,
                newIsFocused: isFocused,
                theme: LiveMarkdownCoordinatorSupport.makeLiveTheme(parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
               ) {
                lastStyledIsFocused = isFocused
                lastStyledActiveBounds = activeBounds
                lastStyledSelection = savedSelection
                LiveMarkdownCoordinatorSupport.applyTypingAttributes(to: textView, storage: storage, savedSelection: savedSelection, theme: parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
                return
            }
            restyle(textView, isFocusedOverride: isFocused)
        }

        func restyle(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            guard let storage = textView.textStorage else { return }
            let savedSelection = textView.selectedRange()
            let currentText = textView.string
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledIsFocused = isFocused
            lastStyledSelection = savedSelection
            lastStyledActiveBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            lastThemeSignature = themeSignature()
            let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
            let result = MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: savedSelection,
                theme: liveTheme,
                isFocused: isFocused
            )
            cachedDocument = result?.document
            textView.activeDecorations = result?.presentDecorations ?? []
            LiveMarkdownCoordinatorSupport.applyTypingAttributes(to: textView, storage: storage, savedSelection: savedSelection, theme: parent.theme, fontSize: parent.fontSize, lineSpacing: parent.lineSpacing)
            textView.refreshCodeBlockCopyButtons(precomputedBlocks: result?.fencedCodeBlocks ?? [])
        }

        private func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.isChinese)"
        }
    }
}
