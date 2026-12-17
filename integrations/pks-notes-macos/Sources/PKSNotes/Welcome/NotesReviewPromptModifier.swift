import AppKit
import LeafspanShared
import StoreKit
import SwiftUI

struct NotesReviewPromptModifier: ViewModifier {
    let editorFocused: Bool
    let buildReadiness: (_ hasCompletedInitialLaunch: Bool, _ isActiveScene: Bool, _ isTextInputFirstResponder: Bool) -> AppReviewPromptPolicy.PresentationReadiness

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.requestReview) private var requestReview
    @State private var hasCompletedInitialReviewLaunch = false
    @State private var reviewPromptTask: Task<Void, Never>?

    private var isTextInputFirstResponder: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView || responder is NSText
    }

    private var reviewPresentationReadiness: AppReviewPromptPolicy.PresentationReadiness {
        buildReadiness(
            hasCompletedInitialReviewLaunch,
            controlActiveState == .key && NSApp.isActive,
            isTextInputFirstResponder
        )
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                guard controlActiveState == .key else { return }
                if hasCompletedInitialReviewLaunch {
                    scheduleReviewConsideration()
                } else {
                    hasCompletedInitialReviewLaunch = true
                }
            }
            .onChange(of: editorFocused) { _, focused in
                if focused {
                    reviewPromptTask?.cancel()
                } else if hasCompletedInitialReviewLaunch {
                    scheduleReviewConsideration()
                }
            }
            .onDisappear {
                reviewPromptTask?.cancel()
            }
    }

    private func scheduleReviewConsideration() {
        reviewPromptTask?.cancel()
        reviewPromptTask = Task { @MainActor in
            await considerReviewAtNaturalPause()
        }
    }

    private func considerReviewAtNaturalPause() async {
        guard AppReviewPromptPolicy.shared.canRequestNow(when: reviewPresentationReadiness) else {
            return
        }

        do {
            try await Task.sleep(for: .seconds(2))
        } catch {
            return
        }

        guard !Task.isCancelled,
              AppReviewPromptPolicy.shared.claimRequestIfEligible(
                  when: reviewPresentationReadiness
              ) else {
            return
        }

        requestReview()
    }
}
