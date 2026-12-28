import LeafspanShared
import SwiftUI
import UIKit

enum LeafspanLiveDocumentSegment: Identifiable, Equatable {
    case text(id: String, range: NSRange, content: String)
    case rich(LeafspanLiveRichBlock)

    var id: String {
        switch self {
        case .text(let id, _, _): return id
        case .rich(let block): return block.id
        }
    }

    /// Stable identity for SwiftUI `ForEach` / `ScrollViewReader` so ordinary typing
    /// does not change segment IDs and tear down live `UITextView` / `WKWebView` instances.
    static func stableID(for segment: LeafspanLiveDocumentSegment, ordinal: Int) -> String {
        switch segment {
        case .text:
            return "text-seg-\(ordinal)"
        case .rich(let block):
            let kindTag: String = switch block.kind {
            case .image: "image"
            case .leafnoteEmbed: "leafnote"
            case .math: "math"
            case .mermaid: "mermaid"
            case .table: "table"
            }
            return "rich-\(kindTag)-\(ordinal)"
        }
    }

    static func split(text: String, richBlocks: [LeafspanLiveRichBlock]) -> [LeafspanLiveDocumentSegment] {
        let ns = text as NSString
        let totalLength = ns.length
        guard !richBlocks.isEmpty else {
            return totalLength > 0
                ? [.text(id: "text-seg-0", range: NSRange(location: 0, length: totalLength), content: text)]
                : []
        }

        let sorted = richBlocks
            .filter { $0.range.location >= 0 && NSMaxRange($0.range) <= totalLength && $0.range.length > 0 }
            .sorted { $0.range.location < $1.range.location }

        var segments: [LeafspanLiveDocumentSegment] = []
        var cursor = 0
        var textOrdinal = 0

        for block in sorted {
            guard block.range.location >= cursor else { continue }
            if block.range.location > cursor {
                let textRange = NSRange(location: cursor, length: block.range.location - cursor)
                let slice = ns.substring(with: textRange)
                segments.append(.text(id: "text-seg-\(textOrdinal)", range: textRange, content: slice))
                textOrdinal += 1
            }
            segments.append(.rich(block))
            cursor = NSMaxRange(block.range)
        }

        if cursor < totalLength {
            let tailRange = NSRange(location: cursor, length: totalLength - cursor)
            let slice = ns.substring(with: tailRange)
            segments.append(.text(id: "text-seg-\(textOrdinal)", range: tailRange, content: slice))
        }

        return segments
    }
}

struct IPadLiveInlineRichBlockCard: View {
    let block: LeafspanLiveRichBlock
    let rawSource: String
    let isEditingSource: Bool
    let theme: IPadActiveTheme
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let onToggleEditSource: () -> Void
    let onUpdateSource: (String) -> Void
    let onEditTable: (LeafspanLiveMarkdownTable) -> Void
    var onOpenLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var draftSource: String = ""
    @State private var expandedRichBlock: IPadExpandedRichBlock?
    @State private var didCopySource: Bool = false
    @State private var copyFeedbackToken: Int = 0
    @FocusState private var isSourceEditorFocused: Bool

    private var palette: LeafspanRichRenderPalette {
        colorScheme == .dark ? .dark : .light
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Label(kindDisplayTitle(block.kind), systemImage: kindIconName(block.kind))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.ink.opacity(0.68))
                    .lineLimit(1)

                Spacer(minLength: 8)

                if !isEditingSource, case .table(let table) = block.kind {
                    Button {
                        onEditTable(table)
                    } label: {
                        Text(String(localized: "Edit Table"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 8)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.liveRichBlock.editTable")
                }

                if !isEditingSource {
                    Button {
                        UIPasteboard.general.string = rawSource
                        didCopySource = true
                        copyFeedbackToken &+= 1
                    } label: {
                        Image(systemName: didCopySource ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(didCopySource ? theme.accent : theme.ink.opacity(0.68))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(theme.canvas.opacity(0.75)))
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Copy"))
                    .accessibilityIdentifier("leafspan.liveRichBlock.copy")
                }

                if !isEditingSource, let expandable = expandableRichBlock(for: block.kind) {
                    Button {
                        expandedRichBlock = expandable
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.68))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(theme.canvas.opacity(0.75)))
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Expand"))
                    .accessibilityIdentifier("leafspan.liveRichBlock.expand")
                }

                if isEditingSource {
                    Button {
                        draftSource = rawSource
                        onToggleEditSource()
                    } label: {
                        Text(String(localized: "Cancel"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.64))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule(style: .continuous).fill(theme.canvas.opacity(0.75)))
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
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
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(isEditingSource ? String(localized: "Done") : String(localized: "Source"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(isEditingSource ? theme.accent : theme.ink.opacity(0.64))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(theme.canvas.opacity(0.75)))
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut((isEditingSource && isSourceEditorFocused) ? KeyboardShortcut(.return, modifiers: [.command, .shift]) : nil)
                .accessibilityIdentifier("leafspan.liveRichBlock.toggleSource")
            }

            if isEditingSource {
                TextEditor(text: $draftSource)
                .focused($isSourceEditorFocused)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(theme.ink)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 96, maxHeight: 220)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.codeBackground))
            } else {
                renderedContent
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isEditingSource ? theme.accent.opacity(0.45) : theme.hairline, lineWidth: 0.75)
        )
        .onAppear {
            draftSource = rawSource
        }
        .task(id: copyFeedbackToken) {
            guard copyFeedbackToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            didCopySource = false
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
        .sheet(
            isPresented: Binding(
                get: { expandedRichBlock != nil },
                set: { if !$0 { expandedRichBlock = nil } }
            )
        ) {
            if let expanded = expandedRichBlock {
                IPadRichBlockExpandedView(block: expanded) {
                    expandedRichBlock = nil
                }
            }
        }
    }

    private func expandableRichBlock(for kind: LeafspanLiveRichBlockKind) -> IPadExpandedRichBlock? {
        switch kind {
        case .mermaid(let source):
            return IPadExpandedRichBlock(kind: .mermaid, source: source)
        case .math(let source):
            return IPadExpandedRichBlock(kind: .math, source: source)
        case .image, .leafnoteEmbed, .table:
            return nil
        }
    }

    @ViewBuilder
    private var renderedContent: some View {
        switch block.kind {
        case .image(let alt, let path):
            IPadLiveImageThumbnailView(
                alt: alt,
                path: path,
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                theme: theme
            )
            .frame(maxWidth: .infinity, maxHeight: 320)
        case .leafnoteEmbed(let path, let pageIndex, let caption):
            IPadInlineLeafnoteCard(
                target: path,
                caption: caption.isEmpty ? nil : caption,
                pageAnchor: pageIndex > 0 ? "page-\(pageIndex + 1)" : nil,
                sourceURL: currentNoteURL,
                onOpen: onOpenLeafnote.map { handler in { handler($0, pageIndex) } },
                onSplit: onSplitLeafnote.map { handler in { handler($0, pageIndex) } }
            )
        case .math(let source):
            IPadLiveWebRichBlockCard(
                kind: .math,
                source: source,
                palette: palette,
                minHeight: 64
            )
            .frame(maxWidth: .infinity)
        case .mermaid(let source):
            IPadLiveWebRichBlockCard(
                kind: .mermaid,
                source: source,
                palette: palette,
                minHeight: 160
            )
            .frame(maxWidth: .infinity)
        case .table(let table):
            IPadLiveInlineTableView(table: table, theme: theme)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onEditTable(table) }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(localized: "Edit Table"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("leafspan.liveRichBlock.tablePreview")
        }
    }

}

private func kindDisplayTitle(_ kind: LeafspanLiveRichBlockKind) -> String {
    switch kind {
    case .image(let alt, let path):
        if !alt.isEmpty { return alt }
        return LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path)
    case .leafnoteEmbed(let path, let pageIndex, let caption):
        let base = caption.isEmpty
            ? LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path, strippingExtension: true)
            : caption
        return pageIndex > 0 ? "\(base) · P\(pageIndex + 1)" : base
    case .math:
        return "LaTeX"
    case .mermaid:
        return "Mermaid"
    case .table:
        return String(localized: "Table")
    }
}

private func kindIconName(_ kind: LeafspanLiveRichBlockKind) -> String {
    switch kind {
    case .image: "photo"
    case .leafnoteEmbed: "pencil.and.scribble"
    case .math: "function"
    case .mermaid: "point.3.connected.trianglepath.dotted"
    case .table: "tablecells"
    }
}

private func liveTableAlignment(for column: Int, in table: LeafspanLiveMarkdownTable) -> Alignment {
    guard table.alignments.indices.contains(column) else { return .leading }
    switch table.alignments[column] {
    case .center: return .center
    case .right: return .trailing
    case .left, .none: return .leading
    }
}

private struct IPadLiveInlineTableView: View {
    let table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let maxUnscrolledColumns = horizontalSizeClass == .compact ? 3 : 5
        if table.headers.count <= maxUnscrolledColumns {
            tableContent
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                tableContent
                    .frame(minWidth: CGFloat(table.headers.count) * 108, alignment: .leading)
            }
        }
    }

    private var tableContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, header in
                    Text(LeafspanLiveMarkdownTable.displayCellText(header))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .frame(minWidth: 72, maxWidth: .infinity, alignment: liveTableAlignment(for: colIdx, in: table))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(theme.canvas.opacity(0.6))

            Divider()

            ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                HStack(spacing: 12) {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, _ in
                        let cell = row.indices.contains(colIdx) ? row[colIdx] : ""
                        Text(LeafspanLiveMarkdownTable.displayCellText(cell))
                            .font(.system(size: 13))
                            .foregroundStyle(theme.ink.opacity(0.86))
                            .frame(minWidth: 72, maxWidth: .infinity, alignment: liveTableAlignment(for: colIdx, in: table))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(rowIdx % 2 == 1 ? theme.canvas.opacity(0.32) : Color.clear)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.75))
    }
}

/// Renders unfocused rich blocks (inline images, LaTeX math, Mermaid diagrams, and GFM tables)
/// in Live Preview mode on iPadOS & iOS without mutating `UITextView.textStorage.string`.
struct IPadLiveRichBlockTray: View {
    @Binding var text: String
    let selection: NSRange
    let theme: IPadActiveTheme
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let onFocusRange: (NSRange) -> Void
    var onOpenLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isCollapsed = false
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var expandedRichBlock: IPadExpandedRichBlock?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []

    private var unfocusedBlocks: [LeafspanLiveRichBlock] {
        cachedRichBlocks.filter { !$0.isActive(selection: selection) }
    }

    private func refreshRichBlocks() {
        guard text.contains("![") || text.contains("$$") || text.contains("```") || text.contains("~~~") || text.contains("|") else {
            if !cachedRichBlocks.isEmpty { cachedRichBlocks = [] }
            return
        }
        cachedRichBlocks = LeafspanLiveMarkdownEngine.parse(text).richBlocks
    }

    private var palette: LeafspanRichRenderPalette {
        colorScheme == .dark ? .dark : .light
    }

    var body: some View {
        let blocks = unfocusedBlocks
        VStack(alignment: .leading, spacing: 0) {
        if !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isCollapsed.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text(String(localized: "Live Blocks"))
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(theme.ink.opacity(0.75))
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                .buttonStyle(.plain)

                if !isCollapsed {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(blocks) { block in
                                blockCard(block)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.surface)
            )
            .padding(.top, 8)
            .sheet(
                isPresented: Binding(
                    get: { editingTable != nil },
                    set: { if !$0 { editingTable = nil } }
                )
            ) {
                if let table = editingTable {
                    IPadTableEditorSheet(
                        initialTable: table,
                        theme: theme,
                        onSave: { updated in
                            text = updated.replacing(in: text)
                            editingTable = nil
                        },
                        onCancel: { editingTable = nil }
                    )
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { expandedRichBlock != nil },
                    set: { if !$0 { expandedRichBlock = nil } }
                )
            ) {
                if let expanded = expandedRichBlock {
                    IPadRichBlockExpandedView(block: expanded) {
                        expandedRichBlock = nil
                    }
                }
            }
        }
        }
        .onAppear { refreshRichBlocks() }
        .onChange(of: text) { _, _ in refreshRichBlocks() }
    }

    @ViewBuilder
    private func blockCard(_ block: LeafspanLiveRichBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(kindDisplayTitle(block.kind), systemImage: kindIconName(block.kind))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.ink.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if case .table(let table) = block.kind {
                    Button {
                        editingTable = table
                    } label: {
                        Text(String(localized: "Edit Table"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                } else if case .mermaid(let source) = block.kind {
                    Button {
                        expandedRichBlock = IPadExpandedRichBlock(kind: .mermaid, source: source)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Expand"))
                } else if case .math(let source) = block.kind {
                    Button {
                        expandedRichBlock = IPadExpandedRichBlock(kind: .math, source: source)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Expand"))
                }
                Button {
                    onFocusRange(block.range)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.62))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Edit Source"))
            }

            switch block.kind {
            case .image(let alt, let path):
                IPadLiveImageThumbnailView(
                    alt: alt,
                    path: path,
                    workspaceRoot: workspaceRoot,
                    currentNoteURL: currentNoteURL,
                    theme: theme
                )
                .frame(width: 210, height: 112)
            case .leafnoteEmbed(let path, let pageIndex, let caption):
                IPadInlineLeafnoteCard(
                    target: path,
                    caption: caption.isEmpty ? nil : caption,
                    pageAnchor: pageIndex > 0 ? "page-\(pageIndex + 1)" : nil,
                    sourceURL: currentNoteURL,
                    onOpen: onOpenLeafnote.map { handler in { handler($0, pageIndex) } },
                    onSplit: onSplitLeafnote.map { handler in { handler($0, pageIndex) } }
                )
                .frame(width: 270)
            case .math(let source):
                IPadLiveWebRichBlockCard(
                    kind: .math,
                    source: source,
                    palette: palette,
                    minHeight: 68
                )
                .frame(width: 250, height: 84)
            case .mermaid(let source):
                IPadLiveWebRichBlockCard(
                    kind: .mermaid,
                    source: source,
                    palette: palette,
                    minHeight: 120
                )
                .frame(width: 270, height: 140)
            case .table(let table):
                IPadLiveTableMiniPreview(table: table, theme: theme)
                    .frame(minWidth: 200, maxWidth: 280)
                    .contentShape(Rectangle())
                    .onTapGesture { editingTable = table }
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.canvas)
        )
    }

}

private struct IPadLiveWebRichBlockCard: View {
    let kind: LeafspanRichBlockKind
    let source: String
    let palette: LeafspanRichRenderPalette
    let minHeight: CGFloat

    @StateObject private var controller = IPadRichWebBlockController()
    @State private var renderedHeight: CGFloat = 100
    @State private var readyRenderKey = ""

    var body: some View {
        let key = IPadRichBlockCache.renderKey(
            kind: kind,
            source: source,
            palette: palette,
            interactionMode: .embedded
        )
        let resolvedHeight = IPadRichBlockCache.height(for: key) ?? renderedHeight
        ZStack {
            if readyRenderKey != key, let snapshot = IPadRichBlockCache.snapshot(for: key) {
                Image(uiImage: snapshot)
                    .resizable()
                    .scaledToFit()
                    .allowsHitTesting(false)
            }
            IPadRichWebBlockView(
                kind: kind,
                source: source,
                palette: palette,
                interactionMode: .embedded,
                renderedHeight: $renderedHeight,
                controller: controller,
                onRenderReady: {
                    if readyRenderKey != key {
                        readyRenderKey = key
                    }
                }
            )
            .opacity(readyRenderKey == key || IPadRichBlockCache.snapshot(for: key) == nil ? 1 : 0)
        }
        .frame(height: max(minHeight, resolvedHeight))
    }
}

private struct IPadLiveImageThumbnailView: View {
    let alt: String
    let path: String
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let theme: IPadActiveTheme

    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var localImage: UIImage?
    @State private var remoteURL: URL?
    @State private var isLockedImage = false
    @State private var isLoading = false
    @State private var privacyRevision = 0

    private var loadKey: String {
        "\(path)|\(currentNoteURL?.standardizedFileURL.path ?? "")|\(workspaceRoot?.standardizedFileURL.path ?? "")#\(privacyRevision)"
    }

    var body: some View {
        Group {
            if let localImage {
                Image(uiImage: localImage)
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
            } else if isLockedImage {
                lockedPlaceholder
            } else if isLoading {
                ProgressView()
            } else {
                missingPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            privacyRevision &+= 1
        }
        .task(id: loadKey) {
            localImage = nil
            remoteURL = nil
            isLockedImage = false
            isLoading = true
            let targetPath = path
            let note = currentNoteURL
            let root = workspaceRoot
            let protectedPaths = appLock.contentProtectedNotePaths
            let outcome = await Task.detached(priority: .utility) {
                IPadLocalImageResolver.loadImageRespectingPrivacy(
                    path: targetPath,
                    noteURL: note,
                    workspaceRoot: root,
                    protectedPaths: protectedPaths,
                    maxPixelSize: 1_600
                )
            }.value
            guard !Task.isCancelled else { return }
            switch outcome {
            case .remote(let url):
                remoteURL = url
            case .locked:
                isLockedImage = true
            case .image(let decodedImage):
                localImage = decodedImage
            case .unavailable:
                break
            }
            isLoading = false
        }
    }

    private var lockedPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.accent)
            Text(String(localized: "Locked"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.ink.opacity(0.7))
        }
        .accessibilityIdentifier("leafspan.liveRichBlock.imageLocked")
    }

    private var missingPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 18))
                .foregroundStyle(theme.ink.opacity(0.45))
            let fallbackTitle = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path)
            Text(alt.isEmpty ? (fallbackTitle.isEmpty ? path : fallbackTitle) : alt)
                .font(.system(size: 11))
                .foregroundStyle(theme.ink.opacity(0.55))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }
}

private struct IPadLiveTableMiniPreview: View {
    let table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ForEach(Array(table.headers.prefix(6).enumerated()), id: \.offset) { col, header in
                        Text(header)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                            .frame(minWidth: 64, maxWidth: .infinity, alignment: liveTableAlignment(for: col, in: table))
                    }
                }
                Divider()
                ForEach(Array(table.rows.prefix(5).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(Array(row.prefix(6).enumerated()), id: \.offset) { col, cell in
                            Text(cell)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.ink.opacity(0.8))
                                .lineLimit(1)
                                .frame(minWidth: 64, maxWidth: .infinity, alignment: liveTableAlignment(for: col, in: table))
                        }
                    }
                }
                if table.rows.count > 5 || table.headers.count > 6 {
                    Text("+\(max(0, table.rows.count - 5)) / +\(max(0, table.headers.count - 6))")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.ink.opacity(0.5))
                }
            }
        }
    }
}

