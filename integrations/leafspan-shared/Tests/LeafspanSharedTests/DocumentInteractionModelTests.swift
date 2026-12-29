import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentInteractionModelTests: XCTestCase {
    func testDocumentKindCapabilitiesMatchExpectedMatrix() {
        XCTAssertEqual(
            LeafspanDocumentKind.markdown.capabilities,
            [.read, .edit, .search, .outline, .linkNavigation, .companion, .export]
        )
        XCTAssertEqual(
            LeafspanDocumentKind.pdf.capabilities,
            [.read, .search, .zoom, .linkNavigation, .companion, .annotate, .export]
        )
        XCTAssertEqual(
            LeafspanDocumentKind.image.capabilities,
            [.read, .zoom, .export]
        )
        XCTAssertEqual(
            LeafspanDocumentKind.mindMap.capabilities,
            [.read, .edit, .zoom, .objectSelection, .export]
        )
        XCTAssertEqual(
            LeafspanDocumentKind.handwritten.capabilities,
            [.read, .edit, .ink, .objectSelection, .zoom, .companion, .export]
        )
        XCTAssertTrue(LeafspanDocumentKind.folder.capabilities.isEmpty)
        XCTAssertTrue(LeafspanDocumentKind.other.capabilities.isEmpty)
    }

    func testDocumentKindDefaultPresentationModes() {
        XCTAssertEqual(LeafspanDocumentKind.markdown.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.pdf.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.image.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.mindMap.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.folder.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.other.defaultPresentationMode, .read)
        XCTAssertEqual(LeafspanDocumentKind.handwritten.defaultPresentationMode, .write)
    }

    func testDocumentKindSupportsVersionHistoryExcludesPackagesAndFolders() {
        XCTAssertTrue(LeafspanDocumentKind.markdown.supportsVersionHistory)
        XCTAssertTrue(LeafspanDocumentKind.pdf.supportsVersionHistory)
        XCTAssertTrue(LeafspanDocumentKind.image.supportsVersionHistory)
        XCTAssertTrue(LeafspanDocumentKind.mindMap.supportsVersionHistory)
        XCTAssertTrue(LeafspanDocumentKind.other.supportsVersionHistory)
        XCTAssertFalse(LeafspanDocumentKind.handwritten.supportsVersionHistory)
        XCTAssertFalse(LeafspanDocumentKind.folder.supportsVersionHistory)
    }

    func testInputPolicyNotebookDefaults() {
        let policy = LeafspanInputPolicy.notebookDefault
        XCTAssertEqual(policy.pencilTool, .none)
        XCTAssertTrue(policy.fingerNavigates)
        XCTAssertFalse(policy.fingerDraws)
        XCTAssertTrue(policy.keyboardEditsText)
        XCTAssertTrue(policy.trackpadSelects)
    }

    func testSessionStateUsesKindDefaultPresentationModeAndAllowsExplicitOverride() {
        let handwritten = LeafspanDocumentSessionState(
            documentID: "doc-ink",
            kind: .handwritten
        )
        XCTAssertEqual(handwritten.presentationMode, .write)
        XCTAssertEqual(handwritten.viewport, LeafspanDocumentViewportState(page: nil, scrollAnchor: nil, zoom: 1, offsetX: 0, offsetY: 0))
        XCTAssertNil(handwritten.selectedObjectID)
        XCTAssertEqual(handwritten.activeTool, .none)

        let markdown = LeafspanDocumentSessionState(
            documentID: "doc-md",
            kind: .markdown,
            presentationMode: .edit,
            viewport: LeafspanDocumentViewportState(page: 2, scrollAnchor: "sec-1", zoom: 1.5, offsetX: 12, offsetY: 24),
            selectedObjectID: "obj-7",
            activeTool: .text
        )
        XCTAssertEqual(markdown.presentationMode, .edit)
        XCTAssertEqual(markdown.viewport.page, 2)
        XCTAssertEqual(markdown.viewport.scrollAnchor, "sec-1")
        XCTAssertEqual(markdown.viewport.zoom, 1.5)
        XCTAssertEqual(markdown.viewport.offsetX, 12)
        XCTAssertEqual(markdown.viewport.offsetY, 24)
        XCTAssertEqual(markdown.selectedObjectID, "obj-7")
        XCTAssertEqual(markdown.activeTool, .text)
    }

    func testWorkspaceActiveDocumentIDFollowsFocusedPaneWithCompanionFallback() {
        var state = LeafspanWorkspaceInteractionState(
            focusedPane: .primary,
            primaryDocumentID: "primary-1",
            companionDocumentID: nil
        )
        XCTAssertEqual(state.activeDocumentID, "primary-1")

        state.focusedPane = .companion
        XCTAssertEqual(state.activeDocumentID, "primary-1")

        state.companionDocumentID = "companion-2"
        XCTAssertEqual(state.activeDocumentID, "companion-2")

        state.focusedPane = .primary
        XCTAssertEqual(state.activeDocumentID, "primary-1")

        state.primaryDocumentID = nil
        state.companionDocumentID = nil
        state.focusedPane = .companion
        XCTAssertNil(state.activeDocumentID)
    }

    func testInspectorSetToggleCloseAndPresentationChecks() {
        var state = LeafspanWorkspaceInteractionState(
            focusedPane: .primary,
            inspector: .none,
            primaryDocumentID: "doc-a",
            companionDocumentID: "doc-b"
        )
        XCTAssertFalse(state.isInspectorPresented(.none, for: nil))
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-a"))

        state.toggleInspector(.outline)
        XCTAssertEqual(state.inspector, .outline)
        XCTAssertTrue(state.isInspectorPresented(.outline, for: nil))
        XCTAssertTrue(state.isInspectorPresented(.outline, for: "doc-a"))
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-b"))
        XCTAssertFalse(state.isInspectorPresented(.relationships, for: "doc-a"))
        XCTAssertFalse(state.isInspectorPresented(.none, for: "doc-a"))

        state.toggleInspector(.relationships)
        XCTAssertEqual(state.inspector, .relationships)
        XCTAssertTrue(state.isInspectorPresented(.relationships, for: "doc-a"))

        state.focusedPane = .companion
        XCTAssertFalse(state.isInspectorPresented(.relationships, for: "doc-a"))
        XCTAssertTrue(state.isInspectorPresented(.relationships, for: "doc-b"))

        state.toggleInspector(.relationships)
        XCTAssertEqual(state.inspector, .none)

        state.setInspector(.properties)
        XCTAssertEqual(state.inspector, .properties)
        state.closeInspector()
        XCTAssertEqual(state.inspector, .none)
    }

    func testCodableRoundTripForSessionAndWorkspaceStates() throws {
        let session = LeafspanDocumentSessionState(
            documentID: "note-42",
            kind: .pdf,
            presentationMode: .annotate,
            viewport: LeafspanDocumentViewportState(page: 5, scrollAnchor: nil, zoom: 2.0, offsetX: -10, offsetY: 45),
            selectedObjectID: "hl-9",
            activeTool: .highlighter
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let decodedSession = try decoder.decode(
            LeafspanDocumentSessionState.self,
            from: encoder.encode(session)
        )
        XCTAssertEqual(decodedSession, session)

        let workspace = LeafspanWorkspaceInteractionState(
            layout: .split,
            navigation: .hidden,
            focusedPane: .companion,
            inspector: .outline,
            primaryDocumentID: "primary",
            companionDocumentID: "companion",
            inputPolicy: LeafspanInputPolicy(
                pencilTool: .pen,
                fingerNavigates: false,
                fingerDraws: true,
                keyboardEditsText: false,
                trackpadSelects: true
            )
        )
        let decodedWorkspace = try decoder.decode(
            LeafspanWorkspaceInteractionState.self,
            from: encoder.encode(workspace)
        )
        XCTAssertEqual(decodedWorkspace, workspace)
    }
}
