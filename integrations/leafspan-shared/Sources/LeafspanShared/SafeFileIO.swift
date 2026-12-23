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
        encoding: LeafspanTextEncodingKind? = nil,
        lineEnding: LeafspanLineEnding? = nil,
        now: Date = Date(),
        filePresenter: NSFilePresenter? = nil,
        fileManager: FileManager = .default
    ) throws -> LeafspanSafeWriteOutcome {
        let target = url.standardizedFileURL
        if isSymbolicLink(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteNoPermission)
        }

        let hiddenPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
        let targetExists = fileManager.fileExists(atPath: target.path)
        if !targetExists, fileManager.fileExists(atPath: hiddenPlaceholder.path) {
            return try saveConflictCopy(
                text,
                for: target,
                encoding: encoding,
                lineEnding: lineEnding,
                now: now,
                modifiedAt: nil,
                filePresenter: filePresenter,
                fileManager: fileManager
            )
        }

        if targetExists {
            let diskModified = (try? fileManager.attributesOfItem(atPath: target.path)[.modificationDate]) as? Date
            let hasUnresolvedCloudVersions = !(NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []).isEmpty
            let isDataless = LeafspanCloudFileInspector.isDataless(target)

            var cachedDiskData: Data?
            if isDataless {
                cachedDiskData = try? LeafspanCoordinatedFileIO.coordinatedRead(
                    from: target,
                    filePresenter: filePresenter,
                    fileManager: fileManager
                )
                if cachedDiskData == nil {
                    return try saveConflictCopy(
                        text,
                        for: target,
                        encoding: encoding,
                        lineEnding: lineEnding,
                        now: now,
                        modifiedAt: diskModified,
                        filePresenter: filePresenter,
                        fileManager: fileManager
                    )
                }
            }

            var hasExternalMutation = hasUnresolvedCloudVersions
            if !hasExternalMutation, let expected = expectedModifiedAt, let diskModified,
               abs(diskModified.timeIntervalSince(expected)) > 1.0 {
                hasExternalMutation = true
            }
            if !hasExternalMutation, let expectedSHA256 {
                let diskData = cachedDiskData ?? (try? LeafspanCoordinatedFileIO.coordinatedRead(
                    from: target,
                    filePresenter: filePresenter,
                    fileManager: fileManager
                ))
                if let diskData {
                    cachedDiskData = diskData
                    if sha256Hex(diskData) != expectedSHA256 {
                        hasExternalMutation = true
                    }
                }
            }

            if hasExternalMutation {
                let diskData = cachedDiskData ?? (try? LeafspanCoordinatedFileIO.coordinatedRead(
                    from: target,
                    filePresenter: filePresenter,
                    fileManager: fileManager
                ))
                if hasUnresolvedCloudVersions || !decodedDiskTextMatches(diskData, text: text) {
                    return try saveConflictCopy(
                        text,
                        for: target,
                        encoding: encoding,
                        lineEnding: lineEnding,
                        now: now,
                        modifiedAt: diskModified,
                        filePresenter: filePresenter,
                        fileManager: fileManager
                    )
                }
            }
        }

        let parent = target.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        let payload = encodedPayload(for: text, encoding: encoding, lineEnding: lineEnding)
        try LeafspanCoordinatedFileIO.coordinatedWrite(payload, to: target, filePresenter: filePresenter, fileManager: fileManager)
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
            let candidatePlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: candidate)
            if !fileManager.fileExists(atPath: candidate.path),
               !fileManager.fileExists(atPath: candidatePlaceholder.path),
               !isSymbolicLink(at: candidate, fileManager: fileManager) {
                return candidate
            }
            candidateIndex += 1
        }
    }

    private static func decodedDiskTextMatches(_ diskData: Data?, text: String) -> Bool {
        guard let diskData else { return false }
        let strippedIncoming = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let normalizedIncoming = LeafspanLineEnding.normalizeToLF(strippedIncoming)
        switch LeafspanTextEncodingPolicy.decode(diskData) {
        case .success(let decoded):
            return decoded.textNormalizedLF == normalizedIncoming
        case .failure:
            return String(data: diskData, encoding: .utf8) == text
        }
    }

    private static func encodedPayload(
        for text: String,
        encoding: LeafspanTextEncodingKind?,
        lineEnding: LeafspanLineEnding?
    ) -> Data {
        guard encoding != nil || lineEnding != nil else {
            return Data(text.utf8)
        }
        let targetEncoding = encoding ?? .utf8
        let targetEnding = lineEnding ?? .lf
        let cleaned = (targetEncoding != .utf8 && text.hasPrefix("\u{FEFF}"))
            ? String(text.dropFirst())
            : text
        return LeafspanTextEncodingPolicy.encode(
            cleaned,
            preservingLineEnding: targetEnding,
            encoding: targetEncoding
        )
    }

    private static func saveConflictCopy(
        _ text: String,
        for target: URL,
        encoding: LeafspanTextEncodingKind?,
        lineEnding: LeafspanLineEnding?,
        now: Date,
        modifiedAt: Date?,
        filePresenter: NSFilePresenter?,
        fileManager: FileManager
    ) throws -> LeafspanSafeWriteOutcome {
        let conflictURL = uniqueConflictURL(for: target, now: now, fileManager: fileManager)
        let payload = encodedPayload(for: text, encoding: encoding, lineEnding: lineEnding)
        try LeafspanCoordinatedFileIO.coordinatedWrite(
            payload,
            to: conflictURL,
            filePresenter: filePresenter,
            fileManager: fileManager
        )
        return .conflictSaved(conflictURL: conflictURL, modifiedAt: modifiedAt)
    }

    private static func isSymbolicLink(at url: URL, fileManager: FileManager) -> Bool {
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
