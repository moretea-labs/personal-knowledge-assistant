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
            let scheduledNoteURL = currentNoteURL
            let maxLen = (textView.string as NSString).length
            let safeLoc = min(max(0, focusRange.location), maxLen)
            let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
            let clamped = NSRange(location: safeLoc, length: safeLen)
            if requestedFocusClaimsFirstResponder { textView.window?.makeFirstResponder(textView) }
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
            if safeLen > 0 { textView.showFindIndicator(for: clamped) }
            context.coordinator.restyleIfNeeded(textView)
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                guard let coordinator,
                      coordinator.parent.currentNoteURL == scheduledNoteURL,
                      coordinator.parent.requestedFocusRange == focusRange else { return }
                coordinator.parent.requestedFocusRange = nil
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
