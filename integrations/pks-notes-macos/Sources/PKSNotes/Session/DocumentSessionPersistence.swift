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
    static func flush(_ session: DocumentSession) async -> FlushResult {
        while session.isDirty {
            guard let fileURL = session.fileURL else { return .unavailable }
            let url = fileURL.standardizedFileURL

            // Never recreate a note that was moved to Trash or removed outside
            // Leafspan while a secondary pane was still mounted.
            guard FileManager.default.fileExists(atPath: url.path) else {
                return .unavailable
            }

            let snapshot = session.draft
            let lineEnding = session.lineEnding
            let revision = session.revision
            if let error = await writeSnapshot(snapshot, lineEnding: lineEnding, to: url) {
                return .failed(error)
            }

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
        lineEnding: LeafspanLineEnding = .lf,
        to url: URL
    ) async -> String? {
        let diskText = LeafspanLineEnding.apply(lineEnding, to: snapshot)
        return await Task.detached(priority: .utility) {
            do {
                try LeafspanCoordinatedFileIO.coordinatedWrite(Data(diskText.utf8), to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
    }
}
