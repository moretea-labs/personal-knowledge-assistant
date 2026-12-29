import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadMindMapSessionTests: XCTestCase {
    func testCreateMindMapIgnoresBlankTitleAndCreatesRootNodeForValidTitle() {
        let session = IPadMindMapSession(dragSessionID: "test-session")
        var commits: [LeafspanMindMapEditTransaction] = []

        session.createMindMap(title: "   \n ", markdown: "") { commits.append($0) }
        XCTAssertTrue(commits.isEmpty)

        session.createMindMap(title: "  Project Plan  ", markdown: "") { commits.append($0) }
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(commits[0].afterSource, "# Project Plan\n")
        XCTAssertEqual(session.nodes.first?.title, "Project Plan")
        XCTAssertEqual(session.selectedID, session.nodes.first?.id)
    }

    func testSearchFocusExpandsCollapsedAncestorAndPreservesViewportAgainstAutoFit() throws {
        let markdown = """
        # Root
        ## Collapsed Branch
        - Hidden Target
        ## Sibling Branch
        - Other Item
        """
        let session = IPadMindMapSession(dragSessionID: "test-session")
        let projected = LeafspanMindMapProjection.nodes(in: markdown)
        session.applyProjection(
            projected,
            markdown: markdown,
            requestedSelectionID: nil,
            clearSelectionRequest: {}
        )

        let branchNode = try XCTUnwrap(session.nodes.first { $0.title == "Collapsed Branch" })
        let targetNode = try XCTUnwrap(session.nodes.first { $0.title == "Hidden Target" })

        session.toggleCollapse(branchNode.id)
        XCTAssertTrue(session.collapsed.contains(branchNode.id))
        XCTAssertFalse(session.layout.placements.contains { $0.id == targetNode.id })

        let viewport = CGSize(width: 900, height: 640)
        session.fitIfNeeded(viewport: viewport)
        XCTAssertTrue(session.didFitCurrentLayout)

        session.searchQuery = "Hidden Target"
        session.applySearchQueryChange("Hidden Target")

        XCTAssertFalse(session.collapsed.contains(branchNode.id))
        XCTAssertEqual(session.selectedID, targetNode.id)
        XCTAssertEqual(session.activeSearchMatchIndex, 0)
        XCTAssertTrue(session.didFitCurrentLayout)
        XCTAssertTrue(session.layout.placements.contains { $0.id == targetNode.id })

        let focusedZoom = session.zoom
        let focusedOffset = session.viewportOffset

        // Layout change observer runs fitIfNeeded; it must NOT overwrite focused zoom/offset.
        session.fitIfNeeded(viewport: viewport)
        XCTAssertEqual(session.zoom, focusedZoom, accuracy: 0.0001)
        XCTAssertEqual(session.viewportOffset.width, focusedOffset.width, accuracy: 0.0001)
        XCTAssertEqual(session.viewportOffset.height, focusedOffset.height, accuracy: 0.0001)
    }

    func testSearchMatchIndexReconcilesWhenMatchingNodeIsDeleted() throws {
        let initial = """
        # Root
        - Match Alpha
        - Match Beta
        """
        let session = IPadMindMapSession(dragSessionID: "test-session")
        session.applyProjection(
            LeafspanMindMapProjection.nodes(in: initial),
            markdown: initial,
            requestedSelectionID: nil,
            clearSelectionRequest: {}
        )

        session.searchQuery = "Match"
        session.applySearchQueryChange("Match")
        session.stepSearchMatch(forward: true)
        XCTAssertEqual(session.activeSearchMatchIndex, 1)

        let beta = try XCTUnwrap(session.nodes.first { $0.title == "Match Beta" })
        session.selectNode(beta.id, markdown: initial)

        var updatedMarkdown = initial
        session.deleteSelectedLeaf(markdown: updatedMarkdown) { tx in
            updatedMarkdown = tx.afterSource
        }

        // Only "Match Alpha" remains -> activeSearchMatchIndex must clamp to 0 instead of 1.
        XCTAssertEqual(session.searchSummary().matches.count, 1)
        XCTAssertEqual(session.activeSearchMatchIndex, 0)
    }

    func testExternalBlockquoteDropExpandsTargetAndAppendsChildNode() throws {
        let markdown = """
        # Root
        ## Citations
        - Existing Note
        """
        let session = IPadMindMapSession(dragSessionID: "test-session")
        session.applyProjection(
            LeafspanMindMapProjection.nodes(in: markdown),
            markdown: markdown,
            requestedSelectionID: nil,
            clearSelectionRequest: {}
        )

        let citations = try XCTUnwrap(session.nodes.first { $0.title == "Citations" })
        session.toggleCollapse(citations.id)
        XCTAssertTrue(session.collapsed.contains(citations.id))

        var committedSource: String?
        let handled = session.handleNodeDrop(
            ["> First quoted line\n> Second quoted line"],
            onto: citations.id,
            locationY: 27,
            targetHeight: 54,
            markdown: markdown
        ) { tx in
            committedSource = tx.afterSource
        }

        XCTAssertTrue(handled)
        XCTAssertFalse(session.collapsed.contains(citations.id))
        let result = try XCTUnwrap(committedSource)
        XCTAssertTrue(result.contains("First quoted line Second quoted line"))
        let addedNode = session.nodes.first { $0.id == session.selectedID }
        XCTAssertEqual(addedNode?.title, "First quoted line Second quoted line")
    }

    func testProjectedLinksPopulatePresentationsPreserveDestinationOnRenameAndSizeByCleanTitle() throws {
        let markdown = """
        # Paper Map
        - [Abstract](Very%20Long%20Directory%20Name/Sample%20Paper.pdf#page=2&leafspan=test)
        - Bell inequality ([p. 1](Sample%20Paper.pdf#page=1))
        """
        let session = IPadMindMapSession(dragSessionID: "test-session")
        session.applyProjection(
            LeafspanMindMapProjection.nodes(in: markdown),
            markdown: markdown,
            requestedSelectionID: nil,
            clearSelectionRequest: {}
        )

        let abstractNode = try XCTUnwrap(session.nodes.first { $0.title.contains("Abstract") })
        let abstractPresentation = session.presentation(for: abstractNode)
        XCTAssertEqual(abstractPresentation.title, "Abstract")
        XCTAssertEqual(abstractPresentation.links.count, 1)
        XCTAssertEqual(abstractPresentation.links.first?.url?.fragment, "page=2&leafspan=test")

        let compactPlacement = try XCTUnwrap(session.layout.placements.first { $0.id == abstractNode.id })
        XCTAssertLessThan(compactPlacement.size.height, 80)

        session.selectNode(abstractNode.id, markdown: markdown)
        XCTAssertEqual(session.selectedNodeRenameSeed(), "Abstract")

        var updatedMarkdown = markdown
        session.renameSelectedNode(to: "Executive Summary", markdown: updatedMarkdown) { tx in
            updatedMarkdown = tx.afterSource
        }
        XCTAssertTrue(
            updatedMarkdown.contains("[Executive Summary](Very%20Long%20Directory%20Name/Sample%20Paper.pdf#page=2&leafspan=test)"),
            "Renaming a projected link node must preserve its PDF page/anchor destination"
        )
        let renamedNode = try XCTUnwrap(session.nodes.first { $0.id == abstractNode.id })
        XCTAssertEqual(session.presentation(for: renamedNode).title, "Executive Summary")
    }
}
