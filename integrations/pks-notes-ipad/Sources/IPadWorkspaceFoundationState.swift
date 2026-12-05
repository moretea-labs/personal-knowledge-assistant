import LeafspanShared
import SwiftUI

@MainActor
final class IPadWorkspaceFoundationState: ObservableObject {
    @Published private(set) var interaction = LeafspanWorkspaceInteractionState()
    @Published private(set) var sessions: [String: LeafspanDocumentSessionState] = [:]

    var isContentFocused: Bool {
        interaction.layout == .focus || interaction.navigation == .hidden
    }

    var isSplit: Bool {
        interaction.layout == .split && interaction.companionDocumentID != nil
    }

    func activatePrimary(_ document: LeafspanDocument?) {
        interaction.primaryDocumentID = document?.id
        interaction.focusedPane = .primary
        guard let document else { return }
        ensureSession(for: document)
    }

    func activateCompanion(_ document: LeafspanDocument?) {
        interaction.companionDocumentID = document?.id
        guard let document else {
            if interaction.layout == .split {
                interaction.layout = .browse
            }
            return
        }
        ensureSession(for: document)
        interaction.layout = .split
        interaction.focusedPane = .companion
        interaction.navigation = .hidden
    }

    func setStudyModeActive(_ active: Bool) {
        if active {
            interaction.layout = .split
            interaction.navigation = .hidden
            interaction.focusedPane = .primary
        } else {
            interaction.layout = .browse
            interaction.navigation = .shown
            interaction.focusedPane = .primary
            interaction.companionDocumentID = nil
        }
    }

    func focusPrimary() {
        interaction.layout = .focus
        interaction.navigation = .hidden
        interaction.focusedPane = .primary
    }

    func showNavigation() {
        interaction.layout = .browse
        interaction.navigation = .shown
        interaction.focusedPane = .primary
    }

    func updateSession(
        document: LeafspanDocument,
        _ update: (inout LeafspanDocumentSessionState) -> Void
    ) {
        var session = sessions[document.id]
            ?? LeafspanDocumentSessionState(documentID: document.id, kind: document.kind)
        update(&session)
        sessions[document.id] = session
    }

    func session(for document: LeafspanDocument) -> LeafspanDocumentSessionState {
        ensureSession(for: document)
        return sessions[document.id]!
    }

    private func ensureSession(for document: LeafspanDocument) {
        guard sessions[document.id] == nil else { return }
        sessions[document.id] = LeafspanDocumentSessionState(
            documentID: document.id,
            kind: document.kind
        )
    }
}
