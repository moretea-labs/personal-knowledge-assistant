import Foundation
import LeafspanShared
import XCTest

final class CoreDomainTests: XCTestCase {
    func testMarkdownParserIgnoresHeadingsInsideCodeFences() {
        let md = """
        # Real Title

        ```markdown
        # Not A Heading
        ## Also Not A Heading
        ```

        ## Real Section
        ### Real Subsection
        """

        let presentation = LeafspanMarkdownParser.presentation(in: md)
        XCTAssertEqual(presentation.documentTitle, "Real Title")
        XCTAssertEqual(presentation.headings.map(\.title), ["Real Title", "Real Section", "Real Subsection"])
        XCTAssertEqual(presentation.headings.map(\.level), [1, 2, 3])
    }

    func testMindMapCreateAndStructuralEditing() {
        let initial = LeafspanMindMapEditing.createMap(title: "Product Plan")
        let nodes = LeafspanMindMapProjection.nodes(in: initial)
        XCTAssertFalse(nodes.isEmpty)
        XCTAssertEqual(nodes.first?.title, "Product Plan")

        guard let rootID = nodes.first?.id,
              let updated = LeafspanMindMapEditing.addChild(in: initial, parentID: rootID, title: "iPad UI") else {
            return XCTFail("Expected addChild to succeed")
        }
        let afterNodes = LeafspanMindMapProjection.nodes(in: updated)
        XCTAssertTrue(afterNodes.contains(where: { $0.title == "iPad UI" }))
    }

    func testPDFPageReferenceFormattingAndReverseParsing() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-ref-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Books/Design.pdf")
        try FileManager.default.createDirectory(at: pdfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("%PDF-1.4".utf8).write(to: pdfURL)

        let reference = LeafspanPDFPageReference.markdown(for: pdfURL, page: 14, root: root)
        XCTAssertNotNil(reference)
        XCTAssertTrue(reference?.contains("#page=14") == true)

        let targetURL = URL(string: "Books/Design.pdf#page=14")!
        XCTAssertEqual(LeafspanPDFPageReference.page(from: targetURL), 14)
    }

    func testWorkspaceSearchMatchesFilenameAndBody() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let noteA = root.appendingPathComponent("Architecture.md")
        let noteB = root.appendingPathComponent("Journal.md")
        try Data("# Architecture\nPencilKit ink package persistence.".utf8).write(to: noteA)
        try Data("# Journal\nQuiet editorial studio.".utf8).write(to: noteB)

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        let entries = LeafspanSearchEntry.entries(from: docs)
        let result = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "PencilKit")

        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.hits.first?.title, "Architecture")
    }

    func testAdaptiveLayoutBreakpoints() {
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 500).paneClass, .compact)
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 820).paneClass, .balanced)
        XCTAssertEqual(LeafspanAdaptiveLayout.resolve(width: 1180).paneClass, .expanded)
        XCTAssertTrue(LeafspanAdaptiveLayout.resolve(width: 1366).supportsInspectorBesideContent)
    }
}
