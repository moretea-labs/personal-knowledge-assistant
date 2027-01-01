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
    public let lockedRelativePaths: [String]

    public var hasLockedContent: Bool {
        !lockedRelativePaths.isEmpty
    }

    public func isExpired(
        retentionDays: Int = LeafspanDocumentTrashManager.defaultRetentionDays,
        now: Date = Date()
    ) -> Bool {
        guard retentionDays > 0 else { return false }
        let threshold = TimeInterval(retentionDays) * LeafspanDocumentTrashManager.retentionSecondsPerDay
        return now.timeIntervalSince(trashedAt) >= threshold
    }

    public func daysRemaining(
        retentionDays: Int = LeafspanDocumentTrashManager.defaultRetentionDays,
        now: Date = Date()
    ) -> Int {
        guard retentionDays > 0 else { return 0 }
        let elapsed = max(0, now.timeIntervalSince(trashedAt))
        let remainingSeconds = TimeInterval(retentionDays) * LeafspanDocumentTrashManager.retentionSecondsPerDay - elapsed
        guard remainingSeconds > 0 else { return 0 }
        return Int(ceil(remainingSeconds / LeafspanDocumentTrashManager.retentionSecondsPerDay))
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case originalRelativePath
        case itemName
        case kind
        case isDirectory
        case byteSize
        case trashedAt
        case lockedRelativePaths
    }

    public init(
        id: String,
        originalRelativePath: String,
        itemName: String,
        kind: LeafspanDocumentKind,
        isDirectory: Bool,
        byteSize: UInt64,
        trashedAt: Date,
        lockedRelativePaths: [String] = []
    ) {
        self.id = id
        self.originalRelativePath = originalRelativePath
        self.itemName = itemName
        self.kind = kind
        self.isDirectory = isDirectory
        self.byteSize = byteSize
        self.trashedAt = trashedAt
        self.lockedRelativePaths = LeafspanDocumentTrashManager.sanitizeLockedRelativePaths(lockedRelativePaths)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        originalRelativePath = try container.decode(String.self, forKey: .originalRelativePath)
        itemName = try container.decode(String.self, forKey: .itemName)
        kind = try container.decode(LeafspanDocumentKind.self, forKey: .kind)
        isDirectory = try container.decode(Bool.self, forKey: .isDirectory)
        byteSize = try container.decode(UInt64.self, forKey: .byteSize)
        trashedAt = try container.decode(Date.self, forKey: .trashedAt)
        let rawLocked = try container.decodeIfPresent([String].self, forKey: .lockedRelativePaths) ?? []
        lockedRelativePaths = LeafspanDocumentTrashManager.sanitizeLockedRelativePaths(rawLocked)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(originalRelativePath, forKey: .originalRelativePath)
        try container.encode(itemName, forKey: .itemName)
        try container.encode(kind, forKey: .kind)
        try container.encode(isDirectory, forKey: .isDirectory)
        try container.encode(byteSize, forKey: .byteSize)
        try container.encode(trashedAt, forKey: .trashedAt)
        if !lockedRelativePaths.isEmpty {
            try container.encode(lockedRelativePaths, forKey: .lockedRelativePaths)
        }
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

public struct LeafspanTrashedDocumentListing: Equatable, Sendable {
    public let items: [LeafspanTrashedDocument]
    public let skippedCloudPlaceholderCount: Int

    public init(items: [LeafspanTrashedDocument], skippedCloudPlaceholderCount: Int = 0) {
        self.items = items
        self.skippedCloudPlaceholderCount = skippedCloudPlaceholderCount
    }
}

public struct LeafspanDocumentRestoreResult: Equatable, Sendable {
    public let restoredURL: URL
    public let restoredRelativePath: String
    public let kind: LeafspanDocumentKind
    public let disambiguated: Bool
    public let lockedRelativePaths: [String]

    public init(
        restoredURL: URL,
        restoredRelativePath: String,
        kind: LeafspanDocumentKind,
        disambiguated: Bool,
        lockedRelativePaths: [String] = []
    ) {
        self.restoredURL = restoredURL
        self.restoredRelativePath = restoredRelativePath
        self.kind = kind
        self.disambiguated = disambiguated
        self.lockedRelativePaths = LeafspanDocumentTrashManager.sanitizeLockedRelativePaths(lockedRelativePaths)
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
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .outsideWorkspace:
            return language.localized(
                en: "Item path is outside the workspace root.",
                zh: "项目路径超出了当前工作区根目录。",
                ja: "アイテムのパスがワークスペースのルート外にあります。"
            )
        case .symbolicLinkNotAllowed:
            return language.localized(
                en: "Symbolic links cannot be moved into Recently Deleted.",
                zh: "不支持将符号链接移至“最近删除”。",
                ja: "シンボリックリンクは「最近削除した項目」へ移動できません。"
            )
        case .missingSourceItem:
            return language.localized(
                en: "The original item no longer exists.",
                zh: "原项目已不存在。",
                ja: "元のアイテムが見つかりません。"
            )
        case .protectedPath:
            return language.localized(
                en: "This system path cannot be moved into Recently Deleted.",
                zh: "此系统路径不能移至“最近删除”。",
                ja: "このシステムパスは「最近削除した項目」へ移動できません。"
            )
        case .invalidTrashRecord:
            return language.localized(
                en: "The Recently Deleted record is invalid.",
                zh: "“最近删除”记录无效。",
                ja: "「最近削除した項目」の記録が無効です。"
            )
        case .missingTrashedItem:
            return language.localized(
                en: "The deleted item payload is missing.",
                zh: "已删除项目的原始数据缺失。",
                ja: "削除されたアイテムのデータが見つかりません。"
            )
        case .cloudPlaceholderNotDownloaded:
            return language.localized(
                en: "This item is stored in the cloud and has not finished downloading yet.",
                zh: "此项目存储在云端且尚未下载完成。",
                ja: "このアイテムはクラウドに保存されており、ダウンロードがまだ完了していません。"
            )
        }
    }
}

public enum LeafspanDocumentTrashManager: Sendable {
    public static let defaultRetentionDays: Int = 30
    public static let retentionSecondsPerDay: TimeInterval = 86_400

    public static func trashDirectoryURL(for workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("document-trash", isDirectory: true)
    }

    public static func moveToTrash(
        itemURL: URL,
        kind: LeafspanDocumentKind,
        workspaceRoot: URL,
        lockedRelativePaths: [String] = [],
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
        if isDirectory {
            try validateDirectoryTree(at: resolvedSource, fileManager: fileManager)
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
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: entryDir, withIntermediateDirectories: true, fileManager: fileManager)

        let record = LeafspanTrashedDocumentRecord(
            id: id,
            originalRelativePath: relativePath,
            itemName: itemName,
            kind: kind,
            isDirectory: isDirectory,
            byteSize: byteSize,
            trashedAt: Date(),
            lockedRelativePaths: lockedRelativePaths
        )
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
        let trashedItemURL = entryDir.appendingPathComponent(itemName, isDirectory: isDirectory)
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let manifestData = try encoder.encode(record)
            try LeafspanCoordinatedFileIO.coordinatedWrite(manifestData, to: manifestURL, fileManager: fileManager)
            try LeafspanCoordinatedFileIO.coordinatedMove(from: resolvedSource, to: trashedItemURL, fileManager: fileManager)
        } catch {
            try? LeafspanCoordinatedFileIO.coordinatedRemove(at: entryDir, fileManager: fileManager)
            throw error
        }

        return LeafspanTrashedDocument(record: record, trashedItemURL: trashedItemURL)
    }

    public static func listTrashed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanTrashedDocument] {
        listTrashedDetailed(workspaceRoot: workspaceRoot, fileManager: fileManager).items
    }

    public static func listTrashedDetailed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> LeafspanTrashedDocumentListing {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        guard let trashDir = try? validatedTrashDirectory(for: root, fileManager: fileManager),
              let entries = try? fileManager.contentsOfDirectory(
                  at: trashDir,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return LeafspanTrashedDocumentListing(items: [], skippedCloudPlaceholderCount: 0)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var items: [LeafspanTrashedDocument] = []
        var skippedCloudPlaceholderCount = 0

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
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
                skippedCloudPlaceholderCount += 1
                continue
            }
            guard let manifestMode = lstatMode(at: manifestURL),
                  (manifestMode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager),
                  let record = decodeManifestRecord(from: data, decoder: decoder, expectedID: entryID) else {
                continue
            }
            let payloadURL = validatedEntryDir.appendingPathComponent(record.itemName, isDirectory: record.isDirectory)
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: payloadURL, fileManager: fileManager) {
                skippedCloudPlaceholderCount += 1
                continue
            }
            guard let payloadMode = lstatMode(at: payloadURL) else {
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

        return LeafspanTrashedDocumentListing(
            items: items.sorted { $0.record.trashedAt > $1.record.trashedAt },
            skippedCloudPlaceholderCount: skippedCloudPlaceholderCount
        )
    }

    @discardableResult
    public static func purgeExpired(
        workspaceRoot: URL,
        retentionDays: Int = defaultRetentionDays,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> Int {
        guard retentionDays > 0 else { return 0 }
        let listing = listTrashedDetailed(workspaceRoot: workspaceRoot, fileManager: fileManager)
        var removed = 0
        for entry in listing.items where entry.record.isExpired(retentionDays: retentionDays, now: now) {
            if (try? permanentlyDelete(entry.id, workspaceRoot: workspaceRoot, fileManager: fileManager)) != nil {
                removed += 1
            }
        }
        return removed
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
        if record.isDirectory {
            try validateDirectoryTree(at: validatedPayloadURL, fileManager: fileManager)
        }

        let intendedDestination = try validateRestoreDestination(
            relativePath: record.originalRelativePath,
            in: root,
            fileManager: fileManager
        )
        let parentDir = intendedDestination.deletingLastPathComponent()
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: parentDir, withIntermediateDirectories: true, fileManager: fileManager)

        let (finalDestination, disambiguated) = try uniqueRestoreDestination(
            for: intendedDestination,
            in: parentDir,
            fileManager: fileManager
        )

        try LeafspanCoordinatedFileIO.coordinatedMove(from: validatedPayloadURL, to: finalDestination, fileManager: fileManager)
        try? LeafspanCoordinatedFileIO.coordinatedRemove(at: entryDir, fileManager: fileManager)

        let rel = finalDestination.path.hasPrefix(rootPrefix)
            ? String(finalDestination.path.dropFirst(rootPrefix.count))
            : finalDestination.lastPathComponent
        return LeafspanDocumentRestoreResult(
            restoredURL: finalDestination,
            restoredRelativePath: rel,
            kind: record.kind,
            disambiguated: disambiguated,
            lockedRelativePaths: record.lockedRelativePaths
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
        try LeafspanCoordinatedFileIO.coordinatedRemove(at: entryDir, fileManager: fileManager)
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
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true,
                  let size = values.fileSize,
                  size > 0 else {
                continue
            }
            total &+= UInt64(size)
        }
        return total
    }

    private static func validateDirectoryTree(
        at directoryURL: URL,
        fileManager: FileManager
    ) throws {
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return
        }
        for case let entryURL as URL in enumerator {
            if let mode = lstatMode(at: entryURL),
               (mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
                throw LeafspanDocumentTrashError.symbolicLinkNotAllowed
            }
            if LeafspanPathSecurity.isSymbolicLink(at: entryURL, fileManager: fileManager) {
                throw LeafspanDocumentTrashError.symbolicLinkNotAllowed
            }
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: entryURL, fileManager: fileManager) {
                throw LeafspanDocumentTrashError.cloudPlaceholderNotDownloaded
            }
        }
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

    public static func sanitizeLockedRelativePaths(_ paths: [String]) -> [String] {
        var unique = Set<String>()
        for raw in paths {
            if raw.isEmpty {
                unique.insert("")
                continue
            }
            guard !raw.hasPrefix("/"),
                  !raw.hasPrefix("\\"),
                  !raw.contains("\0"),
                  !raw.contains("\\") else {
                continue
            }
            let components = raw.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !components.isEmpty,
                  components.allSatisfy({ isSafeSinglePathComponent($0) }) else {
                continue
            }
            unique.insert(components.joined(separator: "/"))
        }
        return unique.sorted()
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
