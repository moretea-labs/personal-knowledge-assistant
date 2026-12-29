import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

@MainActor
final class VersionHistorySheetModelTests: XCTestCase {
    private var root: URL!
    private var otherRoot: URL!
    private var store: AnonymousDraftStore!
    private var model: NotesModel!
    private var savedDefaults: [String: Any] = [:]
    private let keys = [
        "PKSNotesWorkspace",
        "PKSNotesWorkspaceBookmark",
        "PKSNotesLastOpenedMarkdown",
        "LeafspanActiveAnonymousDraftID",
        "LeafspanAnonymousDraftFolders",
        "LeafspanAnonymousDraftWorkspaces",
    ]

    override func setUp() async throws {
        let defaults = UserDefaults.standard
        for key in keys {
            savedDefaults[key] = defaults.object(forKey: key)
            defaults.removeObject(forKey: key)
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        root = base.appendingPathComponent("MainWorkspace")
        otherRoot = base.appendingPathComponent("OtherWorkspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherRoot, withIntermediateDirectories: true)
        store = AnonymousDraftStore(directory: base.appendingPathComponent("DraftStore"))
        model = NotesModel(anonymousDraftStore: store)
        XCTAssertTrue(model.openWorkspace(root))
    }

    override func tearDown() async throws {
        _ = model.confirmLeavingNote()
        model = nil
        if let base = root?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: base)
        }
        for key in keys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private func writeNote(_ name: String, content: String, in workspace: URL? = nil) throws -> URL {
        let dir = workspace ?? root!
        let url = dir.appendingPathComponent("\(name).md")
        try Data(content.utf8).write(to: url)
        return url
    }

    func testReloadVersionsLoadsNewestFirstAndComputesDiff() async throws {
        let noteURL = try writeNote("HistoryNote", content: "v2 current")
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_120)
        try Data("v1 initial".utf8).write(to: noteURL)
        let s1 = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: noteURL,
            workspaceRoot: root,
            label: "Manual Snapshot",
            force: true,
            now: t1
        )
        try Data("v2 current".utf8).write(to: noteURL)
        let s2 = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: noteURL,
            workspaceRoot: root,
            label: "Manual Snapshot",
            force: true,
            now: t2
        )
        XCTAssertNotNil(s1)
        XCTAssertNotNil(s2)

        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english
        )
        await sheetModel.performReloadVersions()

        XCTAssertFalse(sheetModel.isLoading)
        XCTAssertEqual(sheetModel.versions.count, 2)
        XCTAssertEqual(sheetModel.versions.first?.id, s2?.id)
        XCTAssertEqual(sheetModel.selectedID, s2?.id)

        sheetModel.selectedID = s1?.id
        sheetModel.loadSelectedDiff()
        for _ in 0..<40 where sheetModel.diffResult == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        if case .text(let lines) = sheetModel.diffResult {
            XCTAssertTrue(lines.contains(where: { $0.kind == .added || $0.kind == .removed }))
        } else {
            XCTFail("Expected text diff for snapshot")
        }
    }

    func testConcurrentMutationsAndReloadAreBlockedWhileSavingSnapshot() async throws {
        let noteURL = try writeNote("GateNote", content: "v1")
        let existing = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot",
                force: true
            )
        )
        try Data("v2 edited".utf8).write(to: noteURL)

        var gateContinuation: CheckedContinuation<Bool, Never>?
        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english,
            onPrepareForMutation: {
                await withCheckedContinuation { continuation in
                    gateContinuation = continuation
                }
            }
        )
        await sheetModel.performReloadVersions()

        let saveTask = Task { @MainActor in
            await sheetModel.performSaveManualSnapshot()
        }
        for _ in 0..<40 where gateContinuation == nil {
            await Task.yield()
        }
        XCTAssertNotNil(gateContinuation)
        XCTAssertTrue(sheetModel.isMutating)
        XCTAssertTrue(sheetModel.isSavingSnapshot)

        let secondSave = await sheetModel.performSaveManualSnapshot()
        let concurrentDelete = await sheetModel.performDeleteSnapshot(existing)
        let concurrentRestore = await sheetModel.performRestore(existing)
        let concurrentCopy = await sheetModel.performSaveAsCopy(
            existing,
            to: root.appendingPathComponent("BlockedCopy.md")
        )
        await sheetModel.performReloadVersions()

        XCTAssertFalse(secondSave)
        XCTAssertFalse(concurrentDelete)
        XCTAssertFalse(concurrentRestore)
        XCTAssertFalse(concurrentCopy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("BlockedCopy.md").path))

        gateContinuation?.resume(returning: true)
        let saved = await saveTask.value
        XCTAssertTrue(saved)
        XCTAssertFalse(sheetModel.isMutating)
        XCTAssertNil(sheetModel.errorMessage)
        XCTAssertEqual(sheetModel.versions.count, 2)
    }

    func testConcurrentDoubleDeleteSerializesCleanlyWithoutSnapshotNotFoundError() async throws {
        let noteURL = try writeNote("DeleteRace", content: "v1")
        let entry = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot",
                force: true
            )
        )
        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english
        )
        await sheetModel.performReloadVersions()

        async let firstDelete = sheetModel.performDeleteSnapshot(entry)
        async let secondDelete = sheetModel.performDeleteSnapshot(entry)
        let (firstResult, secondResult) = await (firstDelete, secondDelete)

        XCTAssertTrue(firstResult != secondResult, "Exactly one concurrent delete should execute while the second is blocked.")
        XCTAssertNil(sheetModel.errorMessage)
        XCTAssertTrue(sheetModel.versions.isEmpty)
        XCTAssertNil(sheetModel.selectedID)
    }

    func testDisposePreventsStaleStateUpdatesOrRestoreCallbacks() async throws {
        let noteURL = try writeNote("DisposeNote", content: "initial")
        let initial = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot",
                force: true
            )
        )
        try Data("modified".utf8).write(to: noteURL)

        var gateContinuation: CheckedContinuation<Bool, Never>?
        var restoredCallbackCount = 0
        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english,
            onPrepareForMutation: {
                await withCheckedContinuation { continuation in
                    gateContinuation = continuation
                }
            },
            onRestored: { _ in
                restoredCallbackCount += 1
            }
        )
        await sheetModel.performReloadVersions()

        let restoreTask = Task { @MainActor in
            await sheetModel.performRestore(initial)
        }
        for _ in 0..<40 where gateContinuation == nil {
            await Task.yield()
        }
        sheetModel.dispose()
        gateContinuation?.resume(returning: true)

        let restored = await restoreTask.value
        XCTAssertFalse(restored)
        XCTAssertEqual(restoredCallbackCount, 0)
        XCTAssertNil(sheetModel.errorMessage)
        XCTAssertNil(sheetModel.statusBanner)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "modified")
    }

    func testCoordinatorBlocksWorkspaceSwitchAndSyncsPrimaryAndSecondaryOnRestore() async throws {
        let noteURL = try writeNote("DualPaneNote", content: "v1 original")
        let v1Snapshot = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot",
                force: true
            )
        )

        model.openFile(noteURL)
        for _ in 0..<60 where model.selected?.standardizedFileURL != noteURL.standardizedFileURL {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(model.selected?.standardizedFileURL, noteURL.standardizedFileURL)
        model.draft = "v2 unsaved primary"
        XCTAssertTrue(model.isDirty)

        let secondary = DocumentSession(fileURL: noteURL, draft: "v1 original")
        let ownerKey = ObjectIdentifier(self)
        model.registerSecondarySession(secondary, for: ownerKey)
        defer { model.registerSecondarySession(nil, for: ownerKey) }

        let mismatchedPrepared = await MacVersionHistoryCoordinator.prepareForMutation(
            documentURL: noteURL,
            expectedRoot: otherRoot,
            model: model
        )
        XCTAssertFalse(mismatchedPrepared)

        let prepared = await MacVersionHistoryCoordinator.prepareForMutation(
            documentURL: noteURL,
            expectedRoot: root,
            model: model
        )
        XCTAssertTrue(prepared)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "v2 unsaved primary")

        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english,
            onPrepareForMutation: {
                await MacVersionHistoryCoordinator.prepareForMutation(
                    documentURL: noteURL,
                    expectedRoot: self.root,
                    model: self.model
                )
            },
            onRestored: { url in
                await MacVersionHistoryCoordinator.syncAfterRestore(
                    at: url,
                    expectedRoot: self.root,
                    model: self.model
                )
            }
        )
        await sheetModel.performReloadVersions()
        let restored = await sheetModel.performRestore(v1Snapshot)
        XCTAssertTrue(restored)

        for _ in 0..<60 where model.draft != "v1 original" {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(model.draft, "v1 original")
        XCTAssertEqual(secondary.draft, "v1 original")
        XCTAssertFalse(secondary.isDirty)
    }

    func testSaveAsCopyRejectsSymlinkAndTriggersOnSavedCopy() async throws {
        let noteURL = try writeNote("CopySource", content: "snapshot body")
        let entry = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(
                for: noteURL,
                workspaceRoot: root,
                label: "Manual Snapshot",
                force: true
            )
        )
        let realTarget = try writeNote("RealTarget", content: "do not overwrite")
        let symlinkURL = root.appendingPathComponent("SymlinkTarget.md")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: realTarget)

        var savedCopyURLs: [URL] = []
        let sheetModel = VersionHistorySheetModel(
            documentURL: noteURL,
            workspaceRoot: root,
            language: .english,
            onSavedCopy: { savedCopyURLs.append($0) }
        )

        let symlinkBlocked = await sheetModel.performSaveAsCopy(entry, to: symlinkURL)
        XCTAssertFalse(symlinkBlocked)
        XCTAssertNotNil(sheetModel.errorMessage)
        XCTAssertEqual(try String(contentsOf: realTarget, encoding: .utf8), "do not overwrite")

        sheetModel.errorMessage = nil
        let copyURL = root.appendingPathComponent("CopySource (Restored).md")
        let copied = await sheetModel.performSaveAsCopy(entry, to: copyURL)
        XCTAssertTrue(copied)
        XCTAssertNil(sheetModel.errorMessage)
        XCTAssertEqual(savedCopyURLs, [copyURL.standardizedFileURL])
        XCTAssertEqual(try String(contentsOf: copyURL, encoding: .utf8), "snapshot body")
    }
}
