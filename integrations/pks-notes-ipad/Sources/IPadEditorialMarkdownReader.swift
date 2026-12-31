import LeafspanShared
import SwiftUI
import UIKit

struct IPadEditorialMarkdownReader: View {
    let markdown: String
    var sourceURL: URL? = nil
    var scrollToHeadingID: Binding<Int?>? = nil
    var onToggleTaskOccurrence: ((Int) -> Void)? = nil
    var onOpenLeafnote: ((LeafspanDocument, Int?) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int?) -> Void)? = nil
    var onConvertMermaidToCanvas: ((String) -> Void)? = nil
    let onExpand: (IPadExpandedRichBlock) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    struct PreparedContent {
        enum FlatItem: Identifiable {
            case block(IPadMarkdownBlock)
            case rich(LeafspanMarkdownRichBlock)

            var id: String {
                switch self {
                case .block(let block): return block.id
                case .rich(let block): return "rich-\(block.id)"
                }
            }
        }

        let source: String
        let frontmatter: LeafspanLiveFrontmatterSummary?
        let items: [FlatItem]
        let stats: IPadReadingStats
        let hasVisibleContent: Bool

        static func build(from markdown: String) -> PreparedContent {
            let split = LeafspanLiveFrontmatterSummary.split(in: markdown)
            let bodyMarkdown = split.body
            let run: () -> PreparedContent = {
                let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(bodyMarkdown)
                let segments = LeafspanMarkdownRichBlockParser.segments(in: preprocessed)
                var items: [FlatItem] = []
                items.reserveCapacity(max(16, segments.count * 4))
                var headingCounter = 0
                var taskCounter = 0
                for segment in segments {
                    switch segment {
                    case .markdown(let segmentID, let source):
                        let parsed = IPadMarkdownBlockParser.parse(
                            source,
                            baseID: String(segmentID),
                            headingCounter: &headingCounter,
                            taskCounter: &taskCounter
                        )
                        for block in parsed {
                            items.append(.block(block))
                        }
                    case .rich(let block):
                        items.append(.rich(block))
                    }
                }
                // Screen-first: pre-warm inline AttributedStrings for the first 60 blocks (~2-3 screens)
                // so opening huge Markdown documents responds immediately.
                for item in items.prefix(60) {
                    if case .block(let b) = item {
                        switch b.kind {
                        case .heading(_, let t, _), .paragraph(let t), .blockquote(let t), .callout(_, let t), .listItem(_, let t, _, _, _):
                            _ = IPadEditorialMarkdownReader.buildInlineAttributed(t)
                        case .table(let headers, let rows):
                            for header in headers {
                                _ = IPadEditorialMarkdownReader.buildInlineAttributed(header)
                            }
                            for row in rows.prefix(20) {
                                for cell in row {
                                    _ = IPadEditorialMarkdownReader.buildInlineAttributed(cell)
                                }
                            }
                        default:
                            break
                        }
                    }
                }
                return PreparedContent(
                    source: markdown,
                    frontmatter: split.summary,
                    items: items,
                    stats: IPadReadingStats.compute(from: bodyMarkdown),
                    hasVisibleContent: !items.isEmpty
                )
            }
            if bodyMarkdown.utf8.count >= 16_384 {
                return LeafspanPerfSignpost.measure(.markdownRender, label: "IPadMarkdownPrepare", operation: run).value
            }
            return run()
        }
    }

    private final class PreparedBox: NSObject {
        let content: PreparedContent
        init(_ content: PreparedContent) { self.content = content }
    }

    private static let preparedCache: NSCache<NSString, PreparedBox> = {
        let c = NSCache<NSString, PreparedBox>()
        c.countLimit = 12
        c.totalCostLimit = 8 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    private static func preparedCacheKey(for markdown: String) -> NSString {
        var hash: UInt64 = 14695981039346656037
        for byte in markdown.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(markdown.utf8.count):\(String(hash, radix: 16))" as NSString
    }

    @State private var prepared: PreparedContent?

    private var activePrepared: PreparedContent? {
        if let prepared, prepared.source == markdown {
            return prepared
        }
        let key = Self.preparedCacheKey(for: markdown)
        if let cached = Self.preparedCache.object(forKey: key), cached.content.source == markdown {
            return cached.content
        }
        if let prepared {
            return prepared
        }
        if markdown.count <= 8_000 {
            let built = PreparedContent.build(from: markdown)
            Self.preparedCache.setObject(PreparedBox(built), forKey: key, cost: max(1, markdown.utf8.count * 4))
            return built
        }
        return nil
    }

    private var readingStats: IPadReadingStats {
        activePrepared?.stats ?? IPadReadingStats(wordOrCharCount: 0, isPrimarilyCJK: false, estimatedMinutes: 1)
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(
                    alignment: .leading,
                    spacing: Self.stackBlockSpacing(
                        theme: appearance.theme,
                        bodyPointSize: appearance.readingScale.bodyPointSize
                    )
                ) {
                    if let ready = activePrepared {
                        let tags = ready.frontmatter?.tags ?? []
                        if ready.hasVisibleContent || !tags.isEmpty {
                            readingMetaHeader(frontmatterTags: tags, hasBodyContent: ready.hasVisibleContent)
                                .padding(.bottom, 6)
                        }

                        ForEach(ready.items) { item in
                            switch item {
                            case .block(let block):
                                blockView(block)
                            case .rich(let block):
                                IPadRichBlockSurface(
                                    block: block,
                                    onConvertMermaidToCanvas: onConvertMermaidToCanvas,
                                    onExpand: {
                                        onExpand(
                                            .init(
                                                kind: block.kind,
                                                source: block.source
                                            )
                                        )
                                    }
                                )
                            }
                        }
                    } else if !markdown.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.regular)
                            Spacer()
                        }
                        .padding(.vertical, 48)
                    }

                    Spacer(minLength: 56)
                }
                .frame(maxWidth: Self.resolvedMaxReadingWidth(theme: appearance.theme, readingScale: appearance.readingScale), alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.horizontal, horizontalSizeClass == .compact ? 18 : 36)
                .padding(.top, 26)
                .padding(.bottom, 44)
            }
            .background(appearance.theme.canvas)
            .task(id: markdown) {
                let snapshot = markdown
                if prepared?.source == snapshot { return }
                let key = Self.preparedCacheKey(for: snapshot)
                if let cached = Self.preparedCache.object(forKey: key), cached.content.source == snapshot {
                    prepared = cached.content
                    return
                }
                if prepared != nil {
                    try? await Task.sleep(for: .milliseconds(90))
                    guard !Task.isCancelled else { return }
                }
                let built = await Task.detached(priority: .userInitiated) {
                    PreparedContent.build(from: snapshot)
                }.value
                guard !Task.isCancelled else { return }
                Self.preparedCache.setObject(PreparedBox(built), forKey: key, cost: max(1, snapshot.utf8.count * 4))
                prepared = built
            }
            .onAppear {
                Task { @MainActor in
                    await Task.yield()
                    applyPendingHeadingScroll(using: scrollProxy)
                }
            }
            .onChange(of: scrollToHeadingID?.wrappedValue) { _, _ in
                applyPendingHeadingScroll(using: scrollProxy)
            }
            .onChange(of: prepared?.source) { _, _ in
                applyPendingHeadingScroll(using: scrollProxy)
            }
        }
    }

    private func applyPendingHeadingScroll(using scrollProxy: ScrollViewProxy) {
        guard let targetID = scrollToHeadingID?.wrappedValue,
              activePrepared != nil else {
            return
        }
        withAnimation(.easeInOut(duration: 0.28)) {
            scrollProxy.scrollTo("heading-anchor-\(targetID)", anchor: .top)
        }
        scrollToHeadingID?.wrappedValue = nil
    }

    @ViewBuilder
    private func readingMetaHeader(frontmatterTags: [String], hasBodyContent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasBodyContent {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Label {
                            Text(readingStats.formattedCount)
                                .monospacedDigit()
                        } icon: {
                            Image(systemName: "text.alignleft")
                        }

                        Circle()
                            .fill(appearance.theme.mutedInk.opacity(0.45))
                            .frame(width: 3, height: 3)

                        Label {
                            Text(readingStats.formattedMinutes)
                                .monospacedDigit()
                        } icon: {
                            Image(systemName: "clock")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(appearance.theme.surface.opacity(0.85))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )

                    Spacer(minLength: 0)
                }
            }

            if !frontmatterTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(frontmatterTags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(appearance.theme.secondaryInk)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(appearance.theme.surface.opacity(0.85))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                                )
                        }
                    }
                }
                .accessibilityIdentifier("leafspan.editorial.frontmatterTags")
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: IPadMarkdownBlock) -> some View {
        switch block.kind {
        case .heading(let level, let text, let headingIndex):
            headingBlockView(level: level, text: text, headingIndex: headingIndex)

        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(appearance.bodyFont())
                .tracking(appearance.theme.bodyLetterSpacing * appearance.readingScale.bodyPointSize)
                .foregroundStyle(appearance.theme.ink)
                .lineSpacing(appearance.readingScale.lineSpacing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .callout(let kind, let body):
            IPadCalloutCard(kind: kind, bodyText: body, attributed: inlineAttributed(body))

        case .blockquote(let text):
            blockquoteBlockView(text)

        case .codeBlock(let language, let code):
            IPadCodeBlockCard(language: language, code: code)

        case .listItem(let marker, let text, let indentLevel, let taskChecked, let taskIndex):
            listItemBlockView(
                marker: marker,
                text: text,
                indentLevel: indentLevel,
                taskChecked: taskChecked,
                taskIndex: taskIndex
            )

        case .table(let headers, let rows):
            IPadMarkdownTableCard(headers: headers, rows: rows)

        case .image(let alt, let path):
            IPadEditorialImageCard(
                alt: alt,
                path: path,
                sourceURL: sourceURL,
                workspaceRoot: workspace.root
            )

        case .leafnoteEmbed(let target, let caption, let pageAnchor):
            let pageIndex = IPadMarkdownLinkResolver.leafnotePageIndex(fromAnchor: pageAnchor)
            IPadInlineLeafnoteCard(
                target: target,
                caption: caption,
                pageAnchor: pageAnchor,
                sourceURL: sourceURL,
                onOpen: onOpenLeafnote.map { handler in { handler($0, pageIndex) } },
                onSplit: onSplitLeafnote.map { handler in { handler($0, pageIndex) } }
            )

        case .thematicBreak:
            HStack(spacing: 8) {
                Rectangle()
                    .fill(appearance.theme.horizontalRuleColor)
                    .frame(height: 1)
                Circle()
                    .fill(appearance.theme.mutedInk.opacity(0.5))
                    .frame(width: 4, height: 4)
                Rectangle()
                    .fill(appearance.theme.horizontalRuleColor)
                    .frame(height: 1)
            }
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func headingBlockView(level: Int, text: String, headingIndex: Int) -> some View {
        let isCenteredH1 = level == 1 && appearance.theme.heading1Alignment == .center
        let hasAccentBar = level == 2 && appearance.theme.heading2RuleStyle == .accentBar
        let h1Rule = level == 1 && appearance.theme.heading1RuleStyle == .underlined
        let h2Rule = level == 2 && appearance.theme.heading2RuleStyle == .underlined
        VStack(alignment: isCenteredH1 ? .center : .leading, spacing: level == 2 ? 6 : 8) {
            HStack(alignment: .center, spacing: hasAccentBar ? 10 : 0) {
                if hasAccentBar {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(appearance.theme.accent)
                        .frame(width: 3.5)
                        .padding(.vertical, 2)
                }
                let headingScale = Self.headingScale(for: level, theme: appearance.theme)
                let headingTracking = Self.headingTracking(
                    for: level,
                    theme: appearance.theme,
                    bodyPointSize: appearance.readingScale.bodyPointSize
                )
                Text(inlineAttributed(text, headingScale: headingScale, isHeading: true))
                    .font(appearance.headingFont(level: level))
                    .textCase(Self.headingTextCase(for: level, theme: appearance.theme))
                    .tracking(headingTracking)
                    .foregroundStyle(appearance.theme.headingColor)
                    .multilineTextAlignment(isCenteredH1 ? .center : .leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: isCenteredH1 ? .center : .leading)
            }
            .fixedSize(horizontal: false, vertical: true)

            if h1Rule || h2Rule {
                Rectangle()
                    .fill(appearance.theme.headingRuleColor)
                    .frame(height: 1)
                    .padding(.top, h1Rule ? 2 : 0)
            }
        }
        .padding(.top, Self.headingTopPadding(
            for: level,
            theme: appearance.theme,
            bodyPointSize: appearance.readingScale.bodyPointSize
        ))
        .id("heading-anchor-\(headingIndex)")
    }

    private func blockquoteBlockView(_ text: String) -> some View {
        HStack(alignment: .top, spacing: appearance.theme.quoteInset) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(appearance.theme.quoteBar)
                .frame(width: appearance.theme.quoteRuleWidth)

            Text(inlineAttributed(text))
                .font(appearance.theme.blockquoteItalic ? appearance.bodyFont().italic() : appearance.bodyFont())
                .tracking(appearance.theme.bodyLetterSpacing * appearance.readingScale.bodyPointSize)
                .foregroundStyle(appearance.theme.ink.opacity(appearance.theme.quoteOpacity))
                .lineSpacing(appearance.readingScale.lineSpacing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, max(12, appearance.theme.quoteInset + 2))
        .background(
            RoundedRectangle(cornerRadius: appearance.theme.blockquoteCornerRadius, style: .continuous)
                .fill(appearance.theme.blockquoteBackground)
        )
    }

    private func listItemBlockView(
        marker: String,
        text: String,
        indentLevel: Int,
        taskChecked: Bool?,
        taskIndex: Int?
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let taskChecked {
                Button {
                    if let taskIndex { onToggleTaskOccurrence?(taskIndex) }
                } label: {
                    Image(systemName: taskChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: appearance.readingScale.bodyPointSize, weight: .medium))
                        .foregroundStyle(taskChecked ? appearance.theme.accent : appearance.theme.mutedInk)
                        .frame(
                            minWidth: 36,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                            alignment: .center
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(onToggleTaskOccurrence == nil)
                .accessibilityLabel(
                    taskChecked
                        ? String(localized: "Mark task incomplete")
                        : String(localized: "Mark task complete")
                )
                .accessibilityAddTraits(taskChecked ? .isSelected : [])
                .accessibilityRemoveTraits(taskChecked ? [] : .isSelected)
            } else {
                Text(marker)
                    .font(appearance.bodyFont(weight: .semibold))
                    .foregroundStyle(appearance.theme.listMarkerColor)
                    .frame(minWidth: 16, alignment: .trailing)
            }

            Text(inlineAttributed(text))
                .font(appearance.bodyFont())
                .tracking(appearance.theme.bodyLetterSpacing * appearance.readingScale.bodyPointSize)
                .foregroundStyle(
                    taskChecked == true
                        ? appearance.theme.mutedInk
                        : appearance.theme.ink
                )
                .strikethrough(taskChecked == true, color: appearance.theme.mutedInk)
                .lineSpacing(appearance.readingScale.lineSpacing - 1)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(min(indentLevel, 4)) * 20)
        .padding(.vertical, Self.listItemVerticalPadding(theme: appearance.theme, bodyPointSize: appearance.readingScale.bodyPointSize))
    }

    static func headingScale(for level: Int, theme: IPadActiveTheme) -> CGFloat {
        switch level {
        case 1: theme.heading1Scale
        case 2: theme.heading2Scale
        case 3: theme.heading3Scale
        case 4: theme.heading4Scale
        case 5: theme.heading5Scale
        default: theme.heading6Scale
        }
    }

    static func headingTracking(for level: Int, theme: IPadActiveTheme, bodyPointSize: CGFloat) -> CGFloat {
        guard level <= 3 else { return 0 }
        return theme.headingLetterSpacing * bodyPointSize * headingScale(for: level, theme: theme)
    }

    static func headingTextCase(for level: Int, theme: IPadActiveTheme) -> Text.Case? {
        level <= 3 && theme.headingTransform == .uppercase ? .uppercase : nil
    }

    static func inlineCodeFontSize(
        bodyPointSize: CGFloat,
        headingScale: CGFloat? = nil,
        inlineCodeScale: CGFloat = 0.9
    ) -> CGFloat {
        if let headingScale {
            return max(11, (bodyPointSize * headingScale).rounded() * inlineCodeScale)
        }
        return max(10, bodyPointSize * inlineCodeScale)
    }

    static func codeBlockFontSize(
        bodyPointSize: CGFloat,
        codeBlockScale: CGFloat = 0.88
    ) -> CGFloat {
        max(11, (bodyPointSize * codeBlockScale).rounded())
    }

    static func resolvedMaxReadingWidth(
        theme: IPadActiveTheme,
        readingScale: IPadReadingScale
    ) -> CGFloat {
        IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: theme, readingScale: readingScale)
    }

    static func listItemVerticalPadding(
        theme: IPadActiveTheme,
        bodyPointSize: CGFloat
    ) -> CGFloat {
        max(0, (bodyPointSize * theme.listSpacing * 0.5).rounded())
    }

    static func stackBlockSpacing(
        theme: IPadActiveTheme,
        bodyPointSize: CGFloat
    ) -> CGFloat {
        max(8, (bodyPointSize * theme.paragraphSpacing * 0.8).rounded())
    }

    static func headingTopPadding(
        for level: Int,
        theme: IPadActiveTheme,
        bodyPointSize: CGFloat
    ) -> CGFloat {
        let factor: CGFloat = level == 2 ? 0.48 : 0.28
        let minimum: CGFloat = level == 2 ? 6 : 4
        return max(minimum, (bodyPointSize * theme.headingSpacing * factor).rounded())
    }

    private func inlineAttributed(
        _ source: String,
        headingScale: CGFloat? = nil,
        isHeading: Bool = false
    ) -> AttributedString {
        Self.buildInlineAttributed(
            source,
            accentColor: appearance.theme.accent,
            linkColor: appearance.theme.linkColor,
            linkUnderlinePolicy: appearance.theme.linkUnderlinePolicy,
            inlineCodeColor: appearance.theme.inlineCodeColor,
            codeBackgroundColor: appearance.theme.codeBackground,
            codeFontName: appearance.theme.codeFontName,
            codeFontSize: Self.inlineCodeFontSize(
                bodyPointSize: appearance.readingScale.bodyPointSize,
                headingScale: headingScale,
                inlineCodeScale: appearance.theme.inlineCodeScale
            ),
            isHeading: isHeading
        )
    }

    static func buildInlineAttributed(
        _ source: String,
        accentColor: Color? = nil,
        linkColor: Color = Color(uiColor: .link),
        linkUnderlinePolicy: IPadLinkUnderlinePolicy = .subtle,
        inlineCodeColor: Color? = nil,
        codeBackgroundColor: Color? = nil,
        codeFontName: String? = nil,
        codeFontSize: CGFloat? = nil,
        isHeading: Bool = false
    ) -> AttributedString {
        IPadEditorialInlineFormatter.buildInlineAttributed(
            source,
            accentColor: accentColor,
            linkColor: linkColor,
            linkUnderlinePolicy: linkUnderlinePolicy,
            inlineCodeColor: inlineCodeColor,
            codeBackgroundColor: codeBackgroundColor,
            codeFontName: codeFontName,
            codeFontSize: codeFontSize,
            isHeading: isHeading
        )
    }
}
