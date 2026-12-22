import CryptoKit
import Darwin
import Foundation

// MARK: - Reversible Workspace Attachment Trash / Recycle Bin

public struct LeafspanTrashedAttachmentRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let originalRelativePath: String
    public let fileName: String
    public let byteSize: UInt64
    public let sha256: String
    public let trashedAt: Date
    public let noteContext: String?

    public init(
        id: String,
        originalRelativePath: String,
        fileName: String,
        byteSize: UInt64,
        sha256: String,
        trashedAt: Date,
        noteContext: String? = nil
    ) {
        self.id = id
        self.originalRelativePath = originalRelativePath
        self.fileName = fileName
        self.byteSize = byteSize
        self.sha256 = sha256
        self.trashedAt = trashedAt
        self.noteContext = noteContext
    }
}

public struct LeafspanTrashedAttachment: Equatable, Sendable, Identifiable {
    public let record: LeafspanTrashedAttachmentRecord
    public let trashedFileURL: URL

    public var id: String { record.id }

    public init(record: LeafspanTrashedAttachmentRecord, trashedFileURL: URL) {
        self.record = record
        self.trashedFileURL = trashedFileURL
    }
}

public struct LeafspanAttachmentRestoreResult: Equatable, Sendable {
    public let restoredURL: URL
    public let restoredRelativePath: String
    public let disambiguated: Bool

    public init(restoredURL: URL, restoredRelativePath: String, disambiguated: Bool) {
        self.restoredURL = restoredURL
        self.restoredRelativePath = restoredRelativePath
        self.disambiguated = disambiguated
    }
}

public enum LeafspanAttachmentTrashError: Error, Equatable, LocalizedError {
    case outsideWorkspace
    case symbolicLinkNotAllowed
    case missingSourceFile
    case invalidTrashRecord
    case missingTrashedFile
    case cloudPlaceholderNotDownloaded

    public var errorDescription: String? {
        switch self {
        case .outsideWorkspace: return "Attachment path is outside the workspace root."
        case .symbolicLinkNotAllowed: return "Symbolic links cannot be moved into the attachment recycle bin."
        case .missingSourceFile: return "The original attachment file no longer exists."
        case .invalidTrashRecord: return "The attachment recycle bin record is invalid."
        case .missingTrashedFile: return "The trashed attachment payload is missing."
        case .cloudPlaceholderNotDownloaded: return "The attachment is stored in the cloud and has not finished downloading yet."
        }
    }
}

public enum LeafspanAttachmentTrashManager: Sendable {
    public static func trashDirectoryURL(for workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("attachment-trash", isDirectory: true)
    }

    public static func moveToTrash(
        orphaned: LeafspanOrphanedAttachment,
        workspaceRoot: URL,
        noteContext: String? = nil,
        fileManager: FileManager = .default
    ) throws -> LeafspanTrashedAttachment {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let source = orphaned.url.standardizedFileURL

        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source, fileManager: fileManager) {
            throw LeafspanAttachmentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let sourceMode = lstatMode(at: source) else {
            throw LeafspanAttachmentTrashError.missingSourceFile
        }
        let fileType = sourceMode & mode_t(S_IFMT)
        if fileType == mode_t(S_IFLNK) {
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        }
        guard fileType == mode_t(S_IFREG) else {
            throw LeafspanAttachmentTrashError.missingSourceFile
        }

        let resolvedSource = try validateSourceForTrash(source: source, relativePath: orphaned.relativePath, in: root, fileManager: fileManager)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: resolvedSource, fileManager: fileManager) {
            throw LeafspanAttachmentTrashError.cloudPlaceholderNotDownloaded
        }

        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: resolvedSource, fileManager: fileManager)
        let digest = sha256Hex(of: data)
        let id = UUID().uuidString
        let fileName = resolvedSource.lastPathComponent
        let entryDir = trashDir.appendingPathComponent(id, isDirectory: true)
        try fileManager.createDirectory(at: entryDir, withIntermediateDirectories: true)

        let record = LeafspanTrashedAttachmentRecord(
            id: id,
            originalRelativePath: orphaned.relativePath,
            fileName: fileName,
            byteSize: UInt64(data.count),
            sha256: digest,
            trashedAt: Date(),
            noteContext: noteContext
        )
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
        let trashedFileURL = entryDir.appendingPathComponent(fileName, isDirectory: false)
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let manifestData = try encoder.encode(record)
            try LeafspanCoordinatedFileIO.coordinatedWrite(manifestData, to: manifestURL, fileManager: fileManager)
            try coordinatedMove(from: resolvedSource, to: trashedFileURL, fileManager: fileManager)
        } catch {
            try? coordinatedRemove(at: entryDir, fileManager: fileManager)
            throw error
        }

        return LeafspanTrashedAttachment(record: record, trashedFileURL: trashedFileURL)
    }

    public static func listTrashed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanTrashedAttachment] {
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
        var items: [LeafspanTrashedAttachment] = []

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
            let payloadURL = validatedEntryDir.appendingPathComponent(record.fileName, isDirectory: false)
            guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: payloadURL, fileManager: fileManager),
                  let payloadMode = lstatMode(at: payloadURL),
                  (payloadMode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  case .success(let validatedPayloadURL) = LeafspanPathSecurity.validateContainedURL(
                      payloadURL,
                      in: validatedEntryDir,
                      allowSymlinks: false,
                      fileManager: fileManager
                  ) else {
                continue
            }
            items.append(LeafspanTrashedAttachment(record: record, trashedFileURL: validatedPayloadURL))
        }

        return items.sorted { $0.record.trashedAt > $1.record.trashedAt }
    }

    public static func restore(
        _ id: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LeafspanAttachmentRestoreResult {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let entryDir = try validatedEntryDirectory(id: id, in: trashDir, fileManager: fileManager)
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)

        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            throw LeafspanAttachmentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let manifestMode = lstatMode(at: manifestURL),
              (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager),
              let record = decodeManifestRecord(from: data, decoder: decoder, expectedID: entryDir.lastPathComponent) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: payloadURL, fileManager: fileManager) {
            throw LeafspanAttachmentTrashError.cloudPlaceholderNotDownloaded
        }
        guard let payloadMode = lstatMode(at: payloadURL) else {
            throw LeafspanAttachmentTrashError.missingTrashedFile
        }
        let payloadType = payloadMode & mode_t(S_IFMT)
        if payloadType == mode_t(S_IFLNK) {
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        }
        guard payloadType == mode_t(S_IFREG),
              case .success(let validatedPayloadURL) = LeafspanPathSecurity.validateContainedURL(
                  payloadURL,
                  in: entryDir,
                  allowSymlinks: false,
                  fileManager: fileManager
              ) else {
            throw LeafspanAttachmentTrashError.missingTrashedFile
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
        return LeafspanAttachmentRestoreResult(
            restoredURL: finalDestination,
            restoredRelativePath: rel,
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
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }
        if (mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        }
        try coordinatedRemove(at: entryDir, fileManager: fileManager)
    }

    private static func validateSourceForTrash(
        source: URL,
        relativePath: String,
        in root: URL,
        fileManager: FileManager
    ) throws -> URL {
        let resolvedSource: URL
        switch LeafspanPathSecurity.validateContainedURL(source, in: root, allowSymlinks: false, fileManager: fileManager) {
        case .success(let validated):
            resolvedSource = validated
        case .failure(let error):
            throw mapPathSecurityError(error)
        }

        switch LeafspanPathSecurity.validateRelativePath(
            relativePath,
            in: root,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success:
            return resolvedSource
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
            throw LeafspanAttachmentTrashError.outsideWorkspace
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
        throw LeafspanAttachmentTrashError.invalidTrashRecord
    }

    private static func decodeManifestRecord(
        from data: Data,
        decoder: JSONDecoder,
        expectedID: String
    ) -> LeafspanTrashedAttachmentRecord? {
        guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        let utf8Data = Data(decoded.textNormalizedLF.utf8)
        guard let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: utf8Data),
              isSafeSinglePathComponent(record.id),
              record.id == expectedID,
              isSafeSinglePathComponent(record.fileName) else {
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

    fileprivate static func coordinatedRemove(at url: URL, fileManager: FileManager) throws {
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

    static func lstatMode(at url: URL) -> mode_t? {
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            return nil
        }
        return info.st_mode
    }

    private static func mapPathSecurityError(_ error: LeafspanPathSecurityError) -> LeafspanAttachmentTrashError {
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
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }
        let entryDir = trashDir.appendingPathComponent(id, isDirectory: true)
        switch LeafspanPathSecurity.validateContainedURL(
            entryDir,
            in: trashDir,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success(let validated) where validated.path != trashDir.path:
            return validated
        case .failure(.symlinkDetected):
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        default:
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Semantics-Preserving Attachment Import & Content Deduplication

public struct LeafspanStoredAttachmentResult: Equatable, Sendable {
    public let relativePath: String
    public let fileURL: URL
    public let deduplicated: Bool

    public init(relativePath: String, fileURL: URL, deduplicated: Bool) {
        self.relativePath = relativePath
        self.fileURL = fileURL
        self.deduplicated = deduplicated
    }
}

public enum LeafspanAttachmentImporter: Sendable {
    public static func storeAttachment(
        _ data: Data,
        for noteURL: URL,
        in workspaceRoot: URL,
        stem: String,
        fileExtension: String,
        allowedExtensions: Set<String> = ["png", "pdf"],
        deduplicateSameScopeContent: Bool = true,
        fileManager: FileManager = .default
    ) -> LeafspanStoredAttachmentResult? {
        storeAttachment(
            data,
            for: noteURL,
            in: workspaceRoot,
            stem: stem,
            fileExtension: fileExtension,
            allowedExtensions: allowedExtensions,
            deduplicateSameScopeContent: deduplicateSameScopeContent,
            fileManager: fileManager,
            writeToHandle: { try $0.write(contentsOf: $1) }
        )
    }

    static func storeAttachment(
        _ data: Data,
        for noteURL: URL,
        in workspaceRoot: URL,
        stem: String,
        fileExtension: String,
        allowedExtensions: Set<String> = ["png", "pdf"],
        deduplicateSameScopeContent: Bool = true,
        fileManager: FileManager = .default,
        writeToHandle: (FileHandle, Data) throws -> Void
    ) -> LeafspanStoredAttachmentResult? {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let note = noteURL.standardizedFileURL
        let ext = fileExtension.lowercased()
        guard case .success(let resolvedNote) = LeafspanPathSecurity.validateContainedURL(
                  note,
                  in: root,
                  allowSymlinks: false,
                  fileManager: fileManager
              ),
              ["md", "markdown"].contains(resolvedNote.pathExtension.lowercased()),
              allowedExtensions.contains(ext),
              !data.isEmpty,
              stem.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            return nil
        }

        let folder = resolvedNote.deletingLastPathComponent().appendingPathComponent("attachments", isDirectory: true)
        guard case .success = LeafspanPathSecurity.validateContainedURL(
            folder,
            in: root,
            allowSymlinks: false,
            fileManager: fileManager
        ) else {
            return nil
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            guard case .success(let resolvedFolder) = LeafspanPathSecurity.validateContainedURL(
                folder,
                in: root,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                return nil
            }

            if deduplicateSameScopeContent,
               let existing = findIdenticalAttachment(
                   matching: data,
                   extension: ext,
                   in: resolvedFolder,
                   fileManager: fileManager
               ) {
                return LeafspanStoredAttachmentResult(
                    relativePath: "attachments/" + existing.lastPathComponent,
                    fileURL: existing,
                    deduplicated: true
                )
            }

            return writeUniqueAttachment(
                data,
                stem: stem,
                ext: ext,
                in: resolvedFolder,
                fileManager: fileManager,
                writeToHandle: writeToHandle
            )
        } catch {
            return nil
        }
    }

    private static func writeUniqueAttachment(
        _ data: Data,
        stem: String,
        ext: String,
        in resolvedFolder: URL,
        fileManager: FileManager,
        writeToHandle: (FileHandle, Data) throws -> Void
    ) -> LeafspanStoredAttachmentResult? {
        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(resolvedFolder, fileManager: fileManager)
        for index in 1...10_000 {
            let suffix = index == 1 ? "" : "-\(index)"
            let filename = stem + suffix + "." + ext
            let destination = resolvedFolder.appendingPathComponent(filename)
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager) {
                continue
            }
            switch writeExclusiveAttachment(
                data,
                to: destination,
                needsCoordination: needsCoordination,
                fileManager: fileManager,
                writeToHandle: writeToHandle
            ) {
            case .written:
                return LeafspanStoredAttachmentResult(
                    relativePath: "attachments/" + filename,
                    fileURL: destination.standardizedFileURL,
                    deduplicated: false
                )
            case .collision:
                continue
            case .failed:
                return nil
            }
        }
        return nil
    }

    private enum ExclusiveWriteOutcome {
        case written
        case collision
        case failed
    }

    private static func writeExclusiveAttachment(
        _ data: Data,
        to destination: URL,
        needsCoordination: Bool,
        fileManager: FileManager,
        writeToHandle: (FileHandle, Data) throws -> Void
    ) -> ExclusiveWriteOutcome {
        guard needsCoordination else {
            return writeExclusivePOSIX(data, to: destination, fileManager: fileManager, writeToHandle: writeToHandle)
        }
        var coordinationError: NSError?
        var outcome: ExclusiveWriteOutcome = .failed
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: destination,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedURL in
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: coordinatedURL, fileManager: fileManager) {
                outcome = .collision
                return
            }
            outcome = writeExclusivePOSIX(data, to: coordinatedURL, fileManager: fileManager, writeToHandle: writeToHandle)
        }
        if coordinationError != nil {
            return .failed
        }
        return outcome
    }

    private static func writeExclusivePOSIX(
        _ data: Data,
        to destination: URL,
        fileManager: FileManager,
        writeToHandle: (FileHandle, Data) throws -> Void
    ) -> ExclusiveWriteOutcome {
        let descriptor = destination.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
        }
        if descriptor < 0 {
            return errno == EEXIST ? .collision : .failed
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try writeToHandle(handle, data)
            try handle.close()
            return .written
        } catch {
            try? handle.close()
            try? fileManager.removeItem(at: destination)
            return .failed
        }
    }

    private static func findIdenticalAttachment(
        matching data: Data,
        extension ext: String,
        in folder: URL,
        fileManager: FileManager
    ) -> URL? {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let targetCount = data.count
        var targetHash: String?

        for candidate in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard candidate.pathExtension.lowercased() == ext,
                  case .success(let validatedCandidate) = LeafspanPathSecurity.validateContainedURL(
                      candidate,
                      in: folder,
                      allowSymlinks: false,
                      fileManager: fileManager
                  ),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedCandidate, fileManager: fileManager),
                  let mode = LeafspanAttachmentTrashManager.lstatMode(at: validatedCandidate),
                  (mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  let values = try? validatedCandidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true,
                  values.fileSize == targetCount else {
                continue
            }
            guard let candidateData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedCandidate, fileManager: fileManager) else {
                continue
            }
            if targetHash == nil {
                targetHash = LeafspanAttachmentTrashManager.sha256Hex(of: data)
            }
            if LeafspanAttachmentTrashManager.sha256Hex(of: candidateData) == targetHash {
                return validatedCandidate.standardizedFileURL
            }
        }
        return nil
    }
}
