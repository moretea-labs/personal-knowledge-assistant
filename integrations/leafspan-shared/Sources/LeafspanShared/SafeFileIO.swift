import CryptoKit
import Foundation
#if canImport(os)
import os
#endif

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
        LeafspanSafeFileCopier.isSymbolicLink(at: url, fileManager: fileManager)
    }
}

public enum LeafspanSafeCopyError: Error, Equatable, LocalizedError, Sendable {
    case symlinkNotAllowed(String)
    case cloudPlaceholderNotDownloaded(String)
    case destinationAlreadyExists(String)

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .symlinkNotAllowed(let name):
            return language.localized(
                en: "Symbolic links cannot be copied into the workspace: \(name)",
                zh: "无法将符号链接复制到工作区：\(name)",
                ja: "シンボリックリンクをワークスペースにコピーできません：\(name)"
            )
        case .cloudPlaceholderNotDownloaded:
            return language.localized(
                en: "This file is stored in iCloud and has not finished downloading.",
                zh: "此文件存储在 iCloud 中，尚未下载完成。",
                ja: "このファイルは iCloud に保存されており、まだダウンロードが完了していません。"
            )
        case .destinationAlreadyExists(let name):
            return language.localized(
                en: "A file named '\(name)' already exists at the destination.",
                zh: "目标位置已存在名为“\(name)”的文件。",
                ja: "保存先に「\(name)」というファイルがすでに存在します。"
            )
        }
    }
}

/// Copies regular files and package bundles (e.g. `.leafnote`) into a workspace
/// while rejecting symbolic links, guarding against evicted iCloud placeholders,
/// and using `NSFileCoordinator` when either side resides on a cloud volume.
public enum LeafspanSafeFileCopier: Sendable {
    public static func importDestinationURL(
        for sourceURL: URL,
        in directory: URL,
        fallbackTitle: String = "Untitled Note",
        fileManager: FileManager = .default
    ) -> URL {
        let rawExt = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeExt = rawExt.isEmpty
            ? nil
            : LeafspanWorkspacePathUtilities.sanitizedPathComponent(rawExt, fallback: "")
        let rawStem = sourceURL.deletingPathExtension().lastPathComponent
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            rawStem,
            fallback: fallbackTitle
        )
        return LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: directory,
            baseName: safeBase,
            pathExtension: (safeExt?.isEmpty == false) ? safeExt : nil,
            fileManager: fileManager
        )
    }

    public static func copyItemSafely(
        from sourceURL: URL,
        to destinationURL: URL,
        workspaceRoot: URL?,
        fileManager: FileManager = .default
    ) throws {
        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL

        if isSymbolicLink(at: source, fileManager: fileManager) {
            throw LeafspanSafeCopyError.symlinkNotAllowed(source.lastPathComponent)
        }

        let destinationParent = destination.deletingLastPathComponent()
        if let workspaceRoot {
            _ = try LeafspanPathSecurity.validateContainedURL(
                destinationParent,
                in: workspaceRoot,
                allowSymlinks: false,
                fileManager: fileManager
            ).get()
        } else if isSymbolicLink(at: destinationParent, fileManager: fileManager) {
            throw LeafspanSafeCopyError.symlinkNotAllowed(destinationParent.lastPathComponent)
        }

        guard !destinationOccupied(at: destination, fileManager: fileManager) else {
            throw LeafspanSafeCopyError.destinationAlreadyExists(destination.lastPathComponent)
        }

        try validateSourceTree(at: source, fileManager: fileManager)

        if !fileManager.fileExists(atPath: destinationParent.path) {
            try fileManager.createDirectory(at: destinationParent, withIntermediateDirectories: true)
        }

        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(source, fileManager: fileManager)
            || LeafspanCloudFileInspector.isCloudBackedURL(destination, fileManager: fileManager)
        guard needsCoordination else {
            try fileManager.copyItem(at: source, to: destination)
            return
        }

        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: source,
            options: [],
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedSource, coordinatedDestination in
            do {
                try validateSourceTree(at: coordinatedSource, fileManager: fileManager)
                try fileManager.copyItem(at: coordinatedSource, to: coordinatedDestination)
            } catch {
                copyError = error
            }
        }
        if let copyError {
            throw copyError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    private static func validateSourceTree(at source: URL, fileManager: FileManager) throws {
        if isSymbolicLink(at: source, fileManager: fileManager) {
            throw LeafspanSafeCopyError.symlinkNotAllowed(source.lastPathComponent)
        }

        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: source)
        let sourceExists = fileManager.fileExists(atPath: source.path)
        if !sourceExists && (fileManager.fileExists(atPath: placeholder.path) || LeafspanCloudFileInspector.isDataless(source)) {
            triggerCloudDownload(for: source, fileManager: fileManager)
            throw LeafspanSafeCopyError.cloudPlaceholderNotDownloaded(source.lastPathComponent)
        }

        guard sourceExists else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: source.path])
        }

        if LeafspanCloudFileInspector.isDataless(source) {
            triggerCloudDownload(for: source, fileManager: fileManager)
            throw LeafspanSafeCopyError.cloudPlaceholderNotDownloaded(source.lastPathComponent)
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }

        // Inspect bundle contents without skipping hidden files so `.icloud` stubs or
        // nested symlinks inside `.leafnote`/`.mindnode` packages are caught before copying.
        guard let enumerator = fileManager.enumerator(
            at: source,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return
        }
        for case let entryURL as URL in enumerator {
            if isSymbolicLink(at: entryURL, fileManager: fileManager) {
                throw LeafspanSafeCopyError.symlinkNotAllowed(entryURL.lastPathComponent)
            }
            if LeafspanCloudFileInspector.isDataless(entryURL) {
                triggerCloudDownload(for: entryURL, fileManager: fileManager)
                throw LeafspanSafeCopyError.cloudPlaceholderNotDownloaded(source.lastPathComponent)
            }
        }
    }

    private static func triggerCloudDownload(for url: URL, fileManager: FileManager) {
        let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: url, fileManager: fileManager)
        do {
            try fileManager.startDownloadingUbiquitousItem(at: downloadTarget)
        } catch {
            #if canImport(os)
            Logger(subsystem: "com.moretea.leafspan.shared", category: "safe-copy")
                .error("startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            #endif
        }
    }

    private static func destinationOccupied(at url: URL, fileManager: FileManager) -> Bool {
        if fileManager.fileExists(atPath: url.path) {
            return true
        }
        if (try? fileManager.attributesOfItem(atPath: url.path)) != nil {
            return true
        }
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: url)
        return fileManager.fileExists(atPath: placeholder.path)
            || (try? fileManager.attributesOfItem(atPath: placeholder.path)) != nil
    }

    static func isSymbolicLink(at url: URL, fileManager: FileManager) -> Bool {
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
