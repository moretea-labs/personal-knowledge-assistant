import LeafspanShared
import SwiftUI
import UIKit

struct IPadEditorialMarkdownReader: View {
    let markdown: String
    var sourceURL: URL? = nil
    var scrollToHeadingID: Binding<Int?>? = nil
    var onToggleTaskOccurrence: ((Int) -> Void)? = nil
    var onOpenLeafnote: ((LeafspanDocument) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument) -> Void)? = nil
    let onExpand: (IPadExpandedRichBlock) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator

    private struct PreparedContent {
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
        let items: [FlatItem]
        let stats: IPadReadingStats

        static func build(from markdown: String) -> PreparedContent {
            let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(markdown)
            let segments = LeafspanMarkdownRichBlockParser.segments(in: preprocessed)
            var items: [FlatItem] = []
            items.reserveCapacity(max(16, segments.count * 4))
            for segment in segments {
                switch segment {
                case .markdown(let segmentID, let source):
                    let parsed = IPadMarkdownBlockParser.parse(source, baseID: String(segmentID))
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
                    default:
                        break
                    }
                }
            }
            return PreparedContent(
                source: markdown,
                items: items,
                stats: IPadReadingStats.compute(from: markdown)
            )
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
                        if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            readingMetaHeader
                                .padding(.bottom, 6)
                        }

                        ForEach(ready.items) { item in
                            switch item {
                            case .block(let block):
                                blockView(block)
                            case .rich(let block):
                                IPadRichBlockSurface(
                                    block: block,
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
                .padding(.horizontal, 36)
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
                Self.preparedCache.setObject(PreparedBox(built), forKey: key)
                prepared = built
            }
            .onChange(of: scrollToHeadingID?.wrappedValue) { _, targetID in
                guard let targetID else { return }
                withAnimation(.easeInOut(duration: 0.28)) {
                    scrollProxy.scrollTo("heading-anchor-\(targetID)", anchor: .top)
                }
                scrollToHeadingID?.wrappedValue = nil
            }
        }
    }

    private var readingMetaHeader: some View {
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

    @ViewBuilder
    private func blockView(_ block: IPadMarkdownBlock) -> some View {
        switch block.kind {
        case .heading(let level, let text, let headingIndex):
            VStack(alignment: .leading, spacing: 8) {
                Text(inlineAttributed(text))
                    .font(appearance.headingFont(level: level))
                    .foregroundStyle(appearance.theme.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if level == 1 {
                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(height: 1)
                        .padding(.top, 2)
                }
            }
            .padding(.top, level == 1 ? 6 : (level == 2 ? 12 : 6))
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
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(appearance.theme.quoteBar)
                    .frame(width: 3)

                Text(inlineAttributed(text))
                    .font(appearance.bodyFont())
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .lineSpacing(appearance.readingScale.lineSpacing)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(appearance.theme.surface)
            )

        case .codeBlock(let language, let code):
            IPadCodeBlockCard(language: language, code: code)

        case .listItem(let marker, let text, let indentLevel, let taskChecked, let taskIndex):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let taskChecked {
                    Button {
                        if let taskIndex { onToggleTaskOccurrence?(taskIndex) }
                    } label: {
                        Image(systemName: taskChecked ? "checkmark.square.fill" : "square")
                            .font(.system(size: appearance.readingScale.bodyPointSize, weight: .medium))
                            .foregroundStyle(taskChecked ? appearance.theme.accent : appearance.theme.mutedInk)
                            .frame(width: 24, height: 24, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(onToggleTaskOccurrence == nil)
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

        case .table(let headers, let rows):
            IPadMarkdownTableCard(headers: headers, rows: rows)

        case .leafnoteEmbed(let target, let caption, let pageAnchor):
            IPadInlineLeafnoteCard(
                target: target,
                caption: caption,
                pageAnchor: pageAnchor,
                sourceURL: sourceURL,
                onOpen: onOpenLeafnote,
                onSplit: onSplitLeafnote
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

    private static let wikiLinkRegex = try? NSRegularExpression(pattern: "\\[\\[([^\\]\\|#]+)(?:\\|([^\\]]+))?\\]\\]")
    private static let inlineSyntaxChars = CharacterSet(charactersIn: "*_`[~\\<")

    private func inlineAttributed(_ source: String) -> AttributedString {
        Self.buildInlineAttributed(source)
    }

    private static func buildInlineAttributed(_ source: String) -> AttributedString {
        if let cached = IPadRenderMemoCache.inline(for: source) {
            return cached
        }
        if source.rangeOfCharacter(from: inlineSyntaxChars) == nil {
            let plain = AttributedString(source)
            IPadRenderMemoCache.storeInline(plain, for: source)
            return plain
        }
        let normalized = expandWikiLinks(in: source)
        let built = (try? AttributedString(
            markdown: normalized,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(source)
        IPadRenderMemoCache.storeInline(built, for: source)
        return built
    }

    private static func expandWikiLinks(in source: String) -> String {
        guard source.contains("[["), let regex = wikiLinkRegex else { return source }
        let ns = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return source }
        var result = source
        for match in matches.reversed() {
            let target = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let alias = match.range(at: 2).location != NSNotFound
                ? ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                : target
            guard !target.isEmpty,
                  let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed),
                  let swiftRange = Range(match.range, in: result) else { continue }
            result.replaceSubrange(swiftRange, with: "[\(alias)](leafspan-wikilink://\(encoded))")
        }
        return result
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        Text(header)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .frame(minWidth: 120, maxWidth: 260, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                }
                .background(appearance.theme.surface)

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(height: 0.5)

                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let value = colIndex < row.count ? row[colIndex] : ""
                            Text(value)
                                .font(.subheadline)
                                .foregroundStyle(appearance.theme.ink)
                                .frame(minWidth: 120, maxWidth: 260, alignment: .leading)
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

struct IPadReadingStats {
    let wordOrCharCount: Int
    let isPrimarilyCJK: Bool
    let estimatedMinutes: Int

    var formattedCount: String {
        if isPrimarilyCJK {
            return String(format: String(localized: "%d chars"), wordOrCharCount)
        }
        return String(format: String(localized: "%d words"), wordOrCharCount)
    }

    var formattedMinutes: String {
        String(format: String(localized: "%d min read"), max(1, estimatedMinutes))
    }

    static func compute(from markdown: String) -> IPadReadingStats {
        var cjkCount = 0
        for scalar in markdown.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v) {
                cjkCount += 1
            }
        }
        let words = markdown.split { $0.isWhitespace || $0.isNewline }.count
        if cjkCount > words {
            return IPadReadingStats(
                wordOrCharCount: cjkCount,
                isPrimarilyCJK: true,
                estimatedMinutes: max(1, Int(ceil(Double(cjkCount) / 380.0)))
            )
        }
        return IPadReadingStats(
            wordOrCharCount: words,
            isPrimarilyCJK: false,
            estimatedMinutes: max(1, Int(ceil(Double(words) / 220.0)))
        )
    }
}

struct IPadMarkdownBlock: Identifiable {
    enum Kind {
        case heading(level: Int, text: String, headingIndex: Int)
        case paragraph(String)
        case callout(kind: IPadCalloutKind, body: String)
        case blockquote(String)
        case codeBlock(language: String, code: String)
        case listItem(marker: String, text: String, indentLevel: Int, taskChecked: Bool?, taskIndex: Int?)
        case table(headers: [String], rows: [[String]])
        case leafnoteEmbed(target: String, caption: String?, pageAnchor: String?)
        case thematicBreak
    }

    let id: String
    let kind: Kind
}

enum IPadMarkdownBlockParser {
    static func parse(_ source: String, baseID: String) -> [IPadMarkdownBlock] {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [IPadMarkdownBlock] = []
        var index = 0
        var headingCounter = 0
        var taskCounter = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                blocks.append(.init(
                    id: "\(baseID)-code-\(blocks.count)",
                    kind: .codeBlock(language: language, code: codeLines.joined(separator: "\n"))
                ))
                continue
            }

            // Embedded .leafnote card: ![[Name.leafnote]] or ![Caption](./Name.leafnote)
            if let embed = parseLeafnoteEmbed(trimmed) {
                blocks.append(.init(
                    id: "\(baseID)-leafnote-\(blocks.count)",
                    kind: embed
                ))
                index += 1
                continue
            }

            // Thematic break
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.init(id: "\(baseID)-hr-\(blocks.count)", kind: .thematicBreak))
                index += 1
                continue
            }

            // Heading
            if let heading = LeafspanMarkdownParser.heading(in: trimmed) {
                blocks.append(.init(
                    id: "\(baseID)-h-\(blocks.count)",
                    kind: .heading(level: heading.level, text: heading.title, headingIndex: headingCounter)
                ))
                headingCounter += 1
                index += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let t = lines[index].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    let stripped = t.dropFirst().trimmingCharacters(in: .whitespaces)
                    quoteLines.append(stripped)
                    index += 1
                }
                if let first = quoteLines.first, let calloutKind = IPadCalloutKind.parseMarker(first) {
                    blocks.append(.init(
                        id: "\(baseID)-callout-\(blocks.count)",
                        kind: .callout(kind: calloutKind, body: Array(quoteLines.dropFirst()).joined(separator: "\n"))
                    ))
                } else {
                    blocks.append(.init(
                        id: "\(baseID)-q-\(blocks.count)",
                        kind: .blockquote(quoteLines.joined(separator: "\n"))
                    ))
                }
                continue
            }

            // Table (pipe row followed by separator row)
            if trimmed.contains("|"),
               index + 1 < lines.count,
               isTableSeparator(lines[index + 1]) {
                let headers = splitTableRow(trimmed)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !rowLine.isEmpty, rowLine.contains("|") else { break }
                    rows.append(splitTableRow(rowLine))
                    index += 1
                }
                blocks.append(.init(
                    id: "\(baseID)-tbl-\(blocks.count)",
                    kind: .table(headers: headers, rows: rows)
                ))
                continue
            }

            // List item (unordered, task, or ordered)
            if let listItem = parseListItem(line, taskCounter: &taskCounter) {
                blocks.append(.init(
                    id: "\(baseID)-li-\(blocks.count)",
                    kind: listItem
                ))
                index += 1
                continue
            }

            // Paragraph
            var paragraphLines: [String] = [line]
            index += 1
            while index < lines.count {
                let nextLine = lines[index]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || nextTrimmed.hasPrefix("```")
                    || nextTrimmed.hasPrefix("~~~")
                    || nextTrimmed.hasPrefix(">")
                    || nextTrimmed == "---"
                    || nextTrimmed == "***"
                    || LeafspanMarkdownParser.heading(in: nextTrimmed) != nil
                    || parseLeafnoteEmbed(nextTrimmed) != nil
                    || isListLine(nextLine) {
                    break
                }
                paragraphLines.append(nextLine)
                index += 1
            }
            blocks.append(.init(
                id: "\(baseID)-p-\(blocks.count)",
                kind: .paragraph(paragraphLines.joined(separator: "\n"))
            ))
        }

        return blocks
    }


    private static func parseLeafnoteEmbed(_ trimmed: String) -> IPadMarkdownBlock.Kind? {
        // Obsidian/WikiLink embed: ![[target.leafnote#page-2|Caption]]
        if trimmed.hasPrefix("![[") && trimmed.hasSuffix("]]") {
            let inner = String(trimmed.dropFirst(3).dropLast(2)).trimmingCharacters(in: .whitespaces)
            let pipeParts = inner.split(separator: "|", maxSplits: 1).map(String.init)
            let pathAndAnchor = pipeParts[0].trimmingCharacters(in: .whitespaces)
            let caption = pipeParts.count > 1 ? pipeParts[1].trimmingCharacters(in: .whitespaces) : nil
            let anchorParts = pathAndAnchor.split(separator: "#", maxSplits: 1).map(String.init)
            let target = anchorParts[0].trimmingCharacters(in: .whitespaces)
            let anchor = anchorParts.count > 1 ? anchorParts[1].trimmingCharacters(in: .whitespaces) : nil
            if target.lowercased().hasSuffix(".leafnote") {
                return .leafnoteEmbed(target: target, caption: caption, pageAnchor: anchor)
            }
        }
        // Standard Markdown image-embed syntax: ![Caption](./target.leafnote)
        if trimmed.hasPrefix("![") && trimmed.hasSuffix(")"),
           let midRange = trimmed.range(of: "](") {
            let caption = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<midRange.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let rawDest = String(trimmed[midRange.upperBound..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            let anchorParts = rawDest.split(separator: "#", maxSplits: 1).map(String.init)
            let target = anchorParts[0].trimmingCharacters(in: .whitespaces)
            let anchor = anchorParts.count > 1 ? anchorParts[1].trimmingCharacters(in: .whitespaces) : nil
            if target.lowercased().hasSuffix(".leafnote") {
                return .leafnoteEmbed(
                    target: target,
                    caption: caption.isEmpty ? nil : caption,
                    pageAnchor: anchor
                )
            }
        }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func toggleTaskOccurrence(_ targetIndex: Int, in markdown: String) -> String? {
        var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inFence = false
        var currentTask = 0
        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle(); continue }
            guard !inFence else { continue }
            let leading = lines[idx].prefix { $0 == " " || $0 == "\t" }
            let rest = String(lines[idx].dropFirst(leading.count))
            if rest.hasPrefix("- [ ] ") || rest.hasPrefix("* [ ] ") {
                if currentTask == targetIndex {
                    lines[idx] = String(leading) + "\(rest.prefix(1)) [x] " + String(rest.dropFirst(6))
                    return lines.joined(separator: "\n")
                }
                currentTask += 1
            } else if rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") || rest.hasPrefix("* [x] ") || rest.hasPrefix("* [X] ") {
                if currentTask == targetIndex {
                    lines[idx] = String(leading) + "\(rest.prefix(1)) [ ] " + String(rest.dropFirst(6))
                    return lines.joined(separator: "\n")
                }
                currentTask += 1
            }
        }
        return nil
    }

    private static func isListLine(_ line: String) -> Bool {
        var probe = 0
        return parseListItem(line, taskCounter: &probe) != nil
    }

    private static func parseListItem(_ line: String, taskCounter: inout Int) -> IPadMarkdownBlock.Kind? {
        let leadingSpaces = line.prefix { $0 == " " || $0 == "\t" }
        let indentLevel = leadingSpaces.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        let rest = String(line.dropFirst(leadingSpaces.count))

        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("* [ ] ") {
            let idx = taskCounter; taskCounter += 1
            return .listItem(marker: "", text: String(rest.dropFirst(6)), indentLevel: indentLevel, taskChecked: false, taskIndex: idx)
        }
        if rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") || rest.hasPrefix("* [x] ") || rest.hasPrefix("* [X] ") {
            let idx = taskCounter; taskCounter += 1
            return .listItem(marker: "", text: String(rest.dropFirst(6)), indentLevel: indentLevel, taskChecked: true, taskIndex: idx)
        }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            return .listItem(marker: "•", text: String(rest.dropFirst(2)), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
        }

        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty {
            let afterDigits = rest.dropFirst(digits.count)
            if afterDigits.hasPrefix(". ") {
                return .listItem(marker: "\(digits).", text: String(afterDigits.dropFirst(2)), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
            }
        }
        return nil
    }
}


enum IPadCalloutKind {
    case note, tip, important, warning, caution

    var title: String {
        switch self {
        case .note: String(localized: "Note")
        case .tip: String(localized: "Tip")
        case .important: String(localized: "Important")
        case .warning: String(localized: "Warning")
        case .caution: String(localized: "Caution")
        }
    }

    var symbolName: String {
        switch self {
        case .note: "info.circle.fill"
        case .tip: "lightbulb.fill"
        case .important: "sparkles"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "flame.fill"
        }
    }

    func tint(theme: IPadActiveTheme) -> Color {
        switch self {
        case .note: return theme.accent
        case .tip: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.44, green: 0.80, blue: 0.64, alpha: 1) : UIColor(red: 0.14, green: 0.54, blue: 0.39, alpha: 1) })
        case .important: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.72, green: 0.58, blue: 0.94, alpha: 1) : UIColor(red: 0.44, green: 0.28, blue: 0.74, alpha: 1) })
        case .warning: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.92, green: 0.70, blue: 0.34, alpha: 1) : UIColor(red: 0.72, green: 0.47, blue: 0.10, alpha: 1) })
        case .caution: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.93, green: 0.48, blue: 0.46, alpha: 1) : UIColor(red: 0.76, green: 0.24, blue: 0.22, alpha: 1) })
        }
    }

    static func parseMarker(_ firstLine: String) -> IPadCalloutKind? {
        let u = firstLine.trimmingCharacters(in: .whitespaces).uppercased()
        if u.hasPrefix("[!NOTE]") { return .note }
        if u.hasPrefix("[!TIP]") { return .tip }
        if u.hasPrefix("[!IMPORTANT]") { return .important }
        if u.hasPrefix("[!WARNING]") { return .warning }
        if u.hasPrefix("[!CAUTION]") { return .caution }
        return nil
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

private enum IPadCodeSyntaxHighlighter {
    private static let keywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "protocol", "extension",
        "import", "return", "if", "else", "guard", "switch", "case", "default",
        "for", "while", "in", "break", "continue", "async", "await", "throws",
        "try", "catch", "private", "public", "static", "final", "self", "nil",
        "true", "false", "init", "def", "from", "as", "with", "None", "True",
        "False", "const", "function", "export", "interface", "type", "new", "null",
    ]

    @MainActor
    static func highlight(_ code: String, language: String, theme: IPadActiveTheme) -> AttributedString {
        let cacheKey = "\(theme.rawValue)|\(language.lowercased())|\(code.hashValue)|\(code.count)"
        if let cached = IPadRenderMemoCache.code(for: cacheKey) {
            return cached
        }
        var result = AttributedString(code)
        result.foregroundColor = theme.ink
        guard code.count <= 12_000 else { return result }
        let stringColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.54, green: 0.82, blue: 0.56, alpha: 1) : UIColor(red: 0.16, green: 0.50, blue: 0.25, alpha: 1) })
        let numberColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.88, green: 0.68, blue: 0.42, alpha: 1) : UIColor(red: 0.68, green: 0.38, blue: 0.10, alpha: 1) })
        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)

        apply("\\b\\d+(?:\\.\\d+)?\\b", in: code, full: full, to: &result, color: numberColor)
        if let wr = try? NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b") {
            for m in wr.matches(in: code, range: full) where keywords.contains(ns.substring(with: m.range)) {
                if let r = Range(m.range, in: code),
                   let l = AttributedString.Index(r.lowerBound, within: result),
                   let u = AttributedString.Index(r.upperBound, within: result) {
                    result[l..<u].foregroundColor = theme.accent
                }
            }
        }
        apply("\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'", in: code, full: full, to: &result, color: stringColor)
        let hashLangs: Set<String> = ["py", "python", "sh", "bash", "zsh", "yaml", "yml", "toml", "ruby"]
        apply(hashLangs.contains(language.lowercased()) ? "#[^\\n]*" : "//[^\\n]*", in: code, full: full, to: &result, color: theme.mutedInk)
        IPadRenderMemoCache.storeCode(result, for: cacheKey)
        return result
    }

    private static func apply(_ pattern: String, in source: String, full: NSRange, to attributed: inout AttributedString, color: Color) {
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return }
        for m in rx.matches(in: source, range: full) {
            if let r = Range(m.range, in: source),
               let l = AttributedString.Index(r.lowerBound, within: attributed),
               let u = AttributedString.Index(r.upperBound, within: attributed) {
                attributed[l..<u].foregroundColor = color
            }
        }
    }
}


@MainActor
private enum IPadRenderMemoCache {
    private static let lock = NSLock()
    private static var inlineStore: [String: AttributedString] = [:]
    private static var codeStore: [String: AttributedString] = [:]

    static func inline(for key: String) -> AttributedString? {
        lock.lock()
        defer { lock.unlock() }
        return inlineStore[key]
    }

    static func storeInline(_ value: AttributedString, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if inlineStore.count >= 512 {
            inlineStore.removeAll(keepingCapacity: true)
        }
        inlineStore[key] = value
    }

    static func code(for key: String) -> AttributedString? {
        lock.lock()
        defer { lock.unlock() }
        return codeStore[key]
    }

    static func storeCode(_ value: AttributedString, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if codeStore.count >= 256 {
            codeStore.removeAll(keepingCapacity: true)
        }
        codeStore[key] = value
    }
}


private struct IPadInlineLeafnoteCard: View {
    let target: String
    let caption: String?
    let pageAnchor: String?
    let sourceURL: URL?
    let onOpen: ((LeafspanDocument) -> Void)?
    let onSplit: ((LeafspanDocument) -> Void)?

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @State private var previewImage: UIImage?
    @State private var refreshRevision = 0

    private var resolvedDocument: LeafspanDocument? {
        workspace.resolveLeafnoteDocument(target: target, relativeTo: sourceURL)
    }

    private var displayTitle: String {
        if let caption, !caption.isEmpty { return caption }
        if let doc = resolvedDocument { return doc.name }
        return URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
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
                    }
                } else {
                    Button {
                        Task {
                            let baseTitle = URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
                            let parentDir = sourceURL?.deletingLastPathComponent()
                            if let created = await workspace.createNewHandwrittenNote(
                                title: baseTitle,
                                canvasMode: .infinite,
                                paperPreset: .infinite,
                                orientation: .landscape,
                                starterTemplate: .flowchart,
                                inDirectory: parentDir,
                                selectImmediately: onSplit == nil
                            ) {
                                if let onSplit {
                                    onSplit(created)
                                } else {
                                    onOpen?(created)
                                }
                            }
                        }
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

            let activePreview = previewImage ?? resolvedDocument.flatMap { IPadShelfThumbnailCache.shared.cachedImage(for: $0.url) }
            Group {
                if let activePreview {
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
                }
                if let onOpen {
                    Button { onOpen(doc) } label: {
                        Label(String(localized: "Open"), systemImage: "arrow.up.right.square")
                    }
                }
                Button {
                    UIPasteboard.general.string = "![[\(doc.url.lastPathComponent)]]"
                } label: {
                    Label(String(localized: "Copy Markdown Embed"), systemImage: "link")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanThumbnailDidInvalidate)) { note in
            if let path = note.object as? String,
               path == resolvedDocument?.url.standardizedFileURL.path {
                refreshRevision &+= 1
            }
        }
        .task(id: "\(resolvedDocument?.url.standardizedFileURL.path ?? "")#\(refreshRevision)") {
            guard let doc = resolvedDocument else { return }
            if let cached = IPadShelfThumbnailCache.shared.cachedImage(for: doc.url) {
                previewImage = cached
            } else {
                let loaded = await IPadShelfThumbnailCache.shared.loadThumbnail(for: doc)
                if !Task.isCancelled {
                    previewImage = loaded
                }
            }
        }
    }
}
