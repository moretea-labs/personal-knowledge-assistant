import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var documents: [LeafspanDocument] = []
    @Published private(set) var openTabs: [LeafspanDocument] = []
    @Published var selectedDocument: LeafspanDocument? {
        didSet {
            if let doc = selectedDocument, doc.kind.opensInsideLeafspan {
                recordOpenTab(doc)
                recordRecentDocument(doc)
            }
        }
    }
    @Published private(set) var recentPaths: [String] = UserDefaults.standard.stringArray(forKey: "leafspan.ipad.recentDocuments") ?? []
    @Published var errorMessage: String?

    @Published private(set) var isLoadingWorkspace = false
    @Published private(set) var flattenedOpenableDocuments: [LeafspanDocument] = []
    @Published private(set) var workspaceStats = WorkspaceStats(notes: 0, pdfs: 0, mindMaps: 0, images: 0)
    @Published private(set) var sectionCounts = SectionCounts(all: 0, markdown: 0, handwritten: 0, pdfs: 0, mindMaps: 0)
    @Published private(set) var modificationDates: [String: Date] = [:]
    @Published private(set) var recentDocuments: [LeafspanDocument] = []
    @Published private(set) var favoriteDocuments: [LeafspanDocument] = []
    @Published private(set) var searchResult = LeafspanWorkspaceSearch.Result()
    @Published private(set) var isSearching = false
    @Published var searchQuery = ""

    private let access = SecurityScopedWorkspaceAccess()
    private var accessingURL: URL?
    private(set) var searchEntries: [LeafspanSearchEntry] = []
    private var scanTask: Task<Void, Never>?
    private var indexTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var didAttemptWorkspaceRestore = false

    func openWorkspace(_ url: URL) {
        activateWorkspace(url, persistBookmark: true)
    }

    func restoreLastWorkspaceIfAvailable() {
        guard !didAttemptWorkspaceRestore else { return }
        didAttemptWorkspaceRestore = true
        guard root == nil else { return }
        isLoadingWorkspace = true
        Task { [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                IPadWorkspaceBookmarkStore.restore()
            }.value
            guard let self, !Task.isCancelled, self.root == nil else { return }
            if let restored {
                self.activateWorkspace(restored.url, persistBookmark: restored.isStale)
            } else {
                self.isLoadingWorkspace = false
            }
        }
    }

    private nonisolated static func summarize(_ scanned: [LeafspanDocument]) -> ([LeafspanDocument], WorkspaceStats, SectionCounts, [String: Date]) {
        var flat: [LeafspanDocument] = []
        var mtimes: [String: Date] = [:]
        func visit(_ items: [LeafspanDocument]) {
            for item in items {
                if let date = try? item.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    mtimes[item.url.standardizedFileURL.path] = date
                }
                if item.kind.opensInsideLeafspan {
                    flat.append(item)
                }
                if !item.children.isEmpty {
                    visit(item.children)
                }
            }
        }
        visit(scanned)
        var markdown = 0, handwritten = 0, pdfs = 0, mindMaps = 0, images = 0
        for doc in flat {
            switch doc.kind {
            case .markdown: markdown += 1
            case .handwritten: handwritten += 1
            case .pdf: pdfs += 1
            case .mindMap: mindMaps += 1
            case .image: images += 1
            case .folder, .other: break
            }
        }
        let stats = WorkspaceStats(notes: markdown + handwritten, pdfs: pdfs, mindMaps: mindMaps, images: images)
        let counts = SectionCounts(all: flat.count, markdown: markdown, handwritten: handwritten, pdfs: pdfs, mindMaps: mindMaps)
        return (flat, stats, counts, mtimes)
    }

    func refresh(selecting targetURL: URL? = nil) {
        guard let root else { return }
        scanTask?.cancel()
        indexTask?.cancel()

        let currentRoot = root
        let preferredPath = targetURL?.standardizedFileURL.path
            ?? selectedDocument?.url.standardizedFileURL.path
        let shouldShowInitialSpinner = documents.isEmpty
        if shouldShowInitialSpinner {
            isLoadingWorkspace = true
        }

        scanTask = Task { [weak self] in
            // Phase 1: Instant top-level scan so sidebar populates immediately even in large iCloud vaults.
            let shallowOutcome: Result<([LeafspanDocument], [LeafspanDocument], WorkspaceStats, SectionCounts, [String: Date]), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let topLevel = try IPadCoordinatedFileReader.scanWorkspace(root: currentRoot, recursive: false)
                    let (flat, stats, counts, mtimes) = Self.summarize(topLevel)
                    return .success((topLevel, flat, stats, counts, mtimes))
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, !Task.isCancelled, self.root == currentRoot else { return }

            switch shallowOutcome {
            case .success(let (topLevel, flat, stats, counts, mtimes)):
                if self.documents.isEmpty {
                    self.documents = topLevel
                    self.flattenedOpenableDocuments = flat
                    self.workspaceStats = stats
                    self.sectionCounts = counts
                    self.modificationDates = mtimes
                    self.rebuildDerivedCollections()
                    if let preferredPath, self.selectedDocument == nil {
                        self.selectedDocument = self.findDocument(path: preferredPath, in: topLevel)
                    }
                }
                self.isLoadingWorkspace = false
                self.errorMessage = nil
            case .failure(let error):
                self.isLoadingWorkspace = false
                self.documents = []
                self.flattenedOpenableDocuments = []
                self.workspaceStats = WorkspaceStats(notes: 0, pdfs: 0, mindMaps: 0, images: 0)
                self.recentDocuments = []
                self.favoriteDocuments = []
                self.searchEntries = []
                self.searchResult = LeafspanWorkspaceSearch.Result()
                self.errorMessage = error.localizedDescription
                return
            }

            // Phase 2: Full recursive tree scan in background.
            let fullOutcome: Result<([LeafspanDocument], [LeafspanDocument], WorkspaceStats, SectionCounts, [String: Date]), Error> = await Task.detached(priority: .utility) {
                do {
                    let scanned = try IPadCoordinatedFileReader.scanWorkspace(root: currentRoot, recursive: true)
                    let (flat, stats, counts, mtimes) = Self.summarize(scanned)
                    return .success((scanned, flat, stats, counts, mtimes))
                } catch {
                    return .failure(error)
                }
            }.value

            guard !Task.isCancelled, self.root == currentRoot else { return }

            if case .success(let (scanned, flat, stats, counts, mtimes)) = fullOutcome {
                if self.documents != scanned {
                    self.documents = scanned
                }
                if self.flattenedOpenableDocuments != flat {
                    self.flattenedOpenableDocuments = flat
                }
                if self.workspaceStats != stats {
                    self.workspaceStats = stats
                }
                if self.sectionCounts != counts {
                    self.sectionCounts = counts
                }
                self.modificationDates = mtimes
                self.rebuildDerivedCollections()
                if let preferredPath {
                    if let matched = self.findDocument(path: preferredPath, in: scanned),
                       self.selectedDocument?.id != matched.id {
                        self.selectedDocument = matched
                    }
                }

                // Defer pinyin search index slightly so opening & rendering the first doc gets 100% CPU priority.
                self.indexTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    guard !Task.isCancelled else { return }
                    let builtEntries = await Task.detached(priority: .background) {
                        LeafspanSearchEntry.entries(from: scanned)
                    }.value
                    guard let self, !Task.isCancelled, self.root == currentRoot else { return }
                    self.searchEntries = builtEntries
                    if !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.updateSearch(self.searchQuery)
                    }
                }
            }
        }
    }

    private func rebuildDerivedCollections() {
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
        if recentDocuments != ordered {
            recentDocuments = ordered
        }
        let favs = all.filter { isFavorite($0) }
        if favoriteDocuments != favs {
            favoriteDocuments = favs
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

    private func recordOpenTab(_ document: LeafspanDocument) {
        if let idx = openTabs.firstIndex(where: { $0.id == document.id }) {
            if openTabs[idx] != document {
                openTabs[idx] = document
            }
            return
        }
        var updated = openTabs
        updated.append(document)
        if updated.count > 8 {
            updated.removeFirst(updated.count - 8)
        }
        openTabs = updated
    }

    func closeTab(_ document: LeafspanDocument) {
        guard let idx = openTabs.firstIndex(where: { $0.id == document.id }) else { return }
        openTabs.remove(at: idx)
        if selectedDocument?.id == document.id {
            if openTabs.isEmpty {
                selectedDocument = nil
            } else {
                let nextIndex = min(idx, openTabs.count - 1)
                selectedDocument = openTabs[nextIndex]
            }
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

    struct SectionCounts: Equatable {
        let all: Int
        let markdown: Int
        let handwritten: Int
        let pdfs: Int
        let mindMaps: Int
    }



    @discardableResult
    func createNewFolder(name: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = cleaned.isEmpty ? String(localized: "Untitled Folder") : cleaned
        let safeBase = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        var candidate = dir.appendingPathComponent(safeBase, isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(safeBase) \(suffix)", isDirectory: true)
            suffix += 1
        }
        do {
            try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
            let created = LeafspanDocument(url: candidate, kind: .folder)
            refresh()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func createNewNote(title: String = "", inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let root = customDir ?? creationDirectory() else { return nil }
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
            let created = LeafspanDocument(url: candidate, kind: .markdown)
            selectedDocument = created
            refresh(selecting: candidate)
            return created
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

    var allFolders: [LeafspanDocument] {
        var result: [LeafspanDocument] = []
        func collect(_ items: [LeafspanDocument]) {
            for item in items where item.kind == .folder {
                result.append(item)
                collect(item.children)
            }
        }
        collect(documents)
        return result
    }

    func duplicateDocument(_ document: LeafspanDocument) {
        guard document.kind != .folder else { return }
        let directory = document.url.deletingLastPathComponent()
        let baseName = document.url.deletingPathExtension().lastPathComponent
        let ext = document.url.pathExtension
        var candidateIndex = 1
        var destination: URL
        repeat {
            let suffix = candidateIndex == 1 ? " Copy" : " Copy \(candidateIndex)"
            let fileName = ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
            destination = directory.appendingPathComponent(fileName)
            candidateIndex += 1
        } while FileManager.default.fileExists(atPath: destination.path)

        do {
            try FileManager.default.copyItem(at: document.url, to: destination)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func moveDocument(_ document: LeafspanDocument, toFolder destinationFolder: URL) {
        let destination = destinationFolder.appendingPathComponent(document.url.lastPathComponent)
        let srcStd = document.url.standardizedFileURL
        let dstStd = destination.standardizedFileURL
        guard srcStd != dstStd else { return }
        if document.kind == .folder, dstStd.path.hasPrefix(srcStd.path + "/") {
            return
        }
        do {
            try FileManager.default.moveItem(at: document.url, to: destination)
            let wasSelected = selectedDocument?.id == document.id
            openTabs.removeAll { $0.id == document.id }
            IPadShelfThumbnailCache.shared.invalidate(url: document.url)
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
            openTabs.removeAll { $0.id == document.id }
            if wasSelected {
                selectedDocument = nil
            }
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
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
        rebuildDerivedCollections()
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
            let wikiHashNeedle = "[[\(targetName)#"
            let fileNeedle = targetFilename
            let encodedFileNeedle = targetFilename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetFilename
            var matches: [LeafspanDocument] = []
            for doc in candidateList {
                guard !Task.isCancelled else { break }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: doc.url.path),
                      let size = attrs[.size] as? Int, size <= 262_144,
                      let loaded = try? IPadCoordinatedFileReader.loadMarkdown(from: doc.url) else {
                    continue
                }
                let content = loaded.draft
                if content.localizedCaseInsensitiveContains(wikiNeedle)
                    || content.localizedCaseInsensitiveContains(wikiPipeNeedle)
                    || content.localizedCaseInsensitiveContains(wikiHashNeedle)
                    || content.localizedCaseInsensitiveContains(fileNeedle)
                    || (encodedFileNeedle != fileNeedle && content.localizedCaseInsensitiveContains(encodedFileNeedle)) {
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
        rebuildDerivedCollections()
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
    func createNewMindMap(title: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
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
            let created = LeafspanDocument(url: candidate, kind: .markdown)
            selectedDocument = created
            refresh(selecting: candidate)
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func importDocument(from sourceURL: URL, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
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
            let imported = LeafspanDocument(url: destination, kind: kind)
            selectedDocument = imported
            refresh(selecting: destination)
            return imported
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }


    enum HandwrittenStarterTemplate: String, CaseIterable, Identifiable {
        case blank
        case flowchart
        case architecture
        case cornell

        var id: String { rawValue }

        var title: String {
            switch self {
            case .blank: String(localized: "Blank")
            case .flowchart: String(localized: "Flowchart")
            case .architecture: String(localized: "Architecture")
            case .cornell: String(localized: "Cornell Notes")
            }
        }
    }

    @discardableResult
    func createNewHandwrittenNote(
        title: String,
        canvasMode: LeafspanInkCanvasMode = .paged,
        paperPreset: LeafspanInkPaperPreset = .a4,
        orientation: LeafspanInkPageOrientation = .portrait,
        starterTemplate: HandwrittenStarterTemplate = .blank,
        inDirectory customDir: URL? = nil,
        selectImmediately: Bool = true
    ) async -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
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
        let effectivePreset: LeafspanInkPaperPreset = canvasMode == .infinite ? .infinite : paperPreset
        let canvasSize = effectivePreset.canvasSize(orientation: orientation)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let starter = Self.starterDiagram(for: starterTemplate, pageID: pageID, canvasSize: canvasSize)
        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: canvasMode,
            paperPreset: effectivePreset,
            orientation: orientation,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ],
            nodes: starter.nodes,
            connectors: starter.connectors
        )
        do {
            try await LeafspanInkPackageStore(rootURL: candidate).saveDocument(descriptor)
            let created = LeafspanDocument(url: candidate, kind: .handwritten)
            if selectImmediately {
                selectedDocument = created
                refresh(selecting: candidate)
            } else {
                refresh()
            }
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private static func starterDiagram(
        for template: HandwrittenStarterTemplate,
        pageID: LeafspanInkPageID,
        canvasSize: LeafspanInkCanvasSize
    ) -> (nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector]) {
        let cx = canvasSize.width / 2
        let topY = canvasSize.height > 2000 ? (canvasSize.height / 2 - 220) : 180.0
        switch template {
        case .blank:
            return ([], [])
        case .flowchart:
            let n1 = LeafspanCanvasNode(pageID: pageID, shape: .rounded, title: String(localized: "Start"), x: cx, y: topY, width: 148, height: 54, fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63")
            let n2 = LeafspanCanvasNode(pageID: pageID, shape: .rectangle, title: String(localized: "Process"), x: cx, y: topY + 125, width: 176, height: 60, fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94")
            let n3 = LeafspanCanvasNode(pageID: pageID, shape: .diamond, title: String(localized: "Decision"), x: cx, y: topY + 265, width: 164, height: 100, fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22")
            let n4 = LeafspanCanvasNode(pageID: pageID, shape: .rounded, title: String(localized: "Done"), x: cx - 140, y: topY + 415, width: 144, height: 54, fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63")
            let n5 = LeafspanCanvasNode(pageID: pageID, shape: .rectangle, title: String(localized: "Retry"), x: cx + 140, y: topY + 415, width: 144, height: 54, fillColorHex: "#FCEAEA", strokeColorHex: "#C23B4B")
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, label: String(localized: "Yes"), style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n5.id, label: String(localized: "No"), style: .dashed),
            ]
            return ([n1, n2, n3, n4, n5], conns)
        case .architecture:
            let n1 = LeafspanCanvasNode(pageID: pageID, shape: .rounded, title: "Client App", x: cx, y: topY, width: 168, height: 56, fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94")
            let n2 = LeafspanCanvasNode(pageID: pageID, shape: .rectangle, title: "API Gateway", x: cx, y: topY + 130, width: 184, height: 60, fillColorHex: "#F2ECFE", strokeColorHex: "#6853A6")
            let n3 = LeafspanCanvasNode(pageID: pageID, shape: .rectangle, title: "Core Service", x: cx - 125, y: topY + 265, width: 168, height: 60, fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63")
            let n4 = LeafspanCanvasNode(pageID: pageID, shape: .ellipse, title: "Database", x: cx + 125, y: topY + 265, width: 152, height: 68, fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22")
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, style: .straight),
            ]
            return ([n1, n2, n3, n4], conns)
        case .cornell:
            let leftX = max(140, cx - 220)
            let rightX = cx + 110
            let n1 = LeafspanCanvasNode(pageID: pageID, shape: .text, title: String(localized: "Cues & Questions"), x: leftX, y: topY, width: 180, height: 48, fillColorHex: "#FEF4DC", strokeColorHex: nil)
            let n2 = LeafspanCanvasNode(pageID: pageID, shape: .text, title: String(localized: "Notes"), x: rightX, y: topY, width: 220, height: 48, fillColorHex: "#EBF3FE", strokeColorHex: nil)
            let n3 = LeafspanCanvasNode(pageID: pageID, shape: .sticky, title: String(localized: "Summary"), x: cx, y: topY + 520, width: 320, height: 110, fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63")
            return ([n1, n2, n3], [])
        }
    }

    func resolveLeafnoteDocument(
        target: String,
        relativeTo baseURL: URL?
    ) -> LeafspanDocument? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let decoded = trimmed.removingPercentEncoding ?? trimmed
        let normalizedName = decoded.hasSuffix(".leafnote") ? decoded : decoded + ".leafnote"

        if let baseDir = baseURL?.deletingLastPathComponent() {
            let direct = baseDir.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = document(at: direct) {
                return found
            }
            if FileManager.default.fileExists(atPath: direct.path) {
                return LeafspanDocument(url: direct, kind: .handwritten)
            }
        }

        if let root {
            let fromRoot = root.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = document(at: fromRoot) {
                return found
            }
        }

        let targetLower = URL(fileURLWithPath: normalizedName).deletingPathExtension().lastPathComponent.lowercased()
        return flattenedOpenableDocuments.first { doc in
            doc.kind == .handwritten &&
            (doc.name.lowercased() == targetLower || doc.url.lastPathComponent.lowercased() == normalizedName.lowercased())
        }
    }

    func releaseAccess() {
        scanTask?.cancel()
        indexTask?.cancel()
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
        if !didStart && !FileManager.default.isReadableFile(atPath: url.path) {
            IPadWorkspaceBookmarkStore.clear()
            root = nil
            isLoadingWorkspace = false
            return
        }
        accessingURL = didStart ? url : nil
        root = url
        openTabs = []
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

    static func clear() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func save(_ url: URL) throws {
        let data = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func restore() -> (url: URL, isStale: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return nil
        }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return (url, isStale)
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            return nil
        }
    }
}
