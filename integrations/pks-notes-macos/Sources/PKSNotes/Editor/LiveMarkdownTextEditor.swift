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

    private var appLanguage: AppLanguage {
        AppLanguage.restored(languageRaw)
    }

    private var isChinese: Bool {
        appLanguage.resolved == .simplifiedChinese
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

    typealias StructureSyncResult = LiveMarkdownStructureSyncSupport.StructureSyncResult
    typealias SpliceSegmentResult = LiveMarkdownStructureSyncSupport.SpliceSegmentResult

    nonisolated static func resetSpliceDedupSentinel(hash: inout Int, length: inout Int) {
        LiveMarkdownStructureSyncSupport.resetSpliceDedupSentinel(hash: &hash, length: &length)
    }

    nonisolated static func consumeSpliceDedupSentinel(for newValue: String, hash: Int, length: inout Int) -> Bool {
        LiveMarkdownStructureSyncSupport.consumeSpliceDedupSentinel(for: newValue, hash: hash, length: &length)
    }

    nonisolated static func computeTableSaveSync(
        in currentText: String,
        table: LeafspanLiveMarkdownTable,
        updatedTable: LeafspanLiveMarkdownTable,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult {
        LiveMarkdownStructureSyncSupport.computeTableSaveSync(
            in: currentText,
            table: table,
            updatedTable: updatedTable,
            previousBlocks: previousBlocks,
            editingBlockIDs: editingBlockIDs
        )
    }

    nonisolated static func computeRichBlockSourceUpdateSync(
        in currentText: String,
        block: LeafspanLiveRichBlock,
        updatedBlockSource: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult? {
        LiveMarkdownStructureSyncSupport.computeRichBlockSourceUpdateSync(
            in: currentText,
            block: block,
            updatedBlockSource: updatedBlockSource,
            previousBlocks: previousBlocks,
            editingBlockIDs: editingBlockIDs
        )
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

    nonisolated static func computeSpliceSegmentSync(
        in currentText: String,
        range: NSRange,
        replacement: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> SpliceSegmentResult? {
        LiveMarkdownStructureSyncSupport.computeSpliceSegmentSync(
            in: currentText,
            range: range,
            replacement: replacement,
            previousBlocks: previousBlocks,
            editingBlockIDs: editingBlockIDs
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
        if let nextRefs = Self.resolveReferenceDefinitionsAfterTextEdit(
            current: cachedReferenceDefinitions,
            replacement: replacement,
            updatedText: result.updatedText
        ) {
            cachedReferenceDefinitions = nextRefs
        }
        if result.shouldScheduleStructureRefresh {
            scheduleDebouncedStructureRefresh()
        }
    }

    nonisolated static func resolveReferenceDefinitionsAfterTextEdit(
        current: [String: String],
        replacement: String,
        updatedText: String
    ) -> [String: String]? {
        guard !current.isEmpty || replacement.contains("]:") else { return nil }
        let nextRefs = updatedText.contains("]:")
            ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText)
            : [:]
        return nextRefs == current ? nil : nextRefs
    }

    nonisolated static func clearedJumpHighlightAfterFindClear(
        currentHighlightID: String?,
        hadActiveFindJump: Bool
    ) -> String? {
        hadActiveFindJump ? nil : currentHighlightID
    }

    private func clearActiveFindJump() {
        highlightedJumpBlockID = Self.clearedJumpHighlightAfterFindClear(
            currentHighlightID: highlightedJumpBlockID,
            hadActiveFindJump: findJumpRequest != nil
        )
        findJumpRequest = nil
    }

    private func dismissFindBar() {
        showingFindBar = false
        clearActiveFindJump()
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
            clearActiveFindJump()
            return
        }
        findMatches = LiveMarkdownFindMatcher.matchRanges(
            for: findQuery,
            in: text,
            caseSensitive: findCaseSensitive,
            wholeWord: findWholeWord,
            useRegex: findUseRegex
        )
        if findMatches.isEmpty {
            findMatchIndex = 0
            clearActiveFindJump()
            return
        }
        if jumpToFirst || !findMatches.indices.contains(findMatchIndex) { findMatchIndex = 0 }
        if jumpToFirst { navigateToCurrentFindMatch() }
    }

    private func applyFindReplaceResult(
        updatedText: String,
        remainingMatches: [NSRange],
        nextIndex: Int,
        replacementText: String
    ) {
        recordCurrentFindQuery()
        text = updatedText
        findMatches = remainingMatches
        findMatchIndex = nextIndex
        if let nextRefs = Self.resolveReferenceDefinitionsAfterTextEdit(
            current: cachedReferenceDefinitions,
            replacement: replacementText,
            updatedText: updatedText
        ) {
            cachedReferenceDefinitions = nextRefs
        }
        if remainingMatches.isEmpty {
            clearActiveFindJump()
        } else {
            navigateToCurrentFindMatch()
        }
        if !cachedRichBlocks.isEmpty || Self.mightContainRichBlock(updatedText) {
            scheduleDebouncedStructureRefresh()
        }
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
        applyFindReplaceResult(
            updatedText: result.updated,
            remainingMatches: result.matches,
            nextIndex: result.nextIndex,
            replacementText: findReplacement
        )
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
        let remaining = LiveMarkdownFindMatcher.matchRanges(
            for: findQuery,
            in: result.updated,
            caseSensitive: findCaseSensitive,
            wholeWord: findWholeWord,
            useRegex: findUseRegex
        )
        applyFindReplaceResult(
            updatedText: result.updated,
            remainingMatches: remaining,
            nextIndex: 0,
            replacementText: findReplacement
        )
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
                    language: appLanguage,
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
                    onDismiss: dismissFindBar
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
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, language: appLanguage,
                    currentNoteURL: currentNoteURL, documentIdentity: effectiveDocumentIdentity,
                    layoutInsets: layoutInsets,
                    onOpenLink: onOpenLink, onConfigureTextView: onConfigureTextView,
                    onResolveDroppedFileURLs: onResolveDroppedFileURLs, onFocusDidBegin: onFocusDidBegin
                )
            } else {
                LiveMarkdownSegmentedEditorView(
                    text: $text,
                    segments: activeState.segments,
                    referenceDefinitions: activeState.referenceDefinitions,
                    theme: theme,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    language: appLanguage,
                    workspaceRoot: workspaceRoot,
                    currentNoteURL: currentNoteURL,
                    effectiveDocumentIdentity: effectiveDocumentIdentity,
                    layoutInsets: layoutInsets,
                    cachedSegments: cachedSegments,
                    cachedSegmentsDocumentIdentity: cachedSegmentsDocumentIdentity,
                    cachedSegmentsVersion: cachedSegmentsVersion,
                    jumpRequest: jumpRequest,
                    lastHandledJumpSequence: lastHandledJumpSequence,
                    findJumpRequest: findJumpRequest,
                    pendingSegmentFocus: pendingSegmentFocus,
                    showingFindBar: showingFindBar,
                    findMatches: findMatches,
                    findMatchIndex: findMatchIndex,
                    editingBlockIDs: editingBlockIDs,
                    highlightedJumpBlockID: highlightedJumpBlockID,
                    onOpenLink: onOpenLink,
                    onResolveDroppedFileURLs: onResolveDroppedFileURLs,
                    onFocusDidBegin: onFocusDidBegin,
                    onSpliceSegment: spliceSegment,
                    onToggleEditSource: { blockID in
                        if editingBlockIDs.contains(blockID) { editingBlockIDs.remove(blockID) } else { editingBlockIDs.insert(blockID) }
                    },
                    onUpdateBlockSource: { block, updatedBlockSource in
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
                    onDuplicateBlock: { block in
                        guard let result = LiveMarkdownStructureSyncSupport.computeRichBlockDuplicateSync(
                            in: text,
                            block: block,
                            previousBlocks: cachedRichBlocks,
                            editingBlockIDs: editingBlockIDs
                        ) else { return }
                        applyStructureSyncResult(result)
                        if result.updatedText != text { text = result.updatedText }
                    },
                    onEditTable: { editingTable = $0 },
                    onApplyJumpRequest: applyJumpRequestToSegmented,
                    onApplyFindJumpRequest: applyFindJumpRequestToSegmented,
                    onInvalidateScrollGuard: { scrollJumpGuard.invalidate() }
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
