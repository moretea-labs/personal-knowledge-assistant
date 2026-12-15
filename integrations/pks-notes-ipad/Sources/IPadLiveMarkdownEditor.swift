import LeafspanShared
import SwiftUI
import UIKit

/// Subclassed UITextView for Typora-style live Markdown editing on iPadOS & iOS:
/// - In-place checkbox tap toggling (`- [ ]` <-> `- [x]`)
/// - Strict protection for Chinese/CJK IME (`markedTextRange`) and Apple Pencil Scribble (`UIScribbleInteraction`)
final class LiveMarkdownUITextView: UITextView {
    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var isScribbleWriting = false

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
        let oldNS = text as NSString
        let newNS = toggled.text as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length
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
            // Preserves native UITextView UndoManager stack instead of clearing it via `.text = ...`
            replace(uiRange, withText: replacement)
        } else {
            text = toggled.text
        }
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

    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var requestedFocusRange: NSRange?

    private var frontmatter: LeafspanLiveFrontmatterSummary? {
        LeafspanLiveMarkdownEngine.extractFrontmatter(in: text)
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
            IPadLiveMarkdownUITextViewRepresentable(
                text: $text,
                selectionBox: $selectionBox,
                selectionRange: $selectionRange,
                requestedFocusRange: $requestedFocusRange,
                theme: theme,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                useSerifFont: useSerifFont,
                onOpenLink: onOpenLink
            )
            IPadLiveRichBlockTray(
                text: $text,
                selection: selectionRange,
                theme: theme,
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                onFocusRange: { range in
                    requestedFocusRange = NSRange(location: range.location, length: 0)
                }
            )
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
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 11, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("YAML (\(frontmatter.propertyCount))")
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

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> LiveMarkdownUITextView {
        let textView = LiveMarkdownUITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsEditingTextAttributes = false
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 24, right: 0)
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
        context.coordinator.restyle(textView)
        return textView
    }

    func updateUIView(_ textView: LiveMarkdownUITextView, context: Context) {
        context.coordinator.parent = self
        textView.tintColor = UIColor(theme.accent)

        if textView.markedTextRange == nil && !textView.isScribbleWriting && textView.text != text {
            let targetRange = IPadMarkdownSnippetHelper.nsRange(in: text, selectionBox: selectionBox)
            let fallbackLoc = min(textView.selectedRange.location, (text as NSString).length)
            let chosen = selectionBox != nil ? targetRange : NSRange(location: fallbackLoc, length: 0)
            context.coordinator.isProgrammaticUpdate = true
            textView.text = text
            let maxLen = (text as NSString).length
            let clampedLoc = min(chosen.location, maxLen)
            let clampedLen = min(chosen.length, max(0, maxLen - clampedLoc))
            textView.selectedRange = NSRange(location: clampedLoc, length: clampedLen)
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
        } else if textView.markedTextRange == nil && !textView.isScribbleWriting {
            context.coordinator.restyleIfThemeChanged(textView)
        }

        if let focusRange = requestedFocusRange {
            let maxLen = ((textView.text ?? "") as NSString).length
            let safeLoc = min(max(0, focusRange.location), maxLen)
            let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
            let clamped = NSRange(location: safeLoc, length: safeLen)
            textView.becomeFirstResponder()
            textView.selectedRange = clamped
            textView.scrollRangeToVisible(clamped)
            context.coordinator.restyle(textView)
            DispatchQueue.main.async {
                selectionRange = clamped
                requestedFocusRange = nil
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIScribbleInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: IPadLiveMarkdownUITextViewRepresentable
        var isProgrammaticUpdate = false
        private var lastThemeSignature: String = ""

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
            guard !isProgrammaticUpdate, let tv = textView as? LiveMarkdownUITextView else { return }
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
                tv.text = continued.text
                let maxLen = (continued.text as NSString).length
                let safeLoc = min(continued.selection.location, maxLen)
                let nextRange = NSRange(location: safeLoc, length: 0)
                tv.selectedRange = nextRange
                parent.text = continued.text
                parent.selectionBox = IPadMarkdownSnippetHelper.selectionBox(
                    for: nextRange,
                    in: continued.text,
                    fallback: parent.selectionBox
                )
                isProgrammaticUpdate = false
                restyle(tv)
                return false
            }
            return true
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isProgrammaticUpdate, let tv = textView as? LiveMarkdownUITextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(
                hasMarkedText: tv.markedTextRange != nil,
                isScribbleActive: tv.isScribbleWriting
            ) else {
                return
            }
            let sel = tv.selectedRange
            if parent.selectionRange != sel {
                DispatchQueue.main.async {
                    self.parent.selectionRange = sel
                }
            }
            parent.selectionBox = IPadMarkdownSnippetHelper.selectionBox(
                for: sel,
                in: tv.text ?? "",
                fallback: parent.selectionBox
            )
            restyle(tv)
        }

        func textView(
            _ textView: UITextView,
            primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            if case .link(let url) = textItem.content, let handler = parent.onOpenLink {
                return UIAction { _ in
                    _ = handler(url)
                }
            }
            return defaultAction
        }

        func restyle(_ textView: LiveMarkdownUITextView) {
            let savedSelection = textView.selectedRange
            let liveTheme = makeLiveTheme()
            IPadLiveMarkdownStyler.applyLiveStyling(
                to: textView.textStorage,
                selection: savedSelection,
                theme: liveTheme
            )
            let typingFont: UIFont
            if parent.useSerifFont,
               let descriptor = UIFont.systemFont(ofSize: parent.fontSize).fontDescriptor.withDesign(.serif) {
                typingFont = UIFont(descriptor: descriptor, size: parent.fontSize)
            } else {
                typingFont = UIFont.systemFont(ofSize: parent.fontSize)
            }
            textView.typingAttributes = [
                .font: typingFont,
                .foregroundColor: UIColor(parent.theme.ink)
            ]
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


struct IPadEditorEngineToggleButton: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    let theme: IPadActiveTheme
    let compact: Bool

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                editorEngineModeRaw = isLive
                    ? LeafspanMarkdownEditorEngineMode.classicSource.rawValue
                    : LeafspanMarkdownEditorEngineMode.livePreview.rawValue
            }
        } label: {
            Image(systemName: isLive ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
                .font(.system(size: compact ? 13.5 : 15, weight: .medium))
                .foregroundStyle(isLive ? theme.accent : theme.ink)
                .frame(width: compact ? 30 : 32, height: compact ? 30 : 32)
                .background(
                    Circle().fill(compact ? theme.surface : .clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isLive
                ? String(localized: "Switch to Classic Source & Split")
                : String(localized: "Switch to Live Preview")
        )
        .accessibilityIdentifier("leafspan.markdown.engineToggle")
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
                currentNoteURL: currentNoteURL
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
