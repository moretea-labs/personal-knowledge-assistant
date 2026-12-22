import AppKit
import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import XCTest
@testable import PKSNotes

final class PDFAnnotationAndCitationTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-ann-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testReferenceCitationComposerKeepsBodyCleanAndAppendsDefinitionsAtBottom() {
        let initial = "# Reading Notes\n\nSome personal thoughts."
        let dest1 = "/papers/Attention.pdf#page=12&sel=0.1000,0.2000,0.5000,0.0300&fp=0123456789abcdef"
        let step1 = PDFCitationReferenceComposer.appendingReferenceCitation(
            quote: "Attention is all you need.",
            destination: dest1,
            page: 12,
            to: initial
        )
        XCTAssertTrue(step1.contains("> Attention is all you need. [p.12][pdf-1]"))
        XCTAssertTrue(step1.contains("[pdf-1]: \(dest1)"))
        XCTAssertFalse(step1.contains("(\(dest1))"))

        let dest2 = "/papers/Attention.pdf#page=15"
        let step2 = PDFCitationReferenceComposer.appendingReferenceCitation(
            quote: "Multi-head attention allows the model to jointly attend.",
            commentary: "Core insight for transformer blocks",
            destination: dest2,
            page: 15,
            to: step1
        )
        XCTAssertTrue(step2.contains("> Multi-head attention allows the model to jointly attend. [p.15][pdf-2]"))
        XCTAssertTrue(step2.contains("Core insight for transformer blocks"))
        XCTAssertTrue(step2.contains("[pdf-1]: \(dest1)"))
        XCTAssertTrue(step2.contains("[pdf-2]: \(dest2)"))
        let range1 = step2.range(of: "[pdf-1]:")!.lowerBound
        let range2 = step2.range(of: "[pdf-2]:")!.lowerBound
        let quote2Range = step2.range(of: "[p.15][pdf-2]")!.upperBound
        XCTAssertTrue(quote2Range < range1)
        XCTAssertTrue(range1 < range2)
    }

    func testCompactPDFLinksForPreviewRendersMicroBadgeForInlineAndReferenceLinks() {
        let md = """
        > Inline quote ([Attention.pdf p.12](/papers/Attention.pdf#page=12&sel=0.1,0.2,0.3,0.04&fp=0123456789abcdef))

        > Reference quote [p.15][pdf-1]

        [pdf-1]: /papers/Attention.pdf#page=15&sel=0.2,0.3,0.4,0.04&fp=fedcba9876543210
        """
        let compacted = PDFCitationReferenceComposer.compactPDFLinksForPreview(in: md)
        XCTAssertTrue(compacted.contains("[↗ Attention · p.12](/papers/Attention.pdf#page=12&sel=0.1,0.2,0.3,0.04&fp=0123456789abcdef)"))
        XCTAssertTrue(compacted.contains("[↗ Attention · p.15][pdf-1]"))
    }

    func testMindMapOutlineLinkOccurrencesResolvesReferenceStylePDFLinks() {
        let md = """
        # Study Note

        > Key theorem [p.7][pdf-1]

        [pdf-1]: /papers/Guide.pdf#page=7
        """
        let links = MindMapOutline.linkOccurrences(in: md)
        XCTAssertTrue(links.contains(where: { $0.link.target == "/papers/Guide.pdf#page=7" }))
    }

    @MainActor
    func testPDFAnnotationStorePersistsReloadsAndExportsReferenceMarkdown() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 4,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.04)],
            fingerprint: "0123456789abcdef"
        ))

        let store = PDFAnnotationStore()
        store.load(for: root)
        let added = store.add(
            pdf: pdf,
            in: root,
            page: 4,
            quote: "Exact passage from page four.",
            note: "Compare with baseline",
            color: .green,
            anchor: anchor
        )
        XCTAssertEqual(store.annotations(for: pdf, in: root).count, 1)
        XCTAssertEqual(added.anchor, anchor)

        let exported = store.exportMarkdown(for: pdf, in: root, chinese: true)
        XCTAssertTrue(exported.contains("# Paper · 批注汇总"))
        XCTAssertTrue(exported.contains("> Exact passage from page four. [p.4][pdf-1]"))
        XCTAssertTrue(exported.contains("Compare with baseline"))
        XCTAssertTrue(exported.contains("[pdf-1]: /Paper.pdf#page=4&"))

        store.delete(id: added.id, for: pdf, in: root)
        XCTAssertTrue(store.annotations(for: pdf, in: root).isEmpty)
    }

    @MainActor
    func testPDFAnnotationStoreRebasesFolderPathWithoutLosingAnnotations() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let oldFolder = root.appendingPathComponent("Old", isDirectory: true)
        let newFolder = root.appendingPathComponent("New", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        let oldPDF = oldFolder.appendingPathComponent("Paper.pdf")
        let newPDF = newFolder.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: oldPDF)

        let store = PDFAnnotationStore()
        store.load(for: root)
        let added = store.add(
            pdf: oldPDF,
            in: root,
            page: 2,
            quote: "Keep this highlight after rename.",
            note: "Path identity migration",
            color: .blue,
            anchor: nil
        )

        store.replacePath(oldFolder, with: newFolder, in: root)

        XCTAssertTrue(store.annotations(for: oldPDF, in: root).isEmpty)
        let moved = store.annotations(for: newPDF, in: root)
        XCTAssertEqual(moved.map(\.id), [added.id])
        XCTAssertEqual(moved.first?.pdfKey, "New/Paper.pdf")
        XCTAssertEqual(moved.first?.note, "Path identity migration")

        store.removePath(newFolder, in: root)
        XCTAssertTrue(store.annotations(for: newPDF, in: root).isEmpty)
    }

    @MainActor
    func testPDFAnnotationStoreReplacePathPreservesMarkupKind() async throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Papers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let originalPDF = folder.appendingPathComponent("Draft.pdf")
        let renamedPDF = folder.appendingPathComponent("Final.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: originalPDF)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let underlineID = UUID()
        let sidecarJSON = """
        {
          "version": 1,
          "annotations": {
            "Papers/Draft.pdf": [
              {
                "id": "\(underlineID.uuidString)",
                "pdfKey": "Papers/Draft.pdf",
                "page": 4,
                "quote": "Underline preserved",
                "note": "",
                "color": "green",
                "createdAt": 0,
                "kind": "underline"
              }
            ]
          }
        }
        """
        try Data(sidecarJSON.utf8).write(to: sidecarDir.appendingPathComponent("pdf-annotations.json"))

        let store = PDFAnnotationStore()
        store.load(for: root)
        for _ in 0..<40 where store.annotations(for: originalPDF, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }

        store.replacePath(originalPDF, with: renamedPDF, in: root)
        let rebased = store.annotations(for: renamedPDF, in: root)
        XCTAssertEqual(rebased.first?.id, underlineID)
        XCTAssertEqual(rebased.first?.kind, .underline)
    }

    func testExtractCitedRegionsFindsBothInlineAndReferenceAnchoredPassages() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Book.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let note = root.appendingPathComponent("Book Notes.md")
        let anchor1 = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.12, y: 0.30, width: 0.40, height: 0.03)],
            fingerprint: "1111222233334444"
        ))
        let anchor2 = try XCTUnwrap(PDFSourceAnchor(
            page: 5,
            normalizedRects: [CGRect(x: 0.15, y: 0.60, width: 0.45, height: 0.03)],
            fingerprint: "5555666677778888"
        ))

        let md = """
        # Book Notes

        > First quote [p.2][pdf-1]

        > Second quote ([Book.pdf p.5](/Book.pdf#\(anchor2.fragment)))

        [pdf-1]: /Book.pdf#\(anchor1.fragment)
        """
        try md.write(to: note, atomically: true, encoding: .utf8)

        let backlinks = [NoteBacklink(source: note, sourceStamp: WorkspaceFileStamp(device: 0, inode: 0, size: 1, modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0), locations: [])]

        let regions = PDFCitationReferenceComposer.extractCitedRegions(
            for: pdf,
            in: root,
            backlinks: backlinks
        )
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].lineIndex, 2)
        XCTAssertEqual(regions[0].anchor, anchor1)
        XCTAssertEqual(regions[1].lineIndex, 4)
        XCTAssertEqual(regions[1].anchor, anchor2)
    }

    func testCompactPDFLinksForPreviewFoldsDetachedLinkAboveBlockquoteInline() {
        let md = """
        [Spring Boot in Action.pdf · p. 3](/Java/Spring%20Boot%20in%20Action.pdf#page=3&sel=0.1,0.2,0.5,0.03&fp=0123456789abcdef)

        > Many of the designations used by manufacturers
        > are claimed as trademarks.

        [Spring Boot in Action.pdf · p. 3](/Java/Spring%20Boot%20in%20Action.pdf#page=3)
        test 这个引用
        """
        let compacted = PDFCitationReferenceComposer.compactPDFLinksForPreview(in: md)
        XCTAssertTrue(compacted.contains("> are claimed as trademarks.  [↗ Spring Boot in Action · p.3](/Java/Spring%20Boot%20in%20Action.pdf#page=3&sel=0.1,0.2,0.5,0.03&fp=0123456789abcdef)"))
        XCTAssertTrue(compacted.contains("test 这个引用  [↗ Spring Boot in Action · p.3](/Java/Spring%20Boot%20in%20Action.pdf#page=3)"))
        XCTAssertFalse(compacted.contains("📄"))
    }

    @MainActor
    func testPDFAnnotationStoreMergesEmbeddedIPadAnnotationsWithoutPollutingSidecar() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Starter.pdf")
        try pdfData.write(to: pdfURL)

        let document = try XCTUnwrap(PDFDocument(data: pdfData))
        let page = try XCTUnwrap(document.page(at: 0))
        let selection = try XCTUnwrap(document.findString("local-first", withOptions: .caseInsensitive).first)
        let bounds = selection.bounds(for: page)

        let embeddedHighlight = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        embeddedHighlight.color = NSColor.systemBlue
        embeddedHighlight.contents = "Annotated on iPad"
        page.addAnnotation(embeddedHighlight)

        let store = PDFAnnotationStore()
        store.load(for: root)
        store.syncEmbeddedAnnotations(from: document, for: pdfURL, in: root)

        let merged = store.annotations(for: pdfURL, in: root)
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(merged[0].isEmbedded)
        XCTAssertEqual(merged[0].page, 1)
        XCTAssertEqual(merged[0].color, .blue)
        XCTAssertEqual(merged[0].note, "Annotated on iPad")
        XCTAssertTrue(merged[0].quote.localizedCaseInsensitiveContains("local-first"))

        let exported = store.exportMarkdown(for: pdfURL, in: root, chinese: false)
        XCTAssertTrue(exported.contains("Annotated on iPad"))
        XCTAssertTrue(exported.contains("[p.1][pdf-1]"))

        // Embedded annotations must remain in-memory only so deleting on iPad leaves no ghost sidecar entry.
        let sidecarURL = root.appendingPathComponent(".leafspan/pdf-annotations.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecarURL.path))
    }
}
