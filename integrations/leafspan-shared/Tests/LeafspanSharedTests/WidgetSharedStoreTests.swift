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

    @Test("Filters snapshot by pinned fallback, case-insensitive tag, and clamped limit")
    func snapshotFilteringBoundaries() {
        let unpinnedItems = [
            makeItem(id: "a", tags: ["Work", "Swift"], isPinned: false),
            makeItem(id: "b", tags: ["daily"], isPinned: false),
            makeItem(id: "c", tags: ["swift", "iOS"], isPinned: false)
        ]
        let snapshot = LeafspanWidgetSnapshot(workspaceName: "Vault", items: unpinnedItems)

        // When no item is pinned, `pinned` falls back to all items.
        #expect(snapshot.filtered(source: "pinned", tag: nil, limit: 10).map(\.id) == ["a", "b", "c"])

        // Tag filtering trims whitespace and matches case-insensitively.
        #expect(snapshot.filtered(source: "tag", tag: "  SWIFT  ", limit: 10).map(\.id) == ["a", "c"])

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
}
