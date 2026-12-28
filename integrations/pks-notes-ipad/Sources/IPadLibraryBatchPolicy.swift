import Foundation
import LeafspanShared

/// Pure selection and destination-filtering rules for batch operations in the iPad Library Hub.
enum IPadLibraryBatchPolicy {
    /// Returns all selected items that can be moved between folders (openable documents and folders).
    static func movableDocuments(from selectedDocuments: [LeafspanDocument]) -> [LeafspanDocument] {
        selectedDocuments.filter { $0.kind.opensInsideLeafspan || $0.kind == .folder }
    }

    /// Returns candidate destination folders for a batch move, excluding any selected folder
    /// and any folder nested inside a selected folder.
    static func destinationFolders(
        from allFolders: [LeafspanDocument],
        excludingSelected selectedDocuments: [LeafspanDocument]
    ) -> [LeafspanDocument] {
        let selectedFolders = selectedDocuments.filter { $0.kind == .folder }
        guard !selectedFolders.isEmpty else { return allFolders }

        let selectedFolderIDs = Set(selectedFolders.map(\.id))
        let selectedFolderURLs = selectedFolders.map { $0.url.standardizedFileURL }

        return allFolders.filter { candidate in
            if selectedFolderIDs.contains(candidate.id) {
                return false
            }
            let candidateURL = candidate.url.standardizedFileURL
            return !selectedFolderURLs.contains { selectedURL in
                LeafspanWorkspacePathUtilities.isDescendant(candidateURL, ofFolder: selectedURL)
            }
        }
    }
}
