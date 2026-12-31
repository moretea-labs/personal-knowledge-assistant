import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentLinkGraphBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentLinkGraphBoundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @discardableResult
    private func writeFile(_ relPath: String, content: String, in root: URL? = nil) throws -> URL {
        let base = root ?? tempDir!
        let url = base.appendingPathComponent(relPath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: url)
        return url
    }

    private func makeIndex(_ docs: [(String, String)]) -> LeafspanWorkspaceIndex {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: tempDir.path)
        for (i, (relPath, content)) in docs.enumerated() {
            let fp = LeafspanDocumentFingerprint(fileSize: Int64(content.utf8.count), modifiedAt: TimeInterval(1000 + i))
            index.upsertMarkdownIfChanged(relativePath: relPath, fingerprint: fp) { content }
        }
        return index
    }

    // MARK: - Graph Builder Boundary Cases

    func testBuildMissingCenterReturnsEmptyGraph() {
        let index = makeIndex([("a.md", "# A\n")])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "does-not-exist.md"
        )
        XCTAssertTrue(graph.nodes.isEmpty)
        XCTAssertTrue(graph.edges.isEmpty)
        XCTAssertTrue(graph.brokenLinks.isEmpty)
        XCTAssertTrue(graph.ambiguousLinks.isEmpty)
        XCTAssertTrue(graph.isEmpty)
        XCTAssertNil(graph.centerNode)
        XCTAssertEqual(graph.centerRelativePath, "does-not-exist.md")
    }

    func testBuildClampsMaxNodesToMinimumTwo() {
        let index = makeIndex([
            ("center.md", "# Center\n[[b]] [[c]] [[d]]\n"),
            ("b.md", "# B\n"),
            ("c.md", "# C\n"),
            ("d.md", "# D\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "center.md",
            maxNodes: 0
        )
        XCTAssertEqual(graph.nodes.count, 2)
        XCTAssertEqual(graph.centerNode?.relativePath, "center.md")
        XCTAssertEqual(graph.centerNode?.hopDistance, 0)
        XCTAssertEqual(graph.centerNode?.normalizedPosition, CGPoint(x: 0.5, y: 0.5))
    }

    func testBuildDeepExpansionRequiresConnectedBridge() {
        let index = makeIndex([
            ("a.md", "# A\n[[b]]\n"),
            ("b.md", "# B\n[[c]]\n"),
            ("c.md", "# C\n[[d]]\n"),
            ("d.md", "# D\n")
        ])

        // Expanding c.md without expanding b.md must not reveal d.md.
        let disconnected = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "a.md",
            expandedPaths: ["c.md"]
        )
        XCTAssertEqual(Set(disconnected.nodes.map(\.relativePath)), ["a.md", "b.md"])
        let bNode = disconnected.nodes.first { $0.relativePath == "b.md" }
        XCTAssertEqual(bNode?.isExpanded, false)
        XCTAssertEqual(bNode?.canExpand, true)

        // Expanding both b.md and c.md reveals c.md (hop 2) and d.md (hop 3).
        let connected = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "a.md",
            expandedPaths: ["b.md", "c.md"]
        )
        XCTAssertEqual(Set(connected.nodes.map(\.relativePath)), ["a.md", "b.md", "c.md", "d.md"])
        XCTAssertEqual(connected.nodes.first { $0.relativePath == "d.md" }?.hopDistance, 3)
    }

    func testBuildCollapsesBidirectionalEdgesAndExcludesSelfLinks() {
        let index = makeIndex([
            ("a.md", "# A\n[[a]] [[b#Beta]] [[b#Alpha]]\n"),
            ("b.md", "# B\n[[a#Gamma]] [[b]]\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "a.md",
            expandedPaths: ["b.md"]
        )
        XCTAssertEqual(graph.edges.count, 1)
        let edge = graph.edges[0]
        XCTAssertEqual(edge.direction, .bidirectional)
        XCTAssertEqual(edge.id, "a.md<->b.md")
        XCTAssertEqual(edge.headingAnchors, ["Alpha", "Beta", "Gamma"])
        // Two occurrences A->B plus one B->A (self-links excluded, no double count from backlinks).
        XCTAssertEqual(edge.referenceCount, 3)
        XCTAssertEqual(graph.centerNode?.outgoingCount, 2)
        XCTAssertEqual(graph.nodes.first { $0.relativePath == "b.md" }?.directionFromCenter, .bidirectional)
    }

    func testBuildRadialPositionsStayBoundedWithMoreThanSixNeighbors() {
        let targets = (1...8).map { "[[n\($0)]]" }.joined(separator: " ")
        var docs: [(String, String)] = [("hub.md", "# Hub\n\(targets)\n")]
        for i in 1...8 {
            docs.append(("n\(i).md", "# N\(i)\n"))
        }
        let index = makeIndex(docs)

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "hub.md"
        )
        XCTAssertEqual(graph.nodes.count, 9)
        for node in graph.nodes where !node.isCenter {
            XCTAssertGreaterThanOrEqual(node.normalizedPosition.x, 0.06)
            XCTAssertLessThanOrEqual(node.normalizedPosition.x, 0.94)
            XCTAssertGreaterThanOrEqual(node.normalizedPosition.y, 0.10)
            XCTAssertLessThanOrEqual(node.normalizedPosition.y, 0.90)
        }
    }

    func testBuildCollectsBrokenAndAmbiguousLinksOnlyForCenter() {
        let index = makeIndex([
            ("center.md", "# Center\n[[missing-from-center]] [[dup]] [[neighbor]]\n"),
            ("neighbor.md", "# Neighbor\n[[missing-from-neighbor]]\n"),
            ("folder1/dup.md", "# Dup 1\n"),
            ("folder2/dup.md", "# Dup 2\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "center.md",
            expandedPaths: ["neighbor.md"]
        )
        XCTAssertEqual(graph.brokenLinks.map(\.link.targetPathComponent), ["missing-from-center"])
        XCTAssertEqual(graph.ambiguousLinks.map(\.link.targetPathComponent), ["dup"])
        XCTAssertEqual(
            graph.ambiguousLinks.first?.ambiguousCandidates,
            ["folder1/dup.md", "folder2/dup.md"]
        )
        XCTAssertEqual(graph.centerNode?.brokenLinkCount, 1)
    }

    func testBuildFiltersProtectedCandidatesFromAmbiguousLinks() {
        let index = makeIndex([
            ("center.md", "# Center\n[[dup]] [[secret]]\n"),
            ("folder1/dup.md", "# Dup 1\n"),
            ("folder2/dup.md", "# Dup 2\n"),
            ("private1/secret.md", "# Secret 1\n"),
            ("private2/secret.md", "# Secret 2\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "center.md",
            protectedRelativePaths: ["folder2/dup.md", "private1/secret.md", "private2/secret.md"]
        )

        XCTAssertEqual(graph.ambiguousLinks.map(\.link.targetPathComponent), ["dup"])
        XCTAssertEqual(graph.ambiguousLinks.first?.ambiguousCandidates, ["folder1/dup.md"])
    }

    func testLocateNodesDelegatesToIndexSearch() {
        let index = makeIndex([
            ("alpha.md", "# Alpha Guide\nUniqueTokenXYZ\n"),
            ("beta.md", "# Beta Note\n")
        ])

        let hits = LeafspanDocumentLinkGraphBuilder.locateNodes(in: index, query: "UniqueTokenXYZ", limit: 5)
        XCTAssertEqual(hits.map(\.relativePath), ["alpha.md"])
    }

    // MARK: - LeafspanBrokenLinkNoteCreator Boundary Cases

    func testProposedNoteURLRejectsInvalidSchemesExtensionsAndTraversal() throws {
        let sourceURL = try writeFile("notes/source.md", content: "# Source\n")
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let invalidTargets = [
            "",
            "   ",
            "[[|AliasOnly]]",
            "#SameFileHeading",
            "folder/",
            "http://example.com",
            "https://example.com/a.md",
            "mailto:a@b.com",
            "tel:+123",
            "file:///tmp/a.md",
            "data:text/plain,hi",
            "javascript:void(0)",
            "https%3A%2F%2Fexample.com",
            "bad:name.md",
            "bad\0name.md",
            "bad\nname.md",
            ".",
            "..",
            "../..",
            "../../outside.md",
            "/../../outside.md",
            "doc.pdf",
            "image.png",
            "plain.txt"
        ]
        for target in invalidTargets {
            XCTAssertNil(
                LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                    for: target,
                    relativeTo: sourceURL,
                    workspaceRoot: tempDir
                ),
                "Expected nil for invalid target: \(target.debugDescription)"
            )
        }

        // Source outside workspace must be rejected.
        let outsideSource = outsideDir.appendingPathComponent("outside.md")
        XCTAssertNil(
            LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                for: "child.md",
                relativeTo: outsideSource,
                workspaceRoot: tempDir
            )
        )

        // Existing directory at target path must be rejected.
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("notes/existing-dir.md"),
            withIntermediateDirectories: true
        )
        XCTAssertNil(
            LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                for: "existing-dir.md",
                relativeTo: sourceURL,
                workspaceRoot: tempDir
            )
        )
    }

    func testProposedNoteURLRejectsSymlinkEscape() throws {
        let sourceURL = try writeFile("notes/source.md", content: "# Source\n")
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SymlinkOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let symlinkDir = tempDir.appendingPathComponent("notes/escape-dir")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: outsideDir)

        XCTAssertNil(
            LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                for: "escape-dir/nested/new-note.md",
                relativeTo: sourceURL,
                workspaceRoot: tempDir
            )
        )
    }

    func testProposedNoteURLNormalizesWrappersEncodingAndExtensions() throws {
        let sourceURL = try writeFile("notes/source.md", content: "# Source\n")
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(tempDir)

        let wiki = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "[[Sub/New Note#Heading|Alias]]",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(wiki?.path, canonicalRoot.appendingPathComponent("notes/Sub/New Note.md").path)

        let angled = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "<Encoded%20Doc.markdown>",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(angled?.path, canonicalRoot.appendingPathComponent("notes/Encoded Doc.markdown").path)

        let rootRel = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "/Top/Target",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(rootRel?.path, canonicalRoot.appendingPathComponent("Top/Target.md").path)
    }

    func testCreateMissingNoteCreatesStarterFileAndPreservesExisting() throws {
        let sourceURL = try writeFile("notes/source.md", content: "# Source\n")

        let created = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "[[Created Note]]",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        let createdContent = try String(contentsOf: created, encoding: .utf8)
        XCTAssertEqual(createdContent, "# Created Note\n\n")

        // Overwrite with custom content and verify createMissingNote never clobbers it.
        let custom = "# Custom Content\nKeep me.\n"
        try Data(custom.utf8).write(to: created)
        let secondCall = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "[[Created Note]]",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(secondCall, created)
        XCTAssertEqual(try String(contentsOf: secondCall, encoding: .utf8), custom)

        // Invalid target throws Failure.invalidTarget.
        XCTAssertThrowsError(
            try LeafspanBrokenLinkNoteCreator.createMissingNote(
                for: "https://example.com",
                relativeTo: sourceURL,
                workspaceRoot: tempDir
            )
        ) { error in
            XCTAssertEqual(
                error as? LeafspanBrokenLinkNoteCreator.Failure,
                .invalidTarget("https://example.com")
            )
        }
    }
    func testBuildIncomingOnlyBacklinkTraversalAndDirection() {
        let index = makeIndex([
            ("source.md", "# Source\n[[center#Details]]\n"),
            ("center.md", "# Center\n## Details\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "center.md"
        )
        XCTAssertEqual(Set(graph.nodes.map(\.relativePath)), ["center.md", "source.md"])
        XCTAssertEqual(graph.edges.count, 1)
        XCTAssertEqual(graph.edges[0].id, "source.md->center.md")
        XCTAssertEqual(graph.edges[0].direction, .outgoing)
        XCTAssertEqual(graph.edges[0].headingAnchors, ["Details"])
        XCTAssertEqual(graph.centerNode?.incomingCount, 1)
        XCTAssertEqual(graph.centerNode?.outgoingCount, 0)
        XCTAssertEqual(graph.nodes.first { $0.relativePath == "source.md" }?.directionFromCenter, .incoming)
    }

    func testBuildNormalizesExpandedPathsAndReportsCanExpandWhenCapped() {
        let index = makeIndex([
            ("a.md", "# A\n[[b]]\n"),
            ("b.md", "# B\n[[c]] [[d]]\n"),
            ("c.md", "# C\n"),
            ("d.md", "# D\n")
        ])

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "a.md",
            expandedPaths: ["./b.md"],
            maxNodes: 3
        )
        XCTAssertEqual(graph.nodes.count, 3)
        let bNode = graph.nodes.first { $0.relativePath == "b.md" }
        XCTAssertEqual(bNode?.isExpanded, true)
        XCTAssertEqual(bNode?.canExpand, false)

        let cappedCenter = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "b.md",
            maxNodes: 2
        )
        XCTAssertEqual(cappedCenter.nodes.count, 2)
        XCTAssertEqual(cappedCenter.centerNode?.isExpanded, true)
    }

    func testProposedNoteURLRejectsEncodedTraversalWrappedSchemesAndSymlinkLeaf() throws {
        let sourceURL = try writeFile("notes/source.md", content: "# Source\n")
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OutsideLeaf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let outsideFile = outsideDir.appendingPathComponent("secret.md")
        try Data("# Secret\n".utf8).write(to: outsideFile)
        let symlinkLeaf = tempDir.appendingPathComponent("notes/symlink-leaf.md")
        try FileManager.default.createSymbolicLink(at: symlinkLeaf, withDestinationURL: outsideFile)

        let rejected = [
            "%2e%2e%2f%2e%2e%2foutside.md",
            "%2E%2E%2F..%2Foutside.md",
            "[[https://example.com/page]]",
            "[[mailto:user@example.com]]",
            "symlink-leaf.md",
            "/notes/symlink-leaf.md"
        ]
        for target in rejected {
            XCTAssertNil(
                LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                    for: target,
                    relativeTo: sourceURL,
                    workspaceRoot: tempDir
                ),
                "Expected nil for rejected target: \(target.debugDescription)"
            )
        }
    }

    func testProposedNoteURLAllowsInWorkspaceParentRelativeAndUppercaseExtensions() throws {
        let sourceURL = try writeFile("notes/sub/source.md", content: "# Source\n")
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(tempDir)

        let parentRel = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "../sibling",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(parentRel?.path, canonicalRoot.appendingPathComponent("notes/sibling.md").path)

        let upperMD = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "UPPER.MD",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(upperMD?.path, canonicalRoot.appendingPathComponent("notes/sub/UPPER.MD").path)

        let upperMarkdown = LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: "Mixed.MarkDown",
            relativeTo: sourceURL,
            workspaceRoot: tempDir
        )
        XCTAssertEqual(upperMarkdown?.path, canonicalRoot.appendingPathComponent("notes/sub/Mixed.MarkDown").path)
    }

    func testFailureErrorDescriptionsIncludeTarget() {
        let invalid = LeafspanBrokenLinkNoteCreator.Failure.invalidTarget("bad:target")
        XCTAssertTrue(invalid.errorDescription?.contains("bad:target") == true)

        let outside = LeafspanBrokenLinkNoteCreator.Failure.outsideWorkspace("../escape.md")
        XCTAssertTrue(outside.errorDescription?.contains("../escape.md") == true)
    }

    // MARK: - LeafspanDocumentLinkGraphLayout

    func testGraphLayoutInsetsEdgeNodesAndClampsOutOfRangeCoordinates() {
        let size = CGSize(width: 260, height: 205)
        let center = LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: 0.5, y: 0.5), in: size)
        XCTAssertEqual(center.x, size.width / 2, accuracy: 0.5)
        XCTAssertEqual(center.y, size.height / 2, accuracy: 0.5)

        let left = LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: -0.5, y: 0.5), in: size)
        let right = LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: 1.5, y: 0.5), in: size)
        let top = LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: 0.5, y: -0.2), in: size)
        let bottom = LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: 0.5, y: 1.4), in: size)

        XCTAssertEqual(left.x, 41.6, accuracy: 0.2)
        XCTAssertEqual(right.x, size.width - 41.6, accuracy: 0.2)
        XCTAssertEqual(top.y, 24.0, accuracy: 0.2)
        XCTAssertEqual(bottom.y, size.height - 24.0, accuracy: 0.2)
        XCTAssertEqual(LeafspanDocumentLinkGraphLayout.canvasPoint(for: CGPoint(x: 0.5, y: 0.5), in: .zero), .zero)
    }

    func testGraphLayoutRelativePathResolvesSymlinksAndRejectsRootOrOutsideURLs() throws {
        let realRoot = tempDir.appendingPathComponent("real-vault", isDirectory: true)
        let noteURL = try writeFile("folder/Sub Note.md", content: "# Sub\n", in: realRoot)
        let symlinkRoot = tempDir.appendingPathComponent("link-vault", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: realRoot)

        XCTAssertEqual(
            LeafspanDocumentLinkGraphLayout.relativePath(of: noteURL, in: symlinkRoot),
            "folder/Sub Note.md"
        )
        XCTAssertNil(LeafspanDocumentLinkGraphLayout.relativePath(of: realRoot, in: symlinkRoot))
        XCTAssertNil(
            LeafspanDocumentLinkGraphLayout.relativePath(
                of: tempDir.appendingPathComponent("outside.md"),
                in: symlinkRoot
            )
        )
    }

    func testContainedDocumentURLAndCanCreateMissingNoteRejectEscapesAndNonMarkdown() throws {
        let sourceURL = try writeFile("notes/Source.md", content: "# Source\n")
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ContainedOutside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let outsideFile = outsideDir.appendingPathComponent("secret.md")
        try "# Secret\n".write(to: outsideFile, atomically: true, encoding: .utf8)
        let symlinkNote = tempDir.appendingPathComponent("notes/symlinked.md")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideFile)

        XCTAssertEqual(
            LeafspanDocumentLinkGraphLayout.containedDocumentURL(forRelativePath: "notes/Source.md", in: tempDir),
            LeafspanWorkspaceIdentity.canonicalRoot(tempDir).appendingPathComponent("notes/Source.md").standardizedFileURL
        )
        XCTAssertNil(LeafspanDocumentLinkGraphLayout.containedDocumentURL(forRelativePath: "", in: tempDir))
        XCTAssertNil(LeafspanDocumentLinkGraphLayout.containedDocumentURL(forRelativePath: "../outside.md", in: tempDir))
        XCTAssertNil(LeafspanDocumentLinkGraphLayout.containedDocumentURL(forRelativePath: "notes/symlinked.md", in: tempDir))

        XCTAssertTrue(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "MissingNote",
                sourceRelativePath: "notes/Source.md",
                workspaceRoot: tempDir
            )
        )
        XCTAssertTrue(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "Sub/Nested.markdown",
                sourceRelativePath: "notes/Source.md",
                workspaceRoot: tempDir
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "sketch.leafnote",
                sourceRelativePath: "notes/Source.md",
                workspaceRoot: tempDir
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "paper.pdf",
                sourceRelativePath: "notes/Source.md",
                workspaceRoot: tempDir
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "../../outside.md",
                sourceRelativePath: "notes/Source.md",
                workspaceRoot: tempDir
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "ValidTarget",
                sourceRelativePath: "notes/symlinked.md",
                workspaceRoot: tempDir
            )
        )
        _ = sourceURL
    }
}
