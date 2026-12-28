import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import XCTest

final class PDFAnnotationInteropTests: XCTestCase {
    private func makeSamplePDFDocument() throws -> PDFDocument {
        let data = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        return try XCTUnwrap(PDFDocument(data: data))
    }

    func testExtractEmbeddedAnnotationsReadsHighlightAndStickyNoteAndSkipsMacOverlays() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)

        // Simulate an iPadOS embedded highlight over real text on page 1
        let selection = try XCTUnwrap(doc.findString("Leafspan unites plain Markdown", withOptions: .caseInsensitive).first)
        let selBounds = selection.bounds(for: page)
        let highlight = PDFAnnotation(bounds: selBounds, forType: .highlight, withProperties: nil)
        highlight.color = LeafspanPDFHighlightColor.green.platformColor
        highlight.contents = "Great summary from iPad"
        page.addAnnotation(highlight)

        // Simulate an iPadOS sticky note
        let sticky = PDFAnnotation(bounds: CGRect(x: 60, y: 120, width: 24, height: 24), forType: .text, withProperties: nil)
        sticky.color = LeafspanPDFHighlightColor.pink.platformColor
        sticky.contents = "Follow up on citation loop"
        page.addAnnotation(sticky)

        // Simulate transient macOS overlay annotations that MUST be ignored
        let macOverlay = PDFAnnotation(bounds: CGRect(x: 50, y: 200, width: 100, height: 14), forType: .highlight, withProperties: nil)
        macOverlay.userName = "\(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)\(UUID().uuidString)"
        page.addAnnotation(macOverlay)

        let citedOverlay = PDFAnnotation(bounds: CGRect(x: 50, y: 220, width: 100, height: 14), forType: .underline, withProperties: nil)
        citedOverlay.userName = "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:1"
        page.addAnnotation(citedOverlay)

        _ = pageBounds
        let extracted = LeafspanPDFAnnotationInterop.extractEmbeddedRecords(
            from: doc,
            pdfKey: "sample.pdf"
        )
        XCTAssertEqual(extracted.count, 2)

        let extractedHighlight = try XCTUnwrap(extracted.first(where: { $0.resolvedKind == .highlight }))
        XCTAssertEqual(extractedHighlight.page, 1)
        XCTAssertTrue(extractedHighlight.quote.contains("Leafspan"))
        XCTAssertEqual(extractedHighlight.note, "Great summary from iPad")
        XCTAssertEqual(extractedHighlight.color, .green)
        XCTAssertNotNil(extractedHighlight.anchor)

        let extractedSticky = try XCTUnwrap(extracted.first(where: { $0.resolvedKind == .note }))
        XCTAssertEqual(extractedSticky.note, "Follow up on citation loop")
        XCTAssertEqual(extractedSticky.color, .pink)
    }

    func testApplySidecarRecordsBridgesMacHighlightsOntoIPadPDFIdempotently() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)

        let anchor = try XCTUnwrap(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.7, width: 0.5, height: 0.03)],
            fingerprint: "0123456789abcdef"
        ))
        let record = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: 1,
            quote: "Bridged from macOS sidecar",
            note: "Review on iPad",
            color: .blue,
            anchorFragment: anchor.fragment,
            createdAt: Date(),
            kind: .highlight
        )

        let firstCount = LeafspanPDFAnnotationInterop.applySidecarRecords([record], to: doc)
        XCTAssertEqual(firstCount, 1)

        // Second application must be completely idempotent (zero duplicates)
        let secondCount = LeafspanPDFAnnotationInterop.applySidecarRecords([record], to: doc)
        XCTAssertEqual(secondCount, 0)

        let bridged = page.annotations.first(where: {
            $0.userName == "\(LeafspanPDFAnnotationInterop.bridgedSidecarPrefix)\(record.id.uuidString)"
        })
        XCTAssertNotNil(bridged)
        XCTAssertEqual(bridged?.contents, "Review on iPad")
        XCTAssertEqual(bridged?.type, "Highlight")
        _ = pageBounds
    }

    func testLoadSidecarRecordsPreventsCrossFolderLeakageAndSupportsMovedOrLegacyKeys() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-sidecar-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let courseA = root.appendingPathComponent("CourseA", isDirectory: true)
        let courseB = root.appendingPathComponent("CourseB", isDirectory: true)
        let legacyDir = root.appendingPathComponent("Legacy", isDirectory: true)
        try fm.createDirectory(at: courseA, withIntermediateDirectories: true)
        try fm.createDirectory(at: courseB, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)

        let pdfA = courseA.appendingPathComponent("syllabus.pdf")
        let pdfB = courseB.appendingPathComponent("syllabus.pdf")
        let movedTarget = courseB.appendingPathComponent("moved.pdf")
        let legacyPDF = legacyDir.appendingPathComponent("flat-legacy.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfA)
        try Data("%PDF-1.4\n".utf8).write(to: pdfB)
        try Data("%PDF-1.4\n".utf8).write(to: movedTarget)
        try Data("%PDF-1.4\n".utf8).write(to: legacyPDF)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")

        let recordA = LeafspanPDFStudyRecord(pdfKey: "CourseA/syllabus.pdf", page: 1, quote: "Course A only")
        let recordMoved = LeafspanPDFStudyRecord(pdfKey: "Archive/moved.pdf", page: 3, quote: "Moved PDF highlight")
        let recordLegacy = LeafspanPDFStudyRecord(pdfKey: "flat-legacy.pdf", page: 2, quote: "Legacy flat highlight")

        let payload: [String: Any] = [
            "version": 1,
            "annotations": [
                "CourseA/syllabus.pdf": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(recordA))],
                "Archive/moved.pdf": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(recordMoved))],
                "flat-legacy.pdf": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(recordLegacy))]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        try data.write(to: sidecarURL)

        // Exact key loads CourseA/syllabus.pdf records.
        let loadedA = LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfA, in: root)
        XCTAssertEqual(loadedA.map(\.quote), ["Course A only"])

        // CourseB/syllabus.pdf exists separately on disk; it must NOT inherit CourseA/syllabus.pdf's records.
        let loadedB = LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfB, in: root)
        XCTAssertTrue(loadedB.isEmpty)

        // Unique moved key whose original path (Archive/moved.pdf) no longer exists falls back cleanly.
        let loadedMoved = LeafspanPDFAnnotationInterop.loadSidecarRecords(for: movedTarget, in: root)
        XCTAssertEqual(loadedMoved.map(\.quote), ["Moved PDF highlight"])

        // Unique legacy flat basename key falls back cleanly.
        let loadedLegacy = LeafspanPDFAnnotationInterop.loadSidecarRecords(for: legacyPDF, in: root)
        XCTAssertEqual(loadedLegacy.map(\.quote), ["Legacy flat highlight"])

        // External PDF outside the workspace must NOT inherit a deleted workspace PDF's records via basename fallback.
        let externalPDF = fm.temporaryDirectory.appendingPathComponent("moved.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: externalPDF)
        defer { try? fm.removeItem(at: externalPDF) }
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: externalPDF, in: root).isEmpty)
    }

    func testLoadSidecarRecordsRejectsSymlinkedSidecarFileOutsideWorkspace() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-symlink-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outsideDir)
        }

        let pdfURL = root.appendingPathComponent("paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let outsideRecord = LeafspanPDFStudyRecord(pdfKey: "paper.pdf", page: 1, quote: "Escaped sidecar")
        let payload: [String: Any] = [
            "version": 1,
            "annotations": [
                "paper.pdf": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(outsideRecord))]
            ]
        ]
        let outsideSidecar = outsideDir.appendingPathComponent("pdf-annotations.json")
        try JSONSerialization.data(withJSONObject: payload).write(to: outsideSidecar)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let symlinkSidecar = sidecarDir.appendingPathComponent("pdf-annotations.json")
        try fm.createSymbolicLink(at: symlinkSidecar, withDestinationURL: outsideSidecar)

        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root).isEmpty)
    }

    func testApplySidecarRecordsDoesNotSuppressDifferentMarkupKindsOrSmallerNestedHighlights() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)

        // Existing large multi-line highlight covering a broad region on page 1.
        let broadRect = CGRect(
            x: pageBounds.minX + 0.1 * pageBounds.width,
            y: pageBounds.minY + 0.6 * pageBounds.height,
            width: 0.6 * pageBounds.width,
            height: 0.15 * pageBounds.height
        )
        let existingBroadHighlight = PDFAnnotation(bounds: broadRect, forType: .highlight, withProperties: nil)
        existingBroadHighlight.color = LeafspanPDFHighlightColor.yellow.platformColor
        page.addAnnotation(existingBroadHighlight)

        // Distinct underline and smaller 1-line highlight inside the broad highlight must still bridge cleanly.
        let nestedAnchor = try XCTUnwrap(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.12, y: 0.66, width: 0.40, height: 0.03)],
            fingerprint: "0123456789abcdef"
        ))
        let underlineRecord = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: 1,
            quote: "Underlined clause",
            note: "Underline note",
            color: .blue,
            anchorFragment: nestedAnchor.fragment,
            kind: .underline
        )
        let smallerHighlightRecord = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: 1,
            quote: "Focused single-line highlight",
            note: "Key term",
            color: .green,
            anchorFragment: nestedAnchor.fragment,
            kind: .highlight
        )

        let added = LeafspanPDFAnnotationInterop.applySidecarRecords(
            [underlineRecord, smallerHighlightRecord],
            to: doc
        )
        XCTAssertEqual(added, 2)
        XCTAssertEqual(
            LeafspanPDFAnnotationInterop.applySidecarRecords([underlineRecord, smallerHighlightRecord], to: doc),
            0
        )
    }

    func testLoadSidecarRecordsDecodesUTF8BOMAndUTF16LESidecars() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-encoding-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Study.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")

        let record = LeafspanPDFStudyRecord(pdfKey: "Study.pdf", page: 2, quote: "UTF-16 摘要", note: "BOM note")
        let payload: [String: Any] = [
            "version": 1,
            "annotations": [
                "Study.pdf": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))]
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        let jsonString = try XCTUnwrap(String(data: jsonData, encoding: .utf8))

        let bomData = Data([0xEF, 0xBB, 0xBF]) + Data(jsonString.utf8)
        try bomData.write(to: sidecarURL)
        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root).map(\.quote), ["UTF-16 摘要"])

        let utf16LEData = LeafspanTextEncodingPolicy.encode(
            jsonString,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try utf16LEData.write(to: sidecarURL)
        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root).map(\.note), ["BOM note"])
    }

    func testLoadSidecarRecordsDoesNotLeakEvictedSymlinkedTraversalOrRootFlatKeys() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-leak-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = fm.temporaryDirectory.appendingPathComponent("leafspan-pdf-leak-out-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outsideDir)
        }

        let courseA = root.appendingPathComponent("CourseA", isDirectory: true)
        let courseB = root.appendingPathComponent("CourseB", isDirectory: true)
        try fm.createDirectory(at: courseA, withIntermediateDirectories: true)
        try fm.createDirectory(at: courseB, withIntermediateDirectories: true)

        // 1. Evicted iCloud placeholder in CourseA must prevent CourseB/evicted.pdf from stealing CourseA's records.
        let evictedPlaceholder = courseA.appendingPathComponent(".evicted.pdf.icloud")
        try Data("icloud-placeholder".utf8).write(to: evictedPlaceholder)
        let courseBEvicted = courseB.appendingPathComponent("evicted.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBEvicted)

        // 2. Dangling symlink in CourseA must prevent CourseB/dangling.pdf from stealing CourseA's records.
        let danglingTarget = outsideDir.appendingPathComponent("missing.pdf")
        try fm.createSymbolicLink(at: courseA.appendingPathComponent("dangling.pdf"), withDestinationURL: danglingTarget)
        let courseBDangling = courseB.appendingPathComponent("dangling.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBDangling)

        // 3. Symlinked directory in sidecar key must prevent migration.
        let aliasDir = root.appendingPathComponent("AliasDir")
        try fm.createSymbolicLink(at: aliasDir, withDestinationURL: outsideDir)
        let courseBAlias = courseB.appendingPathComponent("aliased.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBAlias)

        // 4. Traversal key in sidecar JSON must never match or migrate.
        let courseBTraversal = courseB.appendingPathComponent("escaped.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBTraversal)

        // 5. Existing root-level PDF with legacy flat key must NOT leak to subfolder PDF with same name.
        let rootFlatPDF = root.appendingPathComponent("root-active.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: rootFlatPDF)
        let courseBRootFlat = courseB.appendingPathComponent("root-active.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBRootFlat)

        // 6. Evicted root-level PDF with legacy flat key must NOT leak to subfolder PDF with same name.
        try Data("icloud-placeholder".utf8).write(to: root.appendingPathComponent(".root-evicted.pdf.icloud"))
        let courseBRootEvicted = courseB.appendingPathComponent("root-evicted.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: courseBRootEvicted)

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")

        func encodedRecord(key: String, quote: String) throws -> Any {
            let record = LeafspanPDFStudyRecord(pdfKey: key, page: 1, quote: quote)
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))
        }

        let payload: [String: Any] = [
            "version": 1,
            "annotations": [
                "CourseA/evicted.pdf": [try encodedRecord(key: "CourseA/evicted.pdf", quote: "Evicted secret")],
                "CourseA/dangling.pdf": [try encodedRecord(key: "CourseA/dangling.pdf", quote: "Dangling secret")],
                "AliasDir/aliased.pdf": [try encodedRecord(key: "AliasDir/aliased.pdf", quote: "Alias secret")],
                "../outside/escaped.pdf": [try encodedRecord(key: "../outside/escaped.pdf", quote: "Traversal secret")],
                "root-active.pdf": [try encodedRecord(key: "root-active.pdf", quote: "Root active secret")],
                "root-evicted.pdf": [try encodedRecord(key: "root-evicted.pdf", quote: "Root evicted secret")]
            ]
        ]
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]).write(to: sidecarURL)

        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBEvicted, in: root).isEmpty)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBDangling, in: root).isEmpty)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBAlias, in: root).isEmpty)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBTraversal, in: root).isEmpty)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBRootFlat, in: root).isEmpty)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: courseBRootEvicted, in: root).isEmpty)
        XCTAssertEqual(
            LeafspanPDFAnnotationInterop.loadSidecarRecords(for: rootFlatPDF, in: root).map(\.quote),
            ["Root active secret"]
        )
    }
}
