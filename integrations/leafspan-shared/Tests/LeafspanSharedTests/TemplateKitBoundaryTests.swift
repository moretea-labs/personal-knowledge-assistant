import Foundation
import Testing
@testable import LeafspanShared

@Suite("TemplateKit Boundary Tests")
struct TemplateKitBoundaryTests {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanTplBoundary-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeUTCContext(
        title: String = "Spec",
        extraVariables: [String: String] = [:]
    ) -> LeafspanTemplateContext {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 14, minute: 7))!
        return LeafspanTemplateContext(
            title: title,
            date: date,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US_POSIX"),
            extraVariables: extraVariables
        )
    }

    @Test("Render preserves unclosed, empty, and unknown placeholders without recursive expansion")
    func renderUnclosedEmptyAndNonRecursive() {
        let context = makeUTCContext(
            title: "Plan",
            extraVariables: [
                "a": "{{b}}",
                "b": "expanded",
                "  Project  ": "Leafspan",
                "year": "2099"
            ]
        )
        let content = """
        empty={{}}
        unknown={{foo}}
        nested={{a}}
        trimmed={{ PROJECT }}
        override={{year}}
        datetime={{datetime}}
        weekday={{weekday}}
        unclosed={{title
        """
        let rendered = LeafspanTemplateKit.render(templateContent: content, context: context)
        #expect(rendered.contains("empty={{}}"))
        #expect(rendered.contains("unknown={{foo}}"))
        #expect(rendered.contains("nested={{b}}"))
        #expect(!rendered.contains("nested=expanded"))
        #expect(rendered.contains("trimmed=Leafspan"))
        #expect(rendered.contains("override=2099"))
        #expect(rendered.contains("datetime=2026-12-25 14:07"))
        #expect(rendered.contains("weekday=Friday"))
        #expect(rendered.contains("unclosed={{title"))
    }

    @Test("templatesDirectory falls back to lowercase templates/ and discovers .markdown files")
    func lowercaseFolderAndMarkdownExtension() throws {
        let root = try makeTempDir("lower")
        defer { try? FileManager.default.removeItem(at: root) }

        let lowerDir = root.appendingPathComponent("templates", isDirectory: true)
        try FileManager.default.createDirectory(at: lowerDir, withIntermediateDirectories: true)
        try "# {{title}}".write(to: lowerDir.appendingPathComponent("Alpha.markdown"), atomically: true, encoding: .utf8)
        try "# Ignored".write(to: lowerDir.appendingPathComponent("Skip.txt"), atomically: true, encoding: .utf8)

        #expect(LeafspanTemplateKit.templatesDirectory(in: root).lastPathComponent == "templates")
        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        #expect(discovered.map(\.name) == ["Alpha"])
        #expect(discovered.map(\.relativePath) == ["Alpha.markdown"])
    }

    @Test("discoverTemplates enforces maxTemplates cap and skips oversized templates")
    func discoverMaxCapAndOversizedSkip() throws {
        let root = try makeTempDir("cap")
        defer { try? FileManager.default.removeItem(at: root) }

        let templatesDir = root.appendingPathComponent("Templates", isDirectory: true)
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try "# A".write(to: templatesDir.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        try "# B".write(to: templatesDir.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        try "# C".write(to: templatesDir.appendingPathComponent("C.md"), atomically: true, encoding: .utf8)

        // Larger than 512 KiB limit
        let huge = Data(repeating: 0x41, count: 512 * 1024 + 1)
        try huge.write(to: templatesDir.appendingPathComponent("Huge.md"))

        #expect(LeafspanTemplateKit.discoverTemplates(in: root, maxTemplates: 0).isEmpty)
        #expect(LeafspanTemplateKit.discoverTemplates(in: root, maxTemplates: 2).count == 2)
        let all = LeafspanTemplateKit.discoverTemplates(in: root)
        #expect(all.map(\.name) == ["A", "B", "C"])
    }

    @Test("seedStarterTemplates supports Chinese templates and stays idempotent")
    func seedChineseTemplatesIdempotent() throws {
        let root = try makeTempDir("zh-seed")
        defer { try? FileManager.default.removeItem(at: root) }

        let first = try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: true)
        #expect(first.count == 3)
        let second = try LeafspanTemplateKit.seedStarterTemplates(in: root, preferChinese: true)
        #expect(second.isEmpty)

        let discovered = LeafspanTemplateKit.discoverTemplates(in: root)
        #expect(Set(discovered.map(\.name)) == Set(["每日记录", "读书与论文笔记", "会议纪要"]))
    }

    @Test("createNote rejects template or destination outside workspace")
    func createNoteRejectsOutsideWorkspace() throws {
        let base = try makeTempDir("outside")
        defer { try? FileManager.default.removeItem(at: base) }

        let workspace = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        let templatesDir = workspace.appendingPathComponent("Templates", isDirectory: true)
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let insideTemplateURL = templatesDir.appendingPathComponent("Inside.md")
        try "# {{title}}".write(to: insideTemplateURL, atomically: true, encoding: .utf8)
        let insideTemplate = LeafspanNoteTemplate(url: insideTemplateURL, relativePath: "Inside.md")

        let outsideTemplateURL = outside.appendingPathComponent("Outside.md")
        try "# Secret".write(to: outsideTemplateURL, atomically: true, encoding: .utf8)
        let outsideTemplate = LeafspanNoteTemplate(url: outsideTemplateURL, relativePath: "Outside.md")

        #expect(throws: LeafspanTemplateError.outsideWorkspace) {
            try LeafspanTemplateKit.createNote(
                from: outsideTemplate,
                in: workspace,
                workspaceRoot: workspace,
                title: "Blocked"
            )
        }
        #expect(throws: LeafspanTemplateError.outsideWorkspace) {
            try LeafspanTemplateKit.createNote(
                from: insideTemplate,
                in: outside,
                workspaceRoot: workspace,
                title: "Blocked"
            )
        }
    }

    @Test("createNote sanitizes forbidden characters, handles empty and dot-only titles, and skips broken symlinks")
    func createNoteFilenameSanitizationAndSymlinkCollision() throws {
        let root = try makeTempDir("sanitize")
        defer { try? FileManager.default.removeItem(at: root) }

        let templatesDir = root.appendingPathComponent("Templates", isDirectory: true)
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        let templateURL = templatesDir.appendingPathComponent("Meeting.md")
        try "# {{title}}".write(to: templateURL, atomically: true, encoding: .utf8)
        let template = LeafspanNoteTemplate(url: templateURL, relativePath: "Meeting.md")

        let sanitized = try LeafspanTemplateKit.createNote(
            from: template,
            in: root,
            workspaceRoot: root,
            title: "  ..A/B\\C:D?E%F*G|H\"I<J>..  "
        )
        #expect(sanitized.lastPathComponent == "A-B-C-D-E-F-G-H-I-J-.md")

        let emptyTitle = try LeafspanTemplateKit.createNote(
            from: template,
            in: root,
            workspaceRoot: root,
            title: ""
        )
        #expect(emptyTitle.lastPathComponent == "Meeting.md")

        let dotOnlyTitle = try LeafspanTemplateKit.createNote(
            from: template,
            in: root,
            workspaceRoot: root,
            title: "..."
        )
        #expect(dotOnlyTitle.lastPathComponent == "Untitled.md")

        // Pre-seed a broken symlink at target name; next note must deduplicate to `Collision 2.md`.
        let brokenTarget = root.appendingPathComponent("missing.md")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Collision.md"),
            withDestinationURL: brokenTarget
        )
        let deduped = try LeafspanTemplateKit.createNote(
            from: template,
            in: root,
            workspaceRoot: root,
            title: "Collision"
        )
        #expect(deduped.lastPathComponent == "Collision 2.md")
    }
}
