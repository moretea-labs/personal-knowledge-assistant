import CryptoKit
import Foundation

public enum LeafspanIntegrityStatus: String, Codable, Sendable, Equatable {
    case unknown
    case healthy
    case corrupt
    case unavailable
}

public struct LeafspanStorageInventorySnapshot: Codable, Sendable, Equatable {
    public let measuredAt: Date
    /// Canonical user documents (`.md`, `.pdf`, `.leafnote`, `.mindmap`, attachments).
    /// Listed separately and NEVER included in `reclaimableBytes`.
    public let canonicalDocumentsBytes: UInt64
    public let canonicalDocumentCount: Int
    /// Derived search index database size (`.db` + `-wal` + `-shm`).
    public let indexBytes: UInt64
    /// Reclaimable free-list/slack bytes inside the derived index.
    public let indexReclaimableBytes: UInt64
    /// Rebuildable disk caches (thumbnails, rendered previews, URL cache).
    public let cacheBytes: UInt64
    /// Bounded history/journal/recycle-bin storage (`.leafspan/attachment-trash`, offline journal, etc.).
    public let historyBytes: UInt64
    /// Temporary / partial / quarantined sidecar files safe to purge.
    public let tempFilesBytes: UInt64

    public init(
        measuredAt: Date = Date(),
        canonicalDocumentsBytes: UInt64,
        canonicalDocumentCount: Int,
        indexBytes: UInt64,
        indexReclaimableBytes: UInt64 = 0,
        cacheBytes: UInt64,
        historyBytes: UInt64,
        tempFilesBytes: UInt64
    ) {
        self.measuredAt = measuredAt
        self.canonicalDocumentsBytes = canonicalDocumentsBytes
        self.canonicalDocumentCount = canonicalDocumentCount
        self.indexBytes = indexBytes
        self.indexReclaimableBytes = indexReclaimableBytes
        self.cacheBytes = cacheBytes
        self.historyBytes = historyBytes
        self.tempFilesBytes = tempFilesBytes
    }

    /// Total space that can be safely reclaimed by maintenance actions.
    /// Strictly excludes `canonicalDocumentsBytes` and user-protected history.
    public var reclaimableBytes: UInt64 {
        cacheBytes
            .addingReportingOverflow(tempFilesBytes).partialValue
            .addingReportingOverflow(indexReclaimableBytes).partialValue
    }

    /// Total non-canonical derived/transient storage footprint.
    public var totalDerivedAndTransientBytes: UInt64 {
        indexBytes
            .addingReportingOverflow(cacheBytes).partialValue
            .addingReportingOverflow(historyBytes).partialValue
            .addingReportingOverflow(tempFilesBytes).partialValue
    }
}

public struct LeafspanMaintenanceStatus: Codable, Sendable, Equatable {
    public var autoMaintenanceEnabled: Bool
    public var lastSuccessAt: Date?
    public var lastErrorAt: Date?
    public var lastErrorSummary: String?
    public var deferredCount: Int
    public var lastIntegrityCheckAt: Date?
    public var lastIntegrityStatus: LeafspanIntegrityStatus

    public init(
        autoMaintenanceEnabled: Bool = true,
        lastSuccessAt: Date? = nil,
        lastErrorAt: Date? = nil,
        lastErrorSummary: String? = nil,
        deferredCount: Int = 0,
        lastIntegrityCheckAt: Date? = nil,
        lastIntegrityStatus: LeafspanIntegrityStatus = .unknown
    ) {
        self.autoMaintenanceEnabled = autoMaintenanceEnabled
        self.lastSuccessAt = lastSuccessAt
        self.lastErrorAt = lastErrorAt
        self.lastErrorSummary = lastErrorSummary
        self.deferredCount = max(0, deferredCount)
        self.lastIntegrityCheckAt = lastIntegrityCheckAt
        self.lastIntegrityStatus = lastIntegrityStatus
    }
}

public struct LeafspanLocalDiagnosticsReport: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let platform: String
    public let uploadsContent: Bool
    public let includesDocumentBodies: Bool
    public let workspaceCount: Int
    public let workspaceFingerprints: [String]
    public let inventory: LeafspanStorageInventorySnapshot
    public let status: LeafspanMaintenanceStatus

    public init(
        generatedAt: Date = Date(),
        platform: String,
        workspaceRoots: [URL],
        inventory: LeafspanStorageInventorySnapshot,
        status: LeafspanMaintenanceStatus
    ) {
        self.generatedAt = generatedAt
        self.platform = platform
        self.uploadsContent = false
        self.includesDocumentBodies = false
        var seen: Set<String> = []
        var fingerprints: [String] = []
        for root in workspaceRoots {
            let id = LeafspanWorkspaceIdentity.computeID(for: root)
            let short = String(id.prefix(12))
            if seen.insert(short).inserted {
                fingerprints.append(short)
            }
        }
        self.workspaceCount = fingerprints.count
        self.workspaceFingerprints = fingerprints
        self.inventory = inventory
        self.status = status
    }

    public func formattedSummary(chinese: Bool) -> String {
        func fmt(_ bytes: UInt64) -> String {
            ByteCountFormatter.string(
                fromByteCount: Int64(min(bytes, UInt64(Int64.max))),
                countStyle: .file
            )
        }
        let integrityText: String
        switch status.lastIntegrityStatus {
        case .healthy:
            integrityText = chinese ? "正常" : "Healthy"
        case .corrupt:
            integrityText = chinese ? "异常" : "Corrupt"
        case .unavailable:
            integrityText = chinese ? "不可用" : "Unavailable"
        case .unknown:
            integrityText = chinese ? "未检查" : "Not checked"
        }

        if chinese {
            var lines: [String] = [
                "Leafspan 本地诊断（仅本地，不上传正文或路径）",
                "原始文档（不纳入清理）: \(fmt(inventory.canonicalDocumentsBytes))（\(inventory.canonicalDocumentCount) 个文件）",
                "可清理空间: \(fmt(inventory.reclaimableBytes))",
                "明细 — 索引: \(fmt(inventory.indexBytes)) · 缓存: \(fmt(inventory.cacheBytes)) · 历史/回收站: \(fmt(inventory.historyBytes)) · 临时: \(fmt(inventory.tempFilesBytes))",
                "自动维护: \(status.autoMaintenanceEnabled ? "开启" : "关闭") · 延迟待下载: \(status.deferredCount) · 完整性: \(integrityText)"
            ]
            if let error = status.lastErrorSummary, !error.isEmpty {
                lines.append("最近错误: \(error)")
            }
            return lines.joined(separator: "\n")
        } else {
            var lines: [String] = [
                "Leafspan Local Diagnostics (local-only, no content or paths uploaded)",
                "Original Documents (excluded from cleanup): \(fmt(inventory.canonicalDocumentsBytes)) (\(inventory.canonicalDocumentCount) files)",
                "Reclaimable Space: \(fmt(inventory.reclaimableBytes))",
                "Breakdown — Index: \(fmt(inventory.indexBytes)) · Caches: \(fmt(inventory.cacheBytes)) · History/Trash: \(fmt(inventory.historyBytes)) · Temp: \(fmt(inventory.tempFilesBytes))",
                "Auto-maintenance: \(status.autoMaintenanceEnabled ? "On" : "Off") · Deferred: \(status.deferredCount) · Integrity: \(integrityText)"
            ]
            if let error = status.lastErrorSummary, !error.isEmpty {
                lines.append("Last error: \(error)")
            }
            return lines.joined(separator: "\n")
        }
    }
}

public enum LeafspanPrivacySafeDiagnostics {
    public static func sanitizeError(_ error: Error) -> String {
        let nsError = error as NSError
        let sanitized = sanitizeText(nsError.localizedDescription)
        if sanitized.isEmpty {
            return "\(nsError.domain) (\(nsError.code))"
        }
        return "\(nsError.domain) (\(nsError.code)): \(sanitized)"
    }

    public static func sanitizeText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        // Redact file:// URLs and Unix-style absolute paths so private directory/note names are not leaked.
        let patterns = [
            "file://[^\\s\"'\\)\\]]+",
            "/(?:Users|var|private|tmp|Volumes|Library|Applications)/[^\\s\"'\\)\\]]+"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<redacted-path>")
            }
        }
        if text.count > 180 {
            text = String(text.prefix(180)) + "…"
        }
        return text
    }
}

public enum LeafspanStorageInventoryScanner {
    private static let tempExtensions: Set<String> = ["tmp", "part", "partial", "bak"]

    public static func scan(
        workspaceRoots: [URL],
        indexDatabaseURL: URL? = nil,
        cacheDirectories: [URL] = [],
        historyDirectories: [URL] = [],
        tempDirectories: [URL] = [],
        indexReclaimableBytes: UInt64 = 0,
        fileManager: FileManager = .default
    ) -> LeafspanStorageInventorySnapshot {
        var canonicalBytes: UInt64 = 0
        var canonicalCount = 0
        var historyBytes: UInt64 = 0
        var tempBytes: UInt64 = 0

        var seenRoots: Set<String> = []
        for root in workspaceRoots {
            let standardized = root.standardizedFileURL
            guard seenRoots.insert(standardized.path).inserted else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            if let enumerator = fileManager.enumerator(
                at: standardized,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey],
                options: []
            ) {
                for case let url as URL in enumerator {
                    let name = url.lastPathComponent
                    if name == ".git" {
                        enumerator.skipDescendants()
                        continue
                    }
                    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true else {
                        continue
                    }
                    let size = UInt64(max(0, values.fileSize ?? 0))
                    let relPath = url.standardizedFileURL.path.replacingOccurrences(of: standardized.path, with: "")
                    if relPath.contains("/.leafspan/attachment-trash/")
                        || name == "offline-pending.json" && relPath.contains("/.leafspan/") {
                        historyBytes = historyBytes.addingReportingOverflow(size).partialValue
                    } else if relPath.contains("/.leafspan/tmp/")
                        || tempExtensions.contains(url.pathExtension.lowercased())
                        || name.hasPrefix(".leafspan-tmp-") {
                        tempBytes = tempBytes.addingReportingOverflow(size).partialValue
                    } else if relPath.contains("/.leafspan/") {
                        // Other internal metadata
                        historyBytes = historyBytes.addingReportingOverflow(size).partialValue
                    } else {
                        canonicalBytes = canonicalBytes.addingReportingOverflow(size).partialValue
                        canonicalCount += 1
                    }
                }
            }
        }

        var indexBytes: UInt64 = 0
        if let dbURL = indexDatabaseURL?.standardizedFileURL {
            let sidecars = [dbURL.path, dbURL.path + "-wal", dbURL.path + "-shm"]
            for path in sidecars {
                if let attrs = try? fileManager.attributesOfItem(atPath: path),
                   let size = attrs[.size] as? NSNumber {
                    indexBytes = indexBytes.addingReportingOverflow(size.uint64Value).partialValue
                }
            }
            let dbDir = dbURL.deletingLastPathComponent()
            let dbName = dbURL.lastPathComponent
            if let items = try? fileManager.contentsOfDirectory(at: dbDir, includingPropertiesForKeys: [.fileSizeKey]) {
                for item in items {
                    let itemName = item.lastPathComponent
                    if itemName.hasPrefix(dbName + ".corrupt-")
                        || itemName.hasPrefix(dbName + ".shadow-")
                        || itemName.hasPrefix(dbName + ".prev-") {
                        let size = UInt64(max(0, (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
                        tempBytes = tempBytes.addingReportingOverflow(size).partialValue
                    }
                }
            }
        }

        let cacheBytes = directoryBytes(for: cacheDirectories, fileManager: fileManager)
        historyBytes = historyBytes.addingReportingOverflow(
            directoryBytes(for: historyDirectories, fileManager: fileManager)
        ).partialValue
        tempBytes = tempBytes.addingReportingOverflow(
            directoryBytes(for: tempDirectories, fileManager: fileManager)
        ).partialValue

        return LeafspanStorageInventorySnapshot(
            canonicalDocumentsBytes: canonicalBytes,
            canonicalDocumentCount: canonicalCount,
            indexBytes: indexBytes,
            indexReclaimableBytes: indexReclaimableBytes,
            cacheBytes: cacheBytes,
            historyBytes: historyBytes,
            tempFilesBytes: tempBytes
        )
    }

    private static func directoryBytes(for directories: [URL], fileManager: FileManager) -> UInt64 {
        var total: UInt64 = 0
        var seen: Set<String> = []
        for dir in directories {
            let standardized = dir.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { continue }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                let size = UInt64(max(0, (try? standardized.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
                total = total.addingReportingOverflow(size).partialValue
                continue
            }
            if let enumerator = fileManager.enumerator(
                at: standardized,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            ) {
                for case let url as URL in enumerator {
                    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true else {
                        continue
                    }
                    let size = UInt64(max(0, values.fileSize ?? 0))
                    total = total.addingReportingOverflow(size).partialValue
                }
            }
        }
        return total
    }
}

public enum LeafspanTempAndCacheCleaner {
    private static let tempExtensions: Set<String> = ["tmp", "part", "partial"]

    /// Clears only rebuildable caches and temporary/quarantined files.
    /// Never modifies canonical user documents or attachment recycle-bin contents.
    @discardableResult
    public static func clearRebuildableCaches(
        cacheDirectories: [URL],
        tempDirectories: [URL] = [],
        workspaceRoots: [URL] = [],
        indexDatabaseURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> UInt64 {
        var reclaimed: UInt64 = 0
        for dir in cacheDirectories + tempDirectories {
            let standardized = dir.standardizedFileURL
            guard fileManager.fileExists(atPath: standardized.path) else { continue }
            if let items = try? fileManager.contentsOfDirectory(
                at: standardized,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            ) {
                for item in items {
                    reclaimed = reclaimed.addingReportingOverflow(
                        removeItemAndMeasure(item, fileManager: fileManager)
                    ).partialValue
                }
            }
        }

        for root in workspaceRoots {
            let tmpDir = root.standardizedFileURL
                .appendingPathComponent(".leafspan", isDirectory: true)
                .appendingPathComponent("tmp", isDirectory: true)
            if fileManager.fileExists(atPath: tmpDir.path),
               let items = try? fileManager.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.fileSizeKey]) {
                for item in items {
                    reclaimed = reclaimed.addingReportingOverflow(
                        removeItemAndMeasure(item, fileManager: fileManager)
                    ).partialValue
                }
            }

            if let enumerator = fileManager.enumerator(
                at: root.standardizedFileURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            ) {
                for case let url as URL in enumerator {
                    let name = url.lastPathComponent
                    if name == ".git" || name == ".leafspan" {
                        enumerator.skipDescendants()
                        continue
                    }
                    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true else {
                        continue
                    }
                    if tempExtensions.contains(url.pathExtension.lowercased()) || name.hasPrefix(".leafspan-tmp-") {
                        reclaimed = reclaimed.addingReportingOverflow(
                            removeItemAndMeasure(url, fileManager: fileManager)
                        ).partialValue
                    }
                }
            }
        }

        if let dbURL = indexDatabaseURL?.standardizedFileURL {
            let dbDir = dbURL.deletingLastPathComponent()
            let dbName = dbURL.lastPathComponent
            if let items = try? fileManager.contentsOfDirectory(at: dbDir, includingPropertiesForKeys: [.fileSizeKey]) {
                for item in items {
                    let itemName = item.lastPathComponent
                    if itemName.hasPrefix(dbName + ".corrupt-")
                        || itemName.hasPrefix(dbName + ".shadow-")
                        || itemName.hasPrefix(dbName + ".prev-") {
                        reclaimed = reclaimed.addingReportingOverflow(
                            removeItemAndMeasure(item, fileManager: fileManager)
                        ).partialValue
                    }
                }
            }
        }

        return reclaimed
    }

    private static func removeItemAndMeasure(_ url: URL, fileManager: FileManager) -> UInt64 {
        let size = directoryOrFileBytes(url, fileManager: fileManager)
        do {
            try fileManager.removeItem(at: url)
            return size
        } catch {
            return 0
        }
    }

    private static func directoryOrFileBytes(_ url: URL, fileManager: FileManager) -> UInt64 {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return UInt64(max(0, (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        }
        var total: UInt64 = 0
        if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) {
            for case let child as URL in enumerator {
                guard let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true else { continue }
                total = total.addingReportingOverflow(UInt64(max(0, values.fileSize ?? 0))).partialValue
            }
        }
        return total
    }
}
