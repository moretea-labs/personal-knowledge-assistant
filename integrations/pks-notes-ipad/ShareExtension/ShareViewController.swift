import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var model: ShareImportViewModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let vm = ShareImportViewModel(
            extensionContext: extensionContext,
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            },
            onComplete: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )
        self.model = vm

        let hosting = UIHostingController(rootView: LeafspanShareSheetView(model: vm))
        hosting.view.backgroundColor = .clear
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hosting.didMove(toParent: self)

        vm.loadAttachments()
    }
}

private struct PreparedSharePayload: Sendable {
    let kind: LeafspanShareItemKind
    let defaultName: String
    let fileExtension: String
    let sourceURL: URL?
    let data: Data?
    let webURLString: String?
}

@MainActor
private final class ShareImportViewModel: ObservableObject {
    @Published var displayName: String = ""
    @Published var selectedFolderPath: String = ""
    @Published var folders: [LeafspanShareFolderOption] = []
    @Published var isLoading: Bool = true
    @Published var isSaving: Bool = false
    @Published var progress: Double = 0
    @Published var statusText: String?
    @Published var errorMessage: String?
    @Published private(set) var payloads: [PreparedSharePayload] = []

    private weak var extensionContext: NSExtensionContext?
    private let onCancel: () -> Void
    private let onComplete: () -> Void
    private var activeTask: Task<Void, Never>?

    init(
        extensionContext: NSExtensionContext?,
        onCancel: @escaping () -> Void,
        onComplete: @escaping () -> Void
    ) {
        self.extensionContext = extensionContext
        self.onCancel = onCancel
        self.onComplete = onComplete
    }

    var primaryKind: LeafspanShareItemKind {
        payloads.first?.kind ?? .file
    }

    var kindLabel: String {
        switch primaryKind {
        case .pdf: return String(localized: "PDF")
        case .image: return String(localized: "Image")
        case .webClip: return String(localized: "Web Clip Type")
        case .markdown: return String(localized: "Markdown")
        case .file: return String(localized: "File")
        }
    }

    func loadAttachments() {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem], !inputItems.isEmpty else {
            isLoading = false
            errorMessage = String(localized: "No supported content found.")
            return
        }
        isLoading = true
        errorMessage = nil
        statusText = String(localized: "Preparing shared content...")

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            let snapshotTask = Task.detached(priority: .userInitiated) {
                LeafspanShareImportSharedStore.loadFoldersSnapshot()
            }
            let collected = await Self.extractPayloads(from: inputItems)
            let snapshot = await withTaskCancellationHandler {
                await snapshotTask.value
            } onCancel: {
                snapshotTask.cancel()
            }
            guard !Task.isCancelled else { return }
            if let snapshot {
                self.folders = snapshot.folders
            }
            self.payloads = collected
            self.isLoading = false
            self.statusText = nil
            if let first = collected.first {
                self.displayName = first.defaultName
            } else {
                self.errorMessage = String(localized: "No supported content found.")
            }
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        onCancel()
    }

    func save() {
        guard !payloads.isEmpty, !isSaving else { return }
        isSaving = true
        progress = 0
        errorMessage = nil
        statusText = String(localized: "Saving to Leafspan...")

        let chosenFolder = LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(selectedFolderPath) ?? ""
        let baseNameInput = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshotPayloads = payloads

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let enqueueTask = Task.detached(priority: .userInitiated) {
                    let total = Double(max(1, snapshotPayloads.count))
                    for (index, payload) in snapshotPayloads.enumerated() {
                        try Task.checkCancellation()
                        let itemBaseName: String
                        if snapshotPayloads.count == 1, !baseNameInput.isEmpty {
                            itemBaseName = LeafspanShareImportSharedStore.sanitizedFilename(baseNameInput, fallback: payload.defaultName)
                        } else if !baseNameInput.isEmpty {
                            itemBaseName = LeafspanShareImportSharedStore.sanitizedFilename("\(baseNameInput) \(index + 1)", fallback: payload.defaultName)
                        } else {
                            itemBaseName = payload.defaultName
                        }

                        let ext = payload.fileExtension.isEmpty ? "md" : payload.fileExtension
                        let payloadFilename = "\(itemBaseName).\(ext)"
                        let item = LeafspanShareInboxItem(
                            kind: payload.kind,
                            displayName: itemBaseName,
                            payloadFilename: payloadFilename,
                            targetFolderRelativePath: chosenFolder,
                            sourceURLString: payload.webURLString
                        )

                        if let data = payload.data {
                            try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: data)
                        } else if let sourceURL = payload.sourceURL {
                            let scoped = sourceURL.startAccessingSecurityScopedResource()
                            defer {
                                if scoped { sourceURL.stopAccessingSecurityScopedResource() }
                            }
                            try LeafspanShareImportSharedStore.enqueueItem(item, payloadSourceURL: sourceURL)
                        }

                        let stepProgress = Double(index + 1) / total
                        await MainActor.run { [weak self] in
                            self?.progress = stepProgress
                        }
                    }
                }
                try await withTaskCancellationHandler {
                    try await enqueueTask.value
                } onCancel: {
                    enqueueTask.cancel()
                }

                self.isSaving = false
                self.statusText = String(localized: "Saved to Leafspan.")
                self.onComplete()
            } catch is CancellationError {
                self.isSaving = false
            } catch {
                self.isSaving = false
                self.statusText = nil
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private static func extractPayloads(from items: [NSExtensionItem]) async -> [PreparedSharePayload] {
        var results: [PreparedSharePayload] = []
        var webTitle: String?
        var webURLString: String?
        var plainText: String?

        for item in items {
            if let attrTitle = item.attributedTitle?.string.trimmingCharacters(in: .whitespacesAndNewlines), !attrTitle.isEmpty {
                webTitle = attrTitle
            }
            if let attrText = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !attrText.isEmpty {
                plainText = attrText
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier),
                   let payload = await loadFileOrDataPayload(provider: provider, typeIdentifier: UTType.pdf.identifier, kind: .pdf, fallbackName: String(localized: "Shared PDF"), fallbackExt: "pdf") {
                    results.append(payload)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                   let payload = await loadFileOrDataPayload(provider: provider, typeIdentifier: UTType.image.identifier, kind: .image, fallbackName: String(localized: "Shared Image"), fallbackExt: "png") {
                    results.append(payload)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let url = await loadURL(provider: provider, typeIdentifier: UTType.fileURL.identifier),
                   url.isFileURL {
                    let ext = url.pathExtension.lowercased()
                    let kind: LeafspanShareItemKind
                    switch ext {
                    case "pdf": kind = .pdf
                    case "png", "jpg", "jpeg", "heic", "webp", "gif": kind = .image
                    case "md", "markdown", "txt": kind = .markdown
                    default: kind = .file
                    }
                    let name = LeafspanShareImportSharedStore.sanitizedFilename(
                        url.deletingPathExtension().lastPathComponent,
                        fallback: String(localized: "Shared File")
                    )
                    results.append(PreparedSharePayload(
                        kind: kind,
                        defaultName: name,
                        fileExtension: ext.isEmpty ? "bin" : ext,
                        sourceURL: url,
                        data: nil,
                        webURLString: nil
                    ))
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await loadURL(provider: provider, typeIdentifier: UTType.url.identifier),
                   !url.isFileURL {
                    webURLString = url.absoluteString
                    if webTitle == nil {
                        webTitle = url.host ?? String(localized: "Web Clip")
                    }
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await loadText(provider: provider) {
                    if plainText == nil {
                        plainText = text
                    } else if let existing = plainText {
                        plainText = existing + "\n\n" + text
                    }
                }
            }
        }

        if results.isEmpty {
            if let webURLString {
                let title = LeafspanShareImportSharedStore.sanitizedFilename(
                    webTitle ?? String(localized: "Web Clip"),
                    fallback: String(localized: "Web Clip")
                )
                let md = LeafspanShareImportSharedStore.buildWebClipMarkdown(
                    title: title,
                    urlString: webURLString,
                    selectedText: plainText
                )
                results.append(PreparedSharePayload(
                    kind: .webClip,
                    defaultName: title,
                    fileExtension: "md",
                    sourceURL: nil,
                    data: Data(md.utf8),
                    webURLString: webURLString
                ))
            } else if let plainText, !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let firstLine = plainText
                    .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                    .first
                    .map(String.init) ?? String(localized: "Shared Note")
                let title = LeafspanShareImportSharedStore.sanitizedFilename(
                    String(firstLine.prefix(60)),
                    fallback: String(localized: "Shared Note")
                )
                let md = LeafspanShareImportSharedStore.buildWebClipMarkdown(
                    title: title,
                    urlString: nil,
                    selectedText: plainText
                )
                results.append(PreparedSharePayload(
                    kind: .markdown,
                    defaultName: title,
                    fileExtension: "md",
                    sourceURL: nil,
                    data: Data(md.utf8),
                    webURLString: nil
                ))
            }
        }

        return results
    }

    private static func loadFileOrDataPayload(
        provider: NSItemProvider,
        typeIdentifier: String,
        kind: LeafspanShareItemKind,
        fallbackName: String,
        fallbackExt: String
    ) async -> PreparedSharePayload? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    let name = LeafspanShareImportSharedStore.sanitizedFilename(
                        url.deletingPathExtension().lastPathComponent,
                        fallback: fallbackName
                    )
                    let ext = url.pathExtension.isEmpty ? fallbackExt : url.pathExtension.lowercased()
                    continuation.resume(returning: PreparedSharePayload(
                        kind: kind,
                        defaultName: name,
                        fileExtension: ext,
                        sourceURL: url,
                        data: nil,
                        webURLString: nil
                    ))
                } else if let image = item as? UIImage, let data = image.pngData() {
                    continuation.resume(returning: PreparedSharePayload(
                        kind: .image,
                        defaultName: fallbackName,
                        fileExtension: "png",
                        sourceURL: nil,
                        data: data,
                        webURLString: nil
                    ))
                } else if let data = item as? Data {
                    continuation.resume(returning: PreparedSharePayload(
                        kind: kind,
                        defaultName: fallbackName,
                        fileExtension: fallbackExt,
                        sourceURL: nil,
                        data: data,
                        webURLString: nil
                    ))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func loadURL(provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func loadText(provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let url = item as? URL, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private struct LeafspanShareSheetView: View {
    @ObservedObject var model: ShareImportViewModel

    var body: some View {
        NavigationStack {
            Form {
                if model.isLoading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(model.statusText ?? String(localized: "Preparing shared content..."))
                            .foregroundStyle(.secondary)
                    }
                } else if let errorMessage = model.errorMessage, model.payloads.isEmpty {
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        TextField(String(localized: "Name"), text: $model.displayName)
                            .disabled(model.isSaving)

                        Picker(String(localized: "Folder"), selection: $model.selectedFolderPath) {
                            Text(String(localized: "Workspace Root")).tag("")
                            ForEach(model.folders) { folder in
                                Text(folder.displayName).tag(folder.relativePath)
                            }
                        }
                        .disabled(model.isSaving)
                    } footer: {
                        if model.payloads.count > 1 {
                            Text("\(model.payloads.count) · \(model.kindLabel)")
                        } else {
                            Text(model.kindLabel)
                        }
                    }

                    if model.isSaving {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(value: model.progress)
                                Text(model.statusText ?? String(localized: "Saving to Leafspan..."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let errorMessage = model.errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                                .font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Save to Leafspan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        model.cancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        model.save()
                    }
                    .disabled(model.isLoading || model.isSaving || model.payloads.isEmpty)
                }
            }
        }
    }
}
