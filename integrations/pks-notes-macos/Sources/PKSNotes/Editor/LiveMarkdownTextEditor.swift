import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownJumpRequest: Equatable {
    let utf16Offset: Int
    let sequence: UInt64
}

private struct LiveMarkdownSegmentFocus: Equatable {
    let stableID: String
    let localOffset: Int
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

    @AppStorage(AppLanguage.defaultsKey) private var languageRaw = AppLanguage.system.rawValue
    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var requestedFocusRange: NSRange?
    @State private var pendingSegmentFocus: LiveMarkdownSegmentFocus?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []
    @State private var editingBlockIDs: Set<String> = []
    @State private var editingTable: LeafspanLiveMarkdownTable?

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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let frontmatter {
                LiveMarkdownTagCapsuleBar(
                    frontmatter: frontmatter,
                    accentColor: theme.linkColor,
                    inkColor: theme.ink,
                    surfaceColor: theme.codeBackground,
                    onTap: onOpenTags
                )
            }

            if cachedRichBlocks.isEmpty {
                LiveMarkdownNSTextViewRepresentable(
                    text: $text,
                    selectionRange: $selectionRange,
                    requestedFocusRange: $requestedFocusRange,
                    theme: theme,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    isChinese: isChinese,
                    onOpenLink: onOpenLink,
                    onConfigureTextView: onConfigureTextView,
                    onResolveDroppedFileURLs: onResolveDroppedFileURLs
                )
            } else {
                segmentedLiveEditor
            }
        }
        .onAppear { refreshRichBlocks() }
        .onChange(of: text) { _, _ in refreshRichBlocks() }
        .onChange(of: jumpRequest) { _, req in
            guard let req, cachedRichBlocks.isEmpty else { return }
            requestedFocusRange = NSRange(location: max(0, req.utf16Offset), length: 0)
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
        let referenceDefinitions = LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: text)
        let ns = text as NSString
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { ordinal, segment in
                        let stableID = MacLiveDocumentSegment.stableID(for: segment, ordinal: ordinal)
                        Group {
                            switch segment {
                            case .text(_, let range, let slice):
                                let segmentFocus = (pendingSegmentFocus?.stableID == stableID) ? pendingSegmentFocus : nil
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
                        .id(stableID)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 32)
            }
            .onChange(of: jumpRequest) { _, req in
                guard let req,
                      let target = MacLiveDocumentSegment.targetSegment(forUTF16Offset: req.utf16Offset, in: segments) else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(target.stableID, anchor: .top)
                }
                if let localOffset = target.localOffset {
                    pendingSegmentFocus = LiveMarkdownSegmentFocus(
                        stableID: target.stableID,
                        localOffset: localOffset,
                        sequence: req.sequence
                    )
                } else {
                    pendingSegmentFocus = nil
                }
            }
        }
    }
}

private struct LiveMarkdownTagCapsuleBar: View {
    let frontmatter: LeafspanLiveFrontmatterSummary
    let accentColor: Color
    let inkColor: Color
    let surfaceColor: Color
    let onTap: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10.5, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(AppLanguage.current.text("Properties")) (\(frontmatter.propertyCount))")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(onTap == nil)

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button {
                        onTap?()
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(inkColor.opacity(0.82))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(surfaceColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(onTap == nil)
                }
            }
            .padding(.bottom, 8)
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
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                let maxLen = (textView.string as NSString).length
                let safeLoc = min(max(0, focus.localOffset), maxLen)
                let targetRange = NSRange(location: safeLoc, length: 0)
                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(targetRange)
                if let layoutManager = textView.layoutManager,
                   let textContainer = textView.textContainer {
                    layoutManager.ensureLayout(for: textContainer)
                    let glyphRange = layoutManager.glyphRange(forCharacterRange: targetRange, actualCharacterRange: nil)
                    var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                    rect.origin.x += textView.textContainerOrigin.x
                    rect.origin.y += textView.textContainerOrigin.y
                    rect.size.height = max(rect.size.height, 40)
                    textView.scrollToVisible(rect.insetBy(dx: 0, dy: -28))
                } else {
                    textView.scrollRangeToVisible(targetRange)
                }
                self.restyle(textView)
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
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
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
                jumpRequest: jumpRequest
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
