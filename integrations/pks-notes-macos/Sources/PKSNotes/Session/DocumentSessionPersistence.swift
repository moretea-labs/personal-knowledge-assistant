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

    @MainActor
    static func flush(_ session: DocumentSession) async -> FlushResult {
        var lastSavedURL: URL?
        defer {
            if let lastSavedURL {
                NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: lastSavedURL)
            }
        }
        while session.isDirty {
            guard let fileURL = session.fileURL else { return .unavailable }
            let url = fileURL.standardizedFileURL

            // Never recreate a note that was moved to Trash or removed outside
            // Leafspan while a secondary pane was still mounted.
            guard FileManager.default.fileExists(atPath: url.path) else {
                return .unavailable
            }

            let snapshot = session.draft
            let textEncoding = session.textEncoding
            let lineEnding = session.lineEnding
            let revision = session.revision
            if let error = await writeSnapshot(
                snapshot,
                textEncoding: textEncoding,
                lineEnding: lineEnding,
                to: url
            ) {
                return .failed(error)
            }
            lastSavedURL = url

            guard session.fileURL?.standardizedFileURL == url,
                  session.revision == revision else {
                // A newer edit/path won the race. The completed write is valid for
                // its snapshot; loop to persist the current session state.
                continue
            }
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
