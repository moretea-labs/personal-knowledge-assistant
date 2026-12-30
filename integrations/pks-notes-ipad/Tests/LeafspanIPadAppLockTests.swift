import SwiftUI
import UIKit
import XCTest
@testable import Leafspan
@testable import LeafspanShared

private final class StubAppLockEvaluator: IPadAppLockAuthEvaluating {
    var biometryKind: IPadBiometryKind = .faceID
    var available = true
    var unavailableMessage: String?
    var nextResult: IPadAppLockAuthResult = .authenticated
    var onEvaluate: (() async -> Void)?
    private(set) var evaluateCallCount = 0

    func canAuthenticate() -> (available: Bool, errorMessage: String?) {
        (available, unavailableMessage)
    }

    func evaluate(reason: String) async -> IPadAppLockAuthResult {
        evaluateCallCount += 1
        await onEvaluate?()
        return nextResult
    }
}

@MainActor
final class LeafspanIPadAppLockTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var now: Date!
    private var evaluator: StubAppLockEvaluator!

    override func setUp() {
        super.setUp()
        suiteName = "leafspan.tests.applock.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        now = Date(timeIntervalSince1970: 1_800_000_000)
        evaluator = StubAppLockEvaluator()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        evaluator = nil
        super.tearDown()
    }

    private func makeController() -> IPadAppLockController {
        IPadAppLockController(
            defaults: defaults,
            evaluator: evaluator,
            nowProvider: { [weak self] in self?.now ?? Date() }
        )
    }

    func testDefaultStateDoesNotLockOrShield() {
        let controller = makeController()
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(controller.privacyBlurEnabled)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)

        controller.handleScenePhase(.inactive)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        controller.handleScenePhase(.background)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isLocked)
    }

    func testPrivacyBlurOnlyShieldsWhenInactiveOrBackgrounded() {
        let controller = makeController()
        controller.setPrivacyBlurEnabled(true)

        controller.handleScenePhase(.inactive)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
        XCTAssertFalse(controller.isLocked)

        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        XCTAssertFalse(controller.isLocked)
    }

    func testEnabledAppLockStartsLockedOnColdLaunch() {
        defaults.set(true, forKey: IPadAppLockController.enabledKey)
        let controller = makeController()

        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(controller.isLocked)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
    }

    func testAutoLockDelayRespectsElapsedTime() async {
        let controller = makeController()
        let enabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabled)
        controller.setAutoLockDelay(.fiveMinutes)

        controller.handleScenePhase(.background)
        XCTAssertTrue(controller.isPrivacyShieldVisible)

        // 2 minutes later -> should NOT lock
        now = now.addingTimeInterval(120)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)

        // Background again, 6 minutes later -> should lock
        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(360)
        XCTAssertTrue(controller.shouldLockOnForeground(now: now))
        controller.handleScenePhase(.active)
        XCTAssertTrue(controller.isLocked)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
    }

    func testUnlockFailureAndCancelKeepAppLocked() async {
        defaults.set(true, forKey: IPadAppLockController.enabledKey)
        let controller = makeController()

        evaluator.nextResult = .failed("Biometry not recognized")
        let failedResult = await controller.unlock()
        XCTAssertFalse(failedResult)
        XCTAssertTrue(controller.isLocked)
        XCTAssertEqual(controller.lastErrorMessage, "Biometry not recognized")

        evaluator.nextResult = .cancelled
        let cancelledResult = await controller.unlock()
        XCTAssertFalse(cancelledResult)
        XCTAssertTrue(controller.isLocked)
        XCTAssertNil(controller.lastErrorMessage)

        evaluator.nextResult = .authenticated
        let successResult = await controller.unlock()
        XCTAssertTrue(successResult)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
    }

    func testDisableAppLockRequiresAuthentication() async {
        let controller = makeController()
        let enabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabled)

        evaluator.nextResult = .cancelled
        let disabledOnCancel = await controller.setAppLockEnabled(false)
        XCTAssertFalse(disabledOnCancel)
        XCTAssertTrue(controller.isEnabled)

        evaluator.nextResult = .authenticated
        let disabledOnAuth = await controller.setAppLockEnabled(false)
        XCTAssertTrue(disabledOnAuth)
        XCTAssertFalse(controller.isEnabled)
    }

    func testEnableAppLockFailsWhenDeviceAuthUnavailable() async {
        evaluator.available = false
        evaluator.unavailableMessage = "No passcode set"
        let controller = makeController()

        let result = await controller.setAppLockEnabled(true)
        XCTAssertFalse(result)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(controller.lastErrorMessage, "No passcode set")
    }

    private func makeTestNoteURL(_ relativePath: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-tests")
            .appendingPathComponent(relativePath)
    }

    func testPerNoteLockPersistsAndProtectsContent() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Secret.md")

        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        let locked = await controller.setNoteLocked(true, for: noteURL, title: "Secret")
        XCTAssertTrue(locked)
        XCTAssertTrue(controller.isNoteLocked(noteURL))
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertFalse(controller.isNoteUnlockedForSession(noteURL))

        let reloaded = makeController()
        XCTAssertTrue(reloaded.isNoteLocked(noteURL))
        XCTAssertTrue(reloaded.isNoteContentProtected(noteURL))
    }

    func testPerNoteUnlockFailureCancelAndSuccess() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Journal.md")
        let locked = await controller.setNoteLocked(true, for: noteURL, title: "Journal")
        XCTAssertTrue(locked)

        evaluator.nextResult = .failed("Try again")
        let failed = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertFalse(failed)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertEqual(controller.lastErrorMessage, "Try again")

        evaluator.nextResult = .cancelled
        let cancelled = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertFalse(cancelled)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertNil(controller.lastErrorMessage)

        evaluator.nextResult = .authenticated
        let unlocked = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertTrue(unlocked)
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))
        XCTAssertTrue(controller.isNoteUnlockedForSession(noteURL))
    }

    func testPerNoteSessionUnlockRelocksAfterBackgroundDelay() async {
        let controller = makeController()
        controller.setAutoLockDelay(.fiveMinutes)
        let noteURL = makeTestNoteURL("Finance.md")
        _ = await controller.setNoteLocked(true, for: noteURL, title: "Finance")
        _ = await controller.unlockNote(at: noteURL, title: "Finance")
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(120)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(360)
        controller.handleScenePhase(.active)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
    }

    func testRemoveNoteLockRequiresAuthentication() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Private.md")
        _ = await controller.setNoteLocked(true, for: noteURL, title: "Private")

        evaluator.nextResult = .cancelled
        let denied = await controller.setNoteLocked(false, for: noteURL, title: "Private")
        XCTAssertFalse(denied)
        XCTAssertTrue(controller.isNoteLocked(noteURL))

        evaluator.nextResult = .authenticated
        let removed = await controller.setNoteLocked(false, for: noteURL, title: "Private")
        XCTAssertTrue(removed)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))
    }

    func testPerNoteLockFailsWhenDeviceAuthUnavailable() async {
        evaluator.available = false
        evaluator.unavailableMessage = "No passcode set"
        let controller = makeController()
        let noteURL = makeTestNoteURL("Blocked.md")

        let result = await controller.setNoteLocked(true, for: noteURL, title: "Blocked")
        XCTAssertFalse(result)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertEqual(controller.lastErrorMessage, "No passcode set")
    }

    func testReconcileLocationChangeMigratesLockedAndPrunesDeletedNote() async {
        let controller = makeController()
        let oldURL = makeTestNoteURL("FolderA/Secret.md")
        let movedURL = makeTestNoteURL("FolderB/SecretRenamed.md")
        _ = await controller.setNoteLocked(true, for: oldURL, title: "Secret")
        _ = await controller.unlockNote(at: oldURL, title: "Secret")

        controller.reconcileLocationChange(from: oldURL, to: movedURL)
        XCTAssertFalse(controller.isNoteLocked(oldURL))
        XCTAssertTrue(controller.isNoteLocked(movedURL))
        XCTAssertTrue(controller.isNoteUnlockedForSession(movedURL))

        controller.reconcileLocationChange(from: movedURL, to: nil)
        XCTAssertFalse(controller.isNoteLocked(movedURL))
        XCTAssertTrue(controller.lockedNotePaths.isEmpty)
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testProtectedNoteSearchPolicyFiltersEntriesAndStripsSnippets() {
        let secretURL = makeTestNoteURL("Vault/SecretDiary.md").standardizedFileURL
        let publicURL = makeTestNoteURL("PublicNote.md").standardizedFileURL
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown)
        let publicDoc = LeafspanDocument(url: publicURL, kind: .markdown)
        let entries = LeafspanSearchEntry.entries(from: [secretDoc, publicDoc])
        let protectedPaths: Set<String> = [secretURL.path]

        let filtered = IPadLockedNotePrivacyPolicy.filterSearchEntries(entries, protectedPaths: protectedPaths)
        XCTAssertEqual(filtered.map(\.item.url), [publicURL])

        let filteredDocs = IPadLockedNotePrivacyPolicy.filterDocuments([secretDoc, publicDoc], protectedPaths: protectedPaths)
        XCTAssertEqual(filteredDocs.map(\.url), [publicURL])

        let titleHits = IPadLockedNotePrivacyPolicy.titleOnlyMatches(
            for: "Secret",
            in: [secretDoc, publicDoc],
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(titleHits.count, 1)
        XCTAssertEqual(titleHits.first?.uri, secretDoc.id)
        XCTAssertNil(titleHits.first?.snippet)
        XCTAssertNil(titleHits.first?.chunkId)

        // Metadata queries (#tag or key:value) must never match locked notes.
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.titleOnlyMatches(
                for: "#secret",
                in: [secretDoc, publicDoc],
                protectedPaths: protectedPaths
            ).isEmpty
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.titleOnlyMatches(
                for: "status:secret",
                in: [secretDoc, publicDoc],
                protectedPaths: protectedPaths
            ).isEmpty
        )

        let leakedBodyHit = LeafspanSearchHit(
            documentId: secretDoc.id,
            chunkId: "chunk-1",
            title: secretDoc.name,
            uri: secretDoc.id,
            sourceType: "local",
            snippet: "confidential passphrase",
            score: 1.0,
            headingPath: "Secrets"
        )
        let titleOnlyHit = LeafspanSearchHit(
            documentId: secretDoc.id,
            chunkId: nil,
            title: secretDoc.name,
            uri: secretDoc.id,
            sourceType: "local",
            snippet: nil,
            score: 0.95,
            headingPath: nil
        )
        let publicHit = LeafspanSearchHit(
            documentId: publicDoc.id,
            chunkId: "chunk-2",
            title: publicDoc.name,
            uri: publicDoc.id,
            sourceType: "local",
            snippet: "ordinary text",
            score: 0.8,
            headingPath: nil
        )

        let sanitized = IPadLockedNotePrivacyPolicy.sanitizedHits(
            [leakedBodyHit, titleOnlyHit, publicHit],
            protectedPaths: protectedPaths,
            resolveURL: { hit in hit.uri == secretDoc.id ? secretURL : publicURL }
        )
        XCTAssertEqual(sanitized, [titleOnlyHit, publicHit])
    }

    func testPerformAfterUnlockGatesProtectedDocumentAndFolderActions() async {
        let controller = makeController()
        let folderURL = makeTestNoteURL("PrivateFolder").standardizedFileURL
        let secretURL = folderURL.appendingPathComponent("Locked.md").standardizedFileURL
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown)
        let folderDoc = LeafspanDocument(url: folderURL, kind: .folder, children: [secretDoc])

        _ = await controller.setNoteLocked(true, for: secretURL, title: secretDoc.name)
        XCTAssertEqual(controller.protectedURLs(inFolder: folderURL), [secretURL])

        var didRunSingle = false
        evaluator.nextResult = .cancelled
        controller.performAfterUnlock(for: secretDoc) {
            didRunSingle = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(didRunSingle)
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))

        evaluator.nextResult = .authenticated
        controller.performAfterUnlock(for: secretDoc) {
            didRunSingle = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(didRunSingle)
        XCTAssertFalse(controller.isNoteContentProtected(secretURL))

        controller.lockNoteNow(secretURL)
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))

        var didRunBatch = false
        evaluator.nextResult = .cancelled
        controller.performAfterUnlock(forDocuments: [folderDoc], batchReason: "Unlock") {
            didRunBatch = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(didRunBatch)

        evaluator.nextResult = .authenticated
        controller.performAfterUnlock(forDocuments: [folderDoc], batchReason: "Unlock") {
            didRunBatch = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(didRunBatch)
        // One-shot action authorization must not leave locked notes unlocked for the session.
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testWorkspaceCoordinatorExcludesProtectedNotesFromTagAndBodySearch() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let secretURL = root.appendingPathComponent("VaultNote.md")
        let publicURL = root.appendingPathComponent("PublicNote.md")
        try "---\ntags: [\"#vaulttag\"]\nstatus: confidential\n---\nTopSecretToken inside locked body.\n".write(
            to: secretURL,
            atomically: true,
            encoding: .utf8
        )
        try "---\ntags: [\"#publictag\"]\n---\nSharedTopic inside public body.\n".write(
            to: publicURL,
            atomically: true,
            encoding: .utf8
        )

        let controller = makeController()
        _ = await controller.setNoteLocked(true, for: secretURL, title: "VaultNote")

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.contentProtectedNotePathsProvider = { [weak controller] in
            controller?.contentProtectedNotePaths ?? []
        }
        coordinator.openWorkspaceForUITest(root)

        // Wait for initial workspace scan & tag/search index build.
        for _ in 0..<40 where coordinator.tagIndex == .empty || coordinator.flattenedOpenableDocuments.count < 2 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.flattenedOpenableDocuments.count, 2)

        // Protected note must not appear in tag filter or metadata search.
        XCTAssertTrue(coordinator.documents(matchingTag: "vaulttag").isEmpty)
        XCTAssertTrue(coordinator.metadataSearchHits(for: "#vaulttag").isEmpty)
        XCTAssertTrue(coordinator.metadataSearchHits(for: "status:confidential").isEmpty)
        XCTAssertEqual(coordinator.documents(matchingTag: "publictag").map(\.url.standardizedFileURL), [publicURL.standardizedFileURL])

        // Body search for secret token must return zero hits while locked.
        coordinator.updateSearch("TopSecretToken")
        for _ in 0..<40 where coordinator.isSearching {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(coordinator.searchResult.hits.isEmpty)

        // Title search matches locked note by title only without leaking snippet.
        coordinator.updateSearch("VaultNote")
        for _ in 0..<40 where coordinator.isSearching {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.searchResult.hits.count, 1)
        XCTAssertEqual(coordinator.searchResult.hits.first?.title, "VaultNote")
        XCTAssertNil(coordinator.searchResult.hits.first?.snippet)

        // After unlocking for the session, tag and body search work normally.
        evaluator.nextResult = .authenticated
        let unlocked = await controller.unlockNote(at: secretURL, title: "VaultNote")
        XCTAssertTrue(unlocked)
        XCTAssertEqual(coordinator.documents(matchingTag: "vaulttag").map(\.url.standardizedFileURL), [secretURL.standardizedFileURL])
        XCTAssertEqual(coordinator.metadataSearchHits(for: "#vaulttag").count, 1)

        coordinator.updateSearch("TopSecretToken")
        for _ in 0..<40 where coordinator.isSearching {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.searchResult.hits.count, 1)
        XCTAssertNotNil(coordinator.searchResult.hits.first?.snippet)
    }

    func testShortNotesPrivacyPolicyMasksProtectedMetadataFiltersAndWidgetItems() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-shortnotes-\(UUID().uuidString)", isDirectory: true)
        let shortNotesDir = root.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let secretURL = shortNotesDir.appendingPathComponent("SecretShort.md").standardizedFileURL
        let publicURL = shortNotesDir.appendingPathComponent("PublicShort.md").standardizedFileURL

        let secretNote = LeafspanShortNote(
            id: "\(LeafspanShortNoteParser.folderName)/SecretShort.md",
            relativePath: "\(LeafspanShortNoteParser.folderName)/SecretShort.md",
            title: "Secret PIN 4242",
            body: "Secret PIN 4242",
            previewText: "Secret PIN 4242",
            tags: ["private"],
            isPinned: true,
            createdAt: now,
            modifiedAt: now,
            source: "voice"
        )
        let publicNote = LeafspanShortNote(
            id: "\(LeafspanShortNoteParser.folderName)/PublicShort.md",
            relativePath: "\(LeafspanShortNoteParser.folderName)/PublicShort.md",
            title: "Grocery list",
            body: "Grocery list",
            previewText: "Grocery list",
            tags: ["errands"],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "quick-capture"
        )

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "SecretShort")
        XCTAssertTrue(locked)

        let protected = controller.contentProtectedNotePaths
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.isShortNoteProtected(
                secretNote,
                workspaceRoot: root,
                protectedPaths: protected
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.isShortNoteProtected(
                publicNote,
                workspaceRoot: root,
                protectedPaths: protected
            )
        )

        let metadataVisible = IPadLockedNotePrivacyPolicy.visibleShortNotesForMetadata(
            [secretNote, publicNote],
            workspaceRoot: root,
            protectedPaths: protected
        )
        XCTAssertEqual(metadataVisible.map(\.id), [publicNote.id])

        // All filter keeps locked short notes in the feed (rendered redacted in UI),
        // while metadata filters (Pinned/Voice/Tag) exclude protected notes.
        let allFiltered = IPadLockedNotePrivacyPolicy.filterShortNotes(
            [secretNote, publicNote],
            by: .all,
            workspaceRoot: root,
            protectedPaths: protected
        )
        XCTAssertEqual(allFiltered.map(\.id), [secretNote.id, publicNote.id])
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.filterShortNotes(
                [secretNote, publicNote],
                by: .pinned,
                workspaceRoot: root,
                protectedPaths: protected
            ).isEmpty
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.filterShortNotes(
                [secretNote, publicNote],
                by: .voice,
                workspaceRoot: root,
                protectedPaths: protected
            ).isEmpty
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.filterShortNotes(
                [secretNote, publicNote],
                by: .tag("private"),
                workspaceRoot: root,
                protectedPaths: protected
            ).isEmpty
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.filterShortNotes(
                [secretNote, publicNote],
                by: .tag("errands"),
                workspaceRoot: root,
                protectedPaths: protected
            ).map(\.id),
            [publicNote.id]
        )

        // Widget snapshot must exclude locked short notes even while unlocked in-session,
        // and must pause all short-note previews when App Lock is enabled.
        let unlocked = await controller.unlockNote(at: secretURL, title: "SecretShort")
        XCTAssertTrue(unlocked)
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.visibleShortNotesForMetadata(
                [secretNote, publicNote],
                workspaceRoot: root,
                protectedPaths: controller.contentProtectedNotePaths
            ).map(\.id),
            [secretNote.id, publicNote.id]
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.widgetVisibleShortNotes(
                [secretNote, publicNote],
                workspaceRoot: root,
                lockedNotePaths: controller.lockedNotePaths,
                appLockEnabled: false
            ).map(\.id),
            [publicNote.id]
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.widgetVisibleShortNotes(
                [secretNote, publicNote],
                workspaceRoot: root,
                lockedNotePaths: controller.lockedNotePaths,
                appLockEnabled: true
            ).isEmpty
        )
    }

    func testShortNoteFilterReconciliationAndMergeEntryRespectLockedNotes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-shortnote-lock-filter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let shortFolder = root.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: shortFolder, withIntermediateDirectories: true)

        let secretWorkURL = shortFolder.appendingPathComponent("2026-12-29-090000.md")
        let publicWorkURL = shortFolder.appendingPathComponent("2026-12-29-090500.md")
        let publicExtraWorkURL = shortFolder.appendingPathComponent("2026-12-29-091000.md")
        try "Secret work note".write(to: secretWorkURL, atomically: true, encoding: .utf8)
        try "Public work note".write(to: publicWorkURL, atomically: true, encoding: .utf8)
        try "Second public work note".write(to: publicExtraWorkURL, atomically: true, encoding: .utf8)

        let now = Date()
        let secretNote = LeafspanShortNote(
            id: "s-secret",
            relativePath: "\(LeafspanShortNoteParser.folderName)/\(secretWorkURL.lastPathComponent)",
            title: "Secret",
            body: "Secret work note",
            previewText: "Secret work note",
            tags: ["secret", "work"],
            isPinned: true,
            createdAt: now,
            modifiedAt: now,
            source: "voice"
        )
        let publicNote = LeafspanShortNote(
            id: "s-public-1",
            relativePath: "\(LeafspanShortNoteParser.folderName)/\(publicWorkURL.lastPathComponent)",
            title: "Public 1",
            body: "Public work note",
            previewText: "Public work note",
            tags: ["work"],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "quick-capture"
        )
        let publicExtraNote = LeafspanShortNote(
            id: "s-public-2",
            relativePath: "\(LeafspanShortNoteParser.folderName)/\(publicExtraWorkURL.lastPathComponent)",
            title: "Public 2",
            body: "Second public work note",
            previewText: "Second public work note",
            tags: ["work"],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "quick-capture"
        )

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let lockedSecret = await controller.setNoteLocked(true, for: secretWorkURL, title: "Secret")
        XCTAssertTrue(lockedSecret)

        let twoNotes = [secretNote, publicNote]
        let protected = controller.contentProtectedNotePaths

        // Filters matching only locked notes must reconcile back to .all instead of stranding an empty list.
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                .tag("secret"),
                for: twoNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .all
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                .pinned,
                for: twoNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .all
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                .voice,
                for: twoNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .all
        )
        // Filters still backed by at least one unlocked note remain active outside merge mode.
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                .tag("work"),
                for: twoNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .tag("work")
        )

        // Entering merge when only 1 unlocked note matches .tag("work") must reset to .all
        // so both cards (including the locked card) are visible and selectable.
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                current: .tag("work"),
                notes: twoNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .all
        )

        // When >= 2 unlocked notes match the active tag, merge entry preserves the filter.
        let threeNotes = [secretNote, publicNote, publicExtraNote]
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                current: .tag("work"),
                notes: threeNotes,
                workspaceRoot: root,
                protectedPaths: protected
            ),
            .tag("work")
        )

        // Unlocking the protected note in-session restores tag/pinned/voice filter retention.
        let unlocked = await controller.unlockNote(at: secretWorkURL, title: "Secret")
        XCTAssertTrue(unlocked)
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                .pinned,
                for: twoNotes,
                workspaceRoot: root,
                protectedPaths: controller.contentProtectedNotePaths
            ),
            .pinned
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                current: .tag("work"),
                notes: twoNotes,
                workspaceRoot: root,
                protectedPaths: controller.contentProtectedNotePaths
            ),
            .tag("work")
        )
    }

    func testLocalGraphIndexBuilderAndBacklinksRespectLockedNotes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-graph-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        let hiddenURL = root.appendingPathComponent("Hidden.md")
        let publicMarkdown = "# Public\nReference to [[Secret]].\n"
        try publicMarkdown.write(to: publicURL, atomically: true, encoding: .utf8)
        try "# Secret\nTopSecretGraphPhrase\n[[Public]]\n[[Hidden]]\n".write(
            to: secretURL,
            atomically: true,
            encoding: .utf8
        )
        try "# Hidden\n".write(to: hiddenURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        _ = await controller.setNoteLocked(true, for: secretURL, title: "Secret")

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.contentProtectedNotePathsProvider = { [weak controller] in
            controller?.contentProtectedNotePaths ?? []
        }
        coordinator.openWorkspaceForUITest(root)
        for _ in 0..<40 where coordinator.flattenedOpenableDocuments.count < 3 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.flattenedOpenableDocuments.count, 3)

        let publicDoc = try XCTUnwrap(coordinator.document(at: publicURL))
        let secretDoc = try XCTUnwrap(coordinator.document(at: secretURL))

        // While locked, Secret.md must not appear in backlinks of Public.md,
        // and outlinks(for: Secret.md) must remain empty.
        let lockedBacklinks = await coordinator.backlinks(for: publicDoc)
        XCTAssertTrue(lockedBacklinks.isEmpty)
        let lockedOutlinks = await coordinator.outlinks(for: secretDoc)
        XCTAssertTrue(lockedOutlinks.isEmpty)

        // Local graph index must redact Secret.md, block Locate search, block expansion,
        // and avoid treating [[Secret]] from Public.md as a broken link.
        let protectedPaths = controller.contentProtectedNotePaths
        let protectedRel = IPadLocalGraphIndexBuilder.protectedRelativePaths(
            for: protectedPaths,
            workspaceRoot: root
        )
        XCTAssertEqual(protectedRel, ["Secret.md"])

        let lockedIndex = IPadLocalGraphIndexBuilder.buildIndex(
            workspaceRoot: root,
            centerURL: publicURL,
            centerMarkdown: publicMarkdown,
            protectedPaths: protectedPaths
        )
        XCTAssertTrue(
            LeafspanDocumentLinkGraphBuilder.locateNodes(
                in: lockedIndex,
                query: "TopSecretGraphPhrase",
                excludingRelativePaths: protectedRel
            ).isEmpty
        )
        let secretLocateHits = LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: lockedIndex,
            query: "Secret",
            excludingRelativePaths: protectedRel
        )
        XCTAssertEqual(secretLocateHits.map(\.relativePath), ["Public.md"])
        XCTAssertFalse(secretLocateHits.contains(where: { $0.relativePath == "Secret.md" }))
        let lockedGraph = LeafspanDocumentLinkGraphBuilder.build(
            from: lockedIndex,
            centeredAt: "Public.md",
            expandedPaths: ["Secret.md"],
            protectedRelativePaths: protectedRel
        )
        XCTAssertTrue(lockedGraph.brokenLinks.isEmpty)
        XCTAssertNil(lockedGraph.nodes.first(where: { $0.relativePath == "Hidden.md" }))
        let secretNode = try XCTUnwrap(lockedGraph.nodes.first(where: { $0.relativePath == "Secret.md" }))
        XCTAssertEqual(secretNode.directionFromCenter, .outgoing)
        XCTAssertFalse(secretNode.canExpand)

        // After unlocking Secret.md for the session, backlinks, outlinks, and graph links restore.
        evaluator.nextResult = .authenticated
        let unlocked = await controller.unlockNote(at: secretURL, title: "Secret")
        XCTAssertTrue(unlocked)

        let unlockedBacklinks = await coordinator.backlinks(for: publicDoc)
        XCTAssertEqual(unlockedBacklinks.map(\.url.standardizedFileURL), [secretURL.standardizedFileURL])
        let unlockedOutlinks = await coordinator.outlinks(for: secretDoc)
        XCTAssertEqual(
            Set(unlockedOutlinks.documents.map(\.url.standardizedFileURL)),
            [publicURL.standardizedFileURL, hiddenURL.standardizedFileURL]
        )

        let unlockedProtected = controller.contentProtectedNotePaths
        let unlockedProtectedRel = IPadLocalGraphIndexBuilder.protectedRelativePaths(
            for: unlockedProtected,
            workspaceRoot: root
        )
        XCTAssertTrue(unlockedProtectedRel.isEmpty)
        let unlockedIndex = IPadLocalGraphIndexBuilder.buildIndex(
            workspaceRoot: root,
            centerURL: publicURL,
            centerMarkdown: publicMarkdown,
            protectedPaths: unlockedProtected
        )
        let unlockedGraph = LeafspanDocumentLinkGraphBuilder.build(
            from: unlockedIndex,
            centeredAt: "Public.md",
            protectedRelativePaths: unlockedProtectedRel
        )
        let unlockedSecretNode = try XCTUnwrap(unlockedGraph.nodes.first(where: { $0.relativePath == "Secret.md" }))
        XCTAssertEqual(unlockedSecretNode.directionFromCenter, .bidirectional)
        XCTAssertTrue(unlockedSecretNode.canExpand)
    }

    func testCloudConflictItemsAndConflictCopiesInheritParentNoteLockProtection() async {
        let controller = makeController()
        let folderURL = makeTestNoteURL("Vault").standardizedFileURL
        let secretURL = folderURL.appendingPathComponent("Secret.md").standardizedFileURL
        let publicURL = folderURL.appendingPathComponent("Public.md").standardizedFileURL
        let conflictCopyURL = LeafspanSafeFileWriter.uniqueConflictURL(for: secretURL, now: now)
        let evictedOriginalURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: secretURL)
        let evictedConflictURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: conflictCopyURL)
        let keptCopyURL = folderURL.appendingPathComponent("Secret (Kept Copy 2026-12-29 03-00-00).md").standardizedFileURL

        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)

        let conflictCopyItem = LeafspanCloudConflictItem(
            url: conflictCopyURL,
            relativePath: "Vault/\(conflictCopyURL.lastPathComponent)",
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [conflictCopyURL]
        )
        let fileProviderItem = LeafspanCloudConflictItem(
            url: secretURL,
            relativePath: "Vault/Secret.md",
            kind: .unresolvedFileProviderVersions,
            unresolvedVersionCount: 2,
            conflictCopyURLs: []
        )
        let evictedOriginalItem = LeafspanCloudConflictItem(
            url: evictedOriginalURL,
            relativePath: "Vault/\(evictedOriginalURL.lastPathComponent)",
            kind: .evictedPlaceholder,
            unresolvedVersionCount: 0,
            conflictCopyURLs: []
        )
        let evictedConflictItem = LeafspanCloudConflictItem(
            url: evictedConflictURL,
            relativePath: "Vault/\(evictedConflictURL.lastPathComponent)",
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [evictedConflictURL]
        )
        let publicConflictItem = LeafspanCloudConflictItem(
            url: publicURL,
            relativePath: "Vault/Public.md",
            kind: .unresolvedFileProviderVersions,
            unresolvedVersionCount: 1,
            conflictCopyURLs: []
        )

        let protected = controller.contentProtectedNotePaths
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.conflictProtectedURL(conflictCopyItem, protectedPaths: protected),
            secretURL
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.conflictProtectedURL(fileProviderItem, protectedPaths: protected),
            secretURL
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.conflictProtectedURL(evictedOriginalItem, protectedPaths: protected),
            secretURL
        )
        XCTAssertEqual(
            IPadLockedNotePrivacyPolicy.conflictProtectedURL(evictedConflictItem, protectedPaths: protected),
            secretURL
        )
        XCTAssertNil(IPadLockedNotePrivacyPolicy.conflictProtectedURL(publicConflictItem, protectedPaths: protected))

        // Direct access to the conflict copy is protected under Secret.md's lock until unlocked.
        XCTAssertTrue(controller.isNoteLocked(conflictCopyURL))
        XCTAssertTrue(controller.isNoteContentProtected(conflictCopyURL))

        evaluator.nextResult = .cancelled
        let deniedUnlock = await controller.unlockNote(at: conflictCopyURL, title: "Secret")
        XCTAssertFalse(deniedUnlock)
        XCTAssertTrue(controller.isNoteContentProtected(conflictCopyURL))
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.isConflictProtected(
                conflictCopyItem,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        evaluator.nextResult = .authenticated
        let allowedUnlock = await controller.unlockNote(at: conflictCopyURL, title: "Secret")
        XCTAssertTrue(allowedUnlock)
        XCTAssertFalse(controller.isNoteContentProtected(secretURL))
        XCTAssertFalse(controller.isNoteContentProtected(conflictCopyURL))
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.isConflictProtected(
                conflictCopyItem,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // "Keep Both" inherits the lock onto the newly created kept copy while keeping the current session unlocked.
        controller.inheritLockIfSourceLocked(sourceURL: secretURL, destinationURL: keptCopyURL)
        XCTAssertTrue(controller.isNoteLocked(keptCopyURL))
        XCTAssertFalse(controller.isNoteContentProtected(keptCopyURL))

        // Relocking all notes protects the original, conflict copy, and kept copy simultaneously.
        controller.lockAllNotesNow()
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertTrue(controller.isNoteContentProtected(conflictCopyURL))
        XCTAssertTrue(controller.isNoteContentProtected(keptCopyURL))
    }

    func testTrashedLockedNoteAndFolderRestorePreserveLockProtectionAcrossDisambiguation() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-trash-lock-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = makeController()
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        coordinator.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }
        coordinator.onLockedDocumentsRestored = { [weak controller] urls in
            controller?.restoreLocks(at: urls)
        }
        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentLocationDidChange,
            object: nil,
            queue: .main
        ) { notification in
            guard let oldURL = notification.userInfo?["oldURL"] as? URL else { return }
            let newURL = notification.userInfo?["newURL"] as? URL
            Task { @MainActor in
                controller.reconcileLocationChange(from: oldURL, to: newURL)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let secretURL = root.appendingPathComponent("Secret.md").standardizedFileURL
        let vaultURL = root.appendingPathComponent("Vault", isDirectory: true).standardizedFileURL
        let subURL = vaultURL.appendingPathComponent("Sub", isDirectory: true)
        let diaryURL = subURL.appendingPathComponent("Diary.md").standardizedFileURL
        let publicURL = vaultURL.appendingPathComponent("Public.md").standardizedFileURL
        let siblingURL = root.appendingPathComponent("VaultExtra/Sib.md").standardizedFileURL

        try FileManager.default.createDirectory(at: subURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Secret\nPrivate body".utf8).write(to: secretURL)
        try Data("# Diary\nNested secret".utf8).write(to: diaryURL)
        try Data("# Public\nOpen".utf8).write(to: publicURL)
        try Data("# Sibling".utf8).write(to: siblingURL)

        coordinator.openWorkspaceForUITest(root)

        evaluator.nextResult = .authenticated
        let lockedSecret = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        let lockedDiary = await controller.setNoteLocked(true, for: diaryURL, title: "Diary")
        let lockedSibling = await controller.setNoteLocked(true, for: siblingURL, title: "Sib")
        XCTAssertTrue(lockedSecret)
        XCTAssertTrue(lockedDiary)
        XCTAssertTrue(lockedSibling)

        // Simulate user unlocking Secret for deletion (as delete UI does).
        let unlockedForDelete = await controller.unlockNote(at: secretURL, title: "Secret")
        XCTAssertTrue(unlockedForDelete)

        // 1. Delete single locked note -> trashed entry records lock; live lockedNotePaths drops Secret.md.
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown)
        XCTAssertTrue(coordinator.deleteDocument(secretDoc))
        await Task.yield()
        XCTAssertFalse(controller.isNoteLocked(secretURL))

        // Creating a brand-new note at the same path stays unlocked.
        try Data("# Replacement\nPublic replacement".utf8).write(to: secretURL)
        XCTAssertFalse(controller.isNoteLocked(secretURL))

        let trashedAfterNoteDelete = coordinator.trashedDocuments()
        let trashedSecret = try XCTUnwrap(trashedAfterNoteDelete.first(where: { $0.record.itemName == "Secret.md" }))
        XCTAssertTrue(trashedSecret.record.hasLockedContent)
        XCTAssertEqual(trashedSecret.record.lockedRelativePaths, [""])

        // Restore disambiguated Secret-restored-1.md -> restored copy is locked & content-protected; replacement stays unlocked.
        let restoreNoteResult = try XCTUnwrap(coordinator.restoreTrashedDocument(trashedSecret))
        XCTAssertTrue(restoreNoteResult.disambiguated)
        XCTAssertTrue(controller.isNoteLocked(restoreNoteResult.restoredURL))
        XCTAssertTrue(controller.isNoteContentProtected(restoreNoteResult.restoredURL))
        XCTAssertFalse(controller.isNoteLocked(secretURL))

        // 2. Delete folder containing locked nested note (while sibling VaultExtra stays untouched).
        let vaultDoc = LeafspanDocument(url: vaultURL, kind: .folder)
        XCTAssertTrue(coordinator.deleteDocument(vaultDoc))
        await Task.yield()
        XCTAssertFalse(controller.isNoteLocked(diaryURL))
        XCTAssertTrue(controller.isNoteLocked(siblingURL))

        let trashedVault = try XCTUnwrap(coordinator.trashedDocuments().first(where: { $0.record.itemName == "Vault" }))
        XCTAssertTrue(trashedVault.record.hasLockedContent)
        XCTAssertEqual(trashedVault.record.lockedRelativePaths, ["Sub/Diary.md"])

        // Create a new folder at Vault/ so restore disambiguates to Vault-restored-1/.
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        let restoreVaultResult = try XCTUnwrap(coordinator.restoreTrashedDocument(trashedVault))
        XCTAssertTrue(restoreVaultResult.disambiguated)

        let restoredDiaryURL = restoreVaultResult.restoredURL.appendingPathComponent("Sub/Diary.md").standardizedFileURL
        let restoredPublicURL = restoreVaultResult.restoredURL.appendingPathComponent("Public.md").standardizedFileURL
        XCTAssertTrue(controller.isNoteLocked(restoredDiaryURL))
        XCTAssertTrue(controller.isNoteContentProtected(restoredDiaryURL))
        XCTAssertFalse(controller.isNoteLocked(restoredPublicURL))
        XCTAssertFalse(controller.isNoteLocked(diaryURL))
    }

    func testAuthenticateActionGatesCancelFailureUnavailableAndSuccess() async {
        let controller = makeController()

        evaluator.available = false
        evaluator.unavailableMessage = "Passcode required"
        let unavailableOK = await controller.authenticateAction(reason: "Verify")
        XCTAssertFalse(unavailableOK)
        XCTAssertEqual(controller.lastErrorMessage, "Passcode required")

        evaluator.available = true
        evaluator.nextResult = .cancelled
        let cancelledOK = await controller.authenticateAction(reason: "Verify")
        XCTAssertFalse(cancelledOK)
        XCTAssertNil(controller.lastErrorMessage)

        evaluator.nextResult = .failed("Biometry failed")
        let failedOK = await controller.authenticateAction(reason: "Verify")
        XCTAssertFalse(failedOK)
        XCTAssertEqual(controller.lastErrorMessage, "Biometry failed")

        evaluator.nextResult = .authenticated
        let authOK = await controller.authenticateAction(reason: "Verify")
        XCTAssertTrue(authOK)
        XCTAssertNil(controller.lastErrorMessage)
    }

    func testLockingNotePurgesThumbnailDiskAndMemoryCachesAndBlocksPersistingThumbnails() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-thumb-lock-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = IPadShelfThumbnailCache.shared
        cache.updateLockState(lockedPaths: [], unlockedPaths: [])
        cache.clearMemoryCaches()
        IPadMarkdownMemoryCache.shared.evictAll()
        IPadLocalImageCache.removeAll()
        defer {
            cache.updateLockState(lockedPaths: [], unlockedPaths: [])
            cache.clearMemoryCaches()
            IPadMarkdownMemoryCache.shared.evictAll()
            IPadLocalImageCache.removeAll()
            try? FileManager.default.removeItem(at: root)
        }

        let imageURL = root.appendingPathComponent("SecretPhoto.png").standardizedFileURL
        let noteURL = root.appendingPathComponent("SecretNote.md").standardizedFileURL
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60))
        let pngData = renderer.pngData { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        }
        try pngData.write(to: imageURL)
        try Data("# Secret Note\nConfidential body line.".utf8).write(to: noteURL)

        let imageDoc = LeafspanDocument(url: imageURL, kind: .image)
        let noteDoc = LeafspanDocument(url: noteURL, kind: .markdown)

        // Pre-populate disk+memory thumbnail, markdown excerpt, and markdown memory cache while unlocked.
        let initialThumb = await cache.loadThumbnail(for: imageDoc)
        let initialExcerpt = await cache.loadMarkdownExcerpt(for: noteDoc)
        XCTAssertNotNil(initialThumb)
        XCTAssertEqual(initialExcerpt, "Secret Note\nConfidential body line.")

        var mdState = LeafspanMarkdownDocumentState()
        mdState.updateDraft("# Secret Note\nConfidential body line.")
        IPadMarkdownMemoryCache.shared.store(mdState, for: noteURL)
        XCTAssertNotNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))

        // Wait deterministically for the background disk-write task, then verify it exists.
        await cache.flushPendingDiskTasks()
        let diskDir = try XCTUnwrap(cache.cacheDirectoryURL)
        var hash: UInt64 = 14695981039346656037
        for byte in imageDoc.id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let diskPrefix = String(hash, radix: 16) + "_"
        let entriesBeforeLock = (try? FileManager.default.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: nil)) ?? []
        let budget = LeafspanResourceGovernor.shared.currentBudget()
        XCTAssertTrue(
            entriesBeforeLock.contains(where: { $0.lastPathComponent.hasPrefix(diskPrefix) }),
            "Expected disk thumbnail with prefix \(diskPrefix); budget=\(budget), entries=\(entriesBeforeLock.map(\.lastPathComponent))"
        )

        // Lock both items -> caches (including disk thumbnail) must be purged immediately.
        let controller = makeController()
        evaluator.nextResult = .authenticated
        let lockedImg = await controller.setNoteLocked(true, for: imageURL, title: "SecretPhoto")
        let lockedNote = await controller.setNoteLocked(true, for: noteURL, title: "SecretNote")
        XCTAssertTrue(lockedImg)
        XCTAssertTrue(lockedNote)
        cache.updateLockState(lockedPaths: controller.lockedNotePaths, unlockedPaths: controller.unlockedNotePaths)
        await cache.flushPendingDiskTasks()

        XCTAssertNil(cache.cachedImage(for: imageURL))
        XCTAssertNil(cache.cachedExcerpt(for: noteURL))
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))
        let entriesAfterLock = (try? FileManager.default.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertFalse(entriesAfterLock.contains(where: { $0.lastPathComponent.hasPrefix(diskPrefix) }))

        // Locked items must refuse to render/load thumbnails or excerpts while protected.
        let blockedThumb = await cache.loadThumbnail(for: imageDoc)
        let blockedExcerpt = await cache.loadMarkdownExcerpt(for: noteDoc)
        XCTAssertNil(blockedThumb)
        XCTAssertNil(blockedExcerpt)

        // Unlock for session -> memory preview works, but disk thumbnail must NEVER be persisted for locked notes.
        let unlockedImg = await controller.unlockNote(at: imageURL, title: "SecretPhoto")
        XCTAssertTrue(unlockedImg)
        cache.updateLockState(lockedPaths: controller.lockedNotePaths, unlockedPaths: controller.unlockedNotePaths)
        let sessionThumb = await cache.loadThumbnail(for: imageDoc)
        XCTAssertNotNil(sessionThumb)
        await cache.flushPendingDiskTasks()
        let entriesDuringSession = (try? FileManager.default.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertFalse(entriesDuringSession.contains(where: { $0.lastPathComponent.hasPrefix(diskPrefix) }))

        // Relocking session purges in-memory thumbnail again.
        controller.lockNoteNow(imageURL)
        cache.updateLockState(lockedPaths: controller.lockedNotePaths, unlockedPaths: controller.unlockedNotePaths)
        XCTAssertNil(cache.cachedImage(for: imageURL))
    }

    func testEmbeddedImagePrivacyLoaderBlocksLockedImagesAndAllowsUnlockedOnes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-embed-img-lock-\(UUID().uuidString)", isDirectory: true)
        let assetsDir = root.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        IPadLocalImageCache.removeAll()
        defer {
            IPadLocalImageCache.removeAll()
            try? FileManager.default.removeItem(at: root)
        }

        let noteURL = root.appendingPathComponent("Overview.md").standardizedFileURL
        let secretImageURL = assetsDir.appendingPathComponent("SecretDiagram.png").standardizedFileURL
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80))
        let pngData = renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        try pngData.write(to: secretImageURL)
        try Data("# Overview\n![Diagram](assets/SecretDiagram.png)".utf8).write(to: noteURL)

        let canonicalImagePath = secretImageURL.resolvingSymlinksInPath().standardizedFileURL.path
        let lockedResult = IPadLocalImageResolver.loadImageRespectingPrivacy(
            path: "assets/SecretDiagram.png",
            noteURL: noteURL,
            workspaceRoot: root,
            protectedPaths: [canonicalImagePath]
        )
        if case .locked(let resolved) = lockedResult {
            XCTAssertEqual(resolved.standardizedFileURL.path, canonicalImagePath)
        } else {
            XCTFail("Expected .locked result for protected embedded image, got \(lockedResult)")
        }

        let unlockedResult = IPadLocalImageResolver.loadImageRespectingPrivacy(
            path: "assets/SecretDiagram.png",
            noteURL: noteURL,
            workspaceRoot: root,
            protectedPaths: []
        )
        if case .image(let img) = unlockedResult {
            XCTAssertGreaterThan(img.size.width, 0)
        } else {
            XCTFail("Expected .image result when unlocked, got \(unlockedResult)")
        }

        let remoteResult = IPadLocalImageResolver.loadImageRespectingPrivacy(
            path: "https://example.com/chart.png",
            noteURL: noteURL,
            workspaceRoot: root,
            protectedPaths: [canonicalImagePath]
        )
        if case .remote(let remoteURL) = remoteResult {
            XCTAssertEqual(remoteURL.absoluteString, "https://example.com/chart.png")
        } else {
            XCTFail("Expected .remote result for HTTPS image URL")
        }
    }

    func testPublishedTagIndexRedactsLockedTagsAndReconcilesOnLockAndUnlock() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-tagindex-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let secretURL = root.appendingPathComponent("Secret.md").standardizedFileURL
        let publicURL = root.appendingPathComponent("Public.md").standardizedFileURL
        try """
        ---
        classification: restricted
        ---
        # Secret
        #vaultonly #sharedtopic
        """.write(to: secretURL, atomically: true, encoding: .utf8)
        try """
        ---
        visibility: open
        ---
        # Public
        #sharedtopic #publiconly
        """.write(to: publicURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.contentProtectedNotePathsProvider = { [weak controller] in
            controller?.contentProtectedNotePaths ?? []
        }
        coordinator.openWorkspaceForUITest(root)

        for _ in 0..<50 where coordinator.tagIndex == .empty || coordinator.flattenedOpenableDocuments.count < 2 {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.flattenedOpenableDocuments.count, 2)

        // Published tagIndex must never expose locked-only tags, frontmatter keys, or inflate shared tag counts.
        let initialTagsByID = Dictionary(uniqueKeysWithValues: coordinator.tagIndex.tags.map { ($0.id, $0) })
        XCTAssertNil(initialTagsByID["vaultonly"])
        XCTAssertEqual(initialTagsByID["publiconly"]?.documentCount, 1)
        XCTAssertEqual(initialTagsByID["sharedtopic"]?.documentCount, 1)
        XCTAssertEqual(coordinator.tagIndex.frontmatterKeys, ["visibility"])
        XCTAssertNil(coordinator.tagIndex.metadata(forPath: secretURL.path))
        XCTAssertEqual(coordinator.wikiLinkCandidates.map(\.title), ["Public"])

        // Unlocking and reconciling exposes the note's tags & frontmatter immediately without disk re-scan.
        let unlocked = await controller.unlockNote(at: secretURL, title: "Secret")
        XCTAssertTrue(unlocked)
        coordinator.reconcileContentProtectionChange()

        let unlockedTagsByID = Dictionary(uniqueKeysWithValues: coordinator.tagIndex.tags.map { ($0.id, $0) })
        XCTAssertEqual(unlockedTagsByID["vaultonly"]?.documentCount, 1)
        XCTAssertEqual(unlockedTagsByID["sharedtopic"]?.documentCount, 2)
        XCTAssertEqual(coordinator.tagIndex.frontmatterKeys, ["classification", "visibility"])
        XCTAssertEqual(Set(coordinator.wikiLinkCandidates.map(\.title)), ["Public", "Secret"])

        // Relocking all notes immediately purges locked tags & frontmatter from published tagIndex.
        controller.lockAllNotesNow()
        coordinator.reconcileContentProtectionChange()

        let relockedTagsByID = Dictionary(uniqueKeysWithValues: coordinator.tagIndex.tags.map { ($0.id, $0) })
        XCTAssertNil(relockedTagsByID["vaultonly"])
        XCTAssertEqual(relockedTagsByID["sharedtopic"]?.documentCount, 1)
        XCTAssertEqual(coordinator.tagIndex.frontmatterKeys, ["visibility"])
        XCTAssertEqual(coordinator.wikiLinkCandidates.map(\.title), ["Public"])
        XCTAssertTrue(coordinator.documents(matchingTag: "vaultonly").isEmpty)
        XCTAssertTrue(coordinator.metadataSearchHits(for: "classification:restricted").isEmpty)

        // Direct policy filter handles symlinked/canonical path differences safely.
        let canonicalSecretPath = secretURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rawIndex = LeafspanTagIndex.build(fromContentsByPath: [
            secretURL.path: "#vaultonly",
            publicURL.path: "#publiconly"
        ])
        let symlinkFiltered = IPadLockedNotePrivacyPolicy.filterTagIndex(
            rawIndex,
            protectedPaths: [canonicalSecretPath]
        )
        XCTAssertEqual(symlinkFiltered.tags.map(\.id), ["publiconly"])
    }

    func testPDFStudyNoteAndCitedSourcePrivacyHelpersCoverSymlinksAndHandwrittenNotes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-study-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let lockedNote = root.appendingPathComponent("Secret - Notes.md").standardizedFileURL
        let lockedInk = root.appendingPathComponent("Secret - Notes.leafnote").standardizedFileURL
        let publicNote = root.appendingPathComponent("Public - Notes.md").standardizedFileURL
        try Data("# Secret\n".utf8).write(to: lockedNote)
        try FileManager.default.createDirectory(at: lockedInk, withIntermediateDirectories: true)
        try Data("# Public\n".utf8).write(to: publicNote)

        let symlinkNote = root.appendingPathComponent("Alias.md").standardizedFileURL
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: lockedNote)

        let protectedPaths: Set<String> = [
            lockedNote.resolvingSymlinksInPath().standardizedFileURL.path,
            lockedInk.resolvingSymlinksInPath().standardizedFileURL.path
        ]

        XCTAssertTrue(IPadLockedNotePrivacyPolicy.isProtectedStudyNote(lockedNote, protectedPaths: protectedPaths))
        XCTAssertTrue(IPadLockedNotePrivacyPolicy.isProtectedStudyNote(symlinkNote, protectedPaths: protectedPaths))
        XCTAssertTrue(IPadLockedNotePrivacyPolicy.isProtectedStudyNote(lockedInk, protectedPaths: protectedPaths))
        XCTAssertFalse(IPadLockedNotePrivacyPolicy.isProtectedStudyNote(publicNote, protectedPaths: protectedPaths))
        XCTAssertFalse(IPadLockedNotePrivacyPolicy.isProtectedStudyNote(nil, protectedPaths: protectedPaths))

        XCTAssertFalse(IPadLockedNotePrivacyPolicy.canMutateStudyNote(lockedNote, protectedPaths: protectedPaths))
        XCTAssertFalse(IPadLockedNotePrivacyPolicy.canMutateStudyNote(lockedInk, protectedPaths: protectedPaths))
        XCTAssertFalse(IPadLockedNotePrivacyPolicy.canMutateStudyNote(nil, protectedPaths: protectedPaths))
        XCTAssertTrue(IPadLockedNotePrivacyPolicy.canMutateStudyNote(publicNote, protectedPaths: protectedPaths))

        let filteredSources = IPadLockedNotePrivacyPolicy.filterNoteSources(
            [
                (url: lockedNote, title: "Secret - Notes"),
                (url: symlinkNote, title: "Alias"),
                (url: publicNote, title: "Public - Notes")
            ],
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(filteredSources.map(\.title), ["Public - Notes"])
    }

    func testOverlayWindowPolicyMapsStatesAndWindowLevelAboveAlerts() {
        XCTAssertEqual(
            IPadAppLockOverlayWindowPolicy.overlayMode(isLocked: false, isPrivacyShieldVisible: false),
            .hidden
        )
        XCTAssertEqual(
            IPadAppLockOverlayWindowPolicy.overlayMode(isLocked: false, isPrivacyShieldVisible: true),
            .privacyShield
        )
        XCTAssertEqual(
            IPadAppLockOverlayWindowPolicy.overlayMode(isLocked: true, isPrivacyShieldVisible: false),
            .locked
        )
        XCTAssertEqual(
            IPadAppLockOverlayWindowPolicy.overlayMode(isLocked: true, isPrivacyShieldVisible: true),
            .locked
        )

        XCTAssertFalse(IPadAppLockOverlayWindowPolicy.shouldPresentOverlayWindow(for: .hidden))
        XCTAssertTrue(IPadAppLockOverlayWindowPolicy.shouldPresentOverlayWindow(for: .privacyShield))
        XCTAssertTrue(IPadAppLockOverlayWindowPolicy.shouldPresentOverlayWindow(for: .locked))

        XCTAssertFalse(IPadAppLockOverlayWindowPolicy.shouldBecomeKeyWindow(for: .hidden))
        XCTAssertFalse(IPadAppLockOverlayWindowPolicy.shouldBecomeKeyWindow(for: .privacyShield))
        XCTAssertTrue(IPadAppLockOverlayWindowPolicy.shouldBecomeKeyWindow(for: .locked))

        XCTAssertGreaterThan(IPadAppLockOverlayWindowPolicy.overlayWindowLevel, .alert)
        XCTAssertFalse(IPadAppLockOverlayWindowPolicy.canReuseOverlayWindow(existingScene: nil, hostScene: nil))
    }

    func testDocumentInfoProtectionPolicyBlocksDetailsWhileContentProtected() {
        XCTAssertFalse(IPadDocumentInfoProtectionPolicy.shouldLoadDetails(isContentProtected: true))
        XCTAssertTrue(IPadDocumentInfoProtectionPolicy.shouldLoadDetails(isContentProtected: false))
    }

    func testAppLockWindowModifierMountsOverlayWindowAbovePresentedSheetsInLiveWindowScene() async {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else {
            return
        }

        defaults.set(true, forKey: IPadAppLockController.enabledKey)
        let controller = makeController()
        let appearance = IPadAppearanceStore()

        let hostWindow = UIWindow(windowScene: windowScene)
        let rootContent = Color.clear
            .modifier(IPadAppLockWindowModifier(appLock: controller, appearance: appearance))
        let rootVC = UIHostingController(rootView: rootContent)
        hostWindow.rootViewController = rootVC
        hostWindow.makeKeyAndVisible()
        defer {
            hostWindow.isHidden = true
            hostWindow.rootViewController = nil
        }

        let modalVC = UIViewController()
        modalVC.view.backgroundColor = .systemBackground
        rootVC.present(modalVC, animated: false)

        var overlayWindow: UIWindow?
        for _ in 0..<40 {
            await Task.yield()
            overlayWindow = windowScene.windows.first {
                $0.windowLevel == IPadAppLockOverlayWindowPolicy.overlayWindowLevel && !$0.isHidden
            }
            if overlayWindow != nil { break }
            try? await Task.sleep(for: .milliseconds(25))
        }

        guard let mountedOverlay = overlayWindow else {
            XCTFail("Expected window-level App Lock overlay UIWindow to appear above presented modals")
            return
        }
        let modalWindowLevel = modalVC.view.window?.windowLevel ?? .normal
        XCTAssertGreaterThan(mountedOverlay.windowLevel, modalWindowLevel)
        XCTAssertTrue(mountedOverlay.isKeyWindow)

        let unlocked = await controller.unlock()
        XCTAssertTrue(unlocked)

        var didHideOverlay = false
        for _ in 0..<40 {
            await Task.yield()
            if mountedOverlay.isHidden {
                didHideOverlay = true
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(didHideOverlay, "Overlay window must hide once App Lock unlocks")

        modalVC.dismiss(animated: false)
    }

    func testProtectedURLsAndUnlockHandleSymlinkedFolderAndNotePaths() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-symlink-\(UUID().uuidString)", isDirectory: true)
        let realFolder = tempRoot.appendingPathComponent("RealFolder", isDirectory: true)
        let symlinkFolder = tempRoot.appendingPathComponent("LinkFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: realFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let realNote = realFolder.appendingPathComponent("Secret.md")
        try "# Secret\n".write(to: realNote, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: symlinkFolder, withDestinationURL: realFolder)
        let symlinkNote = symlinkFolder.appendingPathComponent("Secret.md")

        let controller = makeController()
        let locked = await controller.setNoteLocked(true, for: realNote.resolvingSymlinksInPath(), title: "Secret")
        XCTAssertTrue(locked)
        XCTAssertTrue(controller.isNoteLocked(symlinkNote))

        let protectedInFolder = controller.protectedURLs(inFolder: symlinkFolder)
        XCTAssertEqual(protectedInFolder.count, 1)

        let folderDoc = LeafspanDocument(url: symlinkFolder, kind: .folder)
        let noteDoc = LeafspanDocument(url: realNote.resolvingSymlinksInPath(), kind: .markdown)
        let combined = controller.protectedDocumentURLs(in: [folderDoc, noteDoc])
        XCTAssertEqual(combined.count, 1)

        let unlocked = await controller.setNoteLocked(false, for: symlinkNote, title: "Secret")
        XCTAssertTrue(unlocked)
        XCTAssertFalse(controller.isNoteLocked(realNote))
        XCTAssertFalse(controller.isNoteLocked(symlinkNote))
    }

    func testReconcileLocationChangeRebasesSymlinkedFolderAndNotePaths() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-rebase-\(UUID().uuidString)", isDirectory: true)
        let realOldFolder = tempRoot.appendingPathComponent("OldReal", isDirectory: true)
        let symlinkOldFolder = tempRoot.appendingPathComponent("OldLink", isDirectory: true)
        let newFolder = tempRoot.appendingPathComponent("RenamedFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: realOldFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let realNote = realOldFolder.appendingPathComponent("Diary.md")
        try "# Diary\n".write(to: realNote, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: symlinkOldFolder, withDestinationURL: realOldFolder)

        let controller = makeController()
        _ = await controller.setNoteLocked(true, for: realNote.resolvingSymlinksInPath(), title: "Diary")
        _ = await controller.unlockNote(at: realNote.resolvingSymlinksInPath(), title: "Diary")
        XCTAssertTrue(controller.isNoteUnlockedForSession(realNote))

        controller.reconcileLocationChange(from: symlinkOldFolder, to: newFolder)
        let rebasedNote = newFolder.appendingPathComponent("Diary.md")
        XCTAssertFalse(controller.isNoteLocked(realNote))
        XCTAssertTrue(controller.isNoteLocked(rebasedNote))
        XCTAssertTrue(controller.isNoteUnlockedForSession(rebasedNote))
    }

    func testPerformAfterUnlockGatesMixedProtectedDocumentsAndDeduplicatesFolders() async {
        let controller = makeController()
        let folderURL = makeTestNoteURL("Vault").standardizedFileURL
        let lockedURL = folderURL.appendingPathComponent("Locked.md").standardizedFileURL
        let openURL = makeTestNoteURL("Public").standardizedFileURL
        let lockedDoc = LeafspanDocument(url: lockedURL, kind: .markdown)
        let folderDoc = LeafspanDocument(url: folderURL, kind: .folder, children: [lockedDoc])
        let openDoc = LeafspanDocument(url: openURL, kind: .markdown)

        _ = await controller.setNoteLocked(true, for: lockedURL, title: lockedDoc.name)
        let callsBefore = evaluator.evaluateCallCount

        XCTAssertEqual(controller.protectedDocumentURLs(in: [openDoc, folderDoc, lockedDoc]), [lockedURL])

        var didRunMove = false
        evaluator.nextResult = .cancelled
        controller.performAfterUnlock(forDocuments: [openDoc, folderDoc, lockedDoc], batchReason: "Unlock") {
            didRunMove = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(didRunMove)
        XCTAssertEqual(evaluator.evaluateCallCount, callsBefore + 1)

        evaluator.nextResult = .authenticated
        controller.performAfterUnlock(forDocuments: [openDoc, folderDoc, lockedDoc], batchReason: "Unlock") {
            didRunMove = true
        }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(didRunMove)
        XCTAssertEqual(evaluator.evaluateCallCount, callsBefore + 2)
        // One-shot move/batch/drop authorization must keep the note locked afterward.
        XCTAssertTrue(controller.isNoteContentProtected(lockedURL))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testExtractedPDFInheritsSourceAppLockAndMutationPolicyRespectsProtection() async throws {
        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-extract-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let lockedPDF = tempRoot.appendingPathComponent("Confidential.pdf")
        let extractedFromLocked = tempRoot.appendingPathComponent("Confidential-p1.pdf")
        let openPDF = tempRoot.appendingPathComponent("Public.pdf")
        let extractedFromOpen = tempRoot.appendingPathComponent("Public-p1.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: lockedPDF)
        try Data("%PDF-1.4\n".utf8).write(to: extractedFromLocked)
        try Data("%PDF-1.4\n".utf8).write(to: openPDF)
        try Data("%PDF-1.4\n".utf8).write(to: extractedFromOpen)

        workspace.openWorkspaceForUITest(tempRoot)

        XCTAssertTrue(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 2, isContentProtected: false, isExtracting: false))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 2, isContentProtected: true, isExtracting: false))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 2, isContentProtected: false, isExtracting: true))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 0, isContentProtected: false, isExtracting: false))

        XCTAssertTrue(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 2, isContentProtected: false, isExtracting: false))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 1, isContentProtected: false, isExtracting: false))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 2, isContentProtected: true, isExtracting: false))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 2, isContentProtected: false, isExtracting: true))

        let otherRoot = tempRoot.appendingPathComponent("OtherWorkspace", isDirectory: true)
        XCTAssertTrue(IPadPDFPageMutationPolicy.canCompleteExtraction(isCancelled: false, isContentProtected: false, expectedRoot: tempRoot, currentRoot: tempRoot))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canCompleteExtraction(isCancelled: true, isContentProtected: false, expectedRoot: tempRoot, currentRoot: tempRoot))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canCompleteExtraction(isCancelled: false, isContentProtected: true, expectedRoot: tempRoot, currentRoot: tempRoot))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canCompleteExtraction(isCancelled: false, isContentProtected: false, expectedRoot: tempRoot, currentRoot: otherRoot))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canCompleteExtraction(isCancelled: false, isContentProtected: false, expectedRoot: tempRoot, currentRoot: nil))

        _ = await controller.setNoteLocked(true, for: lockedPDF, title: "Confidential")
        XCTAssertTrue(controller.isNoteLocked(lockedPDF))
        XCTAssertFalse(controller.isNoteLocked(extractedFromLocked))

        IPadPDFPageMutationPolicy.registerExtractedPDF(
            at: extractedFromLocked,
            sourceURL: lockedPDF,
            appLock: controller,
            workspace: workspace
        )
        XCTAssertTrue(controller.isNoteLocked(extractedFromLocked))

        IPadPDFPageMutationPolicy.registerExtractedPDF(
            at: extractedFromOpen,
            sourceURL: openPDF,
            appLock: controller,
            workspace: workspace
        )
        XCTAssertFalse(controller.isNoteLocked(extractedFromOpen))

        let staleWorkspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-stale-workspace-\(UUID().uuidString)", isDirectory: true)
        let staleExtractURL = tempRoot.appendingPathComponent("StaleWorkspace-p1.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: staleExtractURL)
        IPadPDFPageMutationPolicy.registerExtractedPDF(
            at: staleExtractURL,
            sourceURL: openPDF,
            appLock: controller,
            workspace: workspace,
            expectedRoot: staleWorkspaceRoot
        )
        XCTAssertNil(workspace.document(at: staleExtractURL))
    }

    func testExternalMindMapImportInheritsAppLockGuardsProtectionAndPurgesCaches() async throws {
        let fm = FileManager.default
        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("leafspan-mindmap-import-lock-\(UUID().uuidString)", isDirectory: true)
        let folderURL = tempRoot.appendingPathComponent("Plans", isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer {
            IPadExternalMindMapImportDraftCache.shared.invalidateSubtree(url: tempRoot)
            try? fm.removeItem(at: tempRoot)
        }

        let lockedOPML = folderURL.appendingPathComponent("SecretPlan.opml")
        let openOPML = folderURL.appendingPathComponent("PublicPlan.opml")
        try Data("<opml version=\"2.0\"><head><title>Secret</title></head><body><outline text=\"Secret\"/></body></opml>".utf8)
            .write(to: lockedOPML)
        try Data("<opml version=\"2.0\"><head><title>Public</title></head><body><outline text=\"Public\"/></body></opml>".utf8)
            .write(to: openOPML)

        workspace.openWorkspaceForUITest(tempRoot)

        evaluator.nextResult = .authenticated
        let didLock = await controller.setNoteLocked(true, for: lockedOPML, title: "SecretPlan")
        XCTAssertTrue(didLock)
        XCTAssertTrue(controller.isNoteContentProtected(lockedOPML))

        // 1. Content-protected source refuses Markdown import before writing anything.
        do {
            _ = try await IPadExternalMindMapImportPolicy.performImportAsMarkdown(
                sourceURL: lockedOPML,
                markdown: "# Secret\n- Private\n",
                images: [],
                workspace: workspace,
                appLock: controller
            )
            XCTFail("Expected protected mind map import to fail")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadNoPermission)
        }
        XCTAssertFalse(fm.fileExists(atPath: folderURL.appendingPathComponent("SecretPlan.md").path))

        // 2. Unlock source for session, edit preview draft, then verify re-locking purges draft cache.
        evaluator.nextResult = .authenticated
        let didUnlock = await controller.unlockNote(at: lockedOPML, title: "SecretPlan")
        XCTAssertTrue(didUnlock)
        IPadExternalMindMapImportDraftCache.shared.save(
            markdown: "# Secret\n- Unsaved draft\n",
            baselineMarkdown: "# Secret\n",
            images: [],
            for: lockedOPML
        )
        XCTAssertNotNil(IPadExternalMindMapImportDraftCache.shared.draft(for: lockedOPML))

        controller.lockNoteNow(lockedOPML)
        XCTAssertNil(IPadExternalMindMapImportDraftCache.shared.draft(for: lockedOPML))

        // 3. Re-unlock and import as Markdown: inherits lock, clears draft cache, and registers document.
        evaluator.nextResult = .authenticated
        let didReunlock = await controller.unlockNote(at: lockedOPML, title: "SecretPlan")
        XCTAssertTrue(didReunlock)
        IPadExternalMindMapImportDraftCache.shared.save(
            markdown: "# Secret\n- Imported bullet\n",
            baselineMarkdown: "# Secret\n",
            images: [],
            for: lockedOPML
        )
        let lockedDest = try await IPadExternalMindMapImportPolicy.performImportAsMarkdown(
            sourceURL: lockedOPML,
            markdown: "# Secret\n- Imported bullet\n",
            images: [],
            workspace: workspace,
            appLock: controller
        )
        XCTAssertEqual(lockedDest.lastPathComponent, "SecretPlan.md")
        XCTAssertNil(IPadExternalMindMapImportDraftCache.shared.draft(for: lockedOPML))
        XCTAssertTrue(controller.isNoteLocked(lockedDest))
        XCTAssertFalse(controller.isNoteContentProtected(lockedDest))
        XCTAssertEqual(workspace.selectedDocument?.url.standardizedFileURL, lockedDest.standardizedFileURL)

        controller.lockAllNotesNow()
        XCTAssertTrue(controller.isNoteContentProtected(lockedDest))

        // 4. Unlocked source remains unlocked on import, and subtree cache invalidation clears folder drafts.
        IPadExternalMindMapImportDraftCache.shared.save(
            markdown: "# Public\n- Edited\n",
            baselineMarkdown: "# Public\n",
            images: [],
            for: openOPML
        )
        XCTAssertNotNil(IPadExternalMindMapImportDraftCache.shared.draft(for: openOPML))
        IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: folderURL)
        XCTAssertNil(IPadExternalMindMapImportDraftCache.shared.draft(for: openOPML))

        let openDest = try await IPadExternalMindMapImportPolicy.performImportAsMarkdown(
            sourceURL: openOPML,
            markdown: "# Public\n",
            images: [],
            workspace: workspace,
            appLock: controller
        )
        XCTAssertEqual(openDest.lastPathComponent, "PublicPlan.md")
        XCTAssertFalse(controller.isNoteLocked(openDest))
    }

    func testMindMapImportSkipsRegistrationOnWorkspaceSwitchAndPreservesLockInheritance() async throws {
        let fm = FileManager.default
        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        let rootA = fm.temporaryDirectory
            .appendingPathComponent("leafspan-mm-switch-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory
            .appendingPathComponent("leafspan-mm-switch-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            IPadExternalMindMapImportDraftCache.shared.invalidateSubtree(url: rootA)
            IPadExternalMindMapImportDraftCache.shared.invalidateSubtree(url: rootB)
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let opmlURL = rootA.appendingPathComponent("SwitchPlan.opml")
        try Data("<opml version=\"2.0\"><head><title>Switch</title></head><body><outline text=\"Switch\"/></body></opml>".utf8)
            .write(to: opmlURL)
        workspace.openWorkspaceForUITest(rootA)

        // Lock then unlock source so it is editable during the import window.
        evaluator.nextResult = .authenticated
        let didLock = await controller.setNoteLocked(true, for: opmlURL, title: "SwitchPlan")
        XCTAssertTrue(didLock)
        evaluator.nextResult = .authenticated
        let didUnlock = await controller.unlockNote(at: opmlURL, title: "SwitchPlan")
        XCTAssertTrue(didUnlock)
        IPadExternalMindMapImportDraftCache.shared.save(
            markdown: "# Switch\n- Body\n",
            baselineMarkdown: "# Switch\n",
            images: [],
            for: opmlURL
        )

        // Switch workspace concurrently while detached import write runs.
        async let importResult = IPadExternalMindMapImportPolicy.performImportAsMarkdown(
            sourceURL: opmlURL,
            markdown: "# Switch\n- Body\n",
            images: [],
            workspace: workspace,
            appLock: controller,
            expectedRoot: rootA
        )
        workspace.openWorkspaceForUITest(rootB)
        do {
            let destination = try await importResult
            XCTAssertTrue(fm.fileExists(atPath: destination.path))
            XCTAssertTrue(controller.isNoteLocked(destination))
            XCTAssertNil(IPadExternalMindMapImportDraftCache.shared.draft(for: opmlURL))
            XCTAssertEqual(workspace.root?.standardizedFileURL, rootB.standardizedFileURL)
            if workspace.selectedDocument?.url.standardizedFileURL == destination.standardizedFileURL {
                XCTFail("Expected switched workspace B not to select imported note from workspace A")
            }
        } catch is CancellationError {
            XCTAssertEqual(workspace.root?.standardizedFileURL, rootB.standardizedFileURL)
            XCTAssertTrue(controller.isNoteLocked(opmlURL))
            XCTAssertNotNil(IPadExternalMindMapImportDraftCache.shared.draft(for: opmlURL))
        }
    }

    func testShortNotesMergeInheritsAppLockAndGuardsProtectionAndWorkspaceSwitch() async throws {
        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        workspace.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }

        let rootA = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-short-merge-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-short-merge-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        let publicA = try IPadShortNoteService.createShortNote(
            body: "Public note alpha",
            tags: ["work"],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            workspaceRoot: rootA
        )
        let publicB = try IPadShortNoteService.createShortNote(
            body: "Public note beta",
            tags: ["work"],
            createdAt: Date(timeIntervalSince1970: 1_700_000_100),
            workspaceRoot: rootA
        )
        let secretNote = try IPadShortNoteService.createShortNote(
            body: "Confidential salary details",
            tags: ["private"],
            createdAt: Date(timeIntervalSince1970: 1_700_000_200),
            workspaceRoot: rootA
        )

        workspace.openWorkspaceForUITest(rootA)

        // 1. Unlocked + Unlocked merge stays unlocked and opens immediately.
        let unlockedOutcome = try await IPadShortNoteService.performMergeToLongNote(
            urls: [publicA, publicB],
            title: "Public Synthesis",
            workspaceRoot: rootA,
            workspace: workspace,
            appLock: controller
        )
        XCTAssertFalse(controller.isNoteLocked(unlockedOutcome.url))
        XCTAssertTrue(unlockedOutcome.shouldOpenImmediately)
        XCTAssertNotNil(workspace.document(at: unlockedOutcome.url))

        // 2. Lock one short note (stays content-protected after one-shot action auth).
        evaluator.nextResult = .authenticated
        _ = await controller.setNoteLocked(true, for: secretNote, title: "Secret")
        XCTAssertTrue(controller.isNoteContentProtected(secretNote))

        let protectedOutcome = try await IPadShortNoteService.performMergeToLongNote(
            urls: [publicA, secretNote],
            title: "Protected Synthesis",
            workspaceRoot: rootA,
            workspace: workspace,
            appLock: controller
        )
        XCTAssertTrue(controller.isNoteLocked(protectedOutcome.url))
        XCTAssertTrue(controller.isNoteContentProtected(protectedOutcome.url))
        XCTAssertFalse(protectedOutcome.shouldOpenImmediately)
        XCTAssertNotNil(workspace.document(at: protectedOutcome.url))

        // 3. Session-unlocked locked source + unlocked source keeps merged note locked on disk and unlocked in session.
        evaluator.nextResult = .authenticated
        let didUnlock = await controller.unlockNote(at: secretNote, title: "Secret")
        XCTAssertTrue(didUnlock)
        let sessionUnlockedOutcome = try await IPadShortNoteService.performMergeToLongNote(
            urls: [secretNote, publicB],
            title: "Session Synthesis",
            workspaceRoot: rootA,
            workspace: workspace,
            appLock: controller
        )
        XCTAssertTrue(controller.isNoteLocked(sessionUnlockedOutcome.url))
        XCTAssertFalse(controller.isNoteContentProtected(sessionUnlockedOutcome.url))
        XCTAssertTrue(sessionUnlockedOutcome.shouldOpenImmediately)

        // Mixed protected + session-unlocked fails closed.
        let mixedTarget = rootA.appendingPathComponent("Mixed Synthesis.md")
        try Data("mixed".utf8).write(to: mixedTarget)
        controller.inheritLockIfAnySourceLocked(
            sourceURLs: [sessionUnlockedOutcome.url, protectedOutcome.url],
            destinationURL: mixedTarget
        )
        XCTAssertTrue(controller.isNoteLocked(mixedTarget))
        XCTAssertTrue(controller.isNoteContentProtected(mixedTarget))

        controller.lockAllNotesNow()
        XCTAssertTrue(controller.isNoteContentProtected(sessionUnlockedOutcome.url))

        // 4. Workspace root mismatch cancels registration into the new workspace while still inheriting AppLock.
        workspace.openWorkspaceForUITest(rootB)
        do {
            _ = try await IPadShortNoteService.performMergeToLongNote(
                urls: [publicA, secretNote],
                title: "Stale Root Synthesis",
                workspaceRoot: rootA,
                workspace: workspace,
                appLock: controller
            )
            XCTFail("Expected CancellationError when workspace root no longer matches")
        } catch is CancellationError {
            let expectedStaleURL = rootA.appendingPathComponent("Stale Root Synthesis.md")
            XCTAssertTrue(FileManager.default.fileExists(atPath: expectedStaleURL.path))
            XCTAssertTrue(controller.isNoteLocked(expectedStaleURL))
            XCTAssertTrue(controller.isNoteContentProtected(expectedStaleURL))
            XCTAssertNil(workspace.document(at: expectedStaleURL))
        }
    }

    func testPerformDuplicateDocumentInheritsLockFlushesPendingEditsAndStaysProtected() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dup-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        workspace.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }

        let secretURL = root.appendingPathComponent("Secret Note.md").standardizedFileURL
        let initialText = "# Secret Note\nInitial body"
        try Data(initialText.utf8).write(to: secretURL)
        workspace.openWorkspaceForUITest(root)

        evaluator.nextResult = .authenticated
        let didLock = await controller.setNoteLocked(true, for: secretURL, title: "Secret Note")
        XCTAssertTrue(didLock)
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))

        let secretDoc = workspace.document(at: secretURL) ?? LeafspanDocument(url: secretURL, kind: .markdown)

        // Enqueue an in-flight Markdown save so performDuplicateDocument must flush it before copying.
        let updatedDraft = "# Secret Note\nUpdated secret body"
        let snapshot = LeafspanMarkdownDocumentState(
            fileURL: secretURL,
            draft: updatedDraft,
            diskModifiedAt: nil
        )
        IPadMarkdownSaveCoordinator.shared.enqueueSave(snapshot, for: secretURL)

        var duplicatedDoc: LeafspanDocument?
        let callsBefore = evaluator.evaluateCallCount
        evaluator.nextResult = .authenticated
        let authorized = await withCheckedContinuation { continuation in
            controller.performAfterUnlock(
                forDocuments: [secretDoc],
                batchReason: "Unlock Leafspan to view your notes."
            ) {
                Task { @MainActor in
                    duplicatedDoc = await IPadWorkspaceDocumentFactory.performDuplicateDocument(
                        secretDoc,
                        workspace: workspace,
                        appLock: controller
                    )
                    continuation.resume(returning: true)
                }
            }
        }
        XCTAssertTrue(authorized)
        XCTAssertEqual(evaluator.evaluateCallCount, callsBefore + 1)

        let copy = try XCTUnwrap(duplicatedDoc)
        let copyContent = try String(contentsOf: copy.url, encoding: .utf8)
        XCTAssertEqual(copyContent, updatedDraft)

        // One-shot duplication must keep BOTH source and copy locked & content-protected.
        XCTAssertTrue(controller.isNoteLocked(secretURL))
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertTrue(controller.isNoteLocked(copy.url))
        XCTAssertTrue(controller.isNoteContentProtected(copy.url))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testPromoteLockedShortNoteUsesOneShotProtectionAndPreservesLockAcrossWorkspaceSwitch() async throws {
        let rootA = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-promote-lock-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-promote-lock-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        workspace.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }

        let shortA = try IPadShortNoteService.createShortNote(
            body: "Confidential short note alpha",
            title: "Alpha Secret",
            tags: ["private"],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            workspaceRoot: rootA
        )
        let shortB = try IPadShortNoteService.createShortNote(
            body: "Confidential short note beta",
            title: "Beta Secret",
            tags: ["private"],
            createdAt: Date(timeIntervalSince1970: 1_700_000_100),
            workspaceRoot: rootA
        )

        workspace.openWorkspaceForUITest(rootA)

        evaluator.nextResult = .authenticated
        let lockedA = await controller.setNoteLocked(true, for: shortA, title: "Alpha Secret")
        let lockedB = await controller.setNoteLocked(true, for: shortB, title: "Beta Secret")
        XCTAssertTrue(lockedA)
        XCTAssertTrue(lockedB)
        XCTAssertTrue(controller.isNoteContentProtected(shortA))
        XCTAssertTrue(controller.isNoteContentProtected(shortB))

        // 1. One-shot promotion keeps promoted long note locked & content-protected and updates trash count.
        let docA = LeafspanDocument(url: shortA, kind: .markdown)
        evaluator.nextResult = .authenticated
        let promotedDoc = await withCheckedContinuation { (continuation: CheckedContinuation<LeafspanDocument?, Never>) in
            controller.performAfterUnlock(
                forDocuments: [docA],
                batchReason: "Unlock Leafspan to view your notes."
            ) {
                let authorizedEpoch = controller.protectionEpoch
                Task { @MainActor in
                    let result = await workspace.promoteShortNote(
                        docA,
                        selectImmediately: false,
                        appLock: controller,
                        wasOneShotAuthorized: true,
                        authorizedEpoch: authorizedEpoch
                    )
                    continuation.resume(returning: result)
                }
            }
        }
        let promoted = try XCTUnwrap(promotedDoc)
        XCTAssertTrue(FileManager.default.fileExists(atPath: promoted.url.path))
        XCTAssertTrue(controller.isNoteLocked(promoted.url))
        XCTAssertTrue(controller.isNoteContentProtected(promoted.url))
        XCTAssertFalse(controller.isNoteLocked(shortA))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
        XCTAssertEqual(workspace.trashedItemCount, 1)
        let trashed = workspace.trashedDocuments()
        XCTAssertEqual(trashed.count, 1)
        XCTAssertTrue(trashed[0].record.hasLockedContent)

        // 2. Switching workspace mid-promotion does not mutate rootB and preserves AppLock if rootA wrote the promoted note.
        let docB = LeafspanDocument(url: shortB, kind: .markdown)
        let promoteTask = Task { @MainActor in
            await workspace.promoteShortNote(docB, selectImmediately: false, appLock: controller)
        }
        await Task.yield()
        workspace.openWorkspaceForUITest(rootB)
        let staleResult = await promoteTask.value
        XCTAssertNil(staleResult)
        let expectedBetaLongURL = rootA.appendingPathComponent("Beta Secret.md").standardizedFileURL
        if FileManager.default.fileExists(atPath: expectedBetaLongURL.path) {
            XCTAssertTrue(controller.isNoteLocked(expectedBetaLongURL))
            XCTAssertTrue(controller.isNoteContentProtected(expectedBetaLongURL))
            XCTAssertFalse(controller.isNoteLocked(shortB))
        } else {
            XCTAssertTrue(controller.isNoteLocked(shortB))
            XCTAssertTrue(controller.isNoteContentProtected(shortB))
        }
        XCTAssertNil(workspace.document(at: expectedBetaLongURL))
    }

    func testPartitionDocumentsByProtectionDetectsLockedNotesAndFoldersWithLockedChildren() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-partition-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Projects", isDirectory: true)
        let emptyFolder = root.appendingPathComponent("EmptyFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let openURL = root.appendingPathComponent("Open.md")
        let secretInFolderURL = folder.appendingPathComponent("Secret.md")
        try "# Open".write(to: openURL, atomically: true, encoding: .utf8)
        try "# Secret".write(to: secretInFolderURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretInFolderURL, title: "Secret")
        XCTAssertTrue(locked)

        let openDoc = LeafspanDocument(url: openURL, kind: .markdown)
        let folderDoc = LeafspanDocument(url: folder, kind: .folder)
        let emptyFolderDoc = LeafspanDocument(url: emptyFolder, kind: .folder)

        let partitioned = controller.partitionDocumentsByProtection([openDoc, folderDoc, emptyFolderDoc])
        XCTAssertEqual(partitioned.unlocked.map(\.id), [openDoc.id, emptyFolderDoc.id])
        XCTAssertEqual(partitioned.protected.map(\.id), [folderDoc.id])
    }

    func testMixedDropCancelPreservesUnlockedMovesAndGuardsWorkspaceSwitch() async throws {
        let rootA = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mixed-drop-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mixed-drop-b-\(UUID().uuidString)", isDirectory: true)
        let inboxA = rootA.appendingPathComponent("Inbox", isDirectory: true)
        let inboxB = rootB.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inboxA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inboxB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        let openURL = rootA.appendingPathComponent("Open.md")
        let secretURL = rootA.appendingPathComponent("Secret.md")
        let secondSecretURL = rootA.appendingPathComponent("SecondSecret.md")
        try "# Open".write(to: openURL, atomically: true, encoding: .utf8)
        try "# Secret".write(to: secretURL, atomically: true, encoding: .utf8)
        try "# Second".write(to: secondSecretURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        workspace.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }
        workspace.openWorkspaceForUITest(rootA)

        evaluator.nextResult = .authenticated
        let locked1 = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        let locked2 = await controller.setNoteLocked(true, for: secondSecretURL, title: "SecondSecret")
        XCTAssertTrue(locked1)
        XCTAssertTrue(locked2)

        let openDoc = try await waitForDocument(at: openURL, in: workspace)
        let secretDoc = try await waitForDocument(at: secretURL, in: workspace)
        let secondSecretDoc = try await waitForDocument(at: secondSecretURL, in: workspace)

        let callsBefore1 = evaluator.evaluateCallCount
        // 1. Cancelling auth during mixed drop still moves unlocked note & reports toast.
        evaluator.nextResult = .cancelled
        var toasts: [String] = []
        let accepted = IPadLibraryBatchPolicy.performPartitionedDropMoves(
            moveDocs: [openDoc, secretDoc],
            importedCount: 0,
            destination: inboxA,
            destinationName: "Inbox",
            expectedRoot: rootA,
            workspace: workspace,
            appLock: controller,
            onShowToast: { toasts.append($0) }
        )
        XCTAssertTrue(accepted)
        await waitForAuthEvaluations(atLeast: callsBefore1 + 1, controller: controller)

        XCTAssertFalse(FileManager.default.fileExists(atPath: openURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inboxA.appendingPathComponent("Open.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretURL.path))
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertEqual(toasts, ["Moved 1 item to Inbox"])

        // 2. Auth failure surfaces error message via toast.
        let callsBefore2 = evaluator.evaluateCallCount
        evaluator.nextResult = .failed("Biometry not recognized")
        toasts.removeAll()
        _ = IPadLibraryBatchPolicy.performPartitionedDropMoves(
            moveDocs: [secretDoc],
            importedCount: 0,
            destination: inboxA,
            destinationName: "Inbox",
            expectedRoot: rootA,
            workspace: workspace,
            appLock: controller,
            onShowToast: { toasts.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBefore2 + 1, controller: controller)
        XCTAssertEqual(toasts, ["Biometry not recognized"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretURL.path))

        // 3. Workspace switch during async auth aborts the pending protected drop move.
        let callsBefore3 = evaluator.evaluateCallCount
        evaluator.nextResult = .authenticated
        _ = IPadLibraryBatchPolicy.performPartitionedDropMoves(
            moveDocs: [secondSecretDoc],
            importedCount: 0,
            destination: inboxA,
            destinationName: "Inbox",
            expectedRoot: rootA,
            workspace: workspace,
            appLock: controller,
            onShowToast: { _ in }
        )
        workspace.openWorkspaceForUITest(rootB)
        await waitForAuthEvaluations(atLeast: callsBefore3 + 1, controller: controller)
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondSecretURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inboxA.appendingPathComponent("SecondSecret.md").path))
    }

    private func waitForDocument(
        at url: URL,
        in workspace: IPadWorkspaceCoordinator
    ) async throws -> LeafspanDocument {
        for _ in 0..<200 {
            if let doc = workspace.document(at: url) {
                return doc
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try XCTUnwrap(workspace.document(at: url))
    }

    private func waitForAuthEvaluations(
        atLeast expectedCount: Int,
        controller: IPadAppLockController
    ) async {
        for _ in 0..<100 {
            if evaluator.evaluateCallCount >= expectedCount && !controller.isAuthenticating {
                break
            }
            await Task.yield()
        }
        await Task.yield()
        await Task.yield()
    }

    func testMixedBatchMoveAndDeletePreserveUnlockedOperationsAndOneShotProtection() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mixed-batch-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let openMoveURL = root.appendingPathComponent("OpenMove.md")
        let openDeleteURL = root.appendingPathComponent("OpenDelete.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        try "# OpenMove".write(to: openMoveURL, atomically: true, encoding: .utf8)
        try "# OpenDelete".write(to: openDeleteURL, atomically: true, encoding: .utf8)
        try "# Secret".write(to: secretURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.lockedNotePathsProvider = { [weak controller] in controller?.lockedNotePaths ?? [] }
        workspace.contentProtectedNotePathsProvider = { [weak controller] in controller?.contentProtectedNotePaths ?? [] }
        workspace.openWorkspaceForUITest(root)

        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)

        let openMoveDoc = try await waitForDocument(at: openMoveURL, in: workspace)
        let openDeleteDoc = try await waitForDocument(at: openDeleteURL, in: workspace)
        let secretDoc = try await waitForDocument(at: secretURL, in: workspace)

        // 1. Mixed batch move cancelled -> unlocked moves & deselects, locked remains selected & unmoved.
        var selectedIDs: Set<String> = [openMoveDoc.id, secretDoc.id]
        var exitedSelection = false
        var moveToasts: [String] = []
        let callsBeforeMove = evaluator.evaluateCallCount
        evaluator.nextResult = .cancelled
        IPadLibraryBatchPolicy.performPartitionedBatchMove(
            [openMoveDoc, secretDoc],
            to: folder,
            workspace: workspace,
            appLock: controller,
            onProcessedDocumentIDs: { selectedIDs.subtract($0) },
            onExitSelectionMode: { exitedSelection = true },
            onShowToast: { moveToasts.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBeforeMove + 1, controller: controller)

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("OpenMove.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretURL.path))
        XCTAssertEqual(selectedIDs, [secretDoc.id])
        XCTAssertFalse(exitedSelection)
        XCTAssertEqual(moveToasts, ["Moved 1 items"])

        // 2. Mixed batch delete cancelled -> unlocked deletes & deselects, locked remains untouched.
        selectedIDs = [openDeleteDoc.id, secretDoc.id]
        exitedSelection = false
        var deleteToasts: [String] = []
        let callsBeforeDelete1 = evaluator.evaluateCallCount
        evaluator.nextResult = .cancelled
        IPadLibraryBatchPolicy.performPartitionedBatchDelete(
            [openDeleteDoc, secretDoc],
            workspace: workspace,
            appLock: controller,
            onProcessedDocumentIDs: { selectedIDs.subtract($0) },
            onExitSelectionMode: { exitedSelection = true },
            onShowToast: { deleteToasts.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBeforeDelete1 + 1, controller: controller)

        XCTAssertFalse(FileManager.default.fileExists(atPath: openDeleteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretURL.path))
        XCTAssertEqual(selectedIDs, [secretDoc.id])
        XCTAssertFalse(exitedSelection)
        XCTAssertEqual(workspace.trashedItemCount, 1)
        XCTAssertEqual(deleteToasts, ["Moved 1 items to Recently Deleted"])

        // 3. Authorizing remaining locked note completes batch delete and keeps one-shot lock hygiene.
        let callsBeforeDelete2 = evaluator.evaluateCallCount
        evaluator.nextResult = .authenticated
        IPadLibraryBatchPolicy.performPartitionedBatchDelete(
            [secretDoc],
            workspace: workspace,
            appLock: controller,
            onProcessedDocumentIDs: { selectedIDs.subtract($0) },
            onExitSelectionMode: { exitedSelection = true },
            onShowToast: { deleteToasts.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBeforeDelete2 + 1, controller: controller)

        XCTAssertFalse(FileManager.default.fileExists(atPath: secretURL.path))
        XCTAssertTrue(exitedSelection)
        XCTAssertEqual(workspace.trashedItemCount, 2)
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testCloudConflictResolutionAbortsWhenCanMutateBecomesFalse() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-conflict-abort-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let originalURL = root.appendingPathComponent("Notes.md")
        let conflictURL = root.appendingPathComponent("Notes 2.md")
        try "Original content\n".write(to: originalURL, atomically: true, encoding: .utf8)
        try "Conflict copy content\n".write(to: conflictURL, atomically: true, encoding: .utf8)

        let conflictItem = LeafspanCloudConflictItem(
            url: conflictURL,
            relativePath: "Notes 2.md",
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [conflictURL]
        )

        do {
            _ = try await IPadWorkspaceMaintenanceService.resolveCloudConflict(
                conflictItem,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictURL),
                workspaceRoot: root,
                canMutate: { false }
            )
            XCTFail("Expected ConflictResolutionError.aborted when canMutate returns false")
        } catch let error as IPadWorkspaceMaintenanceService.ConflictResolutionError {
            XCTAssertEqual(error, .aborted)
        }

        XCTAssertEqual(try String(contentsOf: originalURL, encoding: .utf8), "Original content\n")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "Conflict copy content\n")

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        do {
            _ = try await workspace.resolveCloudConflict(
                conflictItem,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictURL),
                canMutate: { false }
            )
            XCTFail("Expected workspace.resolveCloudConflict to abort when canMutate returns false")
        } catch let error as IPadWorkspaceMaintenanceService.ConflictResolutionError {
            XCTAssertEqual(error, .aborted)
        }

        XCTAssertEqual(try String(contentsOf: originalURL, encoding: .utf8), "Original content\n")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "Conflict copy content\n")
    }

    func testCloudConflictKeepBothFollowUpAndLockInheritance() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-conflict-keepboth-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let originalURL = root.appendingPathComponent("Notes.md")
        let conflictURL = LeafspanSafeFileWriter.uniqueConflictURL(for: originalURL, now: now)
        let keptURL = root.appendingPathComponent("Notes (Kept Copy).md")
        try "Original\n".write(to: originalURL, atomically: true, encoding: .utf8)
        try "Conflict\n".write(to: conflictURL, atomically: true, encoding: .utf8)
        try "Conflict\n".write(to: keptURL, atomically: true, encoding: .utf8)

        let item = LeafspanCloudConflictItem(
            url: conflictURL,
            relativePath: conflictURL.lastPathComponent,
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [conflictURL]
        )
        let followUp = IPadWorkspaceMaintenanceService.conflictResolutionFollowUp(
            item: item,
            strategy: .keepBoth,
            resultURL: keptURL
        )
        XCTAssertEqual(followUp.copyURL, conflictURL.standardizedFileURL)
        XCTAssertEqual(followUp.keptCopyURL, keptURL.standardizedFileURL)
        XCTAssertNil(followUp.restoredOriginalURL)

        let replaceFollowUp = IPadWorkspaceMaintenanceService.conflictResolutionFollowUp(
            item: item,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictURL),
            resultURL: nil
        )
        XCTAssertEqual(replaceFollowUp.copyURL, conflictURL.standardizedFileURL)
        XCTAssertNil(replaceFollowUp.keptCopyURL)
        XCTAssertEqual(replaceFollowUp.restoredOriginalURL, originalURL.standardizedFileURL)

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: conflictURL, title: "Notes 2")
        XCTAssertTrue(locked)
        controller.inheritLockIfAnySourceLocked(
            sourceURLs: [originalURL, conflictURL],
            destinationURL: keptURL
        )
        XCTAssertTrue(controller.isNoteLocked(keptURL))
        XCTAssertTrue(controller.contentProtectedNotePaths.contains(keptURL.standardizedFileURL.path))
    }

    func testTagEditorProtectionPolicyAndOneShotLibraryLaunch() async throws {
        // 1. Pure protection policy matrix
        XCTAssertFalse(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: false,
                isAppLocked: false,
                authorizedOneShotEpoch: nil,
                currentProtectionEpoch: 0
            )
        )
        XCTAssertTrue(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: true,
                isAppLocked: false,
                authorizedOneShotEpoch: nil,
                currentProtectionEpoch: 0
            )
        )
        XCTAssertFalse(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: true,
                isAppLocked: false,
                authorizedOneShotEpoch: 3,
                currentProtectionEpoch: 3
            )
        )
        XCTAssertTrue(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: true,
                isAppLocked: false,
                authorizedOneShotEpoch: 3,
                currentProtectionEpoch: 4
            )
        )
        XCTAssertTrue(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: true,
                isAppLocked: true,
                authorizedOneShotEpoch: 3,
                currentProtectionEpoch: 3
            )
        )

        // 2. End-to-end one-shot library tag launch + mid-flight workspace/lock guards
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-tags-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-tags-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let secretURL = rootA.appendingPathComponent("Secret.md")
        let publicURL = rootA.appendingPathComponent("Public.md")
        try "# Secret\n".write(to: secretURL, atomically: true, encoding: .utf8)
        try "# Public\n".write(to: publicURL, atomically: true, encoding: .utf8)

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(rootA)

        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)
        let epochAfterLock = controller.protectionEpoch

        let secretDoc = try await waitForDocument(at: secretURL, in: workspace)
        let publicDoc = try await waitForDocument(at: publicURL, in: workspace)

        // Cancelled auth does not open tag editor and keeps note protected.
        var openedTargets: [IPadLibraryTagEditorTarget] = []
        let callsBeforeCancel = evaluator.evaluateCallCount
        evaluator.nextResult = .cancelled
        IPadLibraryTagEditorLaunchPolicy.requestOpen(
            for: secretDoc,
            workspace: workspace,
            appLock: controller,
            onAuthorized: { openedTargets.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBeforeCancel + 1, controller: controller)
        XCTAssertTrue(openedTargets.isEmpty)
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)

        // Authenticated one-shot launch opens tag editor WITHOUT adding secretURL to unlockedNotePaths.
        let callsBeforeAllow = evaluator.evaluateCallCount
        evaluator.nextResult = .authenticated
        IPadLibraryTagEditorLaunchPolicy.requestOpen(
            for: secretDoc,
            workspace: workspace,
            appLock: controller,
            onAuthorized: { openedTargets.append($0) }
        )
        await waitForAuthEvaluations(atLeast: callsBeforeAllow + 1, controller: controller)
        XCTAssertEqual(openedTargets.count, 1)
        let target = try XCTUnwrap(openedTargets.first)
        XCTAssertEqual(target.document.id, secretDoc.id)
        XCTAssertEqual(target.expectedRoot, rootA.standardizedFileURL)
        XCTAssertEqual(target.oneShotAuthorizationEpoch, epochAfterLock)
        XCTAssertTrue(controller.isNoteContentProtected(secretURL))
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)

        // Policy allows tag editor while epoch matches, and revokes on foreground relock even when unlockedNotePaths is empty.
        XCTAssertFalse(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: controller.isNoteContentProtected(secretURL),
                isAppLocked: controller.isLocked,
                authorizedOneShotEpoch: target.oneShotAuthorizationEpoch,
                currentProtectionEpoch: controller.protectionEpoch
            )
        )
        controller.setAutoLockDelay(.immediately)
        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(5)
        controller.handleScenePhase(.active)
        XCTAssertGreaterThan(controller.protectionEpoch, epochAfterLock)
        XCTAssertTrue(
            IPadFileTagEditorProtectionPolicy.isContentProtected(
                isNoteContentProtected: controller.isNoteContentProtected(secretURL),
                isAppLocked: controller.isLocked,
                authorizedOneShotEpoch: target.oneShotAuthorizationEpoch,
                currentProtectionEpoch: controller.protectionEpoch
            )
        )

        // Unlocked note launches without a one-shot epoch.
        openedTargets.removeAll()
        IPadLibraryTagEditorLaunchPolicy.requestOpen(
            for: publicDoc,
            workspace: workspace,
            appLock: controller,
            onAuthorized: { openedTargets.append($0) }
        )
        XCTAssertEqual(openedTargets.count, 1)
        XCTAssertNil(openedTargets.first?.oneShotAuthorizationEpoch)

        // Workspace switch during async auth aborts tag editor presentation.
        openedTargets.removeAll()
        let callsBeforeSwitch = evaluator.evaluateCallCount
        evaluator.nextResult = .authenticated
        IPadLibraryTagEditorLaunchPolicy.requestOpen(
            for: secretDoc,
            workspace: workspace,
            appLock: controller,
            onAuthorized: { openedTargets.append($0) }
        )
        workspace.openWorkspaceForUITest(rootB)
        await waitForAuthEvaluations(atLeast: callsBeforeSwitch + 1, controller: controller)
        XCTAssertTrue(openedTargets.isEmpty)
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }

    func testDocumentInspectorAccessPolicyAndSplitFocusAppLockGuards() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-inspector-lock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        try "# Public\n".write(to: publicURL, atomically: true, encoding: .utf8)
        try "# Secret\n".write(to: secretURL, atomically: true, encoding: .utf8)

        let publicDoc = LeafspanDocument(url: publicURL, kind: .markdown, modifiedAt: Date())
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown, modifiedAt: Date())

        // 1. Pure policy matrix for switcher Document Info and Inspector presentation
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: true,
                isAppLocked: false
            )
        )
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: false,
                isAppLocked: true
            )
        )
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: false,
                isAppLocked: false
            )
        )

        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: nil,
                isContentProtected: false,
                isAppLocked: false
            )
        )
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: secretDoc,
                isContentProtected: true,
                isAppLocked: false
            )
        )
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: publicDoc,
                isContentProtected: false,
                isAppLocked: true
            )
        )
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: publicDoc,
                isContentProtected: false,
                isAppLocked: false
            )
        )

        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.shouldCloseInspector(
                inspector: .outline,
                inspectedDocument: secretDoc,
                isContentProtected: true,
                isAppLocked: true
            )
        )
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.shouldCloseInspector(
                inspector: .properties,
                inspectedDocument: secretDoc,
                isContentProtected: true,
                isAppLocked: false
            )
        )
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.shouldCloseInspector(
                inspector: .relationships,
                inspectedDocument: publicDoc,
                isContentProtected: false,
                isAppLocked: true
            )
        )
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.shouldCloseInspector(
                inspector: .properties,
                inspectedDocument: publicDoc,
                isContentProtected: false,
                isAppLocked: false
            )
        )

        // 2. Integration with IPadAppLockController and split-pane focus state
        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)

        let foundation = IPadWorkspaceFoundationState()
        foundation.activatePrimary(publicDoc)
        foundation.activateCompanion(secretDoc)
        foundation.focusPane(.companion)

        let focusedDoc = foundation.interaction.activeDocumentID == secretDoc.id ? secretDoc : publicDoc
        XCTAssertEqual(focusedDoc.id, secretDoc.id)
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: focusedDoc,
                isContentProtected: controller.isNoteContentProtected(focusedDoc.url),
                isAppLocked: controller.isLocked
            )
        )
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: controller.isNoteContentProtected(secretDoc.url),
                isAppLocked: controller.isLocked
            )
        )

        // Focusing unlocked primary restores inspector eligibility, while App Lock revokes it.
        foundation.focusPane(.primary)
        let primaryFocused = foundation.interaction.activeDocumentID == publicDoc.id ? publicDoc : secretDoc
        XCTAssertEqual(primaryFocused.id, publicDoc.id)
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.canPresentInspector(
                inspectedDocument: primaryFocused,
                isContentProtected: controller.isNoteContentProtected(primaryFocused.url),
                isAppLocked: controller.isLocked
            )
        )

        evaluator.nextResult = .authenticated
        let appLockEnabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(appLockEnabled)
        controller.lockNow()
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.shouldCloseInspector(
                inspector: .properties,
                inspectedDocument: primaryFocused,
                isContentProtected: controller.isNoteContentProtected(primaryFocused.url),
                isAppLocked: controller.isLocked
            )
        )
    }

    func testToolbarMenuAndSwitcherPolicyAcrossSplitFocusAndLockStates() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-split-menu-lock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        try "# Public\n".write(to: publicURL, atomically: true, encoding: .utf8)
        try "# Secret\n".write(to: secretURL, atomically: true, encoding: .utf8)

        let publicDoc = LeafspanDocument(url: publicURL, kind: .markdown, modifiedAt: Date())
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown, modifiedAt: Date())

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(locked)

        // 1. Unlocked primary + locked companion focused: switcher hides Document Info;
        // toolbar offers unlock for companion, keeps primary export/share and split management,
        // and hides inspector actions.
        let unlockedPrimaryLockedCompanionTarget = IPadDocumentInspectorAccessPolicy.resolvedInspectorTarget(
            primary: publicDoc,
            inspected: secretDoc
        )
        XCTAssertEqual(unlockedPrimaryLockedCompanionTarget.id, secretDoc.id)
        XCTAssertFalse(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: controller.isNoteContentProtected(unlockedPrimaryLockedCompanionTarget.url),
                isAppLocked: controller.isLocked
            )
        )
        let menuA = IPadDocumentInspectorAccessPolicy.toolbarMenuVisibility(
            primary: publicDoc,
            inspectedDocument: secretDoc,
            hasEligibleCompanions: true,
            isSplit: true,
            isPrimaryContentProtected: controller.isNoteContentProtected(publicDoc.url),
            isInspectorTargetContentProtected: controller.isNoteContentProtected(unlockedPrimaryLockedCompanionTarget.url),
            isAppLocked: controller.isLocked
        )
        XCTAssertEqual(menuA.unlockTarget?.id, secretDoc.id)
        XCTAssertTrue(menuA.showsPrimaryContentActions)
        XCTAssertTrue(menuA.showsSplitManagement)
        XCTAssertFalse(menuA.showsInspectorActions)

        // 2. Locked primary + unlocked companion focused: switcher shows Document Info for companion;
        // toolbar offers unlock for primary, keeps split management and companion inspector actions,
        // while still blocking primary export/share.
        let lockedPrimaryUnlockedCompanionTarget = IPadDocumentInspectorAccessPolicy.resolvedInspectorTarget(
            primary: secretDoc,
            inspected: publicDoc
        )
        XCTAssertEqual(lockedPrimaryUnlockedCompanionTarget.id, publicDoc.id)
        XCTAssertTrue(
            IPadDocumentInspectorAccessPolicy.canShowDocumentInfoInSwitcher(
                isCurrentContentProtected: controller.isNoteContentProtected(lockedPrimaryUnlockedCompanionTarget.url),
                isAppLocked: controller.isLocked
            )
        )
        let menuB = IPadDocumentInspectorAccessPolicy.toolbarMenuVisibility(
            primary: secretDoc,
            inspectedDocument: publicDoc,
            hasEligibleCompanions: true,
            isSplit: true,
            isPrimaryContentProtected: controller.isNoteContentProtected(secretDoc.url),
            isInspectorTargetContentProtected: controller.isNoteContentProtected(lockedPrimaryUnlockedCompanionTarget.url),
            isAppLocked: controller.isLocked
        )
        XCTAssertEqual(menuB.unlockTarget?.id, secretDoc.id)
        XCTAssertFalse(menuB.showsPrimaryContentActions)
        XCTAssertTrue(menuB.showsSplitManagement)
        XCTAssertTrue(menuB.showsInspectorActions)

        // 3. Single-pane locked note hides split management, primary actions, and inspector actions.
        let menuSingleLocked = IPadDocumentInspectorAccessPolicy.toolbarMenuVisibility(
            primary: secretDoc,
            inspectedDocument: nil,
            hasEligibleCompanions: true,
            isSplit: false,
            isPrimaryContentProtected: true,
            isInspectorTargetContentProtected: true,
            isAppLocked: false
        )
        XCTAssertEqual(menuSingleLocked.unlockTarget?.id, secretDoc.id)
        XCTAssertFalse(menuSingleLocked.showsPrimaryContentActions)
        XCTAssertFalse(menuSingleLocked.showsSplitManagement)
        XCTAssertFalse(menuSingleLocked.showsInspectorActions)

        // 4. Global App Lock suppresses all content, split, and inspector actions.
        let menuGlobalLocked = IPadDocumentInspectorAccessPolicy.toolbarMenuVisibility(
            primary: publicDoc,
            inspectedDocument: publicDoc,
            hasEligibleCompanions: true,
            isSplit: true,
            isPrimaryContentProtected: false,
            isInspectorTargetContentProtected: false,
            isAppLocked: true
        )
        XCTAssertFalse(menuGlobalLocked.showsPrimaryContentActions)
        XCTAssertFalse(menuGlobalLocked.showsSplitManagement)
        XCTAssertFalse(menuGlobalLocked.showsInspectorActions)
    }

    func testLibraryContextMenuLockToggleSurfacesAuthErrorAndIgnoresCancel() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-lock-toggle-error-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Note.md")
        try "# Note\n".write(to: noteURL, atomically: true, encoding: .utf8)
        let doc = LeafspanDocument(url: noteURL, kind: .markdown, modifiedAt: Date())

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        let controller = makeController()

        // 1. User cancel should not surface an alert error.
        evaluator.nextResult = .cancelled
        await IPadLibraryLockTogglePolicy.performToggleLock(for: doc, workspace: workspace, appLock: controller)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertNil(workspace.errorMessage)

        // 2. Biometry / auth failure must surface lastErrorMessage in workspace.errorMessage.
        evaluator.nextResult = .failed("Biometry not recognized")
        await IPadLibraryLockTogglePolicy.performToggleLock(for: doc, workspace: workspace, appLock: controller)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertEqual(workspace.errorMessage, "Biometry not recognized")

        // 3. Unavailable device auth must also surface the capability message.
        workspace.errorMessage = nil
        evaluator.available = false
        evaluator.unavailableMessage = "Passcode required"
        await IPadLibraryLockTogglePolicy.performToggleLock(for: doc, workspace: workspace, appLock: controller)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertEqual(workspace.errorMessage, "Passcode required")

        // 4. Switching workspaces during auth must not leak errorMessage onto the new workspace.
        let otherRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-lock-toggle-other-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: otherRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: otherRoot) }
        workspace.errorMessage = nil
        evaluator.available = true
        evaluator.unavailableMessage = nil
        evaluator.nextResult = .failed("Biometry failed after switch")
        evaluator.onEvaluate = {
            await MainActor.run {
                workspace.openWorkspaceForUITest(otherRoot)
            }
        }
        await IPadLibraryLockTogglePolicy.performToggleLock(for: doc, workspace: workspace, appLock: controller)
        evaluator.onEvaluate = nil
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertNil(workspace.errorMessage)
    }

    func testAssetStudyNoteAndCompanionPickersExcludeLockedDocumentsAndGuardMidFlightLock() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-picker-lock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let publicNoteURL = root.appendingPathComponent("Public.md")
        let secretNoteURL = root.appendingPathComponent("Secret.md")
        let publicSketchURL = root.appendingPathComponent("PublicSketch.leafnote")
        let secretSketchURL = root.appendingPathComponent("SecretSketch.leafnote")
        let publicImageURL = root.appendingPathComponent("PublicImage.png")
        let secretImageURL = root.appendingPathComponent("SecretImage.png")
        let pdfURL = root.appendingPathComponent("Paper.pdf")

        try "# Public\n".write(to: publicNoteURL, atomically: true, encoding: .utf8)
        try "# Secret\n".write(to: secretNoteURL, atomically: true, encoding: .utf8)
        try fm.createDirectory(at: publicSketchURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: secretSketchURL, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: publicImageURL)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: secretImageURL)
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let publicNote = LeafspanDocument(url: publicNoteURL, kind: .markdown, modifiedAt: Date())
        let secretNote = LeafspanDocument(url: secretNoteURL, kind: .markdown, modifiedAt: Date())
        let publicSketch = LeafspanDocument(url: publicSketchURL, kind: .handwritten, modifiedAt: Date())
        let secretSketch = LeafspanDocument(url: secretSketchURL, kind: .handwritten, modifiedAt: Date())
        let publicImage = LeafspanDocument(url: publicImageURL, kind: .image, modifiedAt: Date())
        let secretImage = LeafspanDocument(url: secretImageURL, kind: .image, modifiedAt: Date())
        let pdfDoc = LeafspanDocument(url: pdfURL, kind: .pdf, modifiedAt: Date())
        let allDocs = [publicNote, secretNote, publicSketch, secretSketch, publicImage, secretImage, pdfDoc]

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let lockedNote = await controller.setNoteLocked(true, for: secretNoteURL, title: "Secret")
        let lockedSketch = await controller.setNoteLocked(true, for: secretSketchURL, title: "SecretSketch")
        let lockedImage = await controller.setNoteLocked(true, for: secretImageURL, title: "SecretImage")
        XCTAssertTrue(lockedNote && lockedSketch && lockedImage)

        // 1. Asset picker only surfaces unlocked sketches and images.
        let assetsWhenLocked = IPadLockedNotePrivacyPolicy.eligibleInsertableAssets(
            from: allDocs,
            protectedPaths: controller.contentProtectedNotePaths
        )
        XCTAssertEqual(
            Set(assetsWhenLocked.map(\.url.standardizedFileURL)),
            [publicSketchURL.standardizedFileURL, publicImageURL.standardizedFileURL]
        )

        // 2. Companion picker excludes both current document and all locked documents.
        let companionsWhenLocked = IPadLockedNotePrivacyPolicy.eligibleCompanionDocuments(
            from: allDocs,
            excludingDocumentID: publicNote.id,
            protectedPaths: controller.contentProtectedNotePaths
        )
        XCTAssertEqual(
            Set(companionsWhenLocked.map(\.url.standardizedFileURL)),
            [publicSketchURL.standardizedFileURL, publicImageURL.standardizedFileURL, pdfURL.standardizedFileURL]
        )

        // 3. Study note picker & guard block protected notes and protected PDFs.
        let studyNotesWhenLocked = IPadLockedNotePrivacyPolicy.filterDocuments(
            [publicNote, secretNote],
            protectedPaths: controller.contentProtectedNotePaths
        )
        XCTAssertEqual(studyNotesWhenLocked.map(\.url.standardizedFileURL), [publicNoteURL.standardizedFileURL])
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canChooseStudyNote(
                pdfURL: pdfURL,
                studyNoteURL: secretNoteURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.canChooseStudyNote(
                pdfURL: pdfURL,
                studyNoteURL: publicNoteURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // 4. insertExistingAsset blocks protected target assets, protected source notes, and global App Lock.
        let foundation = IPadWorkspaceFoundationState()
        foundation.bindWorkspace(root: root, documents: allDocs, isFullScanComplete: true)
        foundation.activatePrimary(publicNote)

        var insertedSnippets: [String] = []
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            secretSketch,
            relativeTo: publicNoteURL,
            openInSplit: true,
            foundation: foundation,
            appLock: controller,
            appendSnippet: { insertedSnippets.append($0) }
        )
        XCTAssertTrue(insertedSnippets.isEmpty)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            publicSketch,
            relativeTo: secretNoteURL,
            openInSplit: true,
            foundation: foundation,
            appLock: controller,
            appendSnippet: { insertedSnippets.append($0) }
        )
        XCTAssertTrue(insertedSnippets.isEmpty)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Unlocking SecretSketch makes it eligible and insertable while global App Lock is unlocked.
        let unlockedSketch = await controller.unlockNote(at: secretSketchURL, title: "SecretSketch")
        XCTAssertTrue(unlockedSketch)
        let assetsAfterUnlock = IPadLockedNotePrivacyPolicy.eligibleInsertableAssets(
            from: allDocs,
            protectedPaths: controller.contentProtectedNotePaths
        )
        XCTAssertTrue(assetsAfterUnlock.contains(where: { $0.url.standardizedFileURL == secretSketchURL.standardizedFileURL }))

        let appLockEnabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(appLockEnabled)
        controller.lockNow()
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canOpenCompanion(
                targetURL: publicSketchURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.canChooseStudyNote(
                pdfURL: pdfURL,
                studyNoteURL: publicNoteURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            publicSketch,
            relativeTo: publicNoteURL,
            openInSplit: true,
            foundation: foundation,
            appLock: controller,
            appendSnippet: { insertedSnippets.append($0) }
        )
        XCTAssertTrue(insertedSnippets.isEmpty)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        // Unlocking global App Lock allows inserting public assets, while lockNow() keeps SecretSketch protected until re-unlocked.
        let unlockedApp = await controller.unlock()
        XCTAssertTrue(unlockedApp)
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            secretSketch,
            relativeTo: publicNoteURL,
            openInSplit: true,
            foundation: foundation,
            appLock: controller,
            appendSnippet: { insertedSnippets.append($0) }
        )
        XCTAssertTrue(insertedSnippets.isEmpty)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        let reUnlockedSketch = await controller.unlockNote(at: secretSketchURL, title: "SecretSketch")
        XCTAssertTrue(reUnlockedSketch)
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            secretSketch,
            relativeTo: publicNoteURL,
            openInSplit: true,
            foundation: foundation,
            appLock: controller,
            appendSnippet: { insertedSnippets.append($0) }
        )
        XCTAssertEqual(insertedSnippets, ["\n![[SecretSketch.leafnote]]\n"])
        XCTAssertEqual(foundation.interaction.companionDocumentID, secretSketch.id)
    }

    func testQuickOpenAndDocumentSwitcherHideAndGuardLockedCompanionSplitActions() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-split-guard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let unlockedOtherURL = root.appendingPathComponent("Other.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        try "# Public\n".write(to: publicURL, atomically: true, encoding: .utf8)
        try "# Other\n".write(to: unlockedOtherURL, atomically: true, encoding: .utf8)
        try "# Secret\n".write(to: secretURL, atomically: true, encoding: .utf8)

        let publicDoc = LeafspanDocument(url: publicURL, kind: .markdown, modifiedAt: Date())
        let otherDoc = LeafspanDocument(url: unlockedOtherURL, kind: .markdown, modifiedAt: Date())
        let secretDoc = LeafspanDocument(url: secretURL, kind: .markdown, modifiedAt: Date())

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let lockedSecret = await controller.setNoteLocked(true, for: secretURL, title: "Secret")
        XCTAssertTrue(lockedSecret)

        // 1. Quick Open hides Split View for locked candidate, allows unlocked candidate, blocks primary self-split.
        XCTAssertFalse(
            IPadQuickOpenSplitPolicy.canOpenInSplitView(
                selectedPrimary: publicDoc,
                candidate: secretDoc,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadQuickOpenSplitPolicy.canOpenInSplitView(
                selectedPrimary: publicDoc,
                candidate: otherDoc,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadQuickOpenSplitPolicy.canOpenInSplitView(
                selectedPrimary: publicDoc,
                candidate: publicDoc,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // 2. Document Switcher hides Set as Companion for locked rows, but keeps Close Companion when already active.
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: false,
                isCompanion: false,
                candidateURL: secretURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: false,
                isCompanion: true,
                candidateURL: secretURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: false,
                isCompanion: false,
                candidateURL: unlockedOtherURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: true,
                isCompanion: false,
                candidateURL: unlockedOtherURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // 3. Open Tabs Strip hides "Open in Split View" for locked tabs and active primary tab.
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
                tabID: secretDoc.id,
                activeDocumentID: publicDoc.id,
                tabURL: secretURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
                tabID: otherDoc.id,
                activeDocumentID: publicDoc.id,
                tabURL: unlockedOtherURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
                tabID: publicDoc.id,
                activeDocumentID: publicDoc.id,
                tabURL: publicURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // 4. Global App Lock hides split actions even for unlocked notes, and unlocking both restores eligibility.
        let enabledAppLock = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabledAppLock)
        controller.lockNow()
        XCTAssertFalse(
            IPadQuickOpenSplitPolicy.canOpenInSplitView(
                selectedPrimary: publicDoc,
                candidate: otherDoc,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: false,
                isCompanion: false,
                candidateURL: unlockedOtherURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertFalse(
            IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
                tabID: otherDoc.id,
                activeDocumentID: publicDoc.id,
                tabURL: unlockedOtherURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        let unlockedApp = await controller.unlock()
        let unlockedSecret = await controller.unlockNote(at: secretURL, title: "Secret")
        XCTAssertTrue(unlockedApp && unlockedSecret)
        XCTAssertTrue(
            IPadQuickOpenSplitPolicy.canOpenInSplitView(
                selectedPrimary: publicDoc,
                candidate: secretDoc,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: false,
                isCompanion: false,
                candidateURL: secretURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )
        XCTAssertTrue(
            IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
                tabID: secretDoc.id,
                activeDocumentID: publicDoc.id,
                tabURL: secretURL,
                isAppLocked: controller.isLocked,
                protectedPaths: controller.contentProtectedNotePaths
            )
        )

        // 5. Local Graph side-by-side and Leafnote split resolver refuse locked notes and global lock.
        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        let foundation = IPadWorkspaceFoundationState()
        controller.lockNoteNow(secretURL)
        IPadMarkdownPreviewActionRouter.handleFollowUp(
            .openGraphSideBySide(path: secretURL.path),
            workspace: workspace,
            foundation: foundation,
            appLock: controller,
            mode: .read,
            isLivePreviewEngine: false,
            setMode: { _ in },
            setScrollToHeadingID: { _ in }
        )
        XCTAssertNil(foundation.interaction.companionDocumentID)
        IPadMarkdownLinkResolver.splitLeafnote(secretDoc, foundation: foundation, appLock: controller)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        controller.lockNow()
        IPadMarkdownPreviewActionRouter.handleFollowUp(
            .openGraphSideBySide(path: unlockedOtherURL.path),
            workspace: workspace,
            foundation: foundation,
            appLock: controller,
            mode: .read,
            isLivePreviewEngine: false,
            setMode: { _ in },
            setScrollToHeadingID: { _ in }
        )
        XCTAssertNil(foundation.interaction.companionDocumentID)
        IPadMarkdownLinkResolver.splitLeafnote(otherDoc, foundation: foundation, appLock: controller)
        XCTAssertNil(foundation.interaction.companionDocumentID)

        let unlockedAppAgain = await controller.unlock()
        XCTAssertTrue(unlockedAppAgain)
        IPadMarkdownLinkResolver.splitLeafnote(otherDoc, foundation: foundation, appLock: controller)
        XCTAssertEqual(foundation.interaction.companionDocumentID, otherDoc.id)
    }

    @MainActor
    func testPerformProtectedShareFlushesAndGuardsWorkspaceAndRelock() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-share-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-share-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let noteURL = rootA.appendingPathComponent("Draft.md")
        try "# Initial".write(to: noteURL, atomically: true, encoding: .utf8)
        let doc = LeafspanDocument(url: noteURL, kind: .markdown, modifiedAt: Date())

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(rootA)
        let controller = makeController()
        evaluator.nextResult = .authenticated

        // 1. Unlocked note flushes pending edits before invoking share.
        var sharedURLs: [URL] = []
        var flushCount = 0
        IPadLockedNotePrivacyPolicy.performProtectedShare(
            for: doc,
            workspace: workspace,
            appLock: controller,
            flushPendingEdits: { flushedDoc in
                flushCount += 1
                try? "# Flushed".write(to: flushedDoc.url, atomically: true, encoding: .utf8)
            },
            share: { url in
                sharedURLs.append(url)
            }
        )
        for _ in 0..<20 where sharedURLs.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(flushCount, 1)
        XCTAssertEqual(sharedURLs.map(\.standardizedFileURL), [noteURL.standardizedFileURL])
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# Flushed")

        // 2. Workspace switch during flush aborts share.
        sharedURLs.removeAll()
        IPadLockedNotePrivacyPolicy.performProtectedShare(
            for: doc,
            workspace: workspace,
            appLock: controller,
            flushPendingEdits: { _ in
                workspace.openWorkspaceForUITest(rootB)
            },
            share: { url in
                sharedURLs.append(url)
            }
        )
        for _ in 0..<15 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(sharedURLs.isEmpty)

        // 3. Locking an open session-unlocked note mid-flush increments protectionEpoch and aborts share.
        workspace.openWorkspaceForUITest(rootA)
        let didLockNote = await controller.toggleNoteLock(for: noteURL, title: "Draft")
        XCTAssertTrue(didLockNote)
        let didUnlockNote = await controller.unlockNote(at: noteURL, title: "Draft")
        XCTAssertTrue(didUnlockNote)
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))
        sharedURLs.removeAll()
        IPadLockedNotePrivacyPolicy.performProtectedShare(
            for: doc,
            workspace: workspace,
            appLock: controller,
            flushPendingEdits: { flushedDoc in
                controller.lockNoteNow(flushedDoc.url)
            },
            share: { url in
                sharedURLs.append(url)
            }
        )
        for _ in 0..<15 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(sharedURLs.isEmpty)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))

        // 4. Protected note authenticates via one-shot auth, flushes, and shares without leaving note unlocked.
        evaluator.nextResult = .authenticated
        sharedURLs.removeAll()
        IPadLockedNotePrivacyPolicy.performProtectedShare(
            for: doc,
            workspace: workspace,
            appLock: controller,
            flushPendingEdits: { _ in },
            share: { url in
                sharedURLs.append(url)
            }
        )
        for _ in 0..<20 where sharedURLs.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(sharedURLs.map(\.standardizedFileURL), [noteURL.standardizedFileURL])
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
    }

    func testTagEditorSaveRunnerAndPoliciesGuardWorkspaceSwitchAppLockAndCancellation() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-tagsave-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-tagsave-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        // 1. Pure UI/mutation helper policies
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(expectedRoot: nil, currentRoot: rootB))
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(expectedRoot: rootA, currentRoot: rootA.standardizedFileURL))
        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(expectedRoot: rootA, currentRoot: rootB))
        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(expectedRoot: rootA, currentRoot: nil))

        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.shouldShowEmptyTagsPlaceholder(isLoadingTags: false, loadFailed: false, tags: []))
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.shouldShowEmptyTagsPlaceholder(isLoadingTags: false, loadFailed: true, tags: []))
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.shouldShowEmptyTagsPlaceholder(isLoadingTags: true, loadFailed: false, tags: []))
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.shouldShowEmptyTagsPlaceholder(isLoadingTags: false, loadFailed: false, tags: ["alpha"]))

        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.isEditingDisabled(isLoadingTags: true, loadFailed: false, isSaving: false))
        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.isEditingDisabled(isLoadingTags: false, loadFailed: true, isSaving: false))
        XCTAssertTrue(IPadFileTagEditorProtectionPolicy.isEditingDisabled(isLoadingTags: false, loadFailed: false, isSaving: true))
        XCTAssertFalse(IPadFileTagEditorProtectionPolicy.isEditingDisabled(isLoadingTags: false, loadFailed: false, isSaving: false))

        let noteURL = rootA.appendingPathComponent("TaggedNote.md").standardizedFileURL
        try "---\ntags: [initial]\n---\n\n# Note\nBody\n".write(to: noteURL, atomically: true, encoding: .utf8)

        var activeRoot: URL? = rootA
        var isProtected = false
        var restoredURLs: [URL] = []

        // 2. Happy path writes tags and posts restore notification.
        let okOutcome = try await IPadFileTagEditorSaveRunner.save(
            tags: ["alpha", "beta"],
            targetURL: noteURL,
            expectedRoot: rootA,
            currentRoot: { activeRoot },
            isContentProtected: { isProtected },
            flushPendingEdits: { _ in },
            postDidRestore: { restoredURLs.append($0) }
        )
        guard case .saved(let savedText) = okOutcome else {
            return XCTFail("Expected tag save to succeed")
        }
        XCTAssertTrue(savedText.contains("alpha"))
        XCTAssertTrue(savedText.contains("beta"))
        XCTAssertEqual(restoredURLs, [noteURL])
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: noteURL), ["alpha", "beta"])

        // 3. Workspace switch during flush aborts before disk write or restore notification.
        restoredURLs.removeAll()
        let switchOutcome = try await IPadFileTagEditorSaveRunner.save(
            tags: ["wrong-workspace"],
            targetURL: noteURL,
            expectedRoot: rootA,
            currentRoot: { activeRoot },
            isContentProtected: { isProtected },
            flushPendingEdits: { _ in activeRoot = rootB },
            postDidRestore: { restoredURLs.append($0) }
        )
        XCTAssertEqual(switchOutcome, .aborted)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: noteURL), ["alpha", "beta"])

        // 4. AppLock protection engaging during flush aborts before disk write or restore notification.
        activeRoot = rootA
        isProtected = false
        let lockOutcome = try await IPadFileTagEditorSaveRunner.save(
            tags: ["locked-leak"],
            targetURL: noteURL,
            expectedRoot: rootA,
            currentRoot: { activeRoot },
            isContentProtected: { isProtected },
            flushPendingEdits: { _ in isProtected = true },
            postDidRestore: { restoredURLs.append($0) }
        )
        XCTAssertEqual(lockOutcome, .aborted)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: noteURL), ["alpha", "beta"])

        // 5. Cancelling save task while queued behind an in-flight coordinator save prevents tag write.
        isProtected = false
        var loaded = try LeafspanMarkdownFileIO.load(from: noteURL)
        loaded.updateDraft(loaded.draft + "\nQueued line\n")
        _ = IPadMarkdownSaveCoordinator.shared.enqueueSave(loaded, for: noteURL)

        let saveTask = Task { @MainActor in
            try await IPadFileTagEditorSaveRunner.save(
                tags: ["cancelled-tag"],
                targetURL: noteURL,
                expectedRoot: rootA,
                currentRoot: { activeRoot },
                isContentProtected: { isProtected },
                flushPendingEdits: { _ in },
                postDidRestore: { restoredURLs.append($0) }
            )
        }
        saveTask.cancel()
        let cancelOutcome = try await saveTask.value
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: noteURL)
        XCTAssertEqual(cancelOutcome, .aborted)
        XCTAssertTrue(restoredURLs.isEmpty)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: noteURL), ["alpha", "beta"])
    }

    func testDocumentAccessProtectionCoversGlobalAppLockAndPDFStudyAndExtractionActions() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-applock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let openPDF = tempRoot.appendingPathComponent("Open.pdf")
        let lockedPDF = tempRoot.appendingPathComponent("Locked.pdf")
        let digestURL = tempRoot.appendingPathComponent("Open - Digest.md")
        let studyNoteURL = tempRoot.appendingPathComponent("Open - Notes.md")
        try Data("%PDF-1.4\n".utf8).write(to: openPDF)
        try Data("%PDF-1.4\n".utf8).write(to: lockedPDF)

        XCTAssertFalse(
            IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
                openPDF,
                isAppLocked: false,
                protectedPaths: []
            )
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
                openPDF,
                isAppLocked: true,
                protectedPaths: []
            )
        )
        XCTAssertTrue(
            IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
                lockedPDF,
                isAppLocked: false,
                protectedPaths: [lockedPDF.standardizedFileURL.path]
            )
        )

        XCTAssertFalse(
            IPadPDFPageMutationPolicy.canCompleteExtraction(
                isCancelled: false,
                isAppLocked: true,
                isContentProtected: false,
                expectedRoot: tempRoot,
                currentRoot: tempRoot
            )
        )

        let controller = makeController()
        let workspace = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        let annotations = IPadPDFAnnotationSession()
        workspace.openWorkspaceForUITest(tempRoot)

        _ = await controller.setAppLockEnabled(true)
        controller.lockNow()
        XCTAssertTrue(controller.isLocked)

        var choseStudyNote = false
        var reportedError: String?
        let blockedStudy = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: openPDF,
            kind: .markdown,
            workspace: workspace,
            foundation: foundation,
            appLock: controller,
            onChooseStudyNote: { _ in choseStudyNote = true },
            onError: { reportedError = $0 },
            create: {
                try Data("# Should Not Create\n".utf8).write(to: studyNoteURL)
                return studyNoteURL
            }
        )
        XCTAssertNil(blockedStudy)
        XCTAssertFalse(choseStudyNote)
        XCTAssertNil(reportedError)
        XCTAssertFalse(fm.fileExists(atPath: studyNoteURL.path))

        let blockedDigestTask = IPadPDFStudyNoteActionSupport.exportDigestMarkdown(
            "# Digest",
            to: digestURL,
            sourcePDFURL: openPDF,
            appLock: controller,
            workspace: workspace,
            annotations: annotations
        )
        XCTAssertNil(blockedDigestTask)
        XCTAssertFalse(fm.fileExists(atPath: digestURL.path))

        _ = await controller.unlock()
        XCTAssertFalse(controller.isLocked)

        let midflightLockedStudy = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: openPDF,
            kind: .markdown,
            workspace: workspace,
            foundation: foundation,
            appLock: controller,
            onChooseStudyNote: { _ in choseStudyNote = true },
            onError: { reportedError = $0 },
            create: {
                try Data("# Created Before Lock\n".utf8).write(to: studyNoteURL)
                controller.lockNow()
                return studyNoteURL
            }
        )
        XCTAssertNil(midflightLockedStudy)
        XCTAssertFalse(choseStudyNote)
        XCTAssertNil(reportedError)
    }

    func testLocalGraphBrokenLinkCreationInheritsLockAndGuardsProtectedState() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-local-graph-lock-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let openNoteURL = root.appendingPathComponent("OpenSource.md")
        let lockedNoteURL = root.appendingPathComponent("LockedSource.md")
        try Data("# Open\n\n[[OpenChild]]\n".utf8).write(to: openNoteURL)
        try Data("# Secret\n\n[[SecretChild]]\n".utf8).write(to: lockedNoteURL)

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let locked = await controller.toggleNoteLock(for: lockedNoteURL, title: "LockedSource")
        XCTAssertTrue(locked)
        XCTAssertTrue(controller.isNoteLocked(lockedNoteURL))

        // 1) Unlocked source creates an unlocked child note.
        let openChild = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
            rawTarget: "OpenChild",
            sourceURL: openNoteURL,
            workspaceRoot: root,
            appLock: controller
        )
        let unwrappedOpenChild = try XCTUnwrap(openChild)
        XCTAssertTrue(fm.fileExists(atPath: unwrappedOpenChild.path))
        XCTAssertFalse(controller.isNoteLocked(unwrappedOpenChild))

        // 2) Protected (locked + not session-unlocked) source must fail closed and create nothing.
        let blockedChildURL = root.appendingPathComponent("SecretChild.md")
        let blocked = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
            rawTarget: "SecretChild",
            sourceURL: lockedNoteURL,
            workspaceRoot: root,
            appLock: controller
        )
        XCTAssertNil(blocked)
        XCTAssertFalse(fm.fileExists(atPath: blockedChildURL.path))
        XCTAssertNil(
            IPadLocalGraphBrokenLinkPolicy.resolvedCenterRelativePath(
                centerURL: lockedNoteURL,
                focusedRelativePath: nil,
                workspaceRoot: root,
                protectedRelativePaths: ["LockedSource.md"]
            )
        )

        // 3) Session-unlocked locked source creates child note and inherits lock immediately.
        evaluator.nextResult = .authenticated
        let unlocked = await controller.unlockNote(at: lockedNoteURL, title: "LockedSource")
        XCTAssertTrue(unlocked)

        let inheritedChild = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
            rawTarget: "SecretChild",
            sourceURL: lockedNoteURL,
            workspaceRoot: root,
            appLock: controller
        )
        let unwrappedInherited = try XCTUnwrap(inheritedChild)
        XCTAssertTrue(fm.fileExists(atPath: unwrappedInherited.path))
        XCTAssertTrue(controller.isNoteLocked(unwrappedInherited))
        XCTAssertFalse(controller.isNoteContentProtected(unwrappedInherited))

        // Locking notes again must protect the inherited child note as well.
        controller.lockAllNotesNow()
        XCTAssertTrue(controller.isNoteContentProtected(unwrappedInherited))

        // 4) Global AppLock must also block follow-up selection and broken-link creation.
        _ = await controller.setAppLockEnabled(true)
        controller.lockNow()
        let globalBlocked = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
            rawTarget: "BlockedWhenLocked",
            sourceURL: openNoteURL,
            workspaceRoot: root,
            appLock: controller
        )
        XCTAssertNil(globalBlocked)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("BlockedWhenLocked.md").path))

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        let foundation = IPadWorkspaceFoundationState()
        XCTAssertNil(workspace.selectedDocument)
        IPadMarkdownPreviewActionRouter.handleFollowUp(
            .selectGraphDocument(path: openNoteURL.path),
            workspace: workspace,
            foundation: foundation,
            appLock: controller,
            sourceURL: openNoteURL,
            mode: .read,
            isLivePreviewEngine: true,
            setMode: { _ in },
            setScrollToHeadingID: { _ in }
        )
        XCTAssertNil(workspace.selectedDocument)
    }

    func testRootModalActionPolicyGuardsRenameDeleteAndAsyncCreationAgainstAppLockAndWorkspaceSwitch() async throws {
        let fm = FileManager.default
        let rootA = fm.temporaryDirectory.appendingPathComponent("leafspan-root-modal-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = fm.temporaryDirectory.appendingPathComponent("leafspan-root-modal-b-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: rootA)
            try? fm.removeItem(at: rootB)
        }

        let noteAURL = rootA.appendingPathComponent("Alpha.md")
        let lockedNoteAURL = rootA.appendingPathComponent("Secret.md")
        let folderAURL = rootA.appendingPathComponent("PrivateFolder", isDirectory: true)
        let nestedLockedURL = folderAURL.appendingPathComponent("NestedSecret.md")
        try fm.createDirectory(at: folderAURL, withIntermediateDirectories: true)
        try Data("# Alpha\n".utf8).write(to: noteAURL)
        try Data("# Secret\n".utf8).write(to: lockedNoteAURL)
        try Data("# NestedSecret\n".utf8).write(to: nestedLockedURL)

        let noteADoc = LeafspanDocument(url: noteAURL, kind: .markdown, modifiedAt: Date())
        let lockedNoteDoc = LeafspanDocument(url: lockedNoteAURL, kind: .markdown, modifiedAt: Date())
        let folderADoc = LeafspanDocument(url: folderAURL, kind: .folder, children: [
            LeafspanDocument(url: nestedLockedURL, kind: .markdown, modifiedAt: Date())
        ], modifiedAt: Date())

        let controller = makeController()
        evaluator.nextResult = .authenticated
        let didLockNote = await controller.toggleNoteLock(for: lockedNoteAURL, title: "Secret")
        let didLockNested = await controller.toggleNoteLock(for: nestedLockedURL, title: "NestedSecret")
        XCTAssertTrue(didLockNote)
        XCTAssertTrue(didLockNested)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(rootA)
        let foundation = IPadWorkspaceFoundationState()

        // 1) Locked note/folder rename fails closed without authorization, and succeeds when one-shot authorized unless protection epoch advances.
        let unauthorizedLockedNote = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: lockedNoteDoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: false
        )
        XCTAssertTrue(
            IPadRootModalActionPolicy.shouldDismissAuthorizedDocumentModal(
                unauthorizedLockedNote,
                currentRoot: workspace.root,
                isAppLocked: controller.isLocked,
                currentProtectionEpoch: controller.protectionEpoch,
                protectedDocumentURLs: controller.protectedDocumentURLs(in: [lockedNoteDoc])
            )
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.performProtectedRename(
                request: unauthorizedLockedNote,
                newName: "RenamedSecret",
                workspace: workspace,
                appLock: controller
            )
        )
        XCTAssertTrue(fm.fileExists(atPath: lockedNoteAURL.path))

        let unauthorizedLockedFolder = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: folderADoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: false
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.performProtectedRename(
                request: unauthorizedLockedFolder,
                newName: "RenamedFolder",
                workspace: workspace,
                appLock: controller
            )
        )
        XCTAssertTrue(fm.fileExists(atPath: folderAURL.path))

        let oneShotLockedNote = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: lockedNoteDoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: true
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.shouldDismissAuthorizedDocumentModal(
                oneShotLockedNote,
                currentRoot: workspace.root,
                isAppLocked: controller.isLocked,
                currentProtectionEpoch: controller.protectionEpoch,
                protectedDocumentURLs: controller.protectedDocumentURLs(in: [lockedNoteDoc])
            )
        )
        controller.lockAllNotesNow()
        XCTAssertTrue(
            IPadRootModalActionPolicy.shouldDismissAuthorizedDocumentModal(
                oneShotLockedNote,
                currentRoot: workspace.root,
                isAppLocked: controller.isLocked,
                currentProtectionEpoch: controller.protectionEpoch,
                protectedDocumentURLs: controller.protectedDocumentURLs(in: [lockedNoteDoc])
            )
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.performProtectedRename(
                request: oneShotLockedNote,
                newName: "RenamedAfterRelock",
                workspace: workspace,
                appLock: controller
            )
        )

        // 2) Workspace switch blocks rename even for an unlocked note.
        let unlockedAlphaRequest = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: noteADoc,
            expectedRoot: rootB,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: false
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.performProtectedRename(
                request: unlockedAlphaRequest,
                newName: "MovedAlpha",
                workspace: workspace,
                appLock: controller
            )
        )
        XCTAssertTrue(fm.fileExists(atPath: noteAURL.path))

        // 3) Global AppLock blocks rename, delete, and async creation helpers.
        let enabledAppLock = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabledAppLock)
        controller.lockNow()

        let unlockedRootARequest = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: noteADoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: false
        )
        XCTAssertFalse(
            IPadRootModalActionPolicy.performProtectedRename(
                request: unlockedRootARequest,
                newName: "LockedGlobalRename",
                workspace: workspace,
                appLock: controller
            )
        )
        XCTAssertTrue(fm.fileExists(atPath: noteAURL.path))

        IPadRootModalActionPolicy.performProtectedDelete(
            request: .init(document: noteADoc, expectedRoot: rootA),
            workspace: workspace,
            appLock: controller
        )
        XCTAssertTrue(fm.fileExists(atPath: noteAURL.path))

        await IPadRootModalActionPolicy.performAsyncCreateNote(
            title: "BlockedNote",
            parentURL: rootA,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        await IPadRootModalActionPolicy.performAsyncCreateMindMap(
            title: "BlockedMap",
            parentURL: rootA,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        await IPadRootModalActionPolicy.performAsyncCreateHandwritten(
            title: "BlockedSketch",
            canvasMode: .paged,
            paperPreset: .a4,
            orientation: .portrait,
            starterTemplate: .blank,
            parentURL: rootA,
            expectedRoot: rootA,
            workspace: workspace,
            appLock: controller
        )
        XCTAssertFalse(fm.fileExists(atPath: rootA.appendingPathComponent("BlockedNote.md").path))
        XCTAssertFalse(fm.fileExists(atPath: rootA.appendingPathComponent("BlockedMap.md").path))
        XCTAssertFalse(fm.fileExists(atPath: rootA.appendingPathComponent("BlockedSketch.leafnote").path))

        // 4) Stale expectedRoot blocks async creations and delete even when unlocked.
        let unlockedApp = await controller.unlock()
        XCTAssertTrue(unlockedApp)

        IPadRootModalActionPolicy.performProtectedDelete(
            request: .init(document: noteADoc, expectedRoot: rootB),
            workspace: workspace,
            appLock: controller
        )
        XCTAssertTrue(fm.fileExists(atPath: noteAURL.path))

        await IPadRootModalActionPolicy.performAsyncCreateNote(
            title: "WrongRootNote",
            parentURL: rootA,
            expectedRoot: rootB,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        XCTAssertFalse(fm.fileExists(atPath: rootA.appendingPathComponent("WrongRootNote.md").path))

        // 5) Unlocked and matching expectedRoot succeeds cleanly for rename, async create, and delete (including one-shot locked delete).
        let validAlphaRequest = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: noteADoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: false
        )
        XCTAssertTrue(
            IPadRootModalActionPolicy.performProtectedRename(
                request: validAlphaRequest,
                newName: "AlphaRenamed",
                workspace: workspace,
                appLock: controller
            )
        )
        let renamedURL = rootA.appendingPathComponent("AlphaRenamed.md")
        XCTAssertTrue(fm.fileExists(atPath: renamedURL.path))

        let validLockedRenameRequest = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
            document: lockedNoteDoc,
            expectedRoot: rootA,
            authorizedEpoch: controller.protectionEpoch,
            wasOneShotAuthorized: true
        )
        XCTAssertTrue(
            IPadRootModalActionPolicy.performProtectedRename(
                request: validLockedRenameRequest,
                newName: "SecretRenamed",
                workspace: workspace,
                appLock: controller
            )
        )
        let renamedSecretURL = rootA.appendingPathComponent("SecretRenamed.md")
        XCTAssertTrue(fm.fileExists(atPath: renamedSecretURL.path))

        await IPadRootModalActionPolicy.performAsyncCreateNote(
            title: "ValidNote",
            parentURL: rootA,
            expectedRoot: rootA,
            workspace: workspace,
            foundation: foundation,
            appLock: controller
        )
        let validNoteURL = rootA.appendingPathComponent("ValidNote.md")
        XCTAssertTrue(fm.fileExists(atPath: validNoteURL.path))

        let validDoc = LeafspanDocument(url: validNoteURL, kind: .markdown, modifiedAt: Date())
        IPadRootModalActionPolicy.performProtectedDelete(
            request: .init(document: validDoc, expectedRoot: rootA),
            workspace: workspace,
            appLock: controller
        )
        XCTAssertFalse(fm.fileExists(atPath: validNoteURL.path))

        let renamedSecretDoc = LeafspanDocument(url: renamedSecretURL, kind: .markdown, modifiedAt: Date())
        evaluator.nextResult = .authenticated
        IPadRootModalActionPolicy.performProtectedDelete(
            request: .init(document: renamedSecretDoc, expectedRoot: rootA),
            workspace: workspace,
            appLock: controller
        )
        for _ in 0..<20 where fm.fileExists(atPath: renamedSecretURL.path) {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(fm.fileExists(atPath: renamedSecretURL.path))
    }
}
