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
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let source = orphaned.url.standardizedFileURL

        var info = Darwin.stat()
        guard source.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            throw LeafspanAttachmentTrashError.missingSourceFile
        }
        if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        }
        let resolvedSource = source.resolvingSymlinksInPath()
        guard resolvedSource.path.hasPrefix(rootPrefix) else {
            throw LeafspanAttachmentTrashError.outsideWorkspace
        }

        let data = try Data(contentsOf: resolvedSource)
        let digest = sha256Hex(of: data)
        let id = UUID().uuidString
        let fileName = resolvedSource.lastPathComponent
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        try fileManager.createDirectory(at: entryDir, withIntermediateDirectories: true)

        let trashedFileURL = entryDir.appendingPathComponent(fileName, isDirectory: false)
        try fileManager.moveItem(at: resolvedSource, to: trashedFileURL)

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
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(record)
        try manifestData.write(to: manifestURL, options: .atomic)

        return LeafspanTrashedAttachment(record: record, trashedFileURL: trashedFileURL)
    }

    public static func listTrashed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanTrashedAttachment] {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let trashDir = trashDirectoryURL(for: root)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: trashDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var items: [LeafspanTrashedAttachment] = []

        for entryDir in entries {
            let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
            guard let data = try? Data(contentsOf: manifestURL),
                  let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data) else {
                continue
            }
            let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
            guard fileManager.fileExists(atPath: payloadURL.path) else { continue }
            items.append(LeafspanTrashedAttachment(record: record, trashedFileURL: payloadURL))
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
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: manifestURL),
              let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
        guard fileManager.fileExists(atPath: payloadURL.path) else {
            throw LeafspanAttachmentTrashError.missingTrashedFile
        }

        let intendedDestination = root.appendingPathComponent(record.originalRelativePath).standardizedFileURL
        guard intendedDestination.path.hasPrefix(rootPrefix) else {
            throw LeafspanAttachmentTrashError.outsideWorkspace
        }

        let parentDir = intendedDestination.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var finalDestination = intendedDestination
        var disambiguated = false
        if fileManager.fileExists(atPath: finalDestination.path) {
            let stem = intendedDestination.deletingPathExtension().lastPathComponent
            let ext = intendedDestination.pathExtension
            var found = false
            for idx in 1...10_000 {
                let candidateName = ext.isEmpty ? "\(stem)-restored-\(idx)" : "\(stem)-restored-\(idx).\(ext)"
                let candidate = parentDir.appendingPathComponent(candidateName)
                if !fileManager.fileExists(atPath: candidate.path) {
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

        try fileManager.moveItem(at: payloadURL, to: finalDestination)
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
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        guard fileManager.fileExists(atPath: entryDir.path) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }
        try fileManager.removeItem(at: entryDir)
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
        let resolvedNote = note.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"

        let ext = fileExtension.lowercased()
        guard resolvedNote.path.hasPrefix(rootPrefix),
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              allowedExtensions.contains(ext),
              !data.isEmpty,
              stem.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            return nil
        }

        let folder = note.deletingLastPathComponent().appendingPathComponent("attachments", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let resolvedFolder = folder.standardizedFileURL.resolvingSymlinksInPath()
            guard resolvedFolder.path.hasPrefix(rootPrefix) else { return nil }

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
                let destination = folder.appendingPathComponent(filename)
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
