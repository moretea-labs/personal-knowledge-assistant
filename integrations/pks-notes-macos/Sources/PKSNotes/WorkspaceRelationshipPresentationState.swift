import Combine

/// Relationship-only presentation state.
///
/// NotesModel keeps scan/index/search authority. This object owns only the UI
/// results/progress so backlink and related-note updates do not invalidate the
/// entire NotesWindow through NotesModel.objectWillChange.
@MainActor
final class WorkspaceRelationshipPresentationState: ObservableObject {
    @Published var backlinks: [NoteBacklink] = []
    @Published var loadingBacklinks = false
    @Published var backlinkSkippedCloudFiles = 0
    @Published var relatedHits: [SearchHit] = []
    @Published var loadingRelated = false
    @Published var relatedError: String?
}
