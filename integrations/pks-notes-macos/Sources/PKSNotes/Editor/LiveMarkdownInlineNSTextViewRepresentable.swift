import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownInlineNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let language: AppLanguage
    let externalReferenceDefinitions: [String: String]
    var pendingFocus: LiveMarkdownSegmentFocus? = nil
    var hasFollowingRichBlock: Bool = false
    var currentNoteURL: URL? = nil
    var documentIdentity: String = ""
    var segmentStableID: String = ""
    let onOpenLink: ((URL) -> Bool)?

    var effectiveDocumentIdentity: String {
        documentIdentity.isEmpty ? (currentNoteURL?.standardizedFileURL.path ?? "") : documentIdentity
    }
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
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.language = language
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
        textView.onDidMoveToWindow = { [weak coordinator = context.coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        }

        textView.string = text
        context.coordinator.textView = textView
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.lastDocumentIdentity = effectiveDocumentIdentity
        context.coordinator.applyInitialStyling(textView)
        if let pendingFocus {
            context.coordinator.applyPendingFocusIfNeeded(pendingFocus, in: textView)
        }
        return textView
    }

    func updateNSView(_ textView: LiveMarkdownNSTextView, context: Context) {
        context.coordinator.parent = self
        let targetInsertionColor = NSColor(theme.linkColor)
        if textView.insertionPointColor != targetInsertionColor {
            textView.insertionPointColor = targetInsertionColor
        }
        if textView.language.resolved != language.resolved {
            textView.language = language
        }
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
            || context.coordinator.lastDocumentIdentity != effectiveDocumentIdentity
        if noteChanged {
            context.coordinator.lastNoteURL = currentNoteURL
            context.coordinator.lastDocumentIdentity = effectiveDocumentIdentity
            context.coordinator.invalidatePendingFocus()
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

    static func dismantleNSView(_ textView: LiveMarkdownNSTextView, coordinator: Coordinator) {
        coordinator.invalidatePendingFocus()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LiveMarkdownNSTextView, context: Context) -> CGSize? {
        let proposedWidth = proposal.width.map { max(1, $0) }
        let targetWidth = proposedWidth ?? max(200, max(nsView.bounds.width, 640))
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
        if !segmentStableID.isEmpty {
            LiveMarkdownSegmentHeightCache.store(
                height,
                documentIdentity: effectiveDocumentIdentity,
                stableID: segmentStableID,
                text: current
            )
        }
        return CGSize(width: targetWidth, height: height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        struct PendingWindowSegmentFocus: Equatable {
            let focus: LiveMarkdownSegmentFocus
            let noteURL: URL?
            let documentIdentity: String
            let noteSwitchGeneration: UInt64
        }

        var parent: LiveMarkdownInlineNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var lastNoteURL: URL?
        var lastDocumentIdentity: String = ""
        var isProgrammaticUpdate = false
        var pendingWindowFocus: PendingWindowSegmentFocus?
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
        var noteSwitchGeneration: UInt64 = 0
        private var lastAppliedJumpSequence: UInt64 = 0

        init(parent: LiveMarkdownInlineNSTextViewRepresentable) {
            self.parent = parent
        }

        func invalidatePendingFocus() {
            pendingWindowFocus = nil
            noteSwitchGeneration &+= 1
        }

        static func shouldApplyDeferredSegmentFocus(
            scheduledSequence: UInt64,
            currentSequence: UInt64,
            scheduledNoteURL: URL?,
            currentNoteURL: URL?,
            scheduledDocumentIdentity: String = "",
            currentDocumentIdentity: String = "",
            scheduledNoteSwitchGeneration: UInt64 = 0,
            currentNoteSwitchGeneration: UInt64 = 0,
            isAttachedToWindow: Bool = true
        ) -> Bool {
            isAttachedToWindow
                && scheduledSequence == currentSequence
                && scheduledNoteURL == currentNoteURL
                && scheduledDocumentIdentity == currentDocumentIdentity
                && scheduledNoteSwitchGeneration == currentNoteSwitchGeneration
        }

        func applyPendingFocusIfNeeded(_ focus: LiveMarkdownSegmentFocus, in textView: LiveMarkdownNSTextView) {
            guard focus.sequence != lastAppliedJumpSequence else { return }
            lastAppliedJumpSequence = focus.sequence
            let scheduledNoteURL = parent.currentNoteURL
            let scheduledDocumentIdentity = parent.effectiveDocumentIdentity
            let scheduledNoteSwitchGeneration = noteSwitchGeneration
            pendingWindowFocus = PendingWindowSegmentFocus(
                focus: focus,
                noteURL: scheduledNoteURL,
                documentIdentity: scheduledDocumentIdentity,
                noteSwitchGeneration: scheduledNoteSwitchGeneration
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak textView] in
                guard let self, let textView,
                      self.pendingWindowFocus?.focus.sequence == focus.sequence,
                      Self.shouldApplyDeferredSegmentFocus(
                          scheduledSequence: focus.sequence,
                          currentSequence: self.lastAppliedJumpSequence,
                          scheduledNoteURL: scheduledNoteURL,
                          currentNoteURL: self.parent.currentNoteURL,
                          scheduledDocumentIdentity: scheduledDocumentIdentity,
                          currentDocumentIdentity: self.parent.effectiveDocumentIdentity,
                          scheduledNoteSwitchGeneration: scheduledNoteSwitchGeneration,
                          currentNoteSwitchGeneration: self.noteSwitchGeneration,
                          isAttachedToWindow: textView.window != nil
                      ) else { return }
                self.pendingWindowFocus = nil
                self.performSegmentFocus(focus, in: textView)
            }
        }

        func applyPendingFocusOnWindowAttachIfNeeded(in textView: LiveMarkdownNSTextView) {
            guard let pending = pendingWindowFocus,
                  Self.shouldApplyDeferredSegmentFocus(
                      scheduledSequence: pending.focus.sequence,
                      currentSequence: lastAppliedJumpSequence,
                      scheduledNoteURL: pending.noteURL,
                      currentNoteURL: parent.currentNoteURL,
                      scheduledDocumentIdentity: pending.documentIdentity,
                      currentDocumentIdentity: parent.effectiveDocumentIdentity,
                      scheduledNoteSwitchGeneration: pending.noteSwitchGeneration,
                      currentNoteSwitchGeneration: noteSwitchGeneration,
                      isAttachedToWindow: textView.window != nil
                  ) else { return }
            pendingWindowFocus = nil
            performSegmentFocus(pending.focus, in: textView)
            if pending.focus.claimFocus {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView,
                          Self.shouldApplyDeferredSegmentFocus(
                              scheduledSequence: pending.focus.sequence,
                              currentSequence: self.lastAppliedJumpSequence,
                              scheduledNoteURL: pending.noteURL,
                              currentNoteURL: self.parent.currentNoteURL,
                              scheduledDocumentIdentity: pending.documentIdentity,
                              currentDocumentIdentity: self.parent.effectiveDocumentIdentity,
                              scheduledNoteSwitchGeneration: pending.noteSwitchGeneration,
                              currentNoteSwitchGeneration: self.noteSwitchGeneration,
                              isAttachedToWindow: textView.window != nil
                          ),
                          textView.window?.firstResponder !== textView else { return }
                    self.performSegmentFocus(pending.focus, in: textView)
                }
            }
        }

        private func performSegmentFocus(_ focus: LiveMarkdownSegmentFocus, in textView: LiveMarkdownNSTextView) {
            let maxLen = (textView.string as NSString).length
            let safeLoc = min(max(0, focus.localOffset), maxLen)
            let safeLen = min(max(0, focus.length), maxLen - safeLoc)
            let targetRange = NSRange(location: safeLoc, length: safeLen)
            if focus.claimFocus { textView.window?.makeFirstResponder(textView) }
            textView.setSelectedRange(targetRange)
            restyleIfNeeded(textView)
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
            guard let tv = notification.object as? LiveMarkdownNSTextView else { return }
            if !isProgrammaticUpdate, !tv.hasMarkedText() {
                let updated = tv.string
                if parent.text != updated {
                    parent.text = updated
                }
                restyle(tv, isFocusedOverride: false)
            }
            revalidateTrailingBlankHeightIfNeeded(tv)
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            LiveMarkdownLinkClickHandler.handle(link: link, onOpenLink: parent.onOpenLink)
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
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)#\(parent.language.resolved.rawValue)"
        }
    }
}
