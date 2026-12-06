import Combine

/// Document-content-only observation boundary.
///
/// NotesModel remains the document/file/save authority. This object publishes only
/// the high-frequency Markdown presentation values so typing can invalidate the
/// document surface without broadcasting every character through NotesModel.
@MainActor
final class WorkspaceDocumentContentState: ObservableObject {
    private(set) var draft = ""
    private(set) var revision: UInt64 = 0
    private(set) var isDirty = false
    private(set) var autoSavePending = false

    func update(
        draft: String,
        revision: UInt64,
        isDirty: Bool,
        autoSavePending: Bool
    ) {
        guard self.draft != draft
                || self.revision != revision
                || self.isDirty != isDirty
                || self.autoSavePending != autoSavePending else { return }
        objectWillChange.send()
        self.draft = draft
        self.revision = revision
        self.isDirty = isDirty
        self.autoSavePending = autoSavePending
    }
}
