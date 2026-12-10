import Foundation

struct EmbeddedPKSDocument: Sendable {
    let sourceId: String
    let sourceType: String
    let sourceName: String
    let rootURI: String
    let uri: String
    let title: String
    let text: String?
    let createdAt: String?
    let modifiedAt: String?
    let documentType: String
    let tags: [String]
    let indexStatus: String?

    init(
        sourceId: String,
        sourceType: String = "local",
        sourceName: String,
        rootURI: String,
        uri: String,
        title: String,
        text: String?,
        createdAt: String? = nil,
        modifiedAt: String? = nil,
        documentType: String = "generic",
        tags: [String] = [],
        indexStatus: String? = nil
    ) {
        self.sourceId = sourceId
        self.sourceType = sourceType
        self.sourceName = sourceName
        self.rootURI = rootURI
        self.uri = uri
        self.title = title
        self.text = text
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.documentType = documentType
        self.tags = tags
        self.indexStatus = indexStatus
    }
}

struct EmbeddedPKSStorageMaintenance: Decodable, Sendable, Equatable {
    let pageSize: UInt64
    let pageCount: UInt64
    let freelistCount: UInt64
    let reclaimableBytes: UInt64
    let walBytesBefore: UInt64
    let walBytesAfter: UInt64
    let checkpoint: String
    let compaction: String?
    let indexGeneration: Int64?
}

struct EmbeddedPKSFinalizeReport: Sendable, Equatable {
    let deleted: Int
    let maintenance: EmbeddedPKSStorageMaintenance?
}

struct EmbeddedPKSRecoveryResult: Decodable, Sendable, Equatable {
    let contractVersion: Int
    let recovered: Bool
    let quarantinedPath: String?
}

struct EmbeddedPKSIntegrityResult: Decodable, Sendable, Equatable {
    let contractVersion: Int
    let healthy: Bool
    let detail: String
}

struct EmbeddedPKSPurgeSourceResult: Decodable, Sendable, Equatable {
    let contractVersion: Int
    let sourceId: String
    let purgedDocuments: Int
    let purgedChunks: Int
    let purgedSyncStates: Int
    let maintenance: EmbeddedPKSStorageMaintenance?
}

struct EmbeddedPKSExpiredIndexPurgeResult: Decodable, Sendable, Equatable {
    let contractVersion: Int
    let purgedDocuments: Int
    let purgedChunks: Int
    let purgedSyncStates: Int
}

struct EmbeddedPKSIndexVersion: Decodable, Sendable, Equatable {
    let schemaVersion: UInt32
    let parserVersion: UInt32
    let chunkMaxChars: Int
    let chunkOverlapChars: Int
    let embeddingProvider: String
    let embeddingDimensions: Int
    let tokenizer: String
    let indexGeneration: Int64
}

struct EmbeddedPKSIndexVersionStatus: Decodable, Sendable, Equatable {
    let contractVersion: Int
    let version: EmbeddedPKSIndexVersion
    let configFingerprint: String
    let previousFingerprint: String?
    let invalidationScope: String
    let pendingReindexCount: Int
}

enum EmbeddedPKSCoreError: Error {
    case unavailable
    case openFailed
    case invalidRequest
    case operationFailed
    case unsupportedContract
}

#if canImport(PKSCore)
import PKSCore

actor EmbeddedPKSCore {
    static let isAvailable = true

    private struct SearchEnvelope: Decodable {
        let contractVersion: Int
        let results: [SearchHit]
    }

    private struct SearchRequest: Encodable {
        let contractVersion = 1
        let query: String
        let mode: String
        let source: String?
        let limit: Int
        let excludeUri: String?
    }

    private struct IndexRequest: Encodable {
        let contractVersion = 1
        let sourceId: String
        let sourceType: String
        let sourceName: String
        let rootUri: String
        let uri: String
        let title: String
        let text: String?
        let createdAt: String?
        let modifiedAt: String?
        let documentType: String
        let tags: [String]
        let indexStatus: String?
    }

    private struct IndexResponse: Decodable {
        let contractVersion: Int
        let documentId: String
        let changed: Bool
        let indexStatus: String
    }

    private struct FinalizeRequest: Encodable {
        let contractVersion = 1
        let sourceId: String
        let seenUris: [String]
    }

    private struct FinalizeResponse: Decodable {
        let contractVersion: Int
        let sourceId: String
        let deleted: Int
        let maintenance: EmbeddedPKSStorageMaintenance?
    }

    private struct PurgeSourceRequest: Encodable {
        let contractVersion = 1
        let sourceId: String
    }

    private struct MaintainStorageRequest: Encodable {
        let contractVersion = 1
        let availableDiskBytes: UInt64?
    }

    private struct MaintainStorageResponse: Decodable {
        let contractVersion: Int
        let maintenance: EmbeddedPKSStorageMaintenance
    }

    private struct PurgeExpiredRequest: Encodable {
        let contractVersion = 1
        let retentionDays: UInt32
    }

    private let handle: OpaquePointer
    nonisolated let databaseFileURL: URL
    private let databaseDirectoryURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(databaseURL: URL) throws {
        guard let opened = databaseURL.path.withCString({ pks_open_embedded($0) }) else {
            throw EmbeddedPKSCoreError.openFailed
        }
        handle = opened
        databaseFileURL = databaseURL
        databaseDirectoryURL = databaseURL.deletingLastPathComponent()
    }

    deinit {
        pks_close(handle)
    }

    static func recoverIfCorrupt(databaseURL: URL) throws -> EmbeddedPKSRecoveryResult {
        guard let raw = databaseURL.path.withCString({ pks_recover_embedded_json($0) }) else {
            throw EmbeddedPKSCoreError.operationFailed
        }
        defer { pks_string_free(raw) }
        let data = Data(String(cString: raw).utf8)
        let result = try JSONDecoder().decode(EmbeddedPKSRecoveryResult.self, from: data)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result
    }

    static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        guard let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw EmbeddedPKSCoreError.openFailed
        }
        return applicationSupport
            .appendingPathComponent("Leafspan", isDirectory: true)
            .appendingPathComponent("PKS", isDirectory: true)
            .appendingPathComponent("knowledge.db", isDirectory: false)
    }

    func search(
        _ query: String,
        mode: String = "auto",
        source: String? = nil,
        limit: Int = 40,
        excludeURI: String? = nil
    ) throws -> [SearchHit] {
        let request = SearchRequest(
            query: query,
            mode: mode,
            source: source,
            limit: limit,
            excludeUri: excludeURI
        )
        let data = try encoder.encode(request)
        let response = try call(data, using: pks_search_json)
        let envelope = try decoder.decode(SearchEnvelope.self, from: response)
        guard envelope.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return envelope.results
    }

    @discardableResult
    func index(_ document: EmbeddedPKSDocument) throws -> Bool {
        let request = IndexRequest(
            sourceId: document.sourceId,
            sourceType: document.sourceType,
            sourceName: document.sourceName,
            rootUri: document.rootURI,
            uri: document.uri,
            title: document.title,
            text: document.text,
            createdAt: document.createdAt,
            modifiedAt: document.modifiedAt,
            documentType: document.documentType,
            tags: document.tags,
            indexStatus: document.indexStatus
        )
        let response = try call(encoder.encode(request), using: pks_index_document_json)
        let result = try decoder.decode(IndexResponse.self, from: response)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result.changed
    }

    @discardableResult
    func finalize(sourceId: String, seenURIs: [String]) throws -> Int {
        try finalizeWithReport(sourceId: sourceId, seenURIs: seenURIs).deleted
    }

    func finalizeWithReport(sourceId: String, seenURIs: [String]) throws -> EmbeddedPKSFinalizeReport {
        let request = FinalizeRequest(sourceId: sourceId, seenUris: seenURIs)
        let response = try call(encoder.encode(request), using: pks_finalize_source_json)
        let result = try decoder.decode(FinalizeResponse.self, from: response)
        guard result.contractVersion == 1, result.sourceId == sourceId else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return EmbeddedPKSFinalizeReport(
            deleted: result.deleted,
            maintenance: result.maintenance
        )
    }

    @discardableResult
    func purgeSource(sourceId: String) throws -> EmbeddedPKSPurgeSourceResult {
        let request = PurgeSourceRequest(sourceId: sourceId)
        let response = try call(encoder.encode(request), using: pks_purge_source_json)
        let result = try decoder.decode(EmbeddedPKSPurgeSourceResult.self, from: response)
        guard result.contractVersion == 1, result.sourceId == sourceId else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result
    }

    func maintainStorage() throws -> EmbeddedPKSStorageMaintenance {
        let available = try? databaseDirectoryURL
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
            .flatMap { $0 >= 0 ? UInt64($0) : nil }
        let request = MaintainStorageRequest(availableDiskBytes: available)
        let response = try call(encoder.encode(request), using: pks_maintain_storage_json)
        let result = try decoder.decode(MaintainStorageResponse.self, from: response)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result.maintenance
    }

    @discardableResult
    func purgeExpiredIndexData(retentionDays: UInt32 = 30) throws -> EmbeddedPKSExpiredIndexPurgeResult {
        let request = PurgeExpiredRequest(retentionDays: retentionDays)
        let response = try call(encoder.encode(request), using: pks_purge_expired_index_data_json)
        let result = try decoder.decode(EmbeddedPKSExpiredIndexPurgeResult.self, from: response)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result
    }

    func indexVersionStatus() throws -> EmbeddedPKSIndexVersionStatus {
        guard let raw = pks_index_version_status_json(handle) else {
            throw EmbeddedPKSCoreError.operationFailed
        }
        defer { pks_string_free(raw) }
        let data = Data(String(cString: raw).utf8)
        let result = try decoder.decode(EmbeddedPKSIndexVersionStatus.self, from: data)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result
    }

    func checkIntegrity() throws -> EmbeddedPKSIntegrityResult {
        guard let raw = pks_check_integrity_json(handle) else {
            throw EmbeddedPKSCoreError.operationFailed
        }
        defer { pks_string_free(raw) }
        let data = Data(String(cString: raw).utf8)
        let result = try decoder.decode(EmbeddedPKSIntegrityResult.self, from: data)
        guard result.contractVersion == 1 else {
            throw EmbeddedPKSCoreError.unsupportedContract
        }
        return result
    }

    private func call(
        _ request: Data,
        using function: (OpaquePointer?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
    ) throws -> Data {
        guard let json = String(data: request, encoding: .utf8), !json.contains("\0") else {
            throw EmbeddedPKSCoreError.invalidRequest
        }
        guard let raw = json.withCString({ function(handle, $0) }) else {
            throw EmbeddedPKSCoreError.operationFailed
        }
        defer { pks_string_free(raw) }
        return Data(String(cString: raw).utf8)
    }
}
#else
actor EmbeddedPKSCore {
    static let isAvailable = false
    nonisolated let databaseFileURL: URL = FileManager.default.temporaryDirectory

    init(databaseURL: URL) throws {
        throw EmbeddedPKSCoreError.unavailable
    }

    static func recoverIfCorrupt(databaseURL: URL) throws -> EmbeddedPKSRecoveryResult {
        throw EmbeddedPKSCoreError.unavailable
    }

    static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        throw EmbeddedPKSCoreError.unavailable
    }

    func search(
        _ query: String,
        mode: String = "auto",
        source: String? = nil,
        limit: Int = 40,
        excludeURI: String? = nil
    ) throws -> [SearchHit] {
        throw EmbeddedPKSCoreError.unavailable
    }

    func index(_ document: EmbeddedPKSDocument) throws -> Bool {
        throw EmbeddedPKSCoreError.unavailable
    }

    func finalize(sourceId: String, seenURIs: [String]) throws -> Int {
        throw EmbeddedPKSCoreError.unavailable
    }

    func finalizeWithReport(sourceId: String, seenURIs: [String]) throws -> EmbeddedPKSFinalizeReport {
        throw EmbeddedPKSCoreError.unavailable
    }

    func maintainStorage() throws -> EmbeddedPKSStorageMaintenance {
        throw EmbeddedPKSCoreError.unavailable
    }

    @discardableResult
    func purgeSource(sourceId: String) throws -> EmbeddedPKSPurgeSourceResult {
        throw EmbeddedPKSCoreError.unavailable
    }

    @discardableResult
    func purgeExpiredIndexData(retentionDays: UInt32 = 30) throws -> EmbeddedPKSExpiredIndexPurgeResult {
        throw EmbeddedPKSCoreError.unavailable
    }

    func indexVersionStatus() throws -> EmbeddedPKSIndexVersionStatus {
        throw EmbeddedPKSCoreError.unavailable
    }

    func checkIntegrity() throws -> EmbeddedPKSIntegrityResult {
        throw EmbeddedPKSCoreError.unavailable
    }
}
#endif
