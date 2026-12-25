import CoreGraphics
import CoreText
import SwiftUI
import XCTest
@testable import LeafspanShared

final class SketchRendererCoreTests: XCTestCase {
    func testSketchFontClampsMinimumSizeAndQuantizesHalfPoints() {
        let clampedSmall = LeafspanSketchFont.ctFont(for: .code, size: 2.0, bold: false)
        let exactMin = LeafspanSketchFont.ctFont(for: .code, size: 6.0, bold: false)
        XCTAssertEqual(CTFontGetSize(clampedSmall), 6.0, accuracy: 1e-4)
        XCTAssertTrue(clampedSmall === exactMin, "Clamped minimum font sizes should share the cached CTFont instance")

        let q1 = LeafspanSketchFont.ctFont(for: .sans, size: 14.1, bold: false)
        let q2 = LeafspanSketchFont.ctFont(for: .sans, size: 14.2, bold: false)
        XCTAssertEqual(CTFontGetSize(q1), 14.0, accuracy: 1e-4)
        XCTAssertTrue(q1 === q2, "Sizes rounding to the same half-point should hit the same CTFont cache entry")

        let halfUp = LeafspanSketchFont.ctFont(for: .sans, size: 14.26, bold: false)
        XCTAssertEqual(CTFontGetSize(halfUp), 14.5, accuracy: 1e-4)
        XCTAssertFalse(q1 === halfUp)

        let regularCode = LeafspanSketchFont.ctFont(for: .code, size: 14.0, bold: false)
        let boldCode = LeafspanSketchFont.ctFont(for: .code, size: 14.0, bold: true)
        XCTAssertFalse(regularCode === boldCode)

        let handwritten = LeafspanSketchFont.ctFont(for: .handwritten, size: 16.0, bold: false)
        XCTAssertEqual(CTFontGetSize(handwritten), 16.0, accuracy: 1e-4)
        XCTAssertFalse(handwritten === LeafspanSketchFont.ctFont(for: .sans, size: 16.0, bold: false))
    }

    func testSketchSwiftUIFontConstructsForAllFamiliesAndWeights() {
        for family in LeafspanCanvasFontFamily.allCases {
            _ = LeafspanSketchFont.swiftUIFont(for: family, size: 14, bold: false)
            _ = LeafspanSketchFont.swiftUIFont(for: family, size: 14, bold: true)
        }
    }

    func testMeasureTextClampsMaxWidthCeilsDimensionsAndWrapsLongText() {
        let font = LeafspanSketchFont.ctFont(for: .sans, size: 14, bold: false)
        let sample = "Leafspan sketch diagram layout text measurement check"

        let tinyWidth = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 1)
        let minWidth = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 20)
        XCTAssertEqual(tinyWidth, minWidth)
        XCTAssertEqual(tinyWidth.width, ceil(tinyWidth.width))
        XCTAssertEqual(tinyWidth.height, ceil(tinyWidth.height))
        XCTAssertGreaterThan(tinyWidth.height, 0)

        let wide = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 600)
        XCTAssertGreaterThan(minWidth.height, wide.height)
        XCTAssertLessThanOrEqual(wide.width, 600)
    }

    func testSketchOutlineAndHachureShapesRespectPassBoundsAndMinRect() {
        let rect = CGRect(x: 10, y: 12, width: 160, height: 90)
        let pass0 = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: 0).path(in: rect)
        let passNeg = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: -1).path(in: rect)
        let passOut = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: 99).path(in: rect)
        XCTAssertFalse(pass0.isEmpty)
        XCTAssertTrue(passNeg.isEmpty)
        XCTAssertTrue(passOut.isEmpty)

        let hatch = LeafspanSketchHachureShape(shape: .diamond, seed: "hatch-1", crossHatch: true).path(in: rect)
        XCTAssertFalse(hatch.isEmpty)
        let tinyHatch = LeafspanSketchHachureShape(shape: .diamond, seed: "hatch-1").path(in: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(tinyHatch.isEmpty)
    }

    func testGeometricShapesProduceExpectedFiniteBounds() {
        let rect = CGRect(x: 20, y: 30, width: 180, height: 100)
        let exactFitShapes: [any Shape] = [
            LeafspanDiamondShape(),
            LeafspanParallelogramShape(),
            LeafspanHexagonShape(),
        ]
        for shape in exactFitShapes {
            let bounds = shape.path(in: rect).boundingRect
            XCTAssertFalse(bounds.isEmpty)
            XCTAssertEqual(bounds.minX, rect.minX, accuracy: 1e-3)
            XCTAssertEqual(bounds.maxX, rect.maxX, accuracy: 1e-3)
            XCTAssertEqual(bounds.minY, rect.minY, accuracy: 1e-3)
            XCTAssertEqual(bounds.maxY, rect.maxY, accuracy: 1e-3)
        }

        let dbBounds = LeafspanDatabaseShape().path(in: rect).boundingRect
        XCTAssertFalse(dbBounds.isEmpty)
        XCTAssertEqual(dbBounds.minX, rect.minX, accuracy: 1e-3)
        XCTAssertEqual(dbBounds.maxX, rect.maxX, accuracy: 1e-3)
        XCTAssertTrue(dbBounds.minY.isFinite && dbBounds.maxY.isFinite)

        let docBounds = LeafspanDocumentShape().path(in: rect).boundingRect
        XCTAssertFalse(docBounds.isEmpty)
        XCTAssertEqual(docBounds.minX, rect.minX, accuracy: 1e-3)
        XCTAssertEqual(docBounds.maxX, rect.maxX, accuracy: 1e-3)
        XCTAssertTrue(docBounds.minY.isFinite && docBounds.maxY.isFinite)
    }

    func testCGContextRendererSkipsDanglingConnectorsAndEmptyScene() throws {
        let width = 160
        let height = 100
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        let pageID = LeafspanInkPageID(rawValue: "page-renderer-test")
        let dangling = [
            LeafspanCanvasConnector(
                id: "c-dangling-both",
                pageID: pageID,
                fromNodeID: "missing-a",
                toNodeID: "missing-b",
                label: "ShouldSkip"
            ),
            LeafspanCanvasConnector(
                id: "c-dangling-one",
                pageID: pageID,
                fromNodeID: "existing",
                toNodeID: "missing-b"
            ),
        ]

        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [], connectors: dangling, in: context)
        XCTAssertTrue(buffer.allSatisfy { $0 == 0 }, "Empty diagram with dangling connectors must not draw pixels")

        let plainTextNode = LeafspanCanvasNode(
            id: "text-empty",
            pageID: pageID,
            shape: .text,
            title: "",
            x: 80,
            y: 50,
            width: 80,
            height: 40
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [plainTextNode], connectors: [], in: context)
        XCTAssertTrue(buffer.allSatisfy { $0 == 0 }, "Unfilled unstroked empty text node must not draw pixels")

        let strokedTextNode = LeafspanCanvasNode(
            id: "text-stroked",
            pageID: pageID,
            shape: .text,
            title: "Boxed",
            x: 80,
            y: 50,
            width: 100,
            height: 44,
            fillColorHex: "#FFF4CC",
            strokeColorHex: "#2E7D63"
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [strokedTextNode], connectors: dangling, in: context)
        XCTAssertTrue(buffer.contains { $0 != 0 }, "Stroked filled text node must render visible pixels")
    }

    func testCGContextRendererHandlesDuplicateNodeIDsWithoutCrashing() throws {
        let width = 240
        let height = 120
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        let pageID = LeafspanInkPageID(rawValue: "page-dup-ids")
        let first = LeafspanCanvasNode(id: "dup", pageID: pageID, shape: .rectangle, title: "First", x: 60, y: 60, width: 80, height: 44)
        let second = LeafspanCanvasNode(id: "dup", pageID: pageID, shape: .ellipse, title: "Latest", x: 180, y: 60, width: 80, height: 44)
        let target = LeafspanCanvasNode(id: "end", pageID: pageID, shape: .rounded, title: "End", x: 180, y: 95, width: 60, height: 32)
        let conn = LeafspanCanvasConnector(id: "c-dup", pageID: pageID, fromNodeID: "dup", toNodeID: "end", style: .straight)

        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [first, second, target], connectors: [conn], in: context)
        XCTAssertTrue(buffer.contains { $0 != 0 })
    }

    func testDiagramPaletteColorFromHexAndSwatchPreviewColor() {
        XCTAssertNotNil(LeafspanDiagramPalette.color(fromHex: "#1F2937"))
        XCTAssertNotNil(LeafspanDiagramPalette.color(fromHex: "3B82F6"))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: nil))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: ""))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: "not-a-color"))

        let swatch = LeafspanDiagramSwatch(
            id: "test-swatch",
            fillHex: "#DBEAFE",
            strokeHex: "#1D4ED8",
            previewRed: 0.2,
            previewGreen: 0.4,
            previewBlue: 0.8
        )
        XCTAssertEqual(swatch.previewColor, Color(red: 0.2, green: 0.4, blue: 0.8))
    }

    private func makeBitmapContext(width: Int = 220, height: Int = 140) throws -> (CGContext, UnsafeMutablePointer<UInt8>, Int) {
        let bytesPerRow = width * 4
        let byteCount = bytesPerRow * height
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: byteCount)
        buffer.initialize(repeating: 0, count: byteCount)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            buffer.deallocate()
            throw XCTSkip("Unable to create bitmap CGContext")
        }
        return (context, buffer, byteCount)
    }

    func testCGContextRendererRendersAllShapesAndFillStyles() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-all-shapes")
        let fillStyles: [LeafspanCanvasFillStyle] = [.hachure, .crossHatch, .solid]

        for shape in LeafspanCanvasNodeShape.allCases where shape != .text {
            for fillStyle in fillStyles {
                let (context, buffer, byteCount) = try makeBitmapContext()
                defer { buffer.deallocate() }

                let node = LeafspanCanvasNode(
                    id: "node-\(shape.rawValue)-\(fillStyle.rawValue)",
                    pageID: pageID,
                    shape: shape,
                    title: "Hi",
                    x: 110,
                    y: 70,
                    width: 120,
                    height: 60,
                    fillColorHex: fillStyle == .solid ? "#E0F2FE" : nil,
                    strokeColorHex: "#1E293B",
                    fillStyle: fillStyle
                )
                LeafspanSketchCGContextRenderer.drawDiagram(nodes: [node], connectors: [], in: context)
                let pixels = UnsafeBufferPointer(start: buffer, count: byteCount)
                XCTAssertTrue(
                    pixels.contains { $0 != 0 },
                    "Expected rendered pixels for shape=\(shape.rawValue), fillStyle=\(fillStyle.rawValue)"
                )
            }
        }
    }

    func testCGContextRendererConnectorStylesLabelsAndCompactThumbnail() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-connectors")
        let from = LeafspanCanvasNode(id: "from", pageID: pageID, shape: .rectangle, title: "A", x: 50, y: 70, width: 80, height: 40)
        let to = LeafspanCanvasNode(id: "to", pageID: pageID, shape: .rounded, title: "B", x: 170, y: 70, width: 80, height: 40)

        for style in LeafspanCanvasConnectorStyle.allCases {
            let (fullCtx, fullBuf, byteCount) = try makeBitmapContext(width: 240, height: 140)
            defer { fullBuf.deallocate() }
            let conn = LeafspanCanvasConnector(
                id: "conn-\(style.rawValue)",
                pageID: pageID,
                fromNodeID: "from",
                toNodeID: "to",
                label: "Step",
                style: style
            )
            LeafspanSketchCGContextRenderer.drawDiagram(nodes: [from, to], connectors: [conn], in: fullCtx)
            let fullBytes = Array(UnsafeBufferPointer(start: fullBuf, count: byteCount))
            XCTAssertTrue(fullBytes.contains { $0 != 0 }, "Connector style \(style.rawValue) should draw pixels")

            let (noLabelCtx, noLabelBuf, _) = try makeBitmapContext(width: 240, height: 140)
            defer { noLabelBuf.deallocate() }
            let connNoLabel = LeafspanCanvasConnector(
                id: "conn-\(style.rawValue)",
                pageID: pageID,
                fromNodeID: "from",
                toNodeID: "to",
                label: nil,
                style: style
            )
            LeafspanSketchCGContextRenderer.drawDiagram(nodes: [from, to], connectors: [connNoLabel], in: noLabelCtx)
            let noLabelBytes = Array(UnsafeBufferPointer(start: noLabelBuf, count: byteCount))
            XCTAssertNotEqual(fullBytes, noLabelBytes, "Full mode should draw label pill for style \(style.rawValue)")

            let (compactLabeledCtx, compactLabeledBuf, _) = try makeBitmapContext(width: 240, height: 140)
            defer { compactLabeledBuf.deallocate() }
            LeafspanSketchCGContextRenderer.drawDiagram(nodes: [from, to], connectors: [conn], in: compactLabeledCtx, compactThumbnail: true)
            let compactLabeledBytes = Array(UnsafeBufferPointer(start: compactLabeledBuf, count: byteCount))

            let (compactNoLabelCtx, compactNoLabelBuf, _) = try makeBitmapContext(width: 240, height: 140)
            defer { compactNoLabelBuf.deallocate() }
            LeafspanSketchCGContextRenderer.drawDiagram(nodes: [from, to], connectors: [connNoLabel], in: compactNoLabelCtx, compactThumbnail: true)
            let compactNoLabelBytes = Array(UnsafeBufferPointer(start: compactNoLabelBuf, count: byteCount))
            XCTAssertEqual(compactLabeledBytes, compactNoLabelBytes, "Compact thumbnail mode must skip connector labels")
        }
    }

    func testCGContextRendererRespectsScaleAndOriginOffset() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-transform")
        let node = LeafspanCanvasNode(id: "shifted", pageID: pageID, shape: .ellipse, title: "Moved", x: 50, y: 50, width: 80, height: 40)

        let (ctx, buf, byteCount) = try makeBitmapContext(width: 260, height: 180)
        defer { buf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(
            nodes: [node],
            connectors: [],
            in: ctx,
            scale: 1.0,
            originOffset: CGPoint(x: 320, y: 240)
        )
        let pixels = UnsafeBufferPointer(start: buf, count: byteCount)
        XCTAssertTrue(pixels.allSatisfy { $0 == 0 }, "Node translated outside the canvas bounds should not paint pixels")
    }

    func testSketchFontGuardsNonFiniteAndOversizedSizes() {
        let nanFont = LeafspanSketchFont.ctFont(for: .code, size: .nan, bold: false)
        let negInfFont = LeafspanSketchFont.ctFont(for: .code, size: -.infinity, bold: false)
        let minFont = LeafspanSketchFont.ctFont(for: .code, size: 6.0, bold: false)
        XCTAssertEqual(CTFontGetSize(nanFont), 6.0, accuracy: 1e-4)
        XCTAssertEqual(CTFontGetSize(negInfFont), 6.0, accuracy: 1e-4)
        XCTAssertTrue(nanFont === minFont)
        XCTAssertTrue(negInfFont === minFont)

        let posInfFont = LeafspanSketchFont.ctFont(for: .sans, size: .infinity, bold: false)
        let hugeFont = LeafspanSketchFont.ctFont(for: .sans, size: 10_000, bold: false)
        let maxFont = LeafspanSketchFont.ctFont(for: .sans, size: 512.0, bold: false)
        XCTAssertEqual(CTFontGetSize(posInfFont), 512.0, accuracy: 1e-4)
        XCTAssertEqual(CTFontGetSize(hugeFont), 512.0, accuracy: 1e-4)
        XCTAssertTrue(posInfFont === maxFont)
        XCTAssertTrue(hugeFont === maxFont)
    }

    func testMeasureTextHandlesEmptyStringAndCJKText() {
        let font = LeafspanSketchFont.ctFont(for: .sans, size: 14, bold: false)
        let empty = LeafspanSketchFont.measureText("", font: font, maxWidth: 200)
        XCTAssertTrue(empty.width.isFinite && empty.height.isFinite)
        XCTAssertGreaterThanOrEqual(empty.width, 0)
        XCTAssertGreaterThanOrEqual(empty.height, 0)

        let cjk = "叶脉笔记手绘流程图渲染测试文本换行检查"
        let narrow = LeafspanSketchFont.measureText(cjk, font: font, maxWidth: 64)
        let wide = LeafspanSketchFont.measureText(cjk, font: font, maxWidth: 400)
        XCTAssertGreaterThan(narrow.height, wide.height)
        XCTAssertLessThanOrEqual(wide.width, 400)
    }

    func testSketchOutlineAndHachureShapesDeterministicAndEmptyRectSafe() {
        let rect = CGRect(x: 16, y: 20, width: 140, height: 80)
        let o1 = LeafspanSketchOutlineShape(shape: .hexagon, seed: "seed-a", pass: 0).path(in: rect)
        let o2 = LeafspanSketchOutlineShape(shape: .hexagon, seed: "seed-a", pass: 0).path(in: rect)
        XCTAssertEqual(o1.boundingRect, o2.boundingRect)

        let h1 = LeafspanSketchHachureShape(shape: .rectangle, seed: "seed-h", crossHatch: false).path(in: rect)
        let h2 = LeafspanSketchHachureShape(shape: .rectangle, seed: "seed-h", crossHatch: false).path(in: rect)
        XCTAssertEqual(h1.boundingRect, h2.boundingRect)

        let emptyRect = CGRect.zero
        XCTAssertTrue(LeafspanSketchOutlineShape(shape: .rectangle, seed: "seed-a", pass: 0).path(in: emptyRect).isEmpty)
        XCTAssertTrue(LeafspanSketchHachureShape(shape: .rectangle, seed: "seed-h").path(in: emptyRect).isEmpty)
    }

    func testCGContextRendererDuplicateNodeIDsUsesLatestNodeForConnector() throws {
        let width = 300
        let height = 140
        let pageID = LeafspanInkPageID(rawValue: "page-dup-latest")
        let first = LeafspanCanvasNode(id: "dup", pageID: pageID, shape: .rectangle, title: "First", x: 40, y: 40, width: 60, height: 36)
        let latest = LeafspanCanvasNode(id: "dup", pageID: pageID, shape: .rectangle, title: "Latest", x: 250, y: 40, width: 60, height: 36)
        let target = LeafspanCanvasNode(id: "end", pageID: pageID, shape: .rectangle, title: "End", x: 250, y: 110, width: 60, height: 36)
        let conn = LeafspanCanvasConnector(id: "c-latest", pageID: pageID, fromNodeID: "dup", toNodeID: "end", style: .straight)

        let (noConnCtx, noConnBuf, _) = try makeBitmapContext(width: width, height: height)
        defer { noConnBuf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [first, latest, target], connectors: [], in: noConnCtx)

        let (withConnCtx, withConnBuf, _) = try makeBitmapContext(width: width, height: height)
        defer { withConnBuf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [first, latest, target], connectors: [conn], in: withConnCtx)

        var leftMidDiffs = 0
        var rightColumnDiffs = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let differs = (0..<4).contains { withConnBuf[offset + $0] != noConnBuf[offset + $0] }
                if differs {
                    if x >= 90 && x <= 190 {
                        leftMidDiffs += 1
                    } else if x >= 220 && x <= 280 {
                        rightColumnDiffs += 1
                    }
                }
            }
        }
        XCTAssertEqual(leftMidDiffs, 0, "Connector must attach to the latest duplicate node rather than spanning from the first node")
        XCTAssertGreaterThan(rightColumnDiffs, 0, "Connector must render between the latest duplicate node and target")
    }

    func testCGContextRendererTextNodeFillOnlyStrokeOnlyAndStickyDefaults() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-text-sticky")

        let (fillCtx, fillBuf, byteCount) = try makeBitmapContext()
        defer { fillBuf.deallocate() }
        let fillOnlyText = LeafspanCanvasNode(
            id: "text-fill-only",
            pageID: pageID,
            shape: .text,
            title: "",
            x: 110,
            y: 70,
            width: 90,
            height: 44,
            fillColorHex: "#FEF08A",
            strokeColorHex: nil
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [fillOnlyText], connectors: [], in: fillCtx)
        XCTAssertTrue(UnsafeBufferPointer(start: fillBuf, count: byteCount).contains { $0 != 0 })

        let (strokeCtx, strokeBuf, _) = try makeBitmapContext()
        defer { strokeBuf.deallocate() }
        let strokeOnlyText = LeafspanCanvasNode(
            id: "text-stroke-only",
            pageID: pageID,
            shape: .text,
            title: "",
            x: 110,
            y: 70,
            width: 90,
            height: 44,
            fillColorHex: nil,
            strokeColorHex: "#0F766E"
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [strokeOnlyText], connectors: [], in: strokeCtx)
        XCTAssertTrue(UnsafeBufferPointer(start: strokeBuf, count: byteCount).contains { $0 != 0 })

        let (stickyCtx, stickyBuf, _) = try makeBitmapContext()
        defer { stickyBuf.deallocate() }
        let defaultSticky = LeafspanCanvasNode(
            id: "sticky-default",
            pageID: pageID,
            shape: .sticky,
            title: "Note",
            x: 110,
            y: 70,
            width: 100,
            height: 60,
            fillColorHex: nil,
            strokeColorHex: nil
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [defaultSticky], connectors: [], in: stickyCtx)
        XCTAssertTrue(UnsafeBufferPointer(start: stickyBuf, count: byteCount).contains { $0 != 0 })
    }

    func testSketchSwiftUIFontAndMeasureTextGuardNonFiniteInputs() {
        for family in LeafspanCanvasFontFamily.allCases {
            for size in [CGFloat.nan, -.infinity, .infinity, 0, 10_000] {
                _ = LeafspanSketchFont.swiftUIFont(for: family, size: size, bold: false)
                _ = LeafspanSketchFont.swiftUIFont(for: family, size: size, bold: true)
            }
        }

        let font = LeafspanSketchFont.ctFont(for: .sans, size: 14, bold: false)
        let sample = "Leafspan non-finite maxWidth check"
        let nanMeasured = LeafspanSketchFont.measureText(sample, font: font, maxWidth: .nan)
        let negInfMeasured = LeafspanSketchFont.measureText(sample, font: font, maxWidth: -.infinity)
        let minMeasured = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 20)
        XCTAssertEqual(nanMeasured, minMeasured)
        XCTAssertEqual(negInfMeasured, minMeasured)

        let posInfMeasured = LeafspanSketchFont.measureText(sample, font: font, maxWidth: .infinity)
        let maxMeasured = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 10_000)
        XCTAssertEqual(posInfMeasured, maxMeasured)
        XCTAssertTrue(posInfMeasured.width.isFinite && posInfMeasured.height.isFinite)
    }

    func testCGContextRendererSkipsNonFiniteOrNonPositiveTransformsAndNodes() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-nonfinite")
        let validNode = LeafspanCanvasNode(id: "ok", pageID: pageID, shape: .rectangle, title: "OK", x: 110, y: 70, width: 100, height: 50)
        var badNode = LeafspanCanvasNode(id: "bad", pageID: pageID, shape: .rectangle, title: "Bad", x: 110, y: 70, width: 100, height: 50)
        badNode.x = .nan
        var infSizeNode = LeafspanCanvasNode(id: "inf", pageID: pageID, shape: .ellipse, title: "Inf", x: 110, y: 70, width: 100, height: 50)
        infSizeNode.width = .infinity
        let connToBad = LeafspanCanvasConnector(id: "c-bad", pageID: pageID, fromNodeID: "ok", toNodeID: "bad", style: .straight)

        let invalidTransforms: [(CGFloat, CGPoint)] = [
            (0, .zero),
            (-1.5, .zero),
            (.nan, .zero),
            (.infinity, .zero),
            (1.0, CGPoint(x: CGFloat.nan, y: 0)),
            (1.0, CGPoint(x: 0, y: CGFloat.infinity)),
        ]
        for (scale, offset) in invalidTransforms {
            let (ctx, buf, byteCount) = try makeBitmapContext()
            defer { buf.deallocate() }
            LeafspanSketchCGContextRenderer.drawDiagram(
                nodes: [validNode],
                connectors: [],
                in: ctx,
                scale: scale,
                originOffset: offset
            )
            XCTAssertTrue(
                UnsafeBufferPointer(start: buf, count: byteCount).allSatisfy { $0 == 0 },
                "Invalid transform scale=\(scale), offset=\(offset) must skip rendering"
            )
        }

        let (badOnlyCtx, badOnlyBuf, byteCount) = try makeBitmapContext()
        defer { badOnlyBuf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(
            nodes: [badNode, infSizeNode],
            connectors: [connToBad],
            in: badOnlyCtx
        )
        XCTAssertTrue(
            UnsafeBufferPointer(start: badOnlyBuf, count: byteCount).allSatisfy { $0 == 0 },
            "Non-finite nodes and connectors attached to them must be skipped"
        )

        let (validOnlyCtx, validOnlyBuf, _) = try makeBitmapContext()
        defer { validOnlyBuf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [validNode], connectors: [], in: validOnlyCtx)

        let (mixedCtx, mixedBuf, _) = try makeBitmapContext()
        defer { mixedBuf.deallocate() }
        LeafspanSketchCGContextRenderer.drawDiagram(
            nodes: [validNode, badNode, infSizeNode],
            connectors: [connToBad],
            in: mixedCtx
        )
        XCTAssertEqual(
            Array(UnsafeBufferPointer(start: mixedBuf, count: byteCount)),
            Array(UnsafeBufferPointer(start: validOnlyBuf, count: byteCount)),
            "Skipping non-finite nodes/connectors must leave valid nodes rendered identically"
        )
    }
}
