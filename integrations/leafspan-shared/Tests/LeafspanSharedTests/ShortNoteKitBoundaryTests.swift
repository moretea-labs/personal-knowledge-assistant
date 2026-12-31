import Foundation
import Testing
@testable import LeafspanShared

@Suite("ShortNoteKit Boundary Tests")
struct ShortNoteKitBoundaryTests {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShortNoteBoundary-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("isInShortNotesFolder handles backslashes, casing, and rejects partial names")
    func folderMatchingBoundaries() {
        #expect(LeafspanShortNoteParser.isInShortNotesFolder(relativePath: "short notes/a.md"))
        #expect(LeafspanShortNoteParser.isInShortNotesFolder(relativePath: "vault\\SHORT NOTES\\nested\\b.md"))
        #expect(!LeafspanShortNoteParser.isInShortNotesFolder(relativePath: "My Short Notes Archive/c.md"))
        #expect(!LeafspanShortNoteParser.isInShortNotesFolder(relativePath: "Notes/short-notes.md"))
    }

    @Test("parse rejects non-markdown extensions even with short-note frontmatter")
    func parseRejectsNonMarkdown() {
        let md = "---\ntype: short-note\n---\n\nHello"
        #expect(LeafspanShortNoteParser.isShortNote(markdown: md, relativePath: "Short Notes/note.txt") == false)
        #expect(LeafspanShortNoteParser.parse(markdown: md, relativePath: "Short Notes/note.txt") == nil)
        #expect(LeafspanShortNoteParser.parse(markdown: md, relativePath: "Inbox/note.markdown") == nil)
    }

    @Test("Title and preview truncation boundaries and empty-body fallback")
    func titleAndPreviewBoundaries() {
        let longTitle = String(repeating: "A", count: 60)
        let multiLineBody = "\(longTitle)\nline2\nline3\nline4\nline5"
        let multiParsed = LeafspanShortNoteParser.parse(markdown: multiLineBody, relativePath: "Short Notes/sample.md")
        #expect(multiParsed != nil)
        #expect(multiParsed?.title.count == 48)
        #expect(multiParsed?.title.hasSuffix("…") == true)
        #expect(multiParsed?.previewText.contains("line4") == true)
        #expect(multiParsed?.previewText.contains("line5") == false)

        let longSingleLine = String(repeating: "B", count: 260)
        let longParsed = LeafspanShortNoteParser.parse(markdown: longSingleLine, relativePath: "Short Notes/long.md")
        #expect(longParsed?.previewText.count == 220)
        #expect(longParsed?.previewText.hasSuffix("…") == true)

        let emptyParsed = LeafspanShortNoteParser.parse(
            markdown: "---\ntype: short-note\n---\n\n   \n",
            relativePath: "Short Notes/fallback-stem.md"
        )
        #expect(emptyParsed?.title == "fallback-stem")
        #expect(emptyParsed?.previewText == "")
    }

    @Test("updatingPinned adds frontmatter when missing and preserves BOM and CRLF")
    func updatingPinnedWithoutFrontmatter() {
        let raw = "\u{FEFF}Plain short note body\r\nSecond line\r\n"
        let pinned = LeafspanShortNoteParser.updatingPinned(in: raw, isPinned: true)
        #expect(pinned.hasPrefix("\u{FEFF}---\r\n"))
        #expect(pinned.contains("type: short-note\r\n"))
        #expect(pinned.contains("pinned: true\r\n"))
        #expect(pinned.contains("Plain short note body\r\nSecond line\r\n"))

        let unpinned = LeafspanShortNoteParser.updatingPinned(in: pinned, isPinned: false)
        #expect(unpinned.hasPrefix("\u{FEFF}---\r\n"))
        #expect(!unpinned.contains("pinned: true"))
    }

    @Test("mergeToLongNoteMarkdown skips empty notes, sorts chronologically, and defaults blank title")
    func mergeBoundaries() {
        let t1 = Date(timeIntervalSince1970: 1_765_760_000)
        let t2 = Date(timeIntervalSince1970: 1_765_760_100)
        let empty = LeafspanShortNote(
            id: "Short Notes/empty.md",
            relativePath: "Short Notes/empty.md",
            title: "Empty",
            body: "   \n  ",
            previewText: "",
            tags: [],
            isPinned: false,
            createdAt: t1,
            modifiedAt: t1
        )
        let second = LeafspanShortNote(
            id: "Short Notes/second.md",
            relativePath: "Short Notes/second.md",
            title: "Second",
            body: "Later note",
            previewText: "Later note",
            tags: [],
            isPinned: false,
            createdAt: t2,
            modifiedAt: t2
        )
        let first = LeafspanShortNote(
            id: "Short Notes/first.md",
            relativePath: "Short Notes/first.md",
            title: "First",
            body: "Earlier note",
            previewText: "Earlier note",
            tags: [],
            isPinned: false,
            createdAt: t1,
            modifiedAt: t2
        )

        let merged = LeafspanShortNoteParser.mergeToLongNoteMarkdown(
            notes: [second, empty, first],
            title: "   "
        )
        #expect(merged.hasPrefix("# Merged Notes\n"))
        #expect(!merged.hasPrefix("---\n"))
        let firstIdx = merged.range(of: "Earlier note")?.lowerBound
        let secondIdx = merged.range(of: "Later note")?.lowerBound
        #expect(firstIdx != nil && secondIdx != nil && firstIdx! < secondIdx!)
    }

    @Test("migrateLegacyQuickCaptureIfNeeded rejects symlinked Short Notes folder and preserves legacy file")
    func migrateRejectsSymlinkedShortNotesFolder() throws {
        let fm = FileManager.default
        let base = try makeTempDir("migrate-symlink")
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let linkedFolder = vault.appendingPathComponent("Short Notes", isDirectory: true)
        try fm.createSymbolicLink(at: linkedFolder, withDestinationURL: outside)

        let legacyURL = vault.appendingPathComponent("Quick Capture.md")
        try "# Quick Capture\n\n## 2026-12-20 10:00\n\nKeep inside vault\n"
            .write(to: legacyURL, atomically: true, encoding: .utf8)

        #expect(throws: (any Error).self) {
            try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: vault)
        }
        #expect(fm.fileExists(atPath: legacyURL.path))
        let outsideContents = try fm.contentsOfDirectory(atPath: outside.path)
        #expect(outsideContents.isEmpty)
    }

    @Test("migrateLegacyQuickCaptureIfNeeded returns 0 and keeps file when no legacy entries match")
    func migrateNoMatchingEntries() throws {
        let fm = FileManager.default
        let vault = try makeTempDir("migrate-empty")
        defer { try? fm.removeItem(at: vault) }

        let legacyURL = vault.appendingPathComponent("Quick Capture.md")
        try "# Quick Capture\n\nJust freeform text without legacy headings.\n"
            .write(to: legacyURL, atomically: true, encoding: .utf8)

        let count = try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: vault)
        #expect(count == 0)
        #expect(fm.fileExists(atPath: legacyURL.path))
        #expect(!fm.fileExists(atPath: vault.appendingPathComponent("Short Notes").path))
    }

    @Test("createShortNote rejects symlinked Short Notes folder pointing outside workspace")
    func createShortNoteRejectsSymlinkedFolder() throws {
        let fm = FileManager.default
        let base = try makeTempDir("create-symlink")
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let linkedFolder = vault.appendingPathComponent("Short Notes", isDirectory: true)
        try fm.createSymbolicLink(at: linkedFolder, withDestinationURL: outside)

        #expect(throws: (any Error).self) {
            try LeafspanShortNoteStore.createShortNote(
                body: "Should not escape",
                workspaceRoot: vault
            )
        }
        let outsideContents = try fm.contentsOfDirectory(atPath: outside.path)
        #expect(outsideContents.isEmpty)
    }
    @Test("renderMarkdown extracts inline #tags into YAML frontmatter while skipping code, headings, URLs, and numbers")
    func renderMarkdownExtractsInlineTags() {
        let body = """
        # Heading Should Be Ignored
        今天想到了 #产品想法 和 #SwiftUI，还有 #iOS-27 与 #work/notes/
        Pure number #123 and URL https://example.com/page#anchor should be skipped.
        Inline code `#notATag` and fenced block:
        ```swift
        // #codeCommentTag
        ```
        Duplicate #swiftui should dedupe case-insensitively.
        """
        let extracted = LeafspanShortNoteParser.extractInlineTags(from: body)
        #expect(extracted == ["产品想法", "SwiftUI", "iOS-27", "work/notes"])

        let md = LeafspanShortNoteParser.renderMarkdown(
            body: body,
            tags: ["Reading"],
            source: "macos"
        )
        #expect(md.contains("\"Reading\""))
        #expect(md.contains("\"产品想法\""))
        #expect(md.contains("\"SwiftUI\""))
        #expect(md.contains("\"iOS-27\""))
        #expect(md.contains("\"work/notes\""))
        #expect(!md.contains("\"notATag\""))
        #expect(!md.contains("\"codeCommentTag\""))
        #expect(!md.contains("\"anchor\""))
    }

    @Test("LeafspanShortNotesMutationGate enforces inline, merge, migration, and standardized URL locks")
    func mutationGateBoundaries() {
        var gate = LeafspanShortNotesMutationGate()

        let inlineFirst = gate.beginInlineSave()
        let inlineDuplicate = gate.beginInlineSave()
        #expect(inlineFirst)
        #expect(!inlineDuplicate)
        gate.endInlineSave()
        let inlineReacquired = gate.beginInlineSave()
        #expect(inlineReacquired)
        gate.endInlineSave()

        let mergeFirst = gate.beginMerge()
        let mergeDuplicate = gate.beginMerge()
        #expect(mergeFirst)
        #expect(!mergeDuplicate)
        gate.endMerge()

        let migrationFirst = gate.beginLegacyMigration()
        let migrationDuplicate = gate.beginLegacyMigration()
        #expect(migrationFirst)
        #expect(!migrationDuplicate)
        gate.endLegacyMigration()

        let a = URL(fileURLWithPath: "/tmp/vault/Short Notes/alpha.md")
        let aDot = URL(fileURLWithPath: "/tmp/vault/Short Notes/./alpha.md")
        let b = URL(fileURLWithPath: "/tmp/vault/Short Notes/beta.md")

        #expect(!gate.isItemInFlight(a))
        let itemAFirst = gate.beginItemMutation(a)
        #expect(itemAFirst)
        #expect(gate.isItemInFlight(aDot))
        let itemADuplicate = gate.beginItemMutation(aDot)
        #expect(!itemADuplicate)
        let itemBFirst = gate.beginItemMutation(b)
        #expect(itemBFirst)

        gate.endItemMutation(aDot)
        #expect(!gate.isItemInFlight(a))
        #expect(gate.isItemInFlight(b))
        gate.endItemMutation(b)
        #expect(!gate.isItemInFlight(b))
    }

    @Test("LeafspanShortNotesFilter handles topTags limits/tie-breaks, filtering, merge entry, and reconcile")
    func shortNotesFilterBoundaries() {
        let now = Date()
        let n1 = LeafspanShortNote(
            id: "Short Notes/1.md",
            relativePath: "Short Notes/1.md",
            title: "One",
            body: "One",
            previewText: "One",
            tags: ["Work", "work", "Beta"],
            isPinned: true,
            createdAt: now,
            modifiedAt: now,
            source: "voice-ipad"
        )
        let n2 = LeafspanShortNote(
            id: "Short Notes/2.md",
            relativePath: "Short Notes/2.md",
            title: "Two",
            body: "Two",
            previewText: "Two",
            tags: ["work", "alpha"],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "macos"
        )
        let notes = [n1, n2]

        #expect(LeafspanShortNotesFilter.topTags(from: notes, limit: 0).isEmpty)
        #expect(LeafspanShortNotesFilter.topTags(from: notes, limit: -3).isEmpty)
        // "Work" appears in both notes (count 2, deduped within n1); "alpha" & "Beta" tie at 1 -> alphabetical
        #expect(LeafspanShortNotesFilter.topTags(from: notes, limit: 8) == ["Work", "alpha", "Beta"])
        #expect(LeafspanShortNotesFilter.topTags(from: notes, limit: 2) == ["Work", "alpha"])

        #expect(LeafspanShortNotesFilter.filter(notes, by: .all).count == 2)
        #expect(LeafspanShortNotesFilter.filter(notes, by: .pinned).map(\.id) == ["Short Notes/1.md"])
        #expect(LeafspanShortNotesFilter.filter(notes, by: .voice).map(\.id) == ["Short Notes/1.md"])
        #expect(LeafspanShortNotesFilter.filter(notes, by: .tag("WORK")).count == 2)
        #expect(LeafspanShortNotesFilter.matchesTag(.tag("WORK"), tag: "work"))
        #expect(!LeafspanShortNotesFilter.matchesTag(.pinned, tag: "work"))

        #expect(!LeafspanShortNotesFilter.canEnterMerge(itemCount: 0))
        #expect(!LeafspanShortNotesFilter.canEnterMerge(itemCount: 1))
        #expect(LeafspanShortNotesFilter.canEnterMerge(itemCount: 2))
        #expect(LeafspanShortNotesFilter.filterForEnteringMerge(current: .pinned, notes: notes) == .all)
        #expect(LeafspanShortNotesFilter.filterForEnteringMerge(current: .tag("work"), notes: notes) == .tag("work"))
        #expect(LeafspanShortNotesFilter.filterForEnteringMerge(current: .pinned, notes: [n1]) == .pinned)

        #expect(LeafspanShortNotesFilter.reconciled(.pinned, for: [n2]) == .all)
        #expect(LeafspanShortNotesFilter.reconciled(.voice, for: [n2]) == .all)
        #expect(LeafspanShortNotesFilter.reconciled(.tag("WORK"), for: [n2]) == .tag("WORK"))
        #expect(LeafspanShortNotesFilter.reconciled(.tag("Beta"), for: [n2]) == .all)
    }

    @Test("LeafspanShortNotesSyncPolicy validates containment, UTF-16 BOM prefix, symlinks, directories, and cloud placeholders")
    func shortNotesSyncPolicyBoundaries() throws {
        let fm = FileManager.default
        let base = try makeTempDir("sync-policy")
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        let shortDir = vault.appendingPathComponent("Short Notes", isDirectory: true)
        try fm.createDirectory(at: shortDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        #expect(LeafspanShortNotesSyncPolicy.reloadTaskKey(root: nil, workspaceRevision: 3, reloadNonce: 1) == ":3:1")
        #expect(LeafspanShortNotesSyncPolicy.reloadTaskKey(root: vault, workspaceRevision: 4, reloadNonce: 2) == "\(vault.standardizedFileURL.path):4:2")

        let folderNote = shortDir.appendingPathComponent("quick.md")
        try "Body".write(to: folderNote, atomically: true, encoding: .utf8)

        let rootShortNote = vault.appendingPathComponent("root-short.md")
        let utf16Body = "---\r\ntype: short-note\r\n---\r\n\r\nUTF16 short note\r\n"
        var utf16Data = Data([0xFF, 0xFE])
        utf16Data.append(utf16Body.data(using: .utf16LittleEndian)!)
        try utf16Data.write(to: rootShortNote, options: .atomic)

        let ordinaryLongNote = vault.appendingPathComponent("long.md")
        try "# Ordinary Note\n\nJust prose.\n".write(to: ordinaryLongNote, atomically: true, encoding: .utf8)

        let textFileWithShortNoteFrontmatter = vault.appendingPathComponent("note.txt")
        try "---\ntype: short-note\n---\n\nText file".write(to: textFileWithShortNoteFrontmatter, atomically: true, encoding: .utf8)

        let escapedTarget = outside.appendingPathComponent("secret.md")
        try "---\ntype: short-note\n---\n\nOutside".write(to: escapedTarget, atomically: true, encoding: .utf8)
        let symlinkInsideVault = vault.appendingPathComponent("escaped.md")
        try fm.createSymbolicLink(at: symlinkInsideVault, withDestinationURL: escapedTarget)

        let subdirNamedMd = vault.appendingPathComponent("folder.md", isDirectory: true)
        try fm.createDirectory(at: subdirNamedMd, withIntermediateDirectories: true)

        let evictedNote = vault.appendingPathComponent("evicted.md")
        let evictedPlaceholder = vault.appendingPathComponent(".evicted.md.icloud")
        try Data("placeholder".utf8).write(to: evictedPlaceholder, options: .atomic)

        let knownURLs: Set<URL> = [vault.appendingPathComponent("./known.md").standardizedFileURL]
        #expect(LeafspanShortNotesSyncPolicy.shouldImmediatelyRefreshForSavedURL(
            vault.appendingPathComponent("known.md"),
            knownShortNoteURLs: knownURLs,
            workspaceRoot: vault
        ))
        #expect(LeafspanShortNotesSyncPolicy.shouldImmediatelyRefreshForSavedURL(
            folderNote,
            knownShortNoteURLs: [],
            workspaceRoot: vault
        ))
        #expect(!LeafspanShortNotesSyncPolicy.shouldImmediatelyRefreshForSavedURL(
            ordinaryLongNote,
            knownShortNoteURLs: [],
            workspaceRoot: vault
        ))

        #expect(LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: rootShortNote, workspaceRoot: vault))
        #expect(!LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: ordinaryLongNote, workspaceRoot: vault))
        #expect(!LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: textFileWithShortNoteFrontmatter, workspaceRoot: vault))
        #expect(!LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: symlinkInsideVault, workspaceRoot: vault))
        #expect(!LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: subdirNamedMd, workspaceRoot: vault))
        #expect(!LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(at: evictedNote, workspaceRoot: vault))

        #expect(LeafspanShortNotesSyncPolicy.shouldReloadForSavedMarkdown(url: folderNote, workspaceRoot: vault, knownShortNoteURLs: []))
        #expect(LeafspanShortNotesSyncPolicy.shouldReloadForSavedMarkdown(url: rootShortNote, workspaceRoot: vault, knownShortNoteURLs: []))
        #expect(!LeafspanShortNotesSyncPolicy.shouldReloadForSavedMarkdown(url: ordinaryLongNote, workspaceRoot: vault, knownShortNoteURLs: []))
        #expect(!LeafspanShortNotesSyncPolicy.shouldReloadForSavedMarkdown(url: escapedTarget, workspaceRoot: vault, knownShortNoteURLs: []))
    }

    private struct SimulatedTrashError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    @Test("promoteToLongNoteReport surfaces trash failure and preserves both files")
    func promoteToLongNoteReportSurfacesTrashFailure() throws {
        let fm = FileManager.default
        let vault = try makeTempDir("promote-trash-fail")
        defer { try? fm.removeItem(at: vault) }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "# Promote Guard\n\nBody survives trash failure.",
            tags: ["guard"],
            workspaceRoot: vault
        )

        let report = try LeafspanShortNoteStore.promoteToLongNoteReport(
            at: shortURL,
            workspaceRoot: vault,
            trashOriginal: { _ in throw SimulatedTrashError(message: "disk busy") }
        )

        #expect(!report.didTrashOriginal)
        #expect(report.trashErrorMessage == "disk busy")
        #expect(fm.fileExists(atPath: shortURL.path))
        #expect(fm.fileExists(atPath: report.url.path))
        let promotedText = try String(contentsOf: report.url, encoding: .utf8)
        #expect(promotedText.contains("Body survives trash failure."))
    }

    @Test("mergeToLongNoteReport reports partial original trash failures instead of swallowing errors")
    func mergeToLongNoteReportReportsPartialTrashFailure() throws {
        let fm = FileManager.default
        let vault = try makeTempDir("merge-trash-fail")
        defer { try? fm.removeItem(at: vault) }

        let firstURL = try LeafspanShortNoteStore.createShortNote(
            body: "First fleeting note",
            workspaceRoot: vault
        )
        let secondURL = try LeafspanShortNoteStore.createShortNote(
            body: "Second fleeting note",
            workspaceRoot: vault
        )

        let report = try LeafspanShortNoteStore.mergeToLongNoteReport(
            urls: [firstURL, secondURL],
            title: "Merged Summary",
            workspaceRoot: vault,
            removeOriginals: true,
            trashOriginal: { url in
                if url.standardizedFileURL.resolvingSymlinksInPath() == secondURL.standardizedFileURL.resolvingSymlinksInPath() {
                    throw SimulatedTrashError(message: "locked file")
                }
                try fm.removeItem(at: url)
            }
        )

        #expect(report.mergedCount == 2)
        #expect(report.trashedOriginalCount == 1)
        #expect(report.failedTrashCount == 1)
        #expect(report.firstTrashErrorMessage == "locked file")
        #expect(fm.fileExists(atPath: report.url.path))
        #expect(!fm.fileExists(atPath: firstURL.path))
        #expect(fm.fileExists(atPath: secondURL.path))
    }

    @Test("migrateLegacyQuickCaptureIfNeeded archives Quick Capture.md instead of hard-deleting it")
    func migrateLegacyQuickCaptureArchivesFileSafely() throws {
        let fm = FileManager.default
        let vault = try makeTempDir("migrate-archive")
        defer { try? fm.removeItem(at: vault) }

        let legacyURL = vault.appendingPathComponent("Quick Capture.md")
        let legacyContent = """
        # Quick Capture

        ## 2026-12-20 10:00

        First legacy capture #idea

        ## 2026-12-20 11:30

        Second legacy capture
        """
        try legacyContent.write(to: legacyURL, atomically: true, encoding: .utf8)

        let count = try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: vault)
        #expect(count == 2)
        #expect(!fm.fileExists(atPath: legacyURL.path))

        let archiveURL = vault.appendingPathComponent("Quick Capture (Migrated).md")
        #expect(fm.fileExists(atPath: archiveURL.path))
        let archivedText = try String(contentsOf: archiveURL, encoding: .utf8)
        #expect(archivedText.contains("First legacy capture"))

        let shortNotesDir = vault.appendingPathComponent("Short Notes", isDirectory: true)
        let migratedFiles = try fm.contentsOfDirectory(atPath: shortNotesDir.path).filter { $0.hasSuffix(".md") }
        #expect(migratedFiles.count == 2)
    }
}
