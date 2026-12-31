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

    @MainActor
    func testMacLinkRepairSessionCoordinatorFlushesDirtySecondaryAndReloadsUnmodifiedOnRewrite() async throws {
        let rawRootA = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-link-sync-a-\(UUID().uuidString)", isDirectory: true)
        let rawRootB = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-link-sync-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rawRootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rawRootA)
            try? FileManager.default.removeItem(at: rawRootB)
        }
        let rootA = rawRootA.resolvingSymlinksInPath().standardizedFileURL
        let rootB = rawRootB.resolvingSymlinksInPath().standardizedFileURL

        let sourceURL = rootA.appendingPathComponent("Source.md")
        let targetURL = rootA.appendingPathComponent("Target.md")
        try "Initial [[OldTarget]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        try "# Target\n".write(to: targetURL, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(rootA))

        let session = DocumentSession(fileURL: sourceURL, draft: "Initial [[OldTarget]]\n")
        session.updateDraft("Edited [[OldTarget]]\n")
        XCTAssertTrue(session.isDirty)
        model.secondarySessionRegistry.register(session, for: ObjectIdentifier(session))

        let mismatchedError = await MacLinkRepairSessionCoordinator.prepareForLinkRepair(
            at: sourceURL,
            expectedRoot: rootB,
            model: model,
            language: .english
        )
        XCTAssertNotNil(mismatchedError)

        let prepareError = await MacLinkRepairSessionCoordinator.prepareForLinkRepair(
            at: sourceURL,
            expectedRoot: rootA,
            model: model,
            language: .english
        )
        XCTAssertNil(prepareError)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "Edited [[OldTarget]]\n")

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: rootA)
        let rewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: sourceURL,
            workspaceRoot: rootA,
            matchingRawTarget: "OldTarget",
            toRelativePath: "Target.md",
            index: index,
            preferFolderQualified: false
        )
        XCTAssertEqual(rewritten?.markdown, "Edited [[Target]]\n")

        final class ObservedSaveURLBox: @unchecked Sendable {
            var url: URL?
        }
        let observedBox = ObservedSaveURLBox()
        let token = NotificationCenter.default.addObserver(
            forName: .leafspanMacMarkdownDidSave,
            object: nil,
            queue: .main
        ) { note in
            if let url = note.object as? URL {
                MainActor.assumeIsolated {
                    observedBox.url = url
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        await MacLinkRepairSessionCoordinator.syncAfterLinkRewrite(
            at: sourceURL,
            expectedRoot: rootA,
            model: model
        )

        XCTAssertEqual(observedBox.url?.standardizedFileURL, sourceURL.standardizedFileURL)
        XCTAssertEqual(session.draft, "Edited [[Target]]\n")
        XCTAssertFalse(session.isDirty)
    }

    @MainActor
    func testMacVaultLinkHealthGatingAndContainedPathResolution() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-link-health-mac-\(UUID().uuidString)", isDirectory: true)
        let outside = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-link-health-out-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let sourceURL = notesDir.appendingPathComponent("Index.md")
        try "[[MissingNote]] [[Board.leafnote]] [[Paper.pdf]]\n".write(to: sourceURL, atomically: true, encoding: .utf8)

        let outsideFile = outside.appendingPathComponent("Leak.md")
        try "# Leak\n".write(to: outsideFile, atomically: true, encoding: .utf8)
        let symlinkFile = notesDir.appendingPathComponent("LinkedOutside.md")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: outsideFile)

        XCTAssertNotNil(
            LeafspanDocumentLinkGraphLayout.containedDocumentURL(
                forRelativePath: "Notes/Index.md",
                in: root
            )
        )
        XCTAssertNil(
            LeafspanDocumentLinkGraphLayout.containedDocumentURL(
                forRelativePath: "../Leak.md",
                in: root
            )
        )
        XCTAssertNil(
            LeafspanDocumentLinkGraphLayout.containedDocumentURL(
                forRelativePath: "Notes/LinkedOutside.md",
                in: root
            )
        )

        XCTAssertTrue(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "MissingNote",
                sourceRelativePath: "Notes/Index.md",
                workspaceRoot: root
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "Board.leafnote",
                sourceRelativePath: "Notes/Index.md",
                workspaceRoot: root
            )
        )
        XCTAssertFalse(
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: "Paper.pdf",
                sourceRelativePath: "Notes/Index.md",
                workspaceRoot: root
            )
        )

        // Uncontained source relative path or nil root must return an explicit error instead of nil.
        let escapedOutcome = LocalRelationshipGraphView.createMissingNoteOnDisk(
            sourceRelativePath: "../Leak.md",
            rawTarget: "MissingNote",
            in: root,
            language: .english
        )
        XCTAssertNil(escapedOutcome.createdURL)
        XCTAssertNotNil(escapedOutcome.errorMessage)

        let nilRootOutcome = LocalRelationshipGraphView.createMissingNoteOnDisk(
            sourceRelativePath: "Notes/Index.md",
            rawTarget: "MissingNote",
            in: nil,
            language: .english
        )
        XCTAssertNil(nilRootOutcome.createdURL)
        XCTAssertNotNil(nilRootOutcome.errorMessage)

        let validOutcome = LocalRelationshipGraphView.createMissingNoteOnDisk(
            sourceRelativePath: "Notes/Index.md",
            rawTarget: "MissingNote",
            in: root,
            language: .english
        )
        XCTAssertEqual(
            validOutcome.createdURL?.standardizedFileURL,
            notesDir.appendingPathComponent("MissingNote.md").resolvingSymlinksInPath().standardizedFileURL
        )
        XCTAssertNil(validOutcome.errorMessage)

        let indexedAfter = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        let candidates = LeafspanDocumentLinkRepair.relinkCandidates(
            in: indexedAfter,
            query: "MissingNote",
            limit: 6
        )
        XCTAssertEqual(candidates.first?.relativePath, "Notes/MissingNote.md")

        let filteredProtected = LeafspanDocumentLinkRepair.relinkCandidates(
            in: indexedAfter,
            query: "MissingNote",
            limit: 6,
            excludingRelativePaths: ["Notes/MissingNote.md"]
        )
        XCTAssertFalse(filteredProtected.contains(where: { $0.relativePath == "Notes/MissingNote.md" }))
    }

    func testMacVaultLinkHealthTriageStateClearsStaleFeedbackTogglesRelinkAndIsolatesInlineErrors() {
        let brokenItem = LeafspanResolvedLink(
            sourceRelativePath: "Notes/Index.md",
            link: LeafspanIndexedLink(
                rawTarget: "Folder/MissingTarget#Section",
                targetPathComponent: "Folder/MissingTarget",
                headingAnchor: "Section",
                displayLabel: nil,
                lineNumber: 4,
                contextSnippet: "[[Folder/MissingTarget#Section]]",
                sourceKind: .wikilink
            ),
            status: .broken(rawTarget: "Folder/MissingTarget#Section")
        )
        var triage = MacVaultLinkHealthSheet.TriageState()
        triage.actionFeedback = "Created note"
        triage.actionIsError = true

        // Opening Relink clears stale feedback and populates suggested query stem.
        triage.toggleRelink(for: brokenItem)
        XCTAssertEqual(triage.relinkTarget, brokenItem)
        XCTAssertEqual(triage.relinkSearchQuery, "MissingTarget")
        XCTAssertNil(triage.actionFeedback)
        XCTAssertFalse(triage.actionIsError)

        // Clicking Relink on the active row toggles it closed and clears search query.
        triage.relinkSearchQuery = "CustomFilter"
        triage.toggleRelink(for: brokenItem)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")

        // Cancel clears active relink target and query.
        triage.toggleRelink(for: brokenItem)
        triage.relinkSearchQuery = "ManualQuery"
        triage.cancelRelink()
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")

        // Switching tabs clears active relink target, query, and stale feedback.
        triage.toggleRelink(for: brokenItem)
        triage.actionFeedback = "Relink failed"
        triage.actionIsError = true
        triage.selectTab(.ambiguous)
        XCTAssertEqual(triage.selectedTab, .ambiguous)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")
        XCTAssertNil(triage.actionFeedback)
        XCTAssertFalse(triage.actionIsError)

        // Reconciling broken links drops both relinkTarget and relinkSearchQuery once resolved.
        triage.selectTab(.broken)
        triage.toggleRelink(for: brokenItem)
        triage.reconcileBrokenLinks([])
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")

        // Failed create/rewrite preserves active relink context while surfacing error feedback;
        // successful create/rewrite clears relinkTarget and query.
        triage.toggleRelink(for: brokenItem)
        triage.relinkSearchQuery = "KeepQuery"
        triage.recordCreatedMissingNote(for: brokenItem, error: "Disk full", successMessage: "Created")
        XCTAssertEqual(triage.relinkTarget, brokenItem)
        XCTAssertEqual(triage.relinkSearchQuery, "KeepQuery")
        XCTAssertEqual(triage.actionFeedback, "Disk full")
        XCTAssertTrue(triage.actionIsError)

        triage.recordCreatedMissingNote(for: brokenItem, error: nil, successMessage: "Created")
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")
        XCTAssertEqual(triage.actionFeedback, "Created")
        XCTAssertFalse(triage.actionIsError)

        triage.toggleRelink(for: brokenItem)
        triage.relinkSearchQuery = "TargetQuery"
        triage.recordRewriteOutcome(error: "Locked", successMessage: "Relinked", clearRelinkTarget: true)
        XCTAssertEqual(triage.relinkTarget, brokenItem)
        XCTAssertEqual(triage.relinkSearchQuery, "TargetQuery")
        XCTAssertEqual(triage.actionFeedback, "Locked")
        XCTAssertTrue(triage.actionIsError)

        triage.recordRewriteOutcome(error: nil, successMessage: "Relinked", clearRelinkTarget: true)
        XCTAssertNil(triage.relinkTarget)
        XCTAssertEqual(triage.relinkSearchQuery, "")
        XCTAssertEqual(triage.actionFeedback, "Relinked")
        XCTAssertFalse(triage.actionIsError)

        // Filtered empty states distinguish "no matches" from a clean vault across languages.
        XCTAssertEqual(
            MacVaultLinkHealthSheet.emptyStateTitle(for: .broken, isFiltered: true, language: .english),
            "No matching broken links"
        )
        XCTAssertEqual(
            MacVaultLinkHealthSheet.emptyStateTitle(for: .broken, isFiltered: false, language: .english),
            "No broken links"
        )
        XCTAssertEqual(
            MacVaultLinkHealthSheet.emptyStateTitle(for: .ambiguous, isFiltered: true, language: .simplifiedChinese),
            "没有匹配的歧义链接"
        )
        XCTAssertEqual(
            MacVaultLinkHealthSheet.emptyStateTitle(for: .orphans, isFiltered: true, language: .japanese),
            "一致する孤立ノートはありません"
        )

        // Modal sheet Create failures must not overwrite Inspector inline error state.
        XCTAssertEqual(
            LocalRelationshipGraphView.resolvedInlineCreationError(
                current: "Existing inline error",
                outcomeError: "Modal sheet error",
                reportErrorInline: false
            ),
            "Existing inline error"
        )
        XCTAssertEqual(
            LocalRelationshipGraphView.resolvedInlineCreationError(
                current: "Existing inline error",
                outcomeError: "New inline error",
                reportErrorInline: true
            ),
            "New inline error"
        )
        XCTAssertNil(
            LocalRelationshipGraphView.resolvedInlineCreationError(
                current: "Existing inline error",
                outcomeError: nil,
                reportErrorInline: true
            )
        )
    }

    func testLocalRelationshipGraphProtectedPathRedactionParity() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanMacGraphPrivacyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let centerURL = root.appendingPathComponent("Index.md")
        let publicURL = root.appendingPathComponent("Public.md")
        let secretURL = root.appendingPathComponent("Private/Secret.md")
        try FileManager.default.createDirectory(at: secretURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "See [[Public]] and [[Secret]] and [[Missing]].".write(to: centerURL, atomically: true, encoding: .utf8)
        try "# Public\nBack to [[Index]].".write(to: publicURL, atomically: true, encoding: .utf8)
        try "# Secret\nConfidential [[Index]] and [[SecretBroken]].".write(to: secretURL, atomically: true, encoding: .utf8)

        let protectedFilePaths: Set<String> = [secretURL.standardizedFileURL.path]
        let protectedRel = LocalRelationshipGraphView.protectedRelativePaths(
            for: protectedFilePaths,
            workspaceRoot: root
        )
        XCTAssertEqual(protectedRel, ["Private/Secret.md"])

        let index = LeafspanWorkspaceIndex.rebuild(
            workspaceRoot: root,
            protectedFilePaths: protectedFilePaths
        )
        let graph = LeafspanDocumentLinkGraphBuilder.build(
            from: index,
            centeredAt: "Index.md",
            protectedRelativePaths: protectedRel
        )
        XCTAssertFalse(graph.nodes.contains(where: { $0.relativePath == "Private/Secret.md" }))
        XCTAssertTrue(graph.nodes.contains(where: { $0.relativePath == "Public.md" }))

        let located = LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: index,
            query: "Secret",
            limit: 6,
            excludingRelativePaths: protectedRel
        )
        XCTAssertTrue(located.isEmpty)

        let relink = LeafspanDocumentLinkRepair.relinkCandidates(
            in: index,
            query: "Secret",
            limit: 6,
            excludingRelativePaths: protectedRel
        )
        XCTAssertTrue(relink.isEmpty)

        let health = LeafspanDocumentLinkGraphBuilder.vaultLinkHealth(
            from: index,
            protectedRelativePaths: protectedRel
        )
        XCTAssertFalse(health.brokenLinks.contains(where: { $0.sourceRelativePath == "Private/Secret.md" }))
    }
}
