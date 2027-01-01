import AppKit
import LeafspanShared
import SwiftUI

enum MacLiveDocumentSegment: Identifiable, Equatable {
    case text(id: String, range: NSRange, content: String)
    case rich(LeafspanLiveRichBlock)

    var id: String {
        switch self {
        case .text(let id, _, _): return id
        case .rich(let block): return block.id
        }
    }

    /// Stable identity for SwiftUI `ForEach` so ordinary typing does not tear down
    /// mounted `NSTextView` or `WKWebView` instances.
    static func stableID(for segment: MacLiveDocumentSegment, ordinal: Int) -> String {
        switch segment {
        case .text:
            return "mac-text-seg-\(ordinal)"
        case .rich(let block):
            let kindTag: String = switch block.kind {
            case .image: "image"
            case .leafnoteEmbed: "leafnote"
            case .math: "math"
            case .mermaid: "mermaid"
            case .table: "table"
            }
            return "mac-rich-\(kindTag)-\(ordinal)"
        }
    }

    static func split(text: String, richBlocks: [LeafspanLiveRichBlock]) -> [MacLiveDocumentSegment] {
        let ns = text as NSString
        let totalLength = ns.length
        guard !richBlocks.isEmpty else {
            return totalLength > 0
                ? [.text(id: "mac-text-seg-0", range: NSRange(location: 0, length: totalLength), content: text)]
                : []
        }

        let sorted = richBlocks
            .filter { $0.range.location >= 0 && NSMaxRange($0.range) <= totalLength && $0.range.length > 0 }
            .sorted { $0.range.location < $1.range.location }

        var segments: [MacLiveDocumentSegment] = []
        var cursor = 0
        var textOrdinal = 0

        for block in sorted {
            guard block.range.location >= cursor else { continue }
            if block.range.location > cursor {
                let textRange = NSRange(location: cursor, length: block.range.location - cursor)
                let slice = ns.substring(with: textRange)
                segments.append(.text(id: "mac-text-seg-\(textOrdinal)", range: textRange, content: slice))
                textOrdinal += 1
            }
            segments.append(.rich(block))
            cursor = NSMaxRange(block.range)
        }

        if cursor < totalLength {
            let tailRange = NSRange(location: cursor, length: totalLength - cursor)
            let slice = ns.substring(with: tailRange)
            segments.append(.text(id: "mac-text-seg-\(textOrdinal)", range: tailRange, content: slice))
        }

        return segments
    }

    /// Resolves a document UTF-16 offset to the owning segment's stable SwiftUI ID
    /// and local UTF-16 offset (non-nil for `.text` segments).
    static func targetSegment(
        forUTF16Offset offset: Int,
        in segments: [MacLiveDocumentSegment]
    ) -> (stableID: String, localOffset: Int?)? {
        guard !segments.isEmpty else { return nil }
        let clamped = max(0, offset)
        var fallback: (stableID: String, localOffset: Int?)?

        for (ordinal, segment) in segments.enumerated() {
            let sid = stableID(for: segment, ordinal: ordinal)
            switch segment {
            case .text(_, let range, _):
                if clamped >= range.location && clamped <= NSMaxRange(range) {
                    return (sid, clamped - range.location)
                }
                if clamped >= range.location {
                    fallback = (sid, range.length)
                }
            case .rich(let block):
                if clamped >= block.range.location && clamped < NSMaxRange(block.range) {
                    return (sid, nil)
                }
                if clamped >= block.range.location {
                    fallback = (sid, nil)
                }
            }
        }

        if let fallback { return fallback }
        let firstID = stableID(for: segments[0], ordinal: 0)
        if case .text = segments[0] {
            return (firstID, 0)
        }
        return (firstID, nil)
    }
}

/// Renders a rich Markdown block (Mermaid diagram, GFM table, LaTeX math, inline image,
/// or embedded `.leafnote` whiteboard) inline at its exact document position, with
/// one-click toggling back to raw Markdown source editing.
struct MacLiveInlineRichBlockCard: View {
    let block: LeafspanLiveRichBlock
    let rawSource: String
    let isEditingSource: Bool
    var isFindHighlighted: Bool = false
    let theme: NotesTheme
    let isChinese: Bool
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let onToggleEditSource: () -> Void
    let onUpdateSource: (String) -> Void
    let onEditTable: (LeafspanLiveMarkdownTable) -> Void
    var onDuplicateBlock: (() -> Void)? = nil

    @Environment(\.notesLanguage) private var language
    @State private var draftSource: String = ""
    @State private var isCollapsed: Bool = false
    @FocusState private var isSourceEditorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(titleForKind(block.kind), systemImage: iconForKind(block.kind))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.ink.opacity(0.65))
                    .lineLimit(1)

                if isCollapsed && !isEditingSource {
                    Text(LeafspanLiveRichBlockActions.collapsedSummary(for: block.kind, rawSource: rawSource))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.ink.opacity(0.50))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 8)

                MacLiveRichBlockActionButtons(
                    rawSource: rawSource,
                    isEditingSource: isEditingSource,
                    isCollapsed: $isCollapsed,
                    theme: theme,
                    language: language,
                    onDuplicate: onDuplicateBlock
                )

                if !isEditingSource {
                    LiveRichBlockExpandButton(kind: block.kind, rawSource: rawSource, currentNoteURL: currentNoteURL, workspaceRoot: workspaceRoot, theme: theme, isChinese: isChinese)
                }

                if !isEditingSource, case .table(let table) = block.kind {
                    Button {
                        onEditTable(table)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tablecells.badge.ellipsis")
                                .font(.system(size: 11, weight: .medium))
                            Text(MacLiveRichBlockCopy.editTable(language))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(theme.linkColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(theme.linkColor.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.liveRichBlock.editTable")
                }

                if isEditingSource {
                    Button {
                        draftSource = rawSource
                        onToggleEditSource()
                    } label: {
                        Text(MacLiveRichBlockCopy.cancel(language))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.65))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.75)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(isSourceEditorFocused ? KeyboardShortcut(.escape, modifiers: []) : nil)
                    .accessibilityIdentifier("leafspan.liveRichBlock.cancelSource")
                }

                Button {
                    if isEditingSource {
                        if draftSource != rawSource {
                            onUpdateSource(draftSource)
                        } else {
                            onToggleEditSource()
                        }
                    } else {
                        draftSource = rawSource
                        onToggleEditSource()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isEditingSource ? "checkmark.circle.fill" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isEditingSource
                             ? MacLiveRichBlockCopy.done(language)
                             : MacLiveRichBlockCopy.source(language))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(isEditingSource ? theme.linkColor : theme.ink.opacity(0.65))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut((isEditingSource && isSourceEditorFocused) ? KeyboardShortcut(.return, modifiers: [.command]) : nil)
                .accessibilityIdentifier("leafspan.liveRichBlock.toggleSource")
            }
            .opacity(isEditingSource || isAlwaysVisibleHeader ? 1 : 0.84)

            if isEditingSource {
                TextEditor(text: $draftSource)
                .focused($isSourceEditorFocused)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(theme.ink)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 96, maxHeight: 260)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.codeBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.linkColor.opacity(0.38), lineWidth: 1)
                )
            } else if !isCollapsed {
                renderedContent
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isEditingSource
                        ? theme.linkColor.opacity(0.45)
                        : (isFindHighlighted ? theme.linkColor.opacity(0.75) : theme.ink.opacity(0.09)),
                    lineWidth: (isEditingSource || isFindHighlighted) ? 1.5 : 0.75
                )
        )
        .onAppear {
            draftSource = rawSource
        }
        .onChange(of: isEditingSource) { _, editing in
            if editing {
                draftSource = rawSource
            }
        }
        .onChange(of: rawSource) { _, updated in
            if !isEditingSource {
                draftSource = updated
            }
        }
        .onChange(of: currentNoteURL) { _, _ in
            draftSource = rawSource
        }
    }

    private var isAlwaysVisibleHeader: Bool {
        if case .table = block.kind { return true }
        return false
    }

    @ViewBuilder
    private var renderedContent: some View {
        switch block.kind {
        case .image(let alt, let path):
            LiveImageThumbnailView(
                alt: alt,
                path: path,
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                theme: theme
            )
            .frame(maxWidth: .infinity, maxHeight: 380)
        case .leafnoteEmbed(let path, let pageIndex, _):
            if let currentNoteURL, let workspaceRoot,
               let localURL = LocalMarkdownImageProvider.resolveLocalPath(path, from: currentNoteURL, in: workspaceRoot) {
                LocalLeafnoteEmbedPreview(file: localURL, pageIndex: pageIndex)
                    .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 320)
                    .clipped()
            } else {
                Label(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, systemImage: "pencil.and.scribble")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
        case .math(let source):
            LeafspanRichWebBlockView(
                kind: .math,
                source: source,
                theme: theme
            )
            .frame(maxWidth: .infinity)
        case .mermaid(let source):
            LeafspanDiagramSurface(
                source: source,
                theme: theme
            )
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .table(let table):
            MacLiveInlineTableView(table: table, theme: theme)
                .equatable()
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func titleForKind(_ kind: LeafspanLiveRichBlockKind) -> String {
        switch kind {
        case .image(let alt, let path):
            if !alt.isEmpty { return alt }
            let decoded = path.removingPercentEncoding ?? path
            return URL(fileURLWithPath: decoded).lastPathComponent
        case .leafnoteEmbed(let path, let pageIndex, let caption):
            let base = caption.isEmpty ? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent : caption
            return pageIndex > 0 ? "\(base) · P\(pageIndex + 1)" : base
        case .math:
            return "LaTeX"
        case .mermaid:
            return "Mermaid"
        case .table:
            return MacLiveRichBlockCopy.tableLabel(language)
        }
    }

    private func iconForKind(_ kind: LeafspanLiveRichBlockKind) -> String {
        switch kind {
        case .image: "photo"
        case .leafnoteEmbed: "pencil.and.scribble"
        case .math: "function"
        case .mermaid: "point.3.connected.trianglepath.dotted"
        case .table: "tablecells"
        }
    }
}

enum MacLiveInlineTableFormatter {
    private final class CellCacheBox: NSObject {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }

    private static let cellCache: NSCache<NSString, CellCacheBox> = {
        let cache = NSCache<NSString, CellCacheBox>()
        cache.countLimit = 512
        return cache
    }()

    private static func hasInlineMarkdownSyntax(_ text: String) -> Bool {
        for byte in text.utf8 {
            switch byte {
            case 42, 95, 96, 126, 91, 93, 60, 92, 58, 61: // * _ ` ~ [ ] < \ : =
                return true
            default:
                break
            }
        }
        return false
    }

    /// Renders inline Markdown (`**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `[link](url)`) inside GFM table cells.
    /// Plain cells without syntax triggers bypass Foundation's Markdown parser in O(1); rich cells are bounded-cached.
    static func attributedCell(_ raw: String, isHeader: Bool, theme: NotesTheme) -> AttributedString {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AttributedString("") }
        if !hasInlineMarkdownSyntax(trimmed) {
            return AttributedString(trimmed)
        }
        let cacheKey = "\(NotesThemeInlineStyling.cacheKey(for: theme))|\(isHeader ? "h" : "b")|\(trimmed)" as NSString
        if let cached = cellCache.object(forKey: cacheKey) {
            return cached.attributed
        }
        let normalized = MarkdownPreviewLinkRenderer.normalizeLinkDestinations(in: trimmed)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        var result = (try? AttributedString(markdown: normalized, options: options))
            ?? AttributedString(LeafspanLiveMarkdownTable.displayCellText(trimmed))
        MarkdownPreviewLinkRenderer.applyLinkStyles(
            to: &result,
            theme: theme,
            codeFontSize: 12,
            isHeader: isHeader
        )
        cellCache.setObject(CellCacheBox(result), forKey: cacheKey)
        return result
    }

    /// Computes proportional column weights based on visual character lengths so narrow
    /// index columns (e.g. `#`, `1`..`6`) stay compact and prose columns get generous width.
    static func columnWeights(headers: [String], rows: [[String]]) -> [CGFloat] {
        let colCount = headers.count
        guard colCount > 0 else { return [] }
        var rawWeights: [CGFloat] = []
        rawWeights.reserveCapacity(colCount)
        for col in 0..<colCount {
            var maxVisual = visualLength(of: headers[col])
            for row in rows where row.indices.contains(col) {
                maxVisual = max(maxVisual, visualLength(of: row[col]))
            }
            if maxVisual <= 4.5 {
                rawWeights.append(max(2.6, maxVisual))
            } else {
                rawWeights.append(min(max(maxVisual, 8.0), 42.0))
            }
        }
        let total = max(1.0, rawWeights.reduce(0, +))
        return rawWeights.map { $0 / total }
    }

    static func columnWidths(for availableWidth: CGFloat, weights: [CGFloat], spacing: CGFloat = 14, horizontalPadding: CGFloat = 24) -> [CGFloat] {
        let colCount = weights.count
        guard colCount > 0 else { return [] }
        let inner = max(CGFloat(colCount) * 44, availableWidth - horizontalPadding - CGFloat(max(0, colCount - 1)) * spacing)
        var widths = weights.map { w -> CGFloat in
            let floorWidth: CGFloat = w < 0.08 ? 32 : 72
            return max(floorWidth, inner * w)
        }
        let sum = widths.reduce(0, +)
        if sum > inner, sum > 0 {
            let scale = inner / sum
            widths = widths.map { $0 * scale }
        }
        return widths
    }

    private static func visualLength(of raw: String) -> CGFloat {
        let plain = LeafspanLiveMarkdownTable.displayCellText(raw)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var score: CGFloat = 0
        for scalar in plain.unicodeScalars {
            score += scalar.isASCII ? 1.0 : 1.75
        }
        return score
    }
}

private struct ProportionalTableRowLayout: Layout {
    let weights: [CGFloat]
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth = max(120, proposal.width ?? 560)
        let widths = MacLiveInlineTableFormatter.columnWidths(
            for: totalWidth,
            weights: weights,
            spacing: spacing,
            horizontalPadding: 0
        )
        var maxHeight: CGFloat = 0
        for (idx, subview) in subviews.enumerated() {
            let colW = widths.indices.contains(idx) ? widths[idx] : 72
            let size = subview.sizeThatFits(ProposedViewSize(width: colW, height: nil))
            maxHeight = max(maxHeight, size.height)
        }
        return CGSize(width: totalWidth, height: maxHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = MacLiveInlineTableFormatter.columnWidths(
            for: bounds.width,
            weights: weights,
            spacing: spacing,
            horizontalPadding: 0
        )
        var x = bounds.minX
        for (idx, subview) in subviews.enumerated() {
            let colW = widths.indices.contains(idx) ? widths[idx] : 72
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: colW, height: bounds.height)
            )
            x += colW + spacing
        }
    }
}

private struct MacLiveInlineTableView: View, Equatable {
    let table: LeafspanLiveMarkdownTable
    let theme: NotesTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.table == rhs.table && lhs.theme == rhs.theme
    }

    private func alignment(for column: Int) -> Alignment {
        guard table.alignments.indices.contains(column) else { return .leading }
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        case .left, .none: return .leading
        }
    }

    private func textAlignment(for column: Int) -> TextAlignment {
        guard table.alignments.indices.contains(column) else { return .leading }
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        case .left, .none: return .leading
        }
    }

    private var columnWeights: [CGFloat] {
        MacLiveInlineTableFormatter.columnWeights(headers: table.headers, rows: table.rows)
    }

    var body: some View {
        if table.headers.count <= 6 {
            tableContent
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                tableContent
                    .frame(minWidth: CGFloat(table.headers.count) * 128, alignment: .leading)
            }
        }
    }

    private var tableContent: some View {
        let weights = columnWeights
        return VStack(alignment: .leading, spacing: 0) {
            ProportionalTableRowLayout(weights: weights, spacing: 14) {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, header in
                    Text(MacLiveInlineTableFormatter.attributedCell(header, isHeader: true, theme: theme))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .multilineTextAlignment(textAlignment(for: colIdx))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: alignment(for: colIdx))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(theme.tableHeaderBackground)

            Divider()

            ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                ProportionalTableRowLayout(weights: weights, spacing: 14) {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, _ in
                        let cell = row.indices.contains(colIdx) ? row[colIdx] : ""
                        Text(MacLiveInlineTableFormatter.attributedCell(cell, isHeader: false, theme: theme))
                            .font(.system(size: 13))
                            .foregroundStyle(theme.ink.opacity(0.88))
                            .multilineTextAlignment(textAlignment(for: colIdx))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: alignment(for: colIdx))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(rowIdx % 2 == 1 ? theme.tableStripeBackground : Color.clear)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.tableBorderColor, lineWidth: 0.75)
        )
    }
}

private struct LiveImageThumbnailView: View {
    let alt: String
    let path: String
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let theme: NotesTheme

    @State private var localImage: NSImage?
    @State private var remoteURL: URL?
    @State private var isLoading = false

    private var loadKey: String {
        "\(path)|\(currentNoteURL?.standardizedFileURL.path ?? "")|\(workspaceRoot?.standardizedFileURL.path ?? "")"
    }

    var body: some View {
        Group {
            if let localImage {
                Image(nsImage: localImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if let remoteURL {
                AsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    case .failure:
                        missingPlaceholder
                    default:
                        ProgressView()
                    }
                }
            } else if isLoading {
                ProgressView()
            } else {
                missingPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: loadKey) {
            localImage = nil
            remoteURL = nil
            if let url = URL(string: path), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                remoteURL = url
                return
            }
            isLoading = true
            let targetPath = path
            let noteURL = currentNoteURL
            let root = workspaceRoot
            let resolved: (url: URL, metadata: LocalAttachmentImageMetadata)? = await Task.detached(priority: .utility) {
                let candidateURL: URL? = if let root, let noteURL {
                    LocalMarkdownImageProvider.resolveLocalPath(targetPath, from: noteURL, in: root)
                } else {
                    nil
                }
                guard let fileURL = candidateURL else { return nil }
                if WorkspaceFiles.isDataless(fileURL) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL) {
                    return nil
                }
                guard let metadata = LocalAttachmentImageMetadata.inspect(fileURL) else { return nil }
                return (fileURL, metadata)
            }.value
            guard !Task.isCancelled else { return }
            guard let resolved else {
                isLoading = false
                return
            }

            if let cached = LocalAttachmentImageCache.image(for: resolved.metadata.cacheKey) {
                localImage = cached
                isLoading = false
                return
            }

            if let raster = await Task.detached(priority: .utility, operation: {
                LocalAttachmentImageDecoder.decodeStatic(resolved.url)
            }).value {
                guard !Task.isCancelled else { return }
                let decoded = NSImage(cgImage: raster.image, size: .zero)
                LocalAttachmentImageCache.store(
                    decoded,
                    key: resolved.metadata.cacheKey,
                    cost: raster.cost
                )
                localImage = decoded
                isLoading = false
                return
            }

            // Fallback for animated GIFs or exotic formats: load mapped data off-main and cache.
            let loadedImage: NSImage? = await Task.detached(priority: .utility) {
                guard !WorkspaceFiles.isDataless(resolved.url),
                      !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: resolved.url),
                      let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: resolved.url),
                      data.count == resolved.metadata.byteCount else { return nil }
                return NSImage(data: data)
            }.value
            guard !Task.isCancelled else { return }
            if let loadedImage {
                LocalAttachmentImageCache.store(
                    loadedImage,
                    key: resolved.metadata.cacheKey,
                    cost: resolved.metadata.byteCount
                )
            }
            localImage = loadedImage
            isLoading = false
        }
    }

    private var missingPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 18))
                .foregroundStyle(theme.ink.opacity(0.45))
            Text(alt.isEmpty ? path : alt)
                .font(.system(size: 11))
                .foregroundStyle(theme.ink.opacity(0.55))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }
}

struct LiveMarkdownTableEditorSheet: View {
    @Environment(\.notesLanguage) private var language
    @State private var editorState: LeafspanTableEditorState
    @State private var isShowingDiscardAlert = false
    let theme: NotesTheme
    let isChinese: Bool
    let onSave: (LeafspanLiveMarkdownTable) -> Void
    let onCancel: () -> Void

    private static let columnWidth: CGFloat = 156

    init(
        initialTable: LeafspanLiveMarkdownTable,
        theme: NotesTheme,
        isChinese: Bool = false,
        onSave: @escaping (LeafspanLiveMarkdownTable) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _editorState = State(initialValue: LeafspanTableEditorState(initialTable: initialTable))
        self.theme = theme
        self.isChinese = isChinese
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var table: LeafspanLiveMarkdownTable { editorState.table }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(MacLiveRichBlockCopy.visualTableEditor(language))
                    .font(.headline)
                Spacer()
                Button {
                    _ = editorState.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!editorState.canUndo)
                .help(MacLiveRichBlockCopy.undo(language))
                .accessibilityLabel(MacLiveRichBlockCopy.undo(language))
                .accessibilityIdentifier("leafspan.tableEditor.undo")

                Button {
                    _ = editorState.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!editorState.canRedo)
                .help(MacLiveRichBlockCopy.redo(language))
                .accessibilityLabel(MacLiveRichBlockCopy.redo(language))
                .accessibilityIdentifier("leafspan.tableEditor.redo")

                Button {
                    editorState.addColumn(
                        title: MacLiveRichBlockCopy.defaultColumnTitle(index: table.headers.count + 1, language: language)
                    )
                } label: {
                    Label(MacLiveRichBlockCopy.addColumn(language), systemImage: "plus.rectangle.on.rectangle")
                }
                .accessibilityIdentifier("leafspan.tableEditor.addColumn")

                Button {
                    editorState.addRow()
                } label: {
                    Label(MacLiveRichBlockCopy.addRow(language), systemImage: "plus")
                }
                .accessibilityIdentifier("leafspan.tableEditor.addRow")
            }

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(editorState.columnIDs.enumerated()), id: \.element) { col, colID in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(MacLiveRichBlockCopy.defaultColumnTitle(index: col + 1, language: language))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 2)
                                    Button {
                                        if let idx = editorState.columnIndex(for: colID) {
                                            editorState.cycleAlignment(at: idx)
                                        }
                                    } label: {
                                        Image(systemName: alignmentIcon(table.alignments.indices.contains(col) ? table.alignments[col] : .none))
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.borderless)
                                    .help(MacLiveRichBlockCopy.cycleAlignment(language))
                                    .accessibilityLabel(MacLiveRichBlockCopy.cycleAlignment(language))
                                    .accessibilityIdentifier("leafspan.tableEditor.col.align.\(col)")

                                    if table.headers.count > 1 {
                                        Button {
                                            if let idx = editorState.columnIndex(for: colID) {
                                                editorState.removeColumn(at: idx)
                                            }
                                        } label: {
                                            Image(systemName: "minus.circle")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .help(MacLiveRichBlockCopy.removeColumn(language))
                                        .accessibilityLabel(MacLiveRichBlockCopy.removeColumn(language))
                                        .accessibilityIdentifier("leafspan.tableEditor.col.remove.\(col)")
                                    }
                                }

                                TextField(
                                    "",
                                    text: Binding(
                                        get: {
                                            guard let idx = editorState.columnIndex(for: colID),
                                                  editorState.table.headers.indices.contains(idx) else { return "" }
                                            return editorState.table.headers[idx]
                                        },
                                        set: { newValue in
                                            guard let idx = editorState.columnIndex(for: colID) else { return }
                                            editorState.updateHeader(at: idx, to: newValue)
                                        }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(width: Self.columnWidth)
                                .accessibilityIdentifier("leafspan.tableEditor.header.\(col)")
                            }
                            .frame(width: Self.columnWidth)
                        }
                    }

                    Divider()

                    ForEach(Array(editorState.rowIDs.enumerated()), id: \.element) { rowIdx, rowID in
                        HStack(spacing: 6) {
                            ForEach(Array(editorState.columnIDs.enumerated()), id: \.element) { colIdx, colID in
                                TextField(
                                    "",
                                    text: Binding(
                                        get: {
                                            guard let r = editorState.rowIndex(for: rowID),
                                                  let c = editorState.columnIndex(for: colID),
                                                  editorState.table.rows.indices.contains(r),
                                                  editorState.table.rows[r].indices.contains(c) else { return "" }
                                            return editorState.table.rows[r][c]
                                        },
                                        set: { newValue in
                                            guard let r = editorState.rowIndex(for: rowID),
                                                  let c = editorState.columnIndex(for: colID) else { return }
                                            editorState.updateCell(row: r, column: c, to: newValue)
                                        }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5))
                                .frame(width: Self.columnWidth)
                                .accessibilityIdentifier("leafspan.tableEditor.cell.\(rowIdx).\(colIdx)")
                            }
                            Button {
                                if let idx = editorState.rowIndex(for: rowID) {
                                    editorState.removeRow(at: idx)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(MacLiveRichBlockCopy.removeRow(language))
                            .accessibilityLabel(MacLiveRichBlockCopy.removeRow(language))
                            .accessibilityIdentifier("leafspan.tableEditor.row.remove.\(rowIdx)")
                        }
                    }
                }
                .padding(4)
            }

            HStack {
                Spacer()
                Button(MacLiveRichBlockCopy.cancel(language)) {
                    if editorState.hasUnsavedChanges {
                        isShowingDiscardAlert = true
                    } else {
                        onCancel()
                    }
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("leafspan.tableEditor.cancel")

                Button(MacLiveRichBlockCopy.apply(language)) {
                    onSave(editorState.table)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("leafspan.tableEditor.apply")
            }
        }
        .padding(18)
        .frame(minWidth: 540, minHeight: 340)
        .alert(MacLiveRichBlockCopy.discardChangesTitle(language), isPresented: $isShowingDiscardAlert) {
            Button(MacLiveRichBlockCopy.discardChangesAction(language), role: .destructive, action: onCancel)
            Button(MacLiveRichBlockCopy.keepEditing(language), role: .cancel) {}
        } message: {
            Text(MacLiveRichBlockCopy.discardChangesMessage(language))
        }
    }

    private func alignmentIcon(_ alignment: LeafspanTableAlignment) -> String {
        switch alignment {
        case .none: "text.justify"
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }
}
