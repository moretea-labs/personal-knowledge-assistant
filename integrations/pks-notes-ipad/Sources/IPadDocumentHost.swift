import LeafspanShared
import SwiftUI

struct IPadDocumentHost: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var onStudyModeChange: ((Bool) -> Void)? = nil

    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var showsAppearancePopover = false

    var body: some View {
        LeafspanDocumentDetail(
            document: document,
            workspaceRoot: workspaceRoot,
            initialPresentationMode: currentPresentationMode,
            onPresentationModeChange: updatePresentationMode,
            onStudyModeChange: onStudyModeChange
        )
        .background(appearance.theme.canvas)
        .navigationTitle(document?.name ?? "Leafspan")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: document?.id) {
            foundation.activatePrimary(document)
        }
        .toolbar {
            if document != nil, !foundation.isSplit {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if foundation.isContentFocused {
                                foundation.showNavigation()
                            } else {
                                foundation.focusPrimary()
                            }
                        }
                    } label: {
                        Image(
                            systemName: foundation.isContentFocused
                                ? "sidebar.left"
                                : "arrow.up.left.and.arrow.down.right"
                        )
                        .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(
                        foundation.isContentFocused
                            ? String(localized: "Show Navigation")
                            : String(localized: "Focus Document")
                    )
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsAppearancePopover.toggle()
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel(String(localized: "Appearance"))
                .popover(isPresented: $showsAppearancePopover) {
                    IPadAppearancePopover()
                        .environmentObject(appearance)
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
