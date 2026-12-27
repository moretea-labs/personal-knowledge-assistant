import Darwin
import Foundation

// MARK: - Reversible Workspace Document Trash / Recently Deleted

public struct LeafspanTrashedDocumentRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let originalRelativePath: String
    public let itemName: String
    public let kind: LeafspanDocumentKind
    public let isDirectory: Bool
    public let byteSize: UInt64
    public let trashedAt: Date

    public init(
        id: String,
        originalRelativePath: String,
        itemName: String,
        kind: LeafspanDocumentKind,
        isDirectory: Bool,
        byteSize: UInt64,
        trashedAt: Date
    ) {
        self.id = id
        self.originalRelativePath = originalRelativePath
        self.itemName = itemName
        self.kind = kind
        self.isDirectory = isDirectory
        self.byteSize = byteSize
        self.trashedAt = trashedAt
    }
}

public struct LeafspanTrashedDocument: Equatable, Sendable, Identifiable {
    public let record: LeafspanTrashedDocumentRecord
    public let trashedItemURL: URL

    public var id: String { record.id }

    public init(record: LeafspanTrashedDocumentRecord, trashedItemURL: URL) {
        self.record = record
        self.trashedItemURL = trashedItemURL
    }
}

public struct LeafspanDocumentRestoreResult: Equatable, Sendable {
    public let restoredURL: URL
    public let restoredRelativePath: String
    public let kind: LeafspanDocumentKind
    public let disambiguated: Bool

    public init(
        restoredURL: URL,
        restoredRelativePath: String,
        kind: LeafspanDocumentKind,
        disambiguated: Bool
    ) {
        self.restoredURL = restoredURL
        self.restoredRelativePath = restoredRelativePath
        self.kind = kind
        self.disambiguated = disambiguated
    }
}

public enum LeafspanDocumentTrashError: Error, Equatable, LocalizedError {
    case outsideWorkspace
    case symbolicLinkNotAllowed
    case missingSourceItem
    case protectedPath
    case invalidTrashRecord
    case missingTrashedItem
    case cloudPlaceholderNotDownloaded

    public var errorDescription: String? {
        switch self {
        case .outsideWorkspace:
            return "Item path is outside the workspace root."
        case .symbolicLinkNotAllowed:
            return "Symbolic links cannot be moved into Recently Deleted."
        case .missingSourceItem:
            return "The original item no longer exists."
        case .protectedPath:
            return "This system path cannot be moved into Recently Deleted."
        case .invalidTrashRecord:
            return "The Recently Deleted record is invalid."
        case .missingTrashedItem:
            return "The deleted item payload is missing."
        case .cloudPlaceholderNotDownloaded:
            return "This item is stored in the cloud and has not finished downloading yet."
        }
    }
}

public enum LeafspanDocumentTrashManager: Sendable {
    public static func trashDirectoryURL(for workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("document-trash", isDirectory: true)
    }

    public static func moveToTrash(
        itemURL: URL,
        kind: LeafspanDocumentKind,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LeafspanTrashedDocument {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let source = itemURL.standardizedFileURL

        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source, fileManager: fileManager) {
            throw LeafspanDocumentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let sourceMode = lstatMode(at: source) else {
            throw LeafspanDocumentTrashError.missingSourceItem
        }
        let fileType = sourceMode & mode_t(S_IFMT)
        if fileType == mode_t(S_IFLNK) {
            throw LeafspanDocumentTrashError.symbolicLinkNotAllowed
        }
        let isDirectory = fileType == mode_t(S_IFDIR)
        guard isDirectory || fileType == mode_t(S_IFREG) else {
            throw LeafspanDocumentTrashError.missingSourceItem
        }

        let resolvedSource = try validateSourceForTrash(source: source, in: root, fileManager: fileManager)
        if resolvedSource.path == root.path {
            throw LeafspanDocumentTrashError.protectedPath
        }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: resolvedSource, fileManager: fileManager) {
            throw LeafspanDocumentTrashError.cloudPlaceholderNotDownloaded
        }

        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard resolvedSource.path.hasPrefix(rootPrefix) else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }
        let relativePath = String(resolvedSource.path.dropFirst(rootPrefix.count))
        guard !relativePath.isEmpty else {
            throw LeafspanDocumentTrashError.protectedPath
        }
        if relativePath == ".leafspan" || relativePath.hasPrefix(".leafspan/") {
            throw LeafspanDocumentTrashError.protectedPath
        }

        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let id = UUID().uuidString
        let itemName = resolvedSource.lastPathComponent
        guard isSafeSinglePathComponent(itemName) else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }

        let byteSize = measureByteSize(at: resolvedSource, isDirectory: isDirectory, fileManager: fileManager)
        let entryDir = trashDir.appendingPathComponent(id, isDirectory: true)
        try fileManager.createDirectory(at: entryDir, withIntermediateDirectories: true)

        let record = LeafspanTrashedDocumentRecord(
            id: id,
            originalRelativePath: relativePath,
            itemName: itemName,
            kind: kind,
            isDirectory: isDirectory,
            byteSize: byteSize,
            trashedAt: Date()
        )
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
        let trashedItemURL = entryDir.appendingPathComponent(itemName, isDirectory: isDirectory)
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let manifestData = try encoder.encode(record)
            try LeafspanCoordinatedFileIO.coordinatedWrite(manifestData, to: manifestURL, fileManager: fileManager)
            try coordinatedMove(from: resolvedSource, to: trashedItemURL, fileManager: fileManager)
        } catch {
            try? coordinatedRemove(at: entryDir, fileManager: fileManager)
            throw error
        }

        return LeafspanTrashedDocument(record: record, trashedItemURL: trashedItemURL)
    }

    public static func listTrashed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanTrashedDocument] {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        guard let trashDir = try? validatedTrashDirectory(for: root, fileManager: fileManager),
              let entries = try? fileManager.contentsOfDirectory(
                  at: trashDir,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var items: [LeafspanTrashedDocument] = []

        for entryDir in entries {
            let entryID = entryDir.lastPathComponent
            guard isSafeSinglePathComponent(entryID),
                  let entryMode = lstatMode(at: entryDir),
                  (entryMode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
                  case .success(let validatedEntryDir) = LeafspanPathSecurity.validateContainedURL(
                      entryDir,
                      in: trashDir,
                      allowSymlinks: false,
                      fileManager: fileManager
                  ) else {
                continue
            }
            let manifestURL = validatedEntryDir.appendingPathComponent("manifest.json", isDirectory: false)
            guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager),
                  let manifestMode = lstatMode(at: manifestURL),
                  (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager),
                  let record = decodeManifestRecord(from: data, decoder: decoder, expectedID: entryID) else {
                continue
            }
            let payloadURL = validatedEntryDir.appendingPathComponent(record.itemName, isDirectory: record.isDirectory)
            guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: payloadURL, fileManager: fileManager),
                  let payloadMode = lstatMode(at: payloadURL) else {
                continue
            }
            let payloadType = payloadMode & mode_t(S_IFMT)
            guard payloadType == (record.isDirectory ? mode_t(S_IFDIR) : mode_t(S_IFREG)),
                  case .success(let validatedPayloadURL) = LeafspanPathSecurity.validateContainedURL(
                      payloadURL,
                      in: validatedEntryDir,
                      allowSymlinks: false,
                      fileManager: fileManager
                  ) else {
                continue
            }
            items.append(LeafspanTrashedDocument(record: record, trashedItemURL: validatedPayloadURL))
        }

        return items.sorted { $0.record.trashedAt > $1.record.trashedAt }
    }

    public static func restore(
        _ id: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LeafspanDocumentRestoreResult {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let entryDir = try validatedEntryDirectory(id: id, in: trashDir, fileManager: fileManager)
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)

        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            throw LeafspanDocumentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let manifestMode = lstatMode(at: manifestURL),
              (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw LeafspanDocumentTrashError.invalidTrashRecord
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager),
              let record = decodeManifestRecord(from: data, decoder: decoder, expectedID: entryDir.lastPathComponent) else {
            throw LeafspanDocumentTrashError.invalidTrashRecord
        }

        let payloadURL = entryDir.appendingPathComponent(record.itemName, isDirectory: record.isDirectory)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: payloadURL, fileManager: fileManager) {
            throw LeafspanDocumentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let payloadMode = lstatMode(at: payloadURL) else {
            throw LeafspanDocumentTrashError.missingTrashedItem
        }
        let payloadType = payloadMode & mode_t(S_IFMT)
        if payloadType == mode_t(S_IFLNK) {
            throw LeafspanDocumentTrashError.symbolicLinkNotAllowed
        }
        guard payloadType == (record.isDirectory ? mode_t(S_IFDIR) : mode_t(S_IFREG)),
              case .success(let validatedPayloadURL) = LeafspanPathSecurity.validateContainedURL(
                  payloadURL,
                  in: entryDir,
                  allowSymlinks: false,
                  fileManager: fileManager
              ) else {
            throw LeafspanDocumentTrashError.missingTrashedItem
        }

        let intendedDestination = try validateRestoreDestination(
            relativePath: record.originalRelativePath,
            in: root,
            fileManager: fileManager
        )
        let parentDir = intendedDestination.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let (finalDestination, disambiguated) = try uniqueRestoreDestination(
            for: intendedDestination,
            in: parentDir,
            fileManager: fileManager
        )

        try coordinatedMove(from: validatedPayloadURL, to: finalDestination, fileManager: fileManager)
        try? coordinatedRemove(at: entryDir, fileManager: fileManager)

        let rel = finalDestination.path.hasPrefix(rootPrefix)
            ? String(finalDestination.path.dropFirst(rootPrefix.count))
            : finalDestination.lastPathComponent
        return LeafspanDocumentRestoreResult(
            restoredURL: finalDestination,
            restoredRelativePath: rel,
            kind: record.kind,
            disambiguated: disambiguated
        )
    }

    public static func permanentlyDelete(
        _ id: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let entryDir = try validatedEntryDirectory(id: id, in: trashDir, fileManager: fileManager)
        guard let mode = lstatMode(at: entryDir) else {
            throw LeafspanDocumentTrashError.invalidTrashRecord
        }
        if (mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            throw LeafspanDocumentTrashError.symbolicLinkNotAllowed
        }
        try coordinatedRemove(at: entryDir, fileManager: fileManager)
    }

    @discardableResult
    public static func emptyTrash(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> Int {
        let entries = listTrashed(workspaceRoot: workspaceRoot, fileManager: fileManager)
        var removed = 0
        for entry in entries {
            try permanentlyDelete(entry.id, workspaceRoot: workspaceRoot, fileManager: fileManager)
            removed += 1
        }
        return removed
    }

    private static func measureByteSize(
        at url: URL,
        isDirectory: Bool,
        fileManager: FileManager
    ) -> UInt64 {
        if !isDirectory {
            let size = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value
            return size ?? 0
        }
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) else {
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize,
                  size > 0 else {
                continue
            }
            total &+= UInt64(size)
        }
        return total
    }

    private static func validateSourceForTrash(
        source: URL,
        in root: URL,
        fileManager: FileManager
    ) throws -> URL {
        switch LeafspanPathSecurity.validateContainedURL(source, in: root, allowSymlinks: false, fileManager: fileManager) {
        case .success(let validated):
            return validated
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
    }

    private static func validateRestoreDestination(
        relativePath: String,
        in root: URL,
        fileManager: FileManager
    ) throws -> URL {
        let intendedDestination: URL
        switch LeafspanPathSecurity.validateRelativePath(
            relativePath,
            in: root,
            allowSymlinks: true,
            fileManager: fileManager
        ) {
        case .success(let validated):
            intendedDestination = validated
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
        guard intendedDestination.path != root.path,
              isSafeSinglePathComponent(intendedDestination.lastPathComponent) else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }

        let parentDir = intendedDestination.deletingLastPathComponent()
        switch LeafspanPathSecurity.validateContainedURL(
            parentDir,
            in: root,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success:
            return intendedDestination
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
    }

    private static func uniqueRestoreDestination(
        for intendedDestination: URL,
        in parentDir: URL,
        fileManager: FileManager
    ) throws -> (url: URL, disambiguated: Bool) {
        if lstatMode(at: intendedDestination) == nil,
           !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: intendedDestination, fileManager: fileManager) {
            return (intendedDestination, false)
        }
        let stem = intendedDestination.deletingPathExtension().lastPathComponent
        let ext = intendedDestination.pathExtension
        for idx in 1...10_000 {
            let candidateName = ext.isEmpty ? "\(stem)-restored-\(idx)" : "\(stem)-restored-\(idx).\(ext)"
            let candidate = parentDir.appendingPathComponent(candidateName)
            if lstatMode(at: candidate) == nil,
               !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: candidate, fileManager: fileManager) {
                return (candidate, true)
            }
        }
        throw LeafspanDocumentTrashError.invalidTrashRecord
    }

    private static func decodeManifestRecord(
        from data: Data,
        decoder: JSONDecoder,
        expectedID: String
    ) -> LeafspanTrashedDocumentRecord? {
        guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        let utf8Data = Data(decoded.textNormalizedLF.utf8)
        guard let record = try? decoder.decode(LeafspanTrashedDocumentRecord.self, from: utf8Data),
              isSafeSinglePathComponent(record.id),
              record.id == expectedID,
              isSafeSinglePathComponent(record.itemName) else {
            return nil
        }
        return record
    }

    private static func coordinatedMove(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager: FileManager
    ) throws {
        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(sourceURL, fileManager: fileManager)
            || LeafspanCloudFileInspector.isCloudBackedURL(destinationURL, fileManager: fileManager)
        guard needsCoordination else {
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            return
        }
        var coordinationError: NSError?
        var moveError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: sourceURL,
            options: [.forMoving],
            writingItemAt: destinationURL,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedSource, coordinatedDestination in
            do {
                try fileManager.moveItem(at: coordinatedSource, to: coordinatedDestination)
                coordinator.item(at: coordinatedSource, didMoveTo: coordinatedDestination)
            } catch {
                moveError = error
            }
        }
        if let moveError { throw moveError }
        if let coordinationError { throw coordinationError }
    }

    private static func coordinatedRemove(at url: URL, fileManager: FileManager) throws {
        guard LeafspanCloudFileInspector.isCloudBackedURL(url, fileManager: fileManager) else {
            try fileManager.removeItem(at: url)
            return
        }
        var coordinationError: NSError?
        var removeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: url,
            options: [.forDeleting],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                if fileManager.fileExists(atPath: coordinatedURL.path) {
                    try fileManager.removeItem(at: coordinatedURL)
                }
            } catch {
                removeError = error
            }
        }
        if let removeError { throw removeError }
        if let coordinationError { throw coordinationError }
    }

    private static func isSafeSinglePathComponent(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.contains("/")
            && !value.contains("\\")
            && !value.contains("\0")
    }

    private static func lstatMode(at url: URL) -> mode_t? {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            return nil
        }
        return info.st_mode
    }

    private static func mapPathSecurityError(_ error: LeafspanPathSecurityError) -> LeafspanDocumentTrashError {
        switch error {
        case .symlinkDetected:
            return .symbolicLinkNotAllowed
        case .emptyPath, .nullByteDetected, .absolutePathNotAllowed, .escapesWorkspaceRoot:
            return .outsideWorkspace
        }
    }

    private static func validatedTrashDirectory(
        for root: URL,
        fileManager: FileManager
    ) throws -> URL {
        let trashDir = trashDirectoryURL(for: root)
        switch LeafspanPathSecurity.validateContainedURL(
            trashDir,
            in: root,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success(let validated):
            return validated
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
    }

    private static func validatedEntryDirectory(
        id: String,
        in trashDir: URL,
        fileManager: FileManager
    ) throws -> URL {
        guard isSafeSinglePathComponent(id) else {
            throw LeafspanDocumentTrashError.invalidTrashRecord
        }
        let candidate = trashDir.appendingPathComponent(id, isDirectory: true)
        switch LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: trashDir,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success(let validated):
            return validated
        case .failure:
            throw LeafspanDocumentTrashError.invalidTrashRecord
        }
    }
}
