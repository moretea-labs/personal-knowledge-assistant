import LeafspanShared
import SwiftUI

struct IPadDocumentHost: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var onStudyModeChange: ((Bool) -> Void)? = nil

    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState

    var body: some View {
        LeafspanDocumentDetail(
            document: document,
            workspaceRoot: workspaceRoot,
            initialPresentationMode: currentPresentationMode,
            onPresentationModeChange: updatePresentationMode,
            onStudyModeChange: onStudyModeChange
        )
        .navigationTitle(document?.name ?? "Leafspan")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: document?.id) {
            foundation.activatePrimary(document)
        }
        .toolbar {
            if document != nil, !foundation.isSplit {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if foundation.isContentFocused {
                            foundation.showNavigation()
                        } else {
                            foundation.focusPrimary()
                        }
                    } label: {
                        Image(
                            systemName: foundation.isContentFocused
                                ? "sidebar.left"
                                : "rectangle.inset.filled"
                        )
                        .frame(
                            width: 44,
                            height: 44
                        )
                    }
                    .accessibilityLabel(
                        foundation.isContentFocused
                            ? String(localized: "Show Navigation")
                            : String(localized: "Focus Document")
                    )
                }
            }
        }
    }

    private var currentPresentationMode: LeafspanDocumentPresentationMode? {
        guard let document else { return nil }
        return foundation.session(for: document).presentationMode
    }

    private func updatePresentationMode(
        _ mode: LeafspanDocumentPresentationMode
    ) {
        guard let document else { return }
        foundation.updateSession(document: document) { session in
            session.presentationMode = mode
        }
    }
}
