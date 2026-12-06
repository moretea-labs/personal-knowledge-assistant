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

    func testWorkspacePathUtilitiesRenameAndCascadeRebasing() {
        let root = URL(fileURLWithPath: "/tmp/Workspace", isDirectory: true)
        let oldFolder = root.appendingPathComponent("Projects", isDirectory: true)
        let renamedFolder = root.appendingPathComponent("Archive/Projects", isDirectory: true)
        let childNote = oldFolder.appendingPathComponent("Sub/Spec.md")

        XCTAssertTrue(LeafspanWorkspacePathUtilities.isContained(childNote, in: root))
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isDescendant(childNote, ofFolder: oldFolder))
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isDescendant(oldFolder, ofFolder: oldFolder))

        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.relativeLocator(for: childNote, in: root),
            "Projects/Sub/Spec.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedURL(for: childNote, oldRoot: oldFolder, newRoot: renamedFolder)?.path,
            "/tmp/Workspace/Archive/Projects/Sub/Spec.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedURL(for: childNote, oldRoot: oldFolder, newRoot: nil)
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.rebasedLocator("Projects/Sub/Spec.md", oldLocator: "Projects", newLocator: "Archive"),
            "Archive/Sub/Spec.md"
        )
        XCTAssertNil(
            LeafspanWorkspacePathUtilities.rebasedLocator("Projects/Sub/Spec.md", oldLocator: "Projects", newLocator: nil)
        )

        // Preserves dots inside stem during rename
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("v1.2 Release Notes", originalFilename: "Draft.md", isFolder: false),
            "v1.2 Release Notes.md"
        )
        XCTAssertEqual(
            LeafspanWorkspacePathUtilities.sanitizedRenameFilename("v1.2.0", originalFilename: "Folder", isFolder: true),
            "v1.2.0"
        )
    }

    func testBacklinkScannerMatchesWikiAndRelativeLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-backlink-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let targetURL = root.appendingPathComponent("System Design.md")
        let citingWikiURL = root.appendingPathComponent("Index.md")
        let citingEncodedURL = root.appendingPathComponent("Reading List.md")
        let unrelatedURL = root.appendingPathComponent("Random.md")

        try Data("# System Design".utf8).write(to: targetURL)
        try Data("See [[System Design#Overview]] for details.".utf8).write(to: citingWikiURL)
        try Data("Read [doc](System%20Design.md) today.".utf8).write(to: citingEncodedURL)
        try Data("Nothing related here.".utf8).write(to: unrelatedURL)

        let targetDoc = LeafspanDocument(url: targetURL, kind: .markdown)
        let candidates = [
            targetDoc,
            LeafspanDocument(url: citingWikiURL, kind: .markdown),
            LeafspanDocument(url: citingEncodedURL, kind: .markdown),
            LeafspanDocument(url: unrelatedURL, kind: .markdown),
        ]
        let hits = await LeafspanBacklinkScanner.scan(target: targetDoc, candidates: candidates)
        let hitPaths = Set(hits.map(\.url.lastPathComponent))
        XCTAssertEqual(hitPaths, ["Index.md", "Reading List.md"])
    }
}
