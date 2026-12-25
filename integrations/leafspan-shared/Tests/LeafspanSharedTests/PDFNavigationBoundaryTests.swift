import CoreGraphics
import Foundation
import Testing
@testable import LeafspanShared

@Suite("PDFNavigationBoundaryTests")
struct PDFNavigationBoundaryTests {

    @Test("Source anchor init and fragment parse handle exact boundary limits")
    func sourceAnchorBoundaryLimits() throws {
        let fp = try #require(LeafspanPDFSourceAnchor.fingerprint(for: "Boundary check"))

        // Exactly maxRects is allowed; maxRects + 1 is rejected.
        let unitRect = CGRect(x: 0.0, y: 0.0, width: 0.05, height: 0.05)
        let exactMax = Array(repeating: unitRect, count: LeafspanPDFSourceAnchor.maxRects)
        let anchor = try #require(LeafspanPDFSourceAnchor(page: 1, normalizedRects: exactMax, fingerprint: fp))
        #expect(anchor.normalizedRects.count == LeafspanPDFSourceAnchor.maxRects)

        let overMax = exactMax + [unitRect]
        #expect(LeafspanPDFSourceAnchor(page: 1, normalizedRects: overMax, fingerprint: fp) == nil)

        // Tolerance boundary at 1.000_01 allowed; 1.000_02 rejected.
        let atTolerance = CGRect(x: 0.5, y: 0.5, width: 0.500_01, height: 0.500_01)
        #expect(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [atTolerance], fingerprint: fp) != nil)
        let pastTolerance = CGRect(x: 0.5, y: 0.5, width: 0.500_02, height: 0.2)
        #expect(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [pastTolerance], fingerprint: fp) == nil)

        // Fragment rejections: empty pair, missing value, non-finite numbers, negative origin.
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=1&=x&rects=0.1,0.1,0.1,0.1&fp=\(fp)") == nil)
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=abc&rects=0.1,0.1,0.1,0.1&fp=\(fp)") == nil)
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=nan,0.1,0.1,0.1&fp=\(fp)") == nil)
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=0.1,0.1,inf,0.1&fp=\(fp)") == nil)
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=-0.01,0.1,0.1,0.1&fp=\(fp)") == nil)
        #expect(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=0.1,0.1,0.1,0.1") == nil)
    }

    @Test("PDFStudyHelper formats region and task excerpt Markdown with encoding and guards")
    func pdfStudyHelperFormatting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-study-fmt-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("leafspan-study-out-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let pdf = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)
        let outsidePDF = outside.appendingPathComponent("Secret.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: outsidePDF)

        // Invalid page / outside root returns nil.
        #expect(LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(imageRelativePath: "assets/a.png", pdfURL: pdf, page: 0, root: root) == nil)
        #expect(LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(imageRelativePath: "assets/a.png", pdfURL: outsidePDF, page: 1, root: root) == nil)
        #expect(LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: "text", pdfURL: outsidePDF, page: 1, root: root) == nil)
        #expect(LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: "text", pdfURL: pdf, page: -1, root: root) == nil)

        // Quote vs task region formatting with reserved chars encoded.
        let quoteMD = try #require(
            LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(
                imageRelativePath: "assets/fig #1 (a)?b%.png",
                pdfURL: pdf,
                page: 3,
                root: root,
                asTask: false
            )
        )
        #expect(quoteMD.hasPrefix("> [Paper.pdf · p. 3](/Paper.pdf#page=3)\n\n"))
        #expect(quoteMD.contains("![excerpt](assets/fig%20%231%20%28a%29%3Fb%25.png)"))

        let taskMD = try #require(
            LeafspanPDFStudyHelper.formatRegionExcerptMarkdown(
                imageRelativePath: "assets/box.png",
                pdfURL: pdf,
                page: 4,
                root: root,
                asTask: true
            )
        )
        #expect(taskMD.hasPrefix("- [ ] [Paper.pdf · p. 4](/Paper.pdf#page=4)\n\n"))

        // Task excerpt with nil/whitespace omits quote block; multi-line CRLF normalizes.
        let emptyTask = try #require(LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: "  \n\t ", pdfURL: pdf, page: 2, root: root))
        #expect(emptyTask == "- [ ] [Paper.pdf · p. 2](/Paper.pdf#page=2)\n")

        let nilTask = try #require(LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: nil, pdfURL: pdf, page: 2, root: root))
        #expect(nilTask == "- [ ] [Paper.pdf · p. 2](/Paper.pdf#page=2)\n")

        let multilineTask = try #require(LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: "line1\r\nline2", pdfURL: pdf, page: 5, root: root))
        #expect(multilineTask == "- [ ] [Paper.pdf · p. 5](/Paper.pdf#page=5)\n> line1\n> line2\n")
    }

    @Test("PDFStudyHelper saveRegionExcerptPNG validates first, sanitizes stem, and deduplicates names")
    func saveRegionExcerptPNGBoundaries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-study-png-\(UUID().uuidString)", isDirectory: true)
        let targetDir = root.appendingPathComponent("notes", isDirectory: true)
        let assetsDir = targetDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // All-punctuation stem falls back to "pdf-excerpt".
        let punctPDF = root.appendingPathComponent("!!!.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: punctPDF)

        // Empty PNG payload must NOT create assets/ directory.
        let emptyRejected = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data(),
            pdfURL: punctPDF,
            page: 2,
            targetDirectory: targetDir,
            root: root
        )
        #expect(emptyRejected == nil)
        #expect(!fm.fileExists(atPath: assetsDir.path))

        // Invalid page must NOT create assets/ directory.
        let rejected = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data([0x89, 0x50, 0x4E, 0x47]),
            pdfURL: punctPDF,
            page: 0,
            targetDirectory: targetDir,
            root: root
        )
        #expect(rejected == nil)
        #expect(!fm.fileExists(atPath: assetsDir.path))

        // Target directory outside workspace root must be rejected before creating assets/.
        let outsideTarget = fm.temporaryDirectory.appendingPathComponent("leafspan-study-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outsideTarget, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outsideTarget) }
        let outsideRejected = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data([0x89, 0x50, 0x4E, 0x47]),
            pdfURL: punctPDF,
            page: 2,
            targetDirectory: outsideTarget,
            root: root
        )
        #expect(outsideRejected == nil)
        #expect(!fm.fileExists(atPath: outsideTarget.appendingPathComponent("assets").path))

        let fixedNow = Date(timeIntervalSince1970: 1_798_187_517)

        // First write succeeds with sanitized fallback stem.
        let firstRaw = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data([0x89, 0x50, 0x4E, 0x47]),
            pdfURL: punctPDF,
            page: 2,
            targetDirectory: targetDir,
            root: root,
            asTask: true,
            now: fixedNow
        )
        let firstMD = try #require(firstRaw)
        #expect(firstMD.hasPrefix("- [ ] [!!!.pdf · p. 2]"))
        #expect(firstMD.contains("![excerpt](assets/pdf-excerpt-p2-1798187517.png)"))

        // Second write with the same timestamp collides and appends -2 suffix deterministically.
        let secondRaw = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data([0x89, 0x50, 0x4E, 0x47]),
            pdfURL: punctPDF,
            page: 2,
            targetDirectory: targetDir,
            root: root,
            asTask: false,
            now: fixedNow
        )
        let secondMD = try #require(secondRaw)
        #expect(secondMD.hasPrefix("> [!!!.pdf · p. 2]"))
        #expect(secondMD.contains("![excerpt](assets/pdf-excerpt-p2-1798187517-2.png)"))
        let savedFiles = try fm.contentsOfDirectory(atPath: assetsDir.path).sorted()
        #expect(savedFiles == ["pdf-excerpt-p2-1798187517-2.png", "pdf-excerpt-p2-1798187517.png"])

        // Symlinked assets directory pointing outside workspace must be rejected without writing.
        let symlinkNoteDir = root.appendingPathComponent("symlink-notes", isDirectory: true)
        try fm.createDirectory(at: symlinkNoteDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: symlinkNoteDir.appendingPathComponent("assets"), withDestinationURL: outsideTarget)
        let symlinkRejected = try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
            Data([0x89, 0x50, 0x4E, 0x47]),
            pdfURL: punctPDF,
            page: 2,
            targetDirectory: symlinkNoteDir,
            root: root,
            now: fixedNow
        )
        #expect(symlinkRejected == nil)
        #expect(try fm.contentsOfDirectory(atPath: outsideTarget.path).isEmpty)
    }

    @Test("DropLinkFormatter formats workspace links, escapes labels, and skips invalid targets")
    func dropLinkFormatterBoundaries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-drop-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("leafspan-drop-out-\(UUID().uuidString)", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        let filesDir = root.appendingPathComponent("Files", isDirectory: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let currentNote = notesDir.appendingPathComponent("Daily.md")
        let leafnote = filesDir.appendingPathComponent("Board.leafnote")
        let mdUpper = notesDir.appendingPathComponent("Topic.MD")
        let pdf = filesDir.appendingPathComponent("Spec [1&2] (v2).pdf")
        let image = filesDir.appendingPathComponent("Chart.PNG")
        let txt = filesDir.appendingPathComponent("ignore.txt")
        let outsidePDF = outside.appendingPathComponent("External.pdf")
        let escapeLink = filesDir.appendingPathComponent("Escape.pdf")

        for url in [currentNote, leafnote, mdUpper, pdf, image, txt, outsidePDF] {
            try Data("x".utf8).write(to: url)
        }
        try fm.createSymbolicLink(at: escapeLink, withDestinationURL: outsidePDF)

        #expect(LeafspanDropLinkFormatter.formatDroppedFileLinks([pdf], relativeTo: currentNote, workspaceRoot: nil) == nil)
        #expect(
            LeafspanDropLinkFormatter.formatDroppedFileLinks(
                [try #require(URL(string: "https://example.com/a.pdf")), outsidePDF, escapeLink, txt],
                relativeTo: currentNote,
                workspaceRoot: root
            ) == nil
        )

        let formatted = try #require(
            LeafspanDropLinkFormatter.formatDroppedFileLinks(
                [leafnote, mdUpper, pdf, image, txt, outsidePDF, escapeLink],
                relativeTo: currentNote,
                workspaceRoot: root
            )
        )
        let lines = formatted.split(separator: "\n").map(String.init)
        #expect(lines == [
            "![[Files/Board.leafnote]]",
            "[[Notes/Topic]]",
            "[Spec &#91;1&amp;2&#93; (v2)](../Files/Spec%20%5B1&2%5D%20%28v2%29.pdf)",
            "![Chart](../Files/Chart.PNG)"
        ])

        // When currentNoteURL is nil or outside root, relative paths fall back to workspace root.
        let rootRelative = try #require(
            LeafspanDropLinkFormatter.formatDroppedFileLinks([pdf], relativeTo: outsidePDF, workspaceRoot: root)
        )
        #expect(rootRelative == "[Spec &#91;1&amp;2&#93; (v2)](Files/Spec%20%5B1&2%5D%20%28v2%29.pdf)")
    }

    @Test("WikiLinkCodec encodes, decodes, handles fragments/authority, and parses linkURL")
    func wikiLinkCodecBoundaries() throws {
        #expect(LeafspanWikiLinkCodec.encodeTarget("") == nil)
        #expect(LeafspanWikiLinkCodec.encodeTarget("   \n  ") == nil)
        #expect(LeafspanWikiLinkCodec.encodeTarget("#only-fragment") == nil)

        // Trailing # drops empty fragment cleanly.
        #expect(LeafspanWikiLinkCodec.encodeTarget("Folder/Note # ") == "Folder/Note")

        // Round-trip target with spaces, CJK, @, (), and : plus fragment with ().
        let raw = "Docs/笔记 @1 (v2): Draft#Section (A)"
        let url = try #require(LeafspanWikiLinkCodec.wikiLinkURL(for: raw))
        #expect(url.scheme == LeafspanWikiLinkCodec.scheme)
        let decoded = try #require(LeafspanWikiLinkCodec.decodeTarget(from: url))
        #expect(decoded.target == "Docs/笔记 @1 (v2): Draft")
        #expect(decoded.fragment == "Section (A)")

        // relativeURL preserves fragment.
        let relURL = try #require(LeafspanWikiLinkCodec.relativeURL(fromWikiLink: url))
        #expect(relURL.fragment == "Section%20%28A%29")
        #expect(relURL.fragment?.removingPercentEncoding == "Section (A)")

        // Wrong scheme or empty target rejected.
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: try #require(URL(string: "https://example.com/note"))) == nil)
        #expect(LeafspanWikiLinkCodec.decodeTarget(from: try #require(URL(string: "leafspan-wikilink:///"))) == nil)

        // Authority with host/port reconstructs cleanly.
        let authURL = try #require(URL(string: "leafspan-wikilink://Note:1/Sub/Page#"))
        let authDecoded = try #require(LeafspanWikiLinkCodec.decodeTarget(from: authURL))
        #expect(authDecoded.target == "Note:1/Sub/Page")
        #expect(authDecoded.fragment == nil)

        // linkURL handles empty, direct URL, relative path with spaces and fragment.
        #expect(LeafspanWikiLinkCodec.linkURL(for: "   ") == nil)
        #expect(LeafspanWikiLinkCodec.linkURL(for: "https://example.com/a")?.absoluteString == "https://example.com/a")
        let spaced = try #require(LeafspanWikiLinkCodec.linkURL(for: "Folder/My Doc.pdf#page=3"))
        #expect(spaced.fragment == "page=3")
        #expect(spaced.relativeString == "Folder/My%20Doc.pdf#page=3")

        // CommonMark angle-bracket destinations with spaces & CJK strip <> cleanly.
        let angleBracket = try #require(
            LeafspanWikiLinkCodec.linkURL(for: "<Leafspan 上手指南/02-PDF批注与引文样本.pdf#page=1&rects=0.10,0.68,0.80,0.12&fp=1111222233334444>")
        )
        #expect(angleBracket.fragment == "page=1&rects=0.10,0.68,0.80,0.12&fp=1111222233334444")
        #expect(angleBracket.path.removingPercentEncoding == "Leafspan 上手指南/02-PDF批注与引文样本.pdf")

        // Mixed percent-encoded spaces + raw CJK characters do not double-encode %20 -> %2520.
        let mixedEncoded = try #require(
            LeafspanWikiLinkCodec.linkURL(for: "Leafspan%20上手指南/02-PDF批注与引文样本.pdf#page=2&rects=0.10,0.72,0.80,0.10&fp=5555666677778888")
        )
        #expect(!mixedEncoded.relativeString.contains("%2520"))
        #expect(mixedEncoded.path.removingPercentEncoding == "Leafspan 上手指南/02-PDF批注与引文样本.pdf")
        #expect(mixedEncoded.fragment == "page=2&rects=0.10,0.72,0.80,0.10&fp=5555666677778888")
    }

    @Test("PDFDarkComfortPolicy resolves auto-dark and sessionOverride without mutating manual preference")
    func pdfDarkComfortPolicyBoundaries() {
        // Auto-dark inactive: toggling flips manualEnabled and clears sessionOverride.
        let lightState = LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: false,
            autoFollowsDarkAppearance: true,
            isDarkAppearance: false,
            sessionOverride: true
        )
        #expect(!lightState.isAutoDarkActive)
        #expect(lightState.isEffectiveDarkComfort)
        let toggledLight = LeafspanPDFDarkComfortPolicy.toggled(lightState)
        #expect(!toggledLight.manualEnabled)
        #expect(toggledLight.sessionOverride == nil)
        #expect(!toggledLight.isEffectiveDarkComfort)

        // Auto-dark active: toggling flips sessionOverride and preserves manualEnabled.
        let autoDark = LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: false,
            autoFollowsDarkAppearance: true,
            isDarkAppearance: true,
            sessionOverride: nil
        )
        #expect(autoDark.isAutoDarkActive)
        #expect(autoDark.isEffectiveDarkComfort)

        let overriddenOff = LeafspanPDFDarkComfortPolicy.toggled(autoDark)
        #expect(!overriddenOff.manualEnabled)
        #expect(overriddenOff.sessionOverride == false)
        #expect(!overriddenOff.isEffectiveDarkComfort)

        let overriddenOn = LeafspanPDFDarkComfortPolicy.toggled(overriddenOff)
        #expect(!overriddenOn.manualEnabled)
        #expect(overriddenOn.sessionOverride == true)
        #expect(overriddenOn.isEffectiveDarkComfort)
    }
}
