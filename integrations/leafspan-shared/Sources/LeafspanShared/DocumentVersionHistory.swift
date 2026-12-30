import CryptoKit
import Foundation

// MARK: - Cross-Platform Document Version History Timeline

public enum LeafspanDocumentVersionSource: String, Codable, Equatable, Sendable {
    case localSnapshot
    case cloudVersion
    case conflictCopy
    case resolvedConflictArchive
}

public struct LeafspanDocumentVersionEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let source: LeafspanDocumentVersionSource
    public let displayDate: Date
    public let fileSize: Int64?
    public let contentSHA256: String?
    public let label: String?
    public let versionURL: URL
    public let isDeletable: Bool

    public init(
        id: String,
        source: LeafspanDocumentVersionSource,
        displayDate: Date,
        fileSize: Int64? = nil,
        contentSHA256: String? = nil,
        label: String? = nil,
        versionURL: URL,
        isDeletable: Bool = false
    ) {
        self.id = id
        self.source = source
        self.displayDate = displayDate
        self.fileSize = fileSize
        self.contentSHA256 = contentSHA256
        self.label = label
        self.versionURL = versionURL
        self.isDeletable = isDeletable
    }
}

public struct LeafspanVersionSnapshotRecord: Codable, Equatable, Sendable {
    public let id: String
    public let filename: String
    public let createdAt: Date
    public let byteSize: Int64
    public let contentSHA256: String
    public let label: String?

    public init(
        id: String,
        filename: String,
        createdAt: Date,
        byteSize: Int64,
        contentSHA256: String,
        label: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.createdAt = createdAt
        self.byteSize = byteSize
        self.contentSHA256 = contentSHA256
        self.label = label
    }
}

private struct LeafspanVersionManifest: Codable, Equatable, Sendable {
    var relativePath: String
    var snapshots: [LeafspanVersionSnapshotRecord]
}

public enum LeafspanVersionDiffResult: Equatable, Sendable {
    case text([LeafspanCloudConflictDetector.DiffLine])
    case binaryOrUnavailable
}

public struct LeafspanVersionRestoreResult: Equatable, Sendable {
    public let restoredFrom: LeafspanDocumentVersionEntry
    public let safetySnapshot: LeafspanDocumentVersionEntry?
    public let restoredAt: Date

    public init(
        restoredFrom: LeafspanDocumentVersionEntry,
        safetySnapshot: LeafspanDocumentVersionEntry?,
        restoredAt: Date
    ) {
        self.restoredFrom = restoredFrom
        self.safetySnapshot = safetySnapshot
        self.restoredAt = restoredAt
    }
}

public enum LeafspanDocumentVersionHistoryError: LocalizedError, Equatable, Sendable {
    case outsideWorkspace
    case symbolicLinkNotAllowed
    case missingSourceFile
    case cloudPlaceholderNotDownloaded
    case snapshotNotFound
    case deleteNotAllowedForSource
    case unreadableVersion

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .outsideWorkspace:
            return language.localized(
                en: "Document path is outside the workspace folder.",
                zh: "文档路径超出了当前工作区文件夹。",
                ja: "ドキュメントのパスがワークスペースフォルダ外にあります。"
            )
        case .symbolicLinkNotAllowed:
            return language.localized(
                en: "Symbolic links are not supported for version history.",
                zh: "版本历史不支持符号链接。",
                ja: "バージョン履歴ではシンボリックリンクに対応していません。"
            )
        case .missingSourceFile:
            return language.localized(
                en: "The document no longer exists on disk.",
                zh: "该文档已不存在于磁盘上。",
                ja: "このドキュメントはディスク上に見つかりません。"
            )
        case .cloudPlaceholderNotDownloaded:
            return language.localized(
                en: "This file is stored in the cloud and has not been downloaded yet.",
                zh: "此文件存储在云端，尚未下载到本地。",
                ja: "このファイルはクラウドに保存されており、まだダウンロードされていません。"
            )
        case .snapshotNotFound:
            return language.localized(
                en: "The selected version snapshot could not be found.",
                zh: "未找到所选的版本快照。",
                ja: "選択したバージョンのスナップショットが見つかりません。"
            )
        case .deleteNotAllowedForSource:
            return language.localized(
                en: "Only local snapshots can be deleted from Version History.",
                zh: "版本历史中仅支持删除本地快照。",
                ja: "バージョン履歴から削除できるのはローカルのスナップショットのみです。"
            )
        case .unreadableVersion:
            return language.localized(
                en: "The selected version could not be read.",
                zh: "无法读取所选版本的内容。",
                ja: "選択したバージョンを読み込めませんでした。"
            )
        }
    }
}

/// Manages a zero-lock-in, cross-platform version history timeline on top of any unified user folder.
///
/// Combines:
/// 1. Local deduplicated snapshots stored under `<workspace>/.leafspan/history/<doc-hash>/`
/// 2. Native `NSFileVersion.otherVersionsOfItem(at:)` (iCloud Drive / APFS / Time Machine)
/// 3. Sibling conflict copies (`Note (Conflict ...).md`)
/// 4. Archived resolved conflicts in `.leafspan-resolved-conflicts/`
public enum LeafspanDocumentVersionHistory: Sendable {
    public static let defaultMaxSnapshotsPerDocument = 25
    public static let maxSnapshotByteSize: Int64 = 10 * 1024 * 1024 // 10 MB per regular file snapshot

    private static let historyRootComponents = [".leafspan", "history"]
    private static let manifestFilename = "index.json"

    public static func historyRootURL(for workspaceRoot: URL) -> URL {
        var url = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        for component in historyRootComponents {
            url = url.appendingPathComponent(component, isDirectory: true)
        }
        return url
    }

    public static func documentBucketKey(for relativePath: String) -> String {
        let normalized = relativePath.precomposedStringWithCanonicalMapping
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func bucketURL(for relativePath: String, workspaceRoot: URL) -> URL {
        historyRootURL(for: workspaceRoot)
            .appendingPathComponent(documentBucketKey(for: relativePath), isDirectory: true)
    }

    /// Captures a deduplicated local snapshot of `documentURL` if it has changed since the latest snapshot.
    /// Returns the created entry, or `nil` if the content matches the most recent snapshot.
    @discardableResult
    public static func recordSnapshot(
        for documentURL: URL,
        workspaceRoot: URL,
        label: String? = nil,
        force: Bool = false,
        now: Date = Date(),
        maxSnapshotsPerDocument: Int = defaultMaxSnapshotsPerDocument,
        fileManager: FileManager = .default
    ) throws -> LeafspanDocumentVersionEntry? {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let target = documentURL.standardizedFileURL

        guard !LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            target,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
              !relativePath.isEmpty else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }
        guard fileManager.fileExists(atPath: validatedURL.path) else {
            throw LeafspanDocumentVersionHistoryError.missingSourceFile
        }
        guard !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: validatedURL, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.cloudPlaceholderNotDownloaded
        }

        let isDir = (try? validatedURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard !isDir else {
            return nil
        }

        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL, fileManager: fileManager)
        let byteSize = Int64(data.count)
        guard byteSize <= maxSnapshotByteSize else {
            return nil
        }

        let contentHash = LeafspanSafeFileWriter.sha256Hex(data)
        let bucket = try validatedBucketURL(for: relativePath, workspaceRoot: canonicalRoot, createIfMissing: false, fileManager: fileManager)
        try ensureManifestMaterialized(in: bucket, fileManager: fileManager)
        let (manifest, corruptBackup) = try loadManifestForMutation(at: bucket, relativePath: relativePath, fileManager: fileManager)
        var mutableManifest = manifest

        if !force, let latest = mutableManifest.snapshots.max(by: { $0.createdAt < $1.createdAt }),
           latest.contentSHA256 == contentHash,
           let latestURL = validatedSnapshotFileURL(filename: latest.filename, in: bucket, fileManager: fileManager),
           fileManager.fileExists(atPath: latestURL.path) {
            return nil
        }

        _ = try validatedBucketURL(for: relativePath, workspaceRoot: canonicalRoot, createIfMissing: true, fileManager: fileManager)
        if let corruptBackup {
            preserveCorruptManifestBackup(corruptBackup, at: bucket, fileManager: fileManager)
        }

        let id = UUID().uuidString.lowercased()
        let ext = validatedURL.pathExtension
        let snapshotFilename = ext.isEmpty
            ? "snap-\(timestampToken(now))-\(id.prefix(8))"
            : "snap-\(timestampToken(now))-\(id.prefix(8)).\(ext)"
        let snapshotURL = bucket.appendingPathComponent(snapshotFilename, isDirectory: false)

        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: snapshotURL, fileManager: fileManager)

        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = LeafspanVersionSnapshotRecord(
            id: id,
            filename: snapshotFilename,
            createdAt: now,
            byteSize: byteSize,
            contentSHA256: contentHash,
            label: (trimmedLabel?.isEmpty == false) ? trimmedLabel : nil
        )
        mutableManifest.snapshots.append(record)
        mutableManifest.snapshots.sort { $0.createdAt > $1.createdAt }

        let cap = max(1, maxSnapshotsPerDocument)
        if mutableManifest.snapshots.count > cap {
            let evicted = mutableManifest.snapshots.suffix(from: cap)
            for old in evicted {
                if let oldURL = validatedSnapshotFileURL(filename: old.filename, in: bucket, fileManager: fileManager) {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: oldURL, fileManager: fileManager)
                }
            }
            mutableManifest.snapshots = Array(mutableManifest.snapshots.prefix(cap))
        }

        try saveManifest(mutableManifest, at: bucket, workspaceRoot: canonicalRoot, fileManager: fileManager)

        return LeafspanDocumentVersionEntry(
            id: "local:\(record.id)",
            source: .localSnapshot,
            displayDate: record.createdAt,
            fileSize: record.byteSize,
            contentSHA256: record.contentSHA256,
            label: record.label,
            versionURL: snapshotURL,
            isDeletable: true
        )
    }

    /// Returns a merged, newest-first timeline of all discoverable versions for `documentURL`.
    public static func listVersions(
        for documentURL: URL,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanDocumentVersionEntry] {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let target = documentURL.standardizedFileURL

        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            target,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
              !relativePath.isEmpty else {
            return []
        }

        var entries: [LeafspanDocumentVersionEntry] = []

        // 1. Local deduplicated snapshots in .leafspan/history/<hash>/
        if let bucket = try? validatedBucketURL(for: relativePath, workspaceRoot: canonicalRoot, createIfMissing: false, fileManager: fileManager) {
            let manifest = loadManifest(at: bucket, relativePath: relativePath, fileManager: fileManager)
            for record in manifest.snapshots {
                guard let url = validatedSnapshotFileURL(filename: record.filename, in: bucket, fileManager: fileManager),
                      isRegularNonSymlinkFile(at: url, fileManager: fileManager) else {
                    continue
                }
                entries.append(
                    LeafspanDocumentVersionEntry(
                        id: "local:\(record.id)",
                        source: .localSnapshot,
                        displayDate: record.createdAt,
                        fileSize: record.byteSize,
                        contentSHA256: record.contentSHA256,
                        label: record.label,
                        versionURL: url,
                        isDeletable: true
                    )
                )
            }
        }

        // 2. Native NSFileVersion (iCloud Drive / APFS / Time Machine)
        if let otherVersions = NSFileVersion.otherVersionsOfItem(at: validatedURL) {
            for version in otherVersions {
                let versionDate = version.modificationDate ?? .distantPast
                let size = (try? version.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
                let originName = version.localizedNameOfSavingComputer
                let versionID = "cloud:\(version.url.lastPathComponent):\(Int64(versionDate.timeIntervalSince1970))"
                entries.append(
                    LeafspanDocumentVersionEntry(
                        id: versionID,
                        source: .cloudVersion,
                        displayDate: versionDate,
                        fileSize: size,
                        contentSHA256: nil,
                        label: originName,
                        versionURL: version.url,
                        isDeletable: false
                    )
                )
            }
        }

        // 3. Sibling conflict copies matching this document
        let parentDir = validatedURL.deletingLastPathComponent()
        entries.append(
            contentsOf: scanConflictCopies(
                in: parentDir,
                matchingOriginal: validatedURL,
                source: .conflictCopy,
                fileManager: fileManager
            )
        )

        // 4. Resolved conflict archives in .leafspan-resolved-conflicts/
        let archiveDir = parentDir.appendingPathComponent(
            LeafspanCloudConflictDetector.resolvedArchiveDirectoryName,
            isDirectory: true
        )
        entries.append(
            contentsOf: scanConflictCopies(
                in: archiveDir,
                matchingOriginal: validatedURL,
                source: .resolvedConflictArchive,
                fileManager: fileManager
            )
        )

        return entries.sorted { lhs, rhs in
            if lhs.displayDate != rhs.displayDate {
                return lhs.displayDate > rhs.displayDate
            }
            return lhs.id < rhs.id
        }
    }

    /// Computes a bounded line-level diff between the current document and the chosen version entry.
    public static func loadDiff(
        currentURL: URL,
        versionEntry: LeafspanDocumentVersionEntry,
        maxLines: Int = 400,
        fileManager: FileManager = .default
    ) -> LeafspanVersionDiffResult {
        let current = currentURL.standardizedFileURL
        guard isSafeReadableRegularFile(at: current, fileManager: fileManager),
              isSafeReadableRegularFile(at: versionEntry.versionURL, fileManager: fileManager),
              let currentData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: current, fileManager: fileManager),
              let versionData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: versionEntry.versionURL, fileManager: fileManager),
              currentData.count <= Int(maxSnapshotByteSize),
              versionData.count <= Int(maxSnapshotByteSize),
              let currentText = decodeDiffText(currentData, url: current),
              let versionText = decodeDiffText(versionData, url: versionEntry.versionURL) else {
            return .binaryOrUnavailable
        }
        let lines = LeafspanCloudConflictDetector.computeLineDiff(
            current: currentText,
            conflict: versionText,
            maxLines: maxLines
        )
        return .text(lines)
    }

    /// Reads the raw bytes of a version entry after validating symlink, regular-file,
    /// containment, and evicted-cloud-placeholder invariants.
    public static func readVersionData(
        _ entry: LeafspanDocumentVersionEntry,
        workspaceRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> Data {
        let source = entry.versionURL.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: source, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        if entry.source == .localSnapshot, let workspaceRoot {
            let historyRoot = historyRootURL(for: workspaceRoot)
            switch LeafspanPathSecurity.validateContainedURL(
                source,
                in: historyRoot,
                allowSymlinks: false,
                fileManager: fileManager
            ) {
            case .success:
                break
            case .failure(let error):
                throw mapPathSecurityError(error)
            }
        }
        guard !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: source, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.cloudPlaceholderNotDownloaded
        }
        guard fileManager.fileExists(atPath: source.path) else {
            throw LeafspanDocumentVersionHistoryError.snapshotNotFound
        }
        guard isRegularNonSymlinkFile(at: source, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.unreadableVersion
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: source, fileManager: fileManager)
        guard Int64(data.count) <= maxSnapshotByteSize else {
            throw LeafspanDocumentVersionHistoryError.unreadableVersion
        }
        return data
    }

    /// Restores `entry` to `documentURL` non-destructively:
    /// captures a safety snapshot of the current document first, then writes the version atomically.
    @discardableResult
    public static func restoreVersion(
        _ entry: LeafspanDocumentVersionEntry,
        to documentURL: URL,
        workspaceRoot: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> LeafspanVersionRestoreResult {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let target = documentURL.standardizedFileURL

        guard !LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        guard case .success(let validatedTarget) = LeafspanPathSecurity.validateContainedURL(
            target,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ) else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }
        guard !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: validatedTarget, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.cloudPlaceholderNotDownloaded
        }
        if fileManager.fileExists(atPath: validatedTarget.path),
           !isRegularNonSymlinkFile(at: validatedTarget, fileManager: fileManager) {
            throw LeafspanDocumentVersionHistoryError.unreadableVersion
        }

        let replacementData = try readVersionData(entry, workspaceRoot: canonicalRoot, fileManager: fileManager)

        var safetySnapshot: LeafspanDocumentVersionEntry?
        if fileManager.fileExists(atPath: validatedTarget.path) {
            safetySnapshot = try recordSnapshot(
                for: validatedTarget,
                workspaceRoot: canonicalRoot,
                label: "Before Restore",
                force: false,
                now: now,
                fileManager: fileManager
            )
        }

        try LeafspanCoordinatedFileIO.coordinatedWrite(
            replacementData,
            to: validatedTarget,
            fileManager: fileManager
        )

        return LeafspanVersionRestoreResult(
            restoredFrom: entry,
            safetySnapshot: safetySnapshot,
            restoredAt: now
        )
    }

    /// Deletes a local snapshot from `.leafspan/history/`. Refuses non-local sources.
    public static func deleteSnapshot(
        _ entry: LeafspanDocumentVersionEntry,
        for documentURL: URL,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        guard entry.source == .localSnapshot, entry.isDeletable else {
            throw LeafspanDocumentVersionHistoryError.deleteNotAllowedForSource
        }
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let target = documentURL.standardizedFileURL

        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            target,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
              !relativePath.isEmpty else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }

        let bucket = try validatedBucketURL(for: relativePath, workspaceRoot: canonicalRoot, createIfMissing: false, fileManager: fileManager)
        try ensureManifestMaterialized(in: bucket, fileManager: fileManager)
        let (loadedManifest, corruptBackup) = try loadManifestForMutation(at: bucket, relativePath: relativePath, fileManager: fileManager)
        if let corruptBackup {
            preserveCorruptManifestBackup(corruptBackup, at: bucket, fileManager: fileManager)
            throw LeafspanDocumentVersionHistoryError.unreadableVersion
        }
        var manifest = loadedManifest
        let rawID = entry.id.hasPrefix("local:") ? String(entry.id.dropFirst("local:".count)) : entry.id
        guard let index = manifest.snapshots.firstIndex(where: { $0.id == rawID }) else {
            throw LeafspanDocumentVersionHistoryError.snapshotNotFound
        }
        let removed = manifest.snapshots[index]
        guard isSafeSinglePathComponent(removed.filename) else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }
        let candidateFileURL = bucket.appendingPathComponent(removed.filename, isDirectory: false)
        guard !LeafspanPathSecurity.isSymbolicLink(at: candidateFileURL, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        let validatedFileURL: URL
        switch LeafspanPathSecurity.validateContainedURL(
            candidateFileURL,
            in: bucket,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success(let contained):
            validatedFileURL = contained
        case .failure(let error):
            throw mapPathSecurityError(error)
        }
        manifest.snapshots.remove(at: index)
        if fileManager.fileExists(atPath: validatedFileURL.path) {
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: validatedFileURL, fileManager: fileManager)
        }
        try saveManifest(manifest, at: bucket, workspaceRoot: canonicalRoot, fileManager: fileManager)
    }

    /// Migrates local version history bucket(s) after a document or folder is renamed/moved.
    /// Returns the number of document history buckets relocated.
    @discardableResult
    public static func relocateHistory(
        from oldURL: URL,
        to newURL: URL,
        workspaceRoot: URL,
        isDirectory: Bool = false,
        fileManager: FileManager = .default
    ) throws -> Int {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        guard !LeafspanPathSecurity.isSymbolicLink(at: oldURL.standardizedFileURL, fileManager: fileManager),
              !LeafspanPathSecurity.isSymbolicLink(at: newURL.standardizedFileURL, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        guard case .success(let validatedOld) = LeafspanPathSecurity.validateContainedURL(
            oldURL.standardizedFileURL,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              case .success(let validatedNew) = LeafspanPathSecurity.validateContainedURL(
            newURL.standardizedFileURL,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let oldRel = LeafspanWorkspaceIdentity.relativePath(of: validatedOld, under: canonicalRoot),
              let newRel = LeafspanWorkspaceIdentity.relativePath(of: validatedNew, under: canonicalRoot),
              !oldRel.isEmpty,
              !newRel.isEmpty else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }

        guard oldRel != newRel else { return 0 }

        if !isDirectory {
            return try relocateSingleHistoryBucket(
                fromRelativePath: oldRel,
                toRelativePath: newRel,
                workspaceRoot: canonicalRoot,
                fileManager: fileManager
            ) ? 1 : 0
        }

        let historyRoot = historyRootURL(for: canonicalRoot)
        guard !LeafspanPathSecurity.isSymbolicLink(at: historyRoot, fileManager: fileManager),
              fileManager.fileExists(atPath: historyRoot.path),
              let entries = try? fileManager.contentsOfDirectory(
                at: historyRoot,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else {
            return 0
        }

        let oldPrefix = oldRel.hasSuffix("/") ? oldRel : oldRel + "/"
        let newPrefix = newRel.hasSuffix("/") ? newRel : newRel + "/"
        var pendingMoves: [(oldPath: String, newPath: String)] = []

        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            let manifestURL = entry.appendingPathComponent(manifestFilename, isDirectory: false)
            guard !LeafspanPathSecurity.isSymbolicLink(at: manifestURL, fileManager: fileManager),
                  !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: manifestURL, fileManager: fileManager),
                  isRegularNonSymlinkFile(at: manifestURL, fileManager: fileManager),
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager) else {
                continue
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let manifest = try? decoder.decode(LeafspanVersionManifest.self, from: data) else { continue }
            if manifest.relativePath.hasPrefix(oldPrefix) {
                let suffix = String(manifest.relativePath.dropFirst(oldPrefix.count))
                pendingMoves.append((manifest.relativePath, newPrefix + suffix))
            }
        }

        var movedCount = 0
        for move in pendingMoves {
            if try relocateSingleHistoryBucket(
                fromRelativePath: move.oldPath,
                toRelativePath: move.newPath,
                workspaceRoot: canonicalRoot,
                fileManager: fileManager
            ) {
                movedCount += 1
            }
        }
        return movedCount
    }

    // MARK: - Helpers

    private static func relocateSingleHistoryBucket(
        fromRelativePath oldRel: String,
        toRelativePath newRel: String,
        workspaceRoot canonicalRoot: URL,
        fileManager: FileManager
    ) throws -> Bool {
        let oldBucket = try validatedBucketURL(for: oldRel, workspaceRoot: canonicalRoot, createIfMissing: false, fileManager: fileManager)
        guard fileManager.fileExists(atPath: oldBucket.path) else {
            return false
        }
        try ensureManifestMaterialized(in: oldBucket, fileManager: fileManager)
        var oldManifest = loadManifest(at: oldBucket, relativePath: oldRel, fileManager: fileManager)
        guard !oldManifest.snapshots.isEmpty || fileManager.fileExists(atPath: oldBucket.appendingPathComponent(manifestFilename).path) else {
            return false
        }

        let newBucket = try validatedBucketURL(for: newRel, workspaceRoot: canonicalRoot, createIfMissing: false, fileManager: fileManager)
        if LeafspanWorkspacePathUtilities.isSamePath(oldBucket, newBucket) {
            oldManifest.relativePath = newRel
            try saveManifest(oldManifest, at: oldBucket, workspaceRoot: canonicalRoot, fileManager: fileManager)
            return true
        }

        if !fileManager.fileExists(atPath: newBucket.path) {
            _ = try validatedDirectoryChain(
                to: newBucket.deletingLastPathComponent(),
                under: canonicalRoot,
                createIfMissing: true,
                fileManager: fileManager
            )
            try LeafspanCoordinatedFileIO.coordinatedMove(from: oldBucket, to: newBucket, fileManager: fileManager)
            oldManifest.relativePath = newRel
            try saveManifest(oldManifest, at: newBucket, workspaceRoot: canonicalRoot, fileManager: fileManager)
            return true
        }

        // Destination bucket already exists: merge snapshots without overwriting newer entries.
        try ensureManifestMaterialized(in: newBucket, fileManager: fileManager)
        var destManifest = loadManifest(at: newBucket, relativePath: newRel, fileManager: fileManager)
        var existingIDs = Set(destManifest.snapshots.map(\.id))
        var existingFilenames = Set(destManifest.snapshots.map(\.filename))

        for record in oldManifest.snapshots where !existingIDs.contains(record.id) && !existingFilenames.contains(record.filename) {
            guard let sourceFile = validatedSnapshotFileURL(filename: record.filename, in: oldBucket, fileManager: fileManager),
                  let destFile = validatedSnapshotFileURL(filename: record.filename, in: newBucket, fileManager: fileManager),
                  isSafeReadableRegularFile(at: sourceFile, fileManager: fileManager) else {
                continue
            }
            if !fileManager.fileExists(atPath: destFile.path) {
                try LeafspanCoordinatedFileIO.coordinatedMove(from: sourceFile, to: destFile, fileManager: fileManager)
            }
            destManifest.snapshots.append(record)
            existingIDs.insert(record.id)
            existingFilenames.insert(record.filename)
        }

        destManifest.relativePath = newRel
        destManifest.snapshots.sort { $0.createdAt > $1.createdAt }
        try saveManifest(destManifest, at: newBucket, workspaceRoot: canonicalRoot, fileManager: fileManager)
        try? LeafspanCoordinatedFileIO.coordinatedRemove(at: oldBucket, fileManager: fileManager)
        return true
    }

    private static func scanConflictCopies(
        in directory: URL,
        matchingOriginal originalURL: URL,
        source: LeafspanDocumentVersionSource,
        fileManager: FileManager
    ) -> [LeafspanDocumentVersionEntry] {
        guard !LeafspanPathSecurity.isSymbolicLink(at: directory, fileManager: fileManager),
              fileManager.fileExists(atPath: directory.path),
              let items = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let expectedFilename = originalURL.lastPathComponent
        var results: [LeafspanDocumentVersionEntry] = []

        for item in items {
            guard case .success(let validatedItem) = LeafspanPathSecurity.validateContainedURL(
                item,
                in: directory,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                continue
            }
            let values = try? validatedItem.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else {
                continue
            }
            guard LeafspanCloudConflictDetector.isConflictCopyFilename(validatedItem.lastPathComponent),
                  let derivedOriginal = LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: validatedItem),
                  derivedOriginal.lastPathComponent == expectedFilename else {
                continue
            }
            let modifiedAt = values?.contentModificationDate ?? .distantPast
            let fileSize = values?.fileSize.map { Int64($0) }
            results.append(
                LeafspanDocumentVersionEntry(
                    id: "\(source.rawValue):\(validatedItem.lastPathComponent)",
                    source: source,
                    displayDate: modifiedAt,
                    fileSize: fileSize,
                    contentSHA256: nil,
                    label: validatedItem.lastPathComponent,
                    versionURL: validatedItem,
                    isDeletable: false
                )
            )
        }
        return results
    }

    private static func ensureManifestMaterialized(in bucket: URL, fileManager: FileManager) throws {
        let manifestURL = bucket.appendingPathComponent(manifestFilename, isDirectory: false)
        if LeafspanPathSecurity.isSymbolicLink(at: manifestURL, fileManager: fileManager) {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        if LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: manifestURL, fileManager: fileManager) {
            throw LeafspanDocumentVersionHistoryError.cloudPlaceholderNotDownloaded
        }
    }

    private static func loadManifestForMutation(
        at bucket: URL,
        relativePath: String,
        fileManager: FileManager
    ) throws -> (manifest: LeafspanVersionManifest, corruptBackupData: Data?) {
        let url = bucket.appendingPathComponent(manifestFilename, isDirectory: false)
        guard !LeafspanPathSecurity.isSymbolicLink(at: url, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        guard !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: url, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.cloudPlaceholderNotDownloaded
        }
        guard fileManager.fileExists(atPath: url.path) else {
            return (LeafspanVersionManifest(relativePath: relativePath, snapshots: []), nil)
        }
        guard isRegularNonSymlinkFile(at: url, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.unreadableVersion
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url, fileManager: fileManager)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(LeafspanVersionManifest.self, from: data) {
            return (decoded, nil)
        }
        return (LeafspanVersionManifest(relativePath: relativePath, snapshots: []), data)
    }

    private static func preserveCorruptManifestBackup(
        _ rawData: Data,
        at bucket: URL,
        fileManager: FileManager
    ) {
        let stamp = timestampToken(Date())
        let suffix = UUID().uuidString.prefix(6).lowercased()
        let backupURL = bucket.appendingPathComponent("index.corrupt-\(stamp)-\(suffix).json", isDirectory: false)
        guard !LeafspanPathSecurity.isSymbolicLink(at: backupURL, fileManager: fileManager) else { return }
        try? LeafspanCoordinatedFileIO.coordinatedWrite(rawData, to: backupURL, fileManager: fileManager)
    }

    private static func loadManifest(
        at bucket: URL,
        relativePath: String,
        fileManager: FileManager
    ) -> LeafspanVersionManifest {
        let url = bucket.appendingPathComponent(manifestFilename, isDirectory: false)
        guard !LeafspanPathSecurity.isSymbolicLink(at: url, fileManager: fileManager),
              !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: url, fileManager: fileManager),
              isRegularNonSymlinkFile(at: url, fileManager: fileManager),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url, fileManager: fileManager) else {
            return LeafspanVersionManifest(relativePath: relativePath, snapshots: [])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(LeafspanVersionManifest.self, from: data) {
            return decoded
        }
        return LeafspanVersionManifest(relativePath: relativePath, snapshots: [])
    }

    private static func saveManifest(
        _ manifest: LeafspanVersionManifest,
        at bucket: URL,
        workspaceRoot canonicalRoot: URL,
        fileManager: FileManager
    ) throws {
        _ = try validatedDirectoryChain(to: bucket, under: canonicalRoot, createIfMissing: true, fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        let url = bucket.appendingPathComponent(manifestFilename, isDirectory: false)
        guard !LeafspanPathSecurity.isSymbolicLink(at: url, fileManager: fileManager) else {
            throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url, fileManager: fileManager)
    }

    private static func validatedBucketURL(
        for relativePath: String,
        workspaceRoot canonicalRoot: URL,
        createIfMissing: Bool,
        fileManager: FileManager
    ) throws -> URL {
        let bucket = bucketURL(for: relativePath, workspaceRoot: canonicalRoot)
        return try validatedDirectoryChain(to: bucket, under: canonicalRoot, createIfMissing: createIfMissing, fileManager: fileManager)
    }

    private static func validatedDirectoryChain(
        to directory: URL,
        under canonicalRoot: URL,
        createIfMissing: Bool,
        fileManager: FileManager
    ) throws -> URL {
        let rootStd = canonicalRoot.standardizedFileURL
        let targetStd = directory.standardizedFileURL
        let rootComponents = rootStd.pathComponents
        let targetComponents = targetStd.pathComponents
        guard targetComponents.count > rootComponents.count,
              Array(targetComponents.prefix(rootComponents.count)) == rootComponents else {
            throw LeafspanDocumentVersionHistoryError.outsideWorkspace
        }

        var current = rootStd
        for component in targetComponents.dropFirst(rootComponents.count) {
            current = current.appendingPathComponent(component, isDirectory: true)
            if LeafspanPathSecurity.isSymbolicLink(at: current, fileManager: fileManager) {
                throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
            }
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: current.path, isDirectory: &isDir) {
                guard isDir.boolValue else {
                    throw LeafspanDocumentVersionHistoryError.unreadableVersion
                }
            } else if createIfMissing {
                try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                    at: current,
                    withIntermediateDirectories: false,
                    fileManager: fileManager
                )
            }
        }
        return targetStd
    }

    private static func validatedSnapshotFileURL(
        filename: String,
        in bucket: URL,
        fileManager: FileManager
    ) -> URL? {
        guard isSafeSinglePathComponent(filename) else { return nil }
        let candidate = bucket.appendingPathComponent(filename, isDirectory: false)
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: bucket,
            allowSymlinks: false,
            fileManager: fileManager
        ) else {
            return nil
        }
        return validated
    }

    private static func isSafeSinglePathComponent(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.contains("/")
            && !value.contains("\\")
            && !value.contains("\0")
    }

    private static func isRegularNonSymlinkFile(at url: URL, fileManager: FileManager) -> Bool {
        let std = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: std, fileManager: fileManager),
              let values = try? std.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private static func isSafeReadableRegularFile(at url: URL, fileManager: FileManager) -> Bool {
        let std = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: std, fileManager: fileManager),
              !LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: std, fileManager: fileManager),
              let values = try? std.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true else {
            return false
        }
        if let size = values.fileSize, Int64(size) > maxSnapshotByteSize {
            return false
        }
        return true
    }

    private static func decodeDiffText(_ data: Data, url: URL) -> String? {
        if !data.contains(0x00), let utf8 = String(data: data, encoding: .utf8) {
            let stripped = utf8.hasPrefix("\u{FEFF}") ? String(utf8.dropFirst()) : utf8
            return LeafspanLineEnding.normalizeToLF(stripped)
        }
        let textExtensions: Set<String> = ["md", "markdown", "txt", "opml"]
        guard textExtensions.contains(url.pathExtension.lowercased()),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        return decoded.textNormalizedLF
    }

    private static func mapPathSecurityError(_ error: LeafspanPathSecurityError) -> LeafspanDocumentVersionHistoryError {
        switch error {
        case .symlinkDetected:
            return .symbolicLinkNotAllowed
        case .emptyPath, .nullByteDetected, .absolutePathNotAllowed, .escapesWorkspaceRoot:
            return .outsideWorkspace
        }
    }

    private static func timestampToken(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
