import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceItemTransferCoordinatorTests: XCTestCase {
    private func withIsolatedWorkspace(
        _ body: (URL, NotesModel) async throws -> Void
    ) async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "PKSNotesWorkspace",
            "PKSNotesWorkspaceBookmark",
            "PKSNotesLastOpenedMarkdown"
        ]
        let prior = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        for key in keys { defaults.removeObject(forKey: key) }
        defer {
            for (key, value) in prior {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Transfer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        for _ in 0..<400 where model.loadingFiles || model.indexingFiles {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await body(root, model)
    }

    private func waitForSelectedNote(_ model: NotesModel, _ url: URL) async {
        let target = url.standardizedFileURL
        for _ in 0..<200 {
            if model.selected?.standardizedFileURL == target && !model.loadingNote {
                return
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for note to open: \(target.path)")
    }

    func testRenameRejectsInvalidNamesAndPreservesNote() async throws {
        try await withIsolatedWorkspace { root, model in
            let note = root.appendingPathComponent("Alpha.md")
            try "# Alpha".write(to: note, atomically: true, encoding: .utf8)

            for badName in ["", "   ", ".", "..", ".hidden", "sub/name", "sub\\name", "a:b"] {
                let result = await model.renameItem(note, to: badName)
                XCTAssertNil(result)
                XCTAssertEqual(
                    model.message,
                    AppLanguage.current.text("Enter a filename without slashes or special path characters.")
                )
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        }
    }

    func testMoveSameParentIsNoOpAndRejectsSelfContainment() async throws {
        try await withIsolatedWorkspace { root, model in
            let parent = root.appendingPathComponent("Projects", isDirectory: true)
            let nested = parent.appendingPathComponent("Nested", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

            let note = parent.appendingPathComponent("Spec.md")
            try "# Spec".write(to: note, atomically: true, encoding: .utf8)

            let noOp = await model.moveItem(note, to: parent)
            XCTAssertEqual(noOp?.standardizedFileURL, note.standardizedFileURL)
            XCTAssertNil(model.message)

            let selfMove = await model.moveItem(parent, to: nested)
            XCTAssertNil(selfMove)
            XCTAssertEqual(
                model.message,
                AppLanguage.current.text("A folder cannot be moved inside itself.")
            )
        }
    }

    func testCopyRejectsSameFolderAndSelfContainmentAndRepairsLinks() async throws {
        try await withIsolatedWorkspace { root, model in
            let sourceFolder = root.appendingPathComponent("Guides", isDirectory: true)
            let nested = sourceFolder.appendingPathComponent("Nested", isDirectory: true)
            let archive = root.appendingPathComponent("Archive", isDirectory: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)

            let shared = root.appendingPathComponent("Shared.md")
            let note = sourceFolder.appendingPathComponent("Intro.md")
            try "# Shared".write(to: shared, atomically: true, encoding: .utf8)
            try "# Intro\nSee [Shared](../Shared.md)".write(to: note, atomically: true, encoding: .utf8)

            let sameFolderCopy = await model.copyItem(note, to: sourceFolder)
            XCTAssertNil(sameFolderCopy)
            XCTAssertEqual(
                model.message,
                AppLanguage.current.text("The destination already contains an item with this name.")
            )

            let selfCopy = await model.copyItem(sourceFolder, to: nested)
            XCTAssertNil(selfCopy)
            XCTAssertEqual(
                model.message,
                AppLanguage.current.text("A folder cannot be copied inside itself.")
            )

            let copied = await model.copyItem(note, to: archive)
            let expectedCopy = archive.appendingPathComponent("Intro.md").standardizedFileURL
            XCTAssertEqual(copied?.standardizedFileURL, expectedCopy)
            XCTAssertEqual(
                try String(contentsOf: expectedCopy, encoding: .utf8),
                "# Intro\nSee [Shared](/Shared)"
            )
            XCTAssertEqual(
                try String(contentsOf: note, encoding: .utf8),
                "# Intro\nSee [Shared](../Shared.md)"
            )
        }
    }

    func testRenameRebasesOpenNoteAndMoveRespectsInFlightOperationGuard() async throws {
        try await withIsolatedWorkspace { root, model in
            let folderA = root.appendingPathComponent("A", isDirectory: true)
            let folderB = root.appendingPathComponent("B", isDirectory: true)
            try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

            let note = folderA.appendingPathComponent("Draft.md")
            try "# Draft".write(to: note, atomically: true, encoding: .utf8)
            model.openNote(note)
            await waitForSelectedNote(model, note)

            let renamed = await model.renameItem(note, to: "Final")
            let expectedRenamed = folderA.appendingPathComponent("Final.md").standardizedFileURL
            XCTAssertEqual(renamed?.standardizedFileURL, expectedRenamed)
            await waitForSelectedNote(model, expectedRenamed)

            model.setShortNoteOperationInProgress(expectedRenamed)
            defer { model.setShortNoteOperationInProgress(nil) }

            let blockedMove = await model.moveItem(expectedRenamed, to: folderB)
            XCTAssertNil(blockedMove)
            XCTAssertEqual(
                model.message,
                AppLanguage.current.text("Another file operation is still in progress.")
            )

            let blockedCopy = await model.copyItem(expectedRenamed, to: folderB)
            XCTAssertNil(blockedCopy)
            XCTAssertEqual(
                model.message,
                AppLanguage.current.text("Another file operation is still in progress.")
            )
        }
    }
}
