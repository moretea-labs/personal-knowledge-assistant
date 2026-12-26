import AppKit
import SwiftUI
import XCTest

@testable import PKSNotes

@MainActor
final class MindMapViewportNodeSnapshotTests: XCTestCase {
    func testOverviewNodeGlyphRasterizesAtFullMapZoom() throws {
        let root = MindMapPlacement(
            node: MindMapNode(id: 0, depth: 0, title: "Root"),
            parentID: nil,
            center: CGPoint(x: 5_000, y: 5_000),
            size: CGSize(width: 210, height: 60)
        )
        let viewport = CGSize(width: 800, height: 600)
        let mapSize = CGSize(width: 10_000, height: 10_000)
        let zoom: CGFloat = 0.0095
        let offset = MindMapViewportGeometry.centeredOffset(
            for: root.center, mapSize: mapSize, zoom: zoom
        )
        let snapshot = MindMapViewportNodeSnapshot(
            size: viewport,
            placements: [root],
            branchByID: [root.id: 0],
            style: .classic,
            colorScheme: .light,
            mapSize: mapSize,
            viewportOffset: offset,
            zoom: zoom,
            selectedID: nil,
            totalNodeCount: 1,
            accessibilityLabel: "Mind Map overview",
            accessibilityValue: "1 node",
            accessibilityHint: "Tap a node to zoom in.",
            onActivate: {},
            layoutVersion: 1
        )
        let renderer = ImageRenderer(
            content: snapshot.background(Color.white).environment(\.colorScheme, .light)
        )
        renderer.scale = 1
        renderer.isOpaque = true
        renderer.proposedSize = ProposedViewSize(width: viewport.width, height: viewport.height)
        let image = try XCTUnwrap(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let center = MindMapViewportConnectorSnapshot.mapToScreen(
            root.center,
            mapSize: mapSize,
            viewportSize: viewport,
            offset: offset,
            zoom: zoom
        )
        let pixel = try XCTUnwrap(
            bitmap.colorAt(x: Int(center.x.rounded()), y: Int(center.y.rounded()))?
                .usingColorSpace(.deviceRGB)
        )

        XCTAssertLessThan(
            pixel.redComponent, 0.98,
            "A node glyph must remain visible when the complete map is fitted to the viewport."
        )
    }

    func testOverviewNodeSnapshotKeepsItsBackingSurfaceViewportSized() {
        let viewport = CGSize(width: 800, height: 600)
        let mapSize = CGSize(width: 2_686, height: 1_000_000)
        let snapshot = MindMapViewportNodeSnapshot(
            size: viewport,
            placements: [],
            branchByID: [:],
            style: .classic,
            colorScheme: .light,
            mapSize: mapSize,
            viewportOffset: .zero,
            zoom: 0.001,
            selectedID: nil,
            totalNodeCount: 3_073,
            accessibilityLabel: "Mind Map overview",
            accessibilityValue: "3073 nodes",
            accessibilityHint: "Tap a node to zoom in.",
            onActivate: {},
            layoutVersion: 1
        )

        XCTAssertGreaterThan(mapSize.height, viewport.height * 1_000)
        XCTAssertEqual(snapshot.size, viewport)
        XCTAssertEqual(snapshot.size.width * snapshot.size.height, 480_000)
    }

    func testOverviewFormattingStripsRawMarkdownLinksCodeAndTaskMarkers() {
        let linked = MindMapOverviewFormatting.displayTitle(
            for: "[Batch 6 What's New](https://example.com/batch6)"
        )
        XCTAssertEqual(String(linked.characters), "Batch 6 What's New")

        let codeAndBold = MindMapOverviewFormatting.displayTitle(
            for: "`start(Job)`：**完整启动**"
        )
        XCTAssertEqual(String(codeAndBold.characters), "start(Job)：完整启动")

        let task = MindMapOverviewFormatting.displayTitle(
            for: "[x] Verify `JobOperator` recovery"
        )
        XCTAssertEqual(String(task.characters), "Verify JobOperator recovery")
    }

    func testScreenRectGuardsNonFiniteAndNonPositiveGeometry() {
        let validPlacement = MindMapPlacement(
            node: MindMapNode(id: 0, depth: 0, title: "Root"),
            parentID: nil,
            center: CGPoint(x: 500, y: 300),
            size: CGSize(width: 200, height: 60)
        )
        let mapSize = CGSize(width: 1_000, height: 600)
        let viewport = CGSize(width: 800, height: 600)

        let valid = MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: 1
        )
        XCTAssertNotNil(valid)
        XCTAssertEqual(valid?.midX ?? .nan, 400, accuracy: 0.001)
        XCTAssertEqual(valid?.midY ?? .nan, 300, accuracy: 0.001)

        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: 0
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: -1
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: .nan
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: .infinity
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: mapSize, viewportSize: CGSize(width: 0, height: 600), offset: .zero, zoom: 1
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: CGSize(width: -1, height: 600), viewportSize: viewport, offset: .zero, zoom: 1
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: CGSize(width: 1_000, height: -1), viewportSize: viewport, offset: .zero, zoom: 1
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement, mapSize: CGSize(width: CGFloat.nan, height: 600), viewportSize: viewport, offset: .zero, zoom: 1
        ))
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: validPlacement,
            mapSize: mapSize,
            viewportSize: viewport,
            offset: CGSize(width: CGFloat.nan, height: 0),
            zoom: 1
        ))

        let nanPlacement = MindMapPlacement(
            node: MindMapNode(id: 1, depth: 1, title: "NaN"),
            parentID: 0,
            center: CGPoint(x: CGFloat.nan, y: 100),
            size: CGSize(width: 100, height: 40)
        )
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: nanPlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: 1
        ))

        let negativeSizePlacement = MindMapPlacement(
            node: MindMapNode(id: 2, depth: 1, title: "Negative"),
            parentID: 0,
            center: CGPoint(x: 100, y: 100),
            size: CGSize(width: -50, height: 40)
        )
        XCTAssertNil(MindMapViewportNodeSnapshot.screenRect(
            for: negativeSizePlacement, mapSize: mapSize, viewportSize: viewport, offset: .zero, zoom: 1
        ))
    }

    func testBundledSpinesSkipNonFiniteChildGeometry() {
        let parent = MindMapPlacement(
            node: MindMapNode(id: 0, depth: 1, title: "Branch"),
            parentID: nil,
            center: CGPoint(x: 100, y: 500),
            size: CGSize(width: 100, height: 40)
        )
        let children: [MindMapPlacement] = (1...12).map { index in
            MindMapPlacement(
                node: MindMapNode(id: index, depth: 2, title: "Child \(index)"),
                parentID: 0,
                center: CGPoint(x: index == 12 ? .nan : 400, y: CGFloat(index) * 80),
                size: CGSize(width: 120, height: 40)
            )
        }
        let snapshot = MindMapLayoutSnapshot(
            placements: [parent] + children,
            size: CGSize(width: 1_000, height: 1_200),
            style: .classic
        )
        // Bundled spine must be skipped so the NaN child does not poison sibling trunks,
        // while keeping unbundled connectors fail-open for the spatial index contract.
        XCTAssertEqual(snapshot.connectors.count, 12)
        let finiteConnectors = snapshot.connectors.filter {
            $0.start.x.isFinite && $0.start.y.isFinite
                && $0.end.x.isFinite && $0.end.y.isFinite
                && $0.control1.x.isFinite && $0.control1.y.isFinite
                && $0.control2.x.isFinite && $0.control2.y.isFinite
        }
        XCTAssertEqual(finiteConnectors.count, 11)
    }
}
