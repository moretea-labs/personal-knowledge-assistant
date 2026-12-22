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
}
