import Foundation
import Combine

/// Search-only presentation state.
///
/// NotesModel keeps query ownership because query text participates in navigation
/// and stale-result guards, but result/progress publication is isolated here so
/// asynchronous search updates do not invalidate the entire NotesWindow.
@MainActor
final class WorkspaceSearchPresentationState: ObservableObject {
    @Published var query = ""
    @Published var hits: [SearchHit] = []
    @Published var searching = false
    @Published var searchStatus = ""
    @Published var searchFailed = false
}
