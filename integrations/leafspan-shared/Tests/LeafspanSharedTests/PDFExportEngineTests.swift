import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import LeafspanShared

final class PDFExportEngineTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testPageRangeAndIndicesParsing() throws {
        XCTAssertEqual(LeafspanPDFExportEngine.parsePageRange("2", pageCount: 5), 2...2)
        XCTAssertEqual(LeafspanPDFExportEngine.parsePageRange(" 1 – 3 ", pageCount: 5), 1...3)
        XCTAssertNil(LeafspanPDFExportEngine.parsePageRange("4-2", pageCount: 5))
        XCTAssertNil(LeafspanPDFExportEngine.parsePageRange("0-2", pageCount: 5))
        XCTAssertNil(LeafspanPDFExportEngine.parsePageRange("1-6", pageCount: 5))

        XCTAssertEqual(LeafspanPDFExportEngine.parsePageIndices("5, 1–2, 2，4", pageCount: 6), [0, 1, 3, 4])
        XCTAssertNil(LeafspanPDFExportEngine.parsePageIndices("1,,3", pageCount: 6))

        XCTAssertEqual(
            try LeafspanPDFExportEngine.resolvePageIndices(scope: .currentPage, currentPage: 99, customRangeText: "", pageCount: 4),
            [3]
        )
    }

    func testFlattenedExportRespectsCroppedNonZeroOriginPage() throws {
        // MediaBox is 400x600; CropBox is (50, 80, 200, 300).
        // Fill entire mediaBox with BLUE, then fill interior of cropBox (70, 100, 160, 260) with RED.
        let sourceURL = tempDir.appendingPathComponent("cropped-origin.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 600)
        var cropBox = CGRect(x: 50, y: 80, width: 200, height: 300)
        let pageInfo: [CFString: Any] = [
            kCGPDFContextMediaBox: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size),
            kCGPDFContextCropBox: Data(bytes: &cropBox, count: MemoryLayout<CGRect>.size)
        ]
        guard let ctx = CGContext(sourceURL as CFURL, mediaBox: nil, nil) else {
            XCTFail("Failed to create source PDF context")
            return
        }
        ctx.beginPDFPage(pageInfo as CFDictionary)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(mediaBox)
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 70, y: 100, width: 160, height: 260))
        ctx.endPDFPage()
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(url: sourceURL))
        let outURL = try LeafspanPDFExportEngine.exportPDF(
            document: doc,
            baseName: "Cropped",
            mode: .flattened,
            scope: .allPages,
            currentPage: 1,
            outputDirectory: tempDir
        )
        let exported = try XCTUnwrap(PDFDocument(url: outURL))
        XCTAssertEqual(exported.pageCount, 1)
        let page = try XCTUnwrap(exported.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertEqual(bounds.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(bounds.origin.y, 0, accuracy: 0.5)
        XCTAssertEqual(bounds.width, 200, accuracy: 0.5)
        XCTAssertEqual(bounds.height, 300, accuracy: 0.5)

        // Center of exported 200x300 page should be RED (from inside cropBox),
        // and outer border (5, 5) should be BLUE (from cropBox margin inside 50..70, 80..100).
        let centerRGB = try sampleRGB(of: page, atPDFPoint: CGPoint(x: 100, y: 150))
        XCTAssertGreaterThan(centerRGB.r, 0.85, "Center should be red, got \(centerRGB)")
        XCTAssertLessThan(centerRGB.b, 0.15, "Center should not be blue, got \(centerRGB)")

        let marginRGB = try sampleRGB(of: page, atPDFPoint: CGPoint(x: 5, y: 5))
        XCTAssertGreaterThan(marginRGB.b, 0.85, "Crop margin should be blue, got \(marginRGB)")
        XCTAssertLessThan(marginRGB.r, 0.15, "Crop margin should not be red, got \(marginRGB)")
    }

    func testFlattenedExportRespects90_180_270Rotations() throws {
        // Unrotated 200x300 page with a GREEN block in the unrotated bottom-left (0..80, 0..80)
        // and WHITE elsewhere.
        for rotation in [90, 180, 270] {
            let sourceURL = tempDir.appendingPathComponent("rot-\(rotation).pdf")
            var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 300)
            guard let ctx = CGContext(sourceURL as CFURL, mediaBox: &mediaBox, nil) else {
                XCTFail("Failed to create source PDF context")
                return
            }
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(mediaBox)
            ctx.setFillColor(CGColor(red: 0, green: 0.8, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 10, y: 10, width: 70, height: 70))
            ctx.endPDFPage()
            ctx.closePDF()

            let doc = try XCTUnwrap(PDFDocument(url: sourceURL))
            let srcPage = try XCTUnwrap(doc.page(at: 0))
            srcPage.rotation = rotation

            let outURL = try LeafspanPDFExportEngine.exportPDF(
                document: doc,
                baseName: "Rot-\(rotation)",
                mode: .flattened,
                scope: .allPages,
                currentPage: 1,
                outputDirectory: tempDir
            )
            let exported = try XCTUnwrap(PDFDocument(url: outURL))
            let outPage = try XCTUnwrap(exported.page(at: 0))
            let bounds = outPage.bounds(for: .mediaBox)
            if rotation == 90 || rotation == 270 {
                XCTAssertEqual(bounds.width, 300, accuracy: 0.5, "rotation \(rotation) width")
                XCTAssertEqual(bounds.height, 200, accuracy: 0.5, "rotation \(rotation) height")
            } else {
                XCTAssertEqual(bounds.width, 200, accuracy: 0.5, "rotation 180 width")
                XCTAssertEqual(bounds.height, 300, accuracy: 0.5, "rotation 180 height")
            }
            XCTAssertEqual(outPage.rotation, 0)

            // Verify where the unrotated bottom-left green marker (45, 45) lands in the rotated upright page:
            // PDF rotation is clockwise:
            // - 90° CW: bottom-left -> top-left: (x' = y = 45, y' = W - x = 200 - 45 = 155)
            // - 180°:   bottom-left -> top-right: (x' = W - x = 155, y' = H - y = 255)
            // - 270° CW: bottom-left -> bottom-right: (x' = H - y = 255, y' = x = 45)
            let expectedGreenPoint: CGPoint
            switch rotation {
            case 90: expectedGreenPoint = CGPoint(x: 45, y: 155)
            case 180: expectedGreenPoint = CGPoint(x: 155, y: 255)
            default: expectedGreenPoint = CGPoint(x: 255, y: 45)
            }
            let rgb = try sampleRGB(of: outPage, atPDFPoint: expectedGreenPoint)
            XCTAssertGreaterThan(rgb.g, 0.6, "rotation \(rotation): expected green at \(expectedGreenPoint), got \(rgb)")
            XCTAssertLessThan(rgb.r, 0.2, "rotation \(rotation): expected green (low red) at \(expectedGreenPoint), got \(rgb)")
        }
    }

    func testEditableAndFlattenedAnnotationsAndSecurityGuards() throws {
        let sourceURL = tempDir.appendingPathComponent("annotated.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 200)
        guard let ctx = CGContext(sourceURL as CFURL, mediaBox: &mediaBox, nil) else {
            XCTFail("Failed to create context")
            return
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(url: sourceURL))
        let page = try XCTUnwrap(doc.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 80, height: 30), forType: .highlight, withProperties: nil)
        annotation.color = .yellow
        page.addAnnotation(annotation)

        let editableURL = try LeafspanPDFExportEngine.exportPDF(
            document: doc,
            baseName: "Annotated",
            mode: .editable,
            scope: .allPages,
            currentPage: 1,
            includeAnnotations: true,
            outputDirectory: tempDir
        )
        let editableDoc = try XCTUnwrap(PDFDocument(url: editableURL))
        XCTAssertEqual(editableDoc.page(at: 0)?.annotations.count, 1)

        let strippedURL = try LeafspanPDFExportEngine.exportPDF(
            document: doc,
            baseName: "Annotated-Stripped",
            mode: .editable,
            scope: .allPages,
            currentPage: 1,
            includeAnnotations: false,
            outputDirectory: tempDir
        )
        let strippedDoc = try XCTUnwrap(PDFDocument(url: strippedURL))
        XCTAssertEqual(strippedDoc.page(at: 0)?.annotations.count, 0)

        let flatURL = try LeafspanPDFExportEngine.exportPDF(
            document: doc,
            baseName: "Annotated",
            mode: .flattened,
            scope: .allPages,
            currentPage: 1,
            includeAnnotations: true,
            outputDirectory: tempDir
        )
        let flatDoc = try XCTUnwrap(PDFDocument(url: flatURL))
        XCTAssertEqual(flatDoc.page(at: 0)?.annotations.count, 0)

        // Evicted iCloud placeholder guard
        let placeholder = tempDir.appendingPathComponent(".CloudOnly-flattened.pdf.icloud")
        try Data("stub".utf8).write(to: placeholder)
        XCTAssertThrowsError(
            try LeafspanPDFExportEngine.exportPDF(
                document: doc,
                baseName: "CloudOnly",
                mode: .flattened,
                scope: .allPages,
                currentPage: 1,
                outputDirectory: tempDir
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFExportError, .cloudUnavailable)
        }
    }

    private func sampleRGB(of page: PDFPage, atPDFPoint point: CGPoint) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let bounds = page.bounds(for: .mediaBox)
        let width = Int(ceil(bounds.width))
        let height = Int(ceil(bounds.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let bitmap = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "PDFExportEngineTests", code: 1)
        }
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        page.draw(with: .mediaBox, to: bitmap)

        // Bitmap row 0 is top (PDF y = height - 1), row height - 1 is bottom (PDF y = 0)
        let px = min(max(0, Int(point.x)), width - 1)
        let py = min(max(0, height - 1 - Int(point.y)), height - 1)
        let offset = (py * width + px) * 4
        return (
            r: CGFloat(pixels[offset]) / 255.0,
            g: CGFloat(pixels[offset + 1]) / 255.0,
            b: CGFloat(pixels[offset + 2]) / 255.0
        )
    }
}
