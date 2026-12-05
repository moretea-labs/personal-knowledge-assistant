import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var documents: [LeafspanDocument] = []
    @Published var selectedDocument: LeafspanDocument? {
        didSet {
            if let doc = selectedDocument, doc.kind.opensInsideLeafspan {
                recordRecentDocument(doc)
            }
        }
    }
    @Published private(set) var recentPaths: [String] = UserDefaults.standard.stringArray(forKey: "leafspan.ipad.recentDocuments") ?? []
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


    struct WorkspaceStats: Equatable {
        let notes: Int
        let pdfs: Int
        let mindMaps: Int
        let images: Int
    }

    var workspaceStats: WorkspaceStats {
        var notes = 0
        var pdfs = 0
        var mindMaps = 0
        var images = 0
        for doc in flattenedOpenableDocuments {
            switch doc.kind {
            case .markdown: notes += 1
            case .pdf: pdfs += 1
            case .mindMap: mindMaps += 1
            case .image: images += 1
            case .handwritten: notes += 1
            case .folder, .other: break
            }
        }
        return WorkspaceStats(notes: notes, pdfs: pdfs, mindMaps: mindMaps, images: images)
    }

    var flattenedOpenableDocuments: [LeafspanDocument] {
        var result: [LeafspanDocument] = []
        func visit(_ items: [LeafspanDocument]) {
            for item in items {
                if item.kind.opensInsideLeafspan {
                    result.append(item)
                }
                if !item.children.isEmpty {
                    visit(item.children)
                }
            }
        }
        visit(documents)
        return result
    }

    @discardableResult
    func createNewNote(title: String = "") -> LeafspanDocument? {
        guard let root = creationDirectory() else { return nil }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = cleaned.isEmpty ? String(localized: "Untitled Note") : cleaned
        let safeBase = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        var candidate = root.appendingPathComponent("\(safeBase).md")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(safeBase) \(suffix).md")
            suffix += 1
        }
        let heading = "# \(baseName)\n\n"
        do {
            try heading.write(to: candidate, atomically: true, encoding: .utf8)
            refresh()
            selectDocument(at: candidate)
            return selectedDocument
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }


    func renameDocument(_ document: LeafspanDocument, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let safeBase = trimmed
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let directory = document.url.deletingLastPathComponent()
        let ext = document.url.pathExtension
        let targetName = (document.kind == .markdown && !safeBase.lowercased().hasSuffix(".md"))
            ? "\(safeBase).md"
            : (ext.isEmpty || safeBase.contains(".") ? safeBase : "\(safeBase).\(ext)")
        let destination = directory.appendingPathComponent(targetName)
        guard destination.standardizedFileURL != document.url.standardizedFileURL else { return }
        do {
            try FileManager.default.moveItem(at: document.url, to: destination)
            let wasSelected = selectedDocument?.id == document.id
            refresh()
            if wasSelected {
                selectDocument(at: destination)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteDocument(_ document: LeafspanDocument) {
        do {
            let wasSelected = selectedDocument?.id == document.id
            try FileManager.default.removeItem(at: document.url)
            if wasSelected {
                selectedDocument = nil
            }
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }


    var recentDocuments: [LeafspanDocument] {
        let all = flattenedOpenableDocuments
        let byPath = Dictionary(uniqueKeysWithValues: all.map { ($0.url.standardizedFileURL.path, $0) })
        var ordered: [LeafspanDocument] = []
        var seen: Set<String> = []
        for path in recentPaths {
            if let doc = byPath[path], seen.insert(path).inserted {
                ordered.append(doc)
            }
        }
        for doc in all where ordered.count < 16 {
            let path = doc.url.standardizedFileURL.path
            if seen.insert(path).inserted {
                ordered.append(doc)
            }
        }
        return ordered
    }

    private func recordRecentDocument(_ doc: LeafspanDocument) {
        let path = doc.url.standardizedFileURL.path
        var next = recentPaths.filter { $0 != path }
        next.insert(path, at: 0)
        if next.count > 16 {
            next = Array(next.prefix(16))
        }
        recentPaths = next
        UserDefaults.standard.set(next, forKey: "leafspan.ipad.recentDocuments")
    }

    func backlinks(for target: LeafspanDocument) async -> [LeafspanDocument] {
        let targetPath = target.url.standardizedFileURL.path
        let targetName = target.name
        let targetFilename = target.url.lastPathComponent
        let candidates = flattenedOpenableDocuments
            .filter { $0.kind == .markdown && $0.url.standardizedFileURL.path != targetPath }
            .prefix(400)
        let candidateList = Array(candidates)

        return await Task.detached(priority: .utility) {
            let wikiNeedle = "[[\(targetName)]]"
            let wikiPipeNeedle = "[[\(targetName)|"
            let fileNeedle = targetFilename
            var matches: [LeafspanDocument] = []
            for doc in candidateList {
                guard !Task.isCancelled else { break }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: doc.url.path),
                      let size = attrs[.size] as? Int, size <= 262_144,
                      let content = try? String(contentsOf: doc.url, encoding: .utf8) else {
                    continue
                }
                if content.localizedCaseInsensitiveContains(wikiNeedle)
                    || content.localizedCaseInsensitiveContains(wikiPipeNeedle)
                    || content.localizedCaseInsensitiveContains(fileNeedle) {
                    matches.append(doc)
                }
            }
            return matches
        }.value
    }


    @Published private(set) var favoriteLocators: Set<String> = []

    func isFavorite(_ document: LeafspanDocument) -> Bool {
        guard let locator = relativeLocator(for: document.url) else { return false }
        return favoriteLocators.contains(locator)
    }

    func toggleFavorite(_ document: LeafspanDocument) {
        guard let locator = relativeLocator(for: document.url) else { return }
        if !favoriteLocators.insert(locator).inserted {
            favoriteLocators.remove(locator)
        }
        persistFavorites()
    }

    var favoriteDocuments: [LeafspanDocument] {
        flattenedOpenableDocuments.filter { isFavorite($0) }
    }

    func relativeLocator(for url: URL) -> String? {
        guard let root else { return nil }
        let rootPath = root.standardizedFileURL.path
        let docPath = url.standardizedFileURL.path
        if docPath.hasPrefix(rootPath + "/") {
            return String(docPath.dropFirst(rootPath.count + 1))
        }
        return nil
    }

    private var favoritesStorageKey: String? {
        guard let root else { return nil }
        return "leafspan.ipad.favorites." + root.standardizedFileURL.path
    }

    private func loadFavorites() {
        guard let key = favoritesStorageKey else {
            favoriteLocators = []
            return
        }
        favoriteLocators = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    private func persistFavorites() {
        guard let key = favoritesStorageKey else { return }
        UserDefaults.standard.set(Array(favoriteLocators).sorted(), forKey: key)
    }

    private func creationDirectory() -> URL? {
        guard let root else { return nil }
        let rootPath = root.standardizedFileURL.path
        if let selected = selectedDocument {
            let dir = selected.kind == .folder ? selected.url : selected.url.deletingLastPathComponent()
            let dirPath = dir.standardizedFileURL.path
            if dirPath == rootPath || dirPath.hasPrefix(rootPath + "/") {
                return dir
            }
        }
        return root
    }

    @discardableResult
    func createNewMindMap(title: String) -> LeafspanDocument? {
        guard let dir = creationDirectory() else { return nil }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let safeBase = cleaned
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        var candidate = dir.appendingPathComponent("\(safeBase).md")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(safeBase) \(suffix).md")
            suffix += 1
        }
        let content = "# \(cleaned)\n\n- \(String(localized: "Topic 1"))\n- \(String(localized: "Topic 2"))\n"
        do {
            try content.write(to: candidate, atomically: true, encoding: .utf8)
            refresh()
            selectDocument(at: candidate)
            return selectedDocument
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func importDocument(from sourceURL: URL) -> LeafspanDocument? {
        guard let dir = creationDirectory() else { return nil }
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let kind = LeafspanDocumentKind(url: sourceURL)
        guard kind.opensInsideLeafspan else {
            errorMessage = String(localized: "This file type cannot be opened in Leafspan.")
            return nil
        }

        let base = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension
        var destination = dir.appendingPathComponent(sourceURL.lastPathComponent)
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            let name = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            destination = dir.appendingPathComponent(name)
            suffix += 1
        }

        do {
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            refresh()
            selectDocument(at: destination)
            return selectedDocument
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }


    @discardableResult
    func createNewHandwrittenNote(title: String) async -> LeafspanDocument? {
        guard let dir = creationDirectory() else { return nil }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = cleaned.isEmpty ? String(localized: "Handwritten Note") : cleaned
        let safeBase = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        var candidate = dir.appendingPathComponent("\(safeBase).leafnote")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(safeBase) \(suffix).leafnote")
            suffix += 1
        }
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
                    )
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ]
        )
        do {
            try await LeafspanInkPackageStore(rootURL: candidate).saveDocument(descriptor)
            refresh()
            selectDocument(at: candidate)
            return selectedDocument
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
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

        loadFavorites()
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
