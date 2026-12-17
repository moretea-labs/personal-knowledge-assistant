import LeafspanShared
import SwiftUI
import UIKit

struct ExternalMindMapImportView: View {
    private enum SourceFormat {
        case opml
        case xmind
        case mindNode
        case unsupported
    }

    let url: URL

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @State private var markdown = ""
    @State private var selectionRequest: Int?
    @State private var isLoaded = false
    @State private var loadError: String?
    @State private var importError: String?

    private var sourceFormat: SourceFormat {
        switch url.pathExtension.lowercased() {
        case "opml":
            .opml
        case "xmind":
            .xmind
        case "mindnode":
            .mindNode
        default:
            .unsupported
        }
    }

    private var isImportable: Bool {
        sourceFormat != .unsupported
    }

    var body: some View {
        Group {
            if isImportable {
                if let loadError {
                    ContentUnavailableView(
                        String(localized: "Unable to Import Mind Map"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError)
                    )
                    .accessibilityIdentifier("leafspan.mindmapImport.error")
                } else if isLoaded {
                    IPadMindMapPreview(
                        markdown: $markdown,
                        selectionRequest: $selectionRequest,
                        onCommit: { transaction in
                            markdown = transaction.afterSource
                            selectionRequest = transaction.afterSelectionID
                        }
                    )
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Mind Map Import"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(
                        String(localized: "This mind map format is not yet available for direct import on iPad. Open it in Leafspan on Mac to convert it to editable Markdown.")
                    )
                )
            }
        }
        .task(id: url) {
            guard isImportable else { return }
            isLoaded = false
            loadError = nil
            selectionRequest = nil

            do {
                let targetURL = url
                let format = sourceFormat
                let parsedMarkdown = try await Task.detached(priority: .userInitiated) { () -> String in
                    switch format {
                    case .opml:
                        let data = try Data(contentsOf: targetURL)
                        return try LeafspanOPMLMindMapImport.markdown(from: data)
                    case .xmind:
                        return try LeafspanXMindImport.markdown(from: targetURL)
                    case .mindNode:
                        return try LeafspanMindNodeImport.markdown(from: targetURL)
                    case .unsupported:
                        return ""
                    }
                }.value
                guard !Task.isCancelled else { return }
                markdown = parsedMarkdown
                isLoaded = true
            } catch {
                markdown = ""
                loadError = error.localizedDescription
            }
        }
        .toolbar {
            if isImportable, isLoaded, loadError == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importAsMarkdown()
                    } label: {
                        Label(
                            String(localized: "Import as Markdown"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .accessibilityIdentifier("leafspan.mindmapImport.importAsMarkdown")
                }
            }
        }
        .alert(
            String(localized: "Unable to Import Mind Map"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                importError = nil
            }
        } message: {
            Text(importError ?? "")
        }
    }

    private func importAsMarkdown() {
        let destination = availableMarkdownDestination()
        let content = markdown
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: destination)
                }.value
                workspace.registerCreatedDocument(at: destination, kind: .markdown, selectImmediately: true)
                guard workspace.selectedDocument?.url.standardizedFileURL.path
                        == destination.standardizedFileURL.path else {
                    throw CocoaError(.fileReadUnknown)
                }
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func availableMarkdownDestination() -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent

        let direct = directory
            .appendingPathComponent(stem)
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: direct.path) else {
            return direct
        }

        let imported = directory
            .appendingPathComponent(stem + " Imported")
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: imported.path) else {
            return imported
        }

        var suffix = 2
        while true {
            let candidate = directory
                .appendingPathComponent(stem + " Imported " + String(suffix))
                .appendingPathExtension("md")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }
}

