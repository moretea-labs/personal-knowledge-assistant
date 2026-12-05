import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var documents: [LeafspanDocument] = []
    @Published var selectedDocument: LeafspanDocument?
    @Published var errorMessage: String?

    @Published private(set) var searchResult = LeafspanWorkspaceSearch.Result()
    @Published private(set) var isSearching = false
    @Published var searchQuery = ""

    private let access = SecurityScopedWorkspaceAccess()
    private var accessingURL: URL?
    private var searchEntries: [LeafspanSearchEntry] = []
    private var searchTask: Task<Void, Never>?

    func openWorkspace(_ url: URL) {
        releaseAccess()

        let didStart = access.beginAccess(to: url)
        accessingURL = didStart ? url : nil
        root = url
        selectedDocument = nil
        searchQuery = ""
        searchResult = LeafspanWorkspaceSearch.Result()
        refresh()
    }

    func refresh() {
        guard let root else { return }
        do {
            documents = try LeafspanWorkspaceScanner.scan(root: root)
            searchEntries = LeafspanSearchEntry.entries(from: documents)
            errorMessage = nil
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                updateSearch(searchQuery)
            }
        } catch {
            documents = []
            searchEntries = []
            searchResult = LeafspanWorkspaceSearch.Result()
            errorMessage = error.localizedDescription
        }
    }

    func updateSearch(_ query: String) {
        searchQuery = query
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let root else {
            searchResult = LeafspanWorkspaceSearch.Result()
            isSearching = false
            return
        }

        let entries = searchEntries
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            let result = await Task.detached(priority: .userInitiated) {
                LeafspanWorkspaceSearch.search(
                    entries: entries,
                    root: root,
                    query: trimmed
                )
            }.value

            guard !Task.isCancelled, searchQuery == query else { return }
            searchResult = result
            isSearching = false
        }
    }

    func openSearchHit(_ hit: LeafspanSearchHit) {
        guard let target = hit.localFileURL else { return }
        selectedDocument = findDocument(path: target.path, in: documents)
    }

    func releaseAccess() {
        searchTask?.cancel()
        guard let accessingURL else { return }
        access.endAccess(to: accessingURL)
        self.accessingURL = nil
    }

    private func findDocument(
        path: String,
        in documents: [LeafspanDocument]
    ) -> LeafspanDocument? {
        for document in documents {
            if document.url.standardizedFileURL.path == path {
                return document
            }
            if let child = findDocument(path: path, in: document.children) {
                return child
            }
        }
        return nil
    }
}
