import LeafspanShared
import SwiftUI
import UIKit

struct IPadLiveMarkdownEditor: View {
    @Binding var text: String
    @Binding var selectionBox: Any?
    let theme: IPadActiveTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    var maxColumnWidth: CGFloat = IPadMarkdownReadingColumnLayout.maxWidth
    let useSerifFont: Bool
    var bodyDesignOverride: Font.Design? = nil
    let onOpenTags: (() -> Void)?
    let onOpenLink: ((URL) -> Bool)?
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var tagSuggestions: [LeafspanTagSummary] = []
    var onResolveNoteHeadings: ((String) -> [String])? = nil
    var onCreateWikiLinkNote: ((String) -> String?)? = nil
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil
    var scrollToRange: Binding<NSRange?>? = nil
    var undoBridge: IPadMarkdownEditorUndoBridge? = nil
    var onCommitProgrammaticEdit: ((_ before: String, _ after: String) -> Void)? = nil
    var isFocusMode: Bool = false
    var onOpenLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onCreateInteractiveCanvas: (() -> Void)? = nil
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var hasMarkedText = false
    @State private var requestedFocusRange: NSRange?
    @State private var requestedHeadingRange: NSRange?
    @State private var cachedFrontmatter: LeafspanLiveFrontmatterSummary?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var cachedSegments: [LeafspanLiveDocumentSegment] = []
    @State private var cachedReferenceDefinitions: [String: String] = [:]
    @State private var structureRefreshToken: UInt64 = 0
    @State private var lastSplicedText: String? = nil
    @State private var lastSplicedTextHash: Int = 0
    @State private var lastSplicedTextLength: Int = -1
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?

    private nonisolated static func mightContainRichBlock(_ value: String) -> Bool {
        value.contains("![") || value.contains("$$") || value.contains("```") || value.contains("~~~") || value.contains("|")
    }

    struct SpliceSegmentResult: Equatable, Sendable {
        let updatedText: String
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [LeafspanLiveDocumentSegment]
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
        let nextSegments = shifted.isEmpty ? [] : LeafspanLiveDocumentSegment.split(text: updated, richBlocks: shifted)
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

    struct SegmentedStructureState: Equatable {
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [LeafspanLiveDocumentSegment]
    }

    static func resolveSegmentedDisplayState(
        for text: String,
        isCompact: Bool,
        cachedRichBlocks: [LeafspanLiveRichBlock],
        cachedSegments: [LeafspanLiveDocumentSegment],
        syncedText: String? = nil,
        syncedTextHash: Int,
        syncedTextLength: Int
    ) -> SegmentedStructureState {
        guard !isCompact, !cachedRichBlocks.isEmpty else {
            return SegmentedStructureState(richBlocks: cachedRichBlocks, segments: cachedSegments)
        }
        if let syncedText, syncedText == text {
            let resolvedSegments = cachedSegments.isEmpty
                ? LeafspanLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks)
                : cachedSegments
            return SegmentedStructureState(richBlocks: cachedRichBlocks, segments: resolvedSegments)
        }
        let len = (text as NSString).length
        if text.hashValue == syncedTextHash && len == syncedTextLength {
            let resolvedSegments = cachedSegments.isEmpty
                ? LeafspanLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks)
                : cachedSegments
            return SegmentedStructureState(richBlocks: cachedRichBlocks, segments: resolvedSegments)
        }
        let parsedBlocks = mightContainRichBlock(text)
            ? LeafspanLiveMarkdownEngine.parse(text).richBlocks
            : []
        let nextSegments = parsedBlocks.isEmpty
            ? []
            : LeafspanLiveDocumentSegment.split(text: text, richBlocks: parsedBlocks)
        return SegmentedStructureState(richBlocks: parsedBlocks, segments: nextSegments)
    }

    private func refreshDocumentStructure(source: String? = nil) {
        let current = source ?? text
        let nextFM = current.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: current) : nil
        if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
        let currentHash = current.hashValue
        let currentLength = (current as NSString).length
        guard Self.mightContainRichBlock(current) else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            if !cachedSegments.isEmpty { cachedSegments = [] }
            if !cachedReferenceDefinitions.isEmpty { cachedReferenceDefinitions = [:] }
            if !editingBlockIDs.isEmpty { editingBlockIDs.removeAll() }
            lastSplicedText = current
            lastSplicedTextHash = currentHash
            lastSplicedTextLength = currentLength
            return
        }
        let parsed = LeafspanLiveMarkdownEngine.parse(current).richBlocks
        if parsed != cachedRichBlocks {
            editingBlockIDs = LeafspanLiveRichBlock.remappingShiftedEditingIDs(editingBlockIDs, previousBlocks: cachedRichBlocks, updatedBlocks: parsed)
            cachedRichBlocks = parsed
        }
        let nextSegments = parsed.isEmpty ? [] : LeafspanLiveDocumentSegment.split(text: current, richBlocks: parsed)
        if nextSegments != cachedSegments { cachedSegments = nextSegments }
        let nextRefs = current.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: current) : [:]
        if nextRefs != cachedReferenceDefinitions { cachedReferenceDefinitions = nextRefs }
        lastSplicedText = current
        lastSplicedTextHash = currentHash
        lastSplicedTextLength = currentLength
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
        cachedSegments = result.segments
        if editingBlockIDs != result.editingBlockIDs {
            editingBlockIDs = result.editingBlockIDs
        }
        lastSplicedText = result.updatedText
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
        if result.shouldScheduleStructureRefresh { structureRefreshToken &+= 1 }
    }

    private func commitExternalTextEdit(before: String, after: String) {
        if let onCommitProgrammaticEdit {
            onCommitProgrammaticEdit(before, after)
        } else {
            text = after
        }
    }

    private func applySuggestionBarEdit(before: String, after: String, caretRange: NSRange) {
        guard !hasMarkedText, !(undoBridge?.hasActiveMarkedText ?? false) else { return }
        structureRefreshToken = 0
        lastSplicedText = after
        lastSplicedTextHash = after.hashValue
        lastSplicedTextLength = (after as NSString).length
        commitExternalTextEdit(before: before, after: after)
        refreshDocumentStructure(source: after)
        selectionRange = caretRange
        selectionBox = IPadMarkdownSnippetHelper.selectionBox(
            for: caretRange,
            in: after,
            fallback: selectionBox
        )
        requestedFocusRange = caretRange
    }

    private var activeNonFocusingScrollBinding: Binding<NSRange?> {
        Binding(
            get: { requestedHeadingRange ?? scrollToRange?.wrappedValue },
            set: { newValue in
                if newValue == nil {
                    requestedHeadingRange = nil
                    scrollToRange?.wrappedValue = nil
                } else {
                    requestedHeadingRange = newValue
                }
            }
        )
    }

    var body: some View {
        let displayState = Self.resolveSegmentedDisplayState(
            for: text,
            isCompact: horizontalSizeClass == .compact,
            cachedRichBlocks: cachedRichBlocks,
            cachedSegments: cachedSegments,
            syncedText: lastSplicedText,
            syncedTextHash: lastSplicedTextHash,
            syncedTextLength: lastSplicedTextLength
        )
        let activeSegments = displayState.segments
        let horizontalPadding: CGFloat = horizontalSizeClass == .compact ? 16 : 24
        let hasFrontmatter = cachedFrontmatter != nil
        VStack(alignment: .leading, spacing: 0) {
            if let frontmatter = cachedFrontmatter {
                IPadLiveMarkdownTagCapsuleBar(frontmatter: frontmatter, theme: theme, onTap: onOpenTags)
                    .frame(maxWidth: maxColumnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 16)
            }
            if horizontalSizeClass == .compact || displayState.richBlocks.isEmpty {
                IPadLiveMarkdownUITextViewRepresentable(
                    text: $text, selectionBox: $selectionBox, selectionRange: $selectionRange, requestedFocusRange: $requestedFocusRange,
                    requestedScrollRange: activeNonFocusingScrollBinding,
                    hasMarkedText: $hasMarkedText,
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, useSerifFont: useSerifFont,
                    bodyDesignOverride: bodyDesignOverride,
                    onOpenLink: onOpenLink, currentNoteURL: currentNoteURL, undoBridge: undoBridge,
                    centeredColumnMaxWidth: maxColumnWidth,
                    minimumHorizontalPadding: horizontalPadding,
                    baseContentInset: UIEdgeInsets(top: hasFrontmatter ? 4 : 20, left: 0, bottom: 100, right: 0),
                    bottomScrollIndicatorInset: 76
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            let fullTextNS = text as NSString
                            let indexedSegments = activeSegments.enumerated().map {
                                (ordinal: $0.offset, segment: $0.element, stableID: LeafspanLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset))
                            }
                            ForEach(indexedSegments, id: \.stableID) { item in
                                Group {
                                    switch item.segment {
                            case .text(_, let range, let slice):
                                IPadLiveMarkdownUITextViewRepresentable(
                                    text: Binding(get: { slice }, set: { spliceSegment(range, with: $0) }),
                                    selectionBox: $selectionBox, selectionRange: $selectionRange, requestedFocusRange: $requestedFocusRange,
                                    hasMarkedText: $hasMarkedText,
                                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, useSerifFont: useSerifFont,
                                    bodyDesignOverride: bodyDesignOverride,
                                    onOpenLink: onOpenLink, isScrollEnabled: false, segmentOffset: range.location,
                                    resolveFullDocumentText: { text }, externalReferenceDefinitions: cachedReferenceDefinitions,
                                    currentNoteURL: currentNoteURL, undoBridge: undoBridge
                                )
                            case .rich(let block):
                                let rawSource = (block.range.location >= 0 && NSMaxRange(block.range) <= fullTextNS.length) ? fullTextNS.substring(with: block.range) : ""
                                IPadLiveInlineRichBlockCard(
                                    block: block, rawSource: rawSource, isEditingSource: editingBlockIDs.contains(block.id),
                                    theme: theme, workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL,
                                    onToggleEditSource: {
                                        if editingBlockIDs.contains(block.id) { editingBlockIDs.remove(block.id) } else { editingBlockIDs.insert(block.id) }
                                    },
                                    onUpdateSource: { updatedSource in
                                        let currentText = text
                                        let currentNS = currentText as NSString
                                        guard block.range.location >= 0, NSMaxRange(block.range) <= currentNS.length else { return }
                                        let previousBlocks = cachedRichBlocks
                                        var remainingEditing = editingBlockIDs
                                        remainingEditing.remove(block.id)
                                        let updatedText = currentNS.replacingCharacters(in: block.range, with: updatedSource)
                                        let updatedBlocks = Self.mightContainRichBlock(updatedText) ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks : []
                                        let nextEditingIDs: Set<String> = updatedBlocks.isEmpty ? [] : LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(remainingEditing, previousBlocks: previousBlocks, editedBlock: block, updatedBlocks: updatedBlocks, replacementUTF16Length: (updatedSource as NSString).length)
                                        let nextFM = updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updatedText) : nil
                                        let nextRefs = updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText) : [:]
                                        structureRefreshToken = 0
                                        if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
                                        cachedRichBlocks = updatedBlocks
                                        cachedSegments = updatedBlocks.isEmpty ? [] : LeafspanLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
                                        if cachedReferenceDefinitions != nextRefs { cachedReferenceDefinitions = nextRefs }
                                        editingBlockIDs = nextEditingIDs
                                        lastSplicedText = updatedText
                                        lastSplicedTextHash = updatedText.hashValue
                                        lastSplicedTextLength = (updatedText as NSString).length
                                        commitExternalTextEdit(before: currentText, after: updatedText)
                                    },
                                    onEditTable: { editingTable = $0 },
                                    onDuplicateBlock: {
                                        let currentText = text
                                        guard let duplicate = LeafspanLiveRichBlockActions.duplicatingBlock(block, in: currentText) else { return }
                                        let previousBlocks = cachedRichBlocks
                                        let updatedText = duplicate.updatedText
                                        let updatedBlocks = Self.mightContainRichBlock(updatedText) ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks : []
                                        let replacementLen = NSMaxRange(duplicate.insertedRange) - block.range.location
                                        let nextEditingIDs: Set<String> = updatedBlocks.isEmpty ? [] : LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(editingBlockIDs, previousBlocks: previousBlocks, editedBlock: block, updatedBlocks: updatedBlocks, replacementUTF16Length: replacementLen)
                                        structureRefreshToken = UUID()
                                        cachedRichBlocks = updatedBlocks
                                        cachedSegments = updatedBlocks.isEmpty ? [] : LeafspanLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
                                        editingBlockIDs = nextEditingIDs
                                        lastSplicedText = updatedText
                                        lastSplicedTextHash = updatedText.hashValue
                                        lastSplicedTextLength = (updatedText as NSString).length
                                        commitExternalTextEdit(before: currentText, after: updatedText)
                                    },
                                    onOpenLeafnote: onOpenLeafnote,
                                    onSplitLeafnote: onSplitLeafnote
                                )
                                    }
                                }
                                .id(item.stableID)
                            }
                        if case .rich = activeSegments.last {
                            Button {
                                let current = text
                                let updated = current + "\n\n"
                                structureRefreshToken = 0
                                lastSplicedText = updated
                                lastSplicedTextHash = updated.hashValue
                                lastSplicedTextLength = (updated as NSString).length
                                commitExternalTextEdit(before: current, after: updated)
                                refreshDocumentStructure(source: updated)
                                requestedFocusRange = NSRange(location: (updated as NSString).length, length: 0)
                            } label: {
                                Text(String(localized: "Tap to continue writing…"))
                                    .font(.subheadline)
                                    .foregroundStyle(theme.mutedInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: maxColumnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, hasFrontmatter ? 4 : 16)
                    .padding(.bottom, 100)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear {
                        scrollSegmentedTarget(requestedFocusRange, proxy: scrollProxy, activeSegments: activeSegments, anchor: .center)
                        if let headingRange = requestedHeadingRange {
                            scrollSegmentedTarget(headingRange, proxy: scrollProxy, activeSegments: activeSegments, anchor: .top, useProportionalAnchor: true)
                            requestedHeadingRange = nil
                        }
                        if let pendingScroll = scrollToRange?.wrappedValue {
                            scrollSegmentedTarget(pendingScroll, proxy: scrollProxy, activeSegments: activeSegments, anchor: .bottom)
                            scrollToRange?.wrappedValue = nil
                        }
                    }
                    .onChange(of: requestedFocusRange) { _, targetRange in
                        scrollSegmentedTarget(targetRange, proxy: scrollProxy, activeSegments: activeSegments, anchor: .center)
                    }
                    .onChange(of: requestedHeadingRange) { _, headingRange in
                        guard let headingRange else { return }
                        scrollSegmentedTarget(headingRange, proxy: scrollProxy, activeSegments: activeSegments, anchor: .top, useProportionalAnchor: true)
                        requestedHeadingRange = nil
                    }
                    .onChange(of: scrollToRange?.wrappedValue) { _, targetRange in
                        guard let targetRange else { return }
                        scrollSegmentedTarget(targetRange, proxy: scrollProxy, activeSegments: activeSegments, anchor: .bottom)
                        scrollToRange?.wrappedValue = nil
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            let activeMarkedText = hasMarkedText || (undoBridge?.hasActiveMarkedText ?? false)
            IPadMarkdownSlashCommandBar(
                text: $text,
                selection: selectionRange,
                theme: theme,
                maxColumnWidth: maxColumnWidth,
                horizontalPadding: horizontalPadding,
                bottomPadding: isFocusMode ? 20 : 76,
                hasMarkedText: activeMarkedText,
                onInsertedRange: { requestedFocusRange = $0 },
                onCommitEdit: { before, after, caretRange in
                    applySuggestionBarEdit(before: before, after: after, caretRange: caretRange)
                },
                onCreateInteractiveCanvas: onCreateInteractiveCanvas
            )
            IPadWikiLinkSuggestionBar(
                text: $text,
                selection: selectionRange,
                candidates: wikiLinkCandidates,
                currentNoteURL: currentNoteURL,
                workspaceRoot: workspaceRoot,
                theme: theme,
                currentHeadings: headings,
                maxColumnWidth: maxColumnWidth,
                horizontalPadding: horizontalPadding,
                bottomPadding: isFocusMode ? 20 : 76,
                hasMarkedText: activeMarkedText,
                onInsertedRange: { requestedFocusRange = $0 },
                onCommitEdit: { before, after, caretRange in
                    applySuggestionBarEdit(before: before, after: after, caretRange: caretRange)
                },
                onResolveNoteHeadings: onResolveNoteHeadings,
                onCreateAndLink: onCreateWikiLinkNote
            )
            IPadTagSuggestionBar(
                text: $text,
                selection: selectionRange,
                tags: tagSuggestions,
                theme: theme,
                maxColumnWidth: maxColumnWidth,
                horizontalPadding: horizontalPadding,
                bottomPadding: isFocusMode ? 20 : 76,
                hasMarkedText: activeMarkedText,
                onInsertedRange: { requestedFocusRange = $0 },
                onCommitEdit: { before, after, caretRange in
                    applySuggestionBarEdit(before: before, after: after, caretRange: caretRange)
                }
            )
        }
        .sheet(isPresented: Binding(get: { editingTable != nil }, set: { if !$0 { editingTable = nil } })) {
            if let table = editingTable {
                IPadTableEditorSheet(
                    initialTable: table,
                    theme: theme,
                    onSave: { updated in
                        let currentText = text
                        let prevBlocks = cachedRichBlocks
                        let updatedText = updated.replacing(in: currentText)
                        let updatedBlocks = Self.mightContainRichBlock(updatedText) ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks : []
                        let nextEditingIDs: Set<String>
                        if updatedBlocks.isEmpty {
                            nextEditingIDs = []
                        } else if let editedBlock = prevBlocks.first(where: { $0.range == table.range }) {
                            let deltaLen = (updatedText as NSString).length - (currentText as NSString).length + table.range.length
                            nextEditingIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(editingBlockIDs, previousBlocks: prevBlocks, editedBlock: editedBlock, updatedBlocks: updatedBlocks, replacementUTF16Length: deltaLen)
                        } else {
                            nextEditingIDs = LeafspanLiveRichBlock.remappingShiftedEditingIDs(editingBlockIDs, previousBlocks: prevBlocks, updatedBlocks: updatedBlocks)
                        }
                        let nextFM = updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updatedText) : nil
                        let nextRefs = updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText) : [:]
                        structureRefreshToken = 0
                        if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
                        cachedRichBlocks = updatedBlocks
                        cachedSegments = updatedBlocks.isEmpty ? [] : LeafspanLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
                        if cachedReferenceDefinitions != nextRefs { cachedReferenceDefinitions = nextRefs }
                        editingBlockIDs = nextEditingIDs
                        lastSplicedText = updatedText
                        lastSplicedTextHash = updatedText.hashValue
                        lastSplicedTextLength = (updatedText as NSString).length
                        commitExternalTextEdit(before: currentText, after: updatedText)
                        editingTable = nil
                    },
                    onCancel: { editingTable = nil }
                )
            }
        }
        .onAppear {
            refreshDocumentStructure()
            applyPendingHeadingScrollIfNeeded()
        }
        .task(id: structureRefreshToken) {
            guard structureRefreshToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            refreshDocumentStructure()
        }
        .onChange(of: text) { _, newValue in
            if let lastSplicedText, lastSplicedText == newValue {
                return
            }
            let len = (newValue as NSString).length
            if newValue.hashValue == lastSplicedTextHash && len == lastSplicedTextLength {
                return
            }
            if horizontalSizeClass != .compact && !cachedRichBlocks.isEmpty {
                structureRefreshToken = 0
                refreshDocumentStructure(source: newValue)
            } else if Self.mightContainRichBlock(newValue) {
                structureRefreshToken &+= 1
            } else {
                let nextFM = newValue.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: newValue) : nil
                if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
            }
        }
        .onChange(of: horizontalSizeClass) { _, newSizeClass in
            if newSizeClass != .compact {
                structureRefreshToken = 0
                refreshDocumentStructure()
            }
        }
        .onChange(of: currentNoteURL) { _, _ in
            structureRefreshToken = 0
            lastSplicedText = nil
            lastSplicedTextHash = 0
            lastSplicedTextLength = -1
            editingBlockIDs.removeAll()
            editingTable = nil
            requestedFocusRange = nil
            requestedHeadingRange = nil
            selectionRange = NSRange(location: 0, length: 0)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            refreshDocumentStructure()
        }
        .onChange(of: scrollToHeadingID?.wrappedValue) { _, _ in
            applyPendingHeadingScrollIfNeeded()
        }
    }

    static func resolvedDeferredFocusRange(
        requestedFocus: NSRange,
        currentRequestedFocus: NSRange?,
        scheduledNoteURL: URL?,
        currentNoteURL: URL?,
        textUTF16Length: Int,
        segmentOffset: Int,
        isScrollEnabled: Bool
    ) -> (local: NSRange, global: NSRange)? {
        guard scheduledNoteURL == currentNoteURL,
              currentRequestedFocus == requestedFocus else {
            return nil
        }
        let maxLen = max(0, textUTF16Length)
        let localLoc = requestedFocus.location - segmentOffset
        guard isScrollEnabled || (localLoc >= 0 && localLoc <= maxLen) else { return nil }
        let safeLoc = min(max(0, localLoc), maxLen)
        let safeLen = min(max(0, requestedFocus.length), maxLen - safeLoc)
        let clamped = NSRange(location: safeLoc, length: safeLen)
        let globalClamped = NSRange(location: clamped.location + segmentOffset, length: clamped.length)
        return (clamped, globalClamped)
    }

    static func shouldPublishDeferredSelection(
        scheduledNoteURL: URL?,
        currentNoteURL: URL?
    ) -> Bool {
        scheduledNoteURL == currentNoteURL
    }

    static func isInternalNoteLink(_ url: URL) -> Bool {
        url.scheme == LeafspanWikiLinkCodec.scheme || url.isFileURL || url.scheme == nil
    }

    static func resolvedHeadingJumpRange(
        for headingID: Int,
        in headings: [LeafspanMarkdownHeading],
        fallbackText: String
    ) -> NSRange? {
        let pool = headings.isEmpty ? LeafspanMarkdownParser.headings(in: fallbackText) : headings
        guard let heading = pool.first(where: { $0.id == headingID }) else { return nil }
        return NSRange(location: heading.utf16Offset, length: 0)
    }

    static func segmentedScrollAnchor(
        for targetRange: NSRange,
        in segment: LeafspanLiveDocumentSegment,
        defaultAnchor: UnitPoint
    ) -> UnitPoint {
        guard case .text(_, let range, _) = segment, range.length > 0 else {
            return defaultAnchor
        }
        let clampedOffset = max(0, min(targetRange.location - range.location, range.length))
        let relative = Double(clampedOffset) / Double(range.length)
        return UnitPoint(x: 0.5, y: min(0.92, max(0.06, relative)))
    }

    private func applyPendingHeadingScrollIfNeeded() {
        guard let targetID = scrollToHeadingID?.wrappedValue,
              let range = Self.resolvedHeadingJumpRange(for: targetID, in: headings, fallbackText: text) else {
            return
        }
        requestedHeadingRange = range
        scrollToHeadingID?.wrappedValue = nil
    }

    private func scrollSegmentedTarget(
        _ targetRange: NSRange?,
        proxy: ScrollViewProxy,
        activeSegments: [LeafspanLiveDocumentSegment],
        anchor: UnitPoint,
        useProportionalAnchor: Bool = false
    ) {
        guard let targetRange else { return }
        let targetLoc = targetRange.location
        guard let targetEntry = activeSegments.enumerated().first(where: { _, seg in
            switch seg {
            case .text(_, let range, _): return targetLoc >= range.location && targetLoc <= NSMaxRange(range)
            case .rich(let block): return targetLoc >= block.range.location && targetLoc <= NSMaxRange(block.range)
            }
        }) else {
            return
        }
        let resolvedAnchor = useProportionalAnchor
            ? Self.segmentedScrollAnchor(for: targetRange, in: targetEntry.element, defaultAnchor: anchor)
            : anchor
        let targetID = LeafspanLiveDocumentSegment.stableID(for: targetEntry.element, ordinal: targetEntry.offset)
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(targetID, anchor: resolvedAnchor)
            }
        }
    }
}

private struct IPadLiveMarkdownTagCapsuleBar: View {
    let frontmatter: LeafspanLiveFrontmatterSummary
    let theme: IPadActiveTheme
    let onTap: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button { onTap?() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag").font(.system(size: 11, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(String(localized: "Properties")) (\(frontmatter.propertyCount))").font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(theme.accent).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(theme.accent.opacity(0.12)))
                }.buttonStyle(.plain)

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button { onTap?() } label: {
                        Text("#\(tag)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.ink.opacity(0.84))
                            .padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(theme.surface))
                    }.buttonStyle(.plain)
                }
            }.padding(.bottom, 8)
        }
    }
}
