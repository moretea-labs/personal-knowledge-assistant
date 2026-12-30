import Foundation

/// Integrity check result for a `.leafnote` package directory, detecting torn
/// file-by-file cloud sync states (e.g., manifest present while layer payloads
/// are missing or evicted).
public struct LeafspanInkPackageIntegrityReport: Equatable, Sendable {
    public let manifestPresent: Bool
    public let missingLayerIDs: [LeafspanInkLayerID]
    public let evictedLayerIDs: [LeafspanInkLayerID]
    public let hasUnresolvedConflicts: Bool

    public var isComplete: Bool {
        manifestPresent
            && missingLayerIDs.isEmpty
            && evictedLayerIDs.isEmpty
            && !hasUnresolvedConflicts
    }

    public init(
        manifestPresent: Bool,
        missingLayerIDs: [LeafspanInkLayerID],
        evictedLayerIDs: [LeafspanInkLayerID],
        hasUnresolvedConflicts: Bool
    ) {
        self.manifestPresent = manifestPresent
        self.missingLayerIDs = missingLayerIDs
        self.evictedLayerIDs = evictedLayerIDs
        self.hasUnresolvedConflicts = hasUnresolvedConflicts
    }
}

/// File-based persistence for one Ink document package.
///
/// The package owns a small JSON manifest plus opaque layer payloads and optional
/// previews. It is intentionally not a database and does not prescribe a public
/// document extension; platform hosts decide where the package lives.
public actor LeafspanInkPackageStore: LeafspanInkLayerStore {
    public static let maxBackgroundTemplateBytes = 25 * 1024 * 1024

    public enum Failure: LocalizedError, Sendable {
        case invalidPackage
        case unsupportedSchema
        case invalidIdentifier
        case cloudPlaceholderEvicted
        case invalidTemplatePDF
        case templateTooLarge

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .invalidPackage:
                language.localized(
                    en: "The Ink package is invalid.",
                    zh: "手写笔迹文档包无效。",
                    ja: "インクパッケージが無効です。"
                )
            case .unsupportedSchema:
                language.localized(
                    en: "The Ink package uses an unsupported schema version.",
                    zh: "手写笔迹文档包使用了不受支持的结构版本。",
                    ja: "インクパッケージは非対応のスキーマバージョンを使用しています。"
                )
            case .invalidIdentifier:
                language.localized(
                    en: "The Ink package contains an invalid page or layer identifier.",
                    zh: "手写笔迹文档包包含无效的页面或图层标识符。",
                    ja: "インクパッケージに無効なページまたはレイヤー識別子が含まれています。"
                )
            case .cloudPlaceholderEvicted:
                language.localized(
                    en: "The Ink package is stored in the cloud and has not finished downloading yet.",
                    zh: "手写笔迹文档包存储在云端，尚未下载完成。",
                    ja: "インクパッケージはクラウドに保存されており、まだダウンロードが完了していません。"
                )
            case .invalidTemplatePDF:
                language.localized(
                    en: "The selected file is not a valid PDF template.",
                    zh: "所选文件不是有效的 PDF 模板。",
                    ja: "選択されたファイルは有効な PDF テンプレートではありません。"
                )
            case .templateTooLarge:
                language.localized(
                    en: "PDF template exceeds the 25 MB limit.",
                    zh: "PDF 模板超出 25 MB 上限。",
                    ja: "PDF テンプレートが 25 MB の上限を超えています。"
                )
            }
        }
    }

    private let rootURL: URL
    private let fileManager: FileManager

    public init(
        rootURL: URL,
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public func loadDocument() throws -> LeafspanInkDocumentDescriptor? {
        let manifest = try validatedContainedURL(manifestURL)
        guard fileManager.fileExists(atPath: manifest.path) else {
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifest, fileManager: fileManager) {
                throw Failure.cloudPlaceholderEvicted
            }
            return nil
        }

        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: manifest, fileManager: fileManager)
        let descriptor = try JSONDecoder().decode(
            LeafspanInkDocumentDescriptor.self,
            from: data
        )
        guard descriptor.schemaVersion == LeafspanInkDocumentDescriptor.currentSchemaVersion else {
            throw Failure.unsupportedSchema
        }
        try validate(descriptor)
        return descriptor
    }

    public func saveDocument(
        _ descriptor: LeafspanInkDocumentDescriptor
    ) throws {
        guard descriptor.schemaVersion == LeafspanInkDocumentDescriptor.currentSchemaVersion else {
            throw Failure.unsupportedSchema
        }
        try validate(descriptor)
        let manifest = try validatedContainedURL(manifestURL)
        if !fileManager.fileExists(atPath: manifest.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifest, fileManager: fileManager) {
            throw Failure.cloudPlaceholderEvicted
        }
        try ensurePackageDirectories()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(descriptor)
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: manifest, fileManager: fileManager)
    }

    /// Saves a new document descriptor and seeds empty payload files for every
    /// declared layer so package integrity verification passes immediately.
    public func createDocument(
        _ descriptor: LeafspanInkDocumentDescriptor
    ) async throws {
        try saveDocument(descriptor)
        for layer in descriptor.layers {
            try await savePayload(Data(), for: layer)
        }
    }

    public func loadPayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws -> Data? {
        try loadContainedData(at: try payloadURL(for: layer))
    }

    public func savePayload(
        _ payload: Data,
        for layer: LeafspanInkLayerDescriptor
    ) async throws {
        try saveContainedData(payload, to: try payloadURL(for: layer))
    }

    public func deletePayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws {
        try deleteContainedFileIfPresent(at: try payloadURL(for: layer))
    }

    public func loadPreview(
        pageID: LeafspanInkPageID,
        format: LeafspanInkPreviewFormat
    ) throws -> Data? {
        try loadContainedData(at: try previewURL(pageID: pageID, format: format))
    }

    public func savePreview(
        _ data: Data,
        pageID: LeafspanInkPageID,
        format: LeafspanInkPreviewFormat
    ) throws {
        try saveContainedData(data, to: try previewURL(pageID: pageID, format: format))
    }

    public func loadBackgroundTemplatePDF() throws -> Data? {
        try loadContainedData(at: backgroundTemplateURL)
    }

    public func saveBackgroundTemplatePDF(_ data: Data) throws {
        guard !data.isEmpty, data.starts(with: Array("%PDF-".utf8)) else {
            throw Failure.invalidTemplatePDF
        }
        guard data.count <= Self.maxBackgroundTemplateBytes else {
            throw Failure.templateTooLarge
        }
        let safeTemplates = try validatedContainedURL(templatesURL)
        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(try validatedPackageRoot(), fileManager: fileManager)
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: safeTemplates,
            withIntermediateDirectories: true,
            forceCoordination: needsCoordination,
            fileManager: fileManager
        )
        try saveContainedData(data, to: backgroundTemplateURL)
    }

    public func deleteBackgroundTemplatePDF() throws {
        try deleteContainedFileIfPresent(at: backgroundTemplateURL)
    }

    private func deleteContainedFileIfPresent(at candidateURL: URL) throws {
        let url = try validatedContainedURL(candidateURL)
        if fileManager.fileExists(atPath: url.path) {
            if LeafspanCloudFileInspector.isCloudBackedURL(url, fileManager: fileManager) {
                try coordinatedDelete(at: url)
            } else {
                try fileManager.removeItem(at: url)
            }
        }
        let placeholder = try validatedContainedURL(
            LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: url)
        )
        if fileManager.fileExists(atPath: placeholder.path) {
            if LeafspanCloudFileInspector.isCloudBackedURL(placeholder, fileManager: fileManager) {
                try coordinatedDelete(at: placeholder)
            } else {
                try fileManager.removeItem(at: placeholder)
            }
        }
    }

    public func verifyPackageIntegrity() throws -> LeafspanInkPackageIntegrityReport {
        let manifest = try validatedContainedURL(manifestURL)
        var hasConflicts = LeafspanCloudConflictDetector.hasUnresolvedCloudConflicts(at: manifest)
        guard fileManager.fileExists(atPath: manifest.path),
              !LeafspanCloudFileInspector.isDataless(manifest) else {
            return LeafspanInkPackageIntegrityReport(
                manifestPresent: false,
                missingLayerIDs: [],
                evictedLayerIDs: [],
                hasUnresolvedConflicts: hasConflicts
            )
        }

        let descriptor = try loadDocument()
        guard let descriptor else {
            return LeafspanInkPackageIntegrityReport(
                manifestPresent: false,
                missingLayerIDs: [],
                evictedLayerIDs: [],
                hasUnresolvedConflicts: hasConflicts
            )
        }

        var missing: [LeafspanInkLayerID] = []
        var evicted: [LeafspanInkLayerID] = []
        for layer in descriptor.layers {
            let url = try validatedContainedURL(try payloadURL(for: layer))
            if LeafspanCloudConflictDetector.hasUnresolvedCloudConflicts(at: url) {
                hasConflicts = true
            }
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager) {
                evicted.append(layer.id)
            } else if !fileManager.fileExists(atPath: url.path) {
                missing.append(layer.id)
            }
        }

        return LeafspanInkPackageIntegrityReport(
            manifestPresent: true,
            missingLayerIDs: missing,
            evictedLayerIDs: evicted,
            hasUnresolvedConflicts: hasConflicts
        )
    }

    private var manifestURL: URL {
        rootURL.appendingPathComponent("manifest.json", isDirectory: false)
    }

    private var layersURL: URL {
        rootURL.appendingPathComponent("layers", isDirectory: true)
    }

    private var previewsURL: URL {
        rootURL.appendingPathComponent("previews", isDirectory: true)
    }

    private var templatesURL: URL {
        rootURL.appendingPathComponent("templates", isDirectory: true)
    }

    private var backgroundTemplateURL: URL {
        templatesURL.appendingPathComponent("background.pdf", isDirectory: false)
    }

    private func validatedPackageRoot() throws -> URL {
        guard rootURL.path != "/" else {
            throw Failure.invalidPackage
        }
        return try LeafspanPathSecurity.validateContainedURL(
            rootURL,
            in: rootURL.deletingLastPathComponent(),
            allowSymlinks: false,
            fileManager: fileManager
        ).get()
    }

    private func validatedContainedURL(_ url: URL) throws -> URL {
        let packageRoot = try validatedPackageRoot()
        return try LeafspanPathSecurity.validateContainedURL(
            url,
            in: packageRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ).get()
    }

    private func loadContainedData(at candidateURL: URL) throws -> Data? {
        let url = try validatedContainedURL(candidateURL)
        guard fileManager.fileExists(atPath: url.path) else {
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager) {
                throw Failure.cloudPlaceholderEvicted
            }
            return nil
        }
        return try LeafspanCoordinatedFileIO.coordinatedRead(from: url, fileManager: fileManager)
    }

    private func saveContainedData(_ data: Data, to candidateURL: URL) throws {
        let url = try validatedContainedURL(candidateURL)
        if !fileManager.fileExists(atPath: url.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager) {
            throw Failure.cloudPlaceholderEvicted
        }
        try ensurePackageDirectories()
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url, fileManager: fileManager)
    }

    private func coordinatedDelete(at url: URL) throws {
        let packageRoot = try validatedPackageRoot()
        let fm = fileManager
        var coordinationError: NSError?
        var deleteError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in
            do {
                _ = try LeafspanPathSecurity.validateContainedURL(
                    coordinatedURL,
                    in: packageRoot,
                    allowSymlinks: false,
                    fileManager: fm
                ).get()
                if fm.fileExists(atPath: coordinatedURL.path) {
                    try fm.removeItem(at: coordinatedURL)
                }
            } catch {
                deleteError = error
            }
        }
        if let deleteError { throw deleteError }
        if let coordinationError { throw coordinationError }
    }

    private func ensurePackageDirectories() throws {
        let safeRoot = try validatedPackageRoot()
        let safeLayers = try validatedContainedURL(layersURL)
        let safePreviews = try validatedContainedURL(previewsURL)
        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(safeRoot, fileManager: fileManager)
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: safeRoot,
            withIntermediateDirectories: true,
            forceCoordination: needsCoordination,
            fileManager: fileManager
        )
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: safeLayers,
            withIntermediateDirectories: true,
            forceCoordination: needsCoordination,
            fileManager: fileManager
        )
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: safePreviews,
            withIntermediateDirectories: true,
            forceCoordination: needsCoordination,
            fileManager: fileManager
        )
    }

    private func payloadURL(
        for layer: LeafspanInkLayerDescriptor
    ) throws -> URL {
        let filename = try safeFilename(layer.id.rawValue)
        return layersURL
            .appendingPathComponent(filename, isDirectory: false)
            .appendingPathExtension("ink")
    }

    private func previewURL(
        pageID: LeafspanInkPageID,
        format: LeafspanInkPreviewFormat
    ) throws -> URL {
        let filename = try safeFilename(pageID.rawValue)
        return previewsURL
            .appendingPathComponent(filename, isDirectory: false)
            .appendingPathExtension(format.rawValue)
    }

    private func validate(
        _ descriptor: LeafspanInkDocumentDescriptor
    ) throws {
        let pageIDs = Set(descriptor.pages.map(\.id))
        guard pageIDs.count == descriptor.pages.count else {
            throw Failure.invalidPackage
        }

        let layerIDs = Set(descriptor.layers.map(\.id))
        guard layerIDs.count == descriptor.layers.count else {
            throw Failure.invalidPackage
        }

        for page in descriptor.pages {
            _ = try safeFilename(page.id.rawValue)
        }

        for layer in descriptor.layers {
            _ = try safeFilename(layer.id.rawValue)
            guard pageIDs.contains(layer.pageID) else {
                throw Failure.invalidPackage
            }
        }
    }

    private func safeFilename(_ identifier: String) throws -> String {
        guard !identifier.isEmpty,
              identifier.utf8.count <= 180 else {
            throw Failure.invalidIdentifier
        }

        let encoded = Data(identifier.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")

        guard !encoded.isEmpty,
              encoded.utf8.count <= 240 else {
            throw Failure.invalidIdentifier
        }
        return encoded
    }
}
