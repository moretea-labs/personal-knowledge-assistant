import CoreSpotlight
import Foundation
import LeafspanShared
import XCTest
@testable import Leafspan

private final class MockSpotlightIndexClient: IPadSpotlightIndexClient {
    var indexedBatches: [[CSSearchableItem]] = []
    var deletedIdentifierBatches: [[String]] = []
    var deletedDomainBatches: [[String]] = []

    func indexSearchableItems(_ items: [CSSearchableItem]) async throws {
        indexedBatches.append(items)
    }

    func deleteSearchableItems(withIdentifiers identifiers: [String]) async throws {
        deletedIdentifierBatches.append(identifiers)
    }

    func deleteSearchableItems(withDomainIdentifiers domainIdentifiers: [String]) async throws {
        deletedDomainBatches.append(domainIdentifiers)
    }
}

@MainActor
final class LeafspanIPadCoreSpotlightTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "com.leafspan.tests.spotlight.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testIdentifierCodecRoundTrip() {
        let url = URL(fileURLWithPath: "/Users/test/Vault/Notes/Architecture.md")
        let identifier = IPadSpotlightIdentifierCodec.identifier(for: url)
        XCTAssertTrue(identifier.hasPrefix(IPadSpotlightIdentifierCodec.identifierPrefix))
        XCTAssertEqual(IPadSpotlightIdentifierCodec.fileURL(from: identifier)?.path, url.standardizedFileURL.path)

        let activity = NSUserActivity(activityType: CSSearchableItemActionType)
        activity.userInfo = [CSSearchableItemActivityIdentifier: identifier]
        XCTAssertEqual(IPadSpotlightIdentifierCodec.documentURL(from: activity)?.path, url.standardizedFileURL.path)

        XCTAssertNil(IPadSpotlightIdentifierCodec.fileURL(from: "other-prefix:/tmp/a.md"))
    }

    func testSanitizedSnippetStripsFrontmatterAndMarkdownMarkers() {
        let md = """
        ---
        title: Secret
        tags: [work]
        ---
        # Heading One
        - First bullet point
        > Quoted thought
        ```swift
        ```
        Body text continues here.
        """
        let snippet = IPadSpotlightItemBuilder.sanitizedSnippet(from: md)
        XCTAssertEqual(snippet, "Heading One First bullet point Quoted thought Body text continues here.")
    }

    func testSanitizedSnippetStripsCRLFFrontmatterAndHandlesEOF() {
        let crlf = "---\r\ntitle: Private\r\ntags: [secret]\r\n---\r\n# Title\r\nBody line."
        XCTAssertEqual(IPadSpotlightItemBuilder.sanitizedSnippet(from: crlf), "Title Body line.")

        let onlyFrontmatter = "---\r\ntitle: Empty\r\n---"
        XCTAssertNil(IPadSpotlightItemBuilder.sanitizedSnippet(from: onlyFrontmatter))
    }

    func testSnippetProviderRunsOffMainThread() async {
        let client = MockSpotlightIndexClient()
        let defaults = makeDefaults()
        final class Flag: @unchecked Sendable {
            var ranOffMain = false
        }
        let flag = Flag()
        let indexer = IPadCoreSpotlightIndexer(
            client: client,
            defaults: defaults,
            snippetProvider: { _ in
                flag.ranOffMain = !Thread.isMainThread
                return "Background snippet"
            }
        )

        let root = URL(fileURLWithPath: "/tmp/vault")
        let doc = LeafspanDocument(url: root.appendingPathComponent("Bg.md"), kind: .markdown, modifiedAt: Date())
        await indexer.syncDocuments([doc], workspaceRoot: root, appLockEnabled: false)
        XCTAssertTrue(flag.ranOffMain)
        XCTAssertEqual(indexer.indexedCount, 1)
    }

    func testIncrementalSyncIndexesOnlyChangesAndDeletesRemoved() async {
        let client = MockSpotlightIndexClient()
        let defaults = makeDefaults()
        let indexer = IPadCoreSpotlightIndexer(
            client: client,
            defaults: defaults,
            snippetProvider: { _ in "Sample preview snippet" }
        )

        let root = URL(fileURLWithPath: "/tmp/vault")
        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 2000)
        let docA = LeafspanDocument(url: root.appendingPathComponent("Projects/Alpha.md"), kind: .markdown, modifiedAt: t1)
        let docB = LeafspanDocument(url: root.appendingPathComponent("Handbooks/Guide.pdf"), kind: .pdf, modifiedAt: t1)

        await indexer.syncDocuments([docA, docB], workspaceRoot: root, appLockEnabled: false)
        XCTAssertEqual(client.indexedBatches.count, 1)
        XCTAssertEqual(client.indexedBatches[0].count, 2)
        XCTAssertEqual(indexer.indexedCount, 2)

        // Unchanged sync should be a no-op
        await indexer.syncDocuments([docA, docB], workspaceRoot: root, appLockEnabled: false)
        XCTAssertEqual(client.indexedBatches.count, 1)
        XCTAssertTrue(client.deletedIdentifierBatches.isEmpty)

        // Modify A, remove B
        let docAModified = LeafspanDocument(url: docA.url, kind: .markdown, modifiedAt: t2)
        await indexer.syncDocuments([docAModified], workspaceRoot: root, appLockEnabled: false)
        XCTAssertEqual(client.indexedBatches.count, 2)
        XCTAssertEqual(client.indexedBatches[1].map(\.uniqueIdentifier), [IPadSpotlightIdentifierCodec.identifier(for: docA.url)])
        XCTAssertEqual(client.deletedIdentifierBatches.count, 1)
        XCTAssertEqual(client.deletedIdentifierBatches[0], [IPadSpotlightIdentifierCodec.identifier(for: docB.url)])
        XCTAssertEqual(indexer.indexedCount, 1)
    }

    func testAppLockEnabledClearsIndexForPrivacy() async {
        let client = MockSpotlightIndexClient()
        let defaults = makeDefaults()
        let indexer = IPadCoreSpotlightIndexer(client: client, defaults: defaults, snippetProvider: { _ in "Private" })

        let root = URL(fileURLWithPath: "/tmp/vault")
        let doc = LeafspanDocument(url: root.appendingPathComponent("Diary.md"), kind: .markdown, modifiedAt: Date())

        await indexer.syncDocuments([doc], workspaceRoot: root, appLockEnabled: false)
        XCTAssertEqual(indexer.indexedCount, 1)

        await indexer.syncDocuments([doc], workspaceRoot: root, appLockEnabled: true)
        XCTAssertTrue(indexer.isPausedForPrivacy)
        XCTAssertEqual(indexer.indexedCount, 0)
        XCTAssertEqual(client.deletedDomainBatches.last, [IPadSpotlightIdentifierCodec.domainIdentifier])
        XCTAssertEqual(client.indexedBatches.count, 1)
    }

    func testDisablingSpotlightClearsIndexAndSkipsIndexing() async {
        let client = MockSpotlightIndexClient()
        let defaults = makeDefaults()
        let indexer = IPadCoreSpotlightIndexer(client: client, defaults: defaults, snippetProvider: { _ in nil })

        let root = URL(fileURLWithPath: "/tmp/vault")
        let doc = LeafspanDocument(url: root.appendingPathComponent("Note.md"), kind: .markdown, modifiedAt: Date())

        indexer.setIndexingEnabled(false)
        await indexer.syncDocuments([doc], workspaceRoot: root, appLockEnabled: false)
        XCTAssertFalse(indexer.isPausedForPrivacy)
        XCTAssertEqual(indexer.indexedCount, 0)
        XCTAssertTrue(client.indexedBatches.isEmpty)
        XCTAssertEqual(client.deletedDomainBatches.last, [IPadSpotlightIdentifierCodec.domainIdentifier])
    }

    func testLockedNotesAreExcludedAndRemovedFromSpotlightIndex() async {
        let client = MockSpotlightIndexClient()
        let defaults = makeDefaults()
        let indexer = IPadCoreSpotlightIndexer(client: client, defaults: defaults, snippetProvider: { _ in "Snippet" })

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("leafspan-spotlight-lock")
        let publicDoc = LeafspanDocument(url: root.appendingPathComponent("Public.md"), kind: .markdown, modifiedAt: Date())
        let lockedDoc = LeafspanDocument(url: root.appendingPathComponent("Secret.md"), kind: .markdown, modifiedAt: Date())

        await indexer.syncDocuments([publicDoc, lockedDoc], workspaceRoot: root, appLockEnabled: false)
        XCTAssertEqual(indexer.indexedCount, 2)

        await indexer.syncDocuments(
            [publicDoc, lockedDoc],
            workspaceRoot: root,
            appLockEnabled: false,
            lockedNotePaths: [lockedDoc.url.standardizedFileURL.path]
        )
        XCTAssertEqual(indexer.indexedCount, 1)
        XCTAssertEqual(client.deletedIdentifierBatches.last, [IPadSpotlightIdentifierCodec.identifier(for: lockedDoc.url)])
    }

    func testDefaultMarkdownSnippetSkipsEvictedAndSymlinksAndDecodesCJKBoundary() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-spotlight-snippet-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Evicted .icloud placeholder without local file
        let evictedNoteURL = tempRoot.appendingPathComponent("Evicted.md")
        let placeholderURL = tempRoot.appendingPathComponent(".Evicted.md.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL)
        XCTAssertNil(IPadSpotlightItemBuilder.defaultMarkdownSnippet(at: evictedNoteURL))

        // 2. Symlink note is excluded from snippet extraction and Spotlight item creation
        let targetURL = tempRoot.appendingPathComponent("Target.md")
        try Data("# Target\nReal content.".utf8).write(to: targetURL)
        let symlinkURL = tempRoot.appendingPathComponent("Alias.md")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)
        XCTAssertNil(IPadSpotlightItemBuilder.defaultMarkdownSnippet(at: symlinkURL))
        let symlinkDoc = LeafspanDocument(url: symlinkURL, kind: .markdown, modifiedAt: Date())
        XCTAssertNil(IPadSpotlightItemBuilder.buildItem(for: symlinkDoc, workspaceRoot: tempRoot))

        // 3. 4KB prefix read splitting a 3-byte CJK character at byte 4096 still decodes cleanly
        let cjkNoteURL = tempRoot.appendingPathComponent("LongCJK.md")
        let prefix = "ab" + String(repeating: "汉", count: 1500) // 2 + 4500 bytes -> splits at 4096
        try Data(prefix.utf8).write(to: cjkNoteURL)
        let snippet = IPadSpotlightItemBuilder.defaultMarkdownSnippet(at: cjkNoteURL)
        XCTAssertNotNil(snippet)
        XCTAssertTrue(snippet?.hasPrefix("ab汉") == true)
    }

    func testColdStartPurgesLockedAndExternallyDeletedNotesWithoutShallowScanThrash() async {
        let defaults = makeDefaults()
        let root = URL(fileURLWithPath: "/tmp/leafspan-spotlight-cold-\(UUID().uuidString)", isDirectory: true)
        let topDoc = LeafspanDocument(url: root.appendingPathComponent("Top.md"), kind: .markdown, modifiedAt: Date())
        let deepDoc = LeafspanDocument(url: root.appendingPathComponent("Sub/Deep.md"), kind: .markdown, modifiedAt: Date())
        let secretDoc = LeafspanDocument(url: root.appendingPathComponent("Secret.md"), kind: .markdown, modifiedAt: Date())
        let goneDoc = LeafspanDocument(url: root.appendingPathComponent("Gone.md"), kind: .markdown, modifiedAt: Date())

        let client1 = MockSpotlightIndexClient()
        let indexer1 = IPadCoreSpotlightIndexer(client: client1, defaults: defaults, snippetProvider: { _ in "Snippet" })
        await indexer1.syncDocuments(
            [topDoc, deepDoc, secretDoc, goneDoc],
            workspaceRoot: root,
            appLockEnabled: false
        )
        XCTAssertEqual(indexer1.indexedCount, 4)

        // Simulate cold relaunch with Secret.md now locked and Gone.md deleted externally.
        let client2 = MockSpotlightIndexClient()
        let indexer2 = IPadCoreSpotlightIndexer(client: client2, defaults: defaults, snippetProvider: { _ in "Snippet" })
        let lockedPaths: Set<String> = [secretDoc.url.standardizedFileURL.path]

        // Phase 1 shallow scan (top-level only): purges locked note immediately, preserves Sub/Deep.md.
        await indexer2.syncDocuments(
            [topDoc, secretDoc],
            workspaceRoot: root,
            appLockEnabled: false,
            lockedNotePaths: lockedPaths,
            isFullScanComplete: false
        )
        XCTAssertEqual(client2.deletedIdentifierBatches.last, [IPadSpotlightIdentifierCodec.identifier(for: secretDoc.url)])
        XCTAssertEqual(indexer2.indexedCount, 3)

        // Phase 2 full scan: purges Gone.md while retaining Top.md and Sub/Deep.md.
        await indexer2.syncDocuments(
            [topDoc, deepDoc, secretDoc],
            workspaceRoot: root,
            appLockEnabled: false,
            lockedNotePaths: lockedPaths,
            isFullScanComplete: true
        )
        XCTAssertEqual(client2.deletedIdentifierBatches.last, [IPadSpotlightIdentifierCodec.identifier(for: goneDoc.url)])
        XCTAssertEqual(indexer2.indexedCount, 2)
    }

    func testSpotlightOpenResolutionWaitsDuringColdStartAndOpensWhenWorkspaceRestores() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-spotlight-open-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let noteURL = tempRoot.appendingPathComponent("Target.md")
        try Data("# Target".utf8).write(to: noteURL)

        let coordinator = IPadWorkspaceCoordinator()
        XCTAssertEqual(
            IPadSpotlightOpenResolution.evaluate(url: noteURL, in: coordinator),
            .waitForWorkspace
        )

        coordinator.openWorkspaceForUITest(tempRoot)
        switch IPadSpotlightOpenResolution.evaluate(url: noteURL, in: coordinator) {
        case .open(let doc):
            XCTAssertEqual(doc.url.standardizedFileURL.path, noteURL.standardizedFileURL.path)
        case .openCandidate(let candidateURL):
            XCTAssertEqual(candidateURL.standardizedFileURL.path, noteURL.standardizedFileURL.path)
        default:
            XCTFail("Expected Spotlight resolution to open restored note")
        }

        let missingURL = tempRoot.appendingPathComponent("Missing.md")
        // Before full scan finishes, missing item waits rather than dropping early; if scan completed, it drops.
        let resolution = IPadSpotlightOpenResolution.evaluate(url: missingURL, in: coordinator)
        if coordinator.hasCompletedFullScan && !coordinator.isLoadingWorkspace {
            XCTAssertEqual(resolution, .dropMissing)
        } else {
            XCTAssertEqual(resolution, .waitForWorkspace)
        }
    }
}
