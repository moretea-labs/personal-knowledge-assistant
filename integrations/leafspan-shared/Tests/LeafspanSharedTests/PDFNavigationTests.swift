import CoreGraphics
import Foundation
import LeafspanShared
import XCTest

final class PDFNavigationTests: XCTestCase {
    func testSourceAnchorValidationAndNormalization() {
        let validRect = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3)
        let upperFP = "0123456789ABCDEF"

        let anchor = LeafspanPDFSourceAnchor(page: 2, normalizedRects: [validRect], fingerprint: upperFP)
        XCTAssertNotNil(anchor)
        XCTAssertEqual(anchor?.fingerprint, "0123456789abcdef")

        // Invalid page
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 0, normalizedRects: [validRect], fingerprint: upperFP))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: -3, normalizedRects: [validRect], fingerprint: upperFP))

        // Empty or excessive rects
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [], fingerprint: upperFP))
        let tooManyRects = Array(repeating: CGRect(x: 0, y: 0, width: 0.1, height: 0.1), count: LeafspanPDFSourceAnchor.maxRects + 1)
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: tooManyRects, fingerprint: upperFP))

        // Invalid fingerprints
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [validRect], fingerprint: "short"))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [validRect], fingerprint: "0123456789abcdeg"))

        // Invalid rects (negative, zero size, out of bounds, non-finite)
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [CGRect(x: -0.01, y: 0, width: 0.2, height: 0.2)], fingerprint: upperFP))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0, height: 0.2)], fingerprint: upperFP))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [CGRect(x: 0.6, y: 0.1, width: 0.5, height: 0.2)], fingerprint: upperFP))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [CGRect(x: .nan, y: 0.1, width: 0.2, height: 0.2)], fingerprint: upperFP))
        XCTAssertNil(LeafspanPDFSourceAnchor(page: 1, normalizedRects: [CGRect(x: 0.1, y: .infinity, width: 0.2, height: 0.2)], fingerprint: upperFP))
    }

    func testSourceAnchorFingerprintNormalizationAndMatching() throws {
        XCTAssertNil(LeafspanPDFSourceAnchor.fingerprint(for: ""))
        XCTAssertNil(LeafspanPDFSourceAnchor.fingerprint(for: "   \n\t  "))

        let base = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: "Hello   world\n\tfrom  PDF"))
        let collapsed = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: "Hello world from PDF"))
        XCTAssertEqual(base, collapsed)
        XCTAssertEqual(base.count, 16)

        // NFC vs NFD canonical equivalence
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        let fpNFC = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: nfc))
        let fpNFD = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: nfd))
        XCTAssertEqual(fpNFC, fpNFD)

        let anchor = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 1,
                normalizedRects: [CGRect(x: 0, y: 0, width: 0.5, height: 0.2)],
                fingerprint: base
            )
        )
        XCTAssertTrue(anchor.matches(text: "Hello world from PDF"))
        XCTAssertFalse(anchor.matches(text: "Different quote"))
    }

    func testSourceAnchorFragmentRoundTripAndRejections() throws {
        let fp = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: "Key insight"))
        let rect1 = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.05)
        let rect2 = CGRect(x: 0.1, y: 0.26, width: 0.25, height: 0.05)
        let anchor = try XCTUnwrap(LeafspanPDFSourceAnchor(page: 4, normalizedRects: [rect1, rect2], fingerprint: fp))

        let fragment = anchor.fragment
        let parsed = try XCTUnwrap(LeafspanPDFSourceAnchor.parse(fragment: fragment))
        XCTAssertEqual(parsed, anchor)

        // Unknown extra keys are tolerated; key matching is case-insensitive
        let withExtra = "PAGE=4&foo=bar&RECTS=0.10000,0.20000,0.30000,0.05000&FP=\(fp.uppercased())"
        XCTAssertNotNil(LeafspanPDFSourceAnchor.parse(fragment: withExtra))

        // Duplicate keys, empty segments, malformed rects, oversized fragment rejected
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "\(fragment)&page=5"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "\(fragment)&rects=0.1,0.1,0.1,0.1"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "\(fragment)&fp=\(fp)"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "\(fragment)&"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=0.1,0.2,0.3&fp=\(fp)"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: "page=1&rects=0.1,0.2,0.8,0.9~&fp=\(fp)"))
        XCTAssertNil(LeafspanPDFSourceAnchor.parse(fragment: String(repeating: "a", count: LeafspanPDFSourceAnchor.maxFragmentBytes + 1)))

        // Coordinate projection into pageBounds
        let bounds = CGRect(x: 10, y: 20, width: 200, height: 400)
        let projected = anchor.rects(in: bounds)
        XCTAssertEqual(projected.count, 2)
        XCTAssertEqual(projected[0].minX, 30, accuracy: 0.001)
        XCTAssertEqual(projected[0].minY, 100, accuracy: 0.001)
        XCTAssertEqual(projected[0].width, 60, accuracy: 0.001)
        XCTAssertEqual(projected[0].height, 20, accuracy: 0.001)
    }

    func testNavigationTargetAndMarkdownAnchorRequest() throws {
        let fp = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: "Target text"))
        let anchor = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 3,
                normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)],
                fingerprint: fp
            )
        )

        XCTAssertNil(LeafspanPDFNavigationTarget(page: 0))
        XCTAssertNil(LeafspanPDFNavigationTarget(page: 2, anchor: anchor))
        XCTAssertEqual(LeafspanPDFNavigationTarget(page: 3, anchor: anchor)?.anchor, anchor)

        let anchorURL = try XCTUnwrap(URL(string: "file:///ws/paper.pdf#\(anchor.fragment)"))
        let fromAnchor = try XCTUnwrap(LeafspanPDFNavigationTarget(url: anchorURL))
        XCTAssertEqual(fromAnchor.page, 3)
        XCTAssertEqual(fromAnchor.anchor, anchor)

        let pageOnlyURL = try XCTUnwrap(URL(string: "file:///ws/paper.pdf#page=7&zoom=1.5"))
        let fromPage = try XCTUnwrap(LeafspanPDFNavigationTarget(url: pageOnlyURL))
        XCTAssertEqual(fromPage.page, 7)
        XCTAssertNil(fromPage.anchor)

        let noPageURL = try XCTUnwrap(URL(string: "file:///ws/paper.pdf#section=intro"))
        XCTAssertNil(LeafspanPDFNavigationTarget(url: noPageURL))

        let noteURL = URL(fileURLWithPath: "/ws/note.md")
        let req1 = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "heading", sectionID: 2, sequence: 10)
        let req2 = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "heading", sectionID: 2, sequence: 10)
        let req3 = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "heading", sectionID: 2, sequence: 11)
        XCTAssertEqual(req1, req2)
        XCTAssertNotEqual(req1, req3)
    }

    func testPageReferenceParsing() throws {
        XCTAssertEqual(LeafspanPDFPageReference.page(from: try XCTUnwrap(URL(string: "file:///a.pdf#PAGE=12"))), 12)
        XCTAssertEqual(LeafspanPDFPageReference.page(from: try XCTUnwrap(URL(string: "file:///a.pdf#zoom=2&page=5"))), 5)
        XCTAssertNil(LeafspanPDFPageReference.page(from: try XCTUnwrap(URL(string: "file:///a.pdf#page=0"))))
        XCTAssertNil(LeafspanPDFPageReference.page(from: try XCTUnwrap(URL(string: "file:///a.pdf#page=1&page=2"))))
        XCTAssertNil(LeafspanPDFPageReference.page(from: try XCTUnwrap(URL(string: "file:///a.pdf"))))
    }

    func testPageReferenceMarkdownSecurityAndNoteSnippetEscaping() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-nav-\(UUID().uuidString)", isDirectory: true)
        let sibling = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(root.lastPathComponent)-sibling", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: sibling)
        }

        let pdfURL = root.appendingPathComponent("Guide [A&B] (1).pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let siblingPDF = sibling.appendingPathComponent("Outside.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: siblingPDF)

        // Sibling prefix and invalid page rejected
        XCTAssertNil(LeafspanPDFPageReference.markdown(for: siblingPDF, page: 1, root: root))
        XCTAssertNil(LeafspanPDFPageReference.markdown(for: pdfURL, page: 0, root: root))

        // Symlink inside workspace pointing outside rejected
        let symlinkURL = root.appendingPathComponent("Escape.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: siblingPDF)
        XCTAssertNil(LeafspanPDFPageReference.markdown(for: symlinkURL, page: 1, root: root))

        // Escaped label and percent-encoded path parens
        let md = try XCTUnwrap(LeafspanPDFPageReference.markdown(for: pdfURL, page: 2, root: root))
        XCTAssertTrue(md.contains("Guide &#91;A&amp;B&#93; (1).pdf · p. 2"))
        XCTAssertTrue(md.contains("%281%29.pdf#page=2)"))

        // Mismatched anchor page falls back to #page=N in markdown(...)
        let fp = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: "1. <script> & *bold*"))
        let wrongPageAnchor = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 9,
                normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)],
                fingerprint: fp
            )
        )
        let fallbackMD = try XCTUnwrap(LeafspanPDFPageReference.markdown(for: pdfURL, page: 2, root: root, anchor: wrongPageAnchor))
        XCTAssertTrue(fallbackMD.hasSuffix("#page=2)"))

        // noteSnippet rejects anchor without selectedText, mismatched text, and mismatched page
        XCTAssertNil(LeafspanPDFPageReference.noteSnippet(for: pdfURL, page: 9, root: root, selectedText: nil, anchor: wrongPageAnchor))
        XCTAssertNil(LeafspanPDFPageReference.noteSnippet(for: pdfURL, page: 9, root: root, selectedText: "other", anchor: wrongPageAnchor))
        XCTAssertNil(LeafspanPDFPageReference.noteSnippet(for: pdfURL, page: 2, root: root, selectedText: "1. <script> & *bold*", anchor: wrongPageAnchor))

        // Valid noteSnippet escapes inline markdown/HTML and ordered-list marker
        let snippet = try XCTUnwrap(
            LeafspanPDFPageReference.noteSnippet(
                for: pdfURL,
                page: 9,
                root: root,
                commentary: "  Note  ",
                selectedText: "1. <script> & *bold*",
                anchor: wrongPageAnchor
            )
        )
        XCTAssertTrue(snippet.hasPrefix("Note\n\n"))
        XCTAssertTrue(snippet.contains("#\(wrongPageAnchor.fragment)"))
        XCTAssertTrue(snippet.contains("> 1\\. &lt;script&gt; & \\*bold\\*"))
    }

    func testNoteSnippetEscapesOnlyLeadingOrderedListDelimiterAndNormalizesCRLF() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-nav-escape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Spec.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let quote1 = "1. First sentence. See (note). Done."
        let fp1 = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: quote1))
        let anchor1 = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 1,
                normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.1)],
                fingerprint: fp1
            )
        )
        let snippet1 = try XCTUnwrap(
            LeafspanPDFPageReference.noteSnippet(
                for: pdfURL,
                page: 1,
                root: root,
                selectedText: quote1,
                anchor: anchor1
            )
        )
        XCTAssertTrue(snippet1.hasSuffix("> 1\\. First sentence. See (note). Done."))

        let quote2 = "12) Item (note).\r\n<b>&amp;</b>\u{2028}Next"
        let fp2 = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: quote2))
        let anchor2 = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 2,
                normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.1)],
                fingerprint: fp2
            )
        )
        let snippet2 = try XCTUnwrap(
            LeafspanPDFPageReference.noteSnippet(
                for: pdfURL,
                page: 2,
                root: root,
                selectedText: quote2,
                anchor: anchor2
            )
        )
        XCTAssertTrue(snippet2.hasSuffix("> 12\\) Item (note).\n> &lt;b&gt;&amp;amp;&lt;/b&gt; Next"))
    }

    func testNoteSnippetEscapesOnlyLeadingOrderedListDelimiter() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-ord-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Guide.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let selected = "1. See v2.0 (draft) or item)."
        let fp = try XCTUnwrap(LeafspanPDFSourceAnchor.fingerprint(for: selected))
        let anchor = try XCTUnwrap(
            LeafspanPDFSourceAnchor(
                page: 3,
                normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.1)],
                fingerprint: fp
            )
        )
        let snippet = try XCTUnwrap(
            LeafspanPDFPageReference.noteSnippet(
                for: pdfURL,
                page: 3,
                root: root,
                selectedText: selected,
                anchor: anchor
            )
        )
        XCTAssertTrue(snippet.contains("> 1\\. See v2.0 (draft) or item)."))
    }

    func testMarkdownReferenceNormalizesCRLFAndUnicodeNewlinesInLinkLabel() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-label-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Spec\r\n& Part\u{2028}[1].pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let link = try XCTUnwrap(LeafspanPDFPageReference.markdown(for: pdfURL, page: 2, root: root))
        XCTAssertTrue(link.hasPrefix("[Spec &amp; Part &#91;1&#93;.pdf · p. 2]("))
        XCTAssertFalse(link.contains("\r"))
        XCTAssertFalse(link.contains("\n"))
        XCTAssertFalse(link.contains("  "))
    }
}
