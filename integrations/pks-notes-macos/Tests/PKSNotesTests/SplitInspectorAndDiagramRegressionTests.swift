import AppKit
import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class SplitInspectorAndDiagramRegressionTests: XCTestCase {

    func testDiagramEscapePolicyDismissesOnlyPlainEscapeWithoutAlert() {
        XCTAssertTrue(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: LeafspanDiagramEscapePolicy.escapeKeyCode,
                modifierFlags: [],
                hasPresentedAlert: false
            )
        )
        XCTAssertTrue(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: LeafspanDiagramEscapePolicy.escapeKeyCode,
                modifierFlags: [.capsLock, .function],
                hasPresentedAlert: false
            )
        )
        XCTAssertFalse(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: LeafspanDiagramEscapePolicy.escapeKeyCode,
                modifierFlags: [.command],
                hasPresentedAlert: false
            )
        )
        XCTAssertFalse(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: LeafspanDiagramEscapePolicy.escapeKeyCode,
                modifierFlags: [.option],
                hasPresentedAlert: false
            )
        )
        XCTAssertFalse(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: 36, // Return
                modifierFlags: [],
                hasPresentedAlert: false
            )
        )
        XCTAssertFalse(
            LeafspanDiagramEscapePolicy.shouldDismiss(
                keyCode: LeafspanDiagramEscapePolicy.escapeKeyCode,
                modifierFlags: [],
                hasPresentedAlert: true
            )
        )
    }

    @MainActor
    func testSecondaryPaneRelationshipsAreNotOverwrittenByPrimarySelection() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-split-rel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let left = root.appendingPathComponent("left.md")
        let right = root.appendingPathComponent("right.md")
        let linksLeft = root.appendingPathComponent("links-left.md")
        let linksRight = root.appendingPathComponent("links-right.md")

        try "# Left\n".write(to: left, atomically: true, encoding: .utf8)
        try "# Right\n".write(to: right, atomically: true, encoding: .utf8)
        try "See [Left](left.md)\n".write(to: linksLeft, atomically: true, encoding: .utf8)
        try "See [Right](right.md)\n".write(to: linksRight, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openFile(left)

        // Wait until primary note is open.
        for _ in 0..<40 {
            if model.selected?.standardizedFileURL == left.standardizedFileURL, !model.loadingNote {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(model.selected?.standardizedFileURL, left.standardizedFileURL)

        // Load relationships for the secondary pane (right.md) while primary (left.md) stays selected.
        model.loadRelationships(for: right, draftText: "# Right\n")
        for _ in 0..<80 {
            if !model.loadingBacklinks,
               model.backlinks.map(\.source.lastPathComponent) == ["links-right.md"] {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(
            model.backlinks.map(\.source.lastPathComponent),
            ["links-right.md"],
            "Secondary pane inspector must show only backlinks targeting the secondary note."
        )

        // A stale primary-note refreshBacklinks call must not overwrite the secondary target.
        let presentation = WorkspaceRelationshipPresentationState()
        let coordinator = WorkspaceRelationshipCoordinator(presentation: presentation)
        let items = [left, right, linksLeft, linksRight].map { NoteItem(url: $0, children: nil) }
        let host = WorkspaceRelationshipCoordinator.Host(
            root: { root },
            selected: { left },
            previewPDF: { nil },
            previewLeafnote: { nil },
            previewImage: { nil },
            draft: { "# Left\n" },
            globalFileIndexReady: { false },
            globalFileIndexSnapshot: { nil },
            globalFileIndexRevision: { 1 },
            ensureGlobalFileIndex: { true },
            libraryProvider: { EmbeddedPKSSearchProvider() },
            message: { nil },
            setMessage: { _ in },
            openSourceLink: { _ in },
            requestMarkdownAnchor: { _, _ in },
            requestMarkdownAnchorIfNavigationStarted: { _, _ in },
            openFile: { _, _, _, _ in }
        )

        coordinator.loadBacklinks(for: right, host: host)
        // Simulate a direct stale scan for `left` (which is still `host.selected()`) while target is `right`.
        coordinator.refreshBacklinks(for: left, files: items, host: host)
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertFalse(
            presentation.backlinks.contains { $0.source.lastPathComponent == "links-left.md" },
            "A backlink scan for host.selected() must never publish when relationshipTargetURL points to another pane."
        )
    }

    func testMarkdownRevealBuildsLiveJumpRequestForTargetLine() {
        let note = URL(fileURLWithPath: "/tmp/example.md")
        let source = "# Title\n\n## Section A\nBody A\n\n## Section B\nBody B\n"
        let request = MarkdownEditorRevealRequest(
            note: note,
            target: .line(5),
            keepsMindMapVisible: true
        )

        let jump = request.liveJumpRequest(
            in: source,
            selectedNote: note,
            selectedNodeLine: 5,
            nextSequence: 7
        )
        let expectedRange = MarkdownOutline.lineRange(in: source, lineIndex: 5)
        XCTAssertEqual(jump?.utf16Offset, expectedRange?.location)
        XCTAssertEqual(jump?.length, expectedRange?.length)
        XCTAssertEqual(jump?.claimFocus, true)
        XCTAssertEqual(jump?.sequence, 7)

        // Mismatched note must not produce a jump request.
        XCTAssertNil(
            request.liveJumpRequest(
                in: source,
                selectedNote: URL(fileURLWithPath: "/tmp/other.md"),
                selectedNodeLine: 5,
                nextSequence: 8
            )
        )
    }

    func testInspectorRelationshipCenterURLPrefersInspectedDocumentOverPrimarySelection() {
        let primary = URL(fileURLWithPath: "/tmp/primary.md")
        let secondary = URL(fileURLWithPath: "/tmp/secondary.md")
        let pdf = URL(fileURLWithPath: "/tmp/paper.pdf")

        XCTAssertEqual(
            LocalRelationshipGraphView.resolvedCenterURL(
                inspectedDocumentURL: secondary,
                inspectedPDFURL: nil,
                selectedURL: primary
            ),
            secondary
        )
        XCTAssertEqual(
            LocalRelationshipGraphView.resolvedCenterURL(
                inspectedDocumentURL: nil,
                inspectedPDFURL: pdf,
                selectedURL: primary
            ),
            pdf
        )
        XCTAssertEqual(
            LocalRelationshipGraphView.resolvedCenterURL(
                inspectedDocumentURL: nil,
                inspectedPDFURL: nil,
                selectedURL: primary
            ),
            primary
        )
    }

    func testLocalRelationshipGraphRemainsVisibleForFocusedEmptyGraphAndInsetsNodes() {
        let emptyGraph = LeafspanDocumentLinkGraph(
            workspaceRootPath: "/tmp/vault",
            indexRevision: 1,
            centerRelativePath: "isolated.md",
            nodes: [],
            edges: [],
            brokenLinks: [],
            ambiguousLinks: []
        )
        XCTAssertFalse(
            LocalRelationshipGraphView.shouldShowSection(
                graph: emptyGraph,
                showLocateSearch: false,
                hasFocusedOverride: false,
                hasBrokenLinkError: false
            )
        )
        XCTAssertTrue(
            LocalRelationshipGraphView.shouldShowSection(
                graph: emptyGraph,
                showLocateSearch: false,
                hasFocusedOverride: true,
                hasBrokenLinkError: false
            ),
            "Focusing an isolated note from Locate must keep the header and Reset button visible"
        )
        XCTAssertTrue(
            LocalRelationshipGraphView.shouldShowSection(
                graph: emptyGraph,
                showLocateSearch: true,
                hasFocusedOverride: false,
                hasBrokenLinkError: false
            )
        )
        XCTAssertFalse(
            LocalRelationshipGraphView.shouldShowSection(
                graph: nil,
                showLocateSearch: true,
                hasFocusedOverride: true,
                hasBrokenLinkError: false
            )
        )

        let inspectorSize = CGSize(width: 260, height: 205)
        let leftEdge = LocalRelationshipGraphView.canvasPoint(for: CGPoint(x: 0.06, y: 0.5), in: inspectorSize)
        let rightEdge = LocalRelationshipGraphView.canvasPoint(for: CGPoint(x: 0.94, y: 0.5), in: inspectorSize)
        XCTAssertGreaterThanOrEqual(leftEdge.x, 40)
        XCTAssertLessThanOrEqual(rightEdge.x, inspectorSize.width - 40)
    }

    func testLocalRelationshipGraphDisplaysAmbiguousOnlyGraphAndPreservesCandidateAnchor() {
        let ambiguousOnlyGraph = LeafspanDocumentLinkGraph(
            workspaceRootPath: "/tmp/vault",
            indexRevision: 1,
            centerRelativePath: "index.md",
            nodes: [],
            edges: [],
            brokenLinks: [],
            ambiguousLinks: [
                LeafspanResolvedLink(
                    sourceRelativePath: "index.md",
                    link: LeafspanIndexedLink(
                        rawTarget: "Meeting#Action",
                        targetPathComponent: "Meeting",
                        headingAnchor: "Action",
                        displayLabel: nil,
                        lineNumber: 3,
                        contextSnippet: "[[Meeting#Action]]",
                        sourceKind: .wikilink
                    ),
                    status: .ambiguous(candidates: ["Work/Meeting.md", "Personal/Meeting.md"])
                )
            ]
        )

        XCTAssertTrue(
            LocalRelationshipGraphView.shouldShowSection(
                graph: ambiguousOnlyGraph,
                showLocateSearch: false,
                hasFocusedOverride: false,
                hasBrokenLinkError: false
            )
        )
        XCTAssertEqual(
            LocalRelationshipGraphView.candidateLinkTarget(
                candidateRelativePath: "Work/Meeting.md",
                headingAnchor: "Action"
            ),
            "Work/Meeting.md#Action"
        )
        XCTAssertNil(
            LocalRelationshipGraphView.candidateLinkTarget(
                candidateRelativePath: "Work/Meeting.md",
                headingAnchor: nil
            )
        )
        XCTAssertNil(
            LocalRelationshipGraphView.candidateLinkTarget(
                candidateRelativePath: "Work/Meeting.md",
                headingAnchor: ""
            )
        )
    }

    func testFlowchartAsyncCreationGuardDetectsWorkspaceAndNoteSwitches() {
        let rootA = URL(fileURLWithPath: "/tmp/ws-a", isDirectory: true)
        let rootB = URL(fileURLWithPath: "/tmp/ws-b", isDirectory: true)
        let noteA = rootA.appendingPathComponent("Alpha.md")
        let noteB = rootA.appendingPathComponent("Beta.md")

        XCTAssertTrue(FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: rootA, expectedRoot: rootA))
        XCTAssertFalse(FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: rootB, expectedRoot: rootA))
        XCTAssertFalse(FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: nil, expectedRoot: rootA))

        XCTAssertTrue(FlowchartAsyncCreationGuard.isSameNote(currentSelected: noteA, expectedSelected: noteA))
        XCTAssertFalse(FlowchartAsyncCreationGuard.isSameNote(currentSelected: noteB, expectedSelected: noteA))
        XCTAssertFalse(FlowchartAsyncCreationGuard.isSameNote(currentSelected: nil, expectedSelected: noteA))
        XCTAssertTrue(FlowchartAsyncCreationGuard.isSameNote(currentSelected: nil, expectedSelected: nil))
    }

    @MainActor
    func testCreateNewWhiteboardAbortsSelectionAndRefreshOnWorkspaceSwitch() async throws {
        let rootA = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-wb-a-\(UUID().uuidString)", isDirectory: true)
        let rootB = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-wb-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(rootA))

        let createTask = Task { @MainActor in
            await model.createNewWhiteboard(named: "StaleBoard", in: rootA)
        }
        await Task.yield()
        XCTAssertTrue(model.openWorkspace(rootB))
        let staleResult = await createTask.value
        XCTAssertNil(staleResult)
        XCTAssertEqual(model.root?.standardizedFileURL, rootB.standardizedFileURL)
        XCTAssertNil(model.selected)
    }
}
