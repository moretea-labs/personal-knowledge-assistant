import CryptoKit
import Foundation
#if canImport(os)
import os
#endif

public enum LeafspanWorkspaceIsolationError: LocalizedError, Equatable, Sendable {
    case outsideWorkspace(path: String, workspaceRoot: String)
    case missingSourceFile(path: String)

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .outsideWorkspace(let path, let workspaceRoot):
            return language.localized(
                en: "Path \(path) is outside workspace \(workspaceRoot).",
                zh: "路径 \(path) 位于工作区 \(workspaceRoot) 之外。",
                ja: "パス \(path) はワークスペース \(workspaceRoot) の外にあります。"
            )
        case .missingSourceFile(let path):
            return language.localized(
                en: "Source file does not exist at \(path).",
                zh: "源文件不存在：\(path)。",
                ja: "ソースファイルが存在しません：\(path)。"
            )
        }
    }
}

public enum LeafspanWorkspaceIdentity: Sendable {
    public static func canonicalRoot(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    public static func computeID(for rootURL: URL) -> String {
        let canonical = canonicalRoot(rootURL).path
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func relativePath(of url: URL, under rootURL: URL) -> String? {
        let root = canonicalRoot(rootURL)
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path
        let targetPath = target.path
        if targetPath == rootPath {
            return ""
        }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard targetPath.hasPrefix(prefix) else {
            return nil
        }
        return String(targetPath.dropFirst(prefix.count))
    }
}

public struct LeafspanFileIdentity: Codable, Equatable, Hashable, Sendable {
    public let workspaceID: String
    public let relativePath: String
    public let fileResourceIdentifierHex: String?
    public let documentIdentifier: Int?
    public let modifiedAt: Date?
    public let fileSize: Int64?
    public let contentSHA256: String?

    public init(
        workspaceID: String,
        relativePath: String,
        fileResourceIdentifierHex: String?,
        documentIdentifier: Int?,
        modifiedAt: Date?,
        fileSize: Int64?,
        contentSHA256: String?
    ) {
        self.workspaceID = workspaceID
        self.relativePath = relativePath
        self.fileResourceIdentifierHex = fileResourceIdentifierHex
        self.documentIdentifier = documentIdentifier
        self.modifiedAt = modifiedAt
        self.fileSize = fileSize
        self.contentSHA256 = contentSHA256
    }

    public func matchesPhysicalIdentity(of other: LeafspanFileIdentity) -> Bool {
        guard workspaceID == other.workspaceID else { return false }
        if let lhsID = fileResourceIdentifierHex, let rhsID = other.fileResourceIdentifierHex, lhsID == rhsID {
            return true
        }
        if let lhsDoc = documentIdentifier, let rhsDoc = other.documentIdentifier, lhsDoc == rhsDoc {
            return true
        }
        return relativePath == other.relativePath
    }
}

public enum LeafspanFileIdentityResolver: Sendable {
    public static func resolve(
        url: URL,
        workspaceRoot: URL,
        includeContentHash: Bool = false,
        fileManager: FileManager = .default
    ) throws -> LeafspanFileIdentity {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            url,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
              !relativePath.isEmpty else {
            throw LeafspanWorkspaceIsolationError.outsideWorkspace(
                path: url.standardizedFileURL.path,
                workspaceRoot: canonicalRoot.path
            )
        }
        guard fileManager.fileExists(atPath: validatedURL.path) else {
            throw LeafspanWorkspaceIsolationError.missingSourceFile(path: validatedURL.path)
        }

        let keys: Set<URLResourceKey> = [
            .fileResourceIdentifierKey,
            .documentIdentifierKey,
            .contentModificationDateKey,
            .fileSizeKey
        ]
        let values = try? validatedURL.resourceValues(forKeys: keys)
        let resourceIDHex = (values?.fileResourceIdentifier as? NSData).map { data in
            Data(referencing: data).map { String(format: "%02x", $0) }.joined()
        }
        let docID = values?.documentIdentifier
        let modifiedAt = values?.contentModificationDate
        let fileSize = values?.fileSize.map { Int64($0) }

        let sha256: String?
        if includeContentHash,
           let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL, fileManager: fileManager) {
            sha256 = LeafspanSafeFileWriter.sha256Hex(data)
        } else {
            sha256 = nil
        }

        return LeafspanFileIdentity(
            workspaceID: LeafspanWorkspaceIdentity.computeID(for: canonicalRoot),
            relativePath: relativePath,
            fileResourceIdentifierHex: resourceIDHex,
            documentIdentifier: docID,
            modifiedAt: modifiedAt,
            fileSize: fileSize,
            contentSHA256: sha256
        )
    }

    public static func matchRenamedOrMoved(
        identity: LeafspanFileIdentity,
        in workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        guard LeafspanWorkspaceIdentity.computeID(for: canonicalRoot) == identity.workspaceID else {
            return nil
        }
        let direct = canonicalRoot.appendingPathComponent(identity.relativePath)
        if case .success(let validatedDirect) = LeafspanPathSecurity.validateContainedURL(
            direct,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
           fileManager.fileExists(atPath: validatedDirect.path),
           let directIdentity = try? resolve(url: validatedDirect, workspaceRoot: canonicalRoot, fileManager: fileManager),
           identity.matchesPhysicalIdentity(of: directIdentity) {
            return validatedDirect
        }

        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fileManager)
        guard let enumerator = fileManager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [
                .fileResourceIdentifierKey,
                .documentIdentifierKey,
                .isRegularFileKey,
                .isDirectoryKey,
                .isSymbolicLinkKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let candidate as URL in enumerator {
            let values = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDirectory = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if let rel = LeafspanWorkspaceIdentity.relativePath(of: candidate, under: canonicalRoot),
               !rel.isEmpty,
               ignoreRules.isIgnored(relativePath: rel, isDirectory: isDirectory) {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            guard let candidateIdentity = try? resolve(
                url: candidate,
                workspaceRoot: canonicalRoot,
                fileManager: fileManager
            ) else {
                continue
            }
            if let lhs = identity.fileResourceIdentifierHex,
               let rhs = candidateIdentity.fileResourceIdentifierHex,
               lhs == rhs {
                return candidate
            }
            if let lhsDoc = identity.documentIdentifier,
               let rhsDoc = candidateIdentity.documentIdentifier,
               lhsDoc == rhsDoc {
                return candidate
            }
        }
        return nil
    }
}

public enum LeafspanCloudConflictKind: String, Codable, Equatable, Sendable {
    case unresolvedFileProviderVersions
    case evictedPlaceholder
    case conflictCopy
}

public struct LeafspanCloudConflictItem: Equatable, Sendable {
    public let url: URL
    public let relativePath: String
    public let kind: LeafspanCloudConflictKind
    public let unresolvedVersionCount: Int
    public let conflictCopyURLs: [URL]

    public init(
        url: URL,
        relativePath: String,
        kind: LeafspanCloudConflictKind,
        unresolvedVersionCount: Int,
        conflictCopyURLs: [URL]
    ) {
        self.url = url
        self.relativePath = relativePath
        self.kind = kind
        self.unresolvedVersionCount = unresolvedVersionCount
        self.conflictCopyURLs = conflictCopyURLs
    }
}

public enum LeafspanCloudConflictResolutionStrategy: Equatable, Sendable {
    case keepCurrentAndPreserveConflictCopies
    case keepConflictCopyAndArchiveCurrent(conflictCopyURL: URL)
    case keepBoth
}

public enum LeafspanCloudConflictDetector: Sendable {
    public static func hasUnresolvedCloudConflicts(at url: URL) -> Bool {
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
        if !versions.isEmpty {
            return true
        }
        let values = try? url.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey])
        return values?.ubiquitousItemHasUnresolvedConflicts == true
    }

    public static func isEvictedCloudPlaceholder(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager)
    }

    private static func isHiddenICloudPlaceholderFilename(_ filename: String) -> Bool {
        filename.hasPrefix(".") && filename.hasSuffix(".icloud") && filename.count > ".icloud".count + 1
    }


    public static func isConflictCopyFilename(_ filename: String) -> Bool {
        filename.contains(" (Conflict ")
    }

    public static func inspectFile(
        at url: URL,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> LeafspanCloudConflictItem? {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            url,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ),
              let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
              !relativePath.isEmpty else {
            return nil
        }
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: validatedURL) ?? []
        let hasUnresolvedFlag = (try? validatedURL.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey]))?.ubiquitousItemHasUnresolvedConflicts == true
        if !versions.isEmpty || hasUnresolvedFlag {
            return LeafspanCloudConflictItem(
                url: validatedURL,
                relativePath: relativePath,
                kind: .unresolvedFileProviderVersions,
                unresolvedVersionCount: max(versions.count, hasUnresolvedFlag ? 1 : 0),
                conflictCopyURLs: []
            )
        }
        if isEvictedCloudPlaceholder(at: validatedURL, fileManager: fileManager)
            || isHiddenICloudPlaceholderFilename(validatedURL.lastPathComponent) {
            return LeafspanCloudConflictItem(
                url: validatedURL,
                relativePath: relativePath,
                kind: .evictedPlaceholder,
                unresolvedVersionCount: 0,
                conflictCopyURLs: []
            )
        }
        if isConflictCopyFilename(validatedURL.lastPathComponent) {
            return LeafspanCloudConflictItem(
                url: validatedURL,
                relativePath: relativePath,
                kind: .conflictCopy,
                unresolvedVersionCount: 0,
                conflictCopyURLs: [validatedURL]
            )
        }
        return nil
    }

    public static func scanWorkspaceConflicts(
        root: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanCloudConflictItem] {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(root)
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fileManager)
        guard let enumerator = fileManager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .ubiquitousItemHasUnresolvedConflictsKey,
                .ubiquitousItemDownloadingStatusKey
            ]
        ) else {
            return []
        }

        var results: [LeafspanCloudConflictItem] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDirectory = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                if isDirectory {
                    enumerator.skipDescendants()
                    continue
                }
                if !isHiddenICloudPlaceholderFilename(name) {
                    continue
                }
            }
            if let rel = LeafspanWorkspaceIdentity.relativePath(of: url, under: canonicalRoot),
               !rel.isEmpty,
               ignoreRules.isIgnored(relativePath: rel, isDirectory: isDirectory) {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if isDirectory && url.pathExtension.lowercased() == "leafnote" {
                enumerator.skipDescendants()
                if let item = inspectFile(at: url, workspaceRoot: canonicalRoot, fileManager: fileManager) {
                    results.append(item)
                } else if !LeafspanCloudFileInspector.evictedItemURLs(
                    under: url,
                    maxEntries: 128,
                    fileManager: fileManager
                ).isEmpty,
                case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
                    url,
                    in: canonicalRoot,
                    allowSymlinks: false,
                    fileManager: fileManager
                ),
                let relativePath = LeafspanWorkspaceIdentity.relativePath(of: validatedURL, under: canonicalRoot),
                !relativePath.isEmpty {
                    results.append(
                        LeafspanCloudConflictItem(
                            url: validatedURL,
                            relativePath: relativePath,
                            kind: .evictedPlaceholder,
                            unresolvedVersionCount: 0,
                            conflictCopyURLs: []
                        )
                    )
                }
                continue
            }
            if let item = inspectFile(at: url, workspaceRoot: canonicalRoot, fileManager: fileManager) {
                results.append(item)
            }
        }
        return results.sorted { $0.relativePath < $1.relativePath }
    }

    /// Resolves a conflict explicitly without silent last-writer-wins deletion.
    /// Returns the URL of the archived/preserved copy when one is created.
    @discardableResult
    public static func resolveConflict(
        at url: URL,
        strategy: LeafspanCloudConflictResolutionStrategy,
        workspaceRoot: URL? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL? {
        let target = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) else {
            throw CocoaError(.fileWriteNoPermission)
        }

        switch strategy {
        case .keepCurrentAndPreserveConflictCopies:
            let archiveBase = archiveBaseURL(for: target, workspaceRoot: workspaceRoot)
            return try preserveConflictVersions(
                for: target,
                archiveIntoDirectory: archiveBase,
                now: now,
                fileManager: fileManager
            )
        case .keepBoth:
            return try preserveConflictVersions(
                for: target,
                archiveIntoDirectory: nil,
                now: now,
                fileManager: fileManager
            )
        case .keepConflictCopyAndArchiveCurrent(let conflictCopyURL):
            let cleanCopy = conflictCopyURL.standardizedFileURL
            guard !LeafspanPathSecurity.isSymbolicLink(at: cleanCopy, fileManager: fileManager) else {
                throw CocoaError(.fileReadNoPermission)
            }
            guard !isEvictedCloudPlaceholder(at: cleanCopy, fileManager: fileManager) else {
                throw CocoaError(.fileReadUnknown)
            }
            guard cleanCopy != target else {
                return nil
            }
            // Read the replacement conflict copy before creating an archive backup so a missing
            // or unreadable copy never leaves an orphan backup file on disk.
            let replacementData = try LeafspanCoordinatedFileIO.coordinatedRead(from: cleanCopy, fileManager: fileManager)
            guard !isEvictedCloudPlaceholder(at: target, fileManager: fileManager) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let archiveBase = archiveBaseURL(for: target, workspaceRoot: workspaceRoot)
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: archiveBase,
                withIntermediateDirectories: true,
                fileManager: fileManager
            )
            var archivedURL: URL?
            if fileManager.fileExists(atPath: target.path) {
                let backupNameSource = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: now, fileManager: fileManager)
                let backupURL = uniqueArchiveURL(in: archiveBase, for: backupNameSource, fileManager: fileManager)
                let currentData = try LeafspanCoordinatedFileIO.coordinatedRead(from: target, fileManager: fileManager)
                try LeafspanCoordinatedFileIO.coordinatedWrite(currentData, to: backupURL, fileManager: fileManager)
                archivedURL = backupURL
            }
            let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []
            for version in versions where version.url.standardizedFileURL != cleanCopy {
                guard !isEvictedCloudPlaceholder(at: version.url, fileManager: fileManager) else {
                    throw CocoaError(.fileReadUnknown)
                }
                let versionData = try LeafspanCoordinatedFileIO.coordinatedRead(from: version.url, fileManager: fileManager)
                let versionNameSource = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: now, fileManager: fileManager)
                let versionArchiveURL = uniqueArchiveURL(in: archiveBase, for: versionNameSource, fileManager: fileManager)
                try LeafspanCoordinatedFileIO.coordinatedWrite(versionData, to: versionArchiveURL, fileManager: fileManager)
            }
            try LeafspanCoordinatedFileIO.coordinatedWrite(replacementData, to: target, fileManager: fileManager)
            for version in versions {
                version.isResolved = true
            }
            return archivedURL
        }
    }

    public struct DiffLine: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case unchanged
            case removed
            case added
        }
        public let id: Int
        public let kind: Kind
        public let text: String

        public init(id: Int, kind: Kind, text: String) {
            self.id = id
            self.kind = kind
            self.text = text
        }
    }

    private static let conflictCopySuffixRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #" \(Conflict \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}(?:-\d+)?\)$"#
    )

    public static let resolvedArchiveDirectoryName = ".leafspan-resolved-conflicts"

    /// Extracts the sibling original document URL from a conflict copy filename such as
    /// `Note (Conflict 2026-12-27 12-00-00).md` -> `Note.md`.
    public static func originalDocumentURL(forConflictCopy url: URL) -> URL? {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        guard isConflictCopyFilename(url.lastPathComponent) else {
            return nil
        }
        let cleanedStem: String
        if let regex = conflictCopySuffixRegex,
           let match = regex.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
           let range = Range(match.range, in: stem) {
            cleanedStem = String(stem[..<range.lowerBound])
        } else if let fallbackRange = stem.range(of: " (Conflict ", options: .backwards) {
            cleanedStem = String(stem[..<fallbackRange.lowerBound])
        } else {
            return nil
        }
        guard !cleanedStem.isEmpty else { return nil }
        let filename = ext.isEmpty ? cleanedStem : "\(cleanedStem).\(ext)"
        return dir.appendingPathComponent(filename, isDirectory: false)
    }

    /// Computes a bounded line-level diff between the current document and a conflict copy.
    public static func computeLineDiff(
        current: String,
        conflict: String,
        maxLines: Int = 400
    ) -> [DiffLine] {
        let currentLines = current.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let conflictLines = conflict.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var prefix = 0
        let minCount = min(currentLines.count, conflictLines.count)
        while prefix < minCount && currentLines[prefix] == conflictLines[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < (minCount - prefix)
            && currentLines[currentLines.count - 1 - suffix] == conflictLines[conflictLines.count - 1 - suffix] {
            suffix += 1
        }

        let midCurrent = Array(currentLines[prefix..<(currentLines.count - suffix)])
        let midConflict = Array(conflictLines[prefix..<(conflictLines.count - suffix)])

        var raw: [(DiffLine.Kind, String)] = []
        raw.reserveCapacity(min(currentLines.count + conflictLines.count, maxLines))

        for line in currentLines[..<prefix] {
            raw.append((.unchanged, line))
        }

        let n = midCurrent.count
        let m = midConflict.count
        if n * m <= 40_000 && n > 0 && m > 0 {
            var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    if midCurrent[i] == midConflict[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
            var i = 0
            var j = 0
            while i < n && j < m {
                if midCurrent[i] == midConflict[j] {
                    raw.append((.unchanged, midCurrent[i]))
                    i += 1
                    j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] {
                    raw.append((.removed, midCurrent[i]))
                    i += 1
                } else {
                    raw.append((.added, midConflict[j]))
                    j += 1
                }
            }
            while i < n { raw.append((.removed, midCurrent[i])); i += 1 }
            while j < m { raw.append((.added, midConflict[j])); j += 1 }
        } else {
            for line in midCurrent { raw.append((.removed, line)) }
            for line in midConflict { raw.append((.added, line)) }
        }

        if suffix > 0 {
            for line in currentLines[(currentLines.count - suffix)...] {
                raw.append((.unchanged, line))
            }
        }

        let capped = raw.prefix(maxLines)
        return capped.enumerated().map { DiffLine(id: $0.offset, kind: $0.element.0, text: $0.element.1) }
    }

    /// Resolves a standalone `.conflictCopy` file without silent data loss or silent no-op.
    /// Archived files are moved into `.leafspan-resolved-conflicts` so they are no longer
    /// flagged by `scanWorkspaceConflicts` while remaining 100% recoverable.
    @discardableResult
    public static func resolveStandaloneConflictCopy(
        at conflictCopyURL: URL,
        strategy: LeafspanCloudConflictResolutionStrategy,
        workspaceRoot: URL? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL? {
        let cleanCopy = conflictCopyURL.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: cleanCopy, fileManager: fileManager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard !isEvictedCloudPlaceholder(at: cleanCopy, fileManager: fileManager) else {
            throw CocoaError(.fileReadUnknown)
        }
        guard fileManager.fileExists(atPath: cleanCopy.path) else {
            throw CocoaError(.fileNoSuchFile)
        }

        let archiveBase = archiveBaseURL(for: cleanCopy, workspaceRoot: workspaceRoot)

        switch strategy {
        case .keepBoth:
            let dir = cleanCopy.deletingLastPathComponent()
            let ext = cleanCopy.pathExtension
            let stem = cleanCopy.deletingPathExtension().lastPathComponent
            let baseStem: String
            if let range = stem.range(of: " (Conflict ", options: .backwards) {
                baseStem = stem.replacingCharacters(in: range, with: " (Kept Copy ")
            } else {
                baseStem = "\(stem) (Kept Copy)"
            }
            var idx = 0
            let destinationURL: URL
            while true {
                let suffix = idx == 0 ? "" : "-\(idx)"
                let name = ext.isEmpty ? "\(baseStem)\(suffix)" : "\(baseStem)\(suffix).\(ext)"
                let candidate = dir.appendingPathComponent(name, isDirectory: false)
                if !fileManager.fileExists(atPath: candidate.path) {
                    destinationURL = candidate
                    break
                }
                idx += 1
            }
            try LeafspanCoordinatedFileIO.coordinatedMove(from: cleanCopy, to: destinationURL, fileManager: fileManager)
            return destinationURL

        case .keepCurrentAndPreserveConflictCopies:
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: archiveBase, withIntermediateDirectories: true, fileManager: fileManager)
            let archivedCopyURL = uniqueArchiveURL(in: archiveBase, for: cleanCopy, fileManager: fileManager)
            try LeafspanCoordinatedFileIO.coordinatedMove(from: cleanCopy, to: archivedCopyURL, fileManager: fileManager)
            return archivedCopyURL

        case .keepConflictCopyAndArchiveCurrent:
            guard let originalURL = originalDocumentURL(forConflictCopy: cleanCopy) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            guard !LeafspanPathSecurity.isSymbolicLink(at: originalURL, fileManager: fileManager) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            guard !isEvictedCloudPlaceholder(at: originalURL, fileManager: fileManager) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            if LeafspanCloudConflictPackageHelper.isDirectory(at: cleanCopy, fileManager: fileManager) {
                return try LeafspanCloudConflictPackageHelper.replaceDirectoryPackage(
                    cleanCopy: cleanCopy,
                    originalURL: originalURL,
                    archiveBase: archiveBase,
                    workspaceRoot: workspaceRoot,
                    now: now,
                    fileManager: fileManager
                )
            }
            // Read replacement data before creating any archive directory or backup file.
            let replacementData = try LeafspanCoordinatedFileIO.coordinatedRead(from: cleanCopy, fileManager: fileManager)
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: archiveBase, withIntermediateDirectories: true, fileManager: fileManager)

            var archivedOriginalURL: URL?
            if fileManager.fileExists(atPath: originalURL.path) {
                let currentData = try LeafspanCoordinatedFileIO.coordinatedRead(from: originalURL, fileManager: fileManager)
                let backupNameSource = LeafspanSafeFileWriter.uniqueConflictURL(for: originalURL, now: now, fileManager: fileManager)
                let archiveTarget = uniqueArchiveURL(in: archiveBase, for: backupNameSource, fileManager: fileManager)
                try LeafspanCoordinatedFileIO.coordinatedWrite(currentData, to: archiveTarget, fileManager: fileManager)
                archivedOriginalURL = archiveTarget
            }

            try LeafspanCoordinatedFileIO.coordinatedWrite(replacementData, to: originalURL, fileManager: fileManager)

            let archivedCopyURL = uniqueArchiveURL(in: archiveBase, for: cleanCopy, fileManager: fileManager)
            try LeafspanCoordinatedFileIO.coordinatedMove(from: cleanCopy, to: archivedCopyURL, fileManager: fileManager)

            let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: originalURL) ?? []
            for version in versions {
                version.isResolved = true
            }
            return archivedOriginalURL ?? archivedCopyURL
        }
    }

    private static func preserveConflictVersions(
        for target: URL,
        archiveIntoDirectory archiveBase: URL?,
        now: Date,
        fileManager: FileManager
    ) throws -> URL? {
        var preservedURL: URL?
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []
        var createdArchiveDir = false
        for version in versions {
            guard !isEvictedCloudPlaceholder(at: version.url, fileManager: fileManager) else {
                throw CocoaError(.fileReadUnknown)
            }
            let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: version.url, fileManager: fileManager)
            let destinationURL: URL
            if let archiveBase {
                if !createdArchiveDir {
                    try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                        at: archiveBase,
                        withIntermediateDirectories: true,
                        fileManager: fileManager
                    )
                    createdArchiveDir = true
                }
                let nameSource = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: now, fileManager: fileManager)
                destinationURL = uniqueArchiveURL(in: archiveBase, for: nameSource, fileManager: fileManager)
            } else {
                destinationURL = uniqueKeptCopyURL(nextTo: target, now: now, fileManager: fileManager)
            }
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destinationURL, fileManager: fileManager)
            preservedURL = preservedURL ?? destinationURL
            version.isResolved = true
        }
        return preservedURL
    }
}

public struct LeafspanOfflineWriteEntry: Codable, Equatable, Sendable {
    public let id: String
    public let workspaceID: String
    public let relativePath: String
    public let content: String
    public let expectedModifiedAt: Date?
    public let expectedSHA256: String?
    public let createdAt: Date
    public let reason: String

    public init(
        id: String = UUID().uuidString,
        workspaceID: String,
        relativePath: String,
        content: String,
        expectedModifiedAt: Date?,
        expectedSHA256: String?,
        createdAt: Date = Date(),
        reason: String
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.relativePath = relativePath
        self.content = content
        self.expectedModifiedAt = expectedModifiedAt
        self.expectedSHA256 = expectedSHA256
        self.createdAt = createdAt
        self.reason = reason
    }
}

public enum LeafspanOfflineReplayStatus: Equatable, Sendable {
    case applied(relativePath: String)
    case conflictSaved(relativePath: String, conflictURL: URL)
    case deferred(relativePath: String, errorDescription: String)
}

public struct LeafspanOfflineWriteJournal: Sendable {
    public let workspaceRoot: URL
    public let workspaceID: String
    public let journalURL: URL

    public init(workspaceRoot: URL, journalURL: URL? = nil) {
        let canonical = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        self.workspaceRoot = canonical
        self.workspaceID = LeafspanWorkspaceIdentity.computeID(for: canonical)
        if let journalURL {
            self.journalURL = journalURL
        } else {
            let localBase = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.journalURL = localBase
                .appendingPathComponent("Leafspan", isDirectory: true)
                .appendingPathComponent("offline-journals", isDirectory: true)
                .appendingPathComponent("\(self.workspaceID).json", isDirectory: false)
        }
    }

    public func pendingEntries(fileManager: FileManager = .default) -> [LeafspanOfflineWriteEntry] {
        guard !LeafspanPathSecurity.isSymbolicLink(at: journalURL, fileManager: fileManager) else {
            return []
        }
        guard fileManager.fileExists(atPath: journalURL.path) else {
            return []
        }
        do {
            let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: journalURL, fileManager: fileManager)
            let jsonPayload = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
            let decoded = try JSONDecoder().decode([LeafspanOfflineWriteEntry].self, from: jsonPayload)
            return decoded.filter { $0.workspaceID == workspaceID }
        } catch {
            let backupURL = journalURL.deletingPathExtension().appendingPathExtension("corrupt.bak")
            if !fileManager.fileExists(atPath: backupURL.path),
               !LeafspanPathSecurity.isSymbolicLink(at: backupURL, fileManager: fileManager) {
                try? fileManager.copyItem(at: journalURL, to: backupURL)
            }
            #if canImport(os)
            Logger(subsystem: "com.moretea.leafspan.shared", category: "OfflineWriteJournal")
                .error("Failed to decode offline write journal: \(error.localizedDescription, privacy: .public)")
            #endif
            return []
        }
    }

    public func enqueue(
        relativePath: String,
        content: String,
        expectedModifiedAt: Date?,
        expectedSHA256: String?,
        reason: String,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws {
        var entries = pendingEntries(fileManager: fileManager)
        entries.removeAll { $0.relativePath == relativePath }
        entries.append(
            LeafspanOfflineWriteEntry(
                workspaceID: workspaceID,
                relativePath: relativePath,
                content: content,
                expectedModifiedAt: expectedModifiedAt,
                expectedSHA256: expectedSHA256,
                createdAt: now,
                reason: reason
            )
        )
        try persist(entries, fileManager: fileManager)
    }

    public func replayAll(
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> [LeafspanOfflineReplayStatus] {
        let entries = pendingEntries(fileManager: fileManager)
        guard !entries.isEmpty else { return [] }

        var remaining: [LeafspanOfflineWriteEntry] = []
        var results: [LeafspanOfflineReplayStatus] = []

        for entry in entries {
            guard case .success(let target) = LeafspanPathSecurity.validateRelativePath(
                entry.relativePath,
                in: workspaceRoot,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                results.append(.deferred(
                    relativePath: entry.relativePath,
                    errorDescription: "Target path escaped workspace boundary or uses a symbolic link."
                ))
                continue
            }

            if LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: target, fileManager: fileManager) {
                remaining.append(entry)
                results.append(.deferred(
                    relativePath: entry.relativePath,
                    errorDescription: "Cloud placeholder is not materialized locally."
                ))
                continue
            }

            do {
                let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
                    entry.content,
                    to: target,
                    expectedModifiedAt: entry.expectedModifiedAt,
                    expectedSHA256: entry.expectedSHA256,
                    now: now,
                    fileManager: fileManager
                )
                switch outcome {
                case .written:
                    results.append(.applied(relativePath: entry.relativePath))
                case .conflictSaved(let conflictURL, _):
                    results.append(.conflictSaved(relativePath: entry.relativePath, conflictURL: conflictURL))
                }
            } catch {
                remaining.append(entry)
                results.append(.deferred(
                    relativePath: entry.relativePath,
                    errorDescription: error.localizedDescription
                ))
            }
        }

        try persist(remaining, fileManager: fileManager)
        return results
    }

    private func persist(_ entries: [LeafspanOfflineWriteEntry], fileManager: FileManager) throws {
        guard !LeafspanPathSecurity.isSymbolicLink(at: journalURL, fileManager: fileManager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if entries.isEmpty {
            if fileManager.fileExists(atPath: journalURL.path) {
                try LeafspanCoordinatedFileIO.coordinatedRemove(at: journalURL, fileManager: fileManager)
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: journalURL, fileManager: fileManager)
    }
}

public enum LeafspanWorkspaceAccessStatus: Equatable, Sendable {
    case accessible(resolvedURL: URL, needsBookmarkRefresh: Bool)
    case permissionRevokedNeedsReauthorization(lastKnownPath: String, reason: String)
    case offlineOrEvicted(url: URL, detail: String)
    case missingDirectory(lastKnownPath: String)
}

public enum LeafspanWorkspaceAccessEvaluator: Sendable {
    public static func evaluate(
        resolvedURL: URL?,
        bookmarkIsStale: Bool,
        securityScopeGranted: Bool,
        lastKnownPath: String,
        fileManager: FileManager = .default
    ) -> LeafspanWorkspaceAccessStatus {
        guard let url = resolvedURL else {
            return .permissionRevokedNeedsReauthorization(
                lastKnownPath: lastKnownPath,
                reason: "Security-scoped bookmark could not be resolved."
            )
        }
        let canonical = LeafspanWorkspaceIdentity.canonicalRoot(url)
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: canonical.path, isDirectory: &isDirectory)
        if !exists {
            if LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: canonical) {
                return .offlineOrEvicted(url: canonical, detail: "Workspace is evicted in File Provider.")
            }
            return .missingDirectory(lastKnownPath: canonical.path)
        }
        guard isDirectory.boolValue else {
            return .missingDirectory(lastKnownPath: canonical.path)
        }
        if !securityScopeGranted && !fileManager.isReadableFile(atPath: canonical.path) {
            return .permissionRevokedNeedsReauthorization(
                lastKnownPath: canonical.path,
                reason: "Sandbox access was revoked or expired."
            )
        }
        return .accessible(resolvedURL: canonical, needsBookmarkRefresh: bookmarkIsStale)
    }
}

public enum LeafspanWorkspaceIsolationGuard: Sendable {
    public static func contains(_ url: URL, in workspaceRoot: URL) -> Bool {
        LeafspanWorkspaceIdentity.relativePath(of: url, under: workspaceRoot) != nil
    }

    public static func scopedPreferenceKey(
        prefix: String,
        workspaceRoot: URL,
        itemKey: String
    ) -> String {
        let workspaceID = LeafspanWorkspaceIdentity.computeID(for: workspaceRoot)
        return "\(prefix)\(workspaceID).\(itemKey)"
    }
}

public struct LeafspanPlatformParityContract: Codable, Equatable, Sendable {
    public let sharedCapabilities: [String]
    public let macOSOnlyCapabilities: [String]
    public let iPadOSOnlyCapabilities: [String]
    public let iPhoneOnlyCapabilities: [String]
    public let allowsUnauthorizedCloudAccounts: Bool

    public static func current() -> LeafspanPlatformParityContract {
        LeafspanPlatformParityContract(
            sharedCapabilities: [
                "markdown_read_edit_safe_atomic_write",
                "pdf_reading_and_annotations",
                "mindmap_and_ink_package_formats",
                "stable_file_identity_and_conflict_copy_protection",
                "file_provider_icloud_conflict_detection",
                "offline_write_journal_and_non_lww_replay",
                "workspace_isolation_and_bookmark_reauth"
            ],
            macOSOnlyCapabilities: [
                "embedded_pks_rust_fts_semantic_index",
                "global_spotlight_and_hotkey_launcher",
                "multi_window_workspace_tabs",
                "ns_open_panel_vault_registry"
            ],
            iPadOSOnlyCapabilities: [
                "apple_pencil_kit_handwritten_studio",
                "ui_document_picker_workspace_bookmark",
                "scene_phase_background_flush"
            ],
            iPhoneOnlyCapabilities: [
                "hold_to_talk_voice_capture_fab",
                "compact_short_note_capture_and_review",
                "compact_pdf_highlight_pill"
            ],
            allowsUnauthorizedCloudAccounts: false
        )
    }
}
