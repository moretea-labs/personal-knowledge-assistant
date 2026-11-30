import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceExternalDirectoryDeletionTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The workspace tree did not reconcile the external directory change.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), message)
    }

    func testReexpandingLoadedFolderRemovesExternallyDeletedEmptyDirectory() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-External-Directory-Deletion-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true).resolvingSymlinksInPath()
        let projects = root.appendingPathComponent("Projects", isDirectory: true)
        let beta = projects.appendingPathComponent("Beta", isDirectory: true)
        let sentinel = beta.appendingPathComponent("Meeting.md")
        try FileManager.default.createDirectory(at: beta, withIntermediateDirectories: true)
        try "# Temporary directory sentinel\n".write(to: sentinel, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: base) }

        let defaults = UserDefaults.standard
        let previousWorkspace = defaults.object(forKey: "PKSNotesWorkspace")
        let previousBookmark = defaults.object(forKey: "PKSNotesWorkspaceBookmark")
        let previousLastOpened = defaults.object(forKey: "PKSNotesLastOpenedMarkdown")
        defer {
            if let previousWorkspace { defaults.set(previousWorkspace, forKey: "PKSNotesWorkspace") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspace") }
            if let previousBookmark { defaults.set(previousBookmark, forKey: "PKSNotesWorkspaceBookmark") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark") }
            if let previousLastOpened { defaults.set(previousLastOpened, forKey: "PKSNotesLastOpenedMarkdown") }
            else { defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown") }
        }

        defaults.set(root.path, forKey: "PKSNotesWorkspace")
        defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark")
        defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown")

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        try await awaitCondition { !model.loadingFiles }

        model.loadExpandedFolder(projects)
        try await awaitCondition(message: "The Projects folder did not load its initial child.") {
            model.files.first(where: { $0.url.standardizedFileURL == projects.standardizedFileURL })?
                .children?.contains(where: { $0.url.standardizedFileURL == beta.standardizedFileURL }) == true
        }

        try FileManager.default.removeItem(at: sentinel)
        try FileManager.default.removeItem(at: beta)
        XCTAssertFalse(FileManager.default.fileExists(atPath: beta.path))

        // Simulate collapsing and re-expanding the already materialized parent.
        // The disclosure must re-read the directory even if the FSEvents hint was lost.
        model.loadExpandedFolder(projects)
        try await awaitCondition(timeout: .seconds(3), message: "Re-expanding Projects left the deleted Beta directory in the tree.") {
            guard let children = model.files.first(where: {
                $0.url.standardizedFileURL == projects.standardizedFileURL
            })?.children else { return false }
            return !children.contains(where: { $0.url.standardizedFileURL == beta.standardizedFileURL })
        }
    }
}
