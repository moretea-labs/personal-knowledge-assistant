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
            .saturatingAdding(tempFilesBytes)
            .saturatingAdding(indexReclaimableBytes)
    }

    /// Total non-canonical derived/transient storage footprint.
    public var totalDerivedAndTransientBytes: UInt64 {
        indexBytes
            .saturatingAdding(cacheBytes)
            .saturatingAdding(historyBytes)
            .saturatingAdding(tempFilesBytes)
    }
}

private extension UInt64 {
    func saturatingAdding(_ rhs: UInt64) -> UInt64 {
        let (partial, overflow) = addingReportingOverflow(rhs)
        return overflow ? .max : partial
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
        formattedSummary(language: chinese ? .simplifiedChinese : .english)
    }

    public func formattedSummary(language: LeafspanStudyLanguage) -> String {
        func fmt(_ bytes: UInt64) -> String {
            ByteCountFormatter.string(
                fromByteCount: Int64(min(bytes, UInt64(Int64.max))),
                countStyle: .file
            )
        }
        let integrityText: String
        switch (status.lastIntegrityStatus, language) {
        case (.healthy, .simplifiedChinese):
            integrityText = "正常"
        case (.healthy, .japanese):
            integrityText = "正常"
        case (.healthy, .english):
            integrityText = "Healthy"
        case (.corrupt, .simplifiedChinese):
            integrityText = "异常"
        case (.corrupt, .japanese):
            integrityText = "破損"
        case (.corrupt, .english):
            integrityText = "Corrupt"
        case (.unavailable, .simplifiedChinese):
            integrityText = "不可用"
        case (.unavailable, .japanese):
            integrityText = "利用不可"
        case (.unavailable, .english):
            integrityText = "Unavailable"
        case (.unknown, .simplifiedChinese):
            integrityText = "未检查"
        case (.unknown, .japanese):
            integrityText = "未チェック"
        case (.unknown, .english):
            integrityText = "Not checked"
        }

        switch language {
        case .simplifiedChinese:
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
        case .japanese:
            var lines: [String] = [
                "Leafspan ローカル診断（ローカル専用・本文やパスは送信されません）",
                "元のドキュメント（削除対象外）: \(fmt(inventory.canonicalDocumentsBytes))（\(inventory.canonicalDocumentCount) ファイル）",
                "削除可能な派生データ: \(fmt(inventory.reclaimableBytes))",
                "内訳 — インデックス: \(fmt(inventory.indexBytes)) · キャッシュ: \(fmt(inventory.cacheBytes)) · 履歴/ゴミ箱: \(fmt(inventory.historyBytes)) · 一時ファイル: \(fmt(inventory.tempFilesBytes))",
                "自動メンテナンス: \(status.autoMaintenanceEnabled ? "オン" : "オフ") · 保留中のダウンロード: \(status.deferredCount) · 整合性: \(integrityText)"
            ]
            if let error = status.lastErrorSummary, !error.isEmpty {
                lines.append("最近のエラー: \(error)")
            }
            return lines.joined(separator: "\n")
        case .english:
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
    private static let rootPrefixes = [
        "/Users/", "/var/", "/private/", "/tmp/", "/Volumes/",
        "/Library/", "/Applications/", "/System/", "/containers/"
    ]

    private static let proseStopWords: Set<String> = [
        "and", "or", "because", "could", "couldn't", "couldn’t", "cannot", "can't", "can’t",
        "failed", "error", "is", "was", "were", "in", "at", "to", "from", "for", "with",
        "of", "on", "by", "as", "due", "while", "when", "since", "that", "which"
    ]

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
        text = redactQuotedPaths(in: text)
        text = redactUnquotedPaths(in: text)
        if text.count > 180 {
            text = String(text.prefix(180)) + "…"
        }
        return text
    }

    private static func redactQuotedPaths(in input: String) -> String {
        let prefixGroup = "(?i:file://)|~/|/(?:Users|var|private|tmp|Volumes|Library|Applications|System|containers)/"
        let quotePairs: [(String, String)] = [
            ("\"(?:\(prefixGroup))[^\"\\n]+\"", "\"<redacted-path>\""),
            ("'(?:\(prefixGroup))[^'\\n]+'", "'<redacted-path>'"),
            ("“(?:\(prefixGroup))[^”\\n]+”", "“<redacted-path>”")
        ]
        var text = input
        for (pattern, replacement) in quotePairs {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
            }
        }
        return text
    }

    private static func redactUnquotedPaths(in input: String) -> String {
        let chars = Array(input)
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            if let prefixLen = pathPrefixLength(in: chars, at: i) {
                let end = scanUnquotedPathEnd(chars: chars, start: i, prefixLength: prefixLen)
                out.append("<redacted-path>")
                i = end
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func pathPrefixLength(in chars: [Character], at index: Int) -> Int? {
        if hasCaseInsensitivePrefix("file://", in: chars, at: index) {
            return 7
        }
        if index + 1 < chars.count, chars[index] == "~", chars[index + 1] == "/",
           isPathBoundaryBefore(chars: chars, index: index) {
            return 2
        }
        guard chars[index] == "/", isPathBoundaryBefore(chars: chars, index: index) else {
            return nil
        }
        for prefix in rootPrefixes where hasExactPrefix(prefix, in: chars, at: index) {
            return prefix.count
        }
        return nil
    }

    private static func isPathBoundaryBefore(chars: [Character], index: Int) -> Bool {
        guard index > 0 else { return true }
        let prev = chars[index - 1]
        return !(prev.isLetter || prev.isNumber || prev == "_" || prev == "-")
    }

    private static func scanUnquotedPathEnd(chars: [Character], start: Int, prefixLength: Int) -> Int {
        var end = start + prefixLength
        while end < chars.count && !isHardPathTerminator(chars: chars, at: end) && !chars[end].isWhitespace {
            end += 1
        }
        while let extended = nextSpacePathSegmentEnd(chars: chars, from: end) {
            end = extended
        }
        return end
    }

    private static func nextSpacePathSegmentEnd(chars: [Character], from cursor: Int) -> Int? {
        var pos = cursor
        var wordsExamined = 0
        var lastConfirmedEnd: Int?

        while pos < chars.count && wordsExamined < 6 {
            guard chars[pos] == " " else { break }
            var wordStart = pos + 1
            while wordStart < chars.count && chars[wordStart] == " " {
                wordStart += 1
            }
            guard wordStart < chars.count,
                  !isHardPathTerminator(chars: chars, at: wordStart),
                  pathPrefixLength(in: chars, at: wordStart) == nil else {
                break
            }

            var wordEnd = wordStart
            while wordEnd < chars.count && !isHardPathTerminator(chars: chars, at: wordEnd) && !chars[wordEnd].isWhitespace {
                wordEnd += 1
            }
            guard wordEnd > wordStart else { break }
            let word = String(chars[wordStart..<wordEnd])
            if proseStopWords.contains(word.lowercased()) {
                break
            }
            wordsExamined += 1
            if word.contains("/") || hasFileExtensionSuffix(word) {
                lastConfirmedEnd = wordEnd
                return lastConfirmedEnd
            }
            pos = wordEnd
        }
        return lastConfirmedEnd
    }

    private static func isHardPathTerminator(chars: [Character], at index: Int) -> Bool {
        let ch = chars[index]
        if ch == "\"" || ch == "'" || ch == "”" || ch == ")" || ch == "]" || ch == "," || ch == ";" || ch == "\n" || ch == "\r" {
            return true
        }
        if ch == ":" {
            return index + 1 >= chars.count || chars[index + 1].isWhitespace
        }
        return false
    }

    private static func hasFileExtensionSuffix(_ token: String) -> Bool {
        guard let dotIndex = token.lastIndex(of: "."), dotIndex > token.startIndex else { return false }
        let ext = token[token.index(after: dotIndex)...]
        guard !ext.isEmpty, ext.count <= 8 else { return false }
        let scalars = ext.unicodeScalars
        return scalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
            && scalars.contains { CharacterSet.letters.contains($0) }
    }

    private static func hasCaseInsensitivePrefix(_ prefix: String, in chars: [Character], at index: Int) -> Bool {
        let pChars = Array(prefix.lowercased())
        guard index + pChars.count <= chars.count else { return false }
        for offset in pChars.indices where String(chars[index + offset]).lowercased() != String(pChars[offset]) {
            return false
        }
        return true
    }

    private static func hasExactPrefix(_ prefix: String, in chars: [Character], at index: Int) -> Bool {
        let pChars = Array(prefix)
        guard index + pChars.count <= chars.count else { return false }
        for offset in pChars.indices where chars[index + offset] != pChars[offset] {
            return false
        }
        return true
    }
}

public enum LeafspanStorageInventoryScanner {
    private static let tempExtensions: Set<String> = ["tmp", "part", "partial"]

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
            let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(root)
            guard seenRoots.insert(canonicalRoot.path).inserted else { continue }
            scanWorkspaceRoot(
                canonicalRoot,
                canonicalBytes: &canonicalBytes,
                canonicalCount: &canonicalCount,
                historyBytes: &historyBytes,
                tempBytes: &tempBytes,
                fileManager: fileManager
            )
        }

        var indexBytes: UInt64 = 0
        if let dbURL = indexDatabaseURL {
            scanIndexArtifacts(
                dbURL: dbURL,
                indexBytes: &indexBytes,
                tempBytes: &tempBytes,
                fileManager: fileManager
            )
        }

        let cacheBytes = directoryBytes(for: cacheDirectories, fileManager: fileManager)
        historyBytes = historyBytes.saturatingAdding(
            directoryBytes(for: historyDirectories, fileManager: fileManager)
        )
        tempBytes = tempBytes.saturatingAdding(
            directoryBytes(for: tempDirectories, fileManager: fileManager)
        )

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

    private static func scanWorkspaceRoot(
        _ canonicalRoot: URL,
        canonicalBytes: inout UInt64,
        canonicalCount: inout Int,
        historyBytes: inout UInt64,
        tempBytes: inout UInt64,
        fileManager: FileManager
    ) {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: canonicalRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        guard let enumerator = fileManager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return
        }

        for case let url as URL in enumerator {
            if isSymbolicLink(url, fileManager: fileManager) {
                continue
            }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isSymbolicLink != true else {
                continue
            }
            let name = url.lastPathComponent
            if name == ".git" && values.isDirectory == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else {
                continue
            }
            let size = UInt64(max(0, values.fileSize ?? 0))
            let relPath = relativeWorkspacePath(of: url, under: canonicalRoot)
            if hasInternalSegment(".leafspan/attachment-trash/", in: relPath)
                || (name == "offline-pending.json" && hasInternalSegment(".leafspan/", in: relPath)) {
                historyBytes = historyBytes.saturatingAdding(size)
            } else if hasInternalSegment(".leafspan/tmp/", in: relPath) {
                tempBytes = tempBytes.saturatingAdding(size)
            } else if hasInternalSegment(".leafspan/", in: relPath) {
                historyBytes = historyBytes.saturatingAdding(size)
            } else if tempExtensions.contains(url.pathExtension.lowercased()) || name.hasPrefix(".leafspan-tmp-") {
                tempBytes = tempBytes.saturatingAdding(size)
            } else {
                canonicalBytes = canonicalBytes.saturatingAdding(size)
                canonicalCount += 1
            }
        }
    }

    private static func scanIndexArtifacts(
        dbURL rawDBURL: URL,
        indexBytes: inout UInt64,
        tempBytes: inout UInt64,
        fileManager: FileManager
    ) {
        let dbURL = rawDBURL.standardizedFileURL
        for path in [dbURL.path, dbURL.path + "-wal", dbURL.path + "-shm"] {
            let sidecarURL = URL(fileURLWithPath: path)
            guard !isSymbolicLink(sidecarURL, fileManager: fileManager),
                  let attrs = try? fileManager.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? NSNumber else {
                continue
            }
            indexBytes = indexBytes.saturatingAdding(size.uint64Value)
        }
        let dbDir = dbURL.deletingLastPathComponent()
        guard !isSymbolicLink(dbDir, fileManager: fileManager),
              let items = try? fileManager.contentsOfDirectory(at: dbDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return
        }
        let dbName = dbURL.lastPathComponent
        for item in items {
            let itemName = item.lastPathComponent
            guard itemName.hasPrefix(dbName + ".corrupt-")
                || itemName.hasPrefix(dbName + ".shadow-")
                || itemName.hasPrefix(dbName + ".prev-") else {
                continue
            }
            let size = LeafspanTempAndCacheCleaner.directoryOrFileBytes(item, fileManager: fileManager)
            tempBytes = tempBytes.saturatingAdding(size)
        }
    }

    private static func relativeWorkspacePath(of url: URL, under canonicalRoot: URL) -> String {
        let prefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        let path = url.standardizedFileURL.path
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return LeafspanWorkspaceIdentity.relativePath(of: url, under: canonicalRoot) ?? path
    }

    private static func hasInternalSegment(_ segment: String, in relPath: String) -> Bool {
        relPath.hasPrefix(segment) || relPath.contains("/" + segment)
    }

    private static func directoryBytes(for directories: [URL], fileManager: FileManager) -> UInt64 {
        var total: UInt64 = 0
        var seen: Set<String> = []
        for dir in directories {
            let standardized = dir.standardizedFileURL
            guard !isSymbolicLink(standardized, fileManager: fileManager) else { continue }
            let canonical = LeafspanWorkspaceIdentity.canonicalRoot(standardized)
            guard seen.insert(canonical.path).inserted else { continue }
            total = total.saturatingAdding(
                LeafspanTempAndCacheCleaner.directoryOrFileBytes(canonical, fileManager: fileManager)
            )
        }
        return total
    }

    fileprivate static func isSymbolicLink(_ url: URL, fileManager: FileManager) -> Bool {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path) else {
            return false
        }
        return (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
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
        reclaimed = reclaimed.saturatingAdding(
            clearCacheAndTempDirectories(cacheDirectories + tempDirectories, fileManager: fileManager)
        )
        reclaimed = reclaimed.saturatingAdding(
            clearWorkspaceTempFiles(in: workspaceRoots, fileManager: fileManager)
        )
        if let dbURL = indexDatabaseURL {
            reclaimed = reclaimed.saturatingAdding(
                clearDatabaseTempArtifacts(for: dbURL, fileManager: fileManager)
            )
        }
        return reclaimed
    }

    private static func clearCacheAndTempDirectories(_ directories: [URL], fileManager: FileManager) -> UInt64 {
        var reclaimed: UInt64 = 0
        var seen: Set<String> = []
        for dir in directories {
            let standardized = dir.standardizedFileURL
            guard !LeafspanStorageInventoryScanner.isSymbolicLink(standardized, fileManager: fileManager) else { continue }
            let canonical = LeafspanWorkspaceIdentity.canonicalRoot(standardized)
            guard seen.insert(canonical.path).inserted,
                  fileManager.fileExists(atPath: canonical.path),
                  let items = try? fileManager.contentsOfDirectory(
                    at: canonical,
                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                  ) else {
                continue
            }
            for item in items {
                reclaimed = reclaimed.saturatingAdding(
                    removeItemAndMeasure(item, fileManager: fileManager)
                )
            }
        }
        return reclaimed
    }

    private static func clearWorkspaceTempFiles(in workspaceRoots: [URL], fileManager: FileManager) -> UInt64 {
        var reclaimed: UInt64 = 0
        var seenRoots: Set<String> = []
        for root in workspaceRoots {
            let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(root)
            guard seenRoots.insert(canonicalRoot.path).inserted else { continue }

            let dotLeafspan = canonicalRoot.appendingPathComponent(".leafspan", isDirectory: true)
            let tmpDir = dotLeafspan.appendingPathComponent("tmp", isDirectory: true)
            if !LeafspanStorageInventoryScanner.isSymbolicLink(dotLeafspan, fileManager: fileManager),
               !LeafspanStorageInventoryScanner.isSymbolicLink(tmpDir, fileManager: fileManager),
               fileManager.fileExists(atPath: tmpDir.path),
               let items = try? fileManager.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.fileSizeKey]) {
                for item in items {
                    reclaimed = reclaimed.saturatingAdding(
                        removeItemAndMeasure(item, fileManager: fileManager)
                    )
                }
            }

            if let enumerator = fileManager.enumerator(
                at: canonicalRoot,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            ) {
                for case let url as URL in enumerator {
                    if LeafspanStorageInventoryScanner.isSymbolicLink(url, fileManager: fileManager) {
                        continue
                    }
                    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]),
                          values.isSymbolicLink != true else {
                        continue
                    }
                    let name = url.lastPathComponent
                    if (name == ".git" || name == ".leafspan") && values.isDirectory == true {
                        enumerator.skipDescendants()
                        continue
                    }
                    guard values.isRegularFile == true else {
                        continue
                    }
                    if tempExtensions.contains(url.pathExtension.lowercased()) || name.hasPrefix(".leafspan-tmp-") {
                        reclaimed = reclaimed.saturatingAdding(
                            removeItemAndMeasure(url, fileManager: fileManager)
                        )
                    }
                }
            }
        }
        return reclaimed
    }

    private static func clearDatabaseTempArtifacts(for rawDBURL: URL, fileManager: FileManager) -> UInt64 {
        let dbURL = rawDBURL.standardizedFileURL
        let dbDir = dbURL.deletingLastPathComponent()
        guard !LeafspanStorageInventoryScanner.isSymbolicLink(dbDir, fileManager: fileManager),
              let items = try? fileManager.contentsOfDirectory(at: dbDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        let dbName = dbURL.lastPathComponent
        var reclaimed: UInt64 = 0
        for item in items {
            let itemName = item.lastPathComponent
            if itemName.hasPrefix(dbName + ".corrupt-")
                || itemName.hasPrefix(dbName + ".shadow-")
                || itemName.hasPrefix(dbName + ".prev-") {
                reclaimed = reclaimed.saturatingAdding(
                    removeItemAndMeasure(item, fileManager: fileManager)
                )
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

    fileprivate static func directoryOrFileBytes(_ url: URL, fileManager: FileManager) -> UInt64 {
        guard !LeafspanStorageInventoryScanner.isSymbolicLink(url, fileManager: fileManager) else {
            return 0
        }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return UInt64(max(0, (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        }
        var total: UInt64 = 0
        if let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        ) {
            for case let child as URL in enumerator {
                if LeafspanStorageInventoryScanner.isSymbolicLink(child, fileManager: fileManager) {
                    continue
                }
                guard let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                      values.isSymbolicLink != true,
                      values.isRegularFile == true else { continue }
                total = total.saturatingAdding(UInt64(max(0, values.fileSize ?? 0)))
            }
        }
        return total
    }
}
