import Foundation
import Testing
@testable import LeafspanShared

@Suite("Short Note Kit & Widget Shared Store")
struct ShortNoteKitTests {
    @Test("Renders, parses, pins, and promotes short-note markdown")
    func renderParsePinAndPromote() {
        let created = Date(timeIntervalSince1970: 1_765_760_000)
        let markdown = LeafspanShortNoteParser.renderMarkdown(
            body: "Buy oat milk and check #coffee beans",
            tags: ["errands", "coffee"],
            createdAt: created,
            isPinned: true,
            source: "voice"
        )

        #expect(LeafspanShortNoteParser.isShortNote(markdown: markdown, relativePath: "Short Notes/2026-12-15.md"))
        #expect(LeafspanShortNoteParser.isShortNote(markdown: markdown, relativePath: "Inbox/random.md"))
        #expect(!LeafspanShortNoteParser.isShortNote(markdown: "# Regular Note\n\nBody", relativePath: "Notes/Regular.md"))

        let parsed = LeafspanShortNoteParser.parse(
            markdown: markdown,
            relativePath: "Short Notes/2026-12-15.md",
            modifiedAt: created
        )
        #expect(parsed != nil)
        #expect(parsed?.isPinned == true)
        #expect(parsed?.tags.contains("errands") == true)
        #expect(parsed?.tags.contains("coffee") == true)
        #expect(parsed?.source == "voice")

        let unpinned = LeafspanShortNoteParser.updatingPinned(in: markdown, isPinned: false)
        let reparsed = LeafspanShortNoteParser.parse(markdown: unpinned, relativePath: "Short Notes/2026-12-15.md")
        #expect(reparsed?.isPinned == false)

        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(markdown, fallbackTitle: "Coffee Run")
        #expect(!LeafspanShortNoteParser.isShortNote(markdown: promoted, relativePath: "Notes/Coffee Run.md"))
        #expect(promoted.contains("# Coffee Run"))
        #expect(promoted.contains("tags:"))
    }

    @Test("Splits legacy Quick Capture.md into short-note drafts")
    func splitsLegacyQuickCapture() {
        let legacy = """
        # Quick Capture

        ## 2026-12-14 09:30

        #idea #swift Try WidgetKit snapshot sync

        ## 2026-12-14 14:15

        Follow up on PDF reading mode
        """
        let drafts = LeafspanShortNoteParser.splitLegacyQuickCapture(legacy)
        #expect(drafts.count == 2)
        #expect(drafts[0].tags == ["idea", "swift"])
        #expect(drafts[0].body.contains("WidgetKit snapshot sync"))
        #expect(drafts[1].body == "Follow up on PDF reading mode")
    }

    @Test("Round-trips deep links and App Group snapshot/outbox")
    func deepLinksAndSharedStore() throws {
        #expect(LeafspanDeepLink.parse(LeafspanDeepLink.quickCaptureURL) == .quickCapture)
        #expect(LeafspanDeepLink.parse(LeafspanDeepLink.voiceCaptureURL) == .voiceCapture)
        #expect(LeafspanDeepLink.parse(LeafspanDeepLink.shortNotesURL) == .shortNotes)
        let docURL = LeafspanDeepLink.openDocumentURL(relativePath: "Short Notes/note 1.md")
        #expect(LeafspanDeepLink.parse(docURL) == .openDocument(relativePath: "Short Notes/note 1.md"))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("leafspan-widget-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_765_760_100)
        let items = [
            LeafspanWidgetShortNoteItem(
                id: "Short Notes/a.md",
                relativePath: "Short Notes/a.md",
                title: "Pinned",
                preview: "Pinned preview",
                tags: ["focus"],
                isPinned: true,
                createdAt: now,
                modifiedAt: now
            ),
            LeafspanWidgetShortNoteItem(
                id: "Short Notes/b.md",
                relativePath: "Short Notes/b.md",
                title: "Latest",
                preview: "Latest preview",
                tags: ["daily"],
                isPinned: false,
                createdAt: now,
                modifiedAt: now
            )
        ]
        let snapshot = LeafspanWidgetSnapshot(updatedAt: now, workspaceName: "Vault", items: items)
        try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: tempDir)
        let loaded = LeafspanWidgetSharedStore.loadSnapshot(from: tempDir)
        #expect(loaded == snapshot)
        #expect(loaded?.filtered(source: "pinned", tag: nil, limit: 3).map(\.id) == ["Short Notes/a.md"])
        #expect(loaded?.filtered(source: "tag", tag: "daily", limit: 3).map(\.id) == ["Short Notes/b.md"])

        try LeafspanWidgetSharedStore.appendOutbox(LeafspanWidgetOutboxEntry(body: "From widget", tags: ["quick"]), to: tempDir)
        let outbox = LeafspanWidgetSharedStore.loadOutbox(from: tempDir)
        #expect(outbox.count == 1)
        #expect(outbox.first?.body == "From widget")
        let bulletLegacy = """
        # Quick Capture

        - **2026-12-14 09:00** First legacy note #inbox
        - **2026-12-14 10:30** Second legacy note #reading
        """
        let bulletDrafts = LeafspanShortNoteParser.splitLegacyQuickCapture(bulletLegacy)
        #expect(bulletDrafts.count == 2)
        #expect(bulletDrafts[0].tags == ["inbox"])
        #expect(bulletDrafts[1].tags == ["reading"])

        let secondEntry = LeafspanWidgetOutboxEntry(body: "Second widget note", tags: ["later"])
        try LeafspanWidgetSharedStore.appendOutbox(secondEntry, to: tempDir)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: tempDir).count == 2)
        if let firstID = outbox.first?.id {
            try LeafspanWidgetSharedStore.removeOutboxEntries(ids: [firstID], in: tempDir)
        }
        let remaining = LeafspanWidgetSharedStore.loadOutbox(from: tempDir)
        #expect(remaining.count == 1)
        #expect(remaining.first?.id == secondEntry.id)

        try LeafspanWidgetSharedStore.clearOutbox(in: tempDir)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: tempDir).isEmpty)
    }

    @Test("Scans, pins, merges, and promotes short notes via shared store")
    func sharedStoreLifecycleAndMerge() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-short-note-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let firstURL = try LeafspanShortNoteStore.createShortNote(
            body: "First research observation about #pks",
            tags: ["research"],
            isPinned: false,
            source: "macos",
            workspaceRoot: tempRoot
        )
        let secondURL = try LeafspanShortNoteStore.createShortNote(
            body: "Second follow-up insight on #synthesis",
            tags: ["research", "writing"],
            isPinned: false,
            source: "macos",
            workspaceRoot: tempRoot
        )

        let pinned = try LeafspanShortNoteStore.togglePin(at: firstURL)
        #expect(pinned == true)

        let scanned = LeafspanShortNoteStore.scanShortNotes(in: tempRoot)
        #expect(scanned.count == 2)
        #expect(scanned.first?.url.standardizedFileURL == firstURL.standardizedFileURL)
        #expect(scanned.first?.note.isPinned == true)

        let mergedURL = try LeafspanShortNoteStore.mergeToLongNote(
            urls: [firstURL, secondURL],
            title: "Research Synthesis",
            workspaceRoot: tempRoot,
            removeOriginals: false
        )
        let mergedText = try String(contentsOf: mergedURL, encoding: .utf8)
        #expect(mergedText.contains("# Research Synthesis"))
        #expect(mergedText.contains("First research observation"))
        #expect(mergedText.contains("Second follow-up insight"))
        #expect(mergedText.contains("research"))
        #expect(mergedText.contains("synthesis"))
        #expect(!LeafspanShortNoteParser.isShortNote(markdown: mergedText, relativePath: mergedURL.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: firstURL.path))
        #expect(FileManager.default.fileExists(atPath: secondURL.path))
    }
}
