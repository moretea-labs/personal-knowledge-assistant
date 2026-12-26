import AppKit
import Foundation
import LeafspanShared
import PDFKit
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceBacklinksAvailabilityTests: XCTestCase {
    func testUTF16AndBOMCRLFNotesSupportBacklinksHeadingsAndPDFCitedRegions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Encoding-Backlinks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let targetNote = root.appendingPathComponent("Target.md")
        let utf16Note = root.appendingPathComponent("StudyUTF16.md")
        let bomNote = root.appendingPathComponent("StudyBOM.md")
        let pdf = root.appendingPathComponent("Paper.pdf")

        try LeafspanTextEncodingPolicy.encode(
            "# Overview\n\n## Deep Dive\n",
            preservingLineEnding: .crlf,
            encoding: .utf16BigEndian
        ).write(to: targetNote)

        let anchor1 = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.12, y: 0.30, width: 0.40, height: 0.03)],
            fingerprint: "1111222233334444"
        ))
        let anchor2 = try XCTUnwrap(PDFSourceAnchor(
            page: 3,
            normalizedRects: [CGRect(x: 0.15, y: 0.60, width: 0.45, height: 0.03)],
            fingerprint: "5555666677778888"
        ))

        let utf16Markdown = """
        # UTF16 Notes

        See [[Target#Deep Dive]] and [Page 2](/Paper.pdf#\(anchor1.fragment)).
        """
        try LeafspanTextEncodingPolicy.encode(
            utf16Markdown,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        ).write(to: utf16Note)

        let bomMarkdown = """
        # BOM Notes

        Ref link [p.3][pdf-ref] and [Target](Target.md).

        [pdf-ref]: /Paper.pdf#\(anchor2.fragment)
        """
        try LeafspanTextEncodingPolicy.encode(
            bomMarkdown,
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        ).write(to: bomNote)

        let sourceText = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        sourceText.string = "Source material"
        let sourceDocument = try XCTUnwrap(
            PDFDocument(data: sourceText.dataWithPDF(inside: sourceText.bounds))
        )
        XCTAssertTrue(sourceDocument.write(to: pdf))

        // 1. Linkable headings on UTF-16BE + CRLF target note
        let headings = try XCTUnwrap(WorkspaceFiles.linkableMarkdownHeadings(at: targetNote, in: root))
        XCTAssertEqual(headings.map(\.title), ["Overview", "Deep Dive"])
        XCTAssertFalse(headings.contains { $0.title.contains("\r") || $0.title.contains("\u{FEFF}") })

        // 2. Uncached & cached backlinks to Target.md from UTF-16LE and UTF-8 BOM notes
        let files = [
            NoteItem(url: targetNote, children: nil),
            NoteItem(url: utf16Note, children: nil),
            NoteItem(url: bomNote, children: nil),
            NoteItem(url: pdf, children: nil),
        ]
        let parseCache = WorkspaceBacklinkParseCache()
        let noteScanUncached = WorkspaceBacklinks.scan(target: targetNote, root: root, files: files)
        let noteScanCached = WorkspaceBacklinks.scan(target: targetNote, root: root, files: files, parseCache: parseCache)
        let noteScanCacheHit = WorkspaceBacklinks.scan(target: targetNote, root: root, files: files, parseCache: parseCache)

        for scan in [noteScanUncached, noteScanCached, noteScanCacheHit] {
            XCTAssertEqual(scan.skippedUnavailableFiles, 0)
            XCTAssertEqual(scan.skippedDatalessFiles, 0)
            XCTAssertEqual(
                Set(scan.backlinks.map(\.source)),
                Set([utf16Note.standardizedFileURL, bomNote.standardizedFileURL])
            )
            for backlink in scan.backlinks {
                for loc in backlink.locations {
                    XCTAssertFalse(loc.context.contains("\r"))
                    XCTAssertFalse(loc.context.contains("\u{FEFF}"))
                }
            }
        }

        // 3. Backlinks & PDF cited regions from UTF-16LE and UTF-8 BOM notes to Paper.pdf
        let pdfScan = WorkspaceBacklinks.scan(target: pdf, root: root, files: files, parseCache: parseCache)
        XCTAssertEqual(pdfScan.skippedUnavailableFiles, 0)
        XCTAssertEqual(
            Set(pdfScan.backlinks.map(\.source)),
            Set([utf16Note.standardizedFileURL, bomNote.standardizedFileURL])
        )

        let regions = PDFCitationReferenceComposer.extractCitedRegions(
            for: pdf,
            in: root,
            backlinks: pdfScan.backlinks
        )
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(
            Set(regions.map { "\($0.sourceNote.lastPathComponent):\($0.anchor.page):\($0.lineIndex)" }),
            Set(["StudyUTF16.md:2:2", "StudyBOM.md:3:2"])
        )
    }

    func testPDFLinkedNotesReportUnreadableMarkdownWithoutHidingReadableBacklinks() async throws {
        let defaults = UserDefaults.standard
        let previousWorkspace = defaults.object(forKey: "PKSNotesWorkspace")
        let previousBookmark = defaults.object(forKey: "PKSNotesWorkspaceBookmark")
        let previousLastOpened = defaults.object(forKey: "PKSNotesLastOpenedMarkdown")
        defer {
            if let previousWorkspace { defaults.set(previousWorkspace, forKey: "PKSNotesWorkspace") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspace") }
            if let previousBookmark { defaults.set(previousBookmark, forKey: "PKSNotesWorkspaceBookmark") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark") }
            if let previousLastOpened { defaults.set(previousLastOpened, forKey: "PKSNotesLastOpenedMarkdown") }
            else { defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown") }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Backlink-Availability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let study = root.appendingPathComponent("Study.md")
        let unreadable = root.appendingPathComponent("Unavailable.md")
        let pdf = root.appendingPathComponent("Source.pdf")
        try "# Study\n\n[Source](/Source.pdf#page=1)\n".write(
            to: study, atomically: true, encoding: .utf8
        )
        try Data([0xFF, 0xFE, 0xFD]).write(to: unreadable)
        let sourceText = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        sourceText.string = "Source material"
        let sourceDocument = try XCTUnwrap(
            PDFDocument(data: sourceText.dataWithPDF(inside: sourceText.bounds))
        )
        XCTAssertTrue(sourceDocument.write(to: pdf))

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        for _ in 0..<200 where model.loadingFiles {
            try await Task.sleep(for: .milliseconds(5))
        }

        model.openFile(pdf)
        XCTAssertEqual(model.previewPDF, pdf.standardizedFileURL)
        model.message = nil
        model.loadRelationships()
        for _ in 0..<400 where model.loadingBacklinks {
            try await Task.sleep(for: .milliseconds(5))
        }

        XCTAssertFalse(model.loadingBacklinks)
        XCTAssertEqual(model.backlinks.map(\.source), [study.standardizedFileURL])
        XCTAssertEqual(model.backlinkSkippedCloudFiles, 0)
        XCTAssertEqual(
            model.message,
            String(
                format: AppLanguage.current.text("Some notes could not be checked for links: %d"),
                1
            )
        )
    }
}
