import Foundation
import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPerformanceTests: XCTestCase {
    private var tempWorkspace: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadPerf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempWorkspace {
            try? FileManager.default.removeItem(at: tempWorkspace)
        }
        try await super.tearDown()
    }

    func testLargeWorkspaceScanPerformanceBudget() async throws {
        let docCount = 300
        for idx in 0..<docCount {
            let folder = tempWorkspace.appendingPathComponent("Folder_\(idx % 10)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fileURL = folder.appendingPathComponent("Note_\(idx).md")
            try "# Note \(idx)\n\nBody text for performance scan verification #tag\(idx % 5)."
                .write(to: fileURL, atomically: true, encoding: .utf8)
        }

        let coordinator = IPadWorkspaceCoordinator()
        let (_, elapsedMs) = await LeafspanPerfSignpost.measureAsync(.workspaceScan) {
            coordinator.openWorkspaceForUITest(tempWorkspace)
            for _ in 0..<200 {
                if !coordinator.isLoadingWorkspace && !coordinator.documents.isEmpty {
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        let budgetMs = 1_500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_workspace_scan_300_docs",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertFalse(coordinator.documents.isEmpty, "Workspace scan should populate documents")
        XCTAssertLessThan(elapsedMs, budgetMs, "300-doc workspace scan exceeded \(budgetMs) ms budget")
    }

    func testComplexSketchDiagramRenderPerformanceBudget() throws {
        let pageID = LeafspanInkPageID(rawValue: "perf-page-1")
        var nodes: [LeafspanCanvasNode] = []
        var connectors: [LeafspanCanvasConnector] = []

        for idx in 0..<40 {
            let col = idx % 4
            let row = idx / 4
            let node = LeafspanCanvasNode(
                id: "n-\(idx)",
                pageID: pageID,
                shape: idx % 3 == 0 ? .diamond : (idx % 2 == 0 ? .rounded : .rectangle),
                title: "Step \(idx)",
                x: Double(120 + col * 190),
                y: Double(90 + row * 105),
                width: 150,
                height: 54
            )
            nodes.append(node)
            if idx > 0 {
                connectors.append(
                    LeafspanCanvasConnector(
                        id: "c-\(idx)",
                        pageID: pageID,
                        fromNodeID: "n-\(idx - 1)",
                        toNodeID: "n-\(idx)",
                        label: idx % 4 == 0 ? "next" : nil
                    )
                )
            }
        }

        let (pngData, elapsedMs) = LeafspanPerfSignpost.measure(.diagramRender) { () -> Data? in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 960, height: 1200)).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 960, height: 1200))
                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: nodes,
                    connectors: connectors,
                    in: ctx.cgContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
            }
            return image.pngData()
        }

        let budgetMs = 500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_sketch_render_40_nodes",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertGreaterThan(try XCTUnwrap(pngData).count, 1_000)
        XCTAssertLessThan(elapsedMs, budgetMs, "40-node Excalidraw diagram render exceeded \(budgetMs) ms budget")
    }

    func testMultiPagePDFAnnotationRoundTripPerformanceBudget() throws {
        let pdfURL = tempWorkspace.appendingPathComponent("PerfPaper.pdf")
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pageBounds).pdfData { ctx in
            for pageIdx in 1...10 {
                ctx.beginPage()
                ("Leafspan Performance Benchmark Page \(pageIdx)" as NSString).draw(
                    at: CGPoint(x: 64, y: 96),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
                )
            }
        }
        try pdfData.write(to: pdfURL, options: .atomic)

        let (reopenedPageCount, elapsedMs) = try LeafspanPerfSignpost.measure(.pdfPersist) { () -> Int in
            let doc = try XCTUnwrap(PDFDocument(url: pdfURL))
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let hl = PDFAnnotation(bounds: CGRect(x: 64, y: 660, width: 220, height: 22), forType: .highlight, withProperties: nil)
                hl.color = UIColor.systemYellow.withAlphaComponent(0.45)
                hl.contents = "Highlight p\(i + 1)"
                page.addAnnotation(hl)
            }
            XCTAssertTrue(doc.write(to: pdfURL))
            let reopened = try XCTUnwrap(PDFDocument(url: pdfURL))
            return reopened.pageCount
        }

        let budgetMs = 1_500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_pdf_roundtrip_10_pages",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertEqual(reopenedPageCount, 10)
        XCTAssertLessThan(elapsedMs, budgetMs, "10-page PDF annotation round-trip exceeded \(budgetMs) ms budget")
    }
}
