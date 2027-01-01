import Foundation

public struct LeafspanAudioRecordingEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let fileName: String
    public var title: String
    public let createdAt: Date
    public var durationSeconds: Double

    public init(
        id: String = UUID().uuidString.lowercased(),
        fileName: String,
        title: String,
        createdAt: Date = Date(),
        durationSeconds: Double = 0
    ) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = max(0, durationSeconds.isFinite ? durationSeconds : 0)
    }
}

public struct LeafspanAudioTimelineMarker: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let recordingID: String
    public var pageIndex: Int
    public var pageID: String?
    public let timestampSeconds: Double
    public var label: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        recordingID: String,
        pageIndex: Int,
        pageID: String? = nil,
        timestampSeconds: Double,
        label: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.recordingID = recordingID
        self.pageIndex = max(0, pageIndex)
        let trimmedPageID = pageID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pageID = (trimmedPageID?.isEmpty == false) ? trimmedPageID : nil
        self.timestampSeconds = max(0, timestampSeconds.isFinite ? timestampSeconds : 0)
        self.label = label
        self.createdAt = createdAt
    }

    /// Resolves the live page index, preferring stable `pageID` when present in `pageIDs`
    /// and falling back to clamped `pageIndex` for v1 markers or deleted pages.
    public func resolvedPageIndex(in pageIDs: [String], pageCount: Int? = nil) -> Int {
        if let pageID, !pageID.isEmpty, let matchedIndex = pageIDs.firstIndex(of: pageID) {
            return matchedIndex
        }
        if let pageCount {
            guard pageCount > 0 else { return 0 }
            return min(max(0, pageIndex), pageCount - 1)
        }
        if !pageIDs.isEmpty {
            return min(max(0, pageIndex), pageIDs.count - 1)
        }
        return max(0, pageIndex)
    }
}

public struct LeafspanAudioTimelineManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2
    public static let supportedSchemaVersions: ClosedRange<Int> = 1...currentSchemaVersion

    public var schemaVersion: Int
    public var recordings: [LeafspanAudioRecordingEntry]
    public var markers: [LeafspanAudioTimelineMarker]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        recordings: [LeafspanAudioRecordingEntry] = [],
        markers: [LeafspanAudioTimelineMarker] = []
    ) {
        self.schemaVersion = schemaVersion
        self.recordings = recordings
        self.markers = markers
    }

    public func markers(forRecording recordingID: String) -> [LeafspanAudioTimelineMarker] {
        markers
            .filter { $0.recordingID == recordingID }
            .sorted {
                if $0.timestampSeconds != $1.timestampSeconds {
                    return $0.timestampSeconds < $1.timestampSeconds
                }
                return $0.createdAt < $1.createdAt
            }
    }

    public func markers(forPage pageIndex: Int) -> [LeafspanAudioTimelineMarker] {
        markers
            .filter { $0.pageIndex == pageIndex }
            .sorted { $0.timestampSeconds < $1.timestampSeconds }
    }

    public func markers(
        forPageIndex pageIndex: Int,
        pageID: String?,
        pageIDs: [String] = []
    ) -> [LeafspanAudioTimelineMarker] {
        let normalizedPageID = pageID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return markers
            .filter { marker in
                if let normalizedPageID, !normalizedPageID.isEmpty,
                   let markerPageID = marker.pageID, !markerPageID.isEmpty {
                    return markerPageID == normalizedPageID
                }
                if !pageIDs.isEmpty {
                    return marker.resolvedPageIndex(in: pageIDs) == pageIndex
                }
                return marker.pageIndex == pageIndex
            }
            .sorted { $0.timestampSeconds < $1.timestampSeconds }
    }

    @discardableResult
    public mutating func renameRecording(id recordingID: String, title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = recordings.firstIndex(where: { $0.id == recordingID }),
              recordings[idx].title != trimmed else {
            return false
        }
        recordings[idx].title = trimmed
        return true
    }

    @discardableResult
    public mutating func updateMarkerLabel(id markerID: String, label: String) -> Bool {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let idx = markers.firstIndex(where: { $0.id == markerID }),
              markers[idx].label != trimmed else {
            return false
        }
        markers[idx].label = trimmed
        return true
    }

    @discardableResult
    public mutating func deleteMarker(id markerID: String) -> Bool {
        let before = markers.count
        markers.removeAll { $0.id == markerID }
        return markers.count != before
    }

    @discardableResult
    public mutating func reconcilingPageIDs(_ pageIDs: [String]) -> Bool {
        guard !pageIDs.isEmpty else { return false }
        var changed = false
        for idx in markers.indices {
            if let existingID = markers[idx].pageID, !existingID.isEmpty {
                if let resolved = pageIDs.firstIndex(of: existingID), markers[idx].pageIndex != resolved {
                    markers[idx].pageIndex = resolved
                    changed = true
                }
            } else if pageIDs.indices.contains(markers[idx].pageIndex) {
                markers[idx].pageID = pageIDs[markers[idx].pageIndex]
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    public mutating func adjustingForDeletedPage(at deletedIndex: Int, remainingPageCount: Int) -> Bool {
        guard deletedIndex >= 0 else { return false }
        let upperBound = max(0, remainingPageCount - 1)
        var changed = false
        for idx in markers.indices {
            let current = markers[idx].pageIndex
            if current > deletedIndex {
                markers[idx].pageIndex = max(0, current - 1)
                changed = true
            } else if current == deletedIndex {
                if markers[idx].pageID != nil {
                    markers[idx].pageID = nil
                    changed = true
                }
                let clamped = min(deletedIndex, upperBound)
                if current != clamped {
                    markers[idx].pageIndex = clamped
                    changed = true
                }
            } else if current > upperBound {
                markers[idx].pageIndex = upperBound
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    public mutating func adjustingForMovedPage(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        guard sourceIndex >= 0, destinationIndex >= 0, sourceIndex != destinationIndex else { return false }
        var changed = false
        for idx in markers.indices {
            let current = markers[idx].pageIndex
            if current == sourceIndex {
                markers[idx].pageIndex = destinationIndex
                changed = true
            } else if sourceIndex < destinationIndex, current > sourceIndex, current <= destinationIndex {
                markers[idx].pageIndex = current - 1
                changed = true
            } else if destinationIndex < sourceIndex, current >= destinationIndex, current < sourceIndex {
                markers[idx].pageIndex = current + 1
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    public mutating func adjustingForInsertedPage(at insertIndex: Int) -> Bool {
        guard insertIndex >= 0 else { return false }
        var changed = false
        for idx in markers.indices where markers[idx].pageIndex >= insertIndex {
            markers[idx].pageIndex += 1
            changed = true
        }
        return changed
    }
}

public enum LeafspanAudioTimelineFormatting {
    public static func formatTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let total = Int(clamped.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public static func sanitizedAudioFileName(id: String, fileExtension: String = "m4a") -> String {
        let safeID = id.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        let stem = safeID.isEmpty ? UUID().uuidString.lowercased() : String(String.UnicodeScalarView(safeID))
        let ext = fileExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        let safeExt = ext.isEmpty ? "m4a" : ext
        return "\(stem).\(safeExt)"
    }
}

/// Zero-lock-in file-based store for note-scoped audio recordings and timeline markers.
/// Lives inside the note's package folder under `audio/` (`timeline.json` + `.m4a` files).
public enum LeafspanAudioManifestLoadStatus: Equatable, Sendable {
    case missing
    case loaded(LeafspanAudioTimelineManifest)
    case evictedPlaceholder
    case corrupt(Data)
    case unreadable(String)
}

public enum LeafspanAudioFileAvailability: Equatable, Sendable {
    case available(URL)
    case evictedPlaceholder(downloadTarget: URL)
    case missing(URL)
}

public struct LeafspanAudioTimelineStore: Sendable {
    public enum Failure: LocalizedError, Sendable {
        case invalidFileName
        case pathEscapesPackage
        case manifestInCloud
        case manifestUnreadable

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .invalidFileName:
                return language.localized(
                    en: "Invalid audio recording filename.",
                    zh: "无效的录音文件名。",
                    ja: "録音ファイル名が無効です。"
                )
            case .pathEscapesPackage:
                return language.localized(
                    en: "Audio path escapes the note package folder.",
                    zh: "音频路径超出了笔记包文件夹范围。",
                    ja: "音声のパスがノートパッケージフォルダの範囲外です。"
                )
            case .manifestInCloud:
                return language.localized(
                    en: "Audio timeline metadata is still in iCloud and must finish downloading before saving.",
                    zh: "音频时间轴元数据仍在 iCloud 中，需下载完成后才能保存。",
                    ja: "音声タイムラインのメタデータが iCloud 上にあるため、保存前にダウンロードを完了する必要があります。"
                )
            case .manifestUnreadable:
                return language.localized(
                    en: "Audio timeline metadata could not be read safely.",
                    zh: "无法安全读取音频时间轴元数据。",
                    ja: "音声タイムラインのメタデータを安全に読み込めませんでした。"
                )
            }
        }
    }

    public static let audioDirectoryName = "audio"
    public static let manifestFileName = "timeline.json"

    public let packageRootURL: URL

    public init(packageRootURL: URL) {
        self.packageRootURL = packageRootURL.standardizedFileURL
    }

    public var audioDirectoryURL: URL {
        packageRootURL.appendingPathComponent(Self.audioDirectoryName, isDirectory: true)
    }

    public var manifestURL: URL {
        audioDirectoryURL.appendingPathComponent(Self.manifestFileName, isDirectory: false)
    }

    public func audioFileURL(for entry: LeafspanAudioRecordingEntry) throws -> URL {
        try containedAudioURL(fileName: entry.fileName)
    }

    public func makeNewRecordingEntry(
        title: String,
        id: String = UUID().uuidString.lowercased(),
        createdAt: Date = Date()
    ) -> LeafspanAudioRecordingEntry {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = LeafspanAudioTimelineFormatting.sanitizedAudioFileName(id: id)
        return LeafspanAudioRecordingEntry(
            id: id,
            fileName: fileName,
            title: trimmed.isEmpty ? "Recording" : trimmed,
            createdAt: createdAt,
            durationSeconds: 0
        )
    }

    public func audioFileAvailability(
        for entry: LeafspanAudioRecordingEntry,
        fileManager: FileManager = .default
    ) throws -> LeafspanAudioFileAvailability {
        try validateAudioContainer(fileManager: fileManager)
        let fileURL = try containedAudioURL(fileName: entry.fileName, fileManager: fileManager)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL, fileManager: fileManager) {
            let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: fileURL, fileManager: fileManager)
            guard !LeafspanPathSecurity.isSymbolicLink(at: downloadTarget, fileManager: fileManager),
                  case .success = LeafspanPathSecurity.validateContainedURL(
                    downloadTarget,
                    in: packageRootURL,
                    allowSymlinks: false,
                    fileManager: fileManager
                  ) else {
                throw Failure.pathEscapesPackage
            }
            return .evictedPlaceholder(downloadTarget: downloadTarget)
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return .available(fileURL)
        }
        return .missing(fileURL)
    }

    public func loadManifestStatus(fileManager: FileManager = .default) -> LeafspanAudioManifestLoadStatus {
        do {
            try validateManifestTarget(fileManager: fileManager)
        } catch Failure.manifestInCloud {
            return .evictedPlaceholder
        } catch {
            return .unreadable(error.localizedDescription)
        }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            return .evictedPlaceholder
        }
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            return .missing
        }
        let data: Data
        do {
            data = try LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager)
        } catch {
            return .unreadable(error.localizedDescription)
        }
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let stripped = data.starts(with: bom) ? Data(data.dropFirst(3)) : data
        let isWhitespaceOnly = stripped.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
        if isWhitespaceOnly {
            return .loaded(LeafspanAudioTimelineManifest())
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(LeafspanAudioTimelineManifest.self, from: stripped),
              LeafspanAudioTimelineManifest.supportedSchemaVersions.contains(decoded.schemaVersion) else {
            return .corrupt(data)
        }
        return .loaded(decoded)
    }

    public func loadManifest(fileManager: FileManager = .default) -> LeafspanAudioTimelineManifest {
        if case .loaded(let manifest) = loadManifestStatus(fileManager: fileManager) {
            return manifest
        }
        return LeafspanAudioTimelineManifest()
    }

    public func saveManifest(
        _ manifest: LeafspanAudioTimelineManifest,
        fileManager: FileManager = .default
    ) throws {
        try ensureAudioDirectory(fileManager: fileManager)
        try validateManifestTarget(fileManager: fileManager)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            throw Failure.manifestInCloud
        }
        if fileManager.fileExists(atPath: manifestURL.path) {
            switch loadManifestStatus(fileManager: fileManager) {
            case .corrupt(let rawData):
                try preserveCorruptManifest(rawData, fileManager: fileManager)
            case .evictedPlaceholder:
                throw Failure.manifestInCloud
            case .unreadable:
                throw Failure.manifestUnreadable
            case .missing, .loaded:
                break
            }
        }
        var normalized = manifest
        normalized.schemaVersion = LeafspanAudioTimelineManifest.currentSchemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(normalized)
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: manifestURL, fileManager: fileManager)
    }

    private func preserveCorruptManifest(_ rawData: Data, fileManager: FileManager) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let baseName = "timeline.corrupt-\(formatter.string(from: Date()))"
        let backupURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: audioDirectoryURL.standardizedFileURL,
            baseName: baseName,
            pathExtension: "json",
            fileManager: fileManager
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(rawData, to: backupURL, fileManager: fileManager)
    }

    public func ensureAudioDirectory(fileManager: FileManager = .default) throws {
        try validateAudioContainer(fileManager: fileManager)
        if !fileManager.fileExists(atPath: audioDirectoryURL.path) {
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: audioDirectoryURL,
                withIntermediateDirectories: true,
                fileManager: fileManager
            )
        }
    }

    public func deleteRecording(
        id recordingID: String,
        from manifest: inout LeafspanAudioTimelineManifest,
        fileManager: FileManager = .default
    ) throws {
        try validateManifestTarget(fileManager: fileManager)
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: manifestURL, fileManager: fileManager) {
            throw Failure.manifestInCloud
        }
        var pendingAudioURL: URL?
        var pendingPlaceholderURL: URL?
        if let entry = manifest.recordings.first(where: { $0.id == recordingID }) {
            let fileURL = try containedAudioURL(fileName: entry.fileName, fileManager: fileManager)
            if fileManager.fileExists(atPath: fileURL.path) {
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
                    throw Failure.pathEscapesPackage
                }
                pendingAudioURL = fileURL
            }
            let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: fileURL)
            if LeafspanPathSecurity.isSymbolicLink(at: placeholderURL, fileManager: fileManager) {
                throw Failure.pathEscapesPackage
            }
            if fileManager.fileExists(atPath: placeholderURL.path) {
                pendingPlaceholderURL = placeholderURL
            }
        }
        var nextManifest = manifest
        nextManifest.recordings.removeAll { $0.id == recordingID }
        nextManifest.markers.removeAll { $0.recordingID == recordingID }
        try saveManifest(nextManifest, fileManager: fileManager)
        manifest = nextManifest
        if let pendingAudioURL {
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: pendingAudioURL, fileManager: fileManager)
        }
        if let pendingPlaceholderURL {
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: pendingPlaceholderURL, fileManager: fileManager)
        }
    }

    public func containedAudioURL(fileName: String) throws -> URL {
        try containedAudioURL(fileName: fileName, fileManager: .default)
    }

    private func containedAudioURL(fileName: String, fileManager: FileManager) throws -> URL {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              trimmed != ".",
              trimmed != ".." else {
            throw Failure.invalidFileName
        }
        try validateAudioContainer(fileManager: fileManager)
        let base = audioDirectoryURL.standardizedFileURL.path
        let candidate = audioDirectoryURL.appendingPathComponent(trimmed, isDirectory: false).standardizedFileURL
        guard candidate.path.hasPrefix(base + "/") else {
            throw Failure.pathEscapesPackage
        }
        guard !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager),
              case .success = LeafspanPathSecurity.validateContainedURL(
                candidate,
                in: packageRootURL,
                allowSymlinks: false,
                fileManager: fileManager
              ) else {
            throw Failure.pathEscapesPackage
        }
        return candidate
    }

    private func validateAudioContainer(fileManager: FileManager) throws {
        guard !LeafspanPathSecurity.isSymbolicLink(at: packageRootURL, fileManager: fileManager),
              !LeafspanPathSecurity.isSymbolicLink(at: audioDirectoryURL, fileManager: fileManager),
              case .success = LeafspanPathSecurity.validateContainedURL(
                audioDirectoryURL,
                in: packageRootURL,
                allowSymlinks: false,
                fileManager: fileManager
              ) else {
            throw Failure.pathEscapesPackage
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: audioDirectoryURL.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw Failure.manifestUnreadable
            }
        } else if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: audioDirectoryURL, fileManager: fileManager) {
            throw Failure.manifestInCloud
        }
    }

    private func validateManifestTarget(fileManager: FileManager) throws {
        try validateAudioContainer(fileManager: fileManager)
        guard !LeafspanPathSecurity.isSymbolicLink(at: manifestURL, fileManager: fileManager),
              case .success = LeafspanPathSecurity.validateContainedURL(
                manifestURL,
                in: packageRootURL,
                allowSymlinks: false,
                fileManager: fileManager
              ) else {
            throw Failure.pathEscapesPackage
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: manifestURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw Failure.manifestUnreadable
        }
    }
}
