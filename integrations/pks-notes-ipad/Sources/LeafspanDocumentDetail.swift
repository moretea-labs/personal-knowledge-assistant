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

    @State private var document = LeafspanMarkdownDocumentState()
    @State private var isEditing = false
    @State private var loadFailed = false
    @State private var saveFailed = false

    var body: some View {
        Group {
            if isEditing {
                TextEditor(
                    text: Binding(
                        get: { document.draft },
                        set: { document.updateDraft($0) }
                    )
                )
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, LeafspanDesignMetrics.regularHorizontalPadding)
                .accessibilityLabel(String(localized: "Markdown Editor"))
            } else {
                ScrollView {
                    Text(renderedMarkdown)
                        .textSelection(.enabled)
                        .font(.body)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(LeafspanDesignMetrics.regularHorizontalPadding)
                }
            }
        }
        .overlay {
            if loadFailed {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
        .task(id: url) {
            do {
                document = try LeafspanMarkdownFileIO.load(from: url)
                loadFailed = false
                saveFailed = false
                isEditing = false
            } catch {
                document = LeafspanMarkdownDocumentState()
                loadFailed = true
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    isEditing.toggle()
                } label: {
                    Label(
                        isEditing ? String(localized: "Read") : String(localized: "Edit"),
                        systemImage: isEditing ? "book" : "square.and.pencil"
                    )
                }
                .disabled(loadFailed)

                if document.isDirty {
                    Button {
                        save()
                    } label: {
                        Label(String(localized: "Save"), systemImage: "square.and.arrow.down")
                    }
                }
            }
        }
        .alert(
            String(localized: "Unable to Save Document"),
            isPresented: $saveFailed
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        }
    }

    private var renderedMarkdown: AttributedString {
        (try? AttributedString(
            markdown: document.draft,
            options: .init(interpretedSyntax: .full)
        )) ?? AttributedString(document.draft)
    }

    private func save() {
        do {
            document = try LeafspanMarkdownFileIO.save(document)
            saveFailed = false
        } catch {
            saveFailed = true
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
