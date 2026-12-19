import AppKit
import LeafspanShared
import SwiftUI

/// Renders unfocused rich blocks (inline images, LaTeX math, Mermaid diagrams, and GFM tables)
/// below the live TextKit editor so `NSTextStorage.string` stays 100% lossless while
/// providing Typora-style blur-to-render previews and visual table editing.
struct LiveMarkdownRichBlockTray: View {
    @Binding var text: String
    let selection: NSRange
    let theme: NotesTheme
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let onFocusRange: (NSRange) -> Void
    @AppStorage(AppLanguage.defaultsKey) private var languageRaw = AppLanguage.system.rawValue

    @State private var isCollapsed = false
    @State private var isExpandedStack = false
    @State private var editingTable: LeafspanLiveMarkdownTable?
    @State private var cachedRichBlocks: [LeafspanLiveRichBlock] = []

    private var language: AppLanguage { AppLanguage(rawValue: languageRaw) ?? .system }
    private var isChinese: Bool { language.resolved == .simplifiedChinese }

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

    var body: some View {
        let blocks = unfocusedBlocks
        VStack(alignment: .leading, spacing: 0) {
        if !blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isCollapsed.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                            Text(isChinese ? "实时块预览" : "Live Blocks")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(theme.ink.opacity(0.75))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if !isCollapsed {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isExpandedStack.toggle()
                            }
                        } label: {
                            Image(systemName: isExpandedStack ? "rectangle.split.3x1" : "rectangle.stack")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.ink.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                        .help(isExpandedStack
                              ? (isChinese ? "切换为横向紧凑条" : "Switch to compact strip")
                              : (isChinese ? "切换为纵向大图预览" : "Switch to expanded stack"))
                        .accessibilityIdentifier("leafspan.richBlockTray.toggleLayout")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)

                if !isCollapsed {
                    if isExpandedStack {
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(blocks) { block in
                                    blockCard(block, expanded: true)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 10)
                        }
                        .frame(maxHeight: 360)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(blocks) { block in
                                    blockCard(block, expanded: false)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 10)
                        }
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.codeBackground.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.ink.opacity(0.08), lineWidth: 1)
            )
            .padding(.top, 8)
            .sheet(
                isPresented: Binding(
                    get: { editingTable != nil },
                    set: { if !$0 { editingTable = nil } }
                )
            ) {
                if let table = editingTable {
                    LiveMarkdownTableEditorSheet(
                        initialTable: table,
                        theme: theme,
                        isChinese: isChinese,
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
    private func blockCard(_ block: LeafspanLiveRichBlock, expanded: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(titleForKind(block.kind), systemImage: iconForKind(block.kind))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.ink.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if case .table(let table) = block.kind {
                    Button {
                        editingTable = table
                    } label: {
                        Text(isChinese ? "编辑表格" : "Edit Table")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.linkColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.richBlockTray.table.edit")
                }
                Button {
                    onFocusRange(block.range)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help(isChinese ? "定位到源码" : "Edit Source")
                .accessibilityLabel(isChinese ? "定位到源码" : "Edit Source")
                .accessibilityIdentifier("leafspan.richBlockTray.focusSource")
            }

            switch block.kind {
            case .image(let alt, let path):
                LiveImageThumbnailView(
                    alt: alt,
                    path: path,
                    workspaceRoot: workspaceRoot,
                    currentNoteURL: currentNoteURL,
                    theme: theme
                )
                .frame(width: 220, height: 120)
            case .leafnoteEmbed(let path, let pageIndex, _):
                if let currentNoteURL, let workspaceRoot,
                   let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                   let url = URL(string: encoded),
                   let localURL = LocalMarkdownImageProvider.resolveLocalAttachment(url, from: currentNoteURL, in: workspaceRoot) {
                    LocalLeafnoteEmbedPreview(file: localURL, pageIndex: pageIndex)
                        .frame(width: 300, height: 160)
                        .clipped()
                } else {
                    Label(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, systemImage: "pencil.and.scribble")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 220, height: 80)
                }
            case .math(let source):
                LeafspanRichWebBlockView(
                    kind: .math,
                    source: source,
                    theme: theme
                )
                .frame(minWidth: expanded ? 360 : 300, maxWidth: expanded ? .infinity : 440)
                .frame(maxHeight: expanded ? 220 : 140)
            case .mermaid(let source):
                LeafspanDiagramSurface(
                    source: source,
                    theme: theme,
                    isChinese: isChinese,
                    maxViewportHeight: expanded ? 320 : 240
                )
                .frame(minWidth: expanded ? 420 : 380, maxWidth: expanded ? .infinity : 540)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            case .table(let table):
                LiveTableMiniPreview(table: table, theme: theme)
                    .frame(minWidth: 240, maxWidth: expanded ? .infinity : 420)
                    .contentShape(Rectangle())
                    .onTapGesture { editingTable = table }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.ink.opacity(0.08), lineWidth: 1)
        )
    }

    private func titleForKind(_ kind: LeafspanLiveRichBlockKind) -> String {
        switch kind {
        case .image(let alt, let path):
            if !alt.isEmpty { return alt }
            return URL(fileURLWithPath: path).lastPathComponent
        case .leafnoteEmbed(let path, let pageIndex, let caption):
            let base = caption.isEmpty ? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent : caption
            return pageIndex > 0 ? "\(base) · P\(pageIndex + 1)" : base
        case .math:
            return "LaTeX"
        case .mermaid:
            return "Mermaid"
        case .table:
            return isChinese ? "表格" : "Table"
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
            let noteDir = currentNoteURL?.deletingLastPathComponent()
            let root = workspaceRoot
            let decodedImage: NSImage? = await Task.detached(priority: .utility) {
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
                return NSImage(contentsOf: fileURL)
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

private struct LiveTableMiniPreview: View {
    let table: LeafspanLiveMarkdownTable
    let theme: NotesTheme

    private func alignment(for column: Int) -> Alignment {
        guard table.alignments.indices.contains(column) else { return .leading }
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        case .left, .none: return .leading
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ForEach(Array(table.headers.prefix(6).enumerated()), id: \.offset) { col, header in
                        Text(LeafspanLiveMarkdownTable.displayCellText(header))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                            .frame(minWidth: 68, maxWidth: .infinity, alignment: alignment(for: col))
                    }
                }
                Divider()
                ForEach(Array(table.rows.prefix(5).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(Array(row.prefix(6).enumerated()), id: \.offset) { col, cell in
                            Text(LeafspanLiveMarkdownTable.displayCellText(cell))
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.ink.opacity(0.84))
                                .lineLimit(1)
                                .frame(minWidth: 68, maxWidth: .infinity, alignment: alignment(for: col))
                        }
                    }
                }
                if table.rows.count > 5 {
                    Text("+\(table.rows.count - 5)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.45))
                }
            }
        }
    }
}

struct LiveMarkdownTableEditorSheet: View {
    @State private var table: LeafspanLiveMarkdownTable
    let theme: NotesTheme
    let isChinese: Bool
    let onSave: (LeafspanLiveMarkdownTable) -> Void
    let onCancel: () -> Void

    init(
        initialTable: LeafspanLiveMarkdownTable,
        theme: NotesTheme,
        isChinese: Bool,
        onSave: @escaping (LeafspanLiveMarkdownTable) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _table = State(initialValue: initialTable)
        self.theme = theme
        self.isChinese = isChinese
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isChinese ? "可视化表格编辑器" : "Visual Table Editor")
                    .font(.headline)
                Spacer()
                Button {
                    table = table.addingColumn(title: isChinese ? "列 \(table.headers.count + 1)" : "Col \(table.headers.count + 1)")
                } label: {
                    Label(isChinese ? "加一列" : "Add Column", systemImage: "plus.rectangle.on.rectangle")
                }
                .accessibilityIdentifier("leafspan.tableEditor.addColumn")
                Button {
                    table = table.addingRow()
                } label: {
                    Label(isChinese ? "加一行" : "Add Row", systemImage: "plus")
                }
                .accessibilityIdentifier("leafspan.tableEditor.addRow")
            }

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 6) {
                    // Header row
                    HStack(spacing: 6) {
                        ForEach(Array(table.headers.enumerated()), id: \.offset) { col, header in
                            HStack(spacing: 4) {
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { table.headers.indices.contains(col) ? table.headers[col] : "" },
                                        set: { table = table.updatingHeader(at: col, to: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, weight: .semibold))

                                Button {
                                    table = table.cyclingAlignment(at: col)
                                } label: {
                                    Image(systemName: alignmentIcon(table.alignments.indices.contains(col) ? table.alignments[col] : .none))
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.borderless)
                                .help(isChinese ? "切换对齐方式" : "Cycle Alignment")
                                .accessibilityLabel(isChinese ? "切换对齐方式" : "Cycle Alignment")
                                .accessibilityIdentifier("leafspan.tableEditor.col.align.\(col)")

                                if table.headers.count > 1 {
                                    Button {
                                        table = table.removingColumn(at: col)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help(isChinese ? "删除列" : "Remove Column")
                                    .accessibilityLabel(isChinese ? "删除列" : "Remove Column")
                                    .accessibilityIdentifier("leafspan.tableEditor.col.remove.\(col)")
                                }
                            }
                            .frame(width: 150)
                        }
                    }

                    Divider()

                    // Body rows
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 6) {
                            ForEach(Array(table.headers.enumerated()), id: \.offset) { colIdx, _ in
                                TextField(
                                    "",
                                    text: Binding(
                                        get: {
                                            row.indices.contains(colIdx) ? row[colIdx] : ""
                                        },
                                        set: { table = table.updatingCell(row: rowIdx, column: colIdx, to: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5))
                                .frame(width: 150)
                            }
                            Button {
                                table = table.removingRow(at: rowIdx)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(isChinese ? "删除行" : "Remove Row")
                            .accessibilityLabel(isChinese ? "删除行" : "Remove Row")
                            .accessibilityIdentifier("leafspan.tableEditor.row.remove.\(rowIdx)")
                        }
                    }
                }
                .padding(4)
            }

            HStack {
                Spacer()
                Button(isChinese ? "取消" : "Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("leafspan.tableEditor.cancel")
                Button(isChinese ? "应用到文档" : "Apply") {
                    onSave(table)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("leafspan.tableEditor.apply")
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 340)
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
