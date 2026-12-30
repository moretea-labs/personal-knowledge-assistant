import CryptoKit
import Foundation

// MARK: - 1. Sandbox Bookmark Stale / Revoke Coordinator

public enum LeafspanBookmarkResolutionOutcome: Equatable, Sendable {
    case resolved(url: URL, refreshedBookmarkData: Data?)
    case staleNeedsReauthorization(lastKnownPath: String, reason: String)
    case revokedOrInvalid(lastKnownPath: String, reason: String)
}

public enum LeafspanBookmarkCoordinator: Sendable {
    public static func resolve(
        bookmarkData: Data,
        securityScoped: Bool,
        lastKnownPath: String,
        resolveURL: (Data) throws -> (url: URL, isStale: Bool),
        startAccessing: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        stopAccessing: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() },
        refreshBookmark: (URL) throws -> Data
    ) -> LeafspanBookmarkResolutionOutcome {
        guard !bookmarkData.isEmpty else {
            return .revokedOrInvalid(
                lastKnownPath: lastKnownPath,
                reason: "Security-scoped bookmark data is empty."
            )
        }

        let resolved: (url: URL, isStale: Bool)
        do {
            resolved = try resolveURL(bookmarkData)
        } catch {
            return .revokedOrInvalid(
                lastKnownPath: lastKnownPath,
                reason: "Bookmark resolution failed: \(error.localizedDescription)"
            )
        }

        let canonicalURL = resolved.url.standardizedFileURL.resolvingSymlinksInPath()
        if securityScoped {
            let granted = startAccessing(canonicalURL)
            guard granted else {
                return .revokedOrInvalid(
                    lastKnownPath: canonicalURL.path,
                    reason: "Security-scoped resource access was denied or revoked."
                )
            }
        }

        if resolved.isStale {
            do {
                let refreshed = try refreshBookmark(canonicalURL)
                return .resolved(url: canonicalURL, refreshedBookmarkData: refreshed)
            } catch {
                if securityScoped {
                    stopAccessing(canonicalURL)
                }
                return .staleNeedsReauthorization(
                    lastKnownPath: canonicalURL.path,
                    reason: "Bookmark is stale and refresh failed: \(error.localizedDescription)"
                )
            }
        }

        return .resolved(url: canonicalURL, refreshedBookmarkData: nil)
    }
}

// MARK: - 2. Symlink & Path Traversal Security Guard

public enum LeafspanPathSecurityError: Error, Equatable, LocalizedError, Sendable {
    case emptyPath
    case nullByteDetected
    case absolutePathNotAllowed(String)
    case symlinkDetected(String)
    case escapesWorkspaceRoot(candidate: String, root: String)

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .emptyPath:
            return language.localized(
                en: "Path must not be empty.",
                zh: "路径不能为空。",
                ja: "パスは空にできません。"
            )
        case .nullByteDetected:
            return language.localized(
                en: "Path contains an invalid null byte.",
                zh: "路径包含无效的空字节。",
                ja: "パスに無効なヌル文字が含まれています。"
            )
        case .absolutePathNotAllowed(let path):
            return language.localized(
                en: "Absolute path is not allowed: \(path)",
                zh: "不允许使用绝对路径：\(path)",
                ja: "絶対パスは使用できません：\(path)"
            )
        case .symlinkDetected(let path):
            return language.localized(
                en: "Symbolic link is not allowed inside workspace boundary: \(path)",
                zh: "工作区边界内不允许符号链接：\(path)",
                ja: "ワークスペース境界内ではシンボリックリンクを使用できません：\(path)"
            )
        case .escapesWorkspaceRoot(let candidate, let root):
            return language.localized(
                en: "Path '\(candidate)' escapes workspace root '\(root)'.",
                zh: "路径“\(candidate)”超出工作区根目录“\(root)”。",
                ja: "パス「\(candidate)」がワークスペースのルート「\(root)」を超えています。"
            )
        }
    }
}

public enum LeafspanPathSecurity: Sendable {
    public static func validateContainedURL(
        _ candidate: URL,
        in workspaceRoot: URL,
        allowSymlinks: Bool = false,
        fileManager: FileManager = .default
    ) -> Result<URL, LeafspanPathSecurityError> {
        let rawPath = candidate.path
        if rawPath.isEmpty { return .failure(.emptyPath) }
        if rawPath.contains("\0") { return .failure(.nullByteDetected) }

        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalCandidate = candidate.standardizedFileURL.resolvingSymlinksInPath()

        let rootPrefix = canonicalRoot.path == "/"
            ? "/"
            : (canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/")

        guard canonicalCandidate.path == canonicalRoot.path || canonicalCandidate.path.hasPrefix(rootPrefix) else {
            return .failure(.escapesWorkspaceRoot(candidate: canonicalCandidate.path, root: canonicalRoot.path))
        }

        if !allowSymlinks {
            let stdRoot = workspaceRoot.standardizedFileURL
            let stdPrefix = stdRoot.path == "/" ? "/" : (stdRoot.path.hasSuffix("/") ? stdRoot.path : stdRoot.path + "/")
            let rawSegments = rawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            let hasDotDot = rawSegments.contains("..")

            if !hasDotDot, rawPath == canonicalRoot.path || rawPath.hasPrefix(rootPrefix) {
                let rel = rawPath == canonicalRoot.path ? "" : String(rawPath.dropFirst(rootPrefix.count))
                if let symlinkPath = firstSymbolicLink(under: canonicalRoot, relativePath: rel, fileManager: fileManager) {
                    return .failure(.symlinkDetected(symlinkPath))
                }
            } else if !hasDotDot, rawPath == stdRoot.path || rawPath.hasPrefix(stdPrefix) {
                let rel = rawPath == stdRoot.path ? "" : String(rawPath.dropFirst(stdPrefix.count))
                if let symlinkPath = firstSymbolicLink(under: canonicalRoot, relativePath: rel, fileManager: fileManager) {
                    return .failure(.symlinkDetected(symlinkPath))
                }
            } else {
                switch validateUnanchoredPath(
                    rawSegments: rawSegments,
                    canonicalRoot: canonicalRoot,
                    canonicalCandidatePath: canonicalCandidate.path,
                    fileManager: fileManager
                ) {
                case .success:
                    break
                case .failure(let error):
                    return .failure(error)
                }
            }
        }

        return .success(canonicalCandidate)
    }

    private static func firstSymbolicLink(
        under canonicalRoot: URL,
        relativePath: String,
        fileManager: FileManager
    ) -> String? {
        guard !relativePath.isEmpty else { return nil }
        var probe = canonicalRoot
        for component in relativePath.split(separator: "/").map(String.init) where !component.isEmpty && component != "." {
            probe.appendPathComponent(component)
            if isSymbolicLink(at: probe, fileManager: fileManager) {
                return probe.path
            }
        }
        return nil
    }

    private static func validateUnanchoredPath(
        rawSegments: [String],
        canonicalRoot: URL,
        canonicalCandidatePath: String,
        fileManager: FileManager
    ) -> Result<Void, LeafspanPathSecurityError> {
        var enteredRoot = canonicalRoot.path == "/"
        var prefixURL = URL(fileURLWithPath: "/", isDirectory: true)
        var probe = canonicalRoot
        var depthInsideRoot = 0

        for seg in rawSegments where seg != "." {
            if !enteredRoot {
                if seg == ".." {
                    if prefixURL.path != "/" {
                        prefixURL.deleteLastPathComponent()
                    }
                } else {
                    prefixURL.appendPathComponent(seg)
                }
                if prefixURL.standardizedFileURL.resolvingSymlinksInPath().path == canonicalRoot.path {
                    enteredRoot = true
                    probe = canonicalRoot
                    depthInsideRoot = 0
                }
                continue
            }

            if seg == ".." {
                guard depthInsideRoot > 0 else {
                    return .failure(.escapesWorkspaceRoot(candidate: canonicalCandidatePath, root: canonicalRoot.path))
                }
                probe.deleteLastPathComponent()
                depthInsideRoot -= 1
                continue
            }

            probe.appendPathComponent(seg)
            depthInsideRoot += 1
            if isSymbolicLink(at: probe, fileManager: fileManager) {
                return .failure(.symlinkDetected(probe.path))
            }
        }

        guard enteredRoot else {
            return .failure(.symlinkDetected(canonicalCandidatePath))
        }
        return .success(())
    }

    public static func validateRelativePath(
        _ relativePath: String,
        in workspaceRoot: URL,
        allowSymlinks: Bool = false,
        fileManager: FileManager = .default
    ) -> Result<URL, LeafspanPathSecurityError> {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.emptyPath) }
        guard !trimmed.contains("\0") else { return .failure(.nullByteDetected) }
        guard !trimmed.hasPrefix("/") && !trimmed.hasPrefix("\\") else {
            return .failure(.absolutePathNotAllowed(relativePath))
        }

        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for seg in segments {
            if seg == ".." || seg == "." || seg.isEmpty {
                return .failure(.escapesWorkspaceRoot(candidate: relativePath, root: workspaceRoot.path))
            }
        }

        var candidate = workspaceRoot.standardizedFileURL
        for seg in segments {
            candidate.appendPathComponent(seg)
        }
        return validateContainedURL(candidate, in: workspaceRoot, allowSymlinks: allowSymlinks, fileManager: fileManager)
    }

    public static func isSymbolicLink(at url: URL, fileManager: FileManager = .default) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }
}

// MARK: - 3. Workspace Unlink Cleanup Scope

public struct LeafspanWorkspaceUnlinkPolicy: Equatable, Sendable {
    public let removeRegisteredBookmarks: Bool
    public let purgeDerivedIndexScope: Bool
    public let clearRebuildableCaches: Bool
    public let pruneScopedPreferences: Bool

    public static let standard = LeafspanWorkspaceUnlinkPolicy(
        removeRegisteredBookmarks: true,
        purgeDerivedIndexScope: true,
        clearRebuildableCaches: true,
        pruneScopedPreferences: true
    )

    public init(
        removeRegisteredBookmarks: Bool = true,
        purgeDerivedIndexScope: Bool = true,
        clearRebuildableCaches: Bool = true,
        pruneScopedPreferences: Bool = true
    ) {
        self.removeRegisteredBookmarks = removeRegisteredBookmarks
        self.purgeDerivedIndexScope = purgeDerivedIndexScope
        self.clearRebuildableCaches = clearRebuildableCaches
        self.pruneScopedPreferences = pruneScopedPreferences
    }
}

public struct LeafspanWorkspaceUnlinkReceipt: Codable, Equatable, Sendable {
    public let workspacePath: String
    public let workspaceID: String
    public let canonicalFilesUntouched: Bool
    public let removedPreferenceKeysCount: Int
    public let reclaimedCacheBytes: UInt64
    public let purgedDerivedIndex: Bool
    public let stoppedSecurityScope: Bool
    public let errors: [String]
}

public enum LeafspanWorkspaceUnlinkCleaner: Sendable {
    public static func unlink(
        workspaceRoot: URL,
        policy: LeafspanWorkspaceUnlinkPolicy = .standard,
        defaults: UserDefaults = .standard,
        cacheDirectories: [URL] = [],
        stopSecurityScope: ((URL) -> Void)? = nil,
        removeBookmarkEntry: ((URL) -> Void)? = nil,
        purgeDerivedIndex: ((URL) -> Bool)? = nil,
        fileManager: FileManager = .default
    ) -> LeafspanWorkspaceUnlinkReceipt {
        let canonical = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let workspaceID = LeafspanWorkspaceIdentity.computeID(for: canonical)
        var removedPrefs = 0
        var reclaimedBytes: UInt64 = 0
        var purgedIndex = false
        var stoppedScope = false
        var errors: [String] = []

        if policy.removeRegisteredBookmarks {
            removeBookmarkEntry?(canonical)
        }

        if let stopSecurityScope {
            stopSecurityScope(canonical)
            stoppedScope = true
        }

        if policy.pruneScopedPreferences {
            let pathPrefix = canonical.path.hasSuffix("/") ? canonical.path : canonical.path + "/"
            let allKeys = Array(defaults.dictionaryRepresentation().keys)
            for key in allKeys {
                if key.hasPrefix(LeafspanWorkspacePreferenceCleanup.studyNotePrefix) {
                    let docPath = String(key.dropFirst(LeafspanWorkspacePreferenceCleanup.studyNotePrefix.count))
                    if docPath == canonical.path || docPath.hasPrefix(pathPrefix) {
                        defaults.removeObject(forKey: key)
                        removedPrefs += 1
                    }
                } else if key.hasPrefix(LeafspanWorkspacePreferenceCleanup.sessionContextPrefix) {
                    let suffix = String(key.dropFirst(LeafspanWorkspacePreferenceCleanup.sessionContextPrefix.count))
                    if suffix == workspaceID || suffix.hasPrefix(workspaceID + ".") {
                        defaults.removeObject(forKey: key)
                        removedPrefs += 1
                    }
                } else if key.contains(workspaceID) && key.hasPrefix("leafspan.") {
                    defaults.removeObject(forKey: key)
                    removedPrefs += 1
                }
            }
        }

        if policy.clearRebuildableCaches && !cacheDirectories.isEmpty {
            reclaimedBytes = LeafspanTempAndCacheCleaner.clearRebuildableCaches(
                cacheDirectories: cacheDirectories,
                workspaceRoots: [],
                indexDatabaseURL: nil,
                fileManager: fileManager
            )
        }

        if policy.purgeDerivedIndexScope, let purgeDerivedIndex {
            purgedIndex = purgeDerivedIndex(canonical)
            if !purgedIndex {
                errors.append("Derived index purge returned false for workspace \(workspaceID).")
            }
        }

        return LeafspanWorkspaceUnlinkReceipt(
            workspacePath: canonical.path,
            workspaceID: workspaceID,
            canonicalFilesUntouched: true,
            removedPreferenceKeysCount: removedPrefs,
            reclaimedCacheBytes: reclaimedBytes,
            purgedDerivedIndex: purgedIndex,
            stoppedSecurityScope: stoppedScope,
            errors: errors
        )
    }
}

// MARK: - 5. Version Upgrade Compatibility & Rollback

public enum LeafspanCompatibilityDecision: Equatable, Sendable {
    case compatible
    case requiresMigration(fromVersion: Int, toVersion: Int)
    case incompatibleTooNew(dataVersion: Int, maxSupportedVersion: Int)
}

public enum LeafspanCompatibilityMatrix: Sendable {
    public static let currentBackupFormatVersion = 1
    public static let minSupportedBackupFormatVersion = 1

    public static func evaluate(
        dataVersion: Int,
        minSupportedVersion: Int = minSupportedBackupFormatVersion,
        currentVersion: Int = currentBackupFormatVersion
    ) -> LeafspanCompatibilityDecision {
        if dataVersion > currentVersion {
            return .incompatibleTooNew(dataVersion: dataVersion, maxSupportedVersion: currentVersion)
        }
        if dataVersion < minSupportedVersion {
            return .incompatibleTooNew(dataVersion: dataVersion, maxSupportedVersion: currentVersion)
        }
        if dataVersion < currentVersion {
            return .requiresMigration(fromVersion: dataVersion, toVersion: currentVersion)
        }
        return .compatible
    }
}

public struct LeafspanUpgradeSnapshot: Codable, Equatable, Sendable {
    public let snapshotID: String
    public let fromAppVersion: String
    public let toAppVersion: String
    public let fromSchemaVersion: Int
    public let toSchemaVersion: Int
    public let backupManifestURL: URL?
    public let dbRollbackURL: URL?
    public let createdAt: Date

    public init(
        snapshotID: String = UUID().uuidString,
        fromAppVersion: String,
        toAppVersion: String,
        fromSchemaVersion: Int,
        toSchemaVersion: Int,
        backupManifestURL: URL?,
        dbRollbackURL: URL?,
        createdAt: Date = Date()
    ) {
        self.snapshotID = snapshotID
        self.fromAppVersion = fromAppVersion
        self.toAppVersion = toAppVersion
        self.fromSchemaVersion = fromSchemaVersion
        self.toSchemaVersion = toSchemaVersion
        self.backupManifestURL = backupManifestURL
        self.dbRollbackURL = dbRollbackURL
        self.createdAt = createdAt
    }
}

// MARK: - 6. User Data Backup, Restore & Portable Export

public enum LeafspanBackupItemCategory: String, Codable, Equatable, Sendable {
    case canonicalDocument
    case attachment
    case userMetadata
}

public struct LeafspanBackupManifestEntry: Codable, Equatable, Sendable {
    public let relativePath: String
    public let sha256: String
    public let byteCount: UInt64
    public let category: LeafspanBackupItemCategory
}

public struct LeafspanUserDataBackupManifest: Codable, Equatable, Sendable {
    public let formatVersion: Int
    public let appVersion: String
    public let coreSchemaVersion: Int
    public let createdAt: Date
    public let workspaceFingerprint: String
    public let entries: [LeafspanBackupManifestEntry]
}

public struct LeafspanBackupExportResult: Equatable, Sendable {
    public let backupDirectory: URL
    public let manifestURL: URL
    public let manifest: LeafspanUserDataBackupManifest
    public let totalBytes: UInt64
}

public struct LeafspanBackupRestoreResult: Equatable, Sendable {
    public let restoredCount: Int
    public let conflictCount: Int
    public let skippedCount: Int
    public let conflictURLs: [URL]
}

public enum LeafspanRestoreConflictPolicy: Sendable {
    case createConflictCopy
    case skipExisting
    case overwriteExisting
}

public enum LeafspanBackupError: Error, Equatable, LocalizedError, Sendable {
    case invalidManifest
    case incompatibleVersion(dataVersion: Int, maxSupportedVersion: Int)
    case checksumMismatch(relativePath: String)
    case missingPayloadFile(relativePath: String)
    case unsafePath(String)

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .invalidManifest:
            return language.localized(
                en: "Backup manifest is missing or unreadable.",
                zh: "备份清单缺失或无法读取。",
                ja: "バックアップのマニフェストが見つからないか、読み取れません。"
            )
        case .incompatibleVersion(let found, let maxSupported):
            return language.localized(
                en: "Backup format version \(found) is not supported by this app version (max \(maxSupported)).",
                zh: "当前应用版本不支持备份格式版本 \(found)（最高支持版本 \(maxSupported)）。",
                ja: "バックアップ形式バージョン \(found) はこのアプリバージョンでは非対応です（最大 \(maxSupported)）。"
            )
        case .checksumMismatch(let path):
            return language.localized(
                en: "Backup integrity check failed (SHA-256 mismatch) for \(path).",
                zh: "备份完整性校验失败（SHA-256 不匹配）：\(path)。",
                ja: "バックアップの整合性検証に失敗しました（SHA-256 不一致）：\(path)。"
            )
        case .missingPayloadFile(let path):
            return language.localized(
                en: "Backup payload file is missing: \(path).",
                zh: "缺少备份数据文件：\(path)。",
                ja: "バックアップのデータファイルが見つかりません：\(path)。"
            )
        case .unsafePath(let path):
            return language.localized(
                en: "Unsafe path rejected during backup/restore: \(path).",
                zh: "备份/恢复过程中拒绝了不安全路径：\(path)。",
                ja: "バックアップ/復元中に安全でないパスが拒否されました：\(path)。"
            )
        }
    }
}

public enum LeafspanPortableExportManager: Sendable {
    private static let excludedDerivedSuffixes = [".db", ".db-wal", ".db-shm", ".tmp", ".partial"]

    public static func exportBackup(
        from workspaceRoot: URL,
        to destinationDirectory: URL,
        appVersion: String,
        coreSchemaVersion: Int,
        extraUserMetadata: [String: Data] = [:],
        ignoreRules: LeafspanIgnoreRules? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> LeafspanBackupExportResult {
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalDestination = destinationDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let effectiveIgnore = ignoreRules ?? LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fileManager)
        let payloadDir = canonicalDestination.appendingPathComponent("payload", isDirectory: true)
        if isSymbolicLink(at: destinationDirectory, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath(destinationDirectory.lastPathComponent)
        }
        if isSymbolicLink(at: payloadDir, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath("payload")
        }
        try fileManager.createDirectory(at: payloadDir, withIntermediateDirectories: true)

        let workspaceExport = try exportWorkspaceFiles(
            from: canonicalRoot,
            to: payloadDir,
            excludedDestination: canonicalDestination,
            ignoreRules: effectiveIgnore,
            fileManager: fileManager
        )
        let metadataExport = try exportExtraUserMetadata(
            extraUserMetadata,
            to: payloadDir,
            fileManager: fileManager
        )
        let entries = workspaceExport.entries + metadataExport.entries
        let totalBytes = workspaceExport.totalBytes + metadataExport.totalBytes

        let manifest = LeafspanUserDataBackupManifest(
            formatVersion: LeafspanCompatibilityMatrix.currentBackupFormatVersion,
            appVersion: appVersion,
            coreSchemaVersion: coreSchemaVersion,
            createdAt: now,
            workspaceFingerprint: LeafspanWorkspaceIdentity.computeID(for: canonicalRoot),
            entries: entries.sorted { $0.relativePath < $1.relativePath }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        let manifestURL = canonicalDestination.appendingPathComponent("manifest.json")
        if isSymbolicLink(at: manifestURL, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath("manifest.json")
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(manifestData, to: manifestURL, fileManager: fileManager)

        return LeafspanBackupExportResult(
            backupDirectory: canonicalDestination,
            manifestURL: manifestURL,
            manifest: manifest,
            totalBytes: totalBytes
        )
    }

    private static func exportWorkspaceFiles(
        from canonicalRoot: URL,
        to payloadDir: URL,
        excludedDestination: URL,
        ignoreRules: LeafspanIgnoreRules,
        fileManager: FileManager
    ) throws -> (entries: [LeafspanBackupManifestEntry], totalBytes: UInt64) {
        var entries: [LeafspanBackupManifestEntry] = []
        var totalBytes: UInt64 = 0
        guard let enumerator = fileManager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return (entries, totalBytes)
        }

        let relPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        let excludedPrefix = excludedDestination.path.hasSuffix("/")
            ? excludedDestination.path
            : excludedDestination.path + "/"
        while let item = enumerator.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
                item,
                in: canonicalRoot,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            if validatedURL.path == excludedDestination.path || validatedURL.path.hasPrefix(excludedPrefix) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            guard validatedURL.path.hasPrefix(relPrefix) else { continue }
            let relPath = String(validatedURL.path.dropFirst(relPrefix.count))
            guard !relPath.isEmpty else { continue }

            if ignoreRules.isIgnored(relativePath: relPath, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            if isDir || isExcludedDerivedFile(validatedURL.lastPathComponent) { continue }
            if isHiddenICloudPlaceholderFilename(validatedURL.lastPathComponent)
                || LeafspanCloudFileInspector.isDataless(validatedURL) {
                continue
            }

            let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL, fileManager: fileManager)
            guard case .success(let targetFile) = LeafspanPathSecurity.validateRelativePath(
                relPath,
                in: payloadDir,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                throw LeafspanBackupError.unsafePath(relPath)
            }
            try fileManager.createDirectory(at: targetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: targetFile, fileManager: fileManager)
            entries.append(LeafspanBackupManifestEntry(
                relativePath: relPath,
                sha256: LeafspanSafeFileWriter.sha256Hex(data),
                byteCount: UInt64(data.count),
                category: backupItemCategory(for: validatedURL, relativePath: relPath)
            ))
            totalBytes += UInt64(data.count)
        }
        return (entries, totalBytes)
    }

    private static func exportExtraUserMetadata(
        _ extraUserMetadata: [String: Data],
        to payloadDir: URL,
        fileManager: FileManager
    ) throws -> (entries: [LeafspanBackupManifestEntry], totalBytes: UInt64) {
        var entries: [LeafspanBackupManifestEntry] = []
        var totalBytes: UInt64 = 0
        for (metaName, metaData) in extraUserMetadata.sorted(by: { $0.key < $1.key }) {
            let safeRel = ".leafspan/\(metaName)"
            guard metaName == metaName.trimmingCharacters(in: .whitespacesAndNewlines),
                  case .success(let targetFile) = LeafspanPathSecurity.validateRelativePath(safeRel, in: payloadDir, allowSymlinks: false, fileManager: fileManager) else {
                throw LeafspanBackupError.unsafePath(safeRel)
            }
            try fileManager.createDirectory(at: targetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LeafspanCoordinatedFileIO.coordinatedWrite(metaData, to: targetFile, fileManager: fileManager)
            entries.append(LeafspanBackupManifestEntry(
                relativePath: safeRel,
                sha256: LeafspanSafeFileWriter.sha256Hex(metaData),
                byteCount: UInt64(metaData.count),
                category: .userMetadata
            ))
            totalBytes += UInt64(metaData.count)
        }
        return (entries, totalBytes)
    }

    private static func isExcludedDerivedFile(_ filename: String) -> Bool {
        let lowerName = filename.lowercased()
        return excludedDerivedSuffixes.contains(where: { lowerName.hasSuffix($0) })
            || lowerName.contains(".corrupt-")
            || lowerName.contains(".shadow-")
    }

    private static func isHiddenICloudPlaceholderFilename(_ filename: String) -> Bool {
        filename.hasPrefix(".") && filename.hasSuffix(".icloud") && filename.count > ".icloud".count + 1
    }

    public static func isSymbolicLink(at url: URL, fileManager: FileManager = .default) -> Bool {
        let standardized = url.standardizedFileURL
        if let values = try? standardized.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: standardized.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    private static func normalizedManifestJSONData(from data: Data) throws -> Data {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let stripped = Data(data.dropFirst(3))
            guard !stripped.isEmpty, !stripped.contains(0x00) else {
                throw LeafspanBackupError.invalidManifest
            }
            return stripped
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                throw LeafspanBackupError.invalidManifest
            }
            return Data(decoded.textNormalizedLF.utf8)
        }
        guard !data.contains(0x00) else {
            throw LeafspanBackupError.invalidManifest
        }
        return data
    }

    private static func backupItemCategory(for url: URL, relativePath: String) -> LeafspanBackupItemCategory {
        let ext = url.pathExtension.lowercased()
        if ["md", "markdown", "txt", "leafspanmap", "leafspanink"].contains(ext) {
            return .canonicalDocument
        } else if relativePath.hasPrefix(".leafspan/") {
            return .userMetadata
        } else {
            return .attachment
        }
    }

    private enum RestoreEntryOutcome {
        case restored
        case conflict
        case skipped
    }

    public static func restoreBackup(
        from backupDirectory: URL,
        to targetWorkspaceRoot: URL,
        conflictPolicy: LeafspanRestoreConflictPolicy = .createConflictCopy,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> LeafspanBackupRestoreResult {
        let (manifest, payloadDir) = try loadValidatedManifest(from: backupDirectory, fileManager: fileManager)

        if isSymbolicLink(at: targetWorkspaceRoot, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath(targetWorkspaceRoot.lastPathComponent)
        }
        try fileManager.createDirectory(at: targetWorkspaceRoot, withIntermediateDirectories: true)
        let canonicalTargetRoot = targetWorkspaceRoot.standardizedFileURL.resolvingSymlinksInPath()

        var restoredCount = 0
        var conflictCount = 0
        var skippedCount = 0
        var conflictURLs: [URL] = []

        var seenRelativePaths: Set<String> = []
        for entry in manifest.entries {
            guard entry.relativePath == entry.relativePath.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw LeafspanBackupError.unsafePath(entry.relativePath)
            }
            let normalizedRelativePath = entry.relativePath.replacingOccurrences(of: "\\", with: "/")
            guard seenRelativePaths.insert(normalizedRelativePath).inserted else {
                throw LeafspanBackupError.invalidManifest
            }
            switch try restoreEntry(
                entry,
                from: payloadDir,
                to: canonicalTargetRoot,
                conflictPolicy: conflictPolicy,
                now: now,
                fileManager: fileManager,
                conflictURLs: &conflictURLs
            ) {
            case .restored:
                restoredCount += 1
            case .conflict:
                conflictCount += 1
            case .skipped:
                skippedCount += 1
            }
        }

        return LeafspanBackupRestoreResult(
            restoredCount: restoredCount,
            conflictCount: conflictCount,
            skippedCount: skippedCount,
            conflictURLs: conflictURLs
        )
    }

    private static func loadValidatedManifest(
        from backupDirectory: URL,
        fileManager: FileManager
    ) throws -> (manifest: LeafspanUserDataBackupManifest, payloadDir: URL) {
        if isSymbolicLink(at: backupDirectory, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath(backupDirectory.lastPathComponent)
        }
        let canonicalBackupDir = backupDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let manifestURL = canonicalBackupDir.appendingPathComponent("manifest.json")
        let payloadDir = canonicalBackupDir.appendingPathComponent("payload", isDirectory: true)
        if isSymbolicLink(at: manifestURL, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath("manifest.json")
        }
        if isSymbolicLink(at: payloadDir, fileManager: fileManager) {
            throw LeafspanBackupError.unsafePath("payload")
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager),
              let rawManifestData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager),
              let manifestData = try? normalizedManifestJSONData(from: rawManifestData) else {
            throw LeafspanBackupError.invalidManifest
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(LeafspanUserDataBackupManifest.self, from: manifestData) else {
            throw LeafspanBackupError.invalidManifest
        }
        if case .incompatibleTooNew(let found, let maxSupported) = LeafspanCompatibilityMatrix.evaluate(dataVersion: manifest.formatVersion) {
            throw LeafspanBackupError.incompatibleVersion(dataVersion: found, maxSupportedVersion: maxSupported)
        }
        return (manifest, payloadDir)
    }

    private static func restoreEntry(
        _ entry: LeafspanBackupManifestEntry,
        from payloadDir: URL,
        to canonicalTargetRoot: URL,
        conflictPolicy: LeafspanRestoreConflictPolicy,
        now: Date,
        fileManager: FileManager,
        conflictURLs: inout [URL]
    ) throws -> RestoreEntryOutcome {
        let sourceValidation = LeafspanPathSecurity.validateRelativePath(
            entry.relativePath,
            in: payloadDir,
            allowSymlinks: false,
            fileManager: fileManager
        )
        let destValidation = LeafspanPathSecurity.validateRelativePath(
            entry.relativePath,
            in: canonicalTargetRoot,
            allowSymlinks: false,
            fileManager: fileManager
        )
        guard case .success(let sourceURL) = sourceValidation,
              case .success(let destURL) = destValidation else {
            throw LeafspanBackupError.unsafePath(entry.relativePath)
        }
        var isSourceDirectory: ObjCBool = false
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: sourceURL, fileManager: fileManager),
              fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isSourceDirectory),
              !isSourceDirectory.boolValue else {
            throw LeafspanBackupError.missingPayloadFile(relativePath: entry.relativePath)
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: sourceURL, fileManager: fileManager)
        guard UInt64(data.count) == entry.byteCount,
              LeafspanSafeFileWriter.sha256Hex(data) == entry.sha256 else {
            throw LeafspanBackupError.checksumMismatch(relativePath: entry.relativePath)
        }

        try fileManager.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var isDestDirectory: ObjCBool = false
        let destExists = fileManager.fileExists(atPath: destURL.path, isDirectory: &isDestDirectory)
        let destEvicted = !destExists && LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destURL, fileManager: fileManager)
        guard destExists || destEvicted else {
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destURL, fileManager: fileManager)
            return .restored
        }
        if destExists && isDestDirectory.boolValue {
            throw LeafspanBackupError.unsafePath(entry.relativePath)
        }
        if destExists,
           let existingData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: destURL, fileManager: fileManager),
           existingData == data {
            return .restored
        }
        switch conflictPolicy {
        case .skipExisting:
            return .skipped
        case .createConflictCopy:
            let conflictURL = LeafspanSafeFileWriter.uniqueConflictURL(for: destURL, now: now, fileManager: fileManager)
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: conflictURL, fileManager: fileManager)
            conflictURLs.append(conflictURL)
            return .conflict
        case .overwriteExisting:
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destURL, fileManager: fileManager)
            return .restored
        }
    }
}
