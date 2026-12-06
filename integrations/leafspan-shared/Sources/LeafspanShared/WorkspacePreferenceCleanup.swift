import Foundation

public enum LeafspanWorkspacePreferenceCleanup: Sendable {
    public static let studyNotePrefix = "leafspan.ipad.study-note."
    public static let sessionContextPrefix = "leafspan.ipad.session-context."

    @discardableResult
    public static func pruneStaleStudyNoteKeys(
        in defaults: UserDefaults = .standard,
        workspaceRoot: URL,
        validDocumentPaths: Set<String>
    ) -> Int {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var removed = 0
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(studyNotePrefix) {
            let docPath = String(key.dropFirst(studyNotePrefix.count))
            guard docPath.hasPrefix(prefix), !validDocumentPaths.contains(docPath) else {
                continue
            }
            defaults.removeObject(forKey: key)
            removed += 1
        }
        return removed
    }
}
