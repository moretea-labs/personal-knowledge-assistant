import Foundation
import XCTest
@testable import LeafspanShared

#if canImport(Darwin)
import Darwin
#endif

final class DL15ScaleBaselineTests: XCTestCase {
    private struct ResourceSnapshot {
        let peakRSSBytes: UInt64
        let cpuUserMs: Double
        let cpuSysMs: Double
    }

    private func sampleResources() -> ResourceSnapshot {
        #if canImport(Darwin)
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            let userMs = Double(usage.ru_utime.tv_sec) * 1_000.0 + Double(usage.ru_utime.tv_usec) / 1_000.0
            let sysMs = Double(usage.ru_stime.tv_sec) * 1_000.0 + Double(usage.ru_stime.tv_usec) / 1_000.0
            return ResourceSnapshot(
                peakRSSBytes: UInt64(max(0, usage.ru_maxrss)),
                cpuUserMs: userMs,
                cpuSysMs: sysMs
            )
        }
        #endif
        return ResourceSnapshot(peakRSSBytes: 0, cpuUserMs: 0, cpuSysMs: 0)
    }

    private func percentile(_ sorted: [Double], _ p: Int) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let rank = max(1, min(sorted.count, (sorted.count * p + 99) / 100))
        return sorted[rank - 1]
    }

    func testDL15LongMarkdownAndMindMapBaseline() throws {
        let startRes = sampleResources()

        // 1. Long Markdown (~500 KB, 10,000 lines)
        var longLines: [String] = []
        longLines.reserveCapacity(10_000)
        for i in 0..<2_000 {
            longLines.append("## Section \(i)")
            longLines.append("Paragraph \(i) with [[Target_\(i % 50)]] and #tag\(i % 10) for long-document classification.")
            longLines.append("- Bullet item A in section \(i)")
            longLines.append("```swift")
            longLines.append("let value\(i) = \(i)")
            longLines.append("```")
        }
        let longMarkdown = longLines.joined(separator: "\n")
        let (flags, classifyMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: longMarkdown)
        }
        XCTAssertEqual(flags.count, longLines.count)

        // 2. Large Mind Map (2,000 nodes)
        var mapLines: [String] = ["# Root Knowledge Map"]
        mapLines.reserveCapacity(2_001)
        for i in 1...2_000 {
            let indent = i % 5 == 0 ? "## " : (i % 2 == 0 ? "  - " : "- ")
            mapLines.append("\(indent)Node \(i): 导图节点 \(i)")
        }
        let mapSource = mapLines.joined(separator: "\n")
        let (nodes, projectMs) = LeafspanPerfSignpost.measure(.diagramLayout) {
            LeafspanMindMapProjection.nodes(in: mapSource)
        }
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: mapSource)
        let (editResult, editCachedMs) = LeafspanPerfSignpost.measure(.diagramLayout) {
            LeafspanMindMapEditing.addChildWithOutcome(
                in: mapSource,
                parentID: 1,
                cachedNodes: nodes,
                cachedLineStartOffsets: offsets
            )
        }
        XCTAssertGreaterThanOrEqual(nodes.count, 2_000)
        XCTAssertNotNil(editResult)

        let endRes = sampleResources()
        print(
            "[DL15-Swift] metric=long_markdown_500kb_classify ms=\(String(format: "%.2f", classifyMs)) "
                + "lines=\(longLines.count) bytes=\(longMarkdown.utf8.count)"
        )
        print(
            "[DL15-Swift] metric=large_mindmap_2000_nodes project_ms=\(String(format: "%.2f", projectMs)) "
                + "cached_add_child_ms=\(String(format: "%.2f", editCachedMs)) nodes=\(nodes.count) "
                + "rss_bytes=\(endRes.peakRSSBytes) cpu_user_ms=\(String(format: "%.2f", endRes.cpuUserMs - startRes.cpuUserMs))"
        )
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_markdown_500kb_classify", milliseconds: classifyMs, budgetMilliseconds: 500.0))
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_mindmap_2000_project", milliseconds: projectMs, budgetMilliseconds: 150.0))
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_mindmap_2000_add_child", milliseconds: editCachedMs, budgetMilliseconds: 400.0))
    }

    func testDL15LargePDFExtractionAndIncrementalBacklinksBaseline() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl15-swift-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Large PDF (200 pages synthetic native text)
        let pdfURL = root.appendingPathComponent("large_200p.pdf")
        try Data("%PDF-1.4 synthetic".utf8).write(to: pdfURL)
        let pages = (1...200).map { p in
            "Page \(p): Leafspan PDF extraction baseline with 中文索引关键词 and storage metrics."
        }
        let (pdfResult, pdfMs) = LeafspanPerfSignpost.measure(.pdfPersist) {
            LeafspanPDFContentExtractor.extract(
                from: pdfURL,
                workspaceRoot: root,
                policy: LeafspanPDFContentScopePolicy(
                    enabled: true,
                    indexNativeText: true,
                    ocrEnabled: false,
                    maxPagesPerDocument: 200,
                    ocrMaxPagesPerDocument: 0,
                    ocrMinimumNativeCharsPerPage: 10
                ),
                nativePageProvider: { _, _ in (200, pages) }
            )
        }
        XCTAssertEqual(pdfResult.nativePagesExtracted, 200)

        // 2. 1,000-file workspace incremental backlinks + search cold/warm
        var docs: [LeafspanDocument] = []
        var filePairs: [(url: URL, stamp: LeafspanFileStamp)] = []
        docs.reserveCapacity(1_000)
        filePairs.reserveCapacity(1_000)

        for i in 0..<1_000 {
            let fileURL = root.appendingPathComponent("note_\(i).md")
            let body = "# Note \(i)\nReference [[note_\((i + 1) % 1000)]] and [[note_0]] 数据库索引优化。"
            try body.write(to: fileURL, atomically: true, encoding: .utf8)
            docs.append(LeafspanDocument(url: fileURL, kind: .markdown))
            filePairs.append((
                url: fileURL,
                stamp: LeafspanFileStamp(modifiedTimeInterval: 1_700_000_000, fileSize: Int64(body.utf8.count))
            ))
        }

        let backlinks = LeafspanIncrementalBacklinkIndex()
        let (reconcileCold, coldBacklinkMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            backlinks.reconcile(files: filePairs)
        }
        let (reconcileWarm, warmBacklinkMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            backlinks.reconcile(files: filePairs)
        }
        XCTAssertEqual(reconcileCold.parsedCount, 1_000)
        XCTAssertEqual(reconcileWarm.skippedUnchangedCount, 1_000)

        let entries = LeafspanSearchEntry.entries(from: docs)
        var searchSamples: [Double] = []
        let (_, coldSearchMs) = LeafspanPerfSignpost.measure(.searchQuery) {
            _ = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "数据库索引优化")
        }
        for _ in 0..<10 {
            let (_, dt) = LeafspanPerfSignpost.measure(.searchQuery) {
                _ = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "数据库索引优化")
            }
            searchSamples.append(dt)
        }
        searchSamples.sort()
        let endRes = sampleResources()
        print(
            "[DL15-Swift] metric=large_pdf_200p_extract ms=\(String(format: "%.2f", pdfMs)) "
                + "pages=\(pdfResult.nativePagesExtracted) chars=\(pdfResult.text?.count ?? 0)"
        )
        print(
            "[DL15-Swift] metric=backlinks_1k cold_ms=\(String(format: "%.2f", coldBacklinkMs)) "
                + "warm_unchanged_ms=\(String(format: "%.2f", warmBacklinkMs)) "
                + "search_cold_ms=\(String(format: "%.2f", coldSearchMs)) "
                + "search_warm_p50_ms=\(String(format: "%.2f", percentile(searchSamples, 50))) "
                + "search_warm_p95_ms=\(String(format: "%.2f", percentile(searchSamples, 95))) "
                + "rss_bytes=\(endRes.peakRSSBytes)"
        )
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_pdf_200p_extract", milliseconds: pdfMs, budgetMilliseconds: 50.0))
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_backlinks_1k_cold", milliseconds: coldBacklinkMs, budgetMilliseconds: 500.0))
        print(LeafspanPerfSignpost.formatMetricLine(metric: "shared_backlinks_1k_warm", milliseconds: warmBacklinkMs, budgetMilliseconds: 150.0))
    }
}
