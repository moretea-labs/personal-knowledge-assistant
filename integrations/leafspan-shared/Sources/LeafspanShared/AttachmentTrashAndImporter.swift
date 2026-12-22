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

    public var errorDescription: String? {
        switch self {
        case .outsideWorkspace: return "Attachment path is outside the workspace root."
        case .symbolicLinkNotAllowed: return "Symbolic links cannot be moved into the attachment recycle bin."
        case .missingSourceFile: return "The original attachment file no longer exists."
        case .invalidTrashRecord: return "The attachment recycle bin record is invalid."
        case .missingTrashedFile: return "The trashed attachment payload is missing."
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

        let resolvedSource: URL
        switch LeafspanPathSecurity.validateContainedURL(source, in: root, allowSymlinks: false, fileManager: fileManager) {
        case .success(let validated):
            resolvedSource = validated
        case .failure(let error):
            throw mapPathSecurityError(error)
        }

        switch LeafspanPathSecurity.validateRelativePath(
            orphaned.relativePath,
            in: root,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success:
            break
        case .failure(let error):
            throw mapPathSecurityError(error)
        }

        let trashDir = try validatedTrashDirectory(for: root, fileManager: fileManager)
        let data = try Data(contentsOf: resolvedSource)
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
            try manifestData.write(to: manifestURL, options: .atomic)
            try fileManager.moveItem(at: resolvedSource, to: trashedFileURL)
        } catch {
            try? fileManager.removeItem(at: entryDir)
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
            guard let manifestMode = lstatMode(at: manifestURL),
                  (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  let data = try? Data(contentsOf: manifestURL),
                  let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data),
                  isSafeSinglePathComponent(record.id),
                  record.id == entryID,
                  isSafeSinglePathComponent(record.fileName) else {
                continue
            }
            let payloadURL = validatedEntryDir.appendingPathComponent(record.fileName, isDirectory: false)
            guard let payloadMode = lstatMode(at: payloadURL),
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

        guard let manifestMode = lstatMode(at: manifestURL),
              (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: manifestURL),
              let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data),
              isSafeSinglePathComponent(record.id),
              record.id == entryDir.lastPathComponent,
              isSafeSinglePathComponent(record.fileName) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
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

        let intendedDestination: URL
        switch LeafspanPathSecurity.validateRelativePath(
            record.originalRelativePath,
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
            break
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var finalDestination = intendedDestination
        var disambiguated = false
        if lstatMode(at: finalDestination) != nil {
            let stem = intendedDestination.deletingPathExtension().lastPathComponent
            let ext = intendedDestination.pathExtension
            var found = false
            for idx in 1...10_000 {
                let candidateName = ext.isEmpty ? "\(stem)-restored-\(idx)" : "\(stem)-restored-\(idx).\(ext)"
                let candidate = parentDir.appendingPathComponent(candidateName)
                if lstatMode(at: candidate) == nil {
                    finalDestination = candidate
                    disambiguated = true
                    found = true
                    break
                }
            }
            if !found {
                throw LeafspanAttachmentTrashError.invalidTrashRecord
            }
        }

        try fileManager.moveItem(at: validatedPayloadURL, to: finalDestination)
        try? fileManager.removeItem(at: entryDir)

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
        try fileManager.removeItem(at: entryDir)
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

            if deduplicateSameScopeContent {
                if let existing = findIdenticalAttachment(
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
            }

            for index in 1...10_000 {
                let suffix = index == 1 ? "" : "-\(index)"
                let filename = stem + suffix + "." + ext
                let destination = resolvedFolder.appendingPathComponent(filename)
                let descriptor = destination.path.withCString {
                    Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
                }
                if descriptor < 0 {
                    if errno == EEXIST { continue }
                    return nil
                }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                do {
                    try handle.write(contentsOf: data)
                    try handle.close()
                    return LeafspanStoredAttachmentResult(
                        relativePath: "attachments/" + filename,
                        fileURL: destination.standardizedFileURL,
                        deduplicated: false
                    )
                } catch {
                    try? handle.close()
                    if (try? Data(contentsOf: destination)) == data {
                        try? fileManager.removeItem(at: destination)
                    }
                    return nil
                }
            }
        } catch {
            return nil
        }
        return nil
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
                  let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true,
                  values.fileSize == targetCount else {
                continue
            }
            guard let candidateData = try? Data(contentsOf: candidate) else { continue }
            if targetHash == nil {
                targetHash = LeafspanAttachmentTrashManager.sha256Hex(of: data)
            }
            if LeafspanAttachmentTrashManager.sha256Hex(of: candidateData) == targetHash {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }
}
