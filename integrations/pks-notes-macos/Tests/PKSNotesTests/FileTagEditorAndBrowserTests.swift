import Foundation
import LeafspanShared
import os
import XCTest
@testable import PKSNotes

@MainActor
final class FileTagEditorAndBrowserTests: XCTestCase {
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
            .appendingPathComponent("Leafspan-TagEditor-\(UUID().uuidString)", isDirectory: true)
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
        XCTFail("Timed out waiting for note: \(target.path)")
    }

    func testPrimaryOpenNoteSyncsAfterTagSaveWithoutStaleOverwrite() async throws {
        try await withIsolatedWorkspace { root, model in
            let noteURL = root.appendingPathComponent("PrimaryNote.md")
            try Data("# Primary Note\n\nBody text\n".utf8).write(to: noteURL)
            model.refresh()
            model.openFile(noteURL)
            await waitForSelectedNote(model, noteURL)

            // Dirty unsaved edits must be flushed before reading/saving tags.
            model.draft = "# Primary Note\n\nEdited paragraph\n"
            XCTAssertTrue(model.isDirty)

            let prepareError = await FileTagEditorSessionCoordinator.prepareForTagEdit(
                at: noteURL,
                model: model,
                language: .english
            )
            XCTAssertNil(prepareError)
            XCTAssertFalse(model.isDirty)

            let didReceiveSaveNotification = OSAllocatedUnfairLock(initialState: false)
            let observer = NotificationCenter.default.addObserver(
                forName: .leafspanMacMarkdownDidSave,
                object: nil,
                queue: nil
            ) { note in
                if (note.object as? URL)?.standardizedFileURL == noteURL.standardizedFileURL {
                    didReceiveSaveNotification.withLock { $0 = true }
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            _ = try LeafspanFrontmatterTagEditor.saveTags(["study", "leafspan"], to: noteURL)
            await FileTagEditorSessionCoordinator.syncAfterTagSave(at: noteURL, model: model)

            for _ in 0..<200 where model.loadingNote || !model.draft.contains("tags:") {
                try await Task.sleep(for: .milliseconds(15))
            }

            XCTAssertTrue(didReceiveSaveNotification.withLock { $0 })
            XCTAssertFalse(model.isDirty)
            XCTAssertTrue(model.draft.contains("tags: [study, leafspan]"))
            XCTAssertTrue(model.draft.contains("Edited paragraph"))
            XCTAssertEqual(model.baseline, model.draft)

            // Follow-up edit + save must preserve the newly added frontmatter tags.
            model.draft += "\nFollow-up line\n"
            let saved = await model.saveAsync()
            XCTAssertTrue(saved)
            let onDisk = try String(contentsOf: noteURL, encoding: .utf8)
            XCTAssertTrue(onDisk.contains("tags: [study, leafspan]"))
            XCTAssertTrue(onDisk.contains("Edited paragraph"))
            XCTAssertTrue(onDisk.contains("Follow-up line"))
        }
    }

    func testSecondarySplitPaneNoteFlushesBeforeTagEditAndReloadsAfterSave() async throws {
        try await withIsolatedWorkspace { root, model in
            let noteURL = root.appendingPathComponent("SecondaryNote.md")
            try Data("# Secondary\n\nInitial\n".utf8).write(to: noteURL)

            let session = DocumentSession(fileURL: noteURL, draft: "# Secondary\n\nInitial\n")
            let ownerKey = ObjectIdentifier(self)
            model.registerSecondarySession(session, for: ownerKey)
            defer { model.registerSecondarySession(nil, for: ownerKey) }

            session.updateDraft("# Secondary\n\nUpdated in split pane\n")
            XCTAssertTrue(session.isDirty)

            let prepareError = await FileTagEditorSessionCoordinator.prepareForTagEdit(
                at: noteURL,
                model: model,
                language: .japanese
            )
            XCTAssertNil(prepareError)
            XCTAssertFalse(session.isDirty)

            _ = try LeafspanFrontmatterTagEditor.saveTags(["japanese-tag"], to: noteURL)
            await FileTagEditorSessionCoordinator.syncAfterTagSave(at: noteURL, model: model)

            XCTAssertFalse(session.isDirty)
            XCTAssertTrue(session.draft.contains("tags: [japanese-tag]"))
            XCTAssertTrue(session.draft.contains("Updated in split pane"))
            XCTAssertEqual(session.baseline, session.draft)
        }
    }

    func testSyncAfterTagSaveNeverClobbersActiveDirtyDraft() async throws {
        try await withIsolatedWorkspace { root, model in
            let noteURL = root.appendingPathComponent("DirtyGuard.md")
            try Data("# Guard\n\nOriginal\n".utf8).write(to: noteURL)
            model.openFile(noteURL)
            await waitForSelectedNote(model, noteURL)

            model.draft = "# Guard\n\nUnsaved user edit\n"
            XCTAssertTrue(model.isDirty)

            _ = try LeafspanFrontmatterTagEditor.saveTags(["external"], to: noteURL)
            await FileTagEditorSessionCoordinator.syncAfterTagSave(at: noteURL, model: model)
            try await Task.sleep(for: .milliseconds(50))

            XCTAssertTrue(model.isDirty)
            XCTAssertEqual(model.draft, "# Guard\n\nUnsaved user edit\n")
        }
    }

    func testSplitDraftTagInputSupportsEnglishChineseAndJapaneseCommas() {
        let parsed = FileTagEditorSheet.splitDraftTagInput("alpha, beta，gamma、delta")
        XCTAssertEqual(parsed, ["alpha", " beta", "gamma", "delta"])
        XCTAssertEqual(
            LeafspanFrontmatterTagEditor.normalizedTags(parsed),
            ["alpha", "beta", "gamma", "delta"]
        )
    }

    func testTagEditorAndBrowserLocalizationAcrossEnglishChineseAndJapanese() {
        XCTAssertEqual(FileTagEditorWindowPresenter.menuTitle(for: .english), "Manage Tags…")
        XCTAssertEqual(FileTagEditorWindowPresenter.menuTitle(for: .simplifiedChinese), "管理标签…")
        XCTAssertEqual(FileTagEditorWindowPresenter.menuTitle(for: .japanese), "タグを管理…")

        XCTAssertEqual(FileTagEditorWindowPresenter.windowTitle(for: .english), "Manage Tags")
        XCTAssertEqual(FileTagEditorWindowPresenter.windowTitle(for: .simplifiedChinese), "管理标签")
        XCTAssertEqual(FileTagEditorWindowPresenter.windowTitle(for: .japanese), "タグを管理")

        XCTAssertNotEqual(
            FileTagEditorSessionCoordinator.saveRequiredMessage(for: .japanese),
            FileTagEditorSessionCoordinator.saveRequiredMessage(for: .english)
        )

        XCTAssertEqual(SidebarTagsBrowserView.matchCountLabel(3, for: .english), "3")
        XCTAssertEqual(SidebarTagsBrowserView.matchCountLabel(3, for: .simplifiedChinese), "3 篇")
        XCTAssertEqual(SidebarTagsBrowserView.matchCountLabel(3, for: .japanese), "3 件")

        XCTAssertEqual(SidebarTagsBrowserView.keysSummaryLabel(["status", "topic"], for: .japanese), "キー: status, topic")
        XCTAssertNotEqual(SidebarTagsBrowserView.scanningLabel(for: .japanese), SidebarTagsBrowserView.scanningLabel(for: .english))
        XCTAssertNotEqual(SidebarTagsBrowserView.filterPlaceholder(for: .japanese), SidebarTagsBrowserView.filterPlaceholder(for: .english))
        XCTAssertNotEqual(SidebarTagsBrowserView.emptyStateTitle(for: .japanese), SidebarTagsBrowserView.emptyStateTitle(for: .english))
        XCTAssertNotEqual(SidebarTagsBrowserView.emptyStateHint(for: .japanese), SidebarTagsBrowserView.emptyStateHint(for: .english))
    }

    func testSidebarTagsBrowserProtectedPathFilteringAndMutationParity() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanMacTagsPrivacyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        try "Body #shared #publicOnly".write(to: publicURL, atomically: true, encoding: .utf8)
        try "Body #shared #secretOnly".write(to: secretURL, atomically: true, encoding: .utf8)

        let protectedPaths: Set<String> = [secretURL.standardizedFileURL.path]
        XCTAssertTrue(SidebarTagsBrowserView.shouldIncludeFile(publicURL, protectedFilePaths: protectedPaths))
        XCTAssertFalse(SidebarTagsBrowserView.shouldIncludeFile(secretURL, protectedFilePaths: protectedPaths))

        let index = LeafspanTagIndex.build(root: root) { url in
            SidebarTagsBrowserView.shouldIncludeFile(url, protectedFilePaths: protectedPaths)
        }
        XCTAssertEqual(index.paths(matchingTag: "secretOnly"), [])
        XCTAssertEqual(index.paths(matchingTag: "shared").count, 1)

        let report = LeafspanVaultTagMutator.apply(
            .rename(from: "shared", to: "renamed", includeChildren: false),
            in: root,
            candidatePaths: [publicURL.path, secretURL.path]
        ) { url in
            SidebarTagsBrowserView.shouldIncludeFile(url, protectedFilePaths: protectedPaths)
        }
        XCTAssertEqual(report.updatedPaths.count, 1)
        XCTAssertTrue(try String(contentsOf: publicURL, encoding: .utf8).contains("#renamed"))
        XCTAssertTrue(try String(contentsOf: secretURL, encoding: .utf8).contains("#shared"))
    }
}
