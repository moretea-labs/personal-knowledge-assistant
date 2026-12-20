import LeafspanShared
import SwiftUI
import UIKit

/// Subclassed UITextView for Typora-style live Markdown editing on iPadOS & iOS:
/// - In-place checkbox tap toggling (`- [ ]` <-> `- [x]`)
/// - Strict protection for Chinese/CJK IME (`markedTextRange`) and Apple Pencil Scribble (`UIScribbleInteraction`)
final class LiveMarkdownUITextView: UITextView {
    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var isScribbleWriting = false

    func replaceTextPreservingUndo(_ newText: String) {
        let current = text ?? ""
        let oldNS = current as NSString
        let newNS = newText as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length
        if oldLen == 0 && newLen == 0 {
            return
        }
        var prefix = 0
        let minLen = min(oldLen, newLen)
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minLen - prefix) &&
            oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) {
            suffix += 1
        }
        let replaceRange = NSRange(location: prefix, length: oldLen - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newLen - prefix - suffix))
        if let start = position(from: beginningOfDocument, offset: replaceRange.location),
           let end = position(from: start, offset: replaceRange.length),
           let uiRange = textRange(from: start, to: end) {
            replace(uiRange, withText: replacement)
        } else {
            text = newText
        }
    }

    func applyExternalTextPreservingUndo(_ newText: String, selection: NSRange) -> NSRange {
        replaceTextPreservingUndo(newText)
        let maxLen = ((text ?? "") as NSString).length
        let clampedLoc = min(max(0, selection.location), maxLen)
        let clampedLen = min(max(0, selection.length), maxLen - clampedLoc)
        let finalRange = NSRange(location: clampedLoc, length: clampedLen)
        selectedRange = finalRange
        return finalRange
    }

    func applyNoteSwitchText(_ newText: String) -> NSRange {
        if markedTextRange != nil {
            unmarkText()
        }
        isScribbleWriting = false
        text = newText
        undoManager?.removeAllActions()
        let zero = NSRange(location: 0, length: 0)
        selectedRange = zero
        return zero
    }

    func handleCheckboxTap(at point: CGPoint) -> Bool {
        guard markedTextRange == nil, !isScribbleWriting else { return false }
        let containerPoint = CGPoint(
            x: point.x - textContainerInset.left,
            y: point.y - textContainerInset.top
        )
        var fraction: CGFloat = 0
        let charIndex = layoutManager.characterIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceBetweenInsertionPoints: &fraction
        )
        guard charIndex < (text as NSString).length,
              let toggled = LeafspanLiveMarkdownEngine.togglingCheckbox(in: text, atUTF16Index: charIndex) else {
            return false
        }
        replaceTextPreservingUndo(toggled.text)
        onCheckboxToggled?(toggled)
        return true
    }
}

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
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var lastSplicedTextHash: Int = 0
    @State private var lastSplicedTextLength: Int = -1
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?

    private var frontmatter: LeafspanLiveFrontmatterSummary? {
        LeafspanLiveMarkdownEngine.extractFrontmatter(in: text)
    }

    private func mightContainRichBlock(_ value: String) -> Bool {
        value.contains("![") || value.contains("$$") || value.contains("```") || value.contains("~~~") || value.contains("|")
    }

    private func refreshRichBlocks() {
        guard mightContainRichBlock(text) else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            return
        }
        cachedRichBlocks = LeafspanLiveMarkdownEngine.parse(text).richBlocks
    }

    private func spliceSegment(_ range: NSRange, with replacement: String) {
        let ns = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= ns.length else { return }
        let updated = ns.replacingCharacters(in: range, with: replacement)
        guard updated != text else { return }
        let delta = (replacement as NSString).length - range.length
        cachedRichBlocks = LeafspanLiveMarkdownEngine.shiftingRichBlocks(
            cachedRichBlocks,
            after: NSMaxRange(range),
            by: delta
        )
        lastSplicedTextHash = updated.hashValue
        lastSplicedTextLength = (updated as NSString).length
        text = updated
        if mightContainRichBlock(replacement) {
            refreshRichBlocks()
        }
    }

    private var segments: [LeafspanLiveDocumentSegment] {
        LeafspanLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let frontmatter {
                IPadLiveMarkdownTagCapsuleBar(
                    frontmatter: frontmatter,
                    theme: theme,
                    onTap: onOpenTags
                )
            }
            if cachedRichBlocks.isEmpty {
                IPadLiveMarkdownUITextViewRepresentable(
                    text: $text,
                    selectionBox: $selectionBox,
                    selectionRange: $selectionRange,
                    requestedFocusRange: $requestedFocusRange,
                    theme: theme,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    useSerifFont: useSerifFont,
                    onOpenLink: onOpenLink,
                    currentNoteURL: currentNoteURL
                )
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            let indexedSegments = segments.enumerated().map {
                                (ordinal: $0.offset, segment: $0.element, stableID: LeafspanLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset))
                            }
                            ForEach(indexedSegments, id: \.stableID) { item in
                                Group {
                                    switch item.segment {
                            case .text(_, let range, let slice):
                                IPadLiveMarkdownUITextViewRepresentable(
                                    text: Binding(
                                        get: { slice },
                                        set: { newSlice in
                                            spliceSegment(range, with: newSlice)
                                        }
                                    ),
                                    selectionBox: $selectionBox,
                                    selectionRange: $selectionRange,
                                    requestedFocusRange: $requestedFocusRange,
                                    theme: theme,
                                    fontSize: fontSize,
                                    lineSpacing: lineSpacing,
                                    useSerifFont: useSerifFont,
                                    onOpenLink: onOpenLink,
                                    isScrollEnabled: false,
                                    segmentOffset: range.location,
                                    fullDocumentText: text,
                                    currentNoteURL: currentNoteURL
                                )
                            case .rich(let block):
                                let ns = text as NSString
                                let rawSource = (block.range.location >= 0 && NSMaxRange(block.range) <= ns.length)
                                    ? ns.substring(with: block.range)
                                    : ""
                                IPadLiveInlineRichBlockCard(
                                    block: block,
                                    rawSource: rawSource,
                                    isEditingSource: editingBlockIDs.contains(block.id),
                                    theme: theme,
                                    workspaceRoot: workspaceRoot,
                                    currentNoteURL: currentNoteURL,
                                    onToggleEditSource: {
                                        if editingBlockIDs.contains(block.id) {
                                            editingBlockIDs.remove(block.id)
                                        } else {
                                            editingBlockIDs.insert(block.id)
                                        }
                                    },
                                    onUpdateSource: { updatedSource in
                                        let currentNS = text as NSString
                                        guard block.range.location >= 0, NSMaxRange(block.range) <= currentNS.length else { return }
                                        let previousBlocks = cachedRichBlocks
                                        var remainingEditing = editingBlockIDs
                                        remainingEditing.remove(block.id)
                                        let updatedText = currentNS.replacingCharacters(in: block.range, with: updatedSource)
                                        let updatedBlocks = LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks
                                        editingBlockIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                                            remainingEditing,
                                            previousBlocks: previousBlocks,
                                            editedBlock: block,
                                            updatedBlocks: updatedBlocks,
                                            replacementUTF16Length: (updatedSource as NSString).length
                                        )
                                        cachedRichBlocks = updatedBlocks
                                        lastSplicedTextHash = updatedText.hashValue
                                        lastSplicedTextLength = (updatedText as NSString).length
                                        text = updatedText
                                    },
                                    onEditTable: { table in
                                        editingTable = table
                                    }
                                )
                                    }
                                }
                                .id(item.stableID)
                            }
                        if case .rich = segments.last {
                            Button {
                                text += "\n\n"
                                let endLoc = (text as NSString).length
                                requestedFocusRange = NSRange(location: endLoc, length: 0)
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
                    .onChange(of: requestedFocusRange) { _, targetRange in
                        guard let targetRange else { return }
                        let targetLoc = targetRange.location
                        if let targetEntry = segments.enumerated().first(where: { _, seg in
                            switch seg {
                            case .text(_, let range, _):
                                return targetLoc >= range.location && targetLoc <= NSMaxRange(range)
                            case .rich(let block):
                                return targetLoc >= block.range.location && targetLoc <= NSMaxRange(block.range)
                            }
                        }) {
                            let targetID = LeafspanLiveDocumentSegment.stableID(for: targetEntry.element, ordinal: targetEntry.offset)
                            withAnimation(.easeInOut(duration: 0.2)) {
                                scrollProxy.scrollTo(targetID, anchor: .center)
                            }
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
                onInsertedRange: { nextRange in
                    requestedFocusRange = nextRange
                }
            )
        }
        .sheet(
            isPresented: Binding(
                get: { editingTable != nil },
                set: { if !$0 { editingTable = nil } }
            )
        ) {
            if let table = editingTable {
                IPadTableEditorSheet(
                    initialTable: table,
                    theme: theme,
                    onSave: { updated in
                        text = updated.replacing(in: text)
                        editingTable = nil
                    },
                    onCancel: { editingTable = nil }
                )
            }
        }
        .onAppear {
            refreshRichBlocks()
            applyPendingHeadingScrollIfNeeded()
        }
        .onChange(of: text) { _, newValue in
            let len = (newValue as NSString).length
            if newValue.hashValue == lastSplicedTextHash && len == lastSplicedTextLength {
                lastSplicedTextLength = -1
            } else {
                refreshRichBlocks()
            }
        }
        .onChange(of: currentNoteURL) { _, _ in
            editingBlockIDs.removeAll()
            editingTable = nil
            requestedFocusRange = nil
            selectionRange = NSRange(location: 0, length: 0)
            refreshRichBlocks()
        }
        .onChange(of: scrollToHeadingID?.wrappedValue) { _, _ in
            applyPendingHeadingScrollIfNeeded()
        }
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
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 11, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(String(localized: "Properties")) (\(frontmatter.propertyCount))")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button {
                        onTap?()
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.84))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(theme.surface))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 8)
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
        let textView = LiveMarkdownUITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isSelectable = true
        textView.isScrollEnabled = isScrollEnabled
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
        let maxLen = ((textView.text ?? "") as NSString).length
        let localLoc = focusRange.location - segmentOffset
        guard isScrollEnabled || (localLoc >= 0 && localLoc <= maxLen) else { return }
        let safeLoc = min(max(0, localLoc), maxLen)
        let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
        let clamped = NSRange(location: safeLoc, length: safeLen)
        let globalClamped = NSRange(location: clamped.location + segmentOffset, length: clamped.length)
        let focusBlock = {
            textView.becomeFirstResponder()
            textView.selectedRange = clamped
            if isScrollEnabled { textView.scrollRangeToVisible(clamped) }
            coordinator.restyle(textView, focusedOverride: true)
            selectionRange = globalClamped
            requestedFocusRange = nil
        }
        if deferResponder {
            DispatchQueue.main.async(execute: focusBlock)
        } else {
            textView.becomeFirstResponder()
            textView.selectedRange = clamped
            if isScrollEnabled { textView.scrollRangeToVisible(clamped) }
            coordinator.restyle(textView, focusedOverride: true)
            DispatchQueue.main.async {
                selectionRange = globalClamped
                requestedFocusRange = nil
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
                DispatchQueue.main.async { selectionRange = globalFinal }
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
            _ = tv.handleCheckboxTap(at: point)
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
                DispatchQueue.main.async {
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

            let externalRefs: [String: String]
            if let full = parent.fullDocumentText, full != currentText {
                externalRefs = LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: full)
            } else {
                externalRefs = [:]
            }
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


struct IPadAdaptiveMarkdownTextEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    @Binding var text: String
    @Binding var selectionBox: Any?
    let appearance: IPadAppearanceStore
    let onOpenTags: () -> Void
    let onOpenLink: ((URL) -> Bool)?
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        if isLive {
            IPadLiveMarkdownEditor(
                text: $text,
                selectionBox: $selectionBox,
                theme: appearance.theme,
                fontSize: appearance.readingScale.bodyPointSize,
                lineSpacing: max(2, (appearance.readingScale.lineSpacing - 1) * 4),
                useSerifFont: appearance.fontStyle == .serif,
                onOpenTags: onOpenTags,
                onOpenLink: onOpenLink,
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                wikiLinkCandidates: wikiLinkCandidates,
                headings: headings,
                scrollToHeadingID: scrollToHeadingID
            )
        } else if #available(iOS 18.0, *) {
            let selectionBinding = Binding<TextSelection?>(
                get: { selectionBox as? TextSelection },
                set: { newValue in
                    guard (selectionBox as? TextSelection) != newValue else { return }
                    selectionBox = newValue
                }
            )
            TextEditor(text: $text, selection: selectionBinding)
        } else {
            TextEditor(text: $text)
        }
    }
}
