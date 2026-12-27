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

    @Test("Does not overwrite existing region excerpt PNG on rapid same-second captures and skips invalid PDFs without writing")
    func avoidsRegionExcerptCollisionsAndOrphanedFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-collision-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Exam.pdf")
        let firstPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let secondPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x02])

        let md1 = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            firstPNG,
            pdfURL: pdf,
            page: 2,
            targetDirectory: root,
            root: root
        )
        let md2 = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            secondPNG,
            pdfURL: pdf,
            page: 2,
            targetDirectory: root,
            root: root
        )
        #expect(md1 != nil)
        #expect(md2 != nil)
        #expect(md1 != md2)

        let assetsDir = root.appendingPathComponent("assets", isDirectory: true)
        let savedFiles = try FileManager.default.contentsOfDirectory(at: assetsDir, includingPropertiesForKeys: nil)
        #expect(savedFiles.count == 2)
        let payloads = try Set(savedFiles.map { try Data(contentsOf: $0) })
        #expect(payloads == [firstPNG, secondPNG])

        // Invalid page or external PDF must not leave orphaned PNGs on disk.
        let invalidDir = root.appendingPathComponent("invalid-target", isDirectory: true)
        try FileManager.default.createDirectory(at: invalidDir, withIntermediateDirectories: true)
        let outsidePDF = URL(fileURLWithPath: "/etc/hosts")
        let invalidPage = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            firstPNG,
            pdfURL: pdf,
            page: 0,
            targetDirectory: invalidDir,
            root: root
        )
        let outsideResult = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            firstPNG,
            pdfURL: outsidePDF,
            page: 1,
            targetDirectory: invalidDir,
            root: root
        )
        #expect(invalidPage == nil)
        #expect(outsideResult == nil)
        #expect(!FileManager.default.fileExists(atPath: invalidDir.appendingPathComponent("assets").path))
    }

    @Test("Normalizes CRLF newlines in task and note snippets and encodes special chars in region image paths")
    func normalizesCRLFAndEncodesRegionImagePaths() throws {
        let root = URL(fileURLWithPath: "/tmp/leafspan-crlf-root", isDirectory: true)
        let pdf = root.appendingPathComponent("Guide.pdf")

        let task = LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(
            excerptText: "Line 1\r\nLine 2",
            pdfURL: pdf,
            page: 2,
            root: root
        )
        #expect(task?.contains("> Line 1\n> Line 2") == true)
        #expect(task?.contains("> \n") == false)

        let fp = try #require(LeafspanPDFSourceAnchor.fingerprint(for: "Line 1\r\nLine 2"))
        let anchor = try #require(
            LeafspanPDFSourceAnchor(
                page: 2,
                normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)],
                fingerprint: fp
            )
        )
        let snippet = LeafspanPDFPageReference.noteSnippet(
            for: pdf,
            page: 2,
            root: root,
            selectedText: "Line 1\r\nLine 2",
            anchor: anchor
        )
        #expect(snippet?.contains("> Line 1\n> Line 2") == true)
        #expect(snippet?.contains("> \n") == false)

        let region = LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(
            imageRelativePath: "assets/fig (1)#v2.png",
            pdfURL: pdf,
            page: 2,
            root: root
        )
        #expect(region?.contains("![excerpt](assets/fig%20%281%29%23v2.png)") == true)
    }

    @Test("Formats dropped workspace files with escaped labels, safe URL encoding, and case-insensitive Markdown extensions")
    func formatsDroppedFilesWithSpecialCharactersAndUppercaseExtensions() {
        let root = URL(fileURLWithPath: "/tmp/leafspan-drop-edge", isDirectory: true)
        let note = root.appendingPathComponent("Notes/Active.md")
        let upperMD = root.appendingPathComponent("Notes/README.MD")
        let mixedMD = root.appendingPathComponent("Guides/Intro.Markdown")
        let pdf = root.appendingPathComponent("Papers/1) Intro [Draft].pdf")
        let image = root.appendingPathComponent("Figures/Diagram (1)#v2.png")

        let formatted = LeafspanDropLinkFormatter.formatDroppedFileLinks(
            [upperMD, mixedMD, pdf, image],
            relativeTo: note,
            workspaceRoot: root
        )
        #expect(formatted == """
        [[Notes/README]]
        [[Guides/Intro]]
        [1) Intro &#91;Draft&#93;](../Papers/1%29%20Intro%20%5BDraft%5D.pdf)
        ![Diagram (1)#v2](../Figures/Diagram%20%281%29%23v2.png)
        """)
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

    @Test("Round-trips WikiLinks containing percent signs, @, colons, parentheses, CJK, and fragments without double-decoding")
    func roundTripsSpecialWikiLinkTargets() throws {
        let cases: [(input: String, expectedTarget: String, expectedFragment: String?)] = [
            ("100% Done", "100% Done", nil),
            ("Folder/50% Off", "Folder/50% Off", nil),
            ("a%20b", "a%20b", nil),
            ("Note#50% Complete", "Note", "50% Complete"),
            ("@daily", "@daily", nil),
            ("alice@notes", "alice@notes", nil),
            ("Team/@meeting", "Team/@meeting", nil),
            ("Note:10", "Note:10", nil),
            ("Part 1: Overview", "Part 1: Overview", nil),
            ("Note (1)#Section (A)", "Note (1)", "Section (A)"),
            ("1) Item", "1) Item", nil),
            ("学习笔记/总结#第一节 (重点)", "学习笔记/总结", "第一节 (重点)"),
            ("Books/Study Guide.pdf#page=5", "Books/Study Guide.pdf", "page=5")
        ]

        for entry in cases {
            let encoded = try #require(LeafspanWikiLinkCodec.encodeTarget(entry.input))
            #expect(!encoded.contains("@"))
            #expect(!encoded.contains("("))
            #expect(!encoded.contains(")"))

            let wikiURL = try #require(LeafspanWikiLinkCodec.wikiLinkURL(for: entry.input))
            let decoded = try #require(LeafspanWikiLinkCodec.decodeTarget(from: wikiURL))
            #expect(decoded.target == entry.expectedTarget)
            #expect(decoded.fragment == entry.expectedFragment)

            let relative = try #require(LeafspanWikiLinkCodec.relativeURL(fromWikiLink: wikiURL))
            let relativeComponents = try #require(URLComponents(url: relative, resolvingAgainstBaseURL: false))
            #expect(relative.scheme == nil)
            #expect(relative.relativePath == entry.expectedTarget)
            #expect(relativeComponents.fragment == entry.expectedFragment)
        }

        // Also preserve legacy/unencoded authority tokens (@, :port, ///path, %23) if passed directly.
        let unencodedAt = try #require(URL(string: "leafspan-wikilink://@daily"))
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: unencodedAt)?.target == "@daily")

        let unencodedUser = try #require(URL(string: "leafspan-wikilink://alice@notes/Sub"))
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: unencodedUser)?.target == "alice@notes/Sub")

        let unencodedPort = try #require(URL(string: "leafspan-wikilink://Note:10"))
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: unencodedPort)?.target == "Note:10")

        let tripleSlash = try #require(URL(string: "leafspan-wikilink:///Books/Note"))
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: tripleSlash)?.target == "Books/Note")

        let encodedHashInTitle = try #require(URL(string: "leafspan-wikilink://C%23%20Notes"))
        let decodedHash = try #require(LeafspanWikiLinkCodec.decodeTarget(from: encodedHashInTitle))
        #expect(decodedHash.target == "C# Notes")
        #expect(decodedHash.fragment == nil)
    }

    @Test("Allows toggling PDF Dark Comfort off and back on when Auto-Dark is active in Dark Appearance")
    func togglesDarkComfortWithAutoFollowInDarkAppearance() {
        let initial = LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: false,
            autoFollowsDarkAppearance: true,
            isDarkAppearance: true
        )
        #expect(initial.isAutoDarkActive)
        #expect(initial.isEffectiveDarkComfort)

        let toggledOff = LeafspanPDFDarkComfortPolicy.toggled(initial)
        #expect(!toggledOff.isEffectiveDarkComfort)
        #expect(toggledOff.sessionOverride == false)
        #expect(!toggledOff.manualEnabled)

        let toggledBackOn = LeafspanPDFDarkComfortPolicy.toggled(toggledOff)
        #expect(toggledBackOn.isEffectiveDarkComfort)
        #expect(toggledBackOn.sessionOverride == true)
        #expect(!toggledBackOn.manualEnabled)

        let alsoManual = LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: true,
            autoFollowsDarkAppearance: true,
            isDarkAppearance: true
        )
        let manualToggledOff = LeafspanPDFDarkComfortPolicy.toggled(alsoManual)
        #expect(!manualToggledOff.isEffectiveDarkComfort)
        #expect(manualToggledOff.sessionOverride == false)
    }

    @Test("Toggles persistent manual preference when Auto-Dark is inactive or in Light Appearance")
    func togglesManualDarkComfortOutsideAutoDark() {
        let lightMode = LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: false,
            autoFollowsDarkAppearance: true,
            isDarkAppearance: false,
            sessionOverride: false
        )
        #expect(!lightMode.isAutoDarkActive)

        let turnedOn = LeafspanPDFDarkComfortPolicy.toggled(lightMode)
        #expect(turnedOn.isEffectiveDarkComfort)
        #expect(turnedOn.manualEnabled)
        #expect(turnedOn.sessionOverride == nil)

        let turnedOff = LeafspanPDFDarkComfortPolicy.toggled(turnedOn)
        #expect(!turnedOff.isEffectiveDarkComfort)
        #expect(!turnedOff.manualEnabled)
        #expect(turnedOff.sessionOverride == nil)
    }

    @Test("Extracts first valid PDF page reference link from card text")
    func extractsFirstPDFReference() {
        let valid = LeafspanPDFStudyHelper.extractFirstPDFReference(
            from: "Key theorem\n[Linear Algebra p.12](Papers/Linear%20Algebra.pdf#page=12)"
        )
        #expect(valid?.page == 12)
        #expect(valid?.url.relativeString == "Papers/Linear%20Algebra.pdf#page=12")

        let skipsNonPDF = LeafspanPDFStudyHelper.extractFirstPDFReference(
            from: "[Note](notes.md#heading) and [Paper p.4](paper.pdf#page=4)"
        )
        #expect(skipsNonPDF?.page == 4)

        #expect(LeafspanPDFStudyHelper.extractFirstPDFReference(from: "[Paper](paper.pdf)") == nil)
        #expect(LeafspanPDFStudyHelper.extractFirstPDFReference(from: "[Note](notes.md#page=3)") == nil)
        #expect(LeafspanPDFStudyHelper.extractFirstPDFReference(from: "Plain card text") == nil)
    }

    @Test("Preserves trailing PDF page link when truncating long study reference cards")
    func truncatesPreservingPDFLink() {
        let prefix = String(repeating: "A", count: 260)
        let link = "[Paper p.7](Papers/Study.pdf#page=7)"
        let truncated = LeafspanPDFStudyHelper.truncatePreservingPDFLink("\(prefix)\n\(link)", maxLength: 240)
        #expect(truncated.count <= 240)
        #expect(truncated.contains(link))
        #expect(LeafspanPDFStudyHelper.extractFirstPDFReference(from: truncated)?.page == 7)
    }
}
