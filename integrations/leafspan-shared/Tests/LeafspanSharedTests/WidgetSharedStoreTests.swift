import Foundation
import Testing
@testable import LeafspanShared

@Suite("Widget Shared Store & Deep Links")
struct WidgetSharedStoreTests {
    private func makeTempContainer(_ label: String = "widget-store-tests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeItem(
        id: String,
        tags: [String] = [],
        isPinned: Bool = false,
        date: Date = Date(timeIntervalSince1970: 1_766_000_000)
    ) -> LeafspanWidgetShortNoteItem {
        LeafspanWidgetShortNoteItem(
            id: id,
            relativePath: "Short Notes/\(id).md",
            title: "Title \(id)",
            preview: "Preview \(id)",
            tags: tags,
            isPinned: isPinned,
            createdAt: date,
            modifiedAt: date
        )
    }

    @Test("Parses deep links case-insensitively and rejects invalid schemes, hosts, or missing paths")
    func deepLinkParsingAndRejection() {
        #expect(LeafspanDeepLink.parse(URL(string: "LEAFSPAN://QUICK-CAPTURE")!) == .quickCapture)
        #expect(LeafspanDeepLink.parse(URL(string: "Leafspan://Voice-Capture")!) == .voiceCapture)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://SHORT-NOTES")!) == .shortNotes)
        #expect(
            LeafspanDeepLink.parse(URL(string: "Leafspan://Open?path=Notes/alpha.md")!)
                == .openDocument(relativePath: "Notes/alpha.md")
        )

        #expect(LeafspanDeepLink.parse(URL(string: "https://open?path=Notes/alpha.md")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://unknown")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?other=Notes/alpha.md")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?path=")!) == nil)
    }

    @Test("Normalizes backslashes and duplicate slashes while blocking traversal and null bytes")
    func deepLinkPathSanitization() {
        let backslashURL = LeafspanDeepLink.openDocumentURL(relativePath: "Notes\\Sub\\\\entry.md")
        #expect(LeafspanDeepLink.parse(backslashURL) == .openDocument(relativePath: "Notes/Sub/entry.md"))

        let redundantSlashURL = LeafspanDeepLink.openDocumentURL(relativePath: "Notes//Sub///entry.md")
        #expect(LeafspanDeepLink.parse(redundantSlashURL) == .openDocument(relativePath: "Notes/Sub/entry.md"))

        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "   ") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "/etc/passwd") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "\\Windows\\system.ini") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: ".") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "..") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "Notes\\..\\secret.md") == LeafspanDeepLink.shortNotesURL)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "Notes/a\0b.md") == LeafspanDeepLink.shortNotesURL)

        let encodedNull = URL(string: "leafspan://open?path=Notes/a%00b.md")!
        #expect(LeafspanDeepLink.parse(encodedNull) == nil)
        let encodedBackslashTraversal = URL(string: "leafspan://open?path=Notes%5C..%5Csecret.md")!
        #expect(LeafspanDeepLink.parse(encodedBackslashTraversal) == nil)
    }

    @Test("Filters snapshot strictly by pinned without unpinned fallback, case-insensitive tag, and clamped limit")
    func snapshotFilteringBoundaries() {
        let unpinnedItems = [
            makeItem(id: "a", tags: ["Work", "Swift"], isPinned: false),
            makeItem(id: "b", tags: ["daily"], isPinned: false),
            makeItem(id: "c", tags: ["swift", "iOS"], isPinned: false)
        ]
        let snapshot = LeafspanWidgetSnapshot(workspaceName: "Vault", items: unpinnedItems)

        // When no item is pinned, `pinned` must return empty rather than leaking unpinned notes.
        #expect(snapshot.filtered(source: "pinned", tag: nil, limit: 10).isEmpty)

        // Tag filtering trims whitespace, matches case-insensitively, and returns empty on miss.
        #expect(snapshot.filtered(source: "tag", tag: "  SWIFT  ", limit: 10).map(\.id) == ["a", "c"])
        #expect(snapshot.filtered(source: "tag", tag: "nonexistent", limit: 10).isEmpty)

        // Empty or nil tag leaves items unfiltered.
        #expect(snapshot.filtered(source: "tag", tag: "   ", limit: 10).map(\.id) == ["a", "b", "c"])
        #expect(snapshot.filtered(source: "tag", tag: nil, limit: 10).map(\.id) == ["a", "b", "c"])

        // Non-positive limits clamp to 1.
        #expect(snapshot.filtered(source: "latest", tag: nil, limit: 0).map(\.id) == ["a"])
        #expect(snapshot.filtered(source: "latest", tag: nil, limit: -5).map(\.id) == ["a"])

        // Unknown source behaves as unfiltered with limit applied.
        #expect(snapshot.filtered(source: "custom", tag: nil, limit: 2).map(\.id) == ["a", "b"])
    }

    @Test("Handles nil container cleanly across all shared-store operations")
    func nilContainerNoOps() throws {
        let snapshot = LeafspanWidgetSnapshot(workspaceName: "Vault", items: [makeItem(id: "a")])
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: nil) == nil)
        try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: nil)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: nil).isEmpty)
        try LeafspanWidgetSharedStore.appendOutbox(LeafspanWidgetOutboxEntry(id: "e1", body: "Hello"), to: nil)
        try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["e1"], in: nil)
        try LeafspanWidgetSharedStore.clearOutbox(in: nil)
    }

    @Test("Strips UTF-8 BOM and ignores corrupt snapshot JSON or directory target")
    func snapshotBomCorruptAndDirectory() throws {
        let container = try makeTempContainer("snapshot-boundaries")
        defer { try? FileManager.default.removeItem(at: container) }

        let snapshotURL = container.appendingPathComponent(LeafspanWidgetSharedStore.snapshotFilename)
        try Data("{corrupt".utf8).write(to: snapshotURL)
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: container) == nil)

        let expected = LeafspanWidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_766_000_000),
            workspaceName: "BOM Vault",
            items: [makeItem(id: "bom-1", tags: ["note"])]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let bomData = Data([0xEF, 0xBB, 0xBF]) + (try encoder.encode(expected))
        try bomData.write(to: snapshotURL)
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: container) == expected)

        try FileManager.default.removeItem(at: snapshotURL)
        try FileManager.default.createDirectory(at: snapshotURL, withIntermediateDirectories: true)
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: container) == nil)
    }

    @Test("Treats whitespace-only and BOM outbox properly, preserves corrupt backup, and removes empty outbox file")
    func outboxWhitespaceBomCorruptAndCleanup() throws {
        let container = try makeTempContainer("outbox-boundaries")
        defer { try? FileManager.default.removeItem(at: container) }

        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)

        // Missing file edge cases are safe no-ops.
        try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["missing"], in: container)
        try LeafspanWidgetSharedStore.clearOutbox(in: container)

        // Whitespace-only outbox with UTF-8 BOM parses as empty.
        try (Data([0xEF, 0xBB, 0xBF]) + Data("  \r\n\t ".utf8)).write(to: outboxURL)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)

        // Corrupt outbox causes removeOutboxEntries to throw fileReadCorruptFile.
        let corruptRaw = Data("not-valid-json".utf8)
        try corruptRaw.write(to: outboxURL)
        #expect(throws: CocoaError.self) {
            try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["e1"], in: container)
        }

        // appendOutbox preserves corrupt backup and writes the new valid entry.
        let first = LeafspanWidgetOutboxEntry(id: "e1", body: "Recovered entry", tags: ["inbox"])
        try LeafspanWidgetSharedStore.appendOutbox(first, to: container)
        let files = try FileManager.default.contentsOfDirectory(atPath: container.path)
        #expect(files.contains { $0.hasPrefix("short-notes-outbox.corrupt-") && $0.hasSuffix(".json") })
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).map(\.id) == ["e1"])

        // Empty ids set is a no-op.
        try LeafspanWidgetSharedStore.removeOutboxEntries(ids: [], in: container)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).count == 1)

        // Removing the last entry deletes the outbox file cleanly.
        try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["e1"], in: container)
        #expect(!FileManager.default.fileExists(atPath: outboxURL.path))
    }

    @Test("Round-trips deep links with spaces and CJK paths and trims surrounding whitespace")
    func deepLinkUnicodeAndTrimming() {
        let raw = "  Notes/学习 笔记/alpha.md  "
        let url = LeafspanDeepLink.openDocumentURL(relativePath: raw)
        #expect(LeafspanDeepLink.parse(url) == .openDocument(relativePath: "Notes/学习 笔记/alpha.md"))

        let dotSegment = LeafspanDeepLink.openDocumentURL(relativePath: "Notes/./alpha.md")
        #expect(dotSegment == LeafspanDeepLink.shortNotesURL)
        let encodedDot = URL(string: "leafspan://open?path=Notes/./alpha.md")!
        #expect(LeafspanDeepLink.parse(encodedDot) == nil)
    }

    @Test("Returns only pinned items when present and maps LeafspanShortNote fields accurately")
    func snapshotPinnedMatchAndNoteMapping() {
        let baseDate = Date(timeIntervalSince1970: 1_766_000_000)
        let items = [
            makeItem(id: "a", tags: ["work"], isPinned: false, date: baseDate),
            makeItem(id: "b", tags: ["work"], isPinned: true, date: baseDate),
            makeItem(id: "c", tags: ["personal"], isPinned: true, date: baseDate)
        ]
        let snapshot = LeafspanWidgetSnapshot(workspaceName: "Vault", items: items)
        #expect(snapshot.filtered(source: "pinned", tag: nil, limit: 10).map(\.id) == ["b", "c"])
        #expect(snapshot.filtered(source: "pinned", tag: nil, limit: 1).map(\.id) == ["b"])

        let note = LeafspanShortNote(
            id: "sn-1",
            relativePath: "Short Notes/sn-1.md",
            title: "Quick Idea",
            body: "Body line 1\nBody line 2",
            previewText: "Body line 1",
            tags: ["idea", "v15"],
            isPinned: true,
            createdAt: baseDate,
            modifiedAt: baseDate.addingTimeInterval(60),
            source: "widget"
        )
        let mapped = LeafspanWidgetShortNoteItem(from: note)
        #expect(mapped.id == note.id)
        #expect(mapped.relativePath == note.relativePath)
        #expect(mapped.title == note.title)
        #expect(mapped.preview == note.previewText)
        #expect(mapped.tags == note.tags)
        #expect(mapped.isPinned == true)
        #expect(mapped.createdAt == note.createdAt)
        #expect(mapped.modifiedAt == note.modifiedAt)
    }

    @Test("Deduplicates outbox IDs, removes partial subsets, and clears populated outbox")
    func outboxDeduplicationPartialRemovalAndClear() throws {
        let container = try makeTempContainer("outbox-lifecycle")
        defer { try? FileManager.default.removeItem(at: container) }

        let baseDate = Date(timeIntervalSince1970: 1_766_000_000)
        let e1 = LeafspanWidgetOutboxEntry(id: "e1", body: "First", tags: ["a"], createdAt: baseDate, source: "widget")
        let e1Duplicate = LeafspanWidgetOutboxEntry(id: "e1", body: "Should be ignored", tags: ["b"], createdAt: baseDate, source: "widget")
        let e2 = LeafspanWidgetOutboxEntry(id: "e2", body: "Second", tags: ["c"], createdAt: baseDate.addingTimeInterval(10), source: "shortcut")
        let e3 = LeafspanWidgetOutboxEntry(id: "e3", body: "Third", tags: [], createdAt: baseDate.addingTimeInterval(20), source: "widget")

        try LeafspanWidgetSharedStore.appendOutbox(e1, to: container)
        try LeafspanWidgetSharedStore.appendOutbox(e1Duplicate, to: container)
        try LeafspanWidgetSharedStore.appendOutbox(e2, to: container)
        try LeafspanWidgetSharedStore.appendOutbox(e3, to: container)

        let loaded = LeafspanWidgetSharedStore.loadOutbox(from: container)
        #expect(loaded == [e1, e2, e3])

        // Removing a subset preserves remaining entries and keeps the file.
        try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["e2", "missing"], in: container)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container) == [e1, e3])

        // Clear removes the populated outbox file completely.
        try LeafspanWidgetSharedStore.clearOutbox(in: container)
        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        #expect(!FileManager.default.fileExists(atPath: outboxURL.path))
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)
    }

    @Test("Round-trips snapshots cleanly and rejects symlink containers or symlink file targets")
    func snapshotRoundTripAndSymlinkRejection() throws {
        let base = try makeTempContainer("symlink-base")
        defer { try? FileManager.default.removeItem(at: base) }

        let realContainer = base.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realContainer, withIntermediateDirectories: true)

        let snapshot = LeafspanWidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_766_000_000),
            workspaceName: "Safe Vault",
            items: [makeItem(id: "s1", tags: ["safe"], isPinned: true)]
        )
        try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: realContainer)
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: realContainer) == snapshot)

        // Symlink container directory must be rejected.
        let symlinkContainer = base.appendingPathComponent("link-container", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkContainer, withDestinationURL: realContainer)
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: symlinkContainer)
        }
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.appendOutbox(LeafspanWidgetOutboxEntry(id: "s-e1", body: "Nope"), to: symlinkContainer)
        }
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: symlinkContainer) == nil)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: symlinkContainer).isEmpty)

        // Symlink snapshot/outbox file pointing outside container must be rejected.
        let externalFile = base.appendingPathComponent("external.json")
        try Data("[]".utf8).write(to: externalFile)
        let targetContainer = base.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: targetContainer, withIntermediateDirectories: true)
        let snapshotLink = targetContainer.appendingPathComponent(LeafspanWidgetSharedStore.snapshotFilename)
        let outboxLink = targetContainer.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        try FileManager.default.createSymbolicLink(at: snapshotLink, withDestinationURL: externalFile)
        try FileManager.default.createSymbolicLink(at: outboxLink, withDestinationURL: externalFile)

        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: targetContainer) == nil)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: targetContainer).isEmpty)
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: targetContainer)
        }
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.appendOutbox(LeafspanWidgetOutboxEntry(id: "x1", body: "Blocked"), to: targetContainer)
        }
    }

    @Test("Caps transient outbox retries and drops exhausted entries")
    func outboxRetryCapDropsExhaustedEntries() throws {
        let container = try makeTempContainer("outbox-retries")
        defer { try? FileManager.default.removeItem(at: container) }

        let entry = LeafspanWidgetOutboxEntry(id: "retry-1", body: "Capture later", tags: ["quick"])
        try LeafspanWidgetSharedStore.appendOutbox(entry, to: container)

        let r1 = try LeafspanWidgetSharedStore.recordOutboxRetries(ids: ["retry-1"], maxAttempts: 3, in: container)
        #expect(r1.retryingIDs == ["retry-1"])
        #expect(r1.droppedIDs.isEmpty)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).first?.retryCount == 1)

        let r2 = try LeafspanWidgetSharedStore.recordOutboxRetries(ids: ["retry-1"], maxAttempts: 3, in: container)
        #expect(r2.retryingIDs == ["retry-1"])
        #expect(r2.droppedIDs.isEmpty)

        let r3 = try LeafspanWidgetSharedStore.recordOutboxRetries(ids: ["retry-1"], maxAttempts: 3, in: container)
        #expect(r3.retryingIDs.isEmpty)
        #expect(r3.droppedIDs == ["retry-1"])
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)

        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        #expect(!FileManager.default.fileExists(atPath: outboxURL.path))
    }

    @Test("loadOutboxOrThrow throws and preserves backup when outbox JSON is corrupted")
    func loadOutboxOrThrowPreservesCorruptBackup() throws {
        let container = try makeTempContainer("outbox-corrupt-load")
        defer { try? FileManager.default.removeItem(at: container) }
        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        let rawCorrupt = Data("{not-valid-json".utf8)
        try rawCorrupt.write(to: outboxURL)

        #expect(throws: CocoaError.self) {
            _ = try LeafspanWidgetSharedStore.loadOutboxOrThrow(from: container)
        }

        let files = try FileManager.default.contentsOfDirectory(atPath: container.path)
        let backups = files.filter { $0.hasPrefix("short-notes-outbox.corrupt-") && $0.hasSuffix(".json") }
        #expect(backups.count == 1)
        let backupData = try Data(contentsOf: container.appendingPathComponent(backups[0]))
        #expect(backupData == rawCorrupt)
    }
}
