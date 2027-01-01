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

    func testReferenceCitationAndCompactPreviewNormalizeCRLFAndCR() {
        let initial = "# Reading Notes\r\n\r\nBody line\r\n\r\n[pdf-1]: /papers/Old.pdf#page=1\r"
        let appended = PDFCitationReferenceComposer.appendingReferenceCitation(
            quote: "Line A\r\nLine B\rLine C",
            destination: "/papers/New.pdf#page=4",
            page: 4,
            to: initial
        )
        XCTAssertFalse(appended.contains("\r"))
        XCTAssertTrue(appended.contains("> Line A\n> Line B\n> Line C [p.4][pdf-2]"))
        XCTAssertTrue(appended.contains("[pdf-1]: /papers/Old.pdf#page=1\n[pdf-2]: /papers/New.pdf#page=4\n"))

        let crlfDetached = [
            "[Guide.pdf · p. 3](/Guide.pdf#page=3)",
            "",
            "> First quoted line",
            "> Second quoted line",
            "",
            "[Guide.pdf · p. 5](/Guide.pdf#page=5)",
            "Follow-up note"
        ].joined(separator: "\r\n")
        let compacted = PDFCitationReferenceComposer.compactPDFLinksForPreview(in: crlfDetached)
        XCTAssertFalse(compacted.contains("\r"))
        XCTAssertTrue(compacted.contains("> Second quoted line  [↗ Guide · p.3](/Guide.pdf#page=3)"))
        XCTAssertTrue(compacted.contains("Follow-up note  [↗ Guide · p.5](/Guide.pdf#page=5)"))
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

    @MainActor
    func testPDFAnnotationStorePreservesInFlightAddEditAndPathMutationDuringAsyncLoad() async throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let oldFolder = root.appendingPathComponent("Old", isDirectory: true)
        let newFolder = root.appendingPathComponent("New", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        let paperA = root.appendingPathComponent("PaperA.pdf")
        let oldPaper = oldFolder.appendingPathComponent("PaperC.pdf")
        let newPaper = newFolder.appendingPathComponent("PaperC.pdf")
        let paperB = root.appendingPathComponent("PaperB.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: paperA)
        try Data("%PDF-1.4\n".utf8).write(to: oldPaper)
        try Data("%PDF-1.4\n".utf8).write(to: paperB)

        let existingID = UUID()
        let movedID = UUID()
        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarJSON = """
        {
          "version": 1,
          "annotations": {
            "PaperA.pdf": [
              {
                "id": "\(existingID.uuidString)",
                "pdfKey": "PaperA.pdf",
                "page": 1,
                "quote": "Existing A",
                "note": "From disk",
                "color": "yellow",
                "createdAt": 0
              }
            ],
            "Old/PaperC.pdf": [
              {
                "id": "\(movedID.uuidString)",
                "pdfKey": "Old/PaperC.pdf",
                "page": 3,
                "quote": "Existing C",
                "note": "",
                "color": "blue",
                "createdAt": 0
              }
            ]
          }
        }
        """
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")
        try Data(sidecarJSON.utf8).write(to: sidecarURL)

        let store = PDFAnnotationStore()
        store.load(for: root)
        let addedB = store.add(pdf: paperB, in: root, page: 2, quote: "In-flight B", note: "Added before load", anchor: nil)
        store.replacePath(oldFolder, with: newFolder, in: root)

        for _ in 0..<80 where store.annotations(for: paperA, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(store.annotations(for: paperA, in: root).map(\.id), [existingID])
        XCTAssertEqual(store.annotations(for: paperB, in: root).map(\.id), [addedB.id])
        XCTAssertTrue(store.annotations(for: oldPaper, in: root).isEmpty)
        let rebased = store.annotations(for: newPaper, in: root)
        XCTAssertEqual(rebased.map(\.id), [movedID])
        XCTAssertEqual(rebased.first?.pdfKey, "New/PaperC.pdf")

        // Verify merged state is persisted cleanly to disk.
        try await Task.sleep(for: .milliseconds(150))
        let reloaded = PDFAnnotationStore()
        reloaded.load(for: root)
        for _ in 0..<80 where reloaded.annotations(for: paperB, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(reloaded.annotations(for: paperA, in: root).map(\.id), [existingID])
        XCTAssertEqual(reloaded.annotations(for: paperB, in: root).map(\.id), [addedB.id])
        XCTAssertEqual(reloaded.annotations(for: newPaper, in: root).map(\.id), [movedID])
    }

    @MainActor
    func testPDFAnnotationStoreDecodesUTF8BOMAndUTF16SidecarsAndRejectsSymlinkAndEvictedPlaceholders() async throws {
        let root = try makeTempWorkspace()
        let outside = try makeTempWorkspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")

        let bomID = UUID()
        let jsonString = """
        {
          "version": 1,
          "annotations": {
            "Paper.pdf": [
              {
                "id": "\(bomID.uuidString)",
                "pdfKey": "Paper.pdf",
                "page": 5,
                "quote": "UTF-16 注释",
                "note": "Saved with BOM",
                "color": "green",
                "createdAt": 0
              }
            ]
          }
        }
        """
        let utf16Data = LeafspanTextEncodingPolicy.encode(
            jsonString,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try utf16Data.write(to: sidecarURL)

        let utf16Store = PDFAnnotationStore()
        utf16Store.load(for: root)
        for _ in 0..<80 where utf16Store.annotations(for: pdfURL, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(utf16Store.annotations(for: pdfURL, in: root).map(\.id), [bomID])
        XCTAssertEqual(utf16Store.annotations(for: pdfURL, in: root).first?.quote, "UTF-16 注释")

        // Evicted .icloud placeholder must not be read.
        try FileManager.default.removeItem(at: sidecarURL)
        let placeholderURL = sidecarDir.appendingPathComponent(".pdf-annotations.json.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL)
        let evictedStore = PDFAnnotationStore()
        evictedStore.load(for: root)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(evictedStore.annotations(for: pdfURL, in: root).isEmpty)
        try FileManager.default.removeItem(at: placeholderURL)

        // Symlinked sidecar escaping workspace must be rejected on both read and write.
        let outsideFile = outside.appendingPathComponent("external.json")
        try Data(jsonString.utf8).write(to: outsideFile)
        try FileManager.default.createSymbolicLink(at: sidecarURL, withDestinationURL: outsideFile)

        let symlinkStore = PDFAnnotationStore()
        symlinkStore.load(for: root)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(symlinkStore.annotations(for: pdfURL, in: root).isEmpty)

        _ = symlinkStore.add(pdf: pdfURL, in: root, page: 1, quote: "Should not overwrite outside target", anchor: nil)
        try await Task.sleep(for: .milliseconds(150))
        let outsideContents = try String(contentsOf: outsideFile, encoding: .utf8)
        XCTAssertFalse(outsideContents.contains("Should not overwrite outside target"))
    }

    @MainActor
    func testPDFAnnotationStoreExportHandlesEmptyQuoteAndMultilineCRLFQuotes() throws {
        let root = try makeTempWorkspace()
        let outside = try makeTempWorkspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let pdfInRoot = root.appendingPathComponent("Inside.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfInRoot)
        let pdfOutside = outside.appendingPathComponent("Outside.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfOutside)

        let store = PDFAnnotationStore()
        _ = store.add(pdf: pdfInRoot, in: root, page: 3, quote: "", note: "Bookmark only", anchor: nil)
        _ = store.add(pdf: pdfInRoot, in: root, page: 4, quote: "Line A\r\nLine B\rLine C", note: "", anchor: nil)
        let exportedInside = store.exportMarkdown(for: pdfInRoot, in: root, chinese: false)
        XCTAssertTrue(exportedInside.contains("- [p.3][pdf-1]"))
        XCTAssertFalse(exportedInside.contains(">  [p.3][pdf-1]"))
        XCTAssertTrue(exportedInside.contains("> Line A\n> Line B\n> Line C [p.4][pdf-2]"))

        _ = store.add(pdf: pdfOutside, in: root, page: 1, quote: "First\r\nSecond\rThird", note: "", anchor: nil)
        let exportedOutside = store.exportMarkdown(for: pdfOutside, in: root, chinese: false)
        XCTAssertTrue(exportedOutside.contains("> First\n> Second\n> Third"))
        XCTAssertFalse(exportedOutside.contains("\r"))
    }

    @MainActor
    func testPDFAnnotationStoreDefersSaveDuringAsyncLoadAndSerializesConsecutiveWrites() async throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let paperA = root.appendingPathComponent("PaperA.pdf")
        let paperB = root.appendingPathComponent("PaperB.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: paperA)
        try Data("%PDF-1.4\n".utf8).write(to: paperB)

        let existingID = UUID()
        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")
        let initialJSON = """
        {
          "version": 1,
          "annotations": {
            "PaperA.pdf": [
              {
                "id": "\(existingID.uuidString)",
                "pdfKey": "PaperA.pdf",
                "page": 1,
                "quote": "Persisted A",
                "note": "Keep me",
                "color": "yellow",
                "createdAt": 0
              }
            ]
          }
        }
        """
        try Data(initialJSON.utf8).write(to: sidecarURL)

        let store = PDFAnnotationStore()
        store.load(for: root)

        // Mutate immediately while async load is still in flight; disk sidecar must not lose PaperA.
        let addedB = store.add(pdf: paperB, in: root, page: 2, quote: "Added B", note: "Initial", anchor: nil)
        store.updateNote(id: addedB.id, for: paperB, in: root, note: "Edited in-flight")
        store.updateColor(id: addedB.id, for: paperB, in: root, color: .green)

        // Yield briefly to let any premature save run if the guard were missing.
        try await Task.sleep(for: .milliseconds(20))
        let midDiskText = try String(contentsOf: sidecarURL, encoding: .utf8)
        XCTAssertTrue(midDiskText.contains(existingID.uuidString))

        for _ in 0..<80 where store.annotations(for: paperA, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }

        // Rapid post-load mutations must serialize without an older snapshot overwriting the final state.
        let tempC = store.add(pdf: paperB, in: root, page: 5, quote: "Transient", note: "", anchor: nil)
        store.delete(id: tempC.id, for: paperB, in: root)
        store.updateNote(id: addedB.id, for: paperB, in: root, note: "Final persisted note")

        for _ in 0..<60 {
            if let diskText = try? String(contentsOf: sidecarURL, encoding: .utf8),
               diskText.contains("Final persisted note") {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let reloaded = PDFAnnotationStore()
        reloaded.load(for: root)
        for _ in 0..<80 where reloaded.annotations(for: paperA, in: root).isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(reloaded.annotations(for: paperA, in: root).map(\.id), [existingID])
        let reloadedB = reloaded.annotations(for: paperB, in: root)
        XCTAssertEqual(reloadedB.map(\.id), [addedB.id])
        XCTAssertEqual(reloadedB.first?.note, "Final persisted note")
        XCTAssertEqual(reloadedB.first?.color, .green)
    }

    @MainActor
    func testPDFAnnotationStoreUndoRedoCoversCreateEditRecolorDeleteAndRebase() async throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfA = root.appendingPathComponent("PaperA.pdf")
        let pdfB = root.appendingPathComponent("PaperB.pdf")
        let renamedA = root.appendingPathComponent("PaperA-Renamed.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfA)
        try Data("%PDF-1.4\n".utf8).write(to: pdfB)

        let store = PDFAnnotationStore()
        store.load(for: root)
        XCTAssertFalse(store.canUndo(for: pdfA, in: root))
        XCTAssertFalse(store.canRedo(for: pdfA, in: root))

        // 1. Add -> edit note -> recolor -> delete on PaperA, plus independent entry on PaperB.
        let annA = store.add(pdf: pdfA, in: root, page: 3, quote: "Gradient descent converges", note: "Initial note", color: .yellow, anchor: nil)
        let annB = store.add(pdf: pdfB, in: root, page: 1, quote: "Unrelated paper", note: "Keep intact", color: .blue, anchor: nil)
        XCTAssertTrue(store.canUndo(for: pdfA, in: root))
        XCTAssertFalse(store.canRedo(for: pdfA, in: root))

        // No-op edits must not pollute undo history.
        store.updateNote(id: annA.id, for: pdfA, in: root, note: "  Initial note  ")
        store.updateColor(id: annA.id, for: pdfA, in: root, color: .yellow)

        store.updateNote(id: annA.id, for: pdfA, in: root, note: "Updated insight")
        store.updateColor(id: annA.id, for: pdfA, in: root, color: .green)
        store.delete(id: annA.id, for: pdfA, in: root)
        XCTAssertTrue(store.annotations(for: pdfA, in: root).isEmpty)

        // Undo delete restores item with updated note & green color.
        XCTAssertTrue(store.undo(for: pdfA, in: root))
        XCTAssertEqual(store.annotations(for: pdfA, in: root).count, 1)
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.note, "Updated insight")
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.color, .green)
        XCTAssertTrue(store.canRedo(for: pdfA, in: root))

        // Undo recolor -> yellow.
        XCTAssertTrue(store.undo(for: pdfA, in: root))
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.color, .yellow)

        // Undo edit note -> Initial note.
        XCTAssertTrue(store.undo(for: pdfA, in: root))
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.note, "Initial note")

        // Undo add -> empty on PaperA, while PaperB remains untouched.
        XCTAssertTrue(store.undo(for: pdfA, in: root))
        XCTAssertTrue(store.annotations(for: pdfA, in: root).isEmpty)
        XCTAssertFalse(store.canUndo(for: pdfA, in: root))
        XCTAssertEqual(store.annotations(for: pdfB, in: root).map(\.id), [annB.id])

        // Redo add + edit + recolor.
        XCTAssertTrue(store.redo(for: pdfA, in: root))
        XCTAssertTrue(store.redo(for: pdfA, in: root))
        XCTAssertTrue(store.redo(for: pdfA, in: root))
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.note, "Updated insight")
        XCTAssertEqual(store.annotations(for: pdfA, in: root).first?.color, .green)

        // Renaming PaperA must rebase its undo/redo stacks cleanly.
        store.replacePath(pdfA, with: renamedA, in: root)
        XCTAssertFalse(store.canUndo(for: pdfA, in: root))
        XCTAssertTrue(store.canUndo(for: renamedA, in: root))
        XCTAssertTrue(store.canRedo(for: renamedA, in: root))

        // A new mutation clears the redo stack.
        store.updateNote(id: annA.id, for: renamedA, in: root, note: "Post-rename note")
        XCTAssertFalse(store.canRedo(for: renamedA, in: root))
        XCTAssertTrue(store.undo(for: renamedA, in: root))
        XCTAssertEqual(store.annotations(for: renamedA, in: root).first?.note, "Updated insight")

        // Verify persisted disk sidecar reflects undo state.
        let sidecarURL = root.appendingPathComponent(".leafspan/pdf-annotations.json")
        for _ in 0..<60 {
            if let text = try? String(contentsOf: sidecarURL, encoding: .utf8),
               text.contains("Updated insight"),
               text.contains("PaperA-Renamed.pdf") {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let diskText = try String(contentsOf: sidecarURL, encoding: .utf8)
        XCTAssertTrue(diskText.contains("Updated insight"))
        XCTAssertTrue(diskText.contains("PaperA-Renamed.pdf"))
        XCTAssertFalse(diskText.contains("Post-rename note"))
    }

    @MainActor
    func testPDFAnnotationStoreSearchMatchesCommentsQuotesPagesCJKAndColorFilter() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfA = root.appendingPathComponent("Transformer.pdf")
        let pdfB = root.appendingPathComponent("Notes.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfA)
        try Data("%PDF-1.4\n".utf8).write(to: pdfB)

        let store = PDFAnnotationStore()
        store.load(for: root)

        let a1 = store.add(pdf: pdfA, in: root, page: 2, quote: "Attention Is All You Need", note: "核心架构结论", color: .yellow, anchor: nil)
        let a2 = store.add(pdf: pdfA, in: root, page: 5, quote: "Scaled Dot-Product Attention", note: "Follow up on softmax scaling", color: .green, anchor: nil)
        let b1 = store.add(pdf: pdfB, in: root, page: 8, quote: "日本語の抜粋テキスト", note: "重要ポイント", color: .green, anchor: nil)

        // Empty query returns all annotations in page order.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "   ").map(\.id), [a1.id, a2.id])

        // Case-insensitive quote match.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "attention").map(\.id), [a1.id, a2.id])

        // Multi-term AND match across quote + comment.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "attention softmax").map(\.id), [a2.id])

        // CJK comment match.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "核心架构").map(\.id), [a1.id])

        // Page number match.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "p.5").map(\.id), [a2.id])

        // Combined query + color filter.
        XCTAssertEqual(store.searchAnnotations(for: pdfA, in: root, query: "attention", color: .green).map(\.id), [a2.id])
        XCTAssertTrue(store.searchAnnotations(for: pdfA, in: root, query: "核心架构", color: .green).isEmpty)

        // Workspace-wide search across multiple PDFs including Japanese text.
        XCTAssertEqual(store.searchAllAnnotations(query: "抜粋").map(\.id), [b1.id])
        XCTAssertEqual(store.searchAllAnnotations(query: "", color: .green).map(\.id), [b1.id, a2.id])
    }

        func testMacPDFJumpArrivalMessageAndCitedAnnotationRendererCoverage() throws {
        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.05)],
            fingerprint: "0123456789abcdef"
        ))

        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 2,
                requestedAnchor: anchor,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [2: 1],
                isChinese: true
            ),
            "已定位至第 2 页引用选区"
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 2,
                requestedAnchor: anchor,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [2: 1],
                isChinese: false
            ),
            "Jumped to cited passage · p. 2"
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 2,
                requestedAnchor: nil,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [2: 3],
                isChinese: true
            ),
            "已跳转至第 2 页 · 本页 3 处引用"
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 1,
                requestedAnchor: nil,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [:],
                isChinese: false
            ),
            "Jumped to p. 1"
        )
        XCTAssertNil(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 99,
                requestedAnchor: nil,
                invalidRequestedSelection: false,
                invalidRequestedPage: 99,
                citedPageCounts: [:],
                isChinese: true
            )
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 2,
                requestedAnchor: anchor,
                invalidRequestedSelection: true,
                invalidRequestedPage: nil,
                citedPageCounts: [2: 2],
                isChinese: true
            ),
            "已跳转至第 2 页 · 本页 2 处引用"
        )
        XCTAssertNil(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 2,
                requestedAnchor: anchor,
                invalidRequestedSelection: true,
                invalidRequestedPage: 2,
                citedPageCounts: [2: 2],
                isChinese: false
            )
        )

        let document = PDFDocument()
        let page1 = PDFPage()
        let page2 = PDFPage()
        document.insert(page1, at: 0)
        document.insert(page2, at: 1)

        let region = PDFCitedRegion(
            id: "cited-1",
            sourceNote: URL(fileURLWithPath: "/tmp/note.md"),
            sourceTitle: "Study Note",
            lineIndex: 1,
            anchor: anchor
        )
        let counts = MacPDFCitedAnnotationRenderer.render(citedRegions: [region], in: document)
        XCTAssertEqual(counts, [2: 1])
        let page2Annotations = document.page(at: 1)?.annotations ?? []
        XCTAssertEqual(page2Annotations.count, 2)
        XCTAssertTrue(page2Annotations.allSatisfy { $0.userName == "leafspan-cited:cited-1" })

        XCTAssertTrue(
            MacPDFJumpFeedbackRecovery.shouldPresentOnInvalidPageCleared(
                newInvalidRequestedPage: nil,
                hasPendingJump: true,
                requestedPage: 2,
                requestedAnchor: nil
            )
        )
        XCTAssertFalse(
            MacPDFJumpFeedbackRecovery.shouldPresentOnInvalidPageCleared(
                newInvalidRequestedPage: 99,
                hasPendingJump: true,
                requestedPage: 2,
                requestedAnchor: nil
            )
        )
        XCTAssertFalse(
            MacPDFJumpFeedbackRecovery.shouldPresentOnInvalidPageCleared(
                newInvalidRequestedPage: nil,
                hasPendingJump: false,
                requestedPage: 2,
                requestedAnchor: nil
            )
        )

        let coordinator = StandaloneSecondaryPDFView.Coordinator()
        coordinator.recordNavigation(sequence: 1, page: 1, anchor: nil)
        coordinator.recordNavigation(sequence: 2, page: 2, anchor: anchor)
        XCTAssertEqual(coordinator.lastNavigationSequence, 2)
        XCTAssertEqual(coordinator.pendingRequestedPage, 2)
        XCTAssertEqual(coordinator.pendingRequestedAnchor, anchor)
    }

    @MainActor
    func testPDFReaderControllerPublishesAndClearsCitedRegionsForInspectorPanel() throws {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)

        let controller = PDFReaderController()
        let pdfView = StudyPDFView()
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-inspector-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        XCTAssertTrue(document.write(to: tempURL))

        controller.attach(
            view: pdfView,
            document: document,
            url: tempURL,
            requestedPage: nil,
            requestedAnchor: nil,
            navigationSequence: 0
        )

        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.04)],
            fingerprint: "1122334455667788"
        ))
        let region = PDFCitedRegion(
            id: "cited-inspector-1",
            sourceNote: URL(fileURLWithPath: "/tmp/reading-notes.md"),
            sourceTitle: "Reading Notes",
            lineIndex: 7,
            anchor: anchor
        )
        controller.syncOverlayAnnotations(highlights: [], citedRegions: [region])
        XCTAssertEqual(controller.citedRegions, [region])
        XCTAssertEqual(controller.citedRegionCount, 1)
        XCTAssertEqual(controller.citedPageCounts, [2: 1])

        controller.syncOverlayAnnotations(highlights: [], citedRegions: [])
        XCTAssertTrue(controller.citedRegions.isEmpty)
        XCTAssertEqual(controller.citedRegionCount, 0)
        XCTAssertTrue(controller.citedPageCounts.isEmpty)
    }

    @MainActor
    func testOverlaySyncCachedBacklinksGuardRejectsEmptyAndCrossPaneStaleBacklinks() {
        let primaryPDF = URL(fileURLWithPath: "/tmp/vault/Paper.pdf")
        let secondaryNote = URL(fileURLWithPath: "/tmp/vault/Notes.md")
        let sampleStamp = WorkspaceFileStamp(device: 0, inode: 0, size: 1, modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)
        let sampleBacklink = NoteBacklink(source: secondaryNote, sourceStamp: sampleStamp, locations: [])

        XCTAssertNil(
            MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(
                targetPDF: primaryPDF,
                inspectedDocumentURL: primaryPDF,
                backlinks: []
            ),
            "Empty cached backlinks must return nil so WorkspaceBacklinks.scan runs instead of silently dropping cited regions"
        )
        XCTAssertNil(
            MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(
                targetPDF: primaryPDF,
                inspectedDocumentURL: secondaryNote,
                backlinks: [sampleBacklink]
            ),
            "Backlinks belonging to another inspected pane must not be fed into the primary PDF cited-region extractor"
        )
        XCTAssertEqual(
            MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(
                targetPDF: primaryPDF,
                inspectedDocumentURL: primaryPDF,
                backlinks: [sampleBacklink]
            )?.count,
            1
        )
    }

    func testExtractCitedRegionsSupportsAngleBracketAndUnencodedSpacePDFLinks() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Study Paper 2026.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor1 = try XCTUnwrap(PDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "aabbccdd11223344"
        ))
        let anchor2 = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.15, y: 0.3, width: 0.35, height: 0.04)],
            fingerprint: "55667788aabbccdd"
        ))
        let anchor3 = try XCTUnwrap(PDFSourceAnchor(
            page: 3,
            normalizedRects: [CGRect(x: 0.2, y: 0.4, width: 0.3, height: 0.04)],
            fingerprint: "1122334455667788"
        ))

        let noteURL = root.appendingPathComponent("Study Notes.md")
        let markdown = """
        # Notes
        - Angle bracket link: [p.1](<Study Paper 2026.pdf#\(anchor1.fragment)>)
        - Unencoded space link: [p.2](Study Paper 2026.pdf#\(anchor2.fragment))
        - Angle bracket ref: [p.3][ref-space]

        [ref-space]: <Study Paper 2026.pdf#\(anchor3.fragment)>
        """
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let stamp = WorkspaceFileStamp(device: 0, inode: 0, size: 1, modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)
        let backlinks = [NoteBacklink(source: noteURL, sourceStamp: stamp, locations: [])]
        let regions = PDFCitationReferenceComposer.extractCitedRegions(
            for: pdfURL,
            in: root,
            backlinks: backlinks
        )
        XCTAssertEqual(regions.count, 3)
        XCTAssertEqual(regions.map { $0.anchor.page }, [1, 2, 3])
    }

    @MainActor
    func testBacklinksAndNavigationSupportAngleBracketAndMixedEncodedCJKPDFLinks() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("Leafspan 上手指南", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pdfURL = folder.appendingPathComponent("02-PDF批注样本.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor1 = try XCTUnwrap(PDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.68, width: 0.8, height: 0.12)],
            fingerprint: "1111222233334444"
        ))
        let anchor2 = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.1, y: 0.72, width: 0.8, height: 0.10)],
            fingerprint: "5555666677778888"
        ))

        let angleOnlyNote = root.appendingPathComponent("AngleOnly.md")
        try "- [第1页](<Leafspan 上手指南/02-PDF批注样本.pdf#\(anchor1.fragment)>)\n".write(
            to: angleOnlyNote,
            atomically: true,
            encoding: .utf8
        )

        let mixedNote = root.appendingPathComponent("MixedEncoded.md")
        let mixedTarget = "Leafspan%20上手指南/02-PDF%E6%89%B9%E6%B3%A8%E6%A0%B7%E6%9C%AC.pdf#\(anchor2.fragment)"
        try "- [第2页](\(mixedTarget))\n".write(
            to: mixedNote,
            atomically: true,
            encoding: .utf8
        )

        let items = [NoteItem(url: angleOnlyNote, children: nil), NoteItem(url: mixedNote, children: nil)]
        let backlinks = WorkspaceBacklinks.scan(target: pdfURL, root: root, files: items).backlinks
        XCTAssertEqual(Set(backlinks.map { $0.source.lastPathComponent }), ["AngleOnly.md", "MixedEncoded.md"])

        let regions = PDFCitationReferenceComposer.extractCitedRegions(for: pdfURL, in: root, backlinks: backlinks)
        XCTAssertEqual(Set(regions.map { $0.anchor.page }), [1, 2])

        let angleLinkURL = try XCTUnwrap(WorkspaceRelationshipCoordinator.encodedLinkURL(
            from: "<Leafspan 上手指南/02-PDF批注样本.pdf#\(anchor1.fragment)>"
        ))
        XCTAssertEqual(
            WorkspaceFiles.resolve(angleLinkURL, from: angleOnlyNote, in: root)?.standardizedFileURL.resolvingSymlinksInPath(),
            pdfURL.standardizedFileURL.resolvingSymlinksInPath()
        )

        let mixedLinkURL = try XCTUnwrap(WorkspaceRelationshipCoordinator.encodedLinkURL(from: mixedTarget))
        XCTAssertEqual(
            WorkspaceFiles.resolve(mixedLinkURL, from: mixedNote, in: root)?.standardizedFileURL.resolvingSymlinksInPath(),
            pdfURL.standardizedFileURL.resolvingSymlinksInPath()
        )
        XCTAssertEqual(PDFPageReference.anchor(from: mixedLinkURL)?.page, 2)
    }

    func testCitedRegionExcerptExtractsHumanReadableQuoteAndLinkLabel() {
        XCTAssertEqual(
            PDFCitationReferenceComposer.citedRegionExcerpt(
                fromLine: "> Leafspan 将标准 Markdown 与 PDF 统一在同一目录。[p.1][pdf-1]"
            ),
            "Leafspan 将标准 Markdown 与 PDF 统一在同一目录。"
        )
        XCTAssertEqual(
            PDFCitationReferenceComposer.citedRegionExcerpt(
                fromLine: "- [第1页摘录](<Leafspan 上手指南/02-PDF批注样本.pdf#page=1&rects=0.1,0.2,0.3,0.1>)"
            ),
            "第1页摘录"
        )
        XCTAssertEqual(
            PDFCitationReferenceComposer.citedRegionExcerpt(
                fromLine: "- Key finding [p.2](<Papers/Study (2026).pdf#page=2&rects=0.1,0.2,0.3,0.1> \"Section 2\")"
            ),
            "Key finding"
        )
    }

    @MainActor
    func testCitedRegionsSupportParenthesizedPDFNamesAndLinkTitles() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Study Paper (2026).pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let anchor1 = try XCTUnwrap(PDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "1111222233334444"
        ))
        let anchor2 = try XCTUnwrap(PDFSourceAnchor(
            page: 2,
            normalizedRects: [CGRect(x: 0.15, y: 0.3, width: 0.4, height: 0.05)],
            fingerprint: "5555666677778888"
        ))
        let anchorCode = try XCTUnwrap(PDFSourceAnchor(
            page: 8,
            normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.03)],
            fingerprint: "8888888888888888"
        ))

        let noteURL = root.appendingPathComponent("Citations.md")
        let markdown = """
        - [第1页摘录](<Study Paper (2026).pdf#\(anchor1.fragment)>)
        - Key finding [p.2](<Study Paper (2026).pdf#\(anchor2.fragment)> "Section 2")
        - Ignore inline code `[p.8](<Study Paper (2026).pdf#\(anchorCode.fragment)>)`
        """
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let stamp = WorkspaceFileStamp(device: 0, inode: 0, size: 1, modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)
        let backlinks = [NoteBacklink(source: noteURL, sourceStamp: stamp, locations: [])]
        let regions = PDFCitationReferenceComposer.extractCitedRegions(
            for: pdfURL,
            in: root,
            backlinks: backlinks
        )
        XCTAssertEqual(regions.map(\.anchor.page), [1, 2])
        XCTAssertEqual(regions[0].excerpt, "第1页摘录")
        XCTAssertEqual(regions[1].excerpt, "Key finding")
    }

    @MainActor
    func testMacPDFOverlaySyncPolicyAndSaveNotificationResyncCitedRegions() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mac-overlay-sync-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let sub = root.appendingPathComponent("Notes", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteURL = sub.appendingPathComponent("Study.md")
        let markdownAltURL = sub.appendingPathComponent("Alt.markdown")
        let txtURL = sub.appendingPathComponent("Plain.txt")
        let outsideURL = outside.appendingPathComponent("External.md")
        let symlinkURL = root.appendingPathComponent("Escape.md")
        try "# Study\n".write(to: noteURL, atomically: true, encoding: .utf8)
        try "# Alt\n".write(to: markdownAltURL, atomically: true, encoding: .utf8)
        try "hello\n".write(to: txtURL, atomically: true, encoding: .utf8)
        try "# Outside\n".write(to: outsideURL, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideURL)

        XCTAssertTrue(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: noteURL, workspaceRoot: root))
        XCTAssertTrue(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: markdownAltURL, workspaceRoot: root))
        XCTAssertFalse(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: nil, workspaceRoot: root))
        XCTAssertFalse(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: noteURL, workspaceRoot: nil))
        XCTAssertFalse(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: txtURL, workspaceRoot: root))
        XCTAssertFalse(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: outsideURL, workspaceRoot: root))
        XCTAssertFalse(MacPDFOverlaySyncPolicy.shouldRescan(savedURL: symlinkURL, workspaceRoot: root))

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        XCTAssertTrue(document.write(to: pdfURL))

        let stamp = try XCTUnwrap(WorkspaceFiles.fileStamp(noteURL))
        let sampleBacklink = NoteBacklink(source: noteURL, sourceStamp: stamp, locations: [])
        XCTAssertNil(
            MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(
                targetPDF: pdfURL,
                inspectedDocumentURL: pdfURL,
                backlinks: [sampleBacklink],
                forceRescan: true
            ),
            "forceRescan must bypass cached model.backlinks after a Markdown save"
        )

        let recorder = SaveNotificationRecorder()
        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanMacMarkdownDidSave,
            object: nil,
            queue: .main
        ) { notification in
            if let url = notification.object as? URL {
                MainActor.assumeIsolated {
                    recorder.urls.append(url.standardizedFileURL)
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let session = DocumentSession(
            fileURL: noteURL,
            draft: "# Study\n",
            readingMode: .edit
        )
        let cleanCount = recorder.urls.count
        let cleanFlush = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(cleanFlush, .saved)
        XCTAssertEqual(recorder.urls.count, cleanCount)

        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "1234567890abcdef"
        ))
        session.updateDraft("# Study\n\n- [Key claim](../Paper.pdf#\(anchor.fragment))\n")
        let dirtyFlush = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(dirtyFlush, .saved)
        XCTAssertTrue(recorder.urls.contains(noteURL.standardizedFileURL))

        let controller = PDFReaderController()
        let pdfView = StudyPDFView()
        controller.attach(
            view: pdfView,
            document: document,
            url: pdfURL,
            requestedPage: nil,
            requestedAnchor: nil,
            navigationSequence: 0
        )
        let annotationStore = PDFAnnotationStore()
        let workspaceFiles = [
            NoteItem(url: noteURL, children: nil),
            NoteItem(url: pdfURL, children: nil)
        ]

        let addTask = MacPDFOverlaySyncCoordinator.sync(
            pdf: pdfURL,
            root: root,
            controller: controller,
            annotationStore: annotationStore,
            cachedBacklinks: nil,
            workspaceFiles: workspaceFiles,
            preserveExistingCitedRegions: true,
            isStillCurrent: { true }
        )
        await addTask?.value
        XCTAssertEqual(controller.citedRegions.count, 1)
        XCTAssertEqual(controller.citedPageCounts, [1: 1])

        session.updateDraft("# Study\n\nCitation removed.\n")
        let removeFlush = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(removeFlush, .saved)

        let removeTask = MacPDFOverlaySyncCoordinator.sync(
            pdf: pdfURL,
            root: root,
            controller: controller,
            annotationStore: annotationStore,
            cachedBacklinks: nil,
            workspaceFiles: workspaceFiles,
            preserveExistingCitedRegions: true,
            isStillCurrent: { true }
        )
        XCTAssertEqual(controller.citedRegions.count, 1, "preserveExistingCitedRegions avoids flicker before scan finishes")
        await removeTask?.value
        XCTAssertTrue(controller.citedRegions.isEmpty)
        XCTAssertTrue(controller.citedPageCounts.isEmpty)
    }

    @MainActor
    func testMacPDFRegionExcerptEffectiveScaleCapsAndRejectsInvalidBounds() {
        XCTAssertEqual(
            MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 400, height: 300)),
            2.0
        )
        XCTAssertEqual(
            MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 4000, height: 2000)),
            0.75
        )
        XCTAssertEqual(
            MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 1500, height: 6000)),
            0.5
        )
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 7, height: 100)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 100, height: 0)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: -50, height: 100)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: CGFloat.nan, height: 100)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 100, height: CGFloat.infinity)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 100)))
        XCTAssertNil(MacPDFRegionExcerptRenderer.effectiveScale(for: CGSize(width: 25_000, height: 100)))
        XCTAssertNil(
            MacPDFRegionExcerptRenderer.effectiveScale(
                for: CGSize(width: 200, height: 200),
                preferredScale: .nan
            )
        )
        XCTAssertNil(
            MacPDFRegionExcerptRenderer.effectiveScale(
                for: CGSize(width: 200, height: 200),
                maxPixelDimension: 0
            )
        )
        XCTAssertNil(
            MacPDFRegionExcerptRenderer.effectiveScale(
                for: CGSize(width: 200, height: 200),
                maxPointDimension: -1
            )
        )
    }

    func testMacPDFStudyDigestSupportMapsKindsCitationsAndLanguages() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Dynamics.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let annotations = [
            PDFStudyAnnotation(
                pdfKey: "Dynamics.pdf",
                page: 3,
                quote: "F = ma",
                note: "Newton's second law",
                color: .yellow,
                kind: .underline
            ),
            PDFStudyAnnotation(
                pdfKey: "Dynamics.pdf",
                page: 7,
                quote: "",
                note: "Ask about boundary conditions",
                color: .blue,
                kind: .note
            ),
        ]

        let jaPrep = MacPDFStudyDigestSupport.prepareDigestExport(
            pdfURL: pdf,
            annotations: annotations,
            root: root,
            language: .japanese
        )
        guard case .write(let destURL, let jaMarkdown) = jaPrep else {
            return XCTFail("Expected direct write for new digest")
        }
        XCTAssertEqual(destURL.lastPathComponent, "Dynamics - Digest.md")
        XCTAssertTrue(jaMarkdown.contains("# Dynamics — 学習ダイジェスト"))
        XCTAssertTrue(jaMarkdown.contains("> **[下線]** F = ma"))
        XCTAssertTrue(jaMarkdown.contains("メモ：Newton's second law"))
        XCTAssertTrue(jaMarkdown.contains("> **[メモ]** Ask about boundary conditions"))
        XCTAssertTrue(jaMarkdown.contains("[p.3](/Dynamics.pdf#page=3)"))

        try Data(jaMarkdown.utf8).write(to: destURL)
        let conflictPrep = MacPDFStudyDigestSupport.prepareDigestExport(
            pdfURL: pdf,
            annotations: annotations,
            root: root,
            language: .simplifiedChinese
        )
        guard case .needsResolution(let existingURL, let newCopyURL, let isCloudPlaceholder, let zhMarkdown) = conflictPrep else {
            return XCTFail("Expected existing digest conflict resolution")
        }
        XCTAssertEqual(existingURL, destURL)
        XCTAssertEqual(newCopyURL.lastPathComponent, "Dynamics - Digest 2.md")
        XCTAssertFalse(isCloudPlaceholder)
        XCTAssertTrue(zhMarkdown.contains("# Dynamics — 复习提纲"))

        let entries = MacPDFStudyDigestSupport.digestEntries(from: annotations, pdfURL: pdf, root: root)
        var session = MacPDFStudyDigestSupport.reconciledReviewSession(nil, entries: entries)
        session.markAgain()
        let resumed = MacPDFStudyDigestSupport.reconciledReviewSession(session, entries: entries)
        XCTAssertEqual(resumed.requeuedCount, 1)
        XCTAssertEqual(resumed.currentCard?.pageNumber, 7)
    }

    @MainActor
    func testPDFAnnotationAndCitationJapaneseLocalizationAndAppLanguageCompliance() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let store = PDFAnnotationStore()
        store.add(pdf: pdf, in: root, page: 2, quote: "Key theorem", note: "Verify proof", color: .yellow, anchor: nil)

        XCTAssertEqual(PDFHighlightColor.yellow.label(language: .english), "Yellow")
        XCTAssertEqual(PDFHighlightColor.green.label(language: .simplifiedChinese), "绿色")
        XCTAssertEqual(PDFHighlightColor.blue.label(language: .japanese), "ブルー")
        XCTAssertEqual(PDFHighlightColor.pink.label(language: .japanese), "ピンク")

        XCTAssertEqual(
            PDFSelectionFloatingBarActions.highlightLabel(for: .yellow, language: .japanese),
            "ハイライト（イエロー）"
        )

        let jaExport = store.exportMarkdown(for: pdf, in: root, language: .japanese)
        XCTAssertTrue(jaExport.contains("# Paper · ハイライト一覧"))
        let enExport = store.exportMarkdown(for: pdf, in: root, language: .english)
        XCTAssertTrue(enExport.contains("# Paper · Highlights"))

        XCTAssertEqual(
            StudyPDFView.citedRegionTooltip(noteName: "Study Note", language: .english),
            "Option-click to jump to citing note: Study Note"
        )
        XCTAssertEqual(
            StudyPDFView.citedRegionTooltip(noteName: "Study Note", language: .simplifiedChinese),
            "按住 Option 点击跳转回引用笔记：Study Note"
        )
        XCTAssertEqual(
            StudyPDFView.citedRegionTooltip(noteName: "Study Note", language: .japanese),
            "Option キーを押しながらクリックして引用元ノートへ移動：Study Note"
        )

        XCTAssertEqual(
            StudyPDFView.citedRegionMenuTitle(sourceTitle: "Reading Notes", lineIndex: 4, language: .japanese),
            "引用元ノート「Reading Notes」L5 へ移動"
        )

        let anchor = try XCTUnwrap(PDFSourceAnchor(
            page: 3,
            normalizedRects: [CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
            fingerprint: "fedcba9876543210"
        ))
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 3,
                requestedAnchor: anchor,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [3: 2],
                language: .japanese
            ),
            "引用箇所へ移動しました · p. 3"
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 3,
                requestedAnchor: nil,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [3: 2],
                language: .japanese
            ),
            "p. 3 へ移動しました · このページに 2 件の引用"
        )
        XCTAssertEqual(
            MacPDFJumpArrivalMessage.resolve(
                requestedPage: 1,
                requestedAnchor: nil,
                invalidRequestedSelection: false,
                invalidRequestedPage: nil,
                citedPageCounts: [:],
                language: .japanese
            ),
            "p. 1 へ移動しました"
        )
    }
}

@MainActor
private final class SaveNotificationRecorder {
    var urls: [URL] = []
}
