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
    let id: String
    let kind: LeafspanShareItemKind
    let defaultName: String
    let fileExtension: String
    let sourceURL: URL?
    let data: Data?
    let webURLString: String?

    init(
        id: String = UUID().uuidString,
        kind: LeafspanShareItemKind,
        defaultName: String,
        fileExtension: String,
        sourceURL: URL?,
        data: Data?,
        webURLString: String?
    ) {
        self.id = id
        self.kind = kind
        self.defaultName = defaultName
        self.fileExtension = fileExtension
        self.sourceURL = sourceURL
        self.data = data
        self.webURLString = webURLString
    }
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
    private var enqueuedPayloadIDs: Set<String> = []
    private nonisolated let stagingDirectoryURL: URL

    init(
        extensionContext: NSExtensionContext?,
        onCancel: @escaping () -> Void,
        onComplete: @escaping () -> Void
    ) {
        self.extensionContext = extensionContext
        self.onCancel = onCancel
        self.onComplete = onComplete
        self.stagingDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-share-staging-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: stagingDirectoryURL)
    }

    private func cleanupStagingDirectory() {
        try? FileManager.default.removeItem(at: stagingDirectoryURL)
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

        let stagingDir = stagingDirectoryURL
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            let snapshotTask = Task.detached(priority: .userInitiated) {
                LeafspanShareImportSharedStore.loadFoldersSnapshot()
            }
            let collected = await Self.extractPayloads(from: inputItems, stagingDirectory: stagingDir)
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
        cleanupStagingDirectory()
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
        let alreadyEnqueued = enqueuedPayloadIDs

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let enqueueTask = Task.detached(priority: .userInitiated) {
                    let total = Double(max(1, snapshotPayloads.count))
                    for (index, payload) in snapshotPayloads.enumerated() {
                        try Task.checkCancellation()
                        if alreadyEnqueued.contains(payload.id) {
                            let stepProgress = Double(index + 1) / total
                            await MainActor.run { [weak self] in
                                self?.progress = stepProgress
                            }
                            continue
                        }
                        let itemBaseName: String
                        if snapshotPayloads.count == 1, !baseNameInput.isEmpty {
                            itemBaseName = LeafspanShareImportSharedStore.sanitizedFilename(baseNameInput, fallback: payload.defaultName)
                        } else if !baseNameInput.isEmpty {
                            itemBaseName = LeafspanShareImportSharedStore.sanitizedFilename("\(baseNameInput) \(index + 1)", fallback: payload.defaultName)
                        } else {
                            itemBaseName = payload.defaultName
                        }

                        let ext = payload.fileExtension.isEmpty ? "md" : payload.fileExtension
                        let payloadFilename = LeafspanShareImportSharedStore.sanitizedFilename(
                            "\(itemBaseName).\(ext)",
                            fallback: "item.\(ext)"
                        )
                        let item = LeafspanShareInboxItem(
                            id: payload.id,
                            kind: payload.kind,
                            displayName: itemBaseName,
                            payloadFilename: payloadFilename,
                            targetFolderRelativePath: chosenFolder,
                            sourceURLString: payload.webURLString
                        )

                        if let data = payload.data {
                            try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: data)
                        } else if let sourceURL = payload.sourceURL {
                            try LeafspanShareImportSharedStore.enqueueItem(item, payloadSourceURL: sourceURL)
                        }

                        let stepProgress = Double(index + 1) / total
                        await MainActor.run { [weak self] in
                            self?.enqueuedPayloadIDs.insert(payload.id)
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
                self.cleanupStagingDirectory()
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

    private static func extractPayloads(
        from items: [NSExtensionItem],
        stagingDirectory: URL
    ) async -> [PreparedSharePayload] {
        var results: [PreparedSharePayload] = []
        var webTitle: String?
        var webEntries: [(urlString: String, defaultTitle: String?)] = []
        var seenWebURLs = Set<String>()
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
                   let payload = await loadFileOrDataPayload(
                       provider: provider,
                       typeIdentifier: UTType.pdf.identifier,
                       kind: .pdf,
                       fallbackName: String(localized: "Shared PDF"),
                       fallbackExt: "pdf",
                       stagingDirectory: stagingDirectory
                   ) {
                    results.append(payload)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                   let payload = await loadFileOrDataPayload(
                       provider: provider,
                       typeIdentifier: UTType.image.identifier,
                       kind: .image,
                       fallbackName: String(localized: "Shared Image"),
                       fallbackExt: "png",
                       stagingDirectory: stagingDirectory
                   ) {
                    results.append(payload)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let payload = await loadFileURLPayload(provider: provider, stagingDirectory: stagingDirectory) {
                    results.append(payload)
                    continue
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await loadURL(provider: provider, typeIdentifier: UTType.url.identifier),
                   !url.isFileURL {
                    if seenWebURLs.insert(url.absoluteString).inserted {
                        webEntries.append((url.absoluteString, url.host))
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

        if !webEntries.isEmpty {
            for (index, entry) in webEntries.enumerated() {
                let rawTitle = (index == 0 ? webTitle : nil) ?? entry.defaultTitle ?? String(localized: "Web Clip")
                let displayTitle = LeafspanShareImportSharedStore.sanitizedDisplayTitle(
                    rawTitle,
                    fallback: String(localized: "Web Clip")
                )
                let fileBaseName = LeafspanShareImportSharedStore.sanitizedFilename(
                    displayTitle,
                    fallback: String(localized: "Web Clip")
                )
                let md = LeafspanShareImportSharedStore.buildWebClipMarkdown(
                    title: displayTitle,
                    urlString: entry.urlString,
                    selectedText: index == 0 ? plainText : nil
                )
                results.append(PreparedSharePayload(
                    kind: .webClip,
                    defaultName: fileBaseName,
                    fileExtension: "md",
                    sourceURL: nil,
                    data: Data(md.utf8),
                    webURLString: entry.urlString
                ))
            }
        } else if results.isEmpty,
                  let plainText,
                  !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let firstLine = plainText
                .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                .first
                .map(String.init) ?? String(localized: "Shared Note")
            let displayTitle = LeafspanShareImportSharedStore.sanitizedDisplayTitle(
                String(firstLine.prefix(60)),
                fallback: String(localized: "Shared Note")
            )
            let fileBaseName = LeafspanShareImportSharedStore.sanitizedFilename(
                displayTitle,
                fallback: String(localized: "Shared Note")
            )
            let md = LeafspanShareImportSharedStore.buildWebClipMarkdown(
                title: displayTitle,
                urlString: nil,
                selectedText: plainText
            )
            results.append(PreparedSharePayload(
                kind: .markdown,
                defaultName: fileBaseName,
                fileExtension: "md",
                sourceURL: nil,
                data: Data(md.utf8),
                webURLString: nil
            ))
        }

        return results
    }

    private static func stageURL(_ sourceURL: URL, fallbackExt: String, in stagingDirectory: URL) -> URL? {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { sourceURL.stopAccessingSecurityScopedResource() }
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            let ext = sourceURL.pathExtension.isEmpty ? fallbackExt : sourceURL.pathExtension.lowercased()
            let stagedURL = stagingDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try fm.copyItem(at: sourceURL, to: stagedURL)
            return stagedURL
        } catch {
            return nil
        }
    }

    private static func loadFileURLPayload(
        provider: NSItemProvider,
        stagingDirectory: URL
    ) async -> PreparedSharePayload? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let rawURL: URL?
                if let url = item as? URL {
                    rawURL = url
                } else if let str = item as? String, let url = URL(string: str) {
                    rawURL = url
                } else {
                    rawURL = nil
                }
                guard let url = rawURL, url.isFileURL else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = url.pathExtension.lowercased()
                let resolvedExt = ext.isEmpty ? "bin" : ext
                guard let stagedURL = stageURL(url, fallbackExt: resolvedExt, in: stagingDirectory) else {
                    continuation.resume(returning: nil)
                    return
                }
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
                continuation.resume(returning: PreparedSharePayload(
                    kind: kind,
                    defaultName: name,
                    fileExtension: resolvedExt,
                    sourceURL: stagedURL,
                    data: nil,
                    webURLString: nil
                ))
            }
        }
    }

    private static func loadFileOrDataPayload(
        provider: NSItemProvider,
        typeIdentifier: String,
        kind: LeafspanShareItemKind,
        fallbackName: String,
        fallbackExt: String,
        stagingDirectory: URL
    ) async -> PreparedSharePayload? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    let ext = url.pathExtension.isEmpty ? fallbackExt : url.pathExtension.lowercased()
                    guard let stagedURL = stageURL(url, fallbackExt: ext, in: stagingDirectory) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let name = LeafspanShareImportSharedStore.sanitizedFilename(
                        url.deletingPathExtension().lastPathComponent,
                        fallback: fallbackName
                    )
                    continuation.resume(returning: PreparedSharePayload(
                        kind: kind,
                        defaultName: name,
                        fileExtension: ext,
                        sourceURL: stagedURL,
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
                } else if let url = item as? URL {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { url.stopAccessingSecurityScopedResource() }
                    }
                    if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(returning: nil)
                    }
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
