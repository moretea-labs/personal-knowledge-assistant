import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownJumpRequest: Equatable {
    let utf16Offset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
}

private struct LiveMarkdownSegmentFocus: Equatable {
    let stableID: String
    let localOffset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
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
    var jumpRequest: LiveMarkdownJumpRequest? = nil
    var findRequestSequence: UInt64 = 0

    @AppStorage(AppLanguage.defaultsKey) private var languageRaw = AppLanguage.system.rawValue
    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var requestedFocusRange: NSRange?
    @State private var requestedFocusClaimsFirstResponder = true
    @State private var pendingSegmentFocus: LiveMarkdownSegmentFocus?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var showingFindBar = false
    @State private var findQuery = ""
    @State private var findMatches: [NSRange] = []
    @State private var findMatchIndex = 0
    @State private var findJumpRequest: LiveMarkdownJumpRequest?
    @State private var findJumpSequence: UInt64 = 0

    private var isChinese: Bool {
        (AppLanguage(rawValue: languageRaw) ?? .system).resolved == .simplifiedChinese
    }

    private var frontmatter: LeafspanLiveFrontmatterSummary? {
        LeafspanLiveMarkdownEngine.extractFrontmatter(in: text)
    }

    private func refreshRichBlocks() {
        guard text.contains("![") || text.contains("$$") || text.contains("```") || text.contains("~~~") || text.contains("|") else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            return
        }
        let parsed = LeafspanLiveMarkdownEngine.parse(text).richBlocks
        if parsed != cachedRichBlocks {
            cachedRichBlocks = parsed
        }
    }

    private func spliceSegment(_ range: NSRange, with replacement: String) {
        let ns = text as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        let updated = ns.replacingCharacters(in: NSRange(location: safeLoc, length: safeLen), with: replacement)
        if updated != text {
            text = updated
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
            if let frontmatter {
                LiveMarkdownTagCapsuleBar(frontmatter: frontmatter, accentColor: theme.linkColor, inkColor: theme.ink, surfaceColor: theme.codeBackground, onTap: onOpenTags)
            }
            if cachedRichBlocks.isEmpty {
                LiveMarkdownNSTextViewRepresentable(
                    text: $text, selectionRange: $selectionRange, requestedFocusRange: $requestedFocusRange,
                    requestedFocusClaimsFirstResponder: requestedFocusClaimsFirstResponder,
                    theme: theme, fontSize: fontSize, lineSpacing: lineSpacing, isChinese: isChinese,
                    onOpenLink: onOpenLink, onConfigureTextView: onConfigureTextView, onResolveDroppedFileURLs: onResolveDroppedFileURLs
                )
            } else {
                segmentedLiveEditor
            }
        }
        .onAppear { refreshRichBlocks() }
        .onChange(of: text) { _, _ in refreshRichBlocks(); if showingFindBar { updateFindMatches(jumpToFirst: false) } }
        .onChange(of: currentNoteURL) { _, _ in if showingFindBar { updateFindMatches(jumpToFirst: false) } }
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
                    },
                    onCancel: { editingTable = nil }
                )
            }
        }
    }

    private var segmentedLiveEditor: some View {
        let segments = MacLiveDocumentSegment.split(text: text, richBlocks: cachedRichBlocks)
        let indexedSegments = segments.enumerated().map { (ordinal: $0.offset, segment: $0.element, stableID: MacLiveDocumentSegment.stableID(for: $0.element, ordinal: $0.offset)) }
        let referenceDefinitions = LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: text)
        let ns = text as NSString
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(indexedSegments, id: \.stableID) { item in
                        VStack(alignment: .leading, spacing: 0) {
                            switch item.segment {
                            case .text(_, let range, let slice):
                                let segmentFocus = (pendingSegmentFocus?.stableID == item.stableID) ? pendingSegmentFocus : nil
                                LiveMarkdownInlineNSTextViewRepresentable(
                                    text: Binding(
                                        get: { slice },
                                        set: { newSlice in
                                            spliceSegment(range, with: newSlice)
                                        }
                                    ),
                                    theme: theme,
                                    fontSize: fontSize,
                                    lineSpacing: lineSpacing,
                                    isChinese: isChinese,
                                    externalReferenceDefinitions: referenceDefinitions,
                                    pendingFocus: segmentFocus,
                                    onOpenLink: onOpenLink,
                                    onResolveDroppedFileURLs: onResolveDroppedFileURLs
                                )
                            case .rich(let block):
                                let safeLoc = min(max(0, block.range.location), ns.length)
                                let safeLen = min(max(0, block.range.length), ns.length - safeLoc)
                                let rawSlice = ns.substring(with: NSRange(location: safeLoc, length: safeLen))
                                MacLiveInlineRichBlockCard(
                                    block: block,
                                    rawSource: rawSlice,
                                    isEditingSource: editingBlockIDs.contains(block.id),
                                    theme: theme,
                                    isChinese: isChinese,
                                    workspaceRoot: workspaceRoot,
                                    currentNoteURL: currentNoteURL,
                                    onToggleEditSource: {
                                        if editingBlockIDs.contains(block.id) {
                                            editingBlockIDs.remove(block.id)
                                        } else {
                                            editingBlockIDs.insert(block.id)
                                        }
                                    },
                                    onUpdateSource: { updatedBlockSource in
                                        spliceSegment(block.range, with: updatedBlockSource)
                                        let updatedBlocks = LeafspanLiveMarkdownEngine.parse(text).richBlocks
                                        cachedRichBlocks = updatedBlocks
                                        editingBlockIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                                            editingBlockIDs,
                                            editedBlock: block,
                                            updatedBlocks: updatedBlocks
                                        )
                                    },
                                    onEditTable: { table in
                                        editingTable = table
                                    }
                                )
                            }
                        }
                        .id(item.stableID)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 32)
            }
            .onChange(of: jumpRequest) { _, req in applySegmentedJump(req, in: segments, proxy: proxy) }
            .onChange(of: findJumpRequest) { _, req in applySegmentedJump(req, in: segments, proxy: proxy) }
        }
    }

    private func applySegmentedJump(_ req: LiveMarkdownJumpRequest?, in segments: [MacLiveDocumentSegment], proxy: ScrollViewProxy) {
        guard let req, let target = MacLiveDocumentSegment.targetSegment(forUTF16Offset: req.utf16Offset, in: segments) else { return }
        proxy.scrollTo(target.stableID, anchor: .top)
        if let localOffset = target.localOffset {
            pendingSegmentFocus = LiveMarkdownSegmentFocus(
                stableID: target.stableID, localOffset: localOffset, length: req.length,
                claimFocus: req.claimFocus, sequence: req.sequence
            )
        } else {
            pendingSegmentFocus = nil
        }
    }
}

private struct LiveMarkdownInlineNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let isChinese: Bool
    let externalReferenceDefinitions: [String: String]
    var pendingFocus: LiveMarkdownSegmentFocus? = nil
    let onOpenLink: ((URL) -> Bool)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil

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
            coordinator?.restyle(textView, isFocusedOverride: focused)
        }

        textView.string = text
        context.coordinator.textView = textView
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

        if !textView.hasMarkedText() && textView.string != text {
            let savedSelection = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.applyExternalTextPreservingUndo(text, selection: savedSelection)
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
            textView.invalidateIntrinsicContentSize()
        } else if !textView.hasMarkedText() {
            context.coordinator.restyleIfThemeChanged(textView)
        }

        if let pendingFocus {
            context.coordinator.applyPendingFocusIfNeeded(pendingFocus, in: textView)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LiveMarkdownNSTextView, context: Context) -> CGSize? {
        let targetWidth = max(200, proposal.width ?? max(nsView.bounds.width, 640))
        guard let textContainer = nsView.textContainer,
              let layoutManager = nsView.layoutManager else {
            return CGSize(width: targetWidth, height: 28)
        }
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let height = max(24, ceil(used.height + nsView.textContainerInset.height * 2 + 6))
        return CGSize(width: targetWidth, height: height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownInlineNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var isProgrammaticUpdate = false
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledIsFocused: Bool = false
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
                self.restyle(textView)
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
                restyle(textView)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
            let updated = tv.string
            if parent.text != updated {
                parent.text = updated
            }
            restyle(tv)
            tv.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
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

        func restyleIfNeeded(_ textView: LiveMarkdownNSTextView) {
            let currentText = textView.string
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let isFocused = (textView.window?.firstResponder === textView)
            let activeBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: textView.selectedRange())
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               isFocused == lastStyledIsFocused,
               activeBounds == lastStyledActiveBounds,
               sig == lastThemeSignature {
                return
            }
            restyle(textView)
        }

        func restyle(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            guard let storage = textView.textStorage else { return }
            let savedSelection = textView.selectedRange()
            let currentText = textView.string
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledIsFocused = isFocused
            lastStyledActiveBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            lastThemeSignature = themeSignature()
            let liveTheme = makeLiveTheme()
            MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: savedSelection,
                theme: liveTheme,
                externalReferenceDefinitions: parent.externalReferenceDefinitions,
                isFocused: isFocused
            )
            applyTypingAttributes(to: textView, storage: storage, savedSelection: savedSelection)
            textView.refreshCodeBlockCopyButtons()
            textView.needsDisplay = true
        }

        private func applyTypingAttributes(to textView: LiveMarkdownNSTextView, storage: NSTextStorage, savedSelection: NSRange) {
            let fallbackFont: NSFont
            if parent.theme.typography.design == .serif,
               let descriptor = NSFont.systemFont(ofSize: parent.fontSize).fontDescriptor.withDesign(.serif),
               let serifFont = NSFont(descriptor: descriptor, size: parent.fontSize) {
                fallbackFont = serifFont
            } else {
                fallbackFont = NSFont.systemFont(ofSize: parent.fontSize)
            }
            let baseParagraph = NSMutableParagraphStyle()
            baseParagraph.lineSpacing = parent.lineSpacing
            baseParagraph.paragraphSpacing = max(4, parent.lineSpacing * 0.65)
            var resolvedTyping: [NSAttributedString.Key: Any] = [
                .font: fallbackFont,
                .foregroundColor: NSColor(parent.theme.ink),
                .paragraphStyle: baseParagraph
            ]
            if storage.length > 0 {
                let sampleIndex = savedSelection.location > 0
                    ? min(savedSelection.location - 1, storage.length - 1)
                    : 0
                let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
                if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 {
                    resolvedTyping[.font] = sampledFont
                }
                if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear {
                    resolvedTyping[.foregroundColor] = sampledColor
                }
                if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
                   sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                    resolvedTyping[.paragraphStyle] = sampledParagraph
                }
            }
            textView.typingAttributes = resolvedTyping
        }

        private func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.isChinese)"
        }

        private func makeLiveTheme() -> LeafspanLiveMarkdownTheme {
            let ink = NSColor(parent.theme.ink)
            let link = NSColor(parent.theme.linkColor)
            let codeBg = NSColor(parent.theme.codeBackground)
            return LeafspanLiveMarkdownTheme(
                bodyFontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.theme.typography.design == .serif,
                inkColor: ink,
                mutedInkColor: ink.withAlphaComponent(0.58),
                syntaxRevealColor: ink.withAlphaComponent(0.38),
                accentColor: link,
                linkColor: link,
                codeBackgroundColor: codeBg,
                codeTextColor: ink,
                highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
            )
        }
    }
}

private struct LiveMarkdownNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectionRange: NSRange
    @Binding var requestedFocusRange: NSRange?
    var requestedFocusClaimsFirstResponder: Bool = true
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let isChinese: Bool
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
            coordinator?.restyle(textView, isFocusedOverride: focused)
        }

        textView.string = text
        scrollView.documentView = textView

        context.coordinator.textView = textView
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

        if !textView.hasMarkedText() && textView.string != text {
            let savedSelection = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.applyExternalTextPreservingUndo(text, selection: savedSelection)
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
            context.coordinator.restyle(textView)
            DispatchQueue.main.async {
                selectionRange = clamped
                requestedFocusRange = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var isProgrammaticUpdate = false
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledIsFocused: Bool = false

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
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
            let updated = tv.string
            if parent.text != updated {
                parent.text = updated
            }
            restyle(tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
            let sel = tv.selectedRange()
            if parent.selectionRange != sel {
                DispatchQueue.main.async {
                    self.parent.selectionRange = sel
                }
            }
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

        func restyleIfNeeded(_ textView: LiveMarkdownNSTextView) {
            let currentText = textView.string
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let isFocused = (textView.window?.firstResponder === textView)
            let activeBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: textView.selectedRange())
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               isFocused == lastStyledIsFocused,
               activeBounds == lastStyledActiveBounds,
               sig == lastThemeSignature {
                return
            }
            restyle(textView)
        }

        func restyle(_ textView: LiveMarkdownNSTextView, isFocusedOverride: Bool? = nil) {
            guard let storage = textView.textStorage else { return }
            let savedSelection = textView.selectedRange()
            let currentText = textView.string
            let isFocused = isFocusedOverride ?? (textView.window?.firstResponder === textView)
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledIsFocused = isFocused
            lastStyledActiveBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            lastThemeSignature = themeSignature()
            let liveTheme = makeLiveTheme()
            MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: savedSelection,
                theme: liveTheme,
                isFocused: isFocused
            )
            let fallbackFont: NSFont
            if parent.theme.typography.design == .serif,
               let descriptor = NSFont.systemFont(ofSize: parent.fontSize).fontDescriptor.withDesign(.serif),
               let serifFont = NSFont(descriptor: descriptor, size: parent.fontSize) {
                fallbackFont = serifFont
            } else {
                fallbackFont = NSFont.systemFont(ofSize: parent.fontSize)
            }
            let baseParagraph = NSMutableParagraphStyle()
            baseParagraph.lineSpacing = parent.lineSpacing
            baseParagraph.paragraphSpacing = max(4, parent.lineSpacing * 0.65)
            var resolvedTyping: [NSAttributedString.Key: Any] = [
                .font: fallbackFont,
                .foregroundColor: NSColor(parent.theme.ink),
                .paragraphStyle: baseParagraph
            ]
            if storage.length > 0 {
                let sampleIndex = savedSelection.location > 0
                    ? min(savedSelection.location - 1, storage.length - 1)
                    : 0
                let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
                if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 {
                    resolvedTyping[.font] = sampledFont
                }
                if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear {
                    resolvedTyping[.foregroundColor] = sampledColor
                }
                if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
                   sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                    resolvedTyping[.paragraphStyle] = sampledParagraph
                }
            }
            textView.typingAttributes = resolvedTyping
            textView.refreshCodeBlockCopyButtons()
        }

        private func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.isChinese)"
        }

        private func makeLiveTheme() -> LeafspanLiveMarkdownTheme {
            let ink = NSColor(parent.theme.ink)
            let link = NSColor(parent.theme.linkColor)
            let codeBg = NSColor(parent.theme.codeBackground)
            return LeafspanLiveMarkdownTheme(
                bodyFontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.theme.typography.design == .serif,
                inkColor: ink,
                mutedInkColor: ink.withAlphaComponent(0.58),
                syntaxRevealColor: ink.withAlphaComponent(0.38),
                accentColor: link,
                linkColor: link,
                codeBackgroundColor: codeBg,
                codeTextColor: ink,
                highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
            )
        }
    }
}

struct LeafspanAdaptiveMarkdownEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    @Binding var text: String
    @FocusState.Binding var editorFocused: Bool
    let theme: NotesTheme
    let fontAdjustment: CGFloat
    let lineAdjustment: CGFloat
    let onOpenTags: () -> Void
    let onOpenLink: (URL) -> Bool
    let onConfigureTextView: (NSTextView, NSScrollView) -> Void
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var jumpRequest: LiveMarkdownJumpRequest? = nil
    var findRequestSequence: UInt64 = 0

    private var bodySize: CGFloat { theme.typography.bodySize + fontAdjustment }
    private var lineSpacingValue: CGFloat { CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9) }

    var body: some View {
        if LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview {
            LiveMarkdownTextEditor(
                text: $text,
                theme: theme,
                fontSize: bodySize,
                lineSpacing: lineSpacingValue,
                onOpenTags: onOpenTags,
                onOpenLink: onOpenLink,
                onConfigureTextView: onConfigureTextView,
                onResolveDroppedFileURLs: { LeafspanDropLinkFormatter.formatDroppedFileLinks($0, relativeTo: currentNoteURL, workspaceRoot: workspaceRoot) },
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                jumpRequest: jumpRequest,
                findRequestSequence: findRequestSequence
            )
        } else {
            TextEditor(text: $text)
                .focused($editorFocused)
                .font(.system(size: bodySize, design: theme.typography.design))
                .lineSpacing(lineSpacingValue)
                .foregroundColor(theme.ink)
                .tint(theme.linkColor)
                .scrollContentBackground(.hidden)
                .background {
                    EditorTextViewProbe { textView, scrollView in
                        onConfigureTextView(textView, scrollView)
                    }
                    .frame(width: 0, height: 0)
                }
        }
    }
}
