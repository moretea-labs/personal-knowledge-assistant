import Foundation

/// File-based persistence for one Ink document package.
///
/// The package owns a small JSON manifest plus opaque layer payloads and optional
/// previews. It is intentionally not a database and does not prescribe a public
/// document extension; platform hosts decide where the package lives.
public actor LeafspanInkPackageStore: LeafspanInkLayerStore {
    public enum Failure: LocalizedError, Sendable {
        case invalidPackage
        case unsupportedSchema
        case invalidIdentifier

        public var errorDescription: String? {
            switch self {
            case .invalidPackage:
                "The Ink package is invalid."
            case .unsupportedSchema:
                "The Ink package uses an unsupported schema version."
            case .invalidIdentifier:
                "The Ink package contains an invalid page or layer identifier."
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
        let manifest = manifestURL
        guard fileManager.fileExists(atPath: manifest.path) else {
            return nil
        }

        let data = try Data(contentsOf: manifest)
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
        try ensurePackageDirectories()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(descriptor)
        try data.write(to: manifestURL, options: .atomic)
    }

    public func loadPayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws -> Data? {
        let url = try payloadURL(for: layer)
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        return try Data(contentsOf: url)
    }

    public func savePayload(
        _ payload: Data,
        for layer: LeafspanInkLayerDescriptor
    ) async throws {
        try ensurePackageDirectories()
        let url = try payloadURL(for: layer)
        try payload.write(to: url, options: .atomic)
    }

    public func deletePayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws {
        let url = try payloadURL(for: layer)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    public func loadPreview(
        pageID: LeafspanInkPageID,
        format: LeafspanInkPreviewFormat
    ) throws -> Data? {
        let url = try previewURL(pageID: pageID, format: format)
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        return try Data(contentsOf: url)
    }

    public func savePreview(
        _ data: Data,
        pageID: LeafspanInkPageID,
        format: LeafspanInkPreviewFormat
    ) throws {
        try ensurePackageDirectories()
        let url = try previewURL(pageID: pageID, format: format)
        try data.write(to: url, options: .atomic)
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

    private func ensurePackageDirectories() throws {
        try fileManager.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: layersURL,
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: previewsURL,
            withIntermediateDirectories: true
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
              identifier.utf8.count <= 512 else {
            throw Failure.invalidIdentifier
        }

        let encoded = Data(identifier.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")

        guard !encoded.isEmpty else {
            throw Failure.invalidIdentifier
        }
        return encoded
    }
}
