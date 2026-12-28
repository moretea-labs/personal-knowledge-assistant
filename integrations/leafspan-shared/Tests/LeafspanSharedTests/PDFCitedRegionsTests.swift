import Foundation
import Testing
@testable import LeafspanShared

@Suite("PDF Cited Regions Scanner")
struct PDFCitedRegionsTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-regions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Extracts inline and reference-style PDF anchors across folders and encodings")
    func extractsInlineAndReferenceCitations() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let papersDir = root.appendingPathComponent("Papers", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: papersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)

        let pdfURL = papersDir.appendingPathComponent("My Study Paper.pdf")
        let otherPDF = papersDir.appendingPathComponent("Other.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try Data("%PDF-1.4\n".utf8).write(to: otherPDF)

        let anchor2 = LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.04)],
            fingerprint: "0123456789abcdef"
        )!
        let anchor5 = LeafspanPDFSourceAnchor(
            page: 5,
            normalizedRects: [CGRect(x: 0.12, y: 0.3, width: 0.4, height: 0.03)],
            fingerprint: "fedcba9876543210"
        )!

        // Note A uses UTF-8 BOM + CRLF + root-relative inline link + blank-line-separated blockquote
        let noteA = notesDir.appendingPathComponent("NoteA.md")
        let markdownA = """
        # Reading Notes\r
        \r
        > Conservation of energy holds in closed systems.\r
        \r
        [My Study Paper.pdf · p. 2](/Papers/My%20Study%20Paper.pdf#\(anchor2.fragment))\r
        \r
        [Ignore Other](/Papers/Other.pdf#\(anchor2.fragment))\r
        """
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(markdownA.utf8))
        try bomData.write(to: noteA)

        // Note B uses UTF-16LE + relative reference-style link
        let noteB = notesDir.appendingPathComponent("NoteB.md")
        let markdownB = """
        # Second Note

        Key theorem[p.5][ref-5]

        [ref-5]: <../Papers/My%20Study%20Paper.pdf#\(anchor5.fragment)>
        """
        try LeafspanTextEncodingPolicy.encode(
            markdownB,
            preservingLineEnding: .lf,
            encoding: .utf16LittleEndian
        ).write(to: noteB)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [
                (url: noteB, title: "Second Note"),
                (url: noteA, title: "NoteA"),
            ]
        )

        try #require(regions.count == 2)
        #expect(regions[0].anchor == anchor2)
        #expect(regions[0].sourceTitle == "NoteA")
        #expect(regions[0].excerpt == "Conservation of energy holds in closed systems.")
        #expect(regions[1].anchor == anchor5)
        #expect(regions[1].sourceTitle == "Second Note")
        #expect(regions[1].excerpt == "Key theorem")
    }

    @Test("Rejects symlinked notes and symlinked PDF escape targets")
    func rejectsSymlinkEscapes() throws {
        let root = try makeTempDir()
        let outside = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let pdfURL = root.appendingPathComponent("Target.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let outsideNote = outside.appendingPathComponent("Secret.md")
        let anchor = LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05)],
            fingerprint: "0123456789abcdef"
        )!
        try "[p.1](/Target.pdf#\(anchor.fragment))".write(to: outsideNote, atomically: true, encoding: .utf8)

        let symlinkNote = root.appendingPathComponent("Symlink.md")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideNote)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [(url: symlinkNote, title: "Symlink")]
        )
        #expect(regions.isEmpty)
    }

    @Test("Supports angle-bracket and unencoded space PDF links in inline and reference citations")
    func supportsAngleBracketAndUnencodedSpacePDFLinks() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Study Paper 2026.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor1 = try #require(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "aabbccdd11223344"
        ))
        let anchor2 = try #require(LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.15, y: 0.3, width: 0.35, height: 0.04)],
            fingerprint: "55667788aabbccdd"
        ))
        let anchor3 = try #require(LeafspanPDFSourceAnchor(
            page: 3,
            normalizedRects: [CGRect(x: 0.2, y: 0.4, width: 0.3, height: 0.04)],
            fingerprint: "1122334455667788"
        ))

        let noteURL = root.appendingPathComponent("Study Notes.md")
        let markdown = """
        # Notes
        - Angle bracket inline: [p.1](<Study Paper 2026.pdf#\(anchor1.fragment)>)
        - Unencoded space inline: [p.2](Study Paper 2026.pdf#\(anchor2.fragment))
        - Angle bracket ref: [p.3][ref-space]

        [ref-space]: <Study Paper 2026.pdf#\(anchor3.fragment)>
        """
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [(url: noteURL, title: "Study Notes")]
        )
        #expect(regions.map(\.anchor.page) == [1, 2, 3])
    }

    @Test("Avoids double percent-encoding mixed encoded and raw CJK PDF paths")
    func supportsPartiallyPercentEncodedCJKPDFPaths() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Leafspan 上手指南", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pdfURL = folder.appendingPathComponent("02-PDF批注样本.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor = try #require(LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.7, width: 0.8, height: 0.1)],
            fingerprint: "deadbeef12345678"
        ))

        let noteURL = root.appendingPathComponent("Walkthrough.md")
        let markdown = "- Mixed link: [p.2](Leafspan%20上手指南/02-PDF%E6%89%B9%E6%B3%A8%E6%A0%B7%E6%9C%AC.pdf#\(anchor.fragment))\n"
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [(url: noteURL, title: "Walkthrough")]
        )
        #expect(regions.count == 1)
        #expect(regions.first?.anchor.page == 2)
    }

    @Test("Supports parenthesized PDF filenames, optional link titles, code isolation, and link-only excerpts")
    func supportsParenthesizedFilenamesTitlesCodeIsolationAndLinkOnlyExcerpts() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Study Paper (2026).pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor1 = try #require(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "0102030405060708"
        ))
        let anchor2 = try #require(LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.15, y: 0.25, width: 0.4, height: 0.05)],
            fingerprint: "1112131415161718"
        ))
        let anchor3 = try #require(LeafspanPDFSourceAnchor(
            page: 3,
            normalizedRects: [CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.05)],
            fingerprint: "2122232425262728"
        ))
        let anchor4 = try #require(LeafspanPDFSourceAnchor(
            page: 4,
            normalizedRects: [CGRect(x: 0.25, y: 0.35, width: 0.4, height: 0.05)],
            fingerprint: "3132333435363738"
        ))
        let anchorCode = try #require(LeafspanPDFSourceAnchor(
            page: 9,
            normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03)],
            fingerprint: "9999999999999999"
        ))

        let noteURL = root.appendingPathComponent("Parenthesized.md")
        let markdown = """
        # Parenthesized PDF Citations
        - [第1页摘录](<Study Paper (2026).pdf#\(anchor1.fragment)>)
        - Key theorem [p.2](<Study Paper (2026).pdf#\(anchor2.fragment)> "Section 2")
        - [Encoded parens](Study%20Paper%20(2026).pdf#\(anchor3.fragment) 'Note')
        - Bare parens [p.4](Study Paper (2026).pdf#\(anchor4.fragment))
        - Ignore inline code: `[p.9](<Study Paper (2026).pdf#\(anchorCode.fragment)>)`

        ```markdown
        [p.9](<Study Paper (2026).pdf#\(anchorCode.fragment)>)
        ```
        """
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [(url: noteURL, title: "Parenthesized")]
        )
        #expect(regions.map(\.anchor.page) == [1, 2, 3, 4])
        #expect(regions[0].excerpt == "第1页摘录")
        #expect(regions[1].excerpt == "Key theorem")
        #expect(regions[2].excerpt == "Encoded parens")
        #expect(regions[3].excerpt == "Bare parens")
    }

    @Test("Skips evicted iCloud placeholders without stalling or leaking")
    func skipsEvictedPlaceholders() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor = try #require(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "0102030405060708"
        ))

        let localNote = root.appendingPathComponent("Local.md")
        try "- Local [p.1](Paper.pdf#\(anchor.fragment))\n".write(to: localNote, atomically: true, encoding: .utf8)

        let evictedNote = root.appendingPathComponent("Cloud.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedNote)
        try Data("- Cloud [p.1](Paper.pdf#\(anchor.fragment))\n".utf8).write(to: placeholder)

        let regions = LeafspanPDFCitedRegionScanner.extractCitedRegions(
            for: pdfURL,
            in: root,
            noteSources: [
                (url: localNote, title: "Local"),
                (url: evictedNote, title: "Cloud")
            ]
        )
        #expect(regions.count == 1)
        #expect(regions.first?.sourceTitle == "Local")
    }
}
