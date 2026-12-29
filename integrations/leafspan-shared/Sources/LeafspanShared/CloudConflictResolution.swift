import Foundation
#if canImport(os)
import os
#endif

public struct LeafspanCloudConflictVersionSnapshot: Equatable, Sendable {
    public let url: URL
    public let modificationDate: Date?
    public let localizedName: String?

    public init(url: URL, modificationDate: Date?, localizedName: String? = nil) {
        self.url = url
        self.modificationDate = modificationDate
        self.localizedName = localizedName
    }
}

public struct LeafspanCloudConflictDiffPayload: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case available
        case binaryOrUnavailable
        case evictedPlaceholder(downloadTarget: URL)
    }

    public let status: Status
    public let lines: [LeafspanCloudConflictDetector.DiffLine]
    public let selectedConflictVersionURL: URL?
    public let unresolvedVersionCount: Int

    public init(
        status: Status,
        lines: [LeafspanCloudConflictDetector.DiffLine],
        selectedConflictVersionURL: URL?,
        unresolvedVersionCount: Int
    ) {
        self.status = status
        self.lines = lines
        self.selectedConflictVersionURL = selectedConflictVersionURL
        self.unresolvedVersionCount = unresolvedVersionCount
    }
}

public extension LeafspanCloudConflictDetector {
    static func archiveBaseURL(for target: URL, workspaceRoot: URL?) -> URL {
        let root = workspaceRoot.map { LeafspanWorkspaceIdentity.canonicalRoot($0) }
            ?? target.standardizedFileURL.deletingLastPathComponent()
        return root.appendingPathComponent(resolvedArchiveDirectoryName, isDirectory: true)
    }

    static func uniqueArchiveURL(
        in archiveBase: URL,
        for source: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let ext = source.pathExtension
        let stem = source.deletingPathExtension().lastPathComponent
        var idx = 0
        while true {
            let suffix = idx == 0 ? "" : "-\(idx)"
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = archiveBase.appendingPathComponent(name, isDirectory: false)
            let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: candidate)
            if !fileManager.fileExists(atPath: candidate.path),
               !fileManager.fileExists(atPath: placeholder.path),
               !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager) {
                return candidate
            }
            idx += 1
        }
    }

    static func uniqueKeptCopyURL(
        nextTo target: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> URL {
        let dir = target.deletingLastPathComponent()
        let ext = target.pathExtension
        let stem = target.deletingPathExtension().lastPathComponent
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: now)

        var idx = 0
        while true {
            let suffix = idx == 0 ? "" : "-\(idx)"
            let baseName = "\(stem) (Kept Copy \(stamp)\(suffix))"
            let filename = ext.isEmpty ? baseName : "\(baseName).\(ext)"
            let candidate = dir.appendingPathComponent(filename, isDirectory: false)
            let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: candidate)
            if !fileManager.fileExists(atPath: candidate.path),
               !fileManager.fileExists(atPath: placeholder.path),
               !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager) {
                return candidate
            }
            idx += 1
        }
    }

    @discardableResult
    static func requestDownloadForEvictedItem(
        at url: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: url, fileManager: fileManager)
        try fileManager.startDownloadingUbiquitousItem(at: downloadTarget)
        return downloadTarget
    }

    static func loadDiff(
        for item: LeafspanCloudConflictItem,
        versionsProvider: ((URL) -> [LeafspanCloudConflictVersionSnapshot])? = nil,
        fileManager: FileManager = .default
    ) -> LeafspanCloudConflictDiffPayload {
        switch item.kind {
        case .evictedPlaceholder:
            let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: item.url, fileManager: fileManager)
            return LeafspanCloudConflictDiffPayload(
                status: .evictedPlaceholder(downloadTarget: downloadTarget),
                lines: [],
                selectedConflictVersionURL: nil,
                unresolvedVersionCount: 0
            )
        case .conflictCopy:
            return loadConflictCopyDiff(for: item, fileManager: fileManager)
        case .unresolvedFileProviderVersions:
            return loadFileProviderDiff(for: item, versionsProvider: versionsProvider, fileManager: fileManager)
        }
    }

    private static func loadConflictCopyDiff(
        for item: LeafspanCloudConflictItem,
        fileManager: FileManager
    ) -> LeafspanCloudConflictDiffPayload {
        if isEvictedCloudPlaceholder(at: item.url, fileManager: fileManager) {
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: item.url, fileManager: fileManager)
            return LeafspanCloudConflictDiffPayload(
                status: .evictedPlaceholder(downloadTarget: target),
                lines: [],
                selectedConflictVersionURL: nil,
                unresolvedVersionCount: 0
            )
        }
        guard let conflictText = readCoordinatedUTF8Text(at: item.url, fileManager: fileManager) else {
            return LeafspanCloudConflictDiffPayload(
                status: .binaryOrUnavailable,
                lines: [],
                selectedConflictVersionURL: nil,
                unresolvedVersionCount: 0
            )
        }
        let currentText: String
        if let original = originalDocumentURL(forConflictCopy: item.url) {
            if isEvictedCloudPlaceholder(at: original, fileManager: fileManager) {
                let target = LeafspanCloudFileInspector.downloadTargetURL(for: original, fileManager: fileManager)
                return LeafspanCloudConflictDiffPayload(
                    status: .evictedPlaceholder(downloadTarget: target),
                    lines: [],
                    selectedConflictVersionURL: nil,
                    unresolvedVersionCount: 0
                )
            }
            if fileManager.fileExists(atPath: original.path) {
                guard let decoded = readCoordinatedUTF8Text(at: original, fileManager: fileManager) else {
                    return LeafspanCloudConflictDiffPayload(
                        status: .binaryOrUnavailable,
                        lines: [],
                        selectedConflictVersionURL: nil,
                        unresolvedVersionCount: 0
                    )
                }
                currentText = decoded
            } else {
                currentText = ""
            }
        } else {
            currentText = ""
        }
        let lines = computeLineDiff(current: currentText, conflict: conflictText)
        return LeafspanCloudConflictDiffPayload(
            status: .available,
            lines: lines,
            selectedConflictVersionURL: nil,
            unresolvedVersionCount: 0
        )
    }

    private static func loadFileProviderDiff(
        for item: LeafspanCloudConflictItem,
        versionsProvider: ((URL) -> [LeafspanCloudConflictVersionSnapshot])?,
        fileManager: FileManager
    ) -> LeafspanCloudConflictDiffPayload {
        let versions = (versionsProvider ?? defaultVersionSnapshots)(item.url)
            .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
        let versionCount = max(versions.count, item.unresolvedVersionCount)

        if isEvictedCloudPlaceholder(at: item.url, fileManager: fileManager) {
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: item.url, fileManager: fileManager)
            return LeafspanCloudConflictDiffPayload(
                status: .evictedPlaceholder(downloadTarget: target),
                lines: [],
                selectedConflictVersionURL: versions.first?.url,
                unresolvedVersionCount: versionCount
            )
        }

        guard let selected = versions.first else {
            return LeafspanCloudConflictDiffPayload(
                status: .binaryOrUnavailable,
                lines: [],
                selectedConflictVersionURL: nil,
                unresolvedVersionCount: versionCount
            )
        }

        if isEvictedCloudPlaceholder(at: selected.url, fileManager: fileManager) {
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: selected.url, fileManager: fileManager)
            return LeafspanCloudConflictDiffPayload(
                status: .evictedPlaceholder(downloadTarget: target),
                lines: [],
                selectedConflictVersionURL: selected.url,
                unresolvedVersionCount: versionCount
            )
        }

        guard let conflictText = readCoordinatedUTF8Text(at: selected.url, fileManager: fileManager) else {
            return LeafspanCloudConflictDiffPayload(
                status: .binaryOrUnavailable,
                lines: [],
                selectedConflictVersionURL: selected.url,
                unresolvedVersionCount: versionCount
            )
        }

        let currentText: String
        if fileManager.fileExists(atPath: item.url.path) {
            guard let decoded = readCoordinatedUTF8Text(at: item.url, fileManager: fileManager) else {
                return LeafspanCloudConflictDiffPayload(
                    status: .binaryOrUnavailable,
                    lines: [],
                    selectedConflictVersionURL: selected.url,
                    unresolvedVersionCount: versionCount
                )
            }
            currentText = decoded
        } else {
            currentText = ""
        }

        let lines = computeLineDiff(current: currentText, conflict: conflictText)
        return LeafspanCloudConflictDiffPayload(
            status: .available,
            lines: lines,
            selectedConflictVersionURL: selected.url,
            unresolvedVersionCount: versionCount
        )
    }

    private static func defaultVersionSnapshots(for url: URL) -> [LeafspanCloudConflictVersionSnapshot] {
        (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map {
            LeafspanCloudConflictVersionSnapshot(
                url: $0.url,
                modificationDate: $0.modificationDate,
                localizedName: $0.localizedName
            )
        }
    }

    private static func readCoordinatedUTF8Text(at url: URL, fileManager: FileManager) -> String? {
        guard !LeafspanPathSecurity.isSymbolicLink(at: url, fileManager: fileManager) else {
            return nil
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url, fileManager: fileManager) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

enum LeafspanCloudConflictPackageHelper {
    static func isDirectory(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func replaceDirectoryPackage(
        cleanCopy: URL,
        originalURL: URL,
        archiveBase: URL,
        workspaceRoot: URL?,
        now: Date,
        fileManager: FileManager
    ) throws -> URL? {
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: archiveBase,
            withIntermediateDirectories: true,
            fileManager: fileManager
        )
        let stagingURL = archiveBase.appendingPathComponent(
            ".leafspan-stage-\(UUID().uuidString)-\(cleanCopy.lastPathComponent)",
            isDirectory: true
        )
        defer {
            if fileManager.fileExists(atPath: stagingURL.path) {
                try? fileManager.removeItem(at: stagingURL)
            }
        }
        try LeafspanSafeFileCopier.copyItemSafely(
            from: cleanCopy,
            to: stagingURL,
            workspaceRoot: workspaceRoot,
            fileManager: fileManager
        )

        var archivedOriginalURL: URL?
        if fileManager.fileExists(atPath: originalURL.path) || isDirectory(at: originalURL, fileManager: fileManager) {
            let backupNameSource = LeafspanSafeFileWriter.uniqueConflictURL(
                for: originalURL,
                now: now,
                fileManager: fileManager
            )
            let archiveTarget = LeafspanCloudConflictDetector.uniqueArchiveURL(
                in: archiveBase,
                for: backupNameSource,
                fileManager: fileManager
            )
            try LeafspanCoordinatedFileIO.coordinatedMove(
                from: originalURL,
                to: archiveTarget,
                fileManager: fileManager
            )
            archivedOriginalURL = archiveTarget
        }

        do {
            try LeafspanCoordinatedFileIO.coordinatedMove(
                from: stagingURL,
                to: originalURL,
                fileManager: fileManager
            )
        } catch {
            if let archivedOriginalURL,
               !fileManager.fileExists(atPath: originalURL.path),
               fileManager.fileExists(atPath: archivedOriginalURL.path) {
                try? LeafspanCoordinatedFileIO.coordinatedMove(
                    from: archivedOriginalURL,
                    to: originalURL,
                    fileManager: fileManager
                )
            }
            throw error
        }

        let archivedCopyURL = LeafspanCloudConflictDetector.uniqueArchiveURL(
            in: archiveBase,
            for: cleanCopy,
            fileManager: fileManager
        )
        try LeafspanCoordinatedFileIO.coordinatedMove(
            from: cleanCopy,
            to: archivedCopyURL,
            fileManager: fileManager
        )
        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: originalURL) ?? [] {
            version.isResolved = true
        }
        return archivedOriginalURL ?? archivedCopyURL
    }
}
