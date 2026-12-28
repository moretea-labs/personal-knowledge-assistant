import Foundation
import LeafspanShared

/// Serialized persistence boundary for a secondary Markdown document session.
///
/// The DocumentSession remains the in-memory authority while mounted. Disk writes
/// happen off the main actor, and a save is acknowledged only when both the file
/// path and session revision are unchanged after the write completes.
enum DocumentSessionPersistence {
    enum FlushResult: Equatable, Sendable {
        case saved
        case unavailable
        case failed(String)

        var succeeded: Bool {
            if case .saved = self { return true }
            return false
        }
    }

    @MainActor
    static func openSession(
        at targetURL: URL,
        readingMode: ReadingMode
    ) async -> Result<DocumentSession, Error> {
        let normalizedURL = targetURL.standardizedFileURL
        let loaded: Result<LeafspanDecodedText, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(normalizedURL, timeout: .seconds(30))
                let result = try await WorkspaceFiles.readDecodedForOpening(normalizedURL)
                return .success(result.decoded)
            } catch {
                return .failure(error)
            }
        }.value

        return loaded.map { decoded in
            DocumentSession(
                fileURL: normalizedURL,
                draft: decoded.textNormalizedLF,
                textEncoding: decoded.encoding,
                lineEnding: decoded.originalLineEnding,
                readingMode: readingMode
            )
        }
    }

    private struct WriteSnapshot {
        let url: URL
        let snapshot: String
        let textEncoding: LeafspanTextEncodingKind
        let lineEnding: LeafspanLineEnding
        let revision: UInt64
    }

    @MainActor
    private static func prepareWriteSnapshot(for session: DocumentSession) -> WriteSnapshot? {
        guard let fileURL = session.fileURL else { return nil }
        let url = fileURL.standardizedFileURL

        // Never recreate a note that was moved to Trash or removed outside
        // Leafspan while a secondary pane was still mounted.
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        return WriteSnapshot(
            url: url,
            snapshot: session.draft,
            textEncoding: session.textEncoding,
            lineEnding: session.lineEnding,
            revision: session.revision
        )
    }

    @MainActor
    static func flush(_ session: DocumentSession) async -> FlushResult {
        var lastSavedURL: URL?
        defer {
            if let lastSavedURL {
                NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: lastSavedURL)
            }
        }
        while session.isDirty {
            guard let target = prepareWriteSnapshot(for: session) else {
                return .unavailable
            }
            if let error = await writeSnapshot(
                target.snapshot,
                textEncoding: target.textEncoding,
                lineEnding: target.lineEnding,
                to: target.url
            ) {
                return .failed(error)
            }
            lastSavedURL = target.url

            guard session.fileURL?.standardizedFileURL == target.url,
                  session.revision == target.revision else {
                // A newer edit/path won the race. The completed write is valid for
                // its snapshot; loop to persist the current session state.
                continue
            }
            session.markSaved()
        }
        return .saved
    }

    /// Synchronous coordinated flush used by macOS window-close and app-termination
    /// AppKit callbacks that require an immediate Bool/TerminateReply decision.
    @MainActor
    static func flushSync(_ session: DocumentSession) -> FlushResult {
        var lastSavedURL: URL?
        defer {
            if let lastSavedURL {
                NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: lastSavedURL)
            }
        }
        while session.isDirty {
            guard let target = prepareWriteSnapshot(for: session) else {
                return .unavailable
            }
            let payload = LeafspanTextEncodingPolicy.encode(
                target.snapshot,
                preservingLineEnding: target.lineEnding,
                encoding: target.textEncoding
            )
            do {
                try LeafspanCoordinatedFileIO.coordinatedWrite(payload, to: target.url)
            } catch {
                return .failed(error.localizedDescription)
            }
            lastSavedURL = target.url
            session.markSaved()
        }
        return .saved
    }

    static func writeSnapshot(
        _ snapshot: String,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf,
        to url: URL
    ) async -> String? {
        let payload = LeafspanTextEncodingPolicy.encode(
            snapshot,
            preservingLineEnding: lineEnding,
            encoding: textEncoding
        )
        return await Task.detached(priority: .utility) {
            do {
                try LeafspanCoordinatedFileIO.coordinatedWrite(payload, to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
    }
}
