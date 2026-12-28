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
    public let pageIndex: Int
    public let timestampSeconds: Double
    public var label: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        recordingID: String,
        pageIndex: Int,
        timestampSeconds: Double,
        label: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.recordingID = recordingID
        self.pageIndex = max(0, pageIndex)
        self.timestampSeconds = max(0, timestampSeconds.isFinite ? timestampSeconds : 0)
        self.label = label
        self.createdAt = createdAt
    }
}

public struct LeafspanAudioTimelineManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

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
public struct LeafspanAudioTimelineStore: Sendable {
    public enum Failure: LocalizedError, Sendable {
        case invalidFileName
        case pathEscapesPackage

        public var errorDescription: String? {
            switch self {
            case .invalidFileName:
                return "Invalid audio recording filename."
            case .pathEscapesPackage:
                return "Audio path escapes the note package folder."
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

    public func loadManifest(fileManager: FileManager = .default) -> LeafspanAudioTimelineManifest {
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            return LeafspanAudioTimelineManifest()
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: manifestURL, fileManager: fileManager) else {
            return LeafspanAudioTimelineManifest()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(LeafspanAudioTimelineManifest.self, from: data),
              decoded.schemaVersion == LeafspanAudioTimelineManifest.currentSchemaVersion else {
            return LeafspanAudioTimelineManifest()
        }
        return decoded
    }

    public func saveManifest(
        _ manifest: LeafspanAudioTimelineManifest,
        fileManager: FileManager = .default
    ) throws {
        try ensureAudioDirectory(fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: manifestURL, fileManager: fileManager)
    }

    public func ensureAudioDirectory(fileManager: FileManager = .default) throws {
        if !fileManager.fileExists(atPath: audioDirectoryURL.path) {
            try fileManager.createDirectory(at: audioDirectoryURL, withIntermediateDirectories: true)
        }
    }

    public func deleteRecording(
        id recordingID: String,
        from manifest: inout LeafspanAudioTimelineManifest,
        fileManager: FileManager = .default
    ) throws {
        if let entry = manifest.recordings.first(where: { $0.id == recordingID }) {
            let fileURL = try containedAudioURL(fileName: entry.fileName)
            if fileManager.fileExists(atPath: fileURL.path) {
                try LeafspanCoordinatedFileIO.coordinatedRemove(at: fileURL, fileManager: fileManager)
            }
        }
        manifest.recordings.removeAll { $0.id == recordingID }
        manifest.markers.removeAll { $0.recordingID == recordingID }
        try saveManifest(manifest, fileManager: fileManager)
    }

    public func containedAudioURL(fileName: String) throws -> URL {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              trimmed != ".",
              trimmed != ".." else {
            throw Failure.invalidFileName
        }
        let base = audioDirectoryURL.standardizedFileURL.path
        let candidate = audioDirectoryURL.appendingPathComponent(trimmed, isDirectory: false).standardizedFileURL
        guard candidate.path.hasPrefix(base + "/") else {
            throw Failure.pathEscapesPackage
        }
        return candidate
    }
}
