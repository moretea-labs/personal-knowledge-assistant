import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct LeafspanDocumentDetail: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?

    var body: some View {
        Group {
            if let document {
                switch document.kind {
                case .markdown:
                    MarkdownFilePreview(url: document.url)
                case .pdf:
                    PDFFilePreview(url: document.url, workspaceRoot: workspaceRoot)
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

private struct PDFFilePreview: View {
    let url: URL
    let workspaceRoot: URL?

    @State private var document: PDFDocument?
    @State private var currentPage = 1
    @State private var loadFailed = false
    @State private var copiedReference = false

    var body: some View {
        Group {
            if let document {
                PDFKitReader(
                    document: document,
                    currentPage: $currentPage
                )
            } else if loadFailed {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .task(id: url) {
            document = nil
            loadFailed = false
            currentPage = 1
            if let loaded = PDFDocument(url: url), loaded.pageCount > 0 {
                document = loaded
            } else {
                loadFailed = true
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let document {
                    Text(
                        String(
                            format: String(localized: "Page %d of %d"),
                            currentPage,
                            document.pageCount
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if pageReference != nil {
                        Button {
                            copyPageReference()
                        } label: {
                            Label(
                                copiedReference
                                    ? String(localized: "Copied")
                                    : String(localized: "Copy Page Reference"),
                                systemImage: copiedReference
                                    ? "checkmark"
                                    : "link"
                            )
                        }
                    }
                }
            }
        }
    }

    private var pageReference: String? {
        guard let workspaceRoot else { return nil }
        return LeafspanPDFPageReference.markdown(
            for: url,
            page: currentPage,
            root: workspaceRoot
        )
    }

    private func copyPageReference() {
        guard let pageReference else { return }
        UIPasteboard.general.string = pageReference
        copiedReference = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedReference = false
        }
    }
}

private struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(currentPage: $currentPage)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.currentPage = $currentPage
        if view.document !== document {
            view.document = document
            if let firstPage = document.page(at: max(0, currentPage - 1)) {
                view.go(to: firstPage)
            }
            context.coordinator.publishPage(from: view)
        }
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        var currentPage: Binding<Int>
        private weak var view: PDFView?
        private var token: NSObjectProtocol?

        init(currentPage: Binding<Int>) {
            self.currentPage = currentPage
        }

        func attach(to view: PDFView) {
            self.view = view
            token = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                guard let self, let view else { return }
                self.publishPage(from: view)
            }
        }

        func detach() {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
            token = nil
            view = nil
        }

        func publishPage(from view: PDFView) {
            guard let document = view.document,
                  let page = view.currentPage else {
                return
            }
            let value = document.index(for: page) + 1
            if currentPage.wrappedValue != value {
                currentPage.wrappedValue = value
            }
        }
    }
}
