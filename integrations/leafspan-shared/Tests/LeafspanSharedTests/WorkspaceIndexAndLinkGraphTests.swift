import XCTest
@testable import LeafspanShared

final class WorkspaceIndexAndLinkGraphTests: XCTestCase {
    func testIncrementalUpsertRemoveRenameAndRevisionGuard() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault-a")
        XCTAssertEqual(index.revision, 0)

        let fp1 = LeafspanDocumentFingerprint(fileSize: 100, modifiedAt: 1000)
        var parseCount = 0
        let changed1 = index.upsertMarkdownIfChanged(relativePath: "notes/alpha.md", fingerprint: fp1) {
            parseCount += 1
            return "# Alpha\n\nSee [[beta#Design]]"
        }
        XCTAssertTrue(changed1)
        XCTAssertEqual(parseCount, 1)
        XCTAssertEqual(index.revision, 1)

        // Same fingerprint skips reparsing and keeps revision stable
        let changed2 = index.upsertMarkdownIfChanged(relativePath: "notes/alpha.md", fingerprint: fp1) {
            parseCount += 1
            return "should not run"
        }
        XCTAssertFalse(changed2)
        XCTAssertEqual(parseCount, 1)
        XCTAssertEqual(index.revision, 1)

        // Workspace isolation + stale revision guard
        XCTAssertTrue(index.isCurrent(workspaceRootPath: "/tmp/vault-a", revision: 1))
        XCTAssertFalse(index.isCurrent(workspaceRootPath: "/tmp/vault-b", revision: 1))
        XCTAssertFalse(index.isCurrent(workspaceRootPath: "/tmp/vault-a", revision: 0))

        // Rename preserves document and bumps revision
        XCTAssertTrue(index.rename(from: "notes/alpha.md", to: "archive/alpha-renamed.md"))
        XCTAssertNil(index.document(at: "notes/alpha.md"))
        XCTAssertEqual(index.document(at: "archive/alpha-renamed.md")?.title, "Alpha")
        XCTAssertEqual(index.revision, 2)

        // Remove drops document and bumps revision
        XCTAssertTrue(index.remove(relativePath: "archive/alpha-renamed.md"))
        XCTAssertEqual(index.documentCount, 0)
        XCTAssertEqual(index.revision, 3)
    }

    func testDisambiguationHeadingAnchorsBrokenLinksAndLeafnoteSearch() throws {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 64, modifiedAt: 100)

        // Two same-name notes in different directories
        index.upsertMarkdownIfChanged(relativePath: "team-a/roadmap.md", fingerprint: fp) {
            "# Team A Roadmap\n\n## Architecture\nDetails."
        }
        index.upsertMarkdownIfChanged(relativePath: "team-b/roadmap.md", fingerprint: fp) {
            "# Team B Roadmap\n\n## Milestones\nDetails."
        }
        // Source note testing: ambiguous basename, disambiguated path + valid heading anchor,
        // broken heading anchor, and broken file link
        index.upsertMarkdownIfChanged(relativePath: "index.md", fingerprint: fp) {
            """
            # Hub
            - Ambiguous: [[roadmap]]
            - Exact with valid anchor: [[team-a/roadmap#Architecture]]
            - Exact with missing anchor: [[team-b/roadmap#Nonexistent]]
            - Broken target: [[does-not-exist]]
            - Code span ignored: `[[ignored-code]]`
            """
        }

        // Whiteboard (.leafnote) containing node text + link to Team A Roadmap
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 800, height: 600)))],
            layers: [],
            nodes: [
                LeafspanCanvasNode(pageID: LeafspanInkPageID(rawValue: "p1"), title: "System Diagram -> [[team-a/roadmap#Architecture]]", x: 0, y: 0)
            ],
            recognizedTextByPage: ["p1": "Handwritten keyword: QuantumFlux"]
        )
        index.upsertLeafnoteIfChanged(relativePath: "boards/architecture.leafnote", fingerprint: fp) {
            descriptor
        }

        let outgoing = index.outgoingLinks(from: "index.md")
        XCTAssertEqual(outgoing.count, 4, "Inline code link should be ignored")

        XCTAssertTrue(outgoing[0].isAmbiguous)
        if case .ambiguous(let candidates) = outgoing[0].status {
            XCTAssertEqual(candidates, ["team-a/roadmap.md", "team-b/roadmap.md"])
        } else {
            XCTFail("Expected ambiguous status for duplicate basename")
        }

        XCTAssertEqual(outgoing[1].status, .resolved(targetRelativePath: "team-a/roadmap.md", anchorExists: true))
        XCTAssertEqual(outgoing[2].status, .resolved(targetRelativePath: "team-b/roadmap.md", anchorExists: false))
        XCTAssertTrue(outgoing[3].isBroken)

        // Backlinks to team-a/roadmap.md include BOTH index.md AND boards/architecture.leafnote
        let backlinks = index.backlinks(to: "team-a/roadmap.md")
        XCTAssertEqual(Set(backlinks.map(\.sourceRelativePath)), ["index.md", "boards/architecture.leafnote"])

        // Unified search finds .leafnote by node title AND recognized handwriting text
        let boardHits = index.search(query: "QuantumFlux")
        XCTAssertEqual(boardHits.map(\.relativePath), ["boards/architecture.leafnote"])
        XCTAssertEqual(boardHits.first?.kind, .leafnote)
    }

    func testRealDocumentLinkGraphExcludesFakeNodesSupportsMultiHopExpansionAndLocate() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 50, modifiedAt: 10)

        index.upsertMarkdownIfChanged(relativePath: "a.md", fingerprint: fp) {
            "# Note A\n#shared-tag\nLinks to [[b#Section One]] and [[missing-note]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "b.md", fingerprint: fp) {
            "# Note B\n## Section One\nBack to [[a]] and onward to [[c]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "c.md", fingerprint: fp) {
            "# Note C\nLeaf node."
        }
        // Unlinked note sharing the same tag must NOT appear in the real link graph
        index.upsertMarkdownIfChanged(relativePath: "unrelated.md", fingerprint: fp) {
            "# Unrelated\n#shared-tag\nNo direct link to A."
        }

        // 1-hop graph centered at a.md
        let graph1 = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "a.md")
        XCTAssertEqual(Set(graph1.nodes.map(\.relativePath)), ["a.md", "b.md"])
        XCTAssertFalse(graph1.nodes.contains { $0.relativePath == "unrelated.md" }, "Shared tags must not create fake edges")
        XCTAssertFalse(graph1.nodes.contains { $0.relativePath.contains("missing-note") }, "Broken links must not create fake nodes")
        XCTAssertEqual(graph1.brokenLinks.count, 1)
        XCTAssertEqual(graph1.brokenLinks.first?.link.rawTarget, "missing-note")

        // Edge between a.md and b.md is bidirectional and preserves heading anchor
        XCTAssertEqual(graph1.edges.count, 1)
        XCTAssertEqual(graph1.edges.first?.direction, .bidirectional)
        XCTAssertEqual(graph1.edges.first?.headingAnchors, ["Section One"])

        // On-demand expansion of b.md reveals 2-hop neighbor c.md
        let graph2 = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "a.md", expandedPaths: ["b.md"])
        XCTAssertEqual(Set(graph2.nodes.map(\.relativePath)), ["a.md", "b.md", "c.md"])
        XCTAssertEqual(graph2.nodes.first(where: { $0.relativePath == "c.md" })?.hopDistance, 2)

        // Search-to-locate finds any workspace node
        let located = LeafspanDocumentLinkGraphBuilder.locateNodes(in: index, query: "Note C")
        XCTAssertEqual(located.first?.relativePath, "c.md")
    }

    func testGraphExpandsByDistanceAndCountsEachIndexedReferenceOnce() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fingerprint = LeafspanDocumentFingerprint(fileSize: 100, modifiedAt: 10)
        index.upsertMarkdownIfChanged(relativePath: "hub.md", fingerprint: fingerprint) {
            "# Hub\u{000A}[[z-parent#設計]] then [[z-parent#設計]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "z-parent.md", fingerprint: fingerprint) {
            "# Parent\u{000A}## 設計\u{000A}[[hub]] and [[a-child]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "a-child.md", fingerprint: fingerprint) {
            "# 子节点\u{000A}[[deep]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "deep.md", fingerprint: fingerprint) { "# Deep" }
        index.upsertMarkdownIfChanged(relativePath: "disconnected.md", fingerprint: fingerprint) { "# Hidden" }

        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index, centeredAt: "hub.md",
            expandedPaths: ["z-parent.md", "a-child.md", "disconnected.md"]
        )
        XCTAssertEqual(graph.nodes.first(where: { $0.relativePath == "deep.md" })?.hopDistance, 3)
        XCTAssertFalse(graph.nodes.contains(where: { $0.relativePath == "disconnected.md" }))
        XCTAssertEqual(graph.edges.first(where: { $0.direction == .bidirectional })?.referenceCount, 3)
        XCTAssertEqual(graph.edges.first(where: { $0.direction == .bidirectional })?.headingAnchors, ["設計"])

        XCTAssertTrue(index.rename(from: "z-parent.md", to: "renamed.md"))
        XCTAssertFalse(index.isCurrent(workspaceRootPath: graph.workspaceRootPath, revision: graph.indexRevision))
        let renamedGraph = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "hub.md")
        XCTAssertFalse(renamedGraph.nodes.contains(where: { $0.relativePath == "z-parent.md" }))
        XCTAssertTrue(renamedGraph.brokenLinks.contains(where: { $0.link.rawTarget.contains("z-parent") }))
    }

    func testRebuildFromDiskCoversMarkdownLeafnoteAndPDF() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanWorkspaceIndexTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subDir = tempRoot.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        try "# Guide\nSee [Spec](../spec.pdf) and [[boards/sketch.leafnote]]".write(
            to: subDir.appendingPathComponent("guide.md"),
            atomically: true,
            encoding: .utf8
        )
        try Data("%PDF-1.4".utf8).write(to: tempRoot.appendingPathComponent("spec.pdf"))

        let boardDir = tempRoot.appendingPathComponent("boards/sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: boardDir, withIntermediateDirectories: true)
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 600, height: 400)))],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: LeafspanInkPageID(rawValue: "p1"), title: "References [[docs/guide]]", x: 0, y: 0)]
        )
        let data = try JSONEncoder().encode(descriptor)
        try data.write(to: boardDir.appendingPathComponent("manifest.json"))

        let rebuilt = LeafspanWorkspaceIndex.rebuild(workspaceRoot: tempRoot)
        XCTAssertEqual(rebuilt.documentCount, 3)
        XCTAssertEqual(rebuilt.backlinks(to: "spec.pdf").map(\.sourceRelativePath), ["docs/guide.md"])
        XCTAssertEqual(rebuilt.backlinks(to: "docs/guide.md").map(\.sourceRelativePath), ["boards/sketch.leafnote"])
    }

    func testSearchToPDFCitationJumpAndReturnThroughWorkspaceIndexAndLinkGraph() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanSearchJumpReturn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let noteURL = tempRoot.appendingPathComponent("study-notes.md")
        let pdfURL = tempRoot.appendingPathComponent("architecture.pdf")
        try "# Study Notes\n\nKey finding on consensus latency: [Architecture Paper](architecture.pdf#page=3)\n".write(
            to: noteURL,
            atomically: true,
            encoding: .utf8
        )
        try Data("%PDF-1.4".utf8).write(to: pdfURL)

        // 1. Rebuild unified workspace index and locate note via content search
        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: tempRoot)
        let searchHits = index.search(query: "consensus latency")
        XCTAssertEqual(searchHits.first?.relativePath, "study-notes.md")

        // 2. Follow indexed outgoing citation link from note -> PDF#page=3
        let outlinks = index.outgoingLinks(from: "study-notes.md")
        let pdfCitation = try XCTUnwrap(outlinks.first(where: { $0.targetRelativePath == "architecture.pdf" }))
        let pdfTargetURL = try XCTUnwrap(URL(string: pdfCitation.link.rawTarget))
        XCTAssertEqual(LeafspanPDFPageReference.page(from: pdfTargetURL), 3)

        // 3. Return from PDF -> source note via indexed backlinks & real link graph
        let backlinks = index.backlinks(to: "architecture.pdf")
        XCTAssertEqual(backlinks.map(\.sourceRelativePath), ["study-notes.md"])

        let pdfCenteredGraph = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "architecture.pdf")
        XCTAssertEqual(Set(pdfCenteredGraph.nodes.map(\.relativePath)), ["architecture.pdf", "study-notes.md"])
        XCTAssertEqual(pdfCenteredGraph.edges.count, 1)
        XCTAssertEqual(pdfCenteredGraph.edges.first?.referenceCount, 1)
    }

    func testBrokenLinkNoteCreatorCreatesMarkdownSafelyAndIdempotently() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-broken-link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Index.md")
        try Data("# Index\n[[Linear Algebra#Eigenvalues|LA]]\n".utf8).write(to: source)

        let created = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "[[Linear Algebra#Eigenvalues|LA]]",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(created.lastPathComponent, "Linear Algebra.md")
        XCTAssertEqual(try String(contentsOf: created, encoding: .utf8), "# Linear Algebra\n\n")

        // Idempotent: never overwrite existing content
        try Data("# Linear Algebra\nCustom notes\n".utf8).write(to: created)
        let second = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "Linear Algebra",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(second.standardizedFileURL, created.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: created, encoding: .utf8), "# Linear Algebra\nCustom notes\n")

        // Nested subfolder creation
        let nested = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "Lectures/Week 1",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(nested.lastPathComponent, "Week 1.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path))

        // Rejects traversal, web URLs, and non-Markdown targets
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "../../etc/passwd", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "https://example.com/doc", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "slides.pdf", relativeTo: source, workspaceRoot: root))
    }

    func testParserRespectsNestedFencesMultiBacktickInlineCodeBOMHeadingsAndParenLinks() {
        let markdown = """
        \u{FEFF}---
        title: "C# & Swift Guide"
        tags: [swift, markdown]
        ---

        ````markdown
        # Fake Heading Inside Outer Fence
        ```
        [[fake-after-inner-backticks]]
        ```
        ````

        ```inline-triple``` before [[real-after-inline-triple]]

        ``use `backtick` inside`` and [[real-after-multibacktick]]
        Unclosed ` backtick before [[real-after-unclosed]]
        Escaped \\` backtick \\` before [[real-after-escaped-tick]]
        Escaped \\[not-link\\](ignored.md) and \\[[ignored-wiki]]
        [Meeting](notes/Meeting_(2026).md)

        # C#
        ## Section ###
        """

        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(markdown, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "C# & Swift Guide")
        XCTAssertEqual(parsed.headings.map(\.text), ["C#", "Section"])
        XCTAssertEqual(
            parsed.outgoingLinks.map(\.targetPathComponent),
            [
                "real-after-inline-triple",
                "real-after-multibacktick",
                "real-after-unclosed",
                "real-after-escaped-tick",
                "notes/Meeting_(2026).md"
            ]
        )

        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 120, modifiedAt: 50)
        index.upsertMarkdownIfChanged(relativePath: "guide.md", fingerprint: fp) { markdown }
        index.upsertMarkdownIfChanged(relativePath: "notes/Meeting_(2026).md", fingerprint: fp) { "# Meeting" }
        let resolvedTargets = index.outgoingLinks(from: "guide.md").compactMap(\.targetRelativePath)
        XCTAssertEqual(resolvedTargets, ["notes/Meeting_(2026).md"])
    }

    func testCanExpandReflectsUnrevealedNeighborsOnly() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 80, modifiedAt: 20)

        index.upsertMarkdownIfChanged(relativePath: "a.md", fingerprint: fp) {
            "# A\n[[b]]\n[[c]]\n[[d]]\n[D](d.md)"
        }
        index.upsertMarkdownIfChanged(relativePath: "b.md", fingerprint: fp) {
            "# B\n[[a]]\n[[c]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "c.md", fingerprint: fp) {
            "# C\n[[e]]"
        }
        index.upsertMarkdownIfChanged(relativePath: "d.md", fingerprint: fp) {
            "# D"
        }
        index.upsertMarkdownIfChanged(relativePath: "e.md", fingerprint: fp) {
            "# E"
        }

        let graph1 = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "a.md")
        let nodeB = graph1.nodes.first(where: { $0.relativePath == "b.md" })
        let nodeC = graph1.nodes.first(where: { $0.relativePath == "c.md" })
        let nodeD = graph1.nodes.first(where: { $0.relativePath == "d.md" })
        XCTAssertEqual(nodeB?.canExpand, false, "Mutual/triangle links to already-visible nodes must not report canExpand")
        XCTAssertEqual(nodeD?.canExpand, false, "Duplicate incoming links must not report canExpand")
        XCTAssertEqual(nodeC?.canExpand, true, "Node with unrevealed 2-hop neighbor e.md must report canExpand")

        let graph2 = LeafspanDocumentLinkGraphBuilder.build(from: index, centeredAt: "a.md", expandedPaths: ["c.md"])
        XCTAssertEqual(graph2.nodes.first(where: { $0.relativePath == "c.md" })?.canExpand, false)
        XCTAssertEqual(graph2.nodes.first(where: { $0.relativePath == "e.md" })?.hopDistance, 2)
    }

    func testBrokenLinkNoteCreatorHandlesPercentEncodingRelativePathsAndSymlinkEscapes() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-broken-link-edge-\(UUID().uuidString)", isDirectory: true)
        let root = tempBase.appendingPathComponent("vault", isDirectory: true)
        let outside = tempBase.appendingPathComponent("outside", isDirectory: true)
        let subDir = root.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let escapeLink = root.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outside)

        let source = subDir.appendingPathComponent("Index.md")
        try Data("# Index\n[Study Guide](Study%20Guide.md)\n[Week 1](/Lectures/Week%201.md#intro)\n".utf8).write(to: source)

        let encodedCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "Study%20Guide.md",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(encodedCreated.lastPathComponent, "Study Guide.md")
        XCTAssertEqual(encodedCreated.deletingLastPathComponent().lastPathComponent, "sub")

        let rootRelCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "/Lectures/Week%201.md#intro",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(rootRelCreated.lastPathComponent, "Week 1.md")
        XCTAssertEqual(rootRelCreated.deletingLastPathComponent().lastPathComponent, "Lectures")

        let angleCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "<Angle Target.md>",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(angleCreated.lastPathComponent, "Angle Target.md")

        let siblingCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "./Sibling.md",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(siblingCreated.lastPathComponent, "Sibling.md")
        XCTAssertEqual(siblingCreated.deletingLastPathComponent().lastPathComponent, "sub")

        let parentCreated = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "../shared/Topic",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(parentCreated.lastPathComponent, "Topic.md")
        XCTAssertEqual(parentCreated.deletingLastPathComponent().lastPathComponent, "shared")

        let rebuilt = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        XCTAssertTrue(rebuilt.brokenLinks(in: "sub/Index.md").isEmpty)

        // Rejects directory-like targets, disallowed schemes, traversal, and symlink escapes
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "/../../etc/passwd", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "..", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: ".", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "folder/", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "tel:+15551234", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "javascript:alert(1)", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "data:text/plain,hello", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "/escape/pwned", relativeTo: source, workspaceRoot: root))
    }

    func testRebuildExcludesSymlinksBundlesAndOversizedFilesAndSupportsLegacyDocumentJSONAndUTF16() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-index-security-\(UUID().uuidString)", isDirectory: true)
        let root = tempBase.appendingPathComponent("vault", isDirectory: true)
        let outside = tempBase.appendingPathComponent("outside", isDirectory: true)
        let mindnodePkg = root.appendingPathComponent("Map.mindnode", isDirectory: true)
        let legacyBoardDir = root.appendingPathComponent("boards/legacy.leafnote", isDirectory: true)
        let outsideBoardDir = outside.appendingPathComponent("secret.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mindnodePkg, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyBoardDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideBoardDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let outsideNote = outside.appendingPathComponent("secret.md")
        try "# Top Secret\nclassified-token".write(to: outsideNote, atomically: true, encoding: .utf8)
        let outsidePDF = outside.appendingPathComponent("secret.pdf")
        try Data("%PDF-1.4".utf8).write(to: outsidePDF)
        let outsideDescriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 300)))],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: LeafspanInkPageID(rawValue: "p1"), title: "outside-leafnote-secret", x: 0, y: 0)]
        )
        try JSONEncoder().encode(outsideDescriptor).write(to: outsideBoardDir.appendingPathComponent("manifest.json"))

        // Symlinked note, PDF, and .leafnote package inside vault pointing outside
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked-secret.md"), withDestinationURL: outsideNote)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked-secret.pdf"), withDestinationURL: outsidePDF)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked-board.leafnote"), withDestinationURL: outsideBoardDir)

        // Markdown inside .mindnode bundle should not be indexed as a workspace note
        try "# Bundle Internal\nbundle-token".write(to: mindnodePkg.appendingPathComponent("internal.md"), atomically: true, encoding: .utf8)

        // Legacy .leafnote using document.json
        let legacyDescriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 300)))],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: LeafspanInkPageID(rawValue: "p1"), title: "Legacy board [[utf16-note]]", x: 0, y: 0)]
        )
        try JSONEncoder().encode(legacyDescriptor).write(to: legacyBoardDir.appendingPathComponent("document.json"))

        // UTF-16 valid note + empty note + oversized note
        let utf16Data = try XCTUnwrap("# UTF16 Note\nvalid-utf16-token".data(using: .utf16))
        try utf16Data.write(to: root.appendingPathComponent("utf16-note.md"))
        try Data().write(to: root.appendingPathComponent("empty.md"))
        try String(repeating: "a", count: 600).write(to: root.appendingPathComponent("huge.md"), atomically: true, encoding: .utf8)

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root, maxBytesPerFile: 512)
        XCTAssertNil(index.document(at: "linked-secret.md"))
        XCTAssertNil(index.document(at: "linked-secret.pdf"))
        XCTAssertNil(index.document(at: "linked-board.leafnote"))
        XCTAssertNil(index.document(at: "Map.mindnode/internal.md"))
        XCTAssertNil(index.document(at: "huge.md"))
        XCTAssertTrue(index.search(query: "classified-token").isEmpty)
        XCTAssertTrue(index.search(query: "outside-leafnote-secret").isEmpty)
        XCTAssertTrue(index.search(query: "bundle-token").isEmpty)

        XCTAssertNotNil(index.document(at: "utf16-note.md"))
        XCTAssertNotNil(index.document(at: "empty.md"))
        XCTAssertEqual(index.backlinks(to: "utf16-note.md").map(\.sourceRelativePath), ["boards/legacy.leafnote"])
    }

    func testResolveRejectsRootEscapeTraversalAndParsesAngleBracketLinksWithTitles() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 64, modifiedAt: 10)

        index.upsertMarkdownIfChanged(relativePath: "secret.md", fingerprint: fp) { "# Secret" }
        index.upsertMarkdownIfChanged(relativePath: "notes/Study Guide.md", fingerprint: fp) { "# Study Guide" }
        index.upsertMarkdownIfChanged(relativePath: "sub/index.md", fingerprint: fp) {
            """
            # Index
            - Root escape: [[/../../secret]]
            - Relative escape: [Escape](../../secret.md)
            - Dot escape: [[..]]
            - Angle with title: [Course](<../notes/Study Guide.md> "2026 Syllabus")
            """
        }

        let outgoing = index.outgoingLinks(from: "sub/index.md")
        XCTAssertEqual(outgoing.count, 4)
        XCTAssertTrue(outgoing[0].isBroken, "Root-relative traversal above vault root must remain broken")
        XCTAssertTrue(outgoing[1].isBroken, "Relative traversal above vault root must not clamp into vault")
        XCTAssertTrue(outgoing[2].isBroken, "Dot-dot target must remain broken")
        XCTAssertEqual(outgoing[3].status, .resolved(targetRelativePath: "notes/Study Guide.md", anchorExists: nil))
        XCTAssertEqual(index.backlinks(to: "notes/Study Guide.md").map(\.sourceRelativePath), ["sub/index.md"])
    }

    func testRebuildHonorsIgnoreRulesSymlinkedRootBinaryGuardAndEvictedPlaceholders() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-index-ignore-\(UUID().uuidString)", isDirectory: true)
        let realRoot = tempBase.appendingPathComponent("real-vault", isDirectory: true)
        let linkedRoot = tempBase.appendingPathComponent("linked-vault")
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedRoot, withDestinationURL: realRoot)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        try "archive/\n*.draft.md\n".write(
            to: realRoot.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.createDirectory(at: realRoot.appendingPathComponent("archive"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realRoot.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)

        try "# Active\n[[target]]\n".write(to: realRoot.appendingPathComponent("active.md"), atomically: true, encoding: .utf8)
        let utf8BOMData = Data([0xEF, 0xBB, 0xBF]) + Data("# Target\nbom-token\n".utf8)
        try utf8BOMData.write(to: realRoot.appendingPathComponent("target.md"))
        try "# Archived\narchived-secret [[active]]".write(
            to: realRoot.appendingPathComponent("archive/old.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Draft\ndraft-secret [[active]]".write(
            to: realRoot.appendingPathComponent("idea.draft.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Dependency\ndep-secret [[active]]".write(
            to: realRoot.appendingPathComponent("node_modules/pkg/readme.md"),
            atomically: true,
            encoding: .utf8
        )
        try Data([0x41, 0x00, 0x42, 0x43]).write(to: realRoot.appendingPathComponent("corrupt.md"))
        try Data("placeholder".utf8).write(to: realRoot.appendingPathComponent("active.md.icloud"))

        let evictedBoard = realRoot.appendingPathComponent("boards/cloud.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: evictedBoard, withIntermediateDirectories: true)
        try Data("evicted".utf8).write(to: evictedBoard.appendingPathComponent(".manifest.json.icloud"))
        let staleLegacy = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 300)))],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: LeafspanInkPageID(rawValue: "p1"), title: "stale-legacy-token", x: 0, y: 0)]
        )
        try JSONEncoder().encode(staleLegacy).write(to: evictedBoard.appendingPathComponent("document.json"))

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: linkedRoot)
        XCTAssertEqual(index.workspaceRootPath, linkedRoot.standardizedFileURL.path)
        XCTAssertNotNil(index.document(at: "active.md"))
        XCTAssertEqual(index.document(at: "target.md")?.title, "Target")
        XCTAssertNil(index.document(at: "archive/old.md"))
        XCTAssertNil(index.document(at: "idea.draft.md"))
        XCTAssertNil(index.document(at: "node_modules/pkg/readme.md"))
        XCTAssertNil(index.document(at: "corrupt.md"))
        XCTAssertTrue(index.search(query: "archived-secret").isEmpty)
        XCTAssertTrue(index.search(query: "draft-secret").isEmpty)
        XCTAssertTrue(index.search(query: "dep-secret").isEmpty)
        XCTAssertTrue(index.search(query: "stale-legacy-token").isEmpty)
        XCTAssertNotNil(index.document(at: "boards/cloud.leafnote"))
        XCTAssertEqual(index.backlinks(to: "target.md").map(\.sourceRelativePath), ["active.md"])
    }

    func testRebuildHandlesUTF8BOMManifestAndRejectsSymlinkManifestFallback() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-index-leafnote-bom-\(UUID().uuidString)", isDirectory: true)
        let root = tempBase.appendingPathComponent("vault", isDirectory: true)
        let outside = tempBase.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        try "# Target\nBody\n".write(to: root.appendingPathComponent("Target.md"), atomically: true, encoding: .utf8)

        let pageID = LeafspanInkPageID(rawValue: "p1")
        let page = LeafspanInkPageDescriptor(
            id: pageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 300))
        )
        let staleLegacy = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: pageID, title: "stale-fallback-token [[Target]]", x: 0, y: 0)]
        )
        let staleData = try JSONEncoder().encode(staleLegacy)

        // 1. Canonical manifest.json with UTF-8 BOM overrides stale document.json and preserves outgoing links.
        let bomBoard = root.appendingPathComponent("BOMBoard.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: bomBoard, withIntermediateDirectories: true)
        let canonical = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: pageID, title: "Canonical BOM [[Target]]", x: 10, y: 10)],
            recognizedTextByPage: [pageID.rawValue: "bom-ocr-token"]
        )
        let bomManifestData = Data([0xEF, 0xBB, 0xBF]) + (try JSONEncoder().encode(canonical))
        try bomManifestData.write(to: bomBoard.appendingPathComponent("manifest.json"))
        try staleData.write(to: bomBoard.appendingPathComponent("document.json"))

        // 2. Dangling symlink manifest.json must NOT fall back to document.json.
        let danglingBoard = root.appendingPathComponent("DanglingBoard.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: danglingBoard, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: danglingBoard.appendingPathComponent("manifest.json"),
            withDestinationURL: outside.appendingPathComponent("missing.json")
        )
        try staleData.write(to: danglingBoard.appendingPathComponent("document.json"))

        // 3. Live symlink manifest.json pointing outside workspace must NOT read external data or fall back.
        let outsideDescriptor = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [],
            nodes: [LeafspanCanvasNode(pageID: pageID, title: "outside-secret-token [[Target]]", x: 20, y: 20)]
        )
        let outsideManifest = outside.appendingPathComponent("secret-manifest.json")
        try JSONEncoder().encode(outsideDescriptor).write(to: outsideManifest)
        let liveSymlinkBoard = root.appendingPathComponent("SymlinkBoard.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: liveSymlinkBoard, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: liveSymlinkBoard.appendingPathComponent("manifest.json"),
            withDestinationURL: outsideManifest
        )
        try staleData.write(to: liveSymlinkBoard.appendingPathComponent("document.json"))

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        XCTAssertEqual(index.search(query: "bom-ocr-token").map(\.relativePath), ["BOMBoard.leafnote"])
        XCTAssertTrue(index.search(query: "stale-fallback-token").isEmpty)
        XCTAssertTrue(index.search(query: "outside-secret-token").isEmpty)
        XCTAssertEqual(index.backlinks(to: "Target.md").map(\.sourceRelativePath), ["BOMBoard.leafnote"])
        XCTAssertEqual(index.document(at: "DanglingBoard.leafnote")?.searchableText, "")
        XCTAssertEqual(index.document(at: "SymlinkBoard.leafnote")?.searchableText, "")
    }

    func testParserHandlesQuotedTitleWithCommentUnclosedParenAndJavascriptLinks() {
        let markdown = """
        ---
        title: "Study Guide" # trailing comment
        ---

        Broken [link](unclosed then [Target](Target.md) and [Run](javascript:alert(1))
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(markdown, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Study Guide")
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["Target.md"])
    }

    func testBrokenLinkNoteCreatorRejectsTargetSymlinksDirectoriesAndPreservesEvictedCloudNotes() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-broken-link-safety-\(UUID().uuidString)", isDirectory: true)
        let root = tempBase.appendingPathComponent("vault", isDirectory: true)
        let outside = tempBase.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let source = root.appendingPathComponent("Index.md")
        try Data("# Index\n".utf8).write(to: source)

        let outsideSecret = outside.appendingPathComponent("secret.md")
        try Data("do-not-touch".utf8).write(to: outsideSecret)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("SymlinkNote.md"), withDestinationURL: outsideSecret)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("DanglingNote.md"), withDestinationURL: outside.appendingPathComponent("missing.md"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("FolderNote.md"), withIntermediateDirectories: true)

        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "SymlinkNote", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "DanglingNote", relativeTo: source, workspaceRoot: root))
        XCTAssertNil(LeafspanBrokenLinkNoteCreator.proposedNoteURL(for: "FolderNote.md", relativeTo: source, workspaceRoot: root))
        XCTAssertThrowsError(try LeafspanBrokenLinkNoteCreator.createMissingNote(for: "SymlinkNote", relativeTo: source, workspaceRoot: root))
        XCTAssertThrowsError(try LeafspanBrokenLinkNoteCreator.createMissingNote(for: "DanglingNote", relativeTo: source, workspaceRoot: root))
        XCTAssertThrowsError(try LeafspanBrokenLinkNoteCreator.createMissingNote(for: "FolderNote.md", relativeTo: source, workspaceRoot: root))
        XCTAssertEqual(try String(contentsOf: outsideSecret, encoding: .utf8), "do-not-touch")

        let evictedPlaceholder = root.appendingPathComponent(".CloudNote.md.icloud")
        try Data("evicted-bookmark".utf8).write(to: evictedPlaceholder)
        let cloudTarget = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: "CloudNote",
            relativeTo: source,
            workspaceRoot: root
        )
        XCTAssertEqual(cloudTarget.lastPathComponent, "CloudNote.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloudTarget.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: evictedPlaceholder.path))
    }

    func testParserIgnoresNestedYAMLTitlePreservesPercentEncodedHashesAndParsesEscapedOrBadgeLinks() throws {
        let markdown = """
        ---
        title: "Architecture Spec"
        author:
          name: Alice
          title: Staff Engineer
        ---

        # Body Heading

        - Encoded hash filename: [C# Guide](C%23%20Notes.md#Generics)
        - Encoded hash without anchor: [Issue #42](Issue%20%2342.md)
        - Escaped bracket label: [Array\\[0\\]](notes/Array.md)
        - Nested image badge link: [![diagram](assets/thumb.png)](notes/Spec.md#Overview)
        - Unclosed bracket before link: TODO [draft and [Target](Target.md)
        - Wrapped bracket before link: [Section [Target2](Target2.md) text]
        """

        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(markdown, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Architecture Spec", "Nested YAML `title:` must not overwrite top-level title")
        XCTAssertEqual(
            parsed.outgoingLinks.map(\.targetPathComponent),
            [
                "C# Notes.md",
                "Issue #42.md",
                "notes/Array.md",
                "notes/Spec.md",
                "Target.md",
                "Target2.md"
            ]
        )
        XCTAssertEqual(parsed.outgoingLinks.first?.headingAnchor, "Generics")
        XCTAssertNil(parsed.outgoingLinks[1].headingAnchor)
        XCTAssertEqual(parsed.outgoingLinks[3].headingAnchor, "Overview")

        // Nested-only YAML `title:` must fall back to `# Body Heading`, not the nested field
        let nestedOnly = """
        ---
        author:
          title: Staff Engineer
        ---

        # Body Heading
        """
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.parseMarkdown(nestedOnly, fallbackTitle: "Fallback").title,
            "Body Heading"
        )

        // End-to-end WorkspaceIndex + LinkGraph resolution for `%23` hash filename
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 64, modifiedAt: 10)
        index.upsertMarkdownIfChanged(relativePath: "hub.md", fingerprint: fp) { markdown }
        index.upsertMarkdownIfChanged(relativePath: "C# Notes.md", fingerprint: fp) { "# C# Notes\n## Generics\nDetails." }
        index.upsertMarkdownIfChanged(relativePath: "Issue #42.md", fingerprint: fp) { "# Issue 42" }
        index.upsertMarkdownIfChanged(relativePath: "notes/Spec.md", fingerprint: fp) { "# Spec\n## Overview\nSummary." }

        let outgoing = index.outgoingLinks(from: "hub.md")
        XCTAssertEqual(outgoing[0].status, .resolved(targetRelativePath: "C# Notes.md", anchorExists: true))
        XCTAssertEqual(outgoing[1].status, .resolved(targetRelativePath: "Issue #42.md", anchorExists: nil))
        XCTAssertEqual(outgoing[3].status, .resolved(targetRelativePath: "notes/Spec.md", anchorExists: true))
        XCTAssertEqual(index.backlinks(to: "C# Notes.md").map(\.sourceRelativePath), ["hub.md"])
    }

    func testSearchScoringHandlesDiacriticsCaseAndMultiTokenAfterFoldedRefactor() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 64, modifiedAt: 20)

        index.upsertMarkdownIfChanged(relativePath: "cafe.md", fingerprint: fp) {
            "# Café\nNotes about roasting."
        }
        index.upsertMarkdownIfChanged(relativePath: "guides/cafe-guide.md", fingerprint: fp) {
            "# Café Guide\n## Café Hours\nEspresso and pour-over."
        }
        index.upsertMarkdownIfChanged(relativePath: "journal/daily.md", fingerprint: fp) {
            "# Daily\nVisited a cozy café and read a résumé."
        }
        index.upsertMarkdownIfChanged(relativePath: "archive/notes.md", fingerprint: fp) {
            "# Archive\nCold brew notes with separate resume keyword."
        }

        // Diacritic/case-insensitive exact title vs partial title vs body hits
        let cafeHits = index.search(query: "CAFE")
        XCTAssertEqual(
            cafeHits.map(\.relativePath),
            ["cafe.md", "guides/cafe-guide.md", "journal/daily.md"]
        )
        XCTAssertEqual(cafeHits[0].score, 275) // 120 exact title + 50 path + 65 H1 heading + 40 body
        XCTAssertEqual(cafeHits[1].score, 235) // 80 partial title + 50 path + 65 H1 heading + 40 body
        XCTAssertEqual(cafeHits[1].matchedHeading?.text, "Café Guide")
        XCTAssertEqual(cafeHits[2].score, 40)  // 40 body

        // Multi-token fallback across title/path/body (no contiguous phrase match)
        let multiHits = index.search(query: "ARCHIVE resume")
        XCTAssertEqual(multiHits.map(\.relativePath), ["archive/notes.md"])
        XCTAssertEqual(multiHits[0].score, 30)

        // Diacritic query matches plain ASCII in body
        let resumeHits = index.search(query: "résumé")
        XCTAssertEqual(resumeHits.map(\.relativePath), ["archive/notes.md", "journal/daily.md"])
    }

    func testSearchScoringMultiTokenTitlePathAndSnippetFallback() {
        var index = LeafspanWorkspaceIndex(workspaceRootPath: "/tmp/vault")
        let fp = LeafspanDocumentFingerprint(fileSize: 64, modifiedAt: 30)

        index.upsertMarkdownIfChanged(relativePath: "docs/notes.md", fingerprint: fp) {
            """
            ---
            title: "Résumé"
            ---
            Plain overview line
            Second detail line.
            """
        }
        index.upsertMarkdownIfChanged(relativePath: "planning/q4.md", fingerprint: fp) {
            """
            ---
            title: "Roadmap"
            ---
            ## Naïve Plan
            Milestone tracking details.
            """
        }

        // Exact frontmatter title match also hits raw frontmatter in searchableText (120 + 40)
        let exactTitleHits = index.search(query: "RESUME")
        XCTAssertEqual(exactTitleHits.map(\.relativePath), ["docs/notes.md"])
        XCTAssertEqual(exactTitleHits[0].score, 160)
        XCTAssertNil(exactTitleHits[0].matchedHeading)
        XCTAssertEqual(exactTitleHits[0].snippet, "--- title: \"Résumé\" --- Plain overview line Second detail line.")

        // Multi-token fallback across path segments falls back to flattened searchableText prefix snippet
        let pathTokenHits = index.search(query: "DOCS notes")
        XCTAssertEqual(pathTokenHits.map(\.relativePath), ["docs/notes.md"])
        XCTAssertEqual(pathTokenHits[0].score, 30)
        XCTAssertEqual(pathTokenHits[0].snippet, "--- title: \"Résumé\" --- Plain overview line Second detail line.")

        // Multi-token across path + frontmatter title (no body match)
        let crossFieldHits = index.search(query: "PLANNING roadmap")
        XCTAssertEqual(crossFieldHits.map(\.relativePath), ["planning/q4.md"])
        XCTAssertEqual(crossFieldHits[0].score, 30)

        // Whitespace-only query yields no results
        XCTAssertTrue(index.search(query: "   \n\t ").isEmpty)
    }

    func testWorkspaceSearchDeferredHitLimitAndHanSkipsPinyinFallback() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-a04249e-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        try Data("# Alpha\nSharedToken exact hit for alpha.".utf8).write(to: root.appendingPathComponent("alpha.md"))
        try Data("# SharedToken Title\nBody content here.".utf8).write(to: root.appendingPathComponent("SharedToken Title.md"))
        try Data("# Gamma\nsharedtoken lowercase hit.".utf8).write(to: root.appendingPathComponent("gamma.md"))
        try Data("# 中文笔记\n记录架构设计决策。".utf8).write(to: root.appendingPathComponent("中文笔记.md"))

        let docs = try LeafspanWorkspaceScanner.scan(root: root)
        let entries = LeafspanSearchEntry.entries(from: docs)

        // Deferred buildSearchHit still ranks title/exact matches ahead of body matches and flags limited=true
        let limited = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "SharedToken",
            limits: .init(results: 2)
        )
        XCTAssertTrue(limited.coverage.limited)
        XCTAssertEqual(limited.hits.count, 2)
        XCTAssertEqual(limited.hits[0].title, "SharedToken Title")
        XCTAssertNil(limited.hits[0].snippet)
        XCTAssertEqual(limited.hits[1].title, "alpha")
        let bodySnippet = try XCTUnwrap(limited.hits[1].snippet)
        XCTAssertFalse(bodySnippet.isEmpty)

        // Exact-case fast-path and diacritic/case-insensitive fallback return all 3 when uncapped
        let allMatches = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "SharedToken"
        )
        XCTAssertFalse(allMatches.coverage.limited)
        XCTAssertEqual(allMatches.hits.count, 3)

        // Han query matches literal Chinese text without falling back to unrelated pinyin matches
        let hanHit = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "架构设计"
        )
        XCTAssertEqual(hanHit.hits.map(\.title), ["中文笔记"])
    }

    func testRebuildRedactsProtectedFilesWithoutExposingLinksOrSearchableTextAndBlocksLocateAndExpand() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-index-privacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Secret.md")
        let hiddenURL = root.appendingPathComponent("HiddenTarget.md")
        let secretBoardDir = root.appendingPathComponent("SecretBoard.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: secretBoardDir, withIntermediateDirectories: true)

        try Data("# Public\nLinks to [[Secret]] and [[SecretBoard]].\n".utf8).write(to: publicURL)
        try Data("# Secret Heading\nTopSecretBodyToken\n[[Public]]\n[[HiddenTarget]]\n".utf8).write(to: secretURL)
        try Data("# Hidden Target\n".utf8).write(to: hiddenURL)
        let boardDescriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "p1"), coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 300)))],
            layers: [],
            nodes: [
                LeafspanCanvasNode(
                    pageID: LeafspanInkPageID(rawValue: "p1"),
                    title: "TopSecretBoardText [[HiddenTarget]]",
                    x: 10,
                    y: 10
                )
            ]
        )
        let boardData = try JSONEncoder().encode(boardDescriptor)
        try boardData.write(to: secretBoardDir.appendingPathComponent("document.json"))

        let index = LeafspanWorkspaceIndex.rebuild(
            workspaceRoot: root,
            protectedFilePaths: [secretURL.path, secretBoardDir.path]
        )

        // Protected documents are retained only as redacted stubs so valid links from
        // unlocked notes do not trigger false broken-link warnings.
        let secretIndexed = try XCTUnwrap(index.document(at: "Secret.md"))
        XCTAssertTrue(secretIndexed.headings.isEmpty)
        XCTAssertTrue(secretIndexed.outgoingLinks.isEmpty)
        XCTAssertTrue(secretIndexed.searchableText.isEmpty)

        let boardIndexed = try XCTUnwrap(index.document(at: "SecretBoard.leafnote"))
        XCTAssertTrue(boardIndexed.outgoingLinks.isEmpty)
        XCTAssertTrue(boardIndexed.searchableText.isEmpty)

        XCTAssertTrue(index.brokenLinks(in: "Public.md").isEmpty)
        XCTAssertTrue(index.backlinks(to: "Public.md").isEmpty)
        XCTAssertTrue(index.backlinks(to: "HiddenTarget.md").isEmpty)

        // Body/heading search returns zero matches for protected documents, and locate
        // exclusion hides protected documents from title locate hits too.
        XCTAssertTrue(
            LeafspanDocumentLinkGraphBuilder.locateNodes(in: index, query: "TopSecretBodyToken").isEmpty
        )
        XCTAssertTrue(
            LeafspanDocumentLinkGraphBuilder.locateNodes(in: index, query: "TopSecretBoardText").isEmpty
        )
        let secretMatches = LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: index,
            query: "Secret",
            excludingRelativePaths: ["Secret.md", "SecretBoard.leafnote"]
        )
        XCTAssertEqual(secretMatches.map(\.relativePath), ["Public.md"])
        XCTAssertFalse(secretMatches.contains(where: { $0.relativePath == "Secret.md" || $0.relativePath == "SecretBoard.leafnote" }))

        // Centering graph directly on a protected note yields an empty graph.
        let centeredOnSecret = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "Secret.md",
            protectedRelativePaths: ["Secret.md", "SecretBoard.leafnote"]
        )
        XCTAssertTrue(centeredOnSecret.nodes.isEmpty)
        XCTAssertTrue(centeredOnSecret.edges.isEmpty)

        // Expanding a protected neighbor from an unlocked note never leaks 2-hop targets
        // and exposes no outgoing/incoming counts or expand affordance.
        let publicGraph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "Public.md",
            expandedPaths: ["Secret.md", "SecretBoard.leafnote"],
            protectedRelativePaths: ["Secret.md", "SecretBoard.leafnote"]
        )
        XCTAssertNil(publicGraph.nodes.first(where: { $0.relativePath == "HiddenTarget.md" }))
        let secretNode = try XCTUnwrap(publicGraph.nodes.first(where: { $0.relativePath == "Secret.md" }))
        XCTAssertEqual(secretNode.directionFromCenter, .outgoing)
        XCTAssertFalse(secretNode.canExpand)
        XCTAssertEqual(secretNode.outgoingCount, 0)
        XCTAssertEqual(secretNode.incomingCount, 0)
    }
}
