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
                LazyVStack(alignment: .leading, spacing: 18) {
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
                .frame(maxWidth: appearance.readingScale.maxReadingWidth, alignment: .leading)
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
            let hasAccentBar = level == 2 && appearance.theme.heading2RuleStyle == .accentBar
            VStack(alignment: .leading, spacing: level == 2 ? 6 : 8) {
                HStack(alignment: .center, spacing: hasAccentBar ? 10 : 0) {
                    if hasAccentBar {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(appearance.theme.accent)
                            .frame(width: 3.5)
                            .padding(.vertical, 2)
                    }
                    Text(inlineAttributed(text))
                        .font(appearance.headingFont(level: level))
                        .foregroundStyle(appearance.theme.headingColor)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if level == 1 {
                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(height: 1)
                        .padding(.top, 2)
                } else if level == 2 && appearance.theme.heading2RuleStyle == .underlined {
                    Rectangle()
                        .fill(appearance.theme.headingColor.opacity(0.18))
                        .frame(height: 1)
                }
            }
            .padding(.top, level == 1 ? 8 : (level == 2 ? 14 : 8))
            .id("heading-anchor-\(headingIndex)")

        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(appearance.bodyFont())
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
                    .fill(appearance.theme.hairline)
                    .frame(height: 1)
                Circle()
                    .fill(appearance.theme.mutedInk.opacity(0.5))
                    .frame(width: 4, height: 4)
                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(height: 1)
            }
            .padding(.vertical, 10)
        }
    }

    private func blockquoteBlockView(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(appearance.theme.quoteBar)
                .frame(width: 3)

            Text(inlineAttributed(text))
                .font(appearance.theme.blockquoteItalic ? appearance.bodyFont().italic() : appearance.bodyFont())
                .foregroundStyle(appearance.theme.secondaryInk)
                .lineSpacing(appearance.readingScale.lineSpacing)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                    .foregroundStyle(appearance.theme.accent.opacity(0.85))
                    .frame(minWidth: 16, alignment: .trailing)
            }

            Text(inlineAttributed(text))
                .font(appearance.bodyFont())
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
    }

    private func inlineAttributed(_ source: String) -> AttributedString {
        Self.buildInlineAttributed(source, accentColor: appearance.theme.accent)
    }

    static func buildInlineAttributed(_ source: String, accentColor: Color? = nil) -> AttributedString {
        IPadEditorialInlineFormatter.buildInlineAttributed(source, accentColor: accentColor)
    }
}

private struct IPadCodeBlockCard: View {
    let language: String
    let code: String

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "TEXT" : language.uppercased())
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(appearance.theme.canvas.opacity(0.65))
                    )

                Spacer(minLength: 8)

                Button {
                    platform.copyText(code)
                    withAnimation(.easeInOut(duration: 0.16)) {
                        copied = true
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.easeInOut(duration: 0.16)) {
                            copied = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? String(localized: "Copied") : String(localized: "Copy"))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(copied ? appearance.theme.accent : appearance.theme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(appearance.theme.hairline.opacity(0.45))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(IPadCodeSyntaxHighlighter.highlight(code, language: language, theme: appearance.theme))
                    .font(.system(size: max(13, appearance.readingScale.bodyPointSize - 2.5), design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(appearance.theme.codeBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct IPadMarkdownTableCard: View {
    let headers: [String]
    let rows: [[String]]

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        Text(IPadEditorialMarkdownReader.buildInlineAttributed(header, accentColor: appearance.theme.accent))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .textSelection(.enabled)
                            .frame(minWidth: 96, maxWidth: 260, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                }
                .background(appearance.theme.surface)

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider()
                        .overlay(appearance.theme.hairline)
                        .gridCellUnsizedAxes(.horizontal)

                    GridRow {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let value = colIndex < row.count ? row[colIndex] : ""
                            Text(IPadEditorialMarkdownReader.buildInlineAttributed(value, accentColor: appearance.theme.accent))
                                .font(.subheadline)
                                .foregroundStyle(appearance.theme.ink)
                                .textSelection(.enabled)
                                .frame(minWidth: 96, maxWidth: 260, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                        }
                    }
                    .background(rowIndex.isMultiple(of: 2) ? Color.clear : appearance.theme.surface.opacity(0.45))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}


private struct IPadCalloutCard: View {
    let kind: IPadCalloutKind
    let bodyText: String
    let attributed: AttributedString
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let tint = kind.tint(theme: appearance.theme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: kind.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(kind.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
            }
            if !bodyText.isEmpty {
                Text(attributed)
                    .font(appearance.bodyFont())
                    .foregroundStyle(appearance.theme.ink)
                    .lineSpacing(appearance.readingScale.lineSpacing - 1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.08)))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tint.opacity(0.85))
                .frame(width: 3.5)
                .padding(.vertical, 8)
                .padding(.leading, 4)
        }
    }
}


struct IPadInlineLeafnoteCard: View {
    let target: String
    let caption: String?
    let pageAnchor: String?
    let sourceURL: URL?
    let onOpen: ((LeafspanDocument) -> Void)?
    let onSplit: ((LeafspanDocument) -> Void)?

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var previewImage: UIImage?
    @State private var refreshRevision = 0

    private var resolvedDocument: LeafspanDocument? {
        workspace.resolveLeafnoteDocument(target: target, relativeTo: sourceURL)
    }

    private var isContentProtected: Bool {
        resolvedDocument.map { appLock.isNoteContentProtected($0.url) } ?? false
    }

    private var displayTitle: String {
        if let caption, !caption.isEmpty { return caption }
        if let doc = resolvedDocument { return doc.name }
        return LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(target, strippingExtension: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(appearance.theme.selectionFill)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)

                    if let pageAnchor, !pageAnchor.isEmpty {
                        Text(pageAnchor)
                            .font(.caption2)
                            .foregroundStyle(appearance.theme.mutedInk)
                    }
                }

                Spacer(minLength: 8)

                if let doc = resolvedDocument {
                    if let onSplit {
                        Button {
                            onSplit(doc)
                        } label: {
                            Label(String(localized: "Split Edit"), systemImage: "rectangle.split.2x1")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule(style: .continuous).fill(appearance.theme.canvas))
                                .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.editorial.sketchCard.split")
                    }

                    if let onOpen {
                        Button {
                            onOpen(doc)
                        } label: {
                            Text(String(localized: "Open"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.editorial.sketchCard.open")
                    }
                } else {
                    Button {
                        IPadMarkdownPreviewActionRouter.createLinkedSketchFromEmbed(
                            target: target,
                            sourceURL: sourceURL,
                            workspace: workspace,
                            appLock: appLock,
                            onOpen: onOpen,
                            onSplit: onSplit
                        )
                    } label: {
                        Label(String(localized: "Create Sketch"), systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle()
                .fill(appearance.theme.hairline)
                .frame(height: 0.5)

            let activePreview = isContentProtected
                ? nil
                : (previewImage ?? resolvedDocument.flatMap { IPadShelfThumbnailCache.shared.cachedImage(for: $0.url) })
            Group {
                if isContentProtected {
                    IPadLockedEmbedPlaceholder(
                        iconSize: 20,
                        minHeight: 96,
                        accessibilityID: "leafspan.editorial.sketchCard.locked"
                    )
                    .background(appearance.theme.canvas.opacity(0.65))
                } else if let activePreview {
                    Image(uiImage: activePreview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 280)
                        .padding(12)
                        .background(appearance.theme.canvas)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(appearance.theme.mutedInk)
                        Text(resolvedDocument != nil
                             ? String(localized: "Handwritten Note")
                             : target)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, minHeight: 88)
                    .background(appearance.theme.canvas.opacity(0.65))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if let doc = resolvedDocument {
                    onOpen?(doc)
                }
            }
            .accessibilityAddTraits(.isButton)
        }
        .background(appearance.theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
        )
        .hoverEffect(.highlight)
        .contextMenu {
            if let doc = resolvedDocument {
                if let onSplit {
                    Button { onSplit(doc) } label: {
                        Label(String(localized: "Split Edit"), systemImage: "rectangle.split.2x1")
                    }
                    .accessibilityIdentifier("leafspan.editorial.sketchCard.context.split")
                }
                if let onOpen {
                    Button { onOpen(doc) } label: {
                        Label(String(localized: "Open"), systemImage: "arrow.up.right.square")
                    }
                    .accessibilityIdentifier("leafspan.editorial.sketchCard.context.open")
                }
                Button {
                    UIPasteboard.general.string = "![[\(doc.url.lastPathComponent)]]"
                } label: {
                    Label(String(localized: "Copy Markdown Embed"), systemImage: "link")
                }
                .accessibilityIdentifier("leafspan.editorial.sketchCard.context.copyEmbed")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanThumbnailDidInvalidate)) { note in
            if let path = note.object as? String,
               path == resolvedDocument?.url.standardizedFileURL.path {
                refreshRevision &+= 1
            }
        }
        .task(id: "\(resolvedDocument?.url.standardizedFileURL.path ?? "")#\(refreshRevision)#\(isContentProtected)") {
            guard let doc = resolvedDocument, !isContentProtected else {
                previewImage = nil
                return
            }
            if let cached = IPadShelfThumbnailCache.shared.cachedImage(for: doc.url) {
                previewImage = cached
            } else {
                let loaded = await IPadShelfThumbnailCache.shared.loadThumbnail(for: doc)
                if !Task.isCancelled && !appLock.isNoteContentProtected(doc.url) {
                    previewImage = loaded
                }
            }
        }
    }
}
