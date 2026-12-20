import AppKit
import LeafspanShared
import SwiftUI

struct LiveMarkdownJumpRequest: Equatable {
    let utf16Offset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
}

struct LiveMarkdownSegmentFocus: Equatable {
    let stableID: String
    let localOffset: Int
    var length: Int = 0
    var claimFocus: Bool = true
    let sequence: UInt64
}

enum LiveMarkdownCoordinatorSupport {
    static func makeLiveTheme(_ theme: NotesTheme, fontSize: CGFloat, lineSpacing: CGFloat) -> LeafspanLiveMarkdownTheme {
        let ink = NSColor(theme.ink)
        let link = NSColor(theme.linkColor)
        return LeafspanLiveMarkdownTheme(
            bodyFontSize: fontSize,
            lineSpacing: lineSpacing,
            useSerifFont: theme.typography.design == .serif,
            inkColor: ink,
            mutedInkColor: ink.withAlphaComponent(0.58),
            syntaxRevealColor: ink.withAlphaComponent(0.38),
            accentColor: link,
            linkColor: link,
            codeBackgroundColor: NSColor(theme.codeBackground),
            codeTextColor: ink,
            highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
        )
    }

    static func applyTypingAttributes(
        to textView: LiveMarkdownNSTextView,
        storage: NSTextStorage,
        savedSelection: NSRange,
        theme: NotesTheme,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) {
        let fallbackFont: NSFont
        if theme.typography.design == .serif,
           let descriptor = NSFont.systemFont(ofSize: fontSize).fontDescriptor.withDesign(.serif),
           let serifFont = NSFont(descriptor: descriptor, size: fontSize) {
            fallbackFont = serifFont
        } else {
            fallbackFont = NSFont.systemFont(ofSize: fontSize)
        }
        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = lineSpacing
        baseParagraph.paragraphSpacing = max(4, lineSpacing * 0.65)
        var resolvedTyping: [NSAttributedString.Key: Any] = [
            .font: fallbackFont,
            .foregroundColor: NSColor(theme.ink),
            .paragraphStyle: baseParagraph
        ]
        if storage.length > 0 {
            let sampleIndex = savedSelection.location > 0 ? min(savedSelection.location - 1, storage.length - 1) : 0
            let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
            if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 { resolvedTyping[.font] = sampledFont }
            if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear { resolvedTyping[.foregroundColor] = sampledColor }
            if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
               sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                resolvedTyping[.paragraphStyle] = sampledParagraph
            }
        }
        textView.typingAttributes = resolvedTyping
    }
}

enum LiveMarkdownFindMatcher {
    static func matchRanges(for query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let ns = text as NSString
        let totalLength = ns.length
        var results: [NSRange] = []
        var searchLocation = 0
        while searchLocation < totalLength {
            let remaining = NSRange(location: searchLocation, length: totalLength - searchLocation)
            let found = ns.range(of: query, options: [.caseInsensitive], range: remaining)
            if found.location == NSNotFound || found.length == 0 {
                break
            }
            results.append(found)
            searchLocation = NSMaxRange(found)
        }
        return results
    }
}

struct LiveMarkdownFindBar: View {
    @Binding var query: String
    let matchCount: Int
    let currentIndex: Int
    let theme: NotesTheme
    let isChinese: Bool
    let focusTrigger: UInt64
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onDismiss: () -> Void

    @FocusState private var fieldFocused: Bool

    private var counterLabel: String {
        guard !query.isEmpty else { return "" }
        if matchCount == 0 { return "0 / 0" }
        return "\(min(currentIndex + 1, matchCount)) / \(matchCount)"
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.ink.opacity(0.55))
                TextField(
                    isChinese ? "在当前笔记中查找…" : "Find in note…",
                    text: $query
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.ink)
                .focused($fieldFocused)
                .onSubmit { onNext() }
                .onExitCommand { onDismiss() }
                .accessibilityIdentifier("live-markdown-find-input")

                if !counterLabel.isEmpty {
                    Text(counterLabel)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(matchCount == 0 ? Color.red.opacity(0.8) : theme.ink.opacity(0.55))
                        .accessibilityIdentifier("live-markdown-find-counter")
                }

                if !query.isEmpty {
                    Button {
                        query = ""
                        fieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.ink.opacity(0.42))
                    }
                    .buttonStyle(.plain)
                    .help(isChinese ? "清空" : "Clear")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(theme.codeBackground.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(theme.ink.opacity(fieldFocused ? 0.25 : 0.12), lineWidth: 1)
            )

            HStack(spacing: 2) {
                Button(action: onPrevious) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(matchCount == 0)
                .help(isChinese ? "上一个匹配" : "Previous Match")
                .accessibilityLabel(isChinese ? "上一个匹配" : "Previous Match")

                Button(action: onNext) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(matchCount == 0)
                .help(isChinese ? "下一个匹配" : "Next Match")
                .accessibilityLabel(isChinese ? "下一个匹配" : "Next Match")
            }

            Button(isChinese ? "完成" : "Done", action: onDismiss)
                .buttonStyle(.borderless)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.linkColor)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("live-markdown-find-done")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
        }
        .padding(.bottom, 6)
        .onAppear {
            DispatchQueue.main.async { fieldFocused = true }
        }
        .onChange(of: focusTrigger) { _, _ in
            DispatchQueue.main.async { fieldFocused = true }
        }
    }
}

struct LiveMarkdownTagCapsuleBar: View {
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
    var onFocusDidBegin: (() -> Void)? = nil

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
                findRequestSequence: findRequestSequence,
                onFocusDidBegin: onFocusDidBegin
            )
        } else {
            TextEditor(text: $text)
                .focused($editorFocused)
                .onChange(of: editorFocused) { _, focused in
                    if focused { onFocusDidBegin?() }
                }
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

struct WorkspaceSearchDebounceModifier: ViewModifier {
    let query: String
    @Binding var sidebarTab: SidebarTab
    let model: NotesModel

    func body(content: Content) -> some View {
        content.task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                if !model.hits.isEmpty || model.searching || model.searchFailed { model.search() }
                return
            }
            if sidebarTab != .search { sidebarTab = .search }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            model.search()
        }
    }
}
