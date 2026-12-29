import LeafspanShared
import SwiftUI
import UIKit

enum IPadMindMapExportFormat: String, CaseIterable, Identifiable, Sendable {
    case opml
    case png
    case pdf

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .opml:
            return String(localized: "Export OPML…")
        case .png:
            return String(localized: "Export PNG Image…")
        case .pdf:
            return String(localized: "Export PDF…")
        }
    }

    var systemImage: String {
        switch self {
        case .opml:
            return "list.bullet.indent"
        case .png:
            return "photo"
        case .pdf:
            return "doc.richtext"
        }
    }
}

enum IPadMindMapExportError: LocalizedError, Equatable {
    case emptyMap
    case tooDeep
    case imageTooLarge
    case renderFailed
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .emptyMap:
            return String(localized: "This mind map has no nodes to export.")
        case .tooDeep:
            return String(localized: "This mind map is nested too deeply to export as OPML.")
        case .imageTooLarge:
            return String(localized: "This mind map is too large for a single PNG. Try PDF or OPML.")
        case .renderFailed:
            return String(localized: "Could not render this mind map for export.")
        case .writeFailed:
            return String(localized: "Could not create export file.")
        }
    }
}

struct IPadMindMapExportSnapshot: Sendable {
    let markdown: String
    let title: String
    let nodes: [LeafspanMindMapNode]
    let layout: LeafspanMindMapLayoutGeometry
    let presentationsByID: [Int: LeafspanMindMapNodePresentation]
    let collapsed: Set<Int>
}

@MainActor
enum IPadMindMapExportService {
    nonisolated static func sanitizedBaseName(title: String) -> String {
        let flattened = title
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return LeafspanWorkspacePathUtilities.sanitizedPathComponent(flattened, fallback: "Mind Map")
    }

    nonisolated static func exportDestinationURL(
        title: String,
        pathExtension: String,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let rootDir = directory ?? fileManager.temporaryDirectory
            .appendingPathComponent("LeafspanMindMapExports", isDirectory: true)
        try fileManager.createDirectory(at: rootDir, withIntermediateDirectories: true)
        let baseName = sanitizedBaseName(title: title)
        let target = rootDir.appendingPathComponent(baseName).appendingPathExtension(pathExtension)
        guard !LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) else {
            throw IPadMindMapExportError.writeFailed
        }
        return target
    }

    static func export(
        format: IPadMindMapExportFormat,
        snapshot: IPadMindMapExportSnapshot,
        theme: IPadActiveTheme,
        directory: URL? = nil
    ) async throws -> URL {
        switch format {
        case .opml:
            return try await exportOPML(
                markdown: snapshot.markdown,
                title: snapshot.title,
                directory: directory
            )
        case .png:
            return try await exportPNG(snapshot: snapshot, theme: theme, directory: directory)
        case .pdf:
            return try await exportPDF(snapshot: snapshot, theme: theme, directory: directory)
        }
    }

    static func exportOPML(
        markdown: String,
        title: String,
        directory: URL? = nil
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let data: Data
            do {
                let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                data = try LeafspanOPMLMindMapExport.exportOPML(
                    markdown,
                    title: trimmedTitle.isEmpty ? "Leafspan Mind Map" : trimmedTitle
                )
            } catch let failure as LeafspanOPMLMindMapExport.Failure {
                switch failure {
                case .empty:
                    throw IPadMindMapExportError.emptyMap
                case .tooDeep:
                    throw IPadMindMapExportError.tooDeep
                }
            }
            try Task.checkCancellation()
            let url = try exportDestinationURL(title: title, pathExtension: "opml", directory: directory)
            try writeData(data, to: url)
            return url
        }.value
    }

    static func exportPNG(
        snapshot: IPadMindMapExportSnapshot,
        theme: IPadActiveTheme,
        directory: URL? = nil
    ) async throws -> URL {
        guard !snapshot.nodes.isEmpty, !snapshot.layout.placements.isEmpty else {
            throw IPadMindMapExportError.emptyMap
        }
        let size = snapshot.layout.size
        guard let renderScale = LeafspanMindMapExportBudget.recommendedPNGScale(size: size) else {
            throw IPadMindMapExportError.imageTooLarge
        }

        let renderer = ImageRenderer(
            content: IPadMindMapExportCanvasView(
                nodes: snapshot.nodes,
                layout: snapshot.layout,
                presentationsByID: snapshot.presentationsByID,
                collapsed: snapshot.collapsed,
                theme: theme
            )
        )
        renderer.scale = renderScale
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.isOpaque = true

        guard let cgImage = renderer.cgImage else {
            throw IPadMindMapExportError.renderFailed
        }
        try Task.checkCancellation()

        let title = snapshot.title
        return try await Task.detached(priority: .userInitiated) {
            guard let data = UIImage(cgImage: cgImage).pngData(), !data.isEmpty else {
                throw IPadMindMapExportError.renderFailed
            }
            try Task.checkCancellation()
            let url = try exportDestinationURL(title: title, pathExtension: "png", directory: directory)
            try writeData(data, to: url)
            return url
        }.value
    }

    static func exportPDF(
        snapshot: IPadMindMapExportSnapshot,
        theme: IPadActiveTheme,
        directory: URL? = nil
    ) async throws -> URL {
        guard !snapshot.nodes.isEmpty, !snapshot.layout.placements.isEmpty else {
            throw IPadMindMapExportError.emptyMap
        }
        let size = snapshot.layout.size
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else {
            throw IPadMindMapExportError.renderFailed
        }

        let renderer = ImageRenderer(
            content: IPadMindMapExportCanvasView(
                nodes: snapshot.nodes,
                layout: snapshot.layout,
                presentationsByID: snapshot.presentationsByID,
                collapsed: snapshot.collapsed,
                theme: theme
            )
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.isOpaque = true

        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else {
            throw IPadMindMapExportError.renderFailed
        }
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw IPadMindMapExportError.renderFailed
        }
        pdfContext.beginPDFPage(nil)
        renderer.render(rasterizationScale: 1) { _, draw in
            draw(pdfContext)
        }
        pdfContext.endPDFPage()
        pdfContext.closePDF()

        let data = output as Data
        guard !data.isEmpty else {
            throw IPadMindMapExportError.renderFailed
        }
        try Task.checkCancellation()

        let title = snapshot.title
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let url = try exportDestinationURL(title: title, pathExtension: "pdf", directory: directory)
            try writeData(data, to: url)
            return url
        }.value
    }

    private nonisolated static func writeData(_ data: Data, to url: URL) throws {
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url)
        } catch {
            throw IPadMindMapExportError.writeFailed
        }
    }
}

private struct IPadMindMapExportCanvasView: View {
    let nodes: [LeafspanMindMapNode]
    let layout: LeafspanMindMapLayoutGeometry
    let presentationsByID: [Int: LeafspanMindMapNodePresentation]
    let collapsed: Set<Int>
    let theme: IPadActiveTheme

    var body: some View {
        let placementsByID = Dictionary(
            layout.placements.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: nodes)
        let nodesByID = Dictionary(
            nodes.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        let branchColorByID = IPadMindMapBranchColorResolver.resolve(
            placements: layout.placements,
            placementsByID: placementsByID,
            palette: theme.mindMapBranchPalette
        )

        ZStack(alignment: .topLeading) {
            theme.canvas
                .frame(width: layout.size.width, height: layout.size.height)

            IPadMindMapEdgesCanvas(
                placements: layout.placements,
                placementsByID: placementsByID,
                branchColorByID: branchColorByID,
                fallbackAccent: theme.accent,
                viewport: layout.size,
                effectiveZoom: 1,
                effectiveOffset: .zero,
                project: { $0 }
            )
            .frame(width: layout.size.width, height: layout.size.height)

            ForEach(layout.placements, id: \.id) { placement in
                if let node = nodesByID[placement.id] {
                    IPadMindMapNodeCardView(
                        node: node,
                        isParent: parentIDs.contains(node.id),
                        isSelected: false,
                        isDropTarget: false,
                        isCollapsed: collapsed.contains(node.id),
                        presentation: presentationsByID[node.id],
                        branchColor: branchColorByID[node.id] ?? theme.accent,
                        theme: theme,
                        onSelect: {},
                        onToggleCollapse: {}
                    )
                    .frame(width: placement.size.width, height: placement.size.height)
                    .position(placement.center)
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}

struct IPadMindMapExportMenuButton: View {
    let isExporting: Bool
    let isDisabled: Bool
    let accessibilityID: String
    let minimumTargetSize: CGFloat
    let onExport: (IPadMindMapExportFormat) -> Void

    var body: some View {
        Menu {
            ForEach(IPadMindMapExportFormat.allCases) { format in
                Button {
                    onExport(format)
                } label: {
                    Label(format.menuTitle, systemImage: format.systemImage)
                }
                .accessibilityIdentifier("leafspan.mindmap.export.\(format.rawValue)")
            }
        } label: {
            Group {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            .frame(width: minimumTargetSize, height: minimumTargetSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isExporting)
        .accessibilityLabel(String(localized: "Export Mind Map"))
        .accessibilityIdentifier(accessibilityID)
    }
}
