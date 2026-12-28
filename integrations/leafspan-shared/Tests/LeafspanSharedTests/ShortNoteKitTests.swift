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

    @Test("Rejects traversal deep links, blocks symlinked container files, and preserves corrupt outbox backups")
    func deepLinkTraversalSymlinkAndCorruptOutboxSafety() throws {
        // 1. Deep link path traversal / malformed path guards
        let validURL = LeafspanDeepLink.openDocumentURL(relativePath: "Short Notes/学习 笔记.md")
        #expect(LeafspanDeepLink.parse(validURL) == .openDocument(relativePath: "Short Notes/学习 笔记.md"))
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?path=../../etc/passwd")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?path=/etc/passwd")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?path=Short%20Notes/./note.md")!) == nil)
        #expect(LeafspanDeepLink.parse(URL(string: "leafspan://open?path=%20%20")!) == nil)
        #expect(LeafspanDeepLink.openDocumentURL(relativePath: "../escape.md") == LeafspanDeepLink.shortNotesURL)

        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-widget-safety-\(UUID().uuidString)", isDirectory: true)
        let container = base.appendingPathComponent("container", isDirectory: true)
        let outsideFile = base.appendingPathComponent("outside.json")
        try fm.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        // 2. Corrupt outbox preservation & deduplication
        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        let corruptPayload = Data("{corrupt-outbox-entry".utf8)
        try corruptPayload.write(to: outboxURL)

        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.removeOutboxEntries(ids: ["missing-id"], in: container)
        }
        #expect(try Data(contentsOf: outboxURL) == corruptPayload)

        let entry = LeafspanWidgetOutboxEntry(id: "entry-1", body: "Captured safely", tags: ["safe"])
        try LeafspanWidgetSharedStore.appendOutbox(entry, to: container)
        try LeafspanWidgetSharedStore.appendOutbox(entry, to: container) // idempotent retry
        let recoveredOutbox = LeafspanWidgetSharedStore.loadOutbox(from: container)
        #expect(recoveredOutbox.count == 1)
        #expect(recoveredOutbox.first?.body == "Captured safely")

        let containerItems = try fm.contentsOfDirectory(atPath: container.path)
        let corruptBackup = containerItems.first { $0.hasPrefix("short-notes-outbox.corrupt-") }
        #expect(corruptBackup != nil)
        if let corruptBackup {
            #expect(try Data(contentsOf: container.appendingPathComponent(corruptBackup)) == corruptPayload)
        }

        // 3. UTF-8 BOM snapshot decoding + symlink containment
        let now = Date(timeIntervalSince1970: 1_765_760_200)
        let snapshot = LeafspanWidgetSnapshot(
            updatedAt: now,
            workspaceName: "Vault",
            items: [
                LeafspanWidgetShortNoteItem(
                    id: "Short Notes/bom.md",
                    relativePath: "Short Notes/bom.md",
                    title: "BOM Note",
                    preview: "Decoded cleanly",
                    tags: [],
                    isPinned: false,
                    createdAt: now,
                    modifiedAt: now
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var bomSnapshotData = Data([0xEF, 0xBB, 0xBF])
        bomSnapshotData.append(try encoder.encode(snapshot))
        let snapshotURL = container.appendingPathComponent(LeafspanWidgetSharedStore.snapshotFilename)
        try bomSnapshotData.write(to: snapshotURL)
        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: container) == snapshot)

        // Replace snapshot and outbox with symlinks pointing outside container
        try fm.removeItem(at: snapshotURL)
        try fm.removeItem(at: outboxURL)
        try Data("outside".utf8).write(to: outsideFile)
        try fm.createSymbolicLink(at: snapshotURL, withDestinationURL: outsideFile)
        try fm.createSymbolicLink(at: outboxURL, withDestinationURL: outsideFile)

        #expect(LeafspanWidgetSharedStore.loadSnapshot(from: container) == nil)
        #expect(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: container)
        }
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.appendOutbox(entry, to: container)
        }
        #expect(throws: Error.self) {
            try LeafspanWidgetSharedStore.clearOutbox(in: container)
        }
        #expect(try String(contentsOf: outsideFile, encoding: .utf8) == "outside")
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

    @Test("Handles UTF-8 BOM, CRLF, YAML block lists, and quoted/escaped source and tags")
    func bomCrlfAndYamlRoundTrip() throws {
        let bomCrlfMarkdown = "\u{FEFF}---\r\n"
            + "type: short-note\r\n"
            + "created: 2026-12-20T08:30:00Z\r\n"
            + "pinned: true # keep on widget\r\n"
            + "source: \"voice: memo #1\"\r\n"
            + "tags:\r\n"
            + "  - \"work/swift\" # project tag\r\n"
            + "  - 'ios-26'\r\n"
            + "---\r\n\r\n"
            + "#idea Review CRLF & BOM handling\r\n"

        #expect(LeafspanShortNoteParser.isShortNote(markdown: bomCrlfMarkdown, relativePath: "Inbox/bom-note.md"))
        let parsed = LeafspanShortNoteParser.parse(markdown: bomCrlfMarkdown, relativePath: "Inbox/bom-note.md")
        #expect(parsed != nil)
        #expect(parsed?.isPinned == true)
        #expect(parsed?.source == "voice: memo #1")
        #expect(parsed?.tags == ["work/swift", "ios-26", "idea"])
        // Leading inline tag must not have its `#` stripped as an ATX heading.
        #expect(parsed?.title == "#idea Review CRLF & BOM handling")
        #expect(parsed?.body.hasPrefix("---\n") == false)

        let unpinned = LeafspanShortNoteParser.updatingPinned(in: bomCrlfMarkdown, isPinned: false)
        #expect(unpinned.hasPrefix("\u{FEFF}---\r\n"))
        let reparsed = LeafspanShortNoteParser.parse(markdown: unpinned, relativePath: "Inbox/bom-note.md")
        #expect(reparsed?.isPinned == false)
        #expect(reparsed?.source == "voice: memo #1")

        let rendered = LeafspanShortNoteParser.renderMarkdown(
            body: "Check special YAML chars",
            tags: ["project/alpha", "cjk/中文"],
            isPinned: false,
            source: "https://example.com/a#b \"quoted\" \\ slash"
        )
        let renderedParsed = LeafspanShortNoteParser.parse(markdown: rendered, relativePath: "Short Notes/special.md")
        #expect(renderedParsed?.source == "https://example.com/a#b \"quoted\" \\ slash")
        #expect(renderedParsed?.tags == ["project/alpha", "cjk/中文"])

        if let renderedParsed {
            let merged = LeafspanShortNoteParser.mergeToLongNoteMarkdown(notes: [renderedParsed], title: "Merged")
            let mergedMeta = LeafspanTagAndFrontmatterParser.parse(markdown: merged, path: "Merged.md")
            #expect(mergedMeta.frontmatterTags == ["project/alpha", "cjk/中文"])
        }
    }

    @Test("Excludes code/URL hashes from tags, respects ATX headings, and unpins folder notes without type")
    func tagExclusionsHeadingsAndFolderTogglePin() throws {
        let noteBody = """
        ## Weekly Focus ###

        Track #work/ios and avoid #123 #FF00AA `#inline_code` [link](other.md#anchor)

        ```swift
        // #code_fence_tag
        ```
        """
        let markdown = LeafspanShortNoteParser.renderMarkdown(body: noteBody)
        let parsed = LeafspanShortNoteParser.parse(markdown: markdown, relativePath: "Short Notes/weekly.md")
        #expect(parsed?.title == "Weekly Focus")
        #expect(parsed?.tags == ["work/ios"])

        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(markdown, fallbackTitle: "Fallback")
        #expect(!promoted.contains("# Fallback"))
        #expect(promoted.contains("## Weekly Focus ###"))

        let legacyWithCode = """
        \u{FEFF}# Quick Capture\r
        \r
        ## 2026-12-14 09:30\r
        \r
        Keep #real/tag ignore `#fake_inline` and #2026\r
        """
        let drafts = LeafspanShortNoteParser.splitLegacyQuickCapture(legacyWithCode)
        #expect(drafts.count == 1)
        #expect(drafts[0].tags == ["real/tag"])

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-shortnote-edge-\(UUID().uuidString)", isDirectory: true)
        let folder = tempRoot.appendingPathComponent("Short Notes", isDirectory: true)
        let inbox = tempRoot.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Folder short note without explicit `type: short-note` must still toggle off pin cleanly.
        let folderNoteURL = folder.appendingPathComponent("pinned-folder-note.md")
        try "---\npinned: true\n---\n\nFolder note body\n".write(to: folderNoteURL, atomically: true, encoding: .utf8)
        let nextPin = try LeafspanShortNoteStore.togglePin(at: folderNoteURL)
        #expect(nextPin == false)
        let updatedText = try String(contentsOf: folderNoteURL, encoding: .utf8)
        #expect(LeafspanShortNoteParser.parse(markdown: updatedText, relativePath: "Short Notes/pinned-folder-note.md")?.isPinned == false)

        // Outside-folder short note with BOM + >512B frontmatter before `type: short-note` must be scanned.
        let padding = String(repeating: "x", count: 600)
        let externalURL = inbox.appendingPathComponent("bom-external.md")
        let externalMD = "\u{FEFF}---\nsummary: \(padding)\ntype: short-note\n---\n\nExternal short note\n"
        try externalMD.write(to: externalURL, atomically: true, encoding: .utf8)
        let scanned = LeafspanShortNoteStore.scanShortNotes(in: tempRoot)
        #expect(scanned.contains(where: { $0.note.relativePath == "Inbox/bom-external.md" }))
    }

    @Test("Enforces symlink containment, ignore rules, and symlinked workspace roots in store")
    func containmentIgnoreRulesAndSymlinkedRoot() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("leafspan-shortnote-sec-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let outsideDir = base.appendingPathComponent("Outside", isDirectory: true)
        let shortDir = realRoot.appendingPathComponent("Short Notes", isDirectory: true)
        let ignoredDir = realRoot.appendingPathComponent("IgnoredFolder", isDirectory: true)
        let nodeModules = realRoot.appendingPathComponent("node_modules", isDirectory: true)
        let bundleDir = realRoot.appendingPathComponent("Diagram.leafnote", isDirectory: true)
        try fm.createDirectory(at: shortDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        try "IgnoredFolder/\n".write(to: realRoot.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)

        // Plain note inside Short Notes without `type: short-note` frontmatter must be discovered under symlinked root.
        let validShort = shortDir.appendingPathComponent("plain-folder-short.md")
        try "Captured via symlinked root #focus\n".write(to: validShort, atomically: true, encoding: .utf8)

        // Ignored & bundle notes must not be scanned.
        let ignoredMD = "---\ntype: short-note\n---\n\nIgnored note\n"
        try ignoredMD.write(to: ignoredDir.appendingPathComponent("skip.md"), atomically: true, encoding: .utf8)
        try ignoredMD.write(to: nodeModules.appendingPathComponent("dep.md"), atomically: true, encoding: .utf8)
        try ignoredMD.write(to: bundleDir.appendingPathComponent("inside.md"), atomically: true, encoding: .utf8)

        // Symlinked file inside Short Notes pointing outside workspace must be excluded and rejected on write ops.
        let secretOutside = outsideDir.appendingPathComponent("secret.md")
        try "---\ntype: short-note\n---\n\nTop secret\n".write(to: secretOutside, atomically: true, encoding: .utf8)
        let symlinkShort = shortDir.appendingPathComponent("escape.md")
        try fm.createSymbolicLink(at: symlinkShort, withDestinationURL: secretOutside)

        let scanned = LeafspanShortNoteStore.scanShortNotes(in: linkRoot)
        #expect(scanned.count == 1)
        #expect(scanned.first?.note.relativePath == "Short Notes/plain-folder-short.md")

        #expect(throws: Error.self) {
            try LeafspanShortNoteStore.togglePin(at: symlinkShort)
        }
        #expect(throws: Error.self) {
            try LeafspanShortNoteStore.promoteToLongNote(at: symlinkShort, workspaceRoot: linkRoot)
        }

        // Merge with removeOriginals: true must ignore/skip outside/symlinked URLs and never delete them.
        let merged = try LeafspanShortNoteStore.mergeToLongNote(
            urls: [validShort, symlinkShort, secretOutside],
            title: "Safe Merge",
            workspaceRoot: linkRoot,
            removeOriginals: true
        )
        let mergedContent = try String(contentsOf: merged, encoding: .utf8)
        #expect(mergedContent.contains("Captured via symlinked root"))
        #expect(!mergedContent.contains("Top secret"))
        #expect(!fm.fileExists(atPath: validShort.path))
        #expect(fm.fileExists(atPath: secretOutside.path))
        #expect((try? fm.destinationOfSymbolicLink(atPath: symlinkShort.path)) != nil)
    }

    @Test("Supports UTF-16LE/BE short notes in scan, pin, promote, and Quick Capture migration")
    func utf16DecodingAcrossShortNoteOperations() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("leafspan-shortnote-utf16-\(UUID().uuidString)", isDirectory: true)
        let shortDir = tempRoot.appendingPathComponent("Short Notes", isDirectory: true)
        let inboxDir = tempRoot.appendingPathComponent("Inbox", isDirectory: true)
        try fm.createDirectory(at: shortDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let utf16NoteURL = inboxDir.appendingPathComponent("utf16-note.md")
        let utf16Content = "---\r\ntype: short-note\r\npinned: false\r\n---\r\n\r\nUTF16 笔记 #encoding\r\n"
        let utf16Data = Data([0xFF, 0xFE]) + (utf16Content.data(using: .utf16LittleEndian) ?? Data())
        try utf16Data.write(to: utf16NoteURL)

        let scanned = LeafspanShortNoteStore.scanShortNotes(in: tempRoot)
        #expect(scanned.count == 1)
        #expect(scanned.first?.note.body.contains("UTF16 笔记") == true)
        #expect(scanned.first?.note.tags == ["encoding"])

        let pinned = try LeafspanShortNoteStore.togglePin(at: utf16NoteURL)
        #expect(pinned == true)
        let pinnedRaw = try Data(contentsOf: utf16NoteURL)
        #expect(pinnedRaw.starts(with: [0xFF, 0xFE]))
        guard case .success(let pinnedDecoded) = LeafspanTextEncodingPolicy.decode(pinnedRaw) else {
            Issue.record("Expected UTF-16LE short note after togglePin")
            return
        }
        #expect(pinnedDecoded.encoding == .utf16LittleEndian)
        #expect(pinnedDecoded.originalLineEnding == .crlf)
        #expect(pinnedDecoded.textNormalizedLF.contains("pinned: true"))

        let promotedURL = try LeafspanShortNoteStore.promoteToLongNote(at: utf16NoteURL, workspaceRoot: tempRoot)
        let promotedRaw = try Data(contentsOf: promotedURL)
        #expect(promotedRaw.starts(with: [0xFF, 0xFE]))
        guard case .success(let promotedDecoded) = LeafspanTextEncodingPolicy.decode(promotedRaw) else {
            Issue.record("Expected UTF-16LE long note after promoteToLongNote")
            return
        }
        #expect(promotedDecoded.encoding == .utf16LittleEndian)
        #expect(promotedDecoded.originalLineEnding == .crlf)
        #expect(promotedDecoded.textNormalizedLF.contains("UTF16 笔记"))
        #expect(!fm.fileExists(atPath: utf16NoteURL.path))

        // UTF-8 BOM + CRLF must also be preserved across togglePin and promoteToLongNote.
        let utf8BOMURL = shortDir.appendingPathComponent("bom-crlf.md")
        let bomPayload = LeafspanTextEncodingPolicy.encode(
            "---\ntype: short-note\npinned: false\n---\n\nBOM CRLF 笔记\n",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        )
        try bomPayload.write(to: utf8BOMURL)
        #expect(try LeafspanShortNoteStore.togglePin(at: utf8BOMURL) == true)
        let pinnedBOMData = try Data(contentsOf: utf8BOMURL)
        #expect(pinnedBOMData.starts(with: [0xEF, 0xBB, 0xBF]))
        let promotedBOMURL = try LeafspanShortNoteStore.promoteToLongNote(at: utf8BOMURL, workspaceRoot: tempRoot)
        let promotedBOMData = try Data(contentsOf: promotedBOMURL)
        #expect(promotedBOMData.starts(with: [0xEF, 0xBB, 0xBF]))
        if case .success(let bomDecoded) = LeafspanTextEncodingPolicy.decode(promotedBOMData) {
            #expect(bomDecoded.encoding == .utf8BOM)
            #expect(bomDecoded.originalLineEnding == .crlf)
            #expect(bomDecoded.textNormalizedLF.contains("BOM CRLF 笔记"))
        } else {
            Issue.record("Expected UTF-8 BOM long note after promoteToLongNote")
        }

        // Evicted iCloud placeholders must be rejected cleanly across pin, promote, merge, and legacy migration.
        let evictedURL = shortDir.appendingPathComponent("evicted.md")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data("placeholder".utf8).write(to: evictedPlaceholder)
        #expect(throws: LeafspanFrontmatterTagError.evictedPlaceholder) {
            try LeafspanShortNoteStore.togglePin(at: evictedURL)
        }
        #expect(throws: LeafspanFrontmatterTagError.evictedPlaceholder) {
            try LeafspanShortNoteStore.promoteToLongNote(at: evictedURL, workspaceRoot: tempRoot)
        }
        #expect(throws: LeafspanShortNoteStoreError.noReadableNotes) {
            try LeafspanShortNoteStore.mergeToLongNote(
                urls: [evictedURL],
                title: "Empty Merge",
                workspaceRoot: tempRoot
            )
        }
        #expect(!fm.fileExists(atPath: tempRoot.appendingPathComponent("Empty Merge.md").path))

        let legacyURL = tempRoot.appendingPathComponent("Quick Capture.md")
        let legacyPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: legacyURL)
        try Data("placeholder".utf8).write(to: legacyPlaceholder)
        #expect(throws: LeafspanFrontmatterTagError.evictedPlaceholder) {
            try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempRoot)
        }
        try? fm.removeItem(at: legacyPlaceholder)

        let legacyBody = "# Quick Capture\n\n## 2026-12-20 11:00\n\nMigrated UTF16 #inbox\n"
        let legacyBE = Data([0xFE, 0xFF]) + (legacyBody.data(using: .utf16BigEndian) ?? Data())
        try legacyBE.write(to: legacyURL)

        let migratedCount = try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempRoot)
        #expect(migratedCount == 1)
        let afterMigration = LeafspanShortNoteStore.scanShortNotes(in: tempRoot)
        #expect(afterMigration.contains(where: { $0.note.body.contains("Migrated UTF16") && $0.note.tags == ["inbox"] }))
    }

    @Test("Promote and merge move originals to recoverable trash and scan reports evicted cloud placeholders")
    func promoteAndMergeUseRecoverableTrashAndScanCountsEvictedCloudPlaceholders() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("leafspan-shortnote-safety-\(UUID().uuidString)", isDirectory: true)
        let shortDir = tempRoot.appendingPathComponent("Short Notes", isDirectory: true)
        try fm.createDirectory(at: shortDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let noteA = try LeafspanShortNoteStore.createShortNote(
            body: "Alpha idea for promotion",
            tags: ["safety"],
            workspaceRoot: tempRoot
        )
        let noteB = try LeafspanShortNoteStore.createShortNote(
            body: "Beta idea for merge",
            tags: ["safety"],
            workspaceRoot: tempRoot
        )

        let evictedURL = shortDir.appendingPathComponent("cloud-only.md")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data("icloud-placeholder".utf8).write(to: evictedPlaceholder)

        let report = LeafspanShortNoteStore.scanShortNotesReport(in: tempRoot)
        #expect(report.entries.count == 2)
        #expect(report.evictedCount == 1)

        // Promote moves original into LeafspanDocumentTrashManager rather than hard-deleting.
        let promotedURL = try LeafspanShortNoteStore.promoteToLongNote(at: noteA, workspaceRoot: tempRoot)
        #expect(fm.fileExists(atPath: promotedURL.path))
        #expect(!fm.fileExists(atPath: noteA.path))
        let trashedAfterPromote = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot)
        #expect(trashedAfterPromote.count == 1)
        #expect(trashedAfterPromote.first?.record.itemName == noteA.lastPathComponent)

        // Merge with removeOriginals: true also moves merged source into recoverable trash.
        let mergedURL = try LeafspanShortNoteStore.mergeToLongNote(
            urls: [noteB],
            title: "Recovered Merge",
            workspaceRoot: tempRoot,
            removeOriginals: true
        )
        #expect(fm.fileExists(atPath: mergedURL.path))
        #expect(!fm.fileExists(atPath: noteB.path))
        let trashedAfterMerge = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot)
        #expect(trashedAfterMerge.count == 2)

        if let firstTrash = trashedAfterPromote.first {
            let restored = try LeafspanDocumentTrashManager.restore(firstTrash.id, workspaceRoot: tempRoot)
            #expect(fm.fileExists(atPath: restored.restoredURL.path))
        }
    }
}
