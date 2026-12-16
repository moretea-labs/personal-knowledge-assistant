import LeafspanShared
import SwiftUI
import UIKit

/// Renders unfocused rich blocks (inline images, LaTeX math, Mermaid diagrams, and GFM tables)
/// in Live Preview mode on iPadOS & iOS without mutating `UITextView.textStorage.string`.
struct IPadLiveRichBlockTray: View {
    @Binding var text: String
    let selection: NSRange
    let theme: IPadActiveTheme
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let onFocusRange: (NSRange) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isCollapsed = false
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []

    private var unfocusedBlocks: [LeafspanLiveRichBlock] {
        cachedRichBlocks.filter { !$0.isActive(selection: selection) }
    }

    private func refreshRichBlocks() {
        guard text.contains("![") || text.contains("$$") || text.contains("```") || text.contains("|") else {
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
        Group {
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
        }
        }
        .onAppear { refreshRichBlocks() }
        .onChange(of: text) { _, _ in refreshRichBlocks() }
    }

    @ViewBuilder
    private func blockCard(_ block: LeafspanLiveRichBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(titleForKind(block.kind), systemImage: iconForKind(block.kind))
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
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.canvas)
        )
    }

    private func titleForKind(_ kind: LeafspanLiveRichBlockKind) -> String {
        switch kind {
        case .image(let alt, let path):
            if !alt.isEmpty { return alt }
            return URL(fileURLWithPath: path).lastPathComponent
        case .math:
            return "LaTeX"
        case .mermaid:
            return "Mermaid"
        case .table:
            return "Table"
        }
    }

    private func iconForKind(_ kind: LeafspanLiveRichBlockKind) -> String {
        switch kind {
        case .image: "photo"
        case .math: "function"
        case .mermaid: "point.3.connected.trianglepath.dotted"
        case .table: "tablecells"
        }
    }
}

private struct IPadLiveWebRichBlockCard: View {
    let kind: LeafspanRichBlockKind
    let source: String
    let palette: LeafspanRichRenderPalette
    let minHeight: CGFloat

    @StateObject private var controller = IPadRichWebBlockController()
    @State private var renderedHeight: CGFloat = 100

    var body: some View {
        IPadRichWebBlockView(
            kind: kind,
            source: source,
            palette: palette,
            interactionMode: .embedded,
            renderedHeight: $renderedHeight,
            controller: controller
        )
        .frame(minHeight: minHeight)
    }
}

private struct IPadLiveImageThumbnailView: View {
    let alt: String
    let path: String
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let theme: IPadActiveTheme

    @State private var localImage: UIImage?
    @State private var remoteURL: URL?
    @State private var isLoading = false

    private var loadKey: String {
        "\(path)|\(currentNoteURL?.standardizedFileURL.path ?? "")|\(workspaceRoot?.standardizedFileURL.path ?? "")"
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
            let noteDir = currentNoteURL?.deletingLastPathComponent()
            let root = workspaceRoot
            let decodedImage: UIImage? = await Task.detached(priority: .utility) {
                var candidateURL: URL?
                if let url = URL(string: targetPath), url.isFileURL {
                    candidateURL = url
                } else {
                    let decoded = targetPath.removingPercentEncoding ?? targetPath
                    if let noteDir {
                        let c = noteDir.appendingPathComponent(decoded).standardizedFileURL
                        if FileManager.default.fileExists(atPath: c.path) { candidateURL = c }
                    }
                    if candidateURL == nil, let root {
                        let c = root.appendingPathComponent(decoded).standardizedFileURL
                        if FileManager.default.fileExists(atPath: c.path) { candidateURL = c }
                    }
                }
                guard let fileURL = candidateURL else { return nil }
                if let vals = try? fileURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                   vals.ubiquitousItemDownloadingStatus == .notDownloaded {
                    return nil
                }
                return UIImage(contentsOfFile: fileURL.path)
            }.value
            guard !Task.isCancelled else { return }
            localImage = decodedImage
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

private struct IPadLiveTableMiniPreview: View {
    let table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ForEach(Array(table.headers.prefix(4).enumerated()), id: \.offset) { _, header in
                    Text(header)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            ForEach(Array(table.rows.prefix(3).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(Array(row.prefix(4).enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.ink.opacity(0.8))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

struct IPadTableEditorSheet: View {
    @State private var table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme
    let onSave: (LeafspanLiveMarkdownTable) -> Void
    let onCancel: () -> Void

    init(
        initialTable: LeafspanLiveMarkdownTable,
        theme: IPadActiveTheme,
        onSave: @escaping (LeafspanLiveMarkdownTable) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _table = State(initialValue: initialTable)
        self.theme = theme
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 10) {
                    // Headers
                    HStack(spacing: 8) {
                        ForEach(Array(table.headers.enumerated()), id: \.offset) { col, _ in
                            HStack(spacing: 4) {
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { table.headers[col] },
                                        set: { table = table.updatingHeader(at: col, to: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14, weight: .semibold))

                                Button {
                                    table = table.cyclingAlignment(at: col)
                                } label: {
                                    Image(systemName: alignmentIcon(table.alignments.indices.contains(col) ? table.alignments[col] : .none))
                                        .font(.system(size: 13))
                                }

                                if table.headers.count > 1 {
                                    Button {
                                        table = table.removingColumn(at: col)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .frame(width: 150)
                        }
                    }

                    Divider()

                    // Body rows
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 8) {
                            ForEach(Array(table.headers.indices), id: \.self) { colIdx in
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { row.indices.contains(colIdx) ? row[colIdx] : "" },
                                        set: { table = table.updatingCell(row: rowIdx, column: colIdx, to: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14))
                                .frame(width: 150)
                            }
                            Button {
                                table = table.removingRow(at: rowIdx)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            table = table.addingRow()
                        } label: {
                            Label(String(localized: "Add Row"), systemImage: "plus")
                        }
                        Button {
                            table = table.addingColumn(title: String(localized: "Column"))
                        } label: {
                            Label(String(localized: "Add Column"), systemImage: "plus.rectangle.on.rectangle")
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(16)
            }
            .navigationTitle(String(localized: "Visual Table Editor"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Apply")) {
                        onSave(table)
                    }
                }
            }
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
