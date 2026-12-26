import Foundation
import XCTest
@testable import LeafspanShared

final class FlowchartTemplatesTests: XCTestCase {
    func testAllMermaidTemplatesProduceFencedMermaidBlocks() {
        for template in LeafspanMermaidTemplate.allCases {
            for chinese in [false, true] {
                let snippet = template.markdownSnippet(chinese: chinese)
                XCTAssertTrue(snippet.hasPrefix("```mermaid\n"), "Missing opening fence for \(template)")
                XCTAssertTrue(snippet.hasSuffix("\n```"), "Missing closing fence for \(template)")
                XCTAssertFalse(template.localizedTitle(chinese: chinese).isEmpty)
            }
        }
    }

    func testCrossDocumentWikilinkFormatsByFileType() {
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Arch.leafnote")),
            "![[Arch.leafnote]]"
        )
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Spec.md")),
            "[[Spec]]"
        )
        XCTAssertEqual(
            LeafspanCrossDocumentLinkBuilder.wikilink(for: URL(fileURLWithPath: "/tmp/Paper.pdf")),
            "[[Paper.pdf]]"
        )
    }

    func testCreateEmbeddedFlowchartPackageCreatesSeededNonCollidingPackages() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-flow-embed-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let first = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "登录流程",
            in: tempDir,
            chinese: true
        )
        let second = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "登录流程",
            in: tempDir,
            chinese: true
        )

        XCTAssertEqual(first.lastPathComponent, "登录流程.leafnote")
        XCTAssertEqual(second.lastPathComponent, "登录流程 2.leafnote")

        let store = LeafspanInkPackageStore(rootURL: first)
        let loadedOptional = try await store.loadDocument()
        let loaded = try XCTUnwrap(loadedOptional)
        XCTAssertEqual(loaded.canvasMode, .infinite)
        XCTAssertEqual(loaded.paperPreset, .infinite)
        XCTAssertEqual(loaded.orientation, .landscape)
        XCTAssertFalse(loaded.nodes.isEmpty)
        XCTAssertFalse(loaded.connectors.isEmpty)
        XCTAssertEqual(loaded.nodes.first?.title, "开始")
        let integrity = try await store.verifyPackageIntegrity()
        XCTAssertTrue(integrity.isComplete)
        XCTAssertTrue(integrity.missingLayerIDs.isEmpty)
    }

    func testCreateEmbeddedFlowchartPackageSanitizesDotAndControlTitles() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-flow-sanitize-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dotTitle = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: "..",
            in: tempDir,
            chinese: false
        )
        XCTAssertEqual(dotTitle.lastPathComponent, "Flowchart.leafnote")

        let hiddenTitle = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
            baseTitle: ".secret\\flow\nline",
            in: tempDir,
            chinese: false
        )
        XCTAssertEqual(hiddenTitle.lastPathComponent, "secret-flow line.leafnote")
        XCTAssertFalse(hiddenTitle.lastPathComponent.hasPrefix("."))
    }
}
