import LeafspanShared
import SwiftUI
import UIKit

struct IPadLiveMarkdownUITextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var selectionBox: Any?
    @Binding var selectionRange: NSRange
    @Binding var requestedFocusRange: NSRange?
    var requestedScrollRange: Binding<NSRange?>? = nil
    var hasMarkedText: Binding<Bool>? = nil
    let theme: IPadActiveTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let useSerifFont: Bool
    var bodyDesignOverride: Font.Design? = nil
    let onOpenLink: ((URL) -> Bool)?
    var isScrollEnabled: Bool = true
    var segmentOffset: Int = 0
    var resolveFullDocumentText: (() -> String)? = nil
    var externalReferenceDefinitions: [String: String] = [:]
    var currentNoteURL: URL? = nil
    var undoBridge: IPadMarkdownEditorUndoBridge? = nil
    var centeredColumnMaxWidth: CGFloat? = nil
    var minimumHorizontalPadding: CGFloat = 0
    var baseContentInset: UIEdgeInsets? = nil
    var bottomScrollIndicatorInset: CGFloat = 0

    static func uiDesign(_ design: Font.Design) -> UIFontDescriptor.SystemDesign {
        switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
    }

    static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        default: .semibold
        }
    }

    static func makeLiveTheme(
        theme: IPadActiveTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        useSerifFont: Bool,
        bodyDesignOverride: Font.Design? = nil
    ) -> IPadLiveMarkdownTheme {
        let ink = UIColor(theme.ink)
        let accent = UIColor(theme.accent)
        let codeBg = UIColor(theme.codeBackground)
        let resolvedSwiftBodyDesign = bodyDesignOverride ?? (useSerifFont ? .serif : theme.bodyDesign)
        let bodyDesign = uiDesign(resolvedSwiftBodyDesign)
        let headingDesign: UIFontDescriptor.SystemDesign = if bodyDesignOverride == .serif || useSerifFont {
            .serif
        } else if let bodyDesignOverride {
            uiDesign(bodyDesignOverride)
        } else {
            uiDesign(theme.headingDesign)
        }
        let resolvedLinkColor = UIColor(theme.linkColor)
        return IPadLiveMarkdownTheme(
            bodyFontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: max(4, max(lineSpacing * 0.65, (fontSize * theme.paragraphSpacing * 0.35).rounded())),
            useSerifFont: useSerifFont || resolvedSwiftBodyDesign == .serif,
            inkColor: ink,
            mutedInkColor: ink.withAlphaComponent(0.58),
            syntaxRevealColor: ink.withAlphaComponent(0.38),
            accentColor: accent,
            linkColor: resolvedLinkColor,
            codeBackgroundColor: codeBg,
            codeTextColor: UIColor(theme.inlineCodeColor),
            highlightBackgroundColor: UIColor.systemYellow.withAlphaComponent(0.28),
            bodyDesign: bodyDesign,
            bodyFontName: bodyDesignOverride == nil ? theme.bodyFontName : nil,
            headingFontName: bodyDesignOverride == nil ? theme.headingFontName : nil,
            codeFontName: theme.codeFontName,
            headingLetterSpacing: theme.headingLetterSpacing,
            bodyLetterSpacing: theme.bodyLetterSpacing,
            inlineCodeBorderColor: theme.inlineCodeBorder.map(UIColor.init),
            inlineCodeScale: theme.inlineCodeScale,
            codeBlockScale: theme.codeBlockScale,
            codePadding: theme.codePadding,
            codeCorner: theme.codeCorner,
            headingColor: UIColor(theme.headingColor),
            headingRuleColor: UIColor(theme.headingRuleColor),
            headingDesign: headingDesign,
            heading1Scale: min(1.85, theme.heading1Scale),
            heading2Scale: min(1.52, theme.heading2Scale),
            heading3Scale: min(1.30, theme.heading3Scale),
            heading4Scale: theme.heading4Scale,
            heading5Scale: theme.heading5Scale,
            heading6Scale: theme.heading6Scale,
            headingWeight: uiWeight(theme.headingWeight),
            heading1Weight: uiWeight(theme.heading1Weight),
            heading2Weight: uiWeight(theme.heading2Weight),
            heading3Weight: uiWeight(theme.heading3Weight),
            headingSpacingBeforeH1: max(10, (fontSize * theme.headingSpacing * 0.62).rounded()),
            headingSpacingBeforeH2: max(8, (fontSize * theme.headingSpacing * 0.50).rounded()),
            headingSpacingAfter: max(5, (fontSize * theme.paragraphSpacing * 0.28).rounded()),
            heading1Alignment: theme.heading1Alignment,
            heading1RuleStyle: theme.heading1RuleStyle,
            heading2RuleStyle: theme.heading2RuleStyle,
            blockquoteBackgroundColor: UIColor(theme.blockquoteBackground),
            blockquoteBorderColor: UIColor(theme.quoteBar),
            blockquoteRuleWidth: theme.quoteRuleWidth,
            blockquoteCornerRadius: min(12, theme.blockquoteCornerRadius),
            blockquoteItalic: theme.blockquoteItalic,
            blockquoteInset: theme.quoteInset,
            blockquoteOpacity: CGFloat(theme.quoteOpacity),
            listSpacing: theme.listSpacing,
            listMarkerColor: UIColor(theme.listMarkerColor),
            horizontalRuleColor: UIColor(theme.horizontalRuleColor),
            linkUnderlinePolicy: theme.linkUnderlinePolicy,
            calmInternalLinks: theme.linkUnderlinePolicy != .always
        )
    }

    static func styleSignature(
        themeRawValue: String,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        useSerifFont: Bool,
        externalReferenceDefinitions: [String: String],
        bodyDesignOverride: Font.Design? = nil
    ) -> String {
        var refsHash: UInt64 = 14695981039346656037
        if !externalReferenceDefinitions.isEmpty {
            for key in externalReferenceDefinitions.keys.sorted() {
                for byte in key.utf8 {
                    refsHash ^= UInt64(byte)
                    refsHash &*= 1099511628211
                }
                refsHash ^= 0x1f
                refsHash &*= 1099511628211
                if let value = externalReferenceDefinitions[key] {
                    for byte in value.utf8 {
                        refsHash ^= UInt64(byte)
                        refsHash &*= 1099511628211
                    }
                }
                refsHash ^= 0x1e
                refsHash &*= 1099511628211
            }
        }
        let designTag = bodyDesignOverride.map { uiDesign($0).rawValue } ?? "auto"
        return "\(themeRawValue)#\(fontSize)#\(lineSpacing)#\(useSerifFont)#\(designTag)#\(externalReferenceDefinitions.count)#\(String(refsHash, radix: 16))"
    }

    static func baseTypingAttributes(
        theme: IPadActiveTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        useSerifFont: Bool,
        bodyDesignOverride: Font.Design? = nil
    ) -> [NSAttributedString.Key: Any] {
        let resolvedSwiftDesign = bodyDesignOverride ?? (useSerifFont ? .serif : theme.bodyDesign)
        let resolvedDesign = uiDesign(resolvedSwiftDesign)
        let customBodyFontName = (bodyDesignOverride == nil && !useSerifFont) ? theme.bodyFontName : nil
        let baseFont = IPadLiveMarkdownFontCache.makeFont(
            size: fontSize,
            design: resolvedDesign,
            weight: .regular,
            italic: false,
            fontName: customBodyFontName
        )
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = lineSpacing
        baseParagraph.paragraphSpacing = max(4, max(lineSpacing * 0.65, (fontSize * theme.paragraphSpacing * 0.35).rounded()))
        var attributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: UIColor(theme.ink),
            .paragraphStyle: baseParagraph,
            .strikethroughStyle: 0,
            .underlineStyle: 0,
        ]
        let bodyKern = theme.bodyLetterSpacing * fontSize
        if abs(bodyKern) > 0.01 {
            attributes[.kern] = bodyKern
        }
        return attributes
    }

    func makeCoordinator() -> LiveMarkdownTextViewCoordinator {
        LiveMarkdownTextViewCoordinator(parent: self)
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
        applyContainerLayout(to: textView)
        textView.textContainer.lineFragmentPadding = 0
        textView.tintColor = UIColor(theme.accent)

        // Protect Apple Pencil Scribble
        let scribble = UIScribbleInteraction(delegate: context.coordinator)
        textView.addInteraction(scribble)

        // Direct tap on task checkboxes (intercepts only checkbox hit targets so tapping a checkbox toggles without popping keyboard)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(LiveMarkdownTextViewCoordinator.handleTap(_:)))
        tap.cancelsTouchesInView = true
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)

        textView.onCheckboxToggled = { [weak coordinator = context.coordinator, weak textView] result in
            guard let coordinator, let textView else { return }
            coordinator.lastSyncedText = result.text
            coordinator.parent.text = result.text
            coordinator.restyle(textView)
        }

        textView.text = text
        context.coordinator.lastSyncedText = text
        context.coordinator.lastTintColorRawValue = theme.cacheKey
        context.coordinator.lastNoteURL = currentNoteURL
        context.coordinator.restyle(textView)
        if isScrollEnabled {
            undoBridge?.scheduleAttach(to: textView)
        }
        applyRequestedFocusIfNeeded(to: textView, coordinator: context.coordinator, deferResponder: true)
        applyRequestedScrollIfNeeded(to: textView, coordinator: context.coordinator)
        return textView
    }

    static func dismantleUIView(_ textView: LiveMarkdownUITextView, coordinator: LiveMarkdownTextViewCoordinator) {
        coordinator.parent.undoBridge?.scheduleDetach(ifMatching: textView)
    }

    private func applyRequestedFocusIfNeeded(to textView: LiveMarkdownUITextView, coordinator: LiveMarkdownTextViewCoordinator, deferResponder: Bool) {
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

    private func applyRequestedScrollIfNeeded(
        to textView: LiveMarkdownUITextView,
        coordinator: LiveMarkdownTextViewCoordinator,
        remainingAttempts: Int = 6
    ) {
        guard let scrollRange = requestedScrollRange?.wrappedValue, isScrollEnabled else { return }
        let scheduledNoteURL = currentNoteURL
        let delay: TimeInterval = (textView.window == nil || textView.bounds.height < 10) ? 0.04 : 0.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            guard coordinator.parent.currentNoteURL == scheduledNoteURL,
                  coordinator.parent.requestedScrollRange?.wrappedValue == scrollRange else {
                return
            }
            if textView.window == nil || textView.bounds.height < 10 {
                if remainingAttempts > 0 {
                    coordinator.parent.applyRequestedScrollIfNeeded(
                        to: textView,
                        coordinator: coordinator,
                        remainingAttempts: remainingAttempts - 1
                    )
                }
                return
            }
            let liveLen = ((textView.text ?? "") as NSString).length
            guard let live = IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
                requestedFocus: scrollRange,
                currentRequestedFocus: coordinator.parent.requestedScrollRange?.wrappedValue,
                scheduledNoteURL: scheduledNoteURL,
                currentNoteURL: coordinator.parent.currentNoteURL,
                textUTF16Length: liveLen,
                segmentOffset: coordinator.parent.segmentOffset,
                isScrollEnabled: coordinator.parent.isScrollEnabled
            ) else { return }
            textView.layoutIfNeeded()
            textView.layoutManager.ensureLayout(for: textView.textContainer)
            let caret = NSRange(location: NSMaxRange(live.local), length: 0)
            textView.selectedRange = caret
            textView.scrollRangeToVisible(live.local)
            coordinator.parent.selectionRange = NSRange(location: NSMaxRange(live.global), length: 0)
            coordinator.parent.requestedScrollRange?.wrappedValue = nil
        }
    }

    private func applyContainerLayout(to textView: LiveMarkdownUITextView) {
        let defaultInset = isScrollEnabled
            ? UIEdgeInsets(top: 4, left: 0, bottom: 24, right: 0)
            : UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        textView.centeredColumnMaxWidth = isScrollEnabled ? centeredColumnMaxWidth : nil
        textView.minimumHorizontalPadding = isScrollEnabled ? minimumHorizontalPadding : 0
        textView.baseContentInset = baseContentInset ?? defaultInset
        textView.syncTextContainerInsetIfNeeded()
        let indicatorBottom = isScrollEnabled ? max(0, bottomScrollIndicatorInset) : 0
        let desiredIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: indicatorBottom, right: 0)
        if textView.verticalScrollIndicatorInsets != desiredIndicatorInsets {
            textView.verticalScrollIndicatorInsets = desiredIndicatorInsets
        }
    }

    func updateUIView(_ textView: LiveMarkdownUITextView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastTintColorRawValue != theme.cacheKey {
            context.coordinator.lastTintColorRawValue = theme.cacheKey
            textView.tintColor = UIColor(theme.accent)
        }
        applyContainerLayout(to: textView)

        let noteChanged = context.coordinator.lastNoteURL != currentNoteURL
        let bindingDiverged = context.coordinator.lastSyncedText != text
        if noteChanged || (bindingDiverged && textView.markedTextRange == nil && !textView.isScribbleWriting && textView.text != text) {
            if noteChanged { context.coordinator.lastNoteURL = currentNoteURL }
            context.coordinator.isProgrammaticUpdate = true
            let finalRange: NSRange
            if noteChanged {
                finalRange = textView.applyNoteSwitchText(text)
            } else {
                let maxLen = (text as NSString).length
                var chosen = NSRange(location: min(textView.selectedRange.location, maxLen), length: 0)
                if selectionBox != nil {
                    let globalRange = IPadMarkdownSnippetHelper.nsRange(in: resolveFullDocumentText?() ?? text, selectionBox: selectionBox)
                    let localLoc = globalRange.location - segmentOffset
                    if localLoc >= 0 && localLoc <= maxLen {
                        chosen = NSRange(location: localLoc, length: min(max(0, globalRange.length), maxLen - localLoc))
                    }
                }
                finalRange = textView.applyExternalTextPreservingUndo(text, selection: chosen, registerUndo: isScrollEnabled)
            }
            context.coordinator.lastSyncedText = text
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView, forceFullRestyle: noteChanged)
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
        if isScrollEnabled {
            undoBridge?.scheduleAttach(to: textView, isSegmented: false)
        } else {
            undoBridge?.scheduleRefresh(for: textView, isSegmented: true)
        }
        applyRequestedFocusIfNeeded(to: textView, coordinator: context.coordinator, deferResponder: false)
        applyRequestedScrollIfNeeded(to: textView, coordinator: context.coordinator)
    }

    final class LiveMarkdownTextViewCoordinator: NSObject, UITextViewDelegate, UIScribbleInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: IPadLiveMarkdownUITextViewRepresentable
        var lastNoteURL: URL?
        var isProgrammaticUpdate = false
        private var isRestyling = false
        var lastSyncedText: String = ""
        var lastTintColorRawValue: String = ""
        private var lastThemeSignature: String = ""
        private var lastFittedHeight: CGFloat = 0
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledSelection = NSRange(location: 0, length: 0)
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?
        private var lastStyledFocused: Bool = false
        private var cachedDocument: LeafspanLiveMarkdownDocument?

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

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let tv = gestureRecognizer.view as? LiveMarkdownUITextView else { return false }
            return tv.taskCheckboxHitCharacterIndex(at: touch.location(in: tv)) != nil
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func scribbleInteractionWillBeginWriting(_ interaction: UIScribbleInteraction) {
            (interaction.view as? LiveMarkdownUITextView)?.isScribbleWriting = true
        }

        func scribbleInteractionDidFinishWriting(_ interaction: UIScribbleInteraction) {
            guard let tv = interaction.view as? LiveMarkdownUITextView else { return }
            tv.isScribbleWriting = false
            syncMarkedTextState(tv)
            if !commitLiveTextAndSelectionIfNeeded(tv) {
                restyle(tv)
            }
        }

        func restyleIfThemeChanged(_ textView: LiveMarkdownUITextView) {
            if themeSignature() != lastThemeSignature {
                restyle(textView, forceFullRestyle: true)
            }
        }

        private func syncMarkedTextState(_ textView: UITextView) {
            let active = textView.markedTextRange != nil
            guard let binding = parent.hasMarkedText, binding.wrappedValue != active else { return }
            let scheduledNoteURL = parent.currentNoteURL
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      IPadLiveMarkdownEditor.shouldPublishDeferredSelection(
                          scheduledNoteURL: scheduledNoteURL,
                          currentNoteURL: self.parent.currentNoteURL
                      ) else { return }
                self.parent.hasMarkedText?.wrappedValue = active
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isProgrammaticUpdate, !isRestyling, let tv = textView as? LiveMarkdownUITextView else { return }
            syncMarkedTextState(tv)
            _ = commitLiveTextAndSelectionIfNeeded(tv)
        }

        @discardableResult
        private func commitLiveTextAndSelectionIfNeeded(
            _ tv: LiveMarkdownUITextView,
            focusedOverride: Bool? = nil,
            publishSelection: Bool = true
        ) -> Bool {
            guard !isProgrammaticUpdate,
                  !isRestyling,
                  !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                      hasMarkedText: tv.markedTextRange != nil,
                      isScribbleActive: tv.isScribbleWriting
                  ) else {
                return false
            }
            let updated = tv.text ?? ""
            lastSyncedText = updated
            if parent.text != updated {
                parent.text = updated
            }
            parent.undoBridge?.attach(to: tv, isSegmented: !parent.isScrollEnabled)
            restyle(tv, focusedOverride: focusedOverride)
            if publishSelection {
                publishSelectionIfNeeded(from: tv)
            }
            return true
        }

        private func publishSelectionIfNeeded(from tv: LiveMarkdownUITextView) {
            let sel = tv.selectedRange
            let globalSel = NSRange(location: sel.location + parent.segmentOffset, length: sel.length)
            guard parent.selectionRange != globalSel else { return }
            let scheduledNoteURL = parent.currentNoteURL
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self,
                      IPadLiveMarkdownEditor.shouldPublishDeferredSelection(
                          scheduledNoteURL: scheduledNoteURL,
                          currentNoteURL: self.parent.currentNoteURL
                      ) else { return }
                let targetDoc = self.parent.resolveFullDocumentText?() ?? (tv?.text ?? "")
                self.parent.selectionRange = globalSel
                self.parent.selectionBox = IPadMarkdownSnippetHelper.selectionBox(
                    for: globalSel,
                    in: targetDoc,
                    fallback: self.parent.selectionBox
                )
            }
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            guard !isProgrammaticUpdate,
                  let tv = textView as? LiveMarkdownUITextView,
                  !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                      hasMarkedText: tv.markedTextRange != nil,
                      isScribbleActive: tv.isScribbleWriting
                  ) else {
                return true
            }
            let current = tv.text ?? ""
            let smartResult: MarkdownEditResult?
            if text == "\n" {
                smartResult = MarkdownSmartEditing.continueLineOnReturn(in: current, selection: range)
            } else if text.isEmpty, range.length == 1 {
                smartResult = MarkdownSmartEditing.handleBackspaceAtEmptyPrefix(
                    in: current,
                    selection: NSRange(location: NSMaxRange(range), length: 0)
                )
            } else {
                smartResult = nil
            }
            if let continued = smartResult {
                isProgrammaticUpdate = true
                tv.replaceTextPreservingUndo(continued.text)
                let maxLen = ((tv.text ?? "") as NSString).length
                let safeLoc = min(continued.selection.location, maxLen)
                let nextRange = NSRange(location: safeLoc, length: 0)
                tv.selectedRange = nextRange
                lastSyncedText = continued.text
                parent.text = continued.text
                let globalNext = NSRange(location: nextRange.location + parent.segmentOffset, length: nextRange.length)
                let globalDoc: String
                if let full = parent.resolveFullDocumentText?() {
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
            syncMarkedTextState(tv)
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                hasMarkedText: tv.markedTextRange != nil,
                isScribbleActive: tv.isScribbleWriting
            ) else {
                return
            }
            publishSelectionIfNeeded(from: tv)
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
            parent.undoBridge?.attach(to: tv, isSegmented: !parent.isScrollEnabled)
            restyle(tv, focusedOverride: true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard let tv = textView as? LiveMarkdownUITextView else { return }
            tv.isScribbleWriting = false
            if let binding = parent.hasMarkedText, binding.wrappedValue {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.hasMarkedText?.wrappedValue = false
                }
            }
            if !commitLiveTextAndSelectionIfNeeded(tv, focusedOverride: false, publishSelection: false) {
                restyle(tv, focusedOverride: false)
            }
        }

        func restyleIfNeeded(_ textView: LiveMarkdownUITextView) {
            guard !isRestyling else { return }
            let currentText = textView.text ?? ""
            let textLen = (currentText as NSString).length
            let isFocused = textView.isFirstResponder
            let savedSelection = textView.selectedRange
            let savedOffset = textView.contentOffset
            let sig = themeSignature()
            guard textLen == lastStyledLength, sig == lastThemeSignature else {
                restyle(textView, focusedOverride: isFocused)
                return
            }
            let textHash = currentText.hashValue
            let activeBounds = isFocused
                ? LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
                : nil
            if textHash == lastStyledTextHash,
               activeBounds == lastStyledActiveBounds,
               isFocused == lastStyledFocused {
                return
            }
            if textHash == lastStyledTextHash,
               let doc = cachedDocument {
                let handled: Bool
                isRestyling = true
                do {
                    defer { isRestyling = false }
                    handled = IPadLiveMarkdownStyler.applySelectionChangeStyling(
                        to: textView.textStorage,
                        document: doc,
                        oldSelection: lastStyledSelection,
                        oldIsFocused: lastStyledFocused,
                        newSelection: savedSelection,
                        newIsFocused: isFocused,
                        theme: makeLiveTheme()
                    )
                    if handled {
                        lastStyledFocused = isFocused
                        lastStyledActiveBounds = activeBounds
                        lastStyledSelection = savedSelection
                        if NSMaxRange(savedSelection) <= textView.textStorage.length,
                           textView.selectedRange != savedSelection {
                            textView.selectedRange = savedSelection
                        }
                        applyTypingAttributes(to: textView, savedSelection: savedSelection)
                        syncOffsetOrIntrinsicHeight(for: textView, savedOffset: savedOffset)
                    }
                }
                if handled { return }
            }
            restyle(textView, focusedOverride: isFocused)
        }

        private func syncOffsetOrIntrinsicHeight(for textView: LiveMarkdownUITextView, savedOffset: CGPoint) {
            if parent.isScrollEnabled {
                if textView.contentOffset != savedOffset { textView.setContentOffset(savedOffset, animated: false) }
            } else if textView.bounds.width > 10 {
                let h = ceil(textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height)
                if abs(h - lastFittedHeight) > 0.5 { lastFittedHeight = h; textView.invalidateIntrinsicContentSize() }
            }
        }

        private func applyTypingAttributes(to textView: LiveMarkdownUITextView, savedSelection: NSRange) {
            var resolvedTyping = IPadLiveMarkdownUITextViewRepresentable.baseTypingAttributes(
                theme: parent.theme,
                fontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.useSerifFont,
                bodyDesignOverride: parent.bodyDesignOverride
            )
            if textView.textStorage.length > 0 {
                let ns = textView.textStorage.string as NSString
                let isAtLineStart = savedSelection.location == 0 || (savedSelection.location <= ns.length && ns.character(at: savedSelection.location - 1) == 10)
                if !isAtLineStart {
                    let attrs = textView.textStorage.attributes(at: min(savedSelection.location - 1, textView.textStorage.length - 1), effectiveRange: nil)
                    if let f = attrs[.font] as? UIFont, f.pointSize >= 1.0 { resolvedTyping[.font] = f }
                    if let c = attrs[.foregroundColor] as? UIColor, c != .clear { resolvedTyping[.foregroundColor] = c }
                    if let p = attrs[.paragraphStyle] as? NSParagraphStyle, p.maximumLineHeight == 0 || p.maximumLineHeight >= 1.0 { resolvedTyping[.paragraphStyle] = p }
                    if let kern = attrs[.kern] { resolvedTyping[.kern] = kern }
                }
            }
            textView.typingAttributes = resolvedTyping
        }

        func restyle(_ textView: LiveMarkdownUITextView, focusedOverride: Bool? = nil, forceFullRestyle: Bool = false) {
            guard !isRestyling else { return }
            isRestyling = true
            defer { isRestyling = false }

            let savedSelection = textView.selectedRange
            let savedOffset = textView.contentOffset
            let currentText = textView.text ?? ""
            let isFocused = focusedOverride ?? textView.isFirstResponder
            let prevDoc = forceFullRestyle ? nil : cachedDocument
            let prevSelection = lastStyledSelection
            let prevFocused = lastStyledFocused
            let prevThemeSig = lastThemeSignature
            let newThemeSig = themeSignature()

            lastSyncedText = currentText
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledSelection = savedSelection
            lastStyledFocused = isFocused
            lastStyledActiveBounds = isFocused
                ? LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
                : nil
            lastThemeSignature = newThemeSig

            let externalRefs = parent.externalReferenceDefinitions
            let liveTheme = makeLiveTheme()
            cachedDocument = IPadLiveMarkdownStyler.applyLiveStyling(
                to: textView.textStorage,
                selection: savedSelection,
                theme: liveTheme,
                externalReferenceDefinitions: externalRefs,
                isFocused: isFocused,
                previousDocument: prevDoc,
                previousSelection: prevSelection,
                previousIsFocused: prevFocused,
                previousThemeSignature: prevThemeSig,
                themeSignature: newThemeSig
            )
            if NSMaxRange(savedSelection) <= textView.textStorage.length,
               textView.selectedRange != savedSelection {
                textView.selectedRange = savedSelection
            }
            applyTypingAttributes(to: textView, savedSelection: savedSelection)
            syncOffsetOrIntrinsicHeight(for: textView, savedOffset: savedOffset)
        }

        private func themeSignature() -> String {
            IPadLiveMarkdownUITextViewRepresentable.styleSignature(
                themeRawValue: parent.theme.cacheKey,
                fontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.useSerifFont,
                externalReferenceDefinitions: parent.externalReferenceDefinitions,
                bodyDesignOverride: parent.bodyDesignOverride
            )
        }

        private func makeLiveTheme() -> IPadLiveMarkdownTheme {
            IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
                theme: parent.theme,
                fontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.useSerifFont,
                bodyDesignOverride: parent.bodyDesignOverride
            )
        }
    }
}
