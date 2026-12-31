import Foundation
import XCTest
@testable import LeafspanShared

final class TemplateKitTests: XCTestCase {
    func testRenderSubstitutesBuiltInAndCustomVariablesWhilePreservingUnknownTokens() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9, minute: 5))!

        let template = """
        ---
        title: "{{title}}"
        date: {{ date }}
        project: {{project}}
        ---
        # {{title}} ({{year}}-{{month}}-{{day}} {{time}})
        Keep unknown: {{math_expr}}
        """

        let context = LeafspanTemplateContext(
            title: "Architecture Review",
            date: date,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US"),
            extraVariables: ["project": "Leafspan"]
        )

        let rendered = LeafspanTemplateKit.render(templateContent: template, context: context)
        XCTAssertTrue(rendered.contains("title: \"Architecture Review\""))
        XCTAssertTrue(rendered.contains("date: 2026-12-12"))
        XCTAssertTrue(rendered.contains("project: Leafspan"))
        XCTAssertTrue(rendered.contains("# Architecture Review (2026-12-12 09:05)"))
        XCTAssertTrue(rendered.contains("Keep unknown: {{math_expr}}"))
    }

    func testSeedDiscoverAndCreateNoteFromTemplateWithDeduplication() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTemplates-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let seeded = try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: false)
        XCTAssertEqual(seeded.count, 3)

        // Second seed call must be idempotent and never overwrite existing templates.
        let seededAgain = try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: false)
        XCTAssertTrue(seededAgain.isEmpty)

        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        XCTAssertEqual(discovered.map(\.name), ["Daily Note", "Meeting Notes", "Reading & Paper Note"])

        let meetingTemplate = try XCTUnwrap(discovered.first(where: { $0.name == "Meeting Notes" }))
        let firstNote = try LeafspanTemplateKit.createNote(
            from: meetingTemplate,
            in: root,
            workspaceRoot: root,
            title: "Weekly Sync"
        )
        XCTAssertEqual(firstNote.lastPathComponent, "Weekly Sync.md")
        let firstContent = try String(contentsOf: firstNote, encoding: .utf8)
        XCTAssertTrue(firstContent.contains("# Weekly Sync"))

        // Second note with same title deduplicates cleanly.
        let secondNote = try LeafspanTemplateKit.createNote(
            from: meetingTemplate,
            in: root,
            workspaceRoot: root,
            title: "Weekly Sync"
        )
        XCTAssertEqual(secondNote.lastPathComponent, "Weekly Sync 2.md")
    }

    func testSeedStarterTemplatesJapaneseCreatesThreeLocalizedTemplatesIdempotently() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTemplatesJA-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let seeded = try LeafspanTemplateKit.seedStarterTemplates(in: root, language: .japanese)
        XCTAssertEqual(seeded.count, 3)
        let names = Set(seeded.map(\.lastPathComponent))
        XCTAssertEqual(names, Set(["デイリーノート.md", "読書・論文ノート.md", "議事録.md"]))

        let seededAgain = try LeafspanTemplateKit.seedStarterTemplates(in: root, language: .japanese)
        XCTAssertTrue(seededAgain.isEmpty)

        let dailyContent = try String(contentsOf: root.appendingPathComponent("Templates/デイリーノート.md"), encoding: .utf8)
        XCTAssertTrue(dailyContent.contains("今日の最優先事項"))
    }

    func testDiscoverRejectsSymlinkTemplatesEscapingWorkspace() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTplRoot-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("LeafspanTplOut-\(UUID().uuidString)", isDirectory: true)
        let templatesDir = root.appendingPathComponent("Templates", isDirectory: true)
        try fm.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let valid = templatesDir.appendingPathComponent("Valid.md")
        try "# {{title}}".write(to: valid, atomically: true, encoding: .utf8)

        let secret = outside.appendingPathComponent("Outside.md")
        try "# Secret".write(to: secret, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: templatesDir.appendingPathComponent("Escape.md"), withDestinationURL: secret)

        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        XCTAssertEqual(discovered.map(\.name), ["Valid"])
    }

    func testDiscoverAndCreateNoteWorksWhenWorkspaceRootIsSymlinked() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanTplSymlink-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let templatesDir = realRoot.appendingPathComponent("Templates", isDirectory: true)
        let notesDir = realRoot.appendingPathComponent("Notes", isDirectory: true)
        try fm.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        try "# {{title}}".write(to: templatesDir.appendingPathComponent("Brief.md"), atomically: true, encoding: .utf8)

        let discovered = LeafspanTemplateKit.discoverTemplates(in: linkRoot)
        XCTAssertEqual(discovered.map(\.name), ["Brief"])
        let template = try XCTUnwrap(discovered.first)

        // Create note in canonicalized workspace root and canonicalized subfolder.
        let canonicalRoot = realRoot.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalNotesDir = notesDir.standardizedFileURL.resolvingSymlinksInPath()
        let rootNote = try LeafspanTemplateKit.createNote(from: template, in: canonicalRoot, workspaceRoot: linkRoot, title: "Root Note")
        let subNote = try LeafspanTemplateKit.createNote(from: template, in: canonicalNotesDir, workspaceRoot: linkRoot, title: "Sub Note")
        XCTAssertTrue(fm.fileExists(atPath: rootNote.path))
        XCTAssertTrue(fm.fileExists(atPath: subNote.path))
    }

    func testCreateNoteStripsUTF8BOMDecodesUTF16PreservesCRLFAndRejectsBinaryOrEvictedTemplates() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTplEncoding-\(UUID().uuidString)", isDirectory: true)
        let templatesDir = root.appendingPathComponent("Templates", isDirectory: true)
        try fm.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. UTF-8 with BOM + CRLF frontmatter template
        let bomCRLF = "---\r\ntitle: \"{{title}}\"\r\n---\r\n# {{title}}\r\n"
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(bomCRLF.utf8))
        let bomURL = templatesDir.appendingPathComponent("BOM.md")
        try bomData.write(to: bomURL)

        let bomTemplate = LeafspanNoteTemplate(url: bomURL, relativePath: "BOM.md")
        let bomNote = try LeafspanTemplateKit.createNote(from: bomTemplate, in: root, workspaceRoot: root, title: "Clean Frontmatter")
        let bomNoteData = try Data(contentsOf: bomNote)
        XCTAssertFalse(bomNoteData.starts(with: [0xEF, 0xBB, 0xBF]))
        let bomNoteText = try XCTUnwrap(String(data: bomNoteData, encoding: .utf8))
        XCTAssertTrue(bomNoteText.hasPrefix("---\r\ntitle: \"Clean Frontmatter\"\r\n---"))

        // 2. UTF-16LE template
        let utf16URL = templatesDir.appendingPathComponent("UTF16.md")
        var utf16Data = Data([0xFF, 0xFE])
        utf16Data.append(try XCTUnwrap("# {{title}}\nBody".data(using: .utf16LittleEndian)))
        try utf16Data.write(to: utf16URL)
        let utf16Template = LeafspanNoteTemplate(url: utf16URL, relativePath: "UTF16.md")
        let utf16Note = try LeafspanTemplateKit.createNote(from: utf16Template, in: root, workspaceRoot: root, title: "Unicode Note")
        XCTAssertEqual(try String(contentsOf: utf16Note, encoding: .utf8), "# Unicode Note\nBody")

        // 3. Binary template is rejected
        let binaryURL = templatesDir.appendingPathComponent("Corrupt.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: binaryURL)
        let binaryTemplate = LeafspanNoteTemplate(url: binaryURL, relativePath: "Corrupt.md")
        XCTAssertThrowsError(try LeafspanTemplateKit.createNote(from: binaryTemplate, in: root, workspaceRoot: root, title: "Bad")) { error in
            XCTAssertEqual(error as? LeafspanTemplateError, .unreadableTemplate)
        }

        // 4. Evicted .icloud placeholder at template path is rejected
        let evictedURL = templatesDir.appendingPathComponent("Evicted.md")
        let hiddenPlaceholder = templatesDir.appendingPathComponent(".Evicted.md.icloud")
        try Data("placeholder".utf8).write(to: hiddenPlaceholder)
        let evictedTemplate = LeafspanNoteTemplate(url: evictedURL, relativePath: "Evicted.md")
        XCTAssertThrowsError(try LeafspanTemplateKit.createNote(from: evictedTemplate, in: root, workspaceRoot: root, title: "Evicted")) { error in
            XCTAssertEqual(error as? LeafspanTemplateError, .unreadableTemplate)
        }
    }

    func testSeedStarterTemplatesRejectsSymlinkDirectoryAndSkipsPlaceholdersAndSymlinks() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanTplSeedSec-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let templatesLink = root.appendingPathComponent("Templates", isDirectory: true)
        try fm.createSymbolicLink(at: templatesLink, withDestinationURL: outside)
        XCTAssertThrowsError(try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: false)) { error in
            XCTAssertEqual(error as? LeafspanTemplateError, .outsideWorkspace)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), [])

        try fm.removeItem(at: templatesLink)
        try fm.createDirectory(at: templatesLink, withIntermediateDirectories: true)

        // Pre-seed a broken symlink and an evicted .icloud placeholder for existing template names;
        // seeding must not overwrite them and must avoid colliding on createNote.
        let placeholder = templatesLink.appendingPathComponent(".Daily Note.md.icloud")
        try Data("evicted".utf8).write(to: placeholder)
        let brokenLink = templatesLink.appendingPathComponent("Meeting Notes.md")
        try fm.createSymbolicLink(at: brokenLink, withDestinationURL: outside.appendingPathComponent("NonExistent.md"))

        let seeded = try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: false)
        XCTAssertEqual(seeded.map(\.lastPathComponent), ["Reading & Paper Note.md"])

        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        XCTAssertEqual(discovered.map(\.name), ["Reading & Paper Note"])

        // Destination collision guard skips .icloud placeholder and broken symlink
        try Data("evicted".utf8).write(to: root.appendingPathComponent(".Draft.md.icloud"))
        let created = try LeafspanTemplateKit.createNote(from: discovered[0], in: root, workspaceRoot: root, title: "Draft")
        XCTAssertEqual(created.lastPathComponent, "Draft 2.md")
    }

    func testDiscoverRespectsIgnoreRulesAndSkipsSymlinkedSubdirectories() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanTplIgnore-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let templatesDir = root.appendingPathComponent("Templates", isDirectory: true)
        let archiveDir = templatesDir.appendingPathComponent("Archive", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "Templates/Archive/\n".write(to: root.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)
        try "# Active".write(to: templatesDir.appendingPathComponent("Active.md"), atomically: true, encoding: .utf8)
        try "# Archived".write(to: archiveDir.appendingPathComponent("Old.md"), atomically: true, encoding: .utf8)
        try "# Secret".write(to: outside.appendingPathComponent("Secret.md"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: templatesDir.appendingPathComponent("LinkedSub"), withDestinationURL: outside)

        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        XCTAssertEqual(discovered.map(\.name), ["Active"])
    }
}
