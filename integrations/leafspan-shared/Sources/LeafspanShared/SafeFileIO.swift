import CryptoKit
import Foundation

public enum LeafspanSafeWriteOutcome: Equatable, Sendable {
    case written(modifiedAt: Date?)
    case conflictSaved(conflictURL: URL, modifiedAt: Date?)
}

public enum LeafspanSafeFileWriter: Sendable {
    public static func writeTextAtomically(
        _ text: String,
        to url: URL,
        expectedModifiedAt: Date?,
        expectedSHA256: String? = nil,
        now: Date = Date(),
        filePresenter: NSFilePresenter? = nil,
        fileManager: FileManager = .default
    ) throws -> LeafspanSafeWriteOutcome {
        let target = url.standardizedFileURL

        if fileManager.fileExists(atPath: target.path) {
            let diskModified = (try? fileManager.attributesOfItem(atPath: target.path)[.modificationDate]) as? Date
            let hasUnresolvedCloudVersions = !(NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []).isEmpty

            var hasExternalMutation = hasUnresolvedCloudVersions
            if !hasExternalMutation, let expected = expectedModifiedAt, let diskModified,
               abs(diskModified.timeIntervalSince(expected)) > 1.0 {
                hasExternalMutation = true
            }
            if !hasExternalMutation, let expectedSHA256,
               let diskData = try? Data(contentsOf: target),
               sha256Hex(diskData) != expectedSHA256 {
                hasExternalMutation = true
            }

            if hasExternalMutation {
                let diskText = try? String(contentsOf: target, encoding: .utf8)
                if diskText != text || hasUnresolvedCloudVersions {
                    let conflictURL = uniqueConflictURL(for: target, now: now, fileManager: fileManager)
                    try LeafspanCoordinatedFileIO.coordinatedWrite(Data(text.utf8), to: conflictURL, filePresenter: filePresenter, fileManager: fileManager)
                    return .conflictSaved(conflictURL: conflictURL, modifiedAt: diskModified)
                }
            }
        }

        let parent = target.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(text.utf8), to: target, filePresenter: filePresenter, fileManager: fileManager)
        let updatedModified = (try? fileManager.attributesOfItem(atPath: target.path)[.modificationDate]) as? Date
        return .written(modifiedAt: updatedModified)
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func uniqueConflictURL(for url: URL, now: Date, fileManager: FileManager = .default) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: now)

        var candidateIndex = 0
        while true {
            let suffix = candidateIndex == 0 ? "" : "-\(candidateIndex)"
            let baseName = "\(stem) (Conflict \(stamp)\(suffix))"
            let filename = ext.isEmpty ? baseName : "\(baseName).\(ext)"
            let candidate = dir.appendingPathComponent(filename)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            candidateIndex += 1
        }
    }
}
