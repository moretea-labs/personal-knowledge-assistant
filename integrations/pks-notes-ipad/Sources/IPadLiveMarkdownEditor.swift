import LeafspanShared
import SwiftUI
import UIKit

struct IPadLiveMarkdownEditor: View {
    @Binding var text: String
    @Binding var selectionBox: Any?
    let theme: IPadActiveTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let useSerifFont: Bool
    let onOpenTags: (() -> Void)?
    let onOpenLink: ((URL) -> Bool)?
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil

    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var requestedFocusRange: NSRange?
    @State private var cachedFrontmatter: LeafspanLiveFrontmatterSummary?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var cachedSegments: [LeafspanLiveDocumentSegment] = []
    @State private var cachedReferenceDefinitions: [String: String] = [:]
    @State private var structureRefreshToken: UInt64 = 0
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

    private func refreshDocumentStructure(source: String? = nil) {
        let current = source ?? text
        let nextFM = current.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: current) : nil
        if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
        guard Self.mightContainRichBlock(current) else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            if !cachedSegments.isEmpty { cachedSegments = [] }
            if !cachedReferenceDefinitions.isEmpty { cachedReferenceDefinitions = [:] }
            if !editingBlockIDs.isEmpty { editingBlockIDs.removeAll() }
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

    var body: some View {
        let activeSegments = cachedSegments.isEmpty ? LeafspanLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks) : cachedSegments
        VStack(alignment: .leading, spacing: 0) {
            if let frontmatter = cachedFrontmatter {
                IPadLiveMarkdownTagCapsuleBar(frontmatter: frontmatter, theme: theme, onTap: onOpenTags)
            }
            if cachedRichBlocks.isEmpty {
                IPadLiveMarkdownUITextViewRepresentable(
                    text: $text, selectionBox: $selectionBox, selectionRange: $selectionRange, requestedFocusRange: $requestedFocusRange,
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, useSerifFont: useSerifFont,
                    onOpenLink: onOpenLink, currentNoteURL: currentNoteURL
                )
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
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
                                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, useSerifFont: useSerifFont,
                                    onOpenLink: onOpenLink, isScrollEnabled: false, segmentOffset: range.location,
                                    fullDocumentText: text, externalReferenceDefinitions: cachedReferenceDefinitions,
                                    currentNoteURL: currentNoteURL
                                )
                            case .rich(let block):
                                let ns = text as NSString
                                let rawSource = (block.range.location >= 0 && NSMaxRange(block.range) <= ns.length) ? ns.substring(with: block.range) : ""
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
                                        let textChanged = updatedText != currentText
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
                                        lastSplicedTextHash = textChanged ? updatedText.hashValue : 0
                                        lastSplicedTextLength = textChanged ? (updatedText as NSString).length : -1
                                        text = updatedText
                                    },
                                    onEditTable: { editingTable = $0 }
                                )
                                    }
                                }
                                .id(item.stableID)
                            }
                        if case .rich = activeSegments.last {
                            Button {
                                let updated = text + "\n\n"
                                structureRefreshToken = 0
                                lastSplicedTextHash = updated.hashValue
                                lastSplicedTextLength = (updated as NSString).length
                                text = updated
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
                    .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: requestedFocusRange) { _, targetRange in
                        guard let targetRange else { return }
                        let targetLoc = targetRange.location
                        if let targetEntry = activeSegments.enumerated().first(where: { _, seg in
                            switch seg {
                            case .text(_, let range, _): return targetLoc >= range.location && targetLoc <= NSMaxRange(range)
                            case .rich(let block): return targetLoc >= block.range.location && targetLoc <= NSMaxRange(block.range)
                            }
                        }) {
                            let targetID = LeafspanLiveDocumentSegment.stableID(for: targetEntry.element, ordinal: targetEntry.offset)
                            withAnimation(.easeInOut(duration: 0.2)) { scrollProxy.scrollTo(targetID, anchor: .center) }
                        }
                    }
                }
            }
            IPadWikiLinkSuggestionBar(
                text: $text,
                selection: selectionRange,
                candidates: wikiLinkCandidates,
                currentNoteURL: currentNoteURL,
                workspaceRoot: workspaceRoot,
                theme: theme,
                onInsertedRange: { requestedFocusRange = $0 }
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
                        let textChanged = updatedText != currentText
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
                        lastSplicedTextHash = textChanged ? updatedText.hashValue : 0
                        lastSplicedTextLength = textChanged ? (updatedText as NSString).length : -1
                        text = updatedText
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
            let len = (newValue as NSString).length
            if newValue.hashValue == lastSplicedTextHash && len == lastSplicedTextLength {
                lastSplicedTextLength = -1
            } else if !cachedRichBlocks.isEmpty || Self.mightContainRichBlock(newValue) {
                structureRefreshToken &+= 1
            } else {
                let nextFM = newValue.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: newValue) : nil
                if cachedFrontmatter != nextFM { cachedFrontmatter = nextFM }
            }
        }
        .onChange(of: currentNoteURL) { _, _ in
            structureRefreshToken = 0
            lastSplicedTextHash = 0
            lastSplicedTextLength = -1
            editingBlockIDs.removeAll()
            editingTable = nil
            requestedFocusRange = nil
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

    private func applyPendingHeadingScrollIfNeeded() {
        guard let targetID = scrollToHeadingID?.wrappedValue,
              let heading = headings.first(where: { $0.id == targetID }) else {
            return
        }
        requestedFocusRange = NSRange(location: heading.utf16Offset, length: 0)
        scrollToHeadingID?.wrappedValue = nil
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

private struct IPadLiveMarkdownUITextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var selectionBox: Any?
    @Binding var selectionRange: NSRange
    @Binding var requestedFocusRange: NSRange?
    let theme: IPadActiveTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let useSerifFont: Bool
    let onOpenLink: ((URL) -> Bool)?
    var isScrollEnabled: Bool = true
    var segmentOffset: Int = 0
    var fullDocumentText: String? = nil
    var externalReferenceDefinitions: [String: String] = [:]
    var currentNoteURL: URL? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LiveMarkdownUITextView, context: Context) -> CGSize? {
        guard !isScrollEnabled else { return nil }
        let width = proposal.width ?? uiView.bounds.width
        guard width > 10 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(28, ceil(fitted.height)))
    }

    func makeUIView(context: Context) -> LiveMarkdownUITextView {
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isSelectable = true
        textView.isScrollEnabled = isScrollEnabled
        textView.keyboardDismissMode = .interactive
        textView.allowsEditingTextAttributes = false
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.textContainerInset = isScrollEnabled
            ? UIEdgeInsets(top: 4, left: 0, bottom: 24, right: 0)
            : UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.tintColor = UIColor(theme.accent)

        // Protect Apple Pencil Scribble
        let scribble = UIScribbleInteraction(delegate: context.coordinator)
        textView.addInteraction(scribble)

        // Direct tap on task checkboxes
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)

        textView.onCheckboxToggled = { [weak coordinator = context.coordinator, weak textView] result in
            guard let coordinator, let textView else { return }
            coordinator.parent.text = result.text
            coordinator.restyle(textView)
        }

        textView.text = text
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.restyle(textView)
        applyRequestedFocusIfNeeded(to: textView, coordinator: context.coordinator, deferResponder: true)
        return textView
    }

    private func applyRequestedFocusIfNeeded(to textView: LiveMarkdownUITextView, coordinator: Coordinator, deferResponder: Bool) {
        guard let focusRange = requestedFocusRange else { return }
        let scheduledNoteURL = currentNoteURL
        let maxLen = ((textView.text ?? "") as NSString).length
        guard let resolved = IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: focusRange,
            currentRequestedFocus: focusRange,
            scheduledNoteURL: scheduledNoteURL,
            currentNoteURL: currentNoteURL,
            textUTF16Length: maxLen,
            segmentOffset: segmentOffset,
            isScrollEnabled: isScrollEnabled
        ) else { return }
        if deferResponder {
            DispatchQueue.main.async { [weak coordinator, weak textView] in
                guard let coordinator, let textView, textView.window != nil else { return }
                let liveLen = ((textView.text ?? "") as NSString).length
                guard let live = IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
                    requestedFocus: focusRange,
                    currentRequestedFocus: coordinator.parent.requestedFocusRange,
                    scheduledNoteURL: scheduledNoteURL,
                    currentNoteURL: coordinator.parent.currentNoteURL,
                    textUTF16Length: liveLen,
                    segmentOffset: coordinator.parent.segmentOffset,
                    isScrollEnabled: coordinator.parent.isScrollEnabled
                ) else { return }
                textView.becomeFirstResponder()
                textView.selectedRange = live.local
                if coordinator.parent.isScrollEnabled { textView.scrollRangeToVisible(live.local) }
                coordinator.restyle(textView, focusedOverride: true)
                coordinator.parent.selectionRange = live.global
                coordinator.parent.requestedFocusRange = nil
            }
        } else {
            textView.becomeFirstResponder()
            textView.selectedRange = resolved.local
            if isScrollEnabled { textView.scrollRangeToVisible(resolved.local) }
            coordinator.restyle(textView, focusedOverride: true)
            DispatchQueue.main.async { [weak coordinator] in
                guard let coordinator,
                      coordinator.parent.currentNoteURL == scheduledNoteURL,
                      coordinator.parent.requestedFocusRange == focusRange else { return }
                coordinator.parent.selectionRange = resolved.global
                coordinator.parent.requestedFocusRange = nil
            }
        }
    }

    func updateUIView(_ textView: LiveMarkdownUITextView, context: Context) {
        context.coordinator.parent = self
        textView.tintColor = UIColor(theme.accent)

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
        if noteChanged || (textView.markedTextRange == nil && !textView.isScribbleWriting && textView.text != text) {
            if noteChanged { context.coordinator.lastNoteURL = currentNoteURL }
            context.coordinator.isProgrammaticUpdate = true
            let finalRange: NSRange
            if noteChanged {
                finalRange = textView.applyNoteSwitchText(text)
            } else {
                let maxLen = (text as NSString).length
                var chosen = NSRange(location: min(textView.selectedRange.location, maxLen), length: 0)
                if selectionBox != nil {
                    let globalRange = IPadMarkdownSnippetHelper.nsRange(in: fullDocumentText ?? text, selectionBox: selectionBox)
                    let localLoc = globalRange.location - segmentOffset
                    if localLoc >= 0 && localLoc <= maxLen {
                        chosen = NSRange(location: localLoc, length: min(max(0, globalRange.length), maxLen - localLoc))
                    }
                }
                finalRange = textView.applyExternalTextPreservingUndo(text, selection: chosen)
            }
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
            let globalFinal = NSRange(location: finalRange.location + segmentOffset, length: finalRange.length)
            if selectionRange != globalFinal {
                let scheduledNoteURL = currentNoteURL
                DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                    guard let coordinator,
                          IPadLiveMarkdownEditor.shouldPublishDeferredSelection(
                              scheduledNoteURL: scheduledNoteURL,
                              currentNoteURL: coordinator.parent.currentNoteURL
                          ) else { return }
                    coordinator.parent.selectionRange = globalFinal
                }
            }
        } else if textView.markedTextRange == nil && !textView.isScribbleWriting {
            context.coordinator.restyleIfThemeChanged(textView)
        }
        applyRequestedFocusIfNeeded(to: textView, coordinator: context.coordinator, deferResponder: false)
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIScribbleInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: IPadLiveMarkdownUITextViewRepresentable
        var lastNoteURL: URL?
        var isProgrammaticUpdate = false
        private var isRestyling = false
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledFocused: Bool = false

        init(parent: IPadLiveMarkdownUITextViewRepresentable) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let tv = recognizer.view as? LiveMarkdownUITextView else { return }
            let point = recognizer.location(in: tv)
            isProgrammaticUpdate = true
            let handled = tv.handleCheckboxTap(at: point)
            isProgrammaticUpdate = false
            if !handled { return }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func scribbleInteractionWillBeginWriting(_ interaction: UIScribbleInteraction) {
            (interaction.view as? LiveMarkdownUITextView)?.isScribbleWriting = true
        }

        func scribbleInteractionDidFinishWriting(_ interaction: UIScribbleInteraction) {
            guard let tv = interaction.view as? LiveMarkdownUITextView else { return }
            tv.isScribbleWriting = false
            restyle(tv)
        }

        func restyleIfThemeChanged(_ textView: LiveMarkdownUITextView) {
            let sig = themeSignature()
            if sig != lastThemeSignature {
                lastThemeSignature = sig
                restyle(textView)
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isProgrammaticUpdate, !isRestyling, let tv = textView as? LiveMarkdownUITextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                hasMarkedText: tv.markedTextRange != nil,
                isScribbleActive: tv.isScribbleWriting
            ) else {
                return
            }
            let updated = tv.text ?? ""
            if parent.text != updated {
                parent.text = updated
            }
            restyle(tv)
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            guard text == "\n",
                  !isProgrammaticUpdate,
                  let tv = textView as? LiveMarkdownUITextView,
                  !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                      hasMarkedText: tv.markedTextRange != nil,
                      isScribbleActive: tv.isScribbleWriting
                  ) else {
                return true
            }
            let current = tv.text ?? ""
            if let continued = MarkdownSmartEditing.continueLineOnReturn(in: current, selection: range) {
                isProgrammaticUpdate = true
                tv.replaceTextPreservingUndo(continued.text)
                let maxLen = ((tv.text ?? "") as NSString).length
                let safeLoc = min(continued.selection.location, maxLen)
                let nextRange = NSRange(location: safeLoc, length: 0)
                tv.selectedRange = nextRange
                parent.text = continued.text
                let globalNext = NSRange(location: nextRange.location + parent.segmentOffset, length: nextRange.length)
                let globalDoc: String
                if let full = parent.fullDocumentText {
                    let fullNS = full as NSString
                    let oldSliceLen = (current as NSString).length
                    if parent.segmentOffset >= 0, parent.segmentOffset + oldSliceLen <= fullNS.length {
                        globalDoc = fullNS.replacingCharacters(
                            in: NSRange(location: parent.segmentOffset, length: oldSliceLen),
                            with: continued.text
                        )
                    } else {
                        globalDoc = full
                    }
                } else {
                    globalDoc = continued.text
                }
                parent.selectionRange = globalNext
                parent.selectionBox = IPadMarkdownSnippetHelper.selectionBox(
                    for: globalNext,
                    in: globalDoc,
                    fallback: parent.selectionBox
                )
                isProgrammaticUpdate = false
                restyle(tv)
                return false
            }
            return true
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isProgrammaticUpdate, !isRestyling, let tv = textView as? LiveMarkdownUITextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                hasMarkedText: tv.markedTextRange != nil,
                isScribbleActive: tv.isScribbleWriting
            ) else {
                return
            }
            let sel = tv.selectedRange
            let globalSel = NSRange(location: sel.location + parent.segmentOffset, length: sel.length)
            let targetDoc = parent.fullDocumentText ?? (tv.text ?? "")
            if parent.selectionRange != globalSel {
                let scheduledNoteURL = parent.currentNoteURL
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          IPadLiveMarkdownEditor.shouldPublishDeferredSelection(
                              scheduledNoteURL: scheduledNoteURL,
                              currentNoteURL: self.parent.currentNoteURL
                          ) else { return }
                    self.parent.selectionRange = globalSel
                    self.parent.selectionBox = IPadMarkdownSnippetHelper.selectionBox(
                        for: globalSel,
                        in: targetDoc,
                        fallback: self.parent.selectionBox
                    )
                }
            }
            restyleIfNeeded(tv)
        }

        func textView(
            _ textView: UITextView,
            primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            if case .link(let url) = textItem.content,
               let handler = parent.onOpenLink,
               IPadLiveMarkdownEditor.isInternalNoteLink(url) {
                return UIAction { _ in
                    _ = handler(url)
                }
            }
            return defaultAction
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            guard let tv = textView as? LiveMarkdownUITextView else { return }
            restyle(tv, focusedOverride: true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard let tv = textView as? LiveMarkdownUITextView else { return }
            restyle(tv, focusedOverride: false)
        }

        func restyleIfNeeded(_ textView: LiveMarkdownUITextView) {
            let currentText = textView.text ?? ""
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let isFocused = textView.isFirstResponder
            let activeBounds = isFocused
                ? LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: textView.selectedRange)
                : nil
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               activeBounds == lastStyledActiveBounds,
               isFocused == lastStyledFocused,
               sig == lastThemeSignature {
                return
            }
            restyle(textView, focusedOverride: isFocused)
        }

        func restyle(_ textView: LiveMarkdownUITextView, focusedOverride: Bool? = nil) {
            guard !isRestyling else { return }
            isRestyling = true
            defer { isRestyling = false }

            let savedSelection = textView.selectedRange
            let currentText = textView.text ?? ""
            let isFocused = focusedOverride ?? textView.isFirstResponder
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledFocused = isFocused
            lastStyledActiveBounds = isFocused
                ? LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
                : nil
            lastThemeSignature = themeSignature()

            let externalRefs = parent.externalReferenceDefinitions
            let liveTheme = makeLiveTheme()
            IPadLiveMarkdownStyler.applyLiveStyling(
                to: textView.textStorage,
                selection: savedSelection,
                theme: liveTheme,
                externalReferenceDefinitions: externalRefs,
                isFocused: isFocused
            )
            let fallbackFont: UIFont
            if parent.useSerifFont,
               let descriptor = UIFont.systemFont(ofSize: parent.fontSize).fontDescriptor.withDesign(.serif) {
                fallbackFont = UIFont(descriptor: descriptor, size: parent.fontSize)
            } else {
                fallbackFont = UIFont.systemFont(ofSize: parent.fontSize)
            }
            let baseParagraph = NSMutableParagraphStyle()
            baseParagraph.lineSpacing = parent.lineSpacing
            baseParagraph.paragraphSpacing = max(4, parent.lineSpacing * 0.65)
            var resolvedTyping: [NSAttributedString.Key: Any] = [
                .font: fallbackFont,
                .foregroundColor: UIColor(parent.theme.ink),
                .paragraphStyle: baseParagraph
            ]
            if textView.textStorage.length > 0 {
                let sampleIndex = savedSelection.location > 0
                    ? min(savedSelection.location - 1, textView.textStorage.length - 1)
                    : 0
                let attrs = textView.textStorage.attributes(at: sampleIndex, effectiveRange: nil)
                if let sampledFont = attrs[.font] as? UIFont, sampledFont.pointSize >= 1.0 {
                    resolvedTyping[.font] = sampledFont
                }
                if let sampledColor = attrs[.foregroundColor] as? UIColor, sampledColor != .clear {
                    resolvedTyping[.foregroundColor] = sampledColor
                }
                if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
                   sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                    resolvedTyping[.paragraphStyle] = sampledParagraph
                }
            }
            textView.typingAttributes = resolvedTyping
            if !parent.isScrollEnabled {
                textView.invalidateIntrinsicContentSize()
            }
        }

        private func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.useSerifFont)"
        }

        private func makeLiveTheme() -> IPadLiveMarkdownTheme {
            let ink = UIColor(parent.theme.ink)
            let accent = UIColor(parent.theme.accent)
            let codeBg = UIColor(parent.theme.codeBackground)
            return IPadLiveMarkdownTheme(
                bodyFontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.useSerifFont,
                inkColor: ink,
                mutedInkColor: ink.withAlphaComponent(0.58),
                syntaxRevealColor: ink.withAlphaComponent(0.38),
                accentColor: accent,
                linkColor: accent,
                codeBackgroundColor: codeBg,
                codeTextColor: ink,
                highlightBackgroundColor: UIColor.systemYellow.withAlphaComponent(0.28)
            )
        }
    }
}
