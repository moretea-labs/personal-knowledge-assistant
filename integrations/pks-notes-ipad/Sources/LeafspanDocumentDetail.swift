import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct LeafspanDocumentDetail: View {
    let document: LeafspanDocument?

    var body: some View {
        Group {
            if let document {
                switch document.kind {
                case .markdown:
                    MarkdownFilePreview(url: document.url)
                case .pdf:
                    PDFFilePreview(url: document.url)
                case .image:
                    LocalImagePreview(url: document.url)
                case .mindMap:
                    ContentUnavailableView(
                        String(localized: "Mind Map"),
                        systemImage: "point.3.connected.trianglepath.dotted",
                        description: Text(
                            String(localized: "The shared mind-map engine will be connected after the platform foundation is stable.")
                        )
                    )
                case .folder, .other:
                    ContentUnavailableView(
                        String(localized: "Select a Document"),
                        systemImage: "doc.text"
                    )
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Select a Document"),
                    systemImage: "doc.text",
                    description: Text(
                        String(localized: "Choose a note, PDF, image, or mind map from the file list.")
                    )
                )
            }
        }
        .navigationTitle(document?.name ?? "Leafspan")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MarkdownFilePreview: View {
    let url: URL

    @State private var text = ""
    @State private var failed = false

    var body: some View {
        ScrollView {
            Text(text)
                .textSelection(.enabled)
                .font(.body)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(LeafspanDesignMetrics.regularHorizontalPadding)
        }
        .overlay {
            if failed {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
        .task(id: url) {
            do {
                text = try String(contentsOf: url, encoding: .utf8)
                failed = false
            } catch {
                text = ""
                failed = true
            }
        }
    }
}

private struct LocalImagePreview: View {
    let url: URL

    var body: some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding()
            } else {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
    }
}

private struct PDFFilePreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}
