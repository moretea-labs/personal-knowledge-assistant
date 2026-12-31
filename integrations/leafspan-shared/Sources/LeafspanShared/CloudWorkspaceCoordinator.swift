import Darwin
import Foundation

/// Authoritative cloud / File Provider sync and materialization state for a file
/// inside a Leafspan workspace.
public enum LeafspanCloudFileStatus: Equatable, Sendable {
    case local
    case downloaded
    case metadataOnly
    case downloading
    case downloadFailed(message: String)
    case conflict(unresolvedVersions: Int)
    case permissionRevoked
    case providerSyncUnknown
}

/// Structured outcome of requesting ubiquitous cloud downloads for evicted items.
public struct LeafspanCloudDownloadFailure: Equatable, Sendable {
    public let url: URL
    public let message: String

    public init(url: URL, message: String) {
        self.url = url
        self.message = message
    }
}

public struct LeafspanCloudDownloadResult: Equatable, Sendable {
    public let requestedCount: Int
    public let failedItems: [LeafspanCloudDownloadFailure]

    public var isSuccess: Bool {
        failedItems.isEmpty
    }

    public var firstErrorMessage: String? {
        failedItems.first?.message
    }

    public init(requestedCount: Int, failedItems: [LeafspanCloudDownloadFailure] = []) {
        self.requestedCount = requestedCount
        self.failedItems = failedItems
    }
}

/// Read-only classifier for cloud-backed volumes (iCloud Drive and third-party
/// Apple File Providers such as Google Drive, OneDrive, and Dropbox).
public enum LeafspanCloudFileInspector: Sendable {
    public static func isThirdPartyFileProviderURL(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path.contains("/Library/CloudStorage/")
            || path.contains("/FileProviderStorage/")
    }

    public static func isCloudBackedURL(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        let target = url.standardizedFileURL
        if fileManager.isUbiquitousItem(at: target) {
            return true
        }
        if (try? target.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true {
            return true
        }
        let path = target.path
        if path.contains("/Library/Mobile Documents/")
            || isThirdPartyFileProviderURL(target) {
            return true
        }
        return false
    }

    public static func hiddenICloudPlaceholderURL(for url: URL) -> URL {
        let target = url.standardizedFileURL
        return target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).icloud", isDirectory: false)
    }

    public static func logicalFilename(forEvictedPlaceholderNamed name: String) -> String? {
        guard name.hasPrefix("."),
              name.hasSuffix(".icloud"),
              name.count > ".icloud".count + 1 else {
            return nil
        }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    public static func hasEvictedPlaceholder(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        let target = url.standardizedFileURL
        if isDataless(target) {
            return true
        }
        if !fileManager.fileExists(atPath: target.path) {
            let placeholder = hiddenICloudPlaceholderURL(for: target)
            if fileManager.fileExists(atPath: placeholder.path) {
                return true
            }
        }
        return false
    }

    public static func isDataless(_ url: URL) -> Bool {
        let target = url.standardizedFileURL
        let name = target.lastPathComponent
        if name.hasPrefix(".") && name.hasSuffix(".icloud") && name.count > ".icloud".count + 1 {
            return true
        }
        var info = Darwin.stat()
        if target.path.withCString({ Darwin.lstat($0, &info) }) == 0,
           (info.st_flags & UInt32(SF_DATALESS)) != 0 {
            return true
        }
        let values = try? target.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        return values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    public static func status(
        for url: URL,
        fileManager: FileManager = .default
    ) -> LeafspanCloudFileStatus {
        let target = url.standardizedFileURL
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? []
        let values = try? target.resourceValues(forKeys: [
            .ubiquitousItemHasUnresolvedConflictsKey,
            .ubiquitousItemIsDownloadingKey,
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemDownloadingErrorKey
        ])
        let hasUnresolvedFlag = values?.ubiquitousItemHasUnresolvedConflicts == true
        if !versions.isEmpty || hasUnresolvedFlag {
            return .conflict(unresolvedVersions: max(versions.count, 1))
        }
        if LeafspanCloudConflictDetector.isConflictCopyFilename(target.lastPathComponent) {
            return .conflict(unresolvedVersions: 1)
        }
        if values?.ubiquitousItemIsDownloading == true {
            return .downloading
        }
        if let downloadingError = values?.ubiquitousItemDownloadingError {
            return .downloadFailed(message: downloadingError.localizedDescription)
        }
        if values?.ubiquitousItemDownloadingStatus == .notDownloaded
            || hasEvictedPlaceholder(at: target, fileManager: fileManager) {
            return .metadataOnly
        }
        if fileManager.fileExists(atPath: target.path),
           !fileManager.isReadableFile(atPath: target.path) {
            return .permissionRevoked
        }
        if target.pathExtension.lowercased() == "leafnote" {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: target.path, isDirectory: &isDirectory),
               isDirectory.boolValue,
               !evictedItemURLs(under: target, maxEntries: 128, fileManager: fileManager).isEmpty {
                return .metadataOnly
            }
        }
        guard isCloudBackedURL(target, fileManager: fileManager) else {
            return .local
        }
        if isThirdPartyFileProviderURL(target) {
            return .providerSyncUnknown
        }
        return .downloaded
    }

    public static func downloadTargetURL(
        for url: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let target = url.standardizedFileURL
        if !fileManager.fileExists(atPath: target.path) {
            let placeholder = hiddenICloudPlaceholderURL(for: target)
            if fileManager.fileExists(atPath: placeholder.path) {
                return placeholder
            }
        }
        return target
    }

    /// Collects evicted/dataless files or `.icloud` placeholders for a single file,
    /// `.leafnote` package bundle, or folder (bounded by `maxEntries`).
    public static func evictedItemURLs(
        under url: URL,
        maxEntries: Int = 512,
        fileManager: FileManager = .default
    ) -> [URL] {
        guard maxEntries > 0 else { return [] }
        let target = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: target.path, isDirectory: &isDirectory)
        if !exists {
            if hasEvictedPlaceholder(at: target, fileManager: fileManager) {
                return [downloadTargetURL(for: target, fileManager: fileManager)]
            }
            return []
        }
        guard isDirectory.boolValue else {
            return hasEvictedPlaceholder(at: target, fileManager: fileManager) ? [target] : []
        }
        guard let enumerator = fileManager.enumerator(
            at: target,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey],
            options: []
        ) else {
            return []
        }
        var evicted: [URL] = []
        var visited = 0
        for case let entryURL as URL in enumerator {
            visited += 1
            if visited > maxEntries {
                break
            }
            let values = try? entryURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                continue
            }
            if values?.isDirectory == true {
                continue
            }
            if hasEvictedPlaceholder(at: entryURL, fileManager: fileManager) {
                evicted.append(downloadTargetURL(for: entryURL, fileManager: fileManager))
            }
        }
        return evicted
    }

    /// Triggers ubiquitous cloud downloads for any evicted file or stub under `url`
    /// and reports per-item failures instead of silently swallowing errors.
    public static func startDownloadingEvictedItemsDetailed(
        under url: URL,
        maxEntries: Int = 512,
        fileManager: FileManager = .default
    ) -> LeafspanCloudDownloadResult {
        let evicted = evictedItemURLs(under: url, maxEntries: maxEntries, fileManager: fileManager)
        var requested = 0
        var failed: [LeafspanCloudDownloadFailure] = []
        for itemURL in evicted {
            do {
                try fileManager.startDownloadingUbiquitousItem(at: itemURL)
                requested += 1
            } catch {
                failed.append(
                    LeafspanCloudDownloadFailure(
                        url: itemURL,
                        message: error.localizedDescription
                    )
                )
            }
        }
        return LeafspanCloudDownloadResult(requestedCount: requested, failedItems: failed)
    }

    /// Triggers ubiquitous cloud downloads for any evicted file or stub under `url`.
    /// Returns the number of items successfully requested to download.
    @discardableResult
    public static func startDownloadingEvictedItems(
        under url: URL,
        maxEntries: Int = 512,
        fileManager: FileManager = .default
    ) -> Int {
        startDownloadingEvictedItemsDetailed(
            under: url,
            maxEntries: maxEntries,
            fileManager: fileManager
        ).requestedCount
    }
}

/// Fast local-first file I/O that automatically upgrades to `NSFileCoordinator`
/// on iCloud Drive and third-party Apple File Provider volumes.
public enum LeafspanCoordinatedFileIO: Sendable {
    public static func coordinatedCreateDirectory(
        at url: URL,
        withIntermediateDirectories: Bool = true,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let target = url.standardizedFileURL
        if LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard !fileManager.fileExists(atPath: target.path) else { return }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteFileExists)
        }

        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
        guard needsCoordination else {
            if LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) {
                throw CocoaError(.fileWriteNoPermission)
            }
            if !fileManager.fileExists(atPath: target.path),
               LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) {
                throw CocoaError(.fileWriteFileExists)
            }
            try fileManager.createDirectory(
                at: target,
                withIntermediateDirectories: withIntermediateDirectories
            )
            return
        }

        var coordinationError: NSError?
        var createError: Error?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forMerging],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                if LeafspanPathSecurity.isSymbolicLink(at: coordinatedURL, fileManager: fileManager) {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if !fileManager.fileExists(atPath: coordinatedURL.path) {
                    if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: coordinatedURL, fileManager: fileManager) {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    try fileManager.createDirectory(
                        at: coordinatedURL,
                        withIntermediateDirectories: withIntermediateDirectories
                    )
                }
            } catch {
                createError = error
            }
        }

        if let createError {
            throw createError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    public static func coordinatedWrite(
        _ data: Data,
        to url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let target = url.standardizedFileURL
        if LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteNoPermission)
        }
        if !fileManager.fileExists(atPath: target.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteFileExists)
        }
        let parent = target.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try coordinatedCreateDirectory(
                at: parent,
                withIntermediateDirectories: true,
                filePresenter: filePresenter,
                forceCoordination: forceCoordination,
                fileManager: fileManager
            )
        }

        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
        guard needsCoordination else {
            if LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) {
                throw CocoaError(.fileWriteNoPermission)
            }
            if !fileManager.fileExists(atPath: target.path),
               LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) {
                throw CocoaError(.fileWriteFileExists)
            }
            try data.write(to: target, options: [.atomic])
            return
        }

        var coordinationError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                if LeafspanPathSecurity.isSymbolicLink(at: coordinatedURL, fileManager: fileManager) {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if !fileManager.fileExists(atPath: coordinatedURL.path),
                   LeafspanCloudFileInspector.hasEvictedPlaceholder(at: coordinatedURL, fileManager: fileManager) {
                    throw CocoaError(.fileWriteFileExists)
                }
                try data.write(to: coordinatedURL, options: [.atomic])
            } catch {
                writeError = error
            }
        }

        if let writeError {
            throw writeError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    /// Atomically updates an existing regular file via read-modify-write,
    /// upgrading to `NSFileCoordinator` when cloud-backed or forced. Rejects
    /// symlinks and evicted placeholders so cloud drives never receive partial appends.
    public static func coordinatedUpdate(
        at url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default,
        transform: (Data) throws -> Data
    ) throws {
        let target = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) else {
            throw CocoaError(.fileReadUnknown)
        }

        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
            || LeafspanCloudFileInspector.isDataless(target)

        func apply(to resolvedURL: URL) throws {
            guard !LeafspanPathSecurity.isSymbolicLink(at: resolvedURL, fileManager: fileManager) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: resolvedURL, fileManager: fileManager) else {
                throw CocoaError(.fileReadUnknown)
            }
            let existing = try Data(contentsOf: resolvedURL, options: [.mappedIfSafe])
            let updated = try transform(existing)
            try updated.write(to: resolvedURL, options: [.atomic])
        }

        guard needsCoordination else {
            try apply(to: target)
            return
        }

        var coordinationError: NSError?
        var updateError: Error?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                try apply(to: coordinatedURL)
            } catch {
                updateError = error
            }
        }

        if let updateError {
            throw updateError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    /// Executes a read-only closure against a coordinated URL, upgrading to
    /// `NSFileCoordinator` when the item resides on a cloud-backed volume.
    public static func withCoordinatedRead<T>(
        at url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default,
        body: (URL) throws -> T
    ) throws -> T {
        let target = url.standardizedFileURL
        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
            || LeafspanCloudFileInspector.isDataless(target)
        guard needsCoordination else {
            return try body(target)
        }

        var coordinationError: NSError?
        var readResult: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            readingItemAt: target,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            readResult = Result { try body(coordinatedURL) }
        }

        if let readResult {
            return try readResult.get()
        }
        if let coordinationError {
            throw coordinationError
        }
        throw CocoaError(.fileReadUnknown)
    }

    public static func coordinatedRead(
        from url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws -> Data {
        try withCoordinatedRead(
            at: url,
            filePresenter: filePresenter,
            forceCoordination: forceCoordination,
            fileManager: fileManager
        ) { coordinatedURL in
            try Data(contentsOf: coordinatedURL, options: [.mappedIfSafe])
        }
    }

    public static func coordinatedMove(
        from sourceURL: URL,
        to destinationURL: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL
        if LeafspanPathSecurity.isSymbolicLink(at: destination, fileManager: fileManager) {
            throw CocoaError(.fileWriteNoPermission)
        }
        if !fileManager.fileExists(atPath: destination.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager) {
            throw CocoaError(.fileWriteFileExists)
        }
        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(source, fileManager: fileManager)
            || LeafspanCloudFileInspector.isCloudBackedURL(destination, fileManager: fileManager)
        guard needsCoordination else {
            if LeafspanPathSecurity.isSymbolicLink(at: destination, fileManager: fileManager) {
                throw CocoaError(.fileWriteNoPermission)
            }
            if !fileManager.fileExists(atPath: destination.path),
               LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager) {
                throw CocoaError(.fileWriteFileExists)
            }
            try fileManager.moveItem(at: source, to: destination)
            return
        }

        var coordinationError: NSError?
        var moveError: Error?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: source,
            options: [.forMoving],
            writingItemAt: destination,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedSource, coordinatedDestination in
            do {
                if LeafspanPathSecurity.isSymbolicLink(at: coordinatedDestination, fileManager: fileManager) {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if !fileManager.fileExists(atPath: coordinatedDestination.path),
                   LeafspanCloudFileInspector.hasEvictedPlaceholder(at: coordinatedDestination, fileManager: fileManager) {
                    throw CocoaError(.fileWriteFileExists)
                }
                try fileManager.moveItem(at: coordinatedSource, to: coordinatedDestination)
                coordinator.item(at: coordinatedSource, didMoveTo: coordinatedDestination)
            } catch {
                moveError = error
            }
        }

        if let moveError {
            throw moveError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    public static func coordinatedRemove(
        at url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let target = url.standardizedFileURL
        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
        guard needsCoordination else {
            try fileManager.removeItem(at: target)
            return
        }

        var coordinationError: NSError?
        var removeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forDeleting],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                if fileManager.fileExists(atPath: coordinatedURL.path) {
                    try fileManager.removeItem(at: coordinatedURL)
                }
            } catch {
                removeError = error
            }
        }

        if let removeError {
            throw removeError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    /// Outcome of an exclusive (`O_CREAT | O_EXCL`) file creation.
    public enum ExclusiveCreateOutcome: Equatable, Sendable {
        case created
        case collision
        case failed
    }

    /// Exclusively creates a file without overwriting existing files or evicted
    /// cloud placeholders. When the destination is cloud-backed (or
    /// `forceCoordination` is true), creation and failure cleanup run inside
    /// `NSFileCoordinator`.
    public static func coordinatedCreateExclusive(
        at url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default,
        body: (FileHandle, URL) throws -> Void
    ) throws -> ExclusiveCreateOutcome {
        let target = url.standardizedFileURL
        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
        guard needsCoordination else {
            return try createExclusivePOSIX(at: target, fileManager: fileManager, body: body)
        }

        var coordinationError: NSError?
        var bodyError: Error?
        var outcome: ExclusiveCreateOutcome = .failed
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                outcome = try createExclusivePOSIX(
                    at: coordinatedURL,
                    fileManager: fileManager,
                    body: body
                )
            } catch {
                bodyError = error
            }
        }

        if let bodyError {
            throw bodyError
        }
        if let coordinationError {
            throw coordinationError
        }
        return outcome
    }

    /// Returns true if `url` exists on disk, is a symlink (including dangling),
    /// or has an evicted iCloud `.icloud` placeholder / dataless stub.
    public static func hasExistingItemOrPlaceholder(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        let target = url.standardizedFileURL
        return fileManager.fileExists(atPath: target.path)
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager)
            || LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager)
    }

    /// Returns true if `lhs` and `rhs` refer to the exact same non-symlink
    /// filesystem entry (`st_dev` and `st_ino` match via `lstat`).
    public static func isSameFilesystemEntry(_ lhs: URL, _ rhs: URL) -> Bool {
        let lhsPath = lhs.standardizedFileURL.path
        let rhsPath = rhs.standardizedFileURL.path
        var lhsStat = Darwin.stat()
        var rhsStat = Darwin.stat()
        guard lhsPath.withCString({ Darwin.lstat($0, &lhsStat) }) == 0,
              rhsPath.withCString({ Darwin.lstat($0, &rhsStat) }) == 0 else {
            return false
        }
        guard (lhsStat.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK),
              (rhsStat.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else {
            return false
        }
        return lhsStat.st_dev == rhsStat.st_dev && lhsStat.st_ino == rhsStat.st_ino
    }

    /// Returns true when `destinationURL` is a case-only rename of `sourceURL`
    /// in the same parent directory and resolves to the same filesystem entry.
    public static func isCaseOnlyRename(
        from sourceURL: URL,
        to destinationURL: URL
    ) -> Bool {
        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL
        guard source.path != destination.path,
              source.deletingLastPathComponent().path == destination.deletingLastPathComponent().path,
              source.lastPathComponent.caseInsensitiveCompare(destination.lastPathComponent) == .orderedSame else {
            return false
        }
        return isSameFilesystemEntry(source, destination)
    }

    /// Returns true if `destinationURL` is occupied by a conflicting item,
    /// symlink, or evicted iCloud placeholder, while allowing case-only renames
    /// of `sourceURL` to the same filesystem entry on case-insensitive volumes.
    public static func hasConflictingItemOrPlaceholder(
        at destinationURL: URL,
        replacing sourceURL: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        let destination = destinationURL.standardizedFileURL
        if LeafspanPathSecurity.isSymbolicLink(at: destination, fileManager: fileManager) {
            return true
        }
        if !fileManager.fileExists(atPath: destination.path) {
            return LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager)
        }
        return !isCaseOnlyRename(from: sourceURL, to: destination)
    }

    /// Exclusively writes `data` to a unique filename in `directory` without
    /// overwriting existing files, evicted iCloud placeholders, or symlinks.
    public static func writeUniqueExclusive(
        _ data: Data,
        directory: URL,
        baseName: String,
        pathExtension: String = "md",
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        maxAttempts: Int = 10_000,
        fileManager: FileManager = .default
    ) throws -> URL {
        var safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(baseName, fallback: "Untitled")
        safeBase = safeBase.replacingOccurrences(of: "\\", with: "-")
        while safeBase.hasPrefix(".") {
            safeBase.removeFirst()
        }
        if safeBase.isEmpty || safeBase == "." || safeBase == ".." {
            safeBase = "Untitled"
        }
        let cleanExt = pathExtension.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let parent = directory.standardizedFileURL
        if !fileManager.fileExists(atPath: parent.path) {
            try coordinatedCreateDirectory(
                at: parent,
                withIntermediateDirectories: true,
                filePresenter: filePresenter,
                forceCoordination: forceCoordination,
                fileManager: fileManager
            )
        }
        let limit = max(1, maxAttempts)
        for attempt in 1...limit {
            let stem = attempt == 1 ? safeBase : "\(safeBase) \(attempt)"
            let filename = cleanExt.isEmpty ? stem : "\(stem).\(cleanExt)"
            let candidate = parent.appendingPathComponent(filename, isDirectory: false)
            if hasExistingItemOrPlaceholder(at: candidate, fileManager: fileManager) {
                continue
            }
            let outcome = try coordinatedCreateExclusive(
                at: candidate,
                filePresenter: filePresenter,
                forceCoordination: forceCoordination,
                fileManager: fileManager
            ) { handle, _ in
                try handle.write(contentsOf: data)
            }
            switch outcome {
            case .created:
                return candidate
            case .collision:
                continue
            case .failed:
                throw CocoaError(.fileWriteUnknown)
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private static func createExclusivePOSIX(
        at destination: URL,
        fileManager: FileManager,
        body: (FileHandle, URL) throws -> Void
    ) throws -> ExclusiveCreateOutcome {
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager) {
            return .collision
        }
        let descriptor = destination.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
        }
        if descriptor < 0 {
            return errno == EEXIST ? .collision : .failed
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try body(handle, destination)
            try handle.close()
            return .created
        } catch {
            try? handle.close()
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    @discardableResult
    public static func coordinatedTrash(
        at url: URL,
        filePresenter: NSFilePresenter? = nil,
        forceCoordination: Bool = false,
        fileManager: FileManager = .default
    ) throws -> URL? {
        let target = url.standardizedFileURL
        let needsCoordination = forceCoordination
            || LeafspanCloudFileInspector.isCloudBackedURL(target, fileManager: fileManager)
        guard needsCoordination else {
            var resulting: NSURL?
            try fileManager.trashItem(at: target, resultingItemURL: &resulting)
            return resulting as URL?
        }

        var coordinationError: NSError?
        var trashError: Error?
        var resultingURL: URL?
        let coordinator = NSFileCoordinator(filePresenter: filePresenter)
        coordinator.coordinate(
            writingItemAt: target,
            options: [.forDeleting],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                if fileManager.fileExists(atPath: coordinatedURL.path) {
                    var resulting: NSURL?
                    try fileManager.trashItem(at: coordinatedURL, resultingItemURL: &resulting)
                    resultingURL = resulting as URL?
                }
            } catch {
                trashError = error
            }
        }

        if let trashError {
            throw trashError
        }
        if let coordinationError {
            throw coordinationError
        }
        return resultingURL
    }
}

/// Typed notifications emitted by `LeafspanDocumentFilePresenter` when an open
/// file is modified, moved, deleted, or enters a conflict state externally.
public enum LeafspanPresentedFileEvent: Equatable, Sendable {
    case didChange(URL)
    case didMove(from: URL, to: URL)
    case willDelete(URL)
    case didGainConflictVersion(URL)
    case didLoseConflictVersion(URL)
    case didResolveConflictVersion(URL)
}

/// Reusable `NSFilePresenter` for active document sessions on macOS and iPadOS.
/// Pass the active presenter to `LeafspanCoordinatedFileIO` to avoid self-write
/// notification loops while receiving remote File Provider / iCloud edits.
public final class LeafspanDocumentFilePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    private let lock = NSLock()
    private var currentURL: URL
    private var isRegistered = false
    private let onEvent: @Sendable (LeafspanPresentedFileEvent) -> Void
    private let queue: OperationQueue

    public var presentedItemURL: URL? {
        lock.withLock { currentURL }
    }

    public var presentedItemOperationQueue: OperationQueue {
        queue
    }

    public init(
        url: URL,
        onEvent: @escaping @Sendable (LeafspanPresentedFileEvent) -> Void
    ) {
        self.currentURL = url.standardizedFileURL
        self.onEvent = onEvent
        let opQueue = OperationQueue()
        opQueue.name = "com.moretea.leafspan.file-presenter"
        opQueue.maxConcurrentOperationCount = 1
        opQueue.qualityOfService = .utility
        self.queue = opQueue
        super.init()
    }

    deinit {
        stop()
    }

    public func start() {
        let shouldAdd = lock.withLock { () -> Bool in
            guard !isRegistered else { return false }
            isRegistered = true
            return true
        }
        if shouldAdd {
            NSFileCoordinator.addFilePresenter(self)
        }
    }

    public func stop() {
        let shouldRemove = lock.withLock { () -> Bool in
            guard isRegistered else { return false }
            isRegistered = false
            return true
        }
        if shouldRemove {
            NSFileCoordinator.removeFilePresenter(self)
        }
    }

    public func presentedItemDidChange() {
        let url = lock.withLock { currentURL }
        onEvent(.didChange(url))
    }

    public func presentedItemDidMove(to newURL: URL) {
        let normalized = newURL.standardizedFileURL
        let previous = lock.withLock { () -> URL in
            let old = currentURL
            currentURL = normalized
            return old
        }
        onEvent(.didMove(from: previous, to: normalized))
    }

    public func accommodatePresentedItemDeletion(
        completionHandler: @escaping (Error?) -> Void
    ) {
        let url = lock.withLock { currentURL }
        onEvent(.willDelete(url))
        completionHandler(nil)
    }

    public func presentedItemDidGain(_ version: NSFileVersion) {
        guard version.isConflict else { return }
        let url = lock.withLock { currentURL }
        onEvent(.didGainConflictVersion(url))
    }

    public func presentedItemDidLose(_ version: NSFileVersion) {
        guard version.isConflict else { return }
        let url = lock.withLock { currentURL }
        onEvent(.didLoseConflictVersion(url))
    }

    public func presentedItemDidResolveConflict(_ version: NSFileVersion) {
        let url = lock.withLock { currentURL }
        onEvent(.didResolveConflictVersion(url))
    }
}
