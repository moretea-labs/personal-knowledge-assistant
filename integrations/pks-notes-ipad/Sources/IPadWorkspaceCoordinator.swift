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
    private var didAttemptWorkspaceRestore = false

    func openWorkspace(_ url: URL) {
        activateWorkspace(url, persistBookmark: true)
    }

    func restoreLastWorkspaceIfAvailable() {
        guard !didAttemptWorkspaceRestore else { return }
        didAttemptWorkspaceRestore = true
        guard root == nil, let url = IPadWorkspaceBookmarkStore.restore() else { return }
        activateWorkspace(url, persistBookmark: false)
    }

    func refresh() {
        guard let root else { return }
        let selectedPath = selectedDocument?.url.standardizedFileURL.path
        do {
            documents = try LeafspanWorkspaceScanner.scan(root: root)
            searchEntries = LeafspanSearchEntry.entries(from: documents)
            selectedDocument = selectedPath.flatMap {
                findDocument(path: $0, in: documents)
            }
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
        selectDocument(at: target)
    }

    func selectDocument(at url: URL) {
        selectedDocument = document(at: url)
    }

    func document(at url: URL) -> LeafspanDocument? {
        findDocument(
            path: url.standardizedFileURL.path,
            in: documents
        )
    }

    func releaseAccess() {
        searchTask?.cancel()
        guard let accessingURL else { return }
        access.endAccess(to: accessingURL)
        self.accessingURL = nil
    }


    private func activateWorkspace(
        _ url: URL,
        persistBookmark: Bool
    ) {
        releaseAccess()

        let didStart = access.beginAccess(to: url)
        accessingURL = didStart ? url : nil
        root = url
        selectedDocument = nil
        searchQuery = ""
        searchResult = LeafspanWorkspaceSearch.Result()

        if persistBookmark {
            do {
                try IPadWorkspaceBookmarkStore.save(url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        refresh()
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


private enum IPadWorkspaceBookmarkStore {
    private static let bookmarkKey = "leafspan.ipad.workspace.bookmark"

    static func save(_ url: URL) throws {
        let data = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func restore() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return nil
        }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )

            if isStale {
                try? save(url)
            }
            return url
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            return nil
        }
    }
}
