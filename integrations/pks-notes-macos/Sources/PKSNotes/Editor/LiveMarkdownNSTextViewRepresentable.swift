import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var requestedFocusRange: NSRange?
    var requestedFocusClaimsFirstResponder: Bool = true
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let isChinese: Bool
    var currentNoteURL: URL? = nil
    var documentIdentity: String = ""
    let onOpenLink: ((URL) -> Bool)?

    var effectiveDocumentIdentity: String {
        documentIdentity.isEmpty ? (currentNoteURL?.standardizedFileURL.path ?? "") : documentIdentity
    }
    let onConfigureTextView: ((NSTextView, NSScrollView) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil
    var onFocusDidBegin: (() -> Void)? = nil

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
        textView.showsEmptyDocumentPlaceholder = true
        applyPlaceholderStyle(to: textView)

        textView.registerForDraggedTypes([.fileURL, .string])
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs
        textView.onCheckboxToggled = { [weak coordinator = context.coordinator] result in
            coordinator?.parent.text = result.text
            coordinator?.restyle(textView)
        }
        textView.onFocusChanged = { [weak coordinator = context.coordinator] focused in
            coordinator?.restyleIfNeeded(textView, isFocusedOverride: focused)
            if focused { coordinator?.parent.onFocusDidBegin?() }
        }
        textView.onDidMoveToWindow = { [weak coordinator = context.coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        }

        textView.string = text
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.lastDocumentIdentity = effectiveDocumentIdentity
        context.coordinator.applyInitialStyling(textView)
        onConfigureTextView?(textView, scrollView)
        if let focusRange = requestedFocusRange {
            context.coordinator.scheduleFocusRequest(
                focusRange,
                claimFocus: requestedFocusClaimsFirstResponder,
                noteURL: currentNoteURL,
                documentIdentity: effectiveDocumentIdentity,
                in: textView
            )
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? LiveMarkdownNSTextView else { return }
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.isChineseLocale = isChinese
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs
        applyPlaceholderStyle(to: textView)

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
            || context.coordinator.lastDocumentIdentity != effectiveDocumentIdentity
        if noteChanged { context.coordinator.invalidatePendingFocus() }
        if noteChanged || (!textView.hasMarkedText() && textView.string != text) {
            if noteChanged {
                context.coordinator.lastNoteURL = currentNoteURL
                context.coordinator.lastDocumentIdentity = effectiveDocumentIdentity
            }
            context.coordinator.isProgrammaticUpdate = true
            if noteChanged { textView.applyNoteSwitchText(text) } else { textView.applyExternalTextPreservingUndo(text, selection: textView.selectedRange()) }
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
            if noteChanged {
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                onConfigureTextView?(textView, scrollView)
            }
        } else if !textView.hasMarkedText() {
            context.coordinator.restyleIfThemeChanged(textView)
        }

        if let focusRange = requestedFocusRange {
            context.coordinator.scheduleFocusRequest(
                focusRange,
                claimFocus: requestedFocusClaimsFirstResponder,
                noteURL: currentNoteURL,
                documentIdentity: effectiveDocumentIdentity,
                in: textView
            )
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.invalidatePendingFocus()
    }

    private func applyPlaceholderStyle(to textView: LiveMarkdownNSTextView) {
        textView.placeholderFontSize = fontSize
        textView.placeholderUseSerifFont = theme.typography.design == .serif
        textView.placeholderColor = NSColor(theme.ink).withAlphaComponent(0.36)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        struct PendingWindowFocus: Equatable {
            let range: NSRange
            let claimFocus: Bool
            let noteURL: URL?
            let documentIdentity: String
            let originalRequest: NSRange
        }

        var parent: LiveMarkdownNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var lastNoteURL: URL?
        var lastDocumentIdentity: String = ""
        var isProgrammaticUpdate = false
        var pendingWindowFocus: PendingWindowFocus?
        private var focusRequestGeneration: UInt64 = 0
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

        func invalidatePendingFocus() {
            pendingWindowFocus = nil
            focusRequestGeneration &+= 1
        }

        func scheduleFocusRequest(
            _ focusRange: NSRange,
            claimFocus: Bool,
            noteURL: URL?,
            documentIdentity: String? = nil,
            in textView: LiveMarkdownNSTextView
        ) {
            let resolvedIdentity = documentIdentity ?? noteURL?.standardizedFileURL.path ?? ""
            let maxLen = (textView.string as NSString).length
            let safeLoc = min(max(0, focusRange.location), maxLen)
            let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
            let clamped = NSRange(location: safeLoc, length: safeLen)
            let pending = PendingWindowFocus(
                range: clamped,
                claimFocus: claimFocus,
                noteURL: noteURL,
                documentIdentity: resolvedIdentity,
                originalRequest: focusRange
            )
            pendingWindowFocus = pending
            focusRequestGeneration &+= 1
            let generation = focusRequestGeneration
            if textView.window != nil {
                if claimFocus { textView.window?.makeFirstResponder(textView) }
                textView.setSelectedRange(clamped)
            }
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView,
                      self.focusRequestGeneration == generation,
                      self.parent.currentNoteURL == noteURL,
                      self.parent.effectiveDocumentIdentity == resolvedIdentity,
                      textView.window != nil else { return }
                let isCurrentPending = (self.pendingWindowFocus == pending)
                if isCurrentPending {
                    self.applyFocus(clamped, claimFocus: claimFocus, in: textView)
                    self.pendingWindowFocus = nil
                } else if claimFocus, textView.window?.firstResponder !== textView {
                    self.applyFocus(clamped, claimFocus: true, in: textView)
                }
                if self.parent.requestedFocusRange == focusRange {
                    self.parent.requestedFocusRange = nil
                }
            }
        }

        func applyPendingFocusOnWindowAttachIfNeeded(in textView: LiveMarkdownNSTextView) {
            guard let pending = pendingWindowFocus,
                  parent.currentNoteURL == pending.noteURL,
                  parent.effectiveDocumentIdentity == pending.documentIdentity,
                  textView.window != nil else { return }
            let generation = focusRequestGeneration
            applyFocus(pending.range, claimFocus: pending.claimFocus, in: textView)
            pendingWindowFocus = nil
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self,
                      self.focusRequestGeneration == generation,
                      self.parent.currentNoteURL == pending.noteURL,
                      self.parent.effectiveDocumentIdentity == pending.documentIdentity,
                      self.parent.requestedFocusRange == pending.originalRequest else { return }
                if let textView, pending.claimFocus, textView.window != nil,
                   textView.window?.firstResponder !== textView {
                    self.applyFocus(pending.range, claimFocus: true, in: textView)
                }
                self.parent.requestedFocusRange = nil
            }
        }

        private func applyFocus(_ clamped: NSRange, claimFocus: Bool, in textView: LiveMarkdownNSTextView) {
            if claimFocus { textView.window?.makeFirstResponder(textView) }
            textView.setSelectedRange(clamped)
            restyleIfNeeded(textView)
            scrollRangeComfortablyIntoView(clamped, in: textView)
            if clamped.length > 0 { textView.showFindIndicator(for: clamped) }
        }

        private func scrollRangeComfortablyIntoView(_ range: NSRange, in textView: LiveMarkdownNSTextView) {
            guard let lm = textView.layoutManager,
                  textView.textContainer != nil else {
                textView.scrollRangeToVisible(range)
                return
            }
            let maxLen = (textView.string as NSString).length
            guard maxLen > 0 else {
                textView.scrollRangeToVisible(range)
                return
            }
            let safeCharIndex = min(max(0, range.location), maxLen - 1)
            let layoutEnd = min(maxLen, max(safeCharIndex + 1, NSMaxRange(range)))
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: layoutEnd))
            let totalGlyphs = lm.numberOfGlyphs
            guard totalGlyphs > 0 else {
                textView.scrollRangeToVisible(range)
                return
            }
            let glyphIndex = min(lm.glyphIndexForCharacter(at: safeCharIndex), totalGlyphs - 1)
            var rect = lm.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            rect.origin = NSPoint(
                x: rect.origin.x + textView.textContainerOrigin.x,
                y: rect.origin.y + textView.textContainerOrigin.y
            )
            rect.size.height = max(rect.size.height, 28)
            if range.length > 0, let sv = textView.enclosingScrollView, let docView = sv.documentView {
                let rectInDoc = textView.convert(rect, to: docView)
                let clipBounds = sv.contentView.bounds
                // Only adjust scroll when the match is outside the comfortable middle band.
                let visibleTop = clipBounds.minY + 32
                let visibleBottom = clipBounds.maxY - 48
                if rectInDoc.minY < visibleTop || rectInDoc.maxY > visibleBottom {
                    let effectiveDocHeight = max(docView.bounds.height, rectInDoc.maxY + 48)
                    let maxY = max(0, effectiveDocHeight - clipBounds.height)
                    let targetY = rectInDoc.midY - (clipBounds.height * 0.35)
                    sv.contentView.scroll(to: NSPoint(x: clipBounds.origin.x, y: min(max(0, targetY), maxY)))
                    sv.reflectScrolledClipView(sv.contentView)
                }
            } else {
                textView.scrollRangeToVisible(range)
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
