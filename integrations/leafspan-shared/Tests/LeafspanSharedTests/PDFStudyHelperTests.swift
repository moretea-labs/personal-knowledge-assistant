import Foundation
import Testing
@testable import LeafspanShared

@Suite("PDF Study Helper")
struct PDFStudyHelperTests {
    @Test("Formats neutral region excerpt markdown with clickable page backlink")
    func formatsRegionExcerptMarkdown() {
        let root = URL(fileURLWithPath: "/tmp/leafspan-study-root", isDirectory: true)
        let pdf = root.appendingPathComponent("Papers/Algorithm Notes.pdf")

        let normal = LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(
            imageRelativePath: "assets/formula p3.png",
            pdfURL: pdf,
            page: 3,
            root: root,
            asTask: false
        )
        #expect(normal != nil)
        #expect(normal?.hasPrefix("> [") == true)
        #expect(normal?.contains("#page=3") == true)
        #expect(normal?.contains("![excerpt](assets/formula%20p3.png)") == true)

        let task = LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(
            imageRelativePath: "assets/q12.png",
            pdfURL: pdf,
            page: 12,
            root: root,
            asTask: true
        )
        #expect(task?.hasPrefix("- [ ] [") == true)
        #expect(task?.contains("#page=12") == true)
    }

    @Test("Formats neutral task excerpt markdown with and without excerpt text")
    func formatsTaskExcerptMarkdown() {
        let root = URL(fileURLWithPath: "/tmp/leafspan-study-root", isDirectory: true)
        let pdf = root.appendingPathComponent("Exam/2026-Mock.pdf")

        let emptyExcerpt = LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(
            excerptText: "   \n ",
            pdfURL: pdf,
            page: 5,
            root: root
        )
        #expect(emptyExcerpt != nil)
        #expect(emptyExcerpt?.hasPrefix("- [ ] [") == true)
        #expect(emptyExcerpt?.contains("#page=5") == true)
        #expect(emptyExcerpt?.contains("\n>") == false)

        let multiLine = LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(
            excerptText: "Line 1\nLine 2",
            pdfURL: pdf,
            page: 8,
            root: root
        )
        #expect(multiLine?.contains("> Line 1\n> Line 2") == true)
        #expect(multiLine?.contains("#page=8") == true)
    }

    @Test("Saves sanitized region excerpt PNG into assets directory and returns markdown backlink")
    func savesRegionExcerptPNG() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-study-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Linear Algebra (2026)!.pdf")
        let dummyPNG = Data([0x89, 0x50, 0x4E, 0x47])
        let md = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            dummyPNG,
            pdfURL: pdf,
            page: 4,
            targetDirectory: root,
            root: root
        )
        #expect(md != nil)
        #expect(md?.contains("#page=4") == true)
        #expect(md?.contains("![excerpt](assets/Linear-Algebra--2026-p4-") == true)

        let assetsDir = root.appendingPathComponent("assets", isDirectory: true)
        let savedFiles = try FileManager.default.contentsOfDirectory(at: assetsDir, includingPropertiesForKeys: nil)
        #expect(savedFiles.count == 1)
        #expect(try Data(contentsOf: savedFiles[0]) == dummyPNG)
    }

    @Test("Formats dropped workspace files into canonical embeds and links while skipping external files")
    func formatsDroppedFileLinks() {
        let root = URL(fileURLWithPath: "/tmp/leafspan-drop-root", isDirectory: true)
        let note = root.appendingPathComponent("Notes/Active.md")
        let leafnote = root.appendingPathComponent("Sketches/Flow.leafnote")
        let md = root.appendingPathComponent("Notes/Related Note.md")
        let pdf = root.appendingPathComponent("Papers/Paper 1.pdf")
        let external = URL(fileURLWithPath: "/etc/hosts")

        let formatted = LeafspanDropLinkFormatter.formatDroppedFileLinks(
            [leafnote, md, pdf, external],
            relativeTo: note,
            workspaceRoot: root
        )
        #expect(formatted != nil)
        #expect(formatted?.contains("![[Sketches/Flow.leafnote]]") == true)
        #expect(formatted?.contains("[[Notes/Related Note]]") == true)
        #expect(formatted?.contains("[Paper 1](../Papers/Paper%201.pdf)") == true)
        #expect(formatted?.contains("hosts") == false)
    }

    @Test("Preserves fragments when encoding Markdown links with spaces")
    func preservesFragmentsInMarkdownLinksWithSpaces() {
        let rel = LeafspanWikiLinkCodec.linkURL(for: "Books/Study Guide.pdf#page=12")
        #expect(rel?.relativePath == "Books/Study Guide.pdf")
        #expect(rel?.fragment == "page=12")

        let web = LeafspanWikiLinkCodec.linkURL(for: "https://example.com/a b#sec-2")
        #expect(web?.scheme == "https")
        #expect(web?.fragment == "sec-2")
    }
}
