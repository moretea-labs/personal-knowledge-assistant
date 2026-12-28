import AppKit
import LeafspanShared
import SwiftUI

@MainActor
final class LiveMarkdownScrollJumpGuard {
    private(set) var generation: UInt64 = 0
    private(set) var activeDocumentIdentity: String = ""

    func updateDocumentIdentity(_ identity: String) {
        if activeDocumentIdentity != identity {
            activeDocumentIdentity = identity
            generation &+= 1
        }
    }

    func issueToken(for identity: String) -> UInt64 {
        updateDocumentIdentity(identity)
        generation &+= 1
        return generation
    }

    func invalidate() {
        generation &+= 1
    }

    func isValid(token: UInt64, documentIdentity: String) -> Bool {
        token == generation && activeDocumentIdentity == documentIdentity
    }
}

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
    var documentIdentity: String = ""
    var layoutInsets: LiveMarkdownEditorLayoutInsets? = nil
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
    @State private var cachedSegmentsVersion: UInt64 = 0
    @State private var cachedSegmentsDocumentIdentity: String = ""
    @State private var cachedReferenceDefinitions: [String: String] = [:]
    @State private var lastSplicedTextHash: Int = 0
    @State private var lastSplicedTextLength: Int = -1
    @State private var richBlockRefreshTask: Task<Void, Never>?
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var showingFindBar = false
    @State private var findQuery = ""
    @State private var findReplacement = ""
    @State private var findCaseSensitive = false
    @State private var findWholeWord = false
    @State private var findUseRegex = false
    @State private var findRegexError: String? = nil
    @State private var recentFindQueries: [String] = LiveMarkdownFindHistory.load()
    @State private var findShowsReplace = false
    @State private var findMatches: [NSRange] = []
    @State private var findMatchIndex = 0
    @State private var findJumpRequest: LiveMarkdownJumpRequest?
    @State private var findJumpSequence: UInt64 = 0
    @State private var segmentFocusSequence: UInt64 = 0
    @State private var lastHandledJumpSequence: UInt64 = 0
    @State private var lastHandledFindJumpSequence: UInt64 = 0
    @State private var highlightedJumpBlockID: String?
    @State private var scrollJumpGuard = LiveMarkdownScrollJumpGuard()

    private var isChinese: Bool {
        (AppLanguage(rawValue: languageRaw) ?? .system).resolved == .simplifiedChinese
    }

    private var effectiveDocumentIdentity: String {
        documentIdentity.isEmpty ? (currentNoteURL?.standardizedFileURL.path ?? "") : documentIdentity
    }

    nonisolated static func mightContainRichBlock(_ value: String) -> Bool {
        if value.contains("![") || value.contains("$$") {
            return true
        }
        if value.contains("|") && hasPotentialPipeTableSeparatorLine(in: value) {
            return true
        }
        guard value.contains("```") || value.contains("~~~") else { return false }
        // Plain code blocks (Swift, Python, JS, JSON, etc.) render natively inside
        // LiveMarkdownNSTextView without splitting into SwiftUI segments. Only rich
        // fence languages (Mermaid / Math) produce rich block segments.
        let lower = value.lowercased()
        return lower.contains("mermaid")
            || lower.contains("math")
            || lower.contains("latex")
            || lower.contains("katex")
            || lower.contains("```tex")
            || lower.contains("~~~tex")
    }

    /// Every GFM pipe table requires a separator row containing only `|`, `-`, `:`, and
    /// horizontal whitespace (with at least one `|` and one `-`). Scanning UTF-8 bytes
    /// avoids false positives from wiki-links (`[[Note|Alias]]`) or prose `||`.
    private nonisolated static func hasPotentialPipeTableSeparatorLine(in value: String) -> Bool {
        var hasPipe = false
        var hasDash = false
        var validSepLine = true
        for byte in value.utf8 {
            if byte == 10 || byte == 13 {
                if validSepLine && hasPipe && hasDash { return true }
                hasPipe = false
                hasDash = false
                validSepLine = true
            } else if validSepLine {
                switch byte {
                case 124: hasPipe = true   // '|'
                case 45:  hasDash = true   // '-'
                case 58, 32, 9: break      // ':', ' ', '\t'
                default: validSepLine = false
                }
            }
        }
        return validSepLine && hasPipe && hasDash
    }

    private func applyStructureSyncResult(_ result: StructureSyncResult) {
        richBlockRefreshTask?.cancel()
        richBlockRefreshTask = nil
        if cachedFrontmatter != result.frontmatter { cachedFrontmatter = result.frontmatter }
        cachedRichBlocks = result.richBlocks
        if cachedSegments != result.segments {
            cachedSegments = result.segments
            cachedSegmentsVersion &+= 1
        }
        cachedSegmentsDocumentIdentity = effectiveDocumentIdentity
        if cachedReferenceDefinitions != result.referenceDefinitions { cachedReferenceDefinitions = result.referenceDefinitions }
        editingBlockIDs = result.editingBlockIDs
        lastSplicedTextHash = result.lastSplicedTextHash
        lastSplicedTextLength = result.lastSplicedTextLength
    }

    private func refreshDocumentStructure(source: String? = nil) {
        let current = source ?? text
        guard Self.mightContainRichBlock(current) else {
            let nextFrontmatter = current.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: current) : nil
            if cachedFrontmatter != nextFrontmatter { cachedFrontmatter = nextFrontmatter }
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            if !cachedSegments.isEmpty {
                cachedSegments = []
                cachedSegmentsVersion &+= 1
            }
            cachedSegmentsDocumentIdentity = effectiveDocumentIdentity
            if !cachedReferenceDefinitions.isEmpty { cachedReferenceDefinitions = [:] }
            if !editingBlockIDs.isEmpty { editingBlockIDs.removeAll() }
            return
        }
        let structure = LiveMarkdownParsedDocumentCache.structure(for: current)
        if cachedFrontmatter != structure.frontmatter { cachedFrontmatter = structure.frontmatter }
        if structure.richBlocks != cachedRichBlocks {
            editingBlockIDs = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
                editingBlockIDs,
                previousBlocks: cachedRichBlocks,
                updatedBlocks: structure.richBlocks
            )
            cachedRichBlocks = structure.richBlocks
        }
        if structure.segments != cachedSegments {
            cachedSegments = structure.segments
            cachedSegmentsVersion &+= 1
        }
        cachedSegmentsDocumentIdentity = effectiveDocumentIdentity
        if structure.referenceDefinitions != cachedReferenceDefinitions {
            cachedReferenceDefinitions = structure.referenceDefinitions
        }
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

    struct SpliceSegmentResult: Equatable, Sendable {
        let updatedText: String
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [MacLiveDocumentSegment]
        let editingBlockIDs: Set<String>
        let lastSplicedTextHash: Int
        let lastSplicedTextLength: Int
        let shouldScheduleStructureRefresh: Bool
    }

    nonisolated static func computeSpliceSegmentSync(
        in currentText: String,
        range: NSRange,
        replacement: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> SpliceSegmentResult? {
        let ns = currentText as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let updated = ns.replacingCharacters(in: safeRange, with: replacement)
        guard updated != currentText else { return nil }
        let delta = (replacement as NSString).length - safeLen
        let shifted = LeafspanLiveMarkdownEngine.shiftingRichBlocks(previousBlocks, after: NSMaxRange(safeRange), by: delta)
        let nextEditingIDs = shifted == previousBlocks
            ? editingBlockIDs
            : LeafspanLiveRichBlock.remappingShiftedEditingIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                updatedBlocks: shifted
            )
        let nextSegments = shifted.isEmpty ? [] : MacLiveDocumentSegment.split(text: updated, richBlocks: shifted)
        return SpliceSegmentResult(
            updatedText: updated,
            richBlocks: shifted,
            segments: nextSegments,
            editingBlockIDs: nextEditingIDs,
            lastSplicedTextHash: updated.hashValue,
            lastSplicedTextLength: (updated as NSString).length,
            shouldScheduleStructureRefresh: mightContainRichBlock(replacement)
        )
    }

    private func spliceSegment(_ range: NSRange, with replacement: String) {
        guard let result = Self.computeSpliceSegmentSync(
            in: text,
            range: range,
            replacement: replacement,
            previousBlocks: cachedRichBlocks,
            editingBlockIDs: editingBlockIDs
        ) else { return }
        cachedRichBlocks = result.richBlocks
        if cachedSegments != result.segments {
            cachedSegments = result.segments
            cachedSegmentsVersion &+= 1
        }
        cachedSegmentsDocumentIdentity = effectiveDocumentIdentity
        if editingBlockIDs != result.editingBlockIDs {
            editingBlockIDs = result.editingBlockIDs
        }
        lastSplicedTextHash = result.lastSplicedTextHash
        lastSplicedTextLength = result.lastSplicedTextLength
        text = result.updatedText
        if result.updatedText.hasPrefix("---") || cachedFrontmatter != nil {
            let nextFM = result.updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: result.updatedText) : nil
            if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
        }
        if !cachedReferenceDefinitions.isEmpty || replacement.contains("]:") {
            let nextRefs = result.updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: result.updatedText) : [:]
            if cachedReferenceDefinitions != nextRefs { cachedReferenceDefinitions = nextRefs }
        }
        if result.shouldScheduleStructureRefresh {
            scheduleDebouncedStructureRefresh()
        }
    }

    private func recordCurrentFindQuery() {
        recentFindQueries = LiveMarkdownFindHistory.record(findQuery, into: recentFindQueries)
    }

    private func updateFindMatches(jumpToFirst: Bool) {
        findRegexError = LiveMarkdownFindMatcher.validatePattern(
            findQuery,
            caseSensitive: findCaseSensitive,
            useRegex: findUseRegex
        )
        if findRegexError != nil {
            findMatches = []
            findMatchIndex = 0
            return
        }
        findMatches = LiveMarkdownFindMatcher.matchRanges(
            for: findQuery,
            in: text,
            caseSensitive: findCaseSensitive,
            wholeWord: findWholeWord,
            useRegex: findUseRegex
        )
        if findMatches.isEmpty { findMatchIndex = 0; return }
        if jumpToFirst || !findMatches.indices.contains(findMatchIndex) { findMatchIndex = 0 }
        if jumpToFirst { navigateToCurrentFindMatch() }
    }

    private func replaceCurrentFindMatch() {
        guard findRegexError == nil,
              let result = LiveMarkdownFindMatcher.replacingMatch(
                  at: findMatchIndex,
                  in: text,
                  query: findQuery,
                  replacement: findReplacement,
                  caseSensitive: findCaseSensitive,
                  wholeWord: findWholeWord,
                  useRegex: findUseRegex
              ) else { return }
        recordCurrentFindQuery()
        text = result.updated
        findMatches = result.matches
        findMatchIndex = result.nextIndex
        if !findMatches.isEmpty {
            navigateToCurrentFindMatch()
        }
        if !cachedRichBlocks.isEmpty || Self.mightContainRichBlock(result.updated) {
            scheduleDebouncedStructureRefresh()
        }
    }

    private func replaceAllFindMatches() {
        guard findRegexError == nil,
              let result = LiveMarkdownFindMatcher.replacingAll(
                  in: text,
                  query: findQuery,
                  replacement: findReplacement,
                  caseSensitive: findCaseSensitive,
                  wholeWord: findWholeWord,
                  useRegex: findUseRegex
              ) else { return }
        recordCurrentFindQuery()
        text = result.updated
        findMatches = LiveMarkdownFindMatcher.matchRanges(
            for: findQuery,
            in: result.updated,
            caseSensitive: findCaseSensitive,
            wholeWord: findWholeWord,
            useRegex: findUseRegex
        )
        findMatchIndex = 0
        if !cachedRichBlocks.isEmpty || Self.mightContainRichBlock(result.updated) {
            scheduleDebouncedStructureRefresh()
        }
    }

    private func stepFindMatch(delta: Int) {
        guard !findMatches.isEmpty else { return }
        recordCurrentFindQuery()
        findMatchIndex = (findMatchIndex + delta + findMatches.count) % findMatches.count
        navigateToCurrentFindMatch()
    }

    nonisolated static func makeFindJumpRequest(
        match: NSRange,
        sequence: UInt64,
        noteURL: URL?,
        documentIdentity: String
    ) -> LiveMarkdownJumpRequest {
        let standardizedNote = noteURL?.standardizedFileURL
        let resolvedIdentity = documentIdentity.isEmpty ? standardizedNote?.path : documentIdentity
        return LiveMarkdownJumpRequest(
            utf16Offset: match.location,
            length: match.length,
            claimFocus: false,
            noteURL: standardizedNote,
            documentIdentity: resolvedIdentity,
            sequence: sequence
        )
    }

    private func navigateToCurrentFindMatch() {
        guard findMatches.indices.contains(findMatchIndex) else { return }
        let match = findMatches[findMatchIndex]
        if cachedRichBlocks.isEmpty {
            requestedFocusClaimsFirstResponder = false
            requestedFocusRange = match
        } else {
            findJumpSequence &+= 1
            findJumpRequest = Self.makeFindJumpRequest(
                match: match,
                sequence: findJumpSequence,
                noteURL: currentNoteURL,
                documentIdentity: effectiveDocumentIdentity
            )
        }
    }

    struct ActiveSegmentState: Equatable {
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [MacLiveDocumentSegment]
        let referenceDefinitions: [String: String]
    }

    /// Resolves the exact segment state for the current `effectiveDocumentIdentity` on Frame 1
    /// before `.onChange(of: effectiveDocumentIdentity)` fires, preventing a 1-frame flash of
    /// the previous document's segments or raw plain-text editor when switching notes.
    static func resolveActiveSegmentState(
        text: String,
        effectiveDocumentIdentity: String,
        cachedSegmentsDocumentIdentity: String,
        cachedRichBlocks: [LeafspanLiveRichBlock],
        cachedSegments: [MacLiveDocumentSegment],
        cachedReferenceDefinitions: [String: String]
    ) -> ActiveSegmentState {
        if cachedSegmentsDocumentIdentity == effectiveDocumentIdentity {
            let resolvedSegments = (!cachedRichBlocks.isEmpty && cachedSegments.isEmpty)
                ? MacLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks)
                : cachedSegments
            return ActiveSegmentState(
                richBlocks: cachedRichBlocks,
                segments: resolvedSegments,
                referenceDefinitions: cachedReferenceDefinitions
            )
        }
        guard mightContainRichBlock(text) else {
            return ActiveSegmentState(richBlocks: [], segments: [], referenceDefinitions: [:])
        }
        let structure = LiveMarkdownParsedDocumentCache.structure(for: text)
        return ActiveSegmentState(
            richBlocks: structure.richBlocks,
            segments: structure.segments,
            referenceDefinitions: structure.referenceDefinitions
        )
    }

    var body: some View {
        let activeState = Self.resolveActiveSegmentState(
            text: text,
            effectiveDocumentIdentity: effectiveDocumentIdentity,
            cachedSegmentsDocumentIdentity: cachedSegmentsDocumentIdentity,
            cachedRichBlocks: cachedRichBlocks,
            cachedSegments: cachedSegments,
            cachedReferenceDefinitions: cachedReferenceDefinitions
        )
        VStack(alignment: .leading, spacing: 0) {
            if showingFindBar {
                LiveMarkdownFindBar(
                    query: $findQuery,
                    replacement: $findReplacement,
                    caseSensitive: $findCaseSensitive,
                    wholeWord: $findWholeWord,
                    useRegex: $findUseRegex,
                    showsReplace: $findShowsReplace,
                    matchCount: findMatches.count,
                    currentIndex: findMatchIndex,
                    regexError: findRegexError,
                    recentQueries: recentFindQueries,
                    theme: theme,
                    isChinese: isChinese,
                    focusTrigger: findRequestSequence,
                    onPrevious: { stepFindMatch(delta: -1) },
                    onNext: { stepFindMatch(delta: 1) },
                    onReplaceCurrent: replaceCurrentFindMatch,
                    onReplaceAll: replaceAllFindMatches,
                    onSelectRecentQuery: { selected in
                        findQuery = selected
                        recentFindQueries = LiveMarkdownFindHistory.record(selected, into: recentFindQueries)
                    },
                    onClearRecentQueries: {
                        recentFindQueries = LiveMarkdownFindHistory.clear()
                    },
                    onDismiss: { showingFindBar = false; findJumpRequest = nil }
                )
                .padding(.horizontal, layoutInsets?.horizontalInset ?? 0)
                .padding(.top, layoutInsets != nil ? 10 : 0)
            }
            if let frontmatter = cachedFrontmatter, cachedSegmentsDocumentIdentity == effectiveDocumentIdentity {
                LiveMarkdownTagCapsuleBar(frontmatter: frontmatter, accentColor: theme.linkColor, inkColor: theme.ink, surfaceColor: theme.codeBackground, onTap: onOpenTags)
                    .frame(maxWidth: layoutInsets?.contentWidth ?? .infinity, alignment: .leading)
                    .padding(.leading, layoutInsets?.horizontalInset ?? 0)
                    .padding(.trailing, layoutInsets.map { max($0.horizontalInset, $0.trailingMinimumInset) } ?? 0)
                    .padding(.top, layoutInsets != nil ? 12 : 0)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            if activeState.richBlocks.isEmpty {
                LiveMarkdownNSTextViewRepresentable(
                    text: $text, requestedFocusRange: $requestedFocusRange,
                    requestedFocusClaimsFirstResponder: requestedFocusClaimsFirstResponder,
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, isChinese: isChinese,
                    currentNoteURL: currentNoteURL, documentIdentity: effectiveDocumentIdentity,
                    layoutInsets: layoutInsets,
                    onOpenLink: onOpenLink, onConfigureTextView: onConfigureTextView,
                    onResolveDroppedFileURLs: onResolveDroppedFileURLs, onFocusDidBegin: onFocusDidBegin
                )
            } else {
                segmentedLiveEditor(
                    segments: activeState.segments,
                    referenceDefinitions: activeState.referenceDefinitions
                )
            }
        }
        .onAppear {
            scrollJumpGuard.updateDocumentIdentity(effectiveDocumentIdentity)
            refreshDocumentStructure()
            applyJumpRequestIfNeeded(jumpRequest)
        }
        .onDisappear {
            richBlockRefreshTask?.cancel()
            scrollJumpGuard.invalidate()
        }
        .onChange(of: text) { _, newValue in
            if Self.consumeSpliceDedupSentinel(for: newValue, hash: lastSplicedTextHash, length: &lastSplicedTextLength) {
                // Already synchronized by spliceSegment / table save / rich-block source commit.
            } else if !cachedRichBlocks.isEmpty || Self.mightContainRichBlock(newValue) {
                scheduleDebouncedStructureRefresh()
            } else {
                let nextFM = newValue.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: newValue) : nil
                if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
            }
            if showingFindBar { updateFindMatches(jumpToFirst: false) }
        }
        .onChange(of: effectiveDocumentIdentity) { _, _ in
            scrollJumpGuard.updateDocumentIdentity(effectiveDocumentIdentity)
            richBlockRefreshTask?.cancel()
            richBlockRefreshTask = nil
            Self.resetSpliceDedupSentinel(hash: &lastSplicedTextHash, length: &lastSplicedTextLength)
            editingBlockIDs.removeAll()
            editingTable = nil
            let preservedJumpForCurrentNote = jumpRequest.map {
                $0.sequence == lastHandledJumpSequence
                    && $0.shouldPreserveAcrossIdentityChange(
                        noteURL: currentNoteURL,
                        documentIdentity: effectiveDocumentIdentity
                    )
            } ?? false
            if !preservedJumpForCurrentNote {
                pendingSegmentFocus = nil
                requestedFocusRange = nil
                highlightedJumpBlockID = nil
            }
            findJumpRequest = nil
            refreshDocumentStructure()
            applyJumpRequestIfNeeded(jumpRequest)
            if showingFindBar { updateFindMatches(jumpToFirst: false) }
        }
        .onChange(of: findRequestSequence) { _, seq in guard seq > 0 else { return }; showingFindBar = true; updateFindMatches(jumpToFirst: !findQuery.isEmpty) }
        .onChange(of: findQuery) { _, _ in updateFindMatches(jumpToFirst: true) }
        .onChange(of: findCaseSensitive) { _, _ in updateFindMatches(jumpToFirst: true) }
        .onChange(of: findWholeWord) { _, _ in updateFindMatches(jumpToFirst: true) }
        .onChange(of: findUseRegex) { _, _ in updateFindMatches(jumpToFirst: true) }
        .onChange(of: jumpRequest) { _, req in applyJumpRequestIfNeeded(req) }
        .onChange(of: cachedRichBlocks.isEmpty) { _, isEmpty in
            if isEmpty {
                applyJumpRequestIfNeeded(jumpRequest)
                applyFindJumpRequestToPlainTextIfNeeded(findJumpRequest)
            }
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
                        let result = Self.computeTableSaveSync(
                            in: text,
                            table: table,
                            updatedTable: updated,
                            previousBlocks: cachedRichBlocks,
                            editingBlockIDs: editingBlockIDs
                        )
                        applyStructureSyncResult(result)
                        editingTable = nil
                        if result.updatedText != text { text = result.updatedText }
                    },
                    onCancel: { editingTable = nil }
                )
            }
        }
    }

    nonisolated static let eagerSegmentThreshold = 28

    private func segmentedLiveEditor(
        segments: [MacLiveDocumentSegment],
        referenceDefinitions: [String: String]
    ) -> some View {
        let indexedSegments = segments.enumerated().map { (ordinal: $0.offset, segment: $0.element, stableID: MacLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset)) }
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
                    }
                    .frame(width: 0, height: 0)
                }
            }
            .id(effectiveDocumentIdentity)
            .onAppear {
                let targetSegments = cachedSegments.isEmpty ? segments : cachedSegments
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    applyJumpRequestToSegmented(req, in: targetSegments, proxy: proxy)
                }
                applyFindJumpRequestToSegmented(findJumpRequest, in: targetSegments, proxy: proxy)
            }
            .onChange(of: effectiveDocumentIdentity) { _, _ in
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    applyJumpRequestToSegmented(req, in: cachedSegments, proxy: proxy)
                }
                applyFindJumpRequestToSegmented(findJumpRequest, in: cachedSegments, proxy: proxy)
            }
            .onChange(of: cachedSegmentsDocumentIdentity) { _, _ in
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    applyJumpRequestToSegmented(req, in: cachedSegments, proxy: proxy)
                }
                applyFindJumpRequestToSegmented(findJumpRequest, in: cachedSegments, proxy: proxy)
            }
            .onChange(of: cachedSegmentsVersion) { _, _ in
                if let req = jumpRequest, req.sequence != lastHandledJumpSequence {
                    applyJumpRequestToSegmented(req, in: cachedSegments, proxy: proxy)
                }
                applyFindJumpRequestToSegmented(findJumpRequest, in: cachedSegments, proxy: proxy)
            }
            .onChange(of: jumpRequest) { _, req in
                guard let req, req.sequence != lastHandledJumpSequence else { return }
                applyJumpRequestToSegmented(req, in: cachedSegments, proxy: proxy)
            }
            .onChange(of: findJumpRequest) { _, req in
                applyFindJumpRequestToSegmented(req, in: cachedSegments, proxy: proxy)
            }
            .onDisappear { scrollJumpGuard.invalidate() }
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
                    let cachedMinHeight: CGFloat? = (indexedSegments.count > Self.eagerSegmentThreshold)
                        ? LiveMarkdownSegmentHeightCache.height(
                            documentIdentity: effectiveDocumentIdentity,
                            stableID: item.stableID,
                            text: slice
                        )
                        : nil
                    LiveMarkdownInlineNSTextViewRepresentable(
                        text: Binding(
                            get: { slice },
                            set: { newSlice in spliceSegment(range, with: newSlice) }
                        ),
                        theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, isChinese: isChinese,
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
                        isFindHighlighted: isBlockFindHighlighted || highlightedJumpBlockID == block.id, theme: theme, isChinese: isChinese,
                        workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL,
                        onToggleEditSource: {
                            if editingBlockIDs.contains(block.id) { editingBlockIDs.remove(block.id) } else { editingBlockIDs.insert(block.id) }
                        },
                        onUpdateSource: { updatedBlockSource in
                            guard let result = Self.computeRichBlockSourceUpdateSync(
                                in: text,
                                block: block,
                                updatedBlockSource: updatedBlockSource,
                                previousBlocks: cachedRichBlocks,
                                editingBlockIDs: editingBlockIDs
                            ) else { return }
                            applyStructureSyncResult(result)
                            if result.updatedText != text { text = result.updatedText }
                        },
                        onEditTable: { editingTable = $0 }
                    )
                }
            }
            .id(item.stableID)
        }
    }

    nonisolated static func shouldApplyPlainTextJump(
        _ req: LiveMarkdownJumpRequest?,
        isPlainTextMode: Bool,
        lastHandledSequence: UInt64,
        currentNoteURL: URL?,
        currentDocumentIdentity: String
    ) -> Bool {
        guard let req, isPlainTextMode, req.sequence != lastHandledSequence else { return false }
        return req.matchesTarget(noteURL: currentNoteURL, documentIdentity: currentDocumentIdentity)
    }

    private func applyJumpRequestIfNeeded(_ req: LiveMarkdownJumpRequest?) {
        guard let req,
              Self.shouldApplyPlainTextJump(
                  req,
                  isPlainTextMode: cachedRichBlocks.isEmpty,
                  lastHandledSequence: lastHandledJumpSequence,
                  currentNoteURL: currentNoteURL,
                  currentDocumentIdentity: effectiveDocumentIdentity
              ) else {
            return
        }
        lastHandledJumpSequence = req.sequence
        highlightedJumpBlockID = nil
        requestedFocusClaimsFirstResponder = req.claimFocus
        requestedFocusRange = NSRange(location: max(0, req.utf16Offset), length: max(0, req.length))
    }

    private func applyFindJumpRequestToPlainTextIfNeeded(_ req: LiveMarkdownJumpRequest?) {
        guard showingFindBar,
              let req,
              Self.shouldApplyPlainTextJump(
                  req,
                  isPlainTextMode: cachedRichBlocks.isEmpty,
                  lastHandledSequence: lastHandledFindJumpSequence,
                  currentNoteURL: currentNoteURL,
                  currentDocumentIdentity: effectiveDocumentIdentity
              ) else {
            return
        }
        lastHandledFindJumpSequence = req.sequence
        highlightedJumpBlockID = nil
        requestedFocusClaimsFirstResponder = req.claimFocus
        requestedFocusRange = NSRange(location: max(0, req.utf16Offset), length: max(0, req.length))
    }

    nonisolated static func shouldApplySegmentedJump(
        segmentsDocumentIdentity: String,
        currentDocumentIdentity: String
    ) -> Bool {
        segmentsDocumentIdentity == currentDocumentIdentity
    }

    nonisolated static func resolveSegmentedJumpTarget(
        _ req: LiveMarkdownJumpRequest?,
        segments: [MacLiveDocumentSegment],
        segmentsDocumentIdentity: String,
        currentNoteURL: URL?,
        currentDocumentIdentity: String
    ) -> (stableID: String, localOffset: Int?)? {
        guard let req,
              shouldApplySegmentedJump(
                  segmentsDocumentIdentity: segmentsDocumentIdentity,
                  currentDocumentIdentity: currentDocumentIdentity
              ),
              req.matchesTarget(noteURL: currentNoteURL, documentIdentity: currentDocumentIdentity) else {
            return nil
        }
        return MacLiveDocumentSegment.targetSegment(forUTF16Offset: req.utf16Offset, in: segments)
    }

    private func applyJumpRequestToSegmented(_ req: LiveMarkdownJumpRequest, in segments: [MacLiveDocumentSegment], proxy: ScrollViewProxy) {
        guard applySegmentedJump(req, in: segments, proxy: proxy) else {
            return
        }
        lastHandledJumpSequence = req.sequence
    }

    private func applyFindJumpRequestToSegmented(_ req: LiveMarkdownJumpRequest?, in segments: [MacLiveDocumentSegment], proxy: ScrollViewProxy) {
        guard showingFindBar, let req, req.sequence != lastHandledFindJumpSequence else {
            return
        }
        guard applySegmentedJump(req, in: segments, proxy: proxy) else {
            return
        }
        lastHandledFindJumpSequence = req.sequence
    }

    @discardableResult
    private func applySegmentedJump(_ req: LiveMarkdownJumpRequest?, in segments: [MacLiveDocumentSegment], proxy: ScrollViewProxy) -> Bool {
        guard let target = Self.resolveSegmentedJumpTarget(
            req,
            segments: segments,
            segmentsDocumentIdentity: cachedSegmentsDocumentIdentity,
            currentNoteURL: currentNoteURL,
            currentDocumentIdentity: effectiveDocumentIdentity
        ), let req else { return false }
        if target.localOffset == nil,
           let matchedSegment = segments.enumerated().first(where: { MacLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset) == target.stableID })?.element,
           case .rich(let block) = matchedSegment {
            highlightedJumpBlockID = block.id
        } else {
            highlightedJumpBlockID = nil
        }
        let targetIdentity = effectiveDocumentIdentity
        let token = scrollJumpGuard.issueToken(for: targetIdentity)
        let guardRef = scrollJumpGuard
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard guardRef.isValid(token: token, documentIdentity: targetIdentity) else { return }
                proxy.scrollTo(target.stableID, anchor: .center)
            }
        }
        // Re-center once async rich blocks (Mermaid/tables) above the target finish laying out.
        if segments.contains(where: { if case .rich = $0 { return true }; return false }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                MainActor.assumeIsolated {
                    guard guardRef.isValid(token: token, documentIdentity: targetIdentity) else { return }
                    proxy.scrollTo(target.stableID, anchor: .center)
                }
            }
        }
        if let localOffset = target.localOffset {
            segmentFocusSequence &+= 1
            pendingSegmentFocus = LiveMarkdownSegmentFocus(
                stableID: target.stableID, localOffset: localOffset, length: req.length,
                claimFocus: req.claimFocus, sequence: segmentFocusSequence
            )
        } else {
            pendingSegmentFocus = nil
        }
        return true
    }
}
