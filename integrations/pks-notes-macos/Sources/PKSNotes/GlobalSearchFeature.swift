import AppKit
import Carbon.HIToolbox
import Foundation
import QuickLookUI
import SwiftUI

// Optional native search launcher. PKS owns file/full-text indexing; this component
// only presents results and discovers installed application bundles.
enum GlobalSearchPreferences {
    static let enabledKey = "LeafspanGlobalSearchEnabled"
    static let indexedFoldersEnabledKey = "LeafspanPKSIndexedFoldersEnabled"
    static let shortcutKey = "LeafspanGlobalSearchShortcut"
}

enum GlobalSearchScope: String, CaseIterable, Identifiable, Equatable, Sendable {
    case global
    case workspace

    var id: String { rawValue }

    func title(chinese: Bool) -> String {
        switch self {
        case .global: chinese ? "全局" : "Global"
        case .workspace: chinese ? "当前工作区" : "This Workspace"
        }
    }
}

enum GlobalSearchTypeFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all
    case notes
    case pdf
    case folders
    case applications
    case otherFiles

    var id: String { rawValue }

    func title(chinese: Bool) -> String {
        switch self {
        case .all: chinese ? "全部类型" : "All Types"
        case .notes: chinese ? "笔记" : "Notes"
        case .pdf: "PDF"
        case .folders: chinese ? "文件夹" : "Folders"
        case .applications: chinese ? "应用" : "Applications"
        case .otherFiles: chinese ? "其他文件" : "Other Files"
        }
    }

    func includes(_ item: GlobalSearchItem) -> Bool {
        switch self {
        case .all:
            return true
        case .folders:
            if case .folder = item.kind { return true }
            return false
        case .applications:
            if case .application = item.kind { return true }
            return false
        case .notes:
            guard case .file = item.kind else { return false }
            return ["md", "markdown"].contains(item.url.pathExtension.lowercased())
        case .pdf:
            guard case .file = item.kind else { return false }
            return item.url.pathExtension.lowercased() == "pdf"
        case .otherFiles:
            guard case .file = item.kind else { return false }
            return !["md", "markdown", "pdf"].contains(item.url.pathExtension.lowercased())
        }
    }
}

enum GlobalSearchShortcut: String, CaseIterable, Identifiable {
    case controlOptionP
    case optionSpace

    static let defaultChoice: GlobalSearchShortcut = .controlOptionP

    var id: String { rawValue }
    var label: String {
        switch self {
        case .optionSpace: "⌥Space"
        case .controlOptionP: "⌃⌥P"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optionSpace: UInt32(kVK_Space)
        case .controlOptionP: UInt32(kVK_ANSI_P)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionSpace: UInt32(optionKey)
        case .controlOptionP: UInt32(controlKey | optionKey)
        }
    }
}


/// The stored shortcut is the single authority for the native Carbon hot key.
/// Legacy preset values remain readable when an existing user upgrades.
struct GlobalSearchKeyBinding: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let key: String

    private static let supportedModifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)

    var label: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + (key == " " ? "Space" : key)
    }

    var storedValue: String { "custom:\(keyCode):\(modifiers):\(key)" }

    static func resolved(_ stored: String?) -> Self {
        if let preset = GlobalSearchShortcut(rawValue: stored ?? "") {
            return .init(keyCode: preset.keyCode, modifiers: preset.modifiers,
                         key: preset == .optionSpace ? " " : "P")
        }
        let parts = (stored ?? "").split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        if parts.count == 4, parts[0] == "custom",
           let code = UInt32(parts[1]), let flags = UInt32(parts[2]),
           let binding = make(keyCode: code, modifiers: flags, key: String(parts[3])) {
            return binding
        }
        let preset = GlobalSearchShortcut.defaultChoice
        return .init(keyCode: preset.keyCode, modifiers: preset.modifiers, key: "P")
    }

    static func make(keyCode: UInt32, modifiers: UInt32, key: String) -> Self? {
        guard keyCode <= 127, modifiers & ~supportedModifiers == 0,
              key.count == 1,
              key == " " || key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        let count = [cmdKey, controlKey, optionKey, shiftKey].filter {
            modifiers & UInt32($0) != 0
        }.count
        // Never capture typing, bare Cmd+Q/W or system single-modifier equivalents.
        guard count >= 2 else { return nil }
        return .init(keyCode: keyCode, modifiers: modifiers, key: key.uppercased())
    }

    static func captured(_ event: NSEvent) -> Self? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        guard let key = event.charactersIgnoringModifiers else { return nil }
        return make(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: key)
    }
}

struct GlobalSearchRanking: Sendable {
    let query: String
    let spotlightNameRank: Int
    let spotlightPathRank: Int
    let mergeWeight: Int
    let contentMatch: Bool
}

struct GlobalSearchItem: Identifiable, Sendable {
    enum Kind: Sendable {
        case application
        case file
        case folder
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let url: URL
    let snippet: String?
    // Existing PKS provenance for in-workspace Markdown/PDF navigation.
    let sourceHit: SearchHit?
    let isRelated: Bool
    let spotlightContentMatch: Bool
    let spotlightRelevance: Double
    // One query-scoped rank is reused by Spotlight top-N and final provider merge.
    let searchRanking: GlobalSearchRanking?

    static func application(_ url: URL, title: String) -> GlobalSearchItem {
        .init(id: "app:" + url.path, kind: .application, title: title,
              subtitle: url.deletingLastPathComponent().path, url: url,
              snippet: nil, sourceHit: nil, isRelated: false,
              spotlightContentMatch: false, spotlightRelevance: 0,
              searchRanking: nil)
    }

    static func file(_ hit: SearchHit, url: URL, isRelated: Bool = false) -> GlobalSearchItem {
        .init(id: "file:" + url.path, kind: .file, title: hit.title,
              subtitle: url.deletingLastPathComponent().path, url: url,
              snippet: hit.snippet, sourceHit: hit, isRelated: isRelated,
              spotlightContentMatch: false, spotlightRelevance: 0,
              searchRanking: nil)
    }

    static func spotlight(_ url: URL, title: String, isFolder: Bool,
                          contentMatch: Bool = false, relevance: Double = 0) -> GlobalSearchItem {
        .init(id: (isFolder ? "folder:" : "file:") + url.path,
              kind: isFolder ? .folder : .file, title: title,
              subtitle: url.deletingLastPathComponent().path, url: url,
              snippet: nil, sourceHit: nil, isRelated: false,
              spotlightContentMatch: contentMatch, spotlightRelevance: relevance,
              searchRanking: nil)
    }

    func withSnippet(_ snippet: String) -> GlobalSearchItem {
        .init(id: id, kind: kind, title: title, subtitle: subtitle, url: url,
              snippet: snippet, sourceHit: sourceHit, isRelated: isRelated,
              spotlightContentMatch: spotlightContentMatch,
              spotlightRelevance: spotlightRelevance, searchRanking: searchRanking)
    }

    func withRanking(_ ranking: GlobalSearchRanking) -> GlobalSearchItem {
        .init(id: id, kind: kind, title: title, subtitle: subtitle, url: url,
              snippet: snippet, sourceHit: sourceHit, isRelated: isRelated,
              spotlightContentMatch: ranking.contentMatch,
              spotlightRelevance: spotlightRelevance, searchRanking: ranking)
    }

    var fileName: String { url.lastPathComponent }

    func accessibilityDetails(chinese: Bool) -> String {
        let kindTitle: String
        switch kind {
        case .application: kindTitle = chinese ? "应用" : "Application"
        case .file: kindTitle = chinese ? "文件" : "File"
        case .folder: kindTitle = chinese ? "文件夹" : "Folder"
        }
        var details = [kindTitle, subtitle]
        if let snippet, !snippet.isEmpty, snippet != subtitle {
            details.append(snippet)
        } else if spotlightContentMatch {
            details.append(chinese ? "正文匹配" : "Content match")
        }
        if isRelated { details.append(chinese ? "可能相关" : "Possibly related") }
        return details.joined(separator: " · ")
    }

    var supportsQuickLook: Bool {
        if case .file = kind { return true }
        return false
    }

    static func actionTargetExists(
        _ item: GlobalSearchItem,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        fileExists(item.url.path)
    }

    static func isLeafspanWorkspaceDocument(_ item: GlobalSearchItem, in root: URL?) -> Bool {
        guard case .file = item.kind,
              let root,
              WorkspaceFiles.contains(item.url, in: root) else { return false }
        return ["md", "markdown", "pdf"].contains(item.url.pathExtension.lowercased())
    }

    static func isLeafspanWorkspacePreviewableImage(_ item: GlobalSearchItem, in root: URL?) -> Bool {
        guard case .file = item.kind,
              let root,
              WorkspaceFiles.contains(item.url, in: root) else { return false }
        return LocalAttachmentImageMetadata.supportedExtensions.contains(
            item.url.pathExtension.lowercased()
        )
    }

    static func isLeafspanWorkspaceItem(_ item: GlobalSearchItem, in root: URL?) -> Bool {
        guard let root else { return false }
        if case .application = item.kind { return false }
        return WorkspaceFiles.contains(item.url, in: root)
    }
}

// Only regular application bundles in conventional installation locations.
// No recursive filesystem crawler, persistent application index, or permissions.
enum GlobalApplicationCatalog {
    static func installed() -> [GlobalSearchItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
        ]
        var seen = Set<String>()
        var items: [GlobalSearchItem] = []
        for root in roots {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { continue }
            for url in urls where url.pathExtension.lowercased() == "app" {
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted, let bundle = Bundle(url: url),
                      bundle.bundleIdentifier != nil else { continue }
                let name = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                items.append(.application(url, title: name))
            }
        }
        return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func matches(_ apps: [GlobalSearchItem], query: String, limit: Int = 16) -> [GlobalSearchItem] {
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return apps.compactMap { app -> (Int, GlobalSearchItem)? in
            let title = app.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let bundle = app.url.deletingPathExtension().lastPathComponent
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if title == q || bundle == q { return (0, app) }
            if title.hasPrefix(q) || bundle.hasPrefix(q) { return (1, app) }
            if title.contains(q) || bundle.contains(q) { return (2, app) }
            return nil
        }
        .sorted {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if $0.1.title.count != $1.1.title.count {
                return $0.1.title.count < $1.1.title.count
            }
            return $0.1.title.localizedStandardCompare($1.1.title) == .orderedAscending
        }
        .prefix(limit).map(\.1)
    }
}


/// Presentation-only ranker: one visible result per path, regardless of the
/// separate OS application/Spotlight and PKS content result providers.
enum GlobalSearchRanker {
    static func shouldStartDocumentSearch(for query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.count >= 2 { return true }
        // A single Han ideograph is a meaningful Chinese search term; do not
        // suppress local document search just because it is one grapheme.
        return text.unicodeScalars.first?.properties.isIdeographic == true
    }

    // Extra suggestions require at least two meaningful terms or a longer Han
    // phrase. The PKS "related" mode independently requires multiple
    // matching content signals; never infer relatedness from names alone.
    static func shouldFindRelated(_ query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hanCount = text.unicodeScalars.filter {
            (0x4E00...0x9FFF).contains($0.value)
        }.count
        if hanCount > 0 {
            // Chinese generic search terms are not evidence of a substantive
            // topic. Remove them before counting the remaining phrase.
            let ignoredPhrases = [
                "请帮我", "帮我", "找一下", "找找", "找",
                "在哪里", "在哪儿", "在哪", "路径", "位置",
                "文件夹", "我的", "所有", "全部", "文件", "资料", "笔记",
                "相关", "搜索", "内容", "文档", "这个", "那个", "一个",
                "怎么", "如何", "的", "以及", "与"
            ]
            let meaningful = ignoredPhrases.reduce(text) {
                $0.replacingOccurrences(of: $1, with: "")
            }
            return meaningful.unicodeScalars.filter {
                (0x4E00...0x9FFF).contains($0.value)
            }.count >= 4
        }
        let ignored: Set<String> = [
            "my", "the", "and", "about", "file", "files", "folder", "folders",
            "document", "documents", "note", "notes", "markdown", "search",
            "content", "pdf", "path", "paths", "location", "where", "find", "locate",
            "please", "help", "all", "every", "from", "with", "this", "that", "your",
            "for", "are", "was", "were", "into", "is", "to", "of", "in", "on", "at",
            "by", "as", "or", "but", "how", "what", "when", "which", "who", "why",
            "can", "could", "should", "would"
        ]
        let meaningful = text.lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count >= 2 && !ignored.contains(String($0)) }
        return meaningful.count >= 2
    }

    /// Rank directory components independently from filenames and body text.
    /// Exact/prefix/substring folder matches are useful global-search signals,
    /// but must never outrank a direct filename match.
    static func pathMatchRank(url: URL, for query: String) -> Int {
        let term = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return 3 }
        let folders = url.deletingLastPathComponent().pathComponents.map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        if folders.contains(term) { return 0 }
        if folders.contains(where: { $0.hasPrefix(term) }) { return 1 }
        if folders.contains(where: { $0.contains(term) }) { return 2 }
        return 3
    }

    static func ranking(
        for item: GlobalSearchItem,
        query: String,
        queryTransliteration: NoteTreePresentation.TransliterationKey? = nil
    ) -> GlobalSearchRanking {
        let rawQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let term = rawQuery.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current
        )
        let name = item.title.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current
        )

        if item.kind == .application {
            let weight = name == term ? 0
                : name.hasPrefix(term) ? 2
                : name.contains(term) ? 4 : 13
            return GlobalSearchRanking(
                query: term, spotlightNameRank: 5, spotlightPathRank: 5,
                mergeWeight: weight, contentMatch: false
            )
        }

        let transliterationQuery = queryTransliteration
            ?? WorkspaceSearch.queryTransliterationKey(term)
        let nameRank: Int
        if name == term { nameRank = 0 }
        else if name.hasPrefix(term) { nameRank = 1 }
        else if name.contains(term) { nameRank = 2 }
        else if WorkspaceSearch.transliteratedContains(
            item.title, queryKey: transliterationQuery, useASCIIIndexFastPath: true
        ) { nameRank = 3 }
        else if WorkspaceSearch.fuzzyContains(item.title, term) { nameRank = 4 }
        else { nameRank = 5 }

        let rawPathRank = pathMatchRank(url: item.url, for: term)
        let folder = item.url.deletingLastPathComponent().path
        let pathRank = rawPathRank < 3 ? rawPathRank
            : WorkspaceSearch.transliteratedContains(
                folder, queryKey: transliterationQuery, useASCIIIndexFastPath: true
            ) ? 3
            : WorkspaceSearch.fuzzyContains(folder, term) ? 4 : 5

        let mergeWeight: Int
        if nameRank == 0 { mergeWeight = 1 }
        else if nameRank == 1 { mergeWeight = 3 }
        else if nameRank == 2 { mergeWeight = 5 }
        else if pathRank < 3 { mergeWeight = 6 + pathRank }
        else if nameRank == 3 { mergeWeight = 9 }
        else if pathRank == 3 { mergeWeight = 10 }
        else if nameRank == 4 { mergeWeight = 11 }
        else if pathRank == 4 { mergeWeight = 12 }
        else { mergeWeight = item.isRelated ? 14 : 13 }

        // Spotlight's content badge is true only when the filename and every
        // direct/transliterated/fuzzy path/name signal failed.
        let contentMatch = item.sourceHit == nil
            && !item.title.localizedStandardContains(rawQuery)
            && nameRank == 5 && pathRank == 5
        return GlobalSearchRanking(
            query: term, spotlightNameRank: nameRank, spotlightPathRank: pathRank,
            mergeWeight: mergeWeight, contentMatch: contentMatch
        )
    }

    static func merge(apps: [GlobalSearchItem], documents: [GlobalSearchItem],
                      spotlight: [GlobalSearchItem],
                      related: [GlobalSearchItem] = [], query: String,
                      limit: Int = 45) -> [GlobalSearchItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var seen = Set<String>()
        let unique = (apps + documents + spotlight + related).filter {
            seen.insert($0.url.standardizedFileURL.path).inserted
        }
        // Filename, path, transliteration and typo ranking are comparatively
        // expensive. Keep them out of the sort comparator: Swift may invoke
        // that comparator O(n log n) times for the same candidate.
        // Spotlight results arrive with the same query-scoped rank used by its
        // top-N projection. Reuse it instead of repeating transliteration and
        // fuzzy path/name matching during the final provider merge.
        let needsDocumentRanking = unique.contains {
            $0.kind != .application && $0.searchRanking?.query != term
        }
        let queryTransliteration = needsDocumentRanking
            ? WorkspaceSearch.queryTransliterationKey(term) : nil
        let ranked = unique.map { item in
            let cached = item.searchRanking
            let ranking = cached?.query == term ? cached!
                : Self.ranking(for: item, query: term, queryTransliteration: queryTransliteration)
            return (item: item.withRanking(ranking), ranking: ranking)
        }.sorted { left, right in
            let a = left.ranking.mergeWeight
            let b = right.ranking.mergeWeight
            if a != b { return a < b }
            if a >= 6 {
                if let leftHit = left.item.sourceHit, let rightHit = right.item.sourceHit {
                    let leftScore = leftHit.score ?? -.infinity
                    let rightScore = rightHit.score ?? -.infinity
                    if leftScore != rightScore { return leftScore > rightScore }
                } else if left.item.sourceHit != nil {
                    // PKS carries a grounded snippet and canonical navigation; its score is not a Spotlight score.
                    return true
                } else if right.item.sourceHit != nil {
                    return false
                } else if left.item.spotlightRelevance != right.item.spotlightRelevance {
                    return left.item.spotlightRelevance > right.item.spotlightRelevance
                }
            }
            if left.item.title.count != right.item.title.count {
                return left.item.title.count < right.item.title.count
            }
            return left.item.title.localizedStandardCompare(right.item.title) == .orderedAscending
        }
        // Keep all direct-result slots. Related suggestions have a separate
        // eight-item budget so a large Spotlight list cannot hide them.
        let direct = ranked.lazy.filter { !$0.item.isRelated }.prefix(max(0, limit))
        let suggestions = ranked.lazy.filter(\.item.isRelated).prefix(8)
        return Array(direct.map(\.item)) + Array(suggestions.map(\.item))
    }
}

@MainActor
final class GlobalSearchResults: ObservableObject {
    @Published var query = "" {
        didSet { scheduleSearch() }
    }
    @Published private(set) var items: [GlobalSearchItem] = []
    @Published private(set) var scope: GlobalSearchScope = .global
    @Published private(set) var directoryScope: URL?
    @Published private(set) var typeFilter: GlobalSearchTypeFilter = .all
    @Published private(set) var selectedIndex = 0
    @Published private(set) var statusMessage: String?
    @Published private(set) var loading = false

    private var applications: [GlobalSearchItem]?
    private var applicationCatalogTask: Task<Void, Never>?
    private var isPresented = false
    private let spotlight = GlobalSpotlightLookup()
    private let libraryProvider: any GlobalLibrarySearchProviding
    private var appHits: [GlobalSearchItem] = []
    private var pksHits: [SearchHit] = []
    private var workspaceHits: [SearchHit] = []
    private var relatedHits: [GlobalSearchItem] = []
    private var spotlightHits: [GlobalSearchItem] = []
    private var unavailablePaths = Set<String>()
    private var searchTask: Task<Void, Never>?
    private var workspaceSearchTask: Task<Void, Never>?
    private var workspaceCoverage = WorkspaceSearch.Coverage()
    private var librarySearchUnavailable = false
    private var searchGeneration: UInt64 = 0
    private var spotlightSearchPending = false
    private var workspaceSearchPending = false
    private var librarySearchPending = false

    init(libraryProvider: any GlobalLibrarySearchProviding = EmbeddedPKSSearchProvider()) {
        self.libraryProvider = libraryProvider
    }

    var hasActiveWorkspace: Bool {
        (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?.root != nil
    }

    var canRetrySearch: Bool {
        isPresented && librarySearchUnavailable
            && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var showsNoMatches: Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return isPresented
            && GlobalSearchRanker.shouldStartDocumentSearch(for: text)
            && !loading
            && items.isEmpty
            && statusMessage == nil
    }

    private var isWorkspaceScoped: Bool {
        scope == .workspace || directoryScope != nil
    }

    var availableTypeFilters: [GlobalSearchTypeFilter] {
        isWorkspaceScoped ? [.all, .notes, .pdf, .otherFiles] : GlobalSearchTypeFilter.allCases
    }

    private func updateLoadingState() {
        loading = spotlightSearchPending || workspaceSearchPending || librarySearchPending
    }

    func start() {
        isPresented = true
        cancelPendingSearch()
        scope = .global
        directoryScope = nil
        typeFilter = .all
        query = ""
        items = []
        selectedIndex = 0
        workspaceCoverage = WorkspaceSearch.Coverage()
        librarySearchUnavailable = false
        unavailablePaths.removeAll()
        statusMessage = nil
        loadApplicationCatalogIfNeeded()
    }

    func cancel() {
        isPresented = false
        cancelPendingSearch()
        loading = false
    }

    func retrySearch() {
        guard canRetrySearch else { return }
        scheduleSearch()
    }

    private func cancelPendingSearch() {
        searchGeneration &+= 1
        searchTask?.cancel()
        searchTask = nil
        workspaceSearchTask?.cancel()
        workspaceSearchTask = nil
        spotlight.cancel()
        spotlightSearchPending = false
        workspaceSearchPending = false
        librarySearchPending = false
        updateLoadingState()
    }

    // Bundle discovery touches the filesystem and can be slow on first use.
    // Keep that work off the main actor; publish only if the palette is still open.
    private func loadApplicationCatalogIfNeeded() {
        guard applications == nil, applicationCatalogTask == nil else { return }
        applicationCatalogTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                GlobalApplicationCatalog.installed()
            }.value
            guard let self else { return }
            self.applications = loaded
            self.applicationCatalogTask = nil
            guard self.isPresented else { return }
            self.appHits = self.isWorkspaceScoped
                ? []
                : GlobalApplicationCatalog.matches(loaded, query: self.query)
            self.publish()
        }
    }

    func canSearch(in folder: URL) -> Bool {
        (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?
            .isSearchableWorkspaceDirectory(folder) ?? false
    }

    func search(in folder: URL) {
        guard canSearch(in: folder) else { return }
        scope = .workspace
        directoryScope = folder.standardizedFileURL
        if !availableTypeFilters.contains(typeFilter) { typeFilter = .all }
        scheduleSearch()
    }

    func setScope(_ scope: GlobalSearchScope) {
        guard self.scope != scope || directoryScope != nil else { return }
        self.scope = scope
        directoryScope = nil
        if !availableTypeFilters.contains(typeFilter) { typeFilter = .all }
        scheduleSearch()
    }

    func setTypeFilter(_ filter: GlobalSearchTypeFilter) {
        guard availableTypeFilters.contains(filter), typeFilter != filter else { return }
        typeFilter = filter
        selectedIndex = 0
        publish(resetSelection: true)
    }

    func clearDirectoryScope() {
        guard directoryScope != nil else { return }
        directoryScope = nil
        scheduleSearch()
    }

    static func makeStatusMessage(
        coverage: WorkspaceSearch.Coverage,
        libraryUnavailable: Bool,
        language: AppLanguage
    ) -> String? {
        var messages: [String] = []
        if libraryUnavailable {
            messages.append(language.text("Library search unavailable"))
        }
        if coverage.limited {
            messages.append(language.text("Partial workspace results"))
        }
        if coverage.skippedFiles > 0 {
            messages.append(String(
                format: language.text("%d note bodies not searched"),
                coverage.skippedFiles
            ))
        }
        return messages.isEmpty ? nil : messages.joined(separator: " · ")
    }

    private func updateStatusMessage() {
        statusMessage = Self.makeStatusMessage(
            coverage: workspaceCoverage,
            libraryUnavailable: librarySearchUnavailable,
            language: .current
        )
    }

    private func publish(resetSelection: Bool = false) {
        let selectedID = resetSelection ? nil : selected?.id
        let documentHits = WorkspaceSearch.merging(local: workspaceHits, remote: pksHits)
        let documents = documentHits.compactMap { hit -> GlobalSearchItem? in
            guard let file = hit.localFileURL else { return nil }
            return GlobalSearchItem.file(hit, url: file)
        }
        let workspaceOnly = isWorkspaceScoped
        let combined = GlobalSearchRanker.merge(
            apps: workspaceOnly ? [] : appHits.filter(typeFilter.includes),
            documents: documents.filter(typeFilter.includes),
            spotlight: workspaceOnly ? [] : spotlightHits.filter(typeFilter.includes),
            related: workspaceOnly ? [] : relatedHits.filter(typeFilter.includes),
            query: query
        ).filter {
            !unavailablePaths.contains($0.url.standardizedFileURL.path)
        }
        items = combined
        if let selectedID, let index = combined.firstIndex(where: { $0.id == selectedID }) {
            selectedIndex = index
        } else {
            selectedIndex = max(0, min(selectedIndex, max(0, combined.count - 1)))
        }
        if selected?.id != selectedID { prefetchSelectedFile() }
    }

    private func scheduleSearch() {
        cancelPendingSearch()
        let generation = searchGeneration
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scopedDirectory = directoryScope
        let workspaceOnly = isWorkspaceScoped
        selectedIndex = 0
        workspaceCoverage = WorkspaceSearch.Coverage()
        librarySearchUnavailable = false
        unavailablePaths.removeAll()
        statusMessage = nil
        let shouldSearch = GlobalSearchRanker.shouldStartDocumentSearch(for: text)
        let indexedFoldersEnabled = shouldSearch && UserDefaults.standard.bool(
            forKey: GlobalSearchPreferences.indexedFoldersEnabledKey
        )
        let notesModel = shouldSearch && (indexedFoldersEnabled || workspaceOnly)
            ? (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel
            : nil
        spotlightSearchPending = shouldSearch && !workspaceOnly
        workspaceSearchPending = shouldSearch && notesModel != nil
        librarySearchPending = shouldSearch && indexedFoldersEnabled && !workspaceOnly
        updateLoadingState()

        appHits = workspaceOnly
            ? []
            : GlobalApplicationCatalog.matches(applications ?? [], query: text)
        pksHits = []
        workspaceHits = []
        relatedHits = []
        spotlightHits = []
        publish()
        guard shouldSearch else { return }

        searchTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, self.searchGeneration == generation else { return }

            if !workspaceOnly {
                // Global discovery remains unchanged outside an explicit workspace or folder scope.
                self.spotlight.start(text) { [weak self] hits in
                    guard let self, self.searchGeneration == generation,
                          self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                    self.spotlightHits = hits
                    self.spotlightSearchPending = false
                    self.updateLoadingState()
                    self.publish()
                }
                // A slow or unavailable metadata index must not leave the palette
                // looking stuck. Late Spotlight results are still accepted.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self, self.searchGeneration == generation,
                          self.spotlightSearchPending else { return }
                    self.spotlightSearchPending = false
                    self.updateLoadingState()
                }
            }

            if let notesModel {
                self.workspaceSearchTask = Task { [weak self] in
                    let result = await notesModel.searchWorkspace(text, within: scopedDirectory) { [weak self] partial in
                        guard let self, !Task.isCancelled, self.searchGeneration == generation,
                              self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                        self.workspaceHits = partial.hits
                        self.workspaceCoverage = partial.coverage
                        self.publish()
                    }
                    guard let self, !Task.isCancelled, self.searchGeneration == generation,
                          self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                    self.workspaceHits = result.hits
                    self.workspaceCoverage = result.coverage
                    self.updateStatusMessage()
                    self.publish()
                    self.workspaceSearchPending = false
                    self.workspaceSearchTask = nil
                    self.updateLoadingState()
                }
            }

            guard indexedFoldersEnabled, !workspaceOnly else {
                self.searchTask = nil
                self.updateLoadingState()
                return
            }

            do {
                let hits = try await self.libraryProvider.search(text, mode: "auto", limit: 40)
                guard !Task.isCancelled, self.searchGeneration == generation,
                      self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                var seen = Set<String>()
                self.pksHits = hits.filter { hit in
                    guard let file = hit.localFileURL else { return false }
                    return seen.insert(file.standardizedFileURL.path).inserted
                }
                self.librarySearchUnavailable = false
                self.updateStatusMessage()
                // Primary results are ready; optional related retrieval must not hold the main spinner.
                self.librarySearchPending = false
                self.updateLoadingState()
                self.publish()

                if GlobalSearchRanker.shouldFindRelated(text), self.pksHits.count < 15 {
                    do {
                        let relatedResults = try await self.libraryProvider.search(
                            text,
                            mode: "related",
                            limit: 12
                        )
                        guard !Task.isCancelled, self.searchGeneration == generation,
                              self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                        var seen = Set<String>()
                        self.relatedHits = relatedResults.compactMap { hit in
                            guard let file = hit.localFileURL,
                                  seen.insert(file.standardizedFileURL.path).inserted else { return nil }
                            return GlobalSearchItem.file(hit, url: file, isRelated: true)
                        }
                        self.publish()
                    } catch is CancellationError {
                        return
                    } catch {
                        // Optional related suggestions must not break primary search.
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.searchGeneration == generation,
                      self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                self.librarySearchUnavailable = true
                self.updateStatusMessage()
                self.librarySearchPending = false
                self.updateLoadingState()
            }
            guard self.searchGeneration == generation else { return }
            self.librarySearchPending = false
            self.updateLoadingState()
            self.searchTask = nil
        }
    }

    static func unavailableItemMessage(chinese: Bool) -> String {
        chinese ? "此项目已被移动或删除" : "This item was moved or deleted."
    }

    func discardUnavailable(_ item: GlobalSearchItem) {
        unavailablePaths.insert(item.url.standardizedFileURL.path)
        items.removeAll { $0.id == item.id }
        selectedIndex = max(0, min(selectedIndex, max(0, items.count - 1)))
        statusMessage = Self.unavailableItemMessage(
            chinese: AppLanguage.current.resolved == .simplifiedChinese
        )
    }

    @Published private(set) var keyboardNavigationSequence: UInt64 = 0

    func moveSelection(_ offset: Int) {
        guard !items.isEmpty else { return }
        let next = max(0, min(items.count - 1, selectedIndex + offset))
        if selectedIndex != next {
            selectedIndex = next
        }
        keyboardNavigationSequence &+= 1
        prefetchSelectedFile()
    }

    var selected: GlobalSearchItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    func select(_ item: GlobalSearchItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }),
           selectedIndex != index {
            selectedIndex = index
            prefetchSelectedFile()
        }
    }

    private func prefetchSelectedFile() {
        guard let selected, case .file = selected.kind,
              let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel else { return }
        model.prefetchFile(selected.url)
    }
}

enum GlobalSearchShortcutFeedback: Equatable {
    case enabled(String)
    case handlerUnavailable
    case registrationConflict
    case recordingRejected

    var isError: Bool {
        if case .enabled = self { return false }
        return true
    }

    func message(chinese: Bool) -> String {
        switch self {
        case .enabled(let label):
            return (chinese ? "已启用 " : "Enabled ") + label
        case .handlerUnavailable:
            return chinese ? "无法启用全局快捷键" : "Unable to enable global shortcut."
        case .registrationConflict:
            return chinese ? "无法注册快捷键，请检查是否被其他应用占用"
                           : "Shortcut unavailable. Another app may be using it."
        case .recordingRejected:
            return chinese ? "该快捷键不可用，请换一个组合"
                           : "Shortcut unavailable. Choose another combination."
        }
    }
}

@MainActor
final class GlobalSearchController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = GlobalSearchController()

    private var quickLookWindow: NSPanel?
    private var quickLookView: QLPreviewView?

    @Published private(set) var shortcutStatus = ""
    @Published private(set) var shortcutStatusIsError = false
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private let results = GlobalSearchResults()

    static func shouldHandlePaletteKey(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard keyCode == 53 || keyCode == 125 || keyCode == 126 else { return false }
        // VoiceOver uses Control+Option or Caps Lock for navigation. Keep those,
        // Command/Shift shortcuts, and any other user-modified command in the
        // responder chain. macOS arrow-key NSEvents can carry .function and
        // .numericPad even when the user did not press a modifier, so those
        // system-attached flags must not suppress palette navigation.
        let reservedModifiers: NSEvent.ModifierFlags = [
            .command, .control, .option, .shift, .capsLock
        ]
        return modifiers.intersection(reservedModifiers).isEmpty
    }

    static func shouldRoutePaletteKey(
        eventWindowNumber: Int,
        panelWindowNumber: Int?,
        keyWindowNumber: Int?
    ) -> Bool {
        guard let panelWindowNumber else { return false }
        return eventWindowNumber == panelWindowNumber || keyWindowNumber == panelWindowNumber
    }

    private func report(_ feedback: GlobalSearchShortcutFeedback) {
        shortcutStatus = feedback.message(chinese: AppLanguage.current.resolved == .simplifiedChinese)
        shortcutStatusIsError = feedback.isError
    }

    func install() {
        configure()
    }

    func configure() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        guard UserDefaults.standard.bool(forKey: GlobalSearchPreferences.enabledKey) else {
            shortcutStatus = ""
            shortcutStatusIsError = false
            dismiss()
            return
        }
        if handler == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                          eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                guard let userData else { return noErr }
                let controller = Unmanaged<GlobalSearchController>
                    .fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { controller.present() }
                return noErr
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else {
                report(.handlerUnavailable)
                return
            }
        }
        let binding = GlobalSearchKeyBinding.resolved(UserDefaults.standard.string(
            forKey: GlobalSearchPreferences.shortcutKey))
        let identifier = EventHotKeyID(signature: OSType(0x4C465347), id: 1)
        let status = RegisterEventHotKey(binding.keyCode, binding.modifiers,
                                         identifier, GetApplicationEventTarget(), 0, &hotKey)
        report(status == noErr ? .enabled(binding.label) : .registrationConflict)
    }

    /// A failed registration must not replace the last working global shortcut.
    func applyRecordedShortcut(_ binding: GlobalSearchKeyBinding) -> Bool {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: GlobalSearchPreferences.shortcutKey)
        defaults.set(binding.storedValue, forKey: GlobalSearchPreferences.shortcutKey)
        configure()
        guard hotKey != nil else {
            if let previous {
                defaults.set(previous, forKey: GlobalSearchPreferences.shortcutKey)
            } else {
                defaults.removeObject(forKey: GlobalSearchPreferences.shortcutKey)
            }
            configure()
            report(.recordingRejected)
            return false
        }
        return true
    }

    func present() {
        if let panel, panel.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        // Recreate the view when a previously hidden panel is invoked again.
        dismiss()
        results.start()
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isFloatingPanel = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.hidesOnDeactivate = true
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.transient, .fullScreenAuxiliary]
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.contentView = NSHostingView(rootView: GlobalSearchPalette(results: results))
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: frame.midX - 340, y: frame.maxY - 570))
        } else {
            window.center()
        }
        panel = window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let panel = self.panel,
                  Self.shouldRoutePaletteKey(
                    eventWindowNumber: event.windowNumber,
                    panelWindowNumber: panel.windowNumber,
                    keyWindowNumber: NSApp.keyWindow?.windowNumber
                  ),
                  Self.shouldHandlePaletteKey(
                    keyCode: event.keyCode,
                    modifiers: event.modifierFlags
                  ) else { return event }
            switch event.keyCode {
            case 53: self.dismiss(); return nil
            case 125: self.results.moveSelection(1); return nil
            case 126: self.results.moveSelection(-1); return nil
            default: return event
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        results.cancel()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel?.close()
        panel = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? NSPanel else { return }
        if closingPanel === quickLookWindow {
            quickLookView?.close()
            quickLookView = nil
            quickLookWindow = nil
            return
        }
        guard closingPanel === panel else { return }
        results.cancel()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel = nil
    }

    func open(_ item: GlobalSearchItem) {
        switch item.kind {
        case .application:
            dismiss()
            NSWorkspace.shared.openApplication(at: item.url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
                guard error != nil else { return }
                Task { @MainActor in self?.reportOpenFailure() }
            }
        case .file, .folder:
            guard GlobalSearchItem.actionTargetExists(item) else {
                results.discardUnavailable(item)
                return
            }
            if let hit = item.sourceHit,
               let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel {
                dismiss()
                // Reuse the sole note-navigation authority, including dirty-draft
                // confirmation and exact Markdown match handling.
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first(where: {
                    $0.isVisible && !($0 is NSPanel)
                })?.makeKeyAndOrderFront(nil)
                model.openResult(hit)
            } else if let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel,
                      GlobalSearchItem.isLeafspanWorkspaceDocument(item, in: model.root) {
                dismiss()
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first(where: {
                    $0.isVisible && !($0 is NSPanel)
                })?.makeKeyAndOrderFront(nil)
                // Spotlight results in the active workspace have no PKS hit,
                // but still use the same dirty-draft, PDF and Markdown opener.
                model.openFile(item.url)
            } else if let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel,
                      GlobalSearchItem.isLeafspanWorkspacePreviewableImage(item, in: model.root) {
                // Workspace images are a supported Leafspan content type. Keep Open
                // inside Leafspan with its native Quick Look panel instead of handing
                // the file to Preview or another default application.
                preview(item)
            } else {
                let opened = NSWorkspace.shared.open(item.url)
                dismiss()
                if !opened { reportOpenFailure() }
            }
        }
    }

    private func reportOpenFailure() {
        guard let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
        model.message = AppLanguage.current.text("Unable to open this item")
    }

    func reveal(_ item: GlobalSearchItem) {
        guard GlobalSearchItem.actionTargetExists(item) else {
            results.discardUnavailable(item)
            return
        }
        dismiss()
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func locateInLeafspan(_ item: GlobalSearchItem) {
        guard let model = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel,
              let root = model.root,
              GlobalSearchItem.isLeafspanWorkspaceItem(item, in: root) else { return }
        guard GlobalSearchItem.actionTargetExists(item) else {
            results.discardUnavailable(item)
            return
        }
        dismiss()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: NotesMenuEvent.revealCurrentFile, object: item.url)
    }

    func preview(_ item: GlobalSearchItem) {
        guard item.supportsQuickLook else { return }
        guard GlobalSearchItem.actionTargetExists(item) else {
            results.discardUnavailable(item)
            return
        }
        dismiss()
        if let quickLookWindow, let quickLookView {
            quickLookView.previewItem = item.url as NSURL
            quickLookWindow.title = item.fileName
            NSApp.activate(ignoringOtherApps: true)
            quickLookWindow.makeKeyAndOrderFront(nil)
            return
        }

        let previewFrame = NSRect(x: 0, y: 0, width: 760, height: 560)
        guard let previewView = QLPreviewView(frame: previewFrame, style: .normal) else { return }
        previewView.shouldCloseWithWindow = false
        previewView.autoresizingMask = [.width, .height]
        previewView.previewItem = item.url as NSURL

        let window = NSPanel(
            contentRect: previewFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = item.fileName
        window.isFloatingPanel = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = previewView
        quickLookView = previewView
        quickLookWindow = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func copyName(_ item: GlobalSearchItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.fileName, forType: .string)
    }

    func copyPath(_ item: GlobalSearchItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.url.path, forType: .string)
    }
}


private struct GlobalSearchPalette: View {
    @ObservedObject var results: GlobalSearchResults
    @FocusState private var searchFocused: Bool

    private var chinese: Bool {
        AppLanguage.current.resolved == .simplifiedChinese
    }

    private var trimmedQuery: String {
        results.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resultCountText: String {
        chinese ? "\(results.items.count) 个结果" : "\(results.items.count) results"
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            filterBar
            Divider().opacity(0.55)
            resultArea
            footer
        }
        .onAppear {
            DispatchQueue.main.async { searchFocused = true }
        }
        .frame(width: 680, height: 500)
        .background(.regularMaterial)
    }

    private var searchHeader: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(
                chinese ? "搜索应用、文件和文档内容" : "Search apps, files and document contents",
                text: $results.query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 18, weight: .regular))
            .focused($searchFocused)
            .onSubmit {
                if let item = results.selected {
                    GlobalSearchController.shared.open(item)
                }
            }
            .accessibilityLabel(chinese ? "搜索应用、文件和文档内容" : "Search apps, files and document contents")
            .accessibilityIdentifier("leafspan-global-search-input")

            if results.loading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(chinese ? "正在搜索" : "Searching")
            }

            if !results.query.isEmpty {
                Button {
                    results.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(chinese ? "清除搜索" : "Clear Search")
                .accessibilityLabel(chinese ? "清除搜索" : "Clear search")
                .accessibilityIdentifier("leafspan-global-search-clear-query")
            }

            Button {
                GlobalSearchController.shared.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(chinese ? "关闭" : "Close")
            .accessibilityLabel(chinese ? "关闭全局搜索" : "Close global search")
            .accessibilityIdentifier("leafspan-global-search-cancel")
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button {
                    results.setScope(.global)
                } label: {
                    if results.scope == .global && results.directoryScope == nil {
                        Label(chinese ? "全局" : "Global", systemImage: "checkmark")
                    } else {
                        Text(chinese ? "全局" : "Global")
                    }
                }
                Button {
                    results.setScope(.workspace)
                } label: {
                    if results.scope == .workspace {
                        Label(chinese ? "当前工作区" : "This Workspace", systemImage: "checkmark")
                    } else {
                        Text(chinese ? "当前工作区" : "This Workspace")
                    }
                }
                .disabled(!results.hasActiveWorkspace)
            } label: {
                Label(
                    results.directoryScope?.lastPathComponent ?? results.scope.title(chinese: chinese),
                    systemImage: results.directoryScope == nil ? "scope" : "folder"
                )
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(chinese ? "搜索范围" : "Search scope")
            .accessibilityValue(results.directoryScope?.lastPathComponent ?? results.scope.title(chinese: chinese))
            .accessibilityIdentifier("leafspan-global-search-scope-filter")

            Menu {
                ForEach(results.availableTypeFilters) { filter in
                    Button {
                        results.setTypeFilter(filter)
                    } label: {
                        if results.typeFilter == filter {
                            Label(filter.title(chinese: chinese), systemImage: "checkmark")
                        } else {
                            Text(filter.title(chinese: chinese))
                        }
                    }
                }
            } label: {
                Label(results.typeFilter.title(chinese: chinese), systemImage: "line.3.horizontal.decrease")
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(chinese ? "结果类型" : "Result type")
            .accessibilityValue(results.typeFilter.title(chinese: chinese))
            .accessibilityIdentifier("leafspan-global-search-type-filter")

            if results.directoryScope != nil {
                Button {
                    results.clearDirectoryScope()
                } label: {
                    Label(chinese ? "清除文件夹" : "Clear Folder", systemImage: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(chinese ? "清除文件夹范围" : "Clear folder scope")
                .accessibilityIdentifier("leafspan-global-search-clear-folder-scope")
            }

            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var resultArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    stateView

                    ForEach(Array(results.items.enumerated()), id: \.element.id) { index, item in
                        let workspaceRoot = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?.root
                        let canLocateInLeafspan = GlobalSearchItem.isLeafspanWorkspaceItem(item, in: workspaceRoot)

                        if item.isRelated && (index == 0 || !results.items[index - 1].isRelated) {
                            Text(chinese ? "可能相关" : "Possibly related")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12)
                                .padding(.top, 12)
                                .padding(.bottom, 3)
                                .accessibilityAddTraits(.isHeader)
                        }

                        resultRow(item: item, index: index, canLocateInLeafspan: canLocateInLeafspan)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: results.keyboardNavigationSequence) { _, _ in
                let index = results.selectedIndex
                guard results.items.indices.contains(index) else { return }
                withAnimation(.none) {
                    proxy.scrollTo(results.items[index].id, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var stateView: some View {
        if trimmedQuery.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(chinese ? "输入关键词开始搜索" : "Type to search")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(chinese ? "可搜索应用、当前工作区与已索引资料" : "Apps, your workspace, and indexed library files")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 78)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("leafspan-global-search-idle")
        } else if results.loading && results.items.isEmpty {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(chinese ? "正在搜索…" : "Searching…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 72)
            .accessibilityIdentifier("leafspan-global-search-loading")
        } else if results.items.isEmpty, let status = results.statusMessage {
            VStack(spacing: 7) {
                Image(systemName: "exclamationmark.magnifyingglass")
                    .font(.system(size: 23, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(chinese ? "搜索未完全可用" : "Search is partially unavailable")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 68)
            .padding(.horizontal, 48)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("leafspan-global-search-unavailable")
        } else if results.showsNoMatches {
            VStack(spacing: 7) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 23, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(AppLanguage.current.text("No matches"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(chinese ? "尝试更短的关键词或切换搜索范围" : "Try a shorter query or a different scope")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 68)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("leafspan-global-search-no-results")
        }
    }

    private func resultRow(
        item: GlobalSearchItem,
        index: Int,
        canLocateInLeafspan: Bool
    ) -> some View {
        let selected = results.selectedIndex == index
        return Button {
            GlobalSearchController.shared.open(item)
        } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(nsImage: GlobalSearchIconCache.icon(for: item))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .lineLimit(1)
                        .font(.system(size: 13.5, weight: .medium))

                    Text(item.subtitle)
                        .lineLimit(1)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if let snippet = item.snippet,
                       !snippet.isEmpty,
                       snippet != item.subtitle {
                        Text(snippet)
                            .lineLimit(2)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    } else if item.spotlightContentMatch {
                        Text(chinese ? "正文匹配" : "Content match")
                            .lineLimit(1)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 6)

                if selected {
                    Text("↵")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.12) : .clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.accessibilityDetails(chinese: chinese))
        .accessibilityHint(chinese ? "打开此结果" : "Opens this result")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovering in
            if hovering { results.select(item) }
        }
        .contextMenu {
            if case .folder = item.kind, results.canSearch(in: item.url) {
                Button(chinese ? "在此文件夹中搜索" : "Search in This Folder") {
                    results.search(in: item.url)
                }
                .accessibilityIdentifier("leafspan-global-search-folder-scope")
            }
            if canLocateInLeafspan {
                Button(chinese ? "在 Leafspan 文件树中定位" : "Reveal in Leafspan") {
                    GlobalSearchController.shared.locateInLeafspan(item)
                }
                .accessibilityIdentifier("leafspan-global-search-locate-in-tree")
            }
            Button(chinese ? "打开" : "Open") {
                GlobalSearchController.shared.open(item)
            }
            if item.supportsQuickLook {
                Button(chinese ? "快速查看" : "Quick Look") {
                    GlobalSearchController.shared.preview(item)
                }
                .accessibilityIdentifier("leafspan-global-search-preview")
            }
            Button(chinese ? "在 Finder 中显示" : "Show in Finder") {
                GlobalSearchController.shared.reveal(item)
            }
            Button(chinese ? "复制路径" : "Copy Path") {
                GlobalSearchController.shared.copyPath(item)
            }
            Button(chinese ? "复制名称" : "Copy Name") {
                GlobalSearchController.shared.copyName(item)
            }
        }
        .accessibilityIdentifier("leafspan-global-result-\(index)")
    }

    @ViewBuilder
    private var footer: some View {
        if let status = results.statusMessage {
            Divider().opacity(0.55)
            HStack(spacing: 10) {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if results.canRetrySearch {
                    Button(AppLanguage.current.text("Retry")) {
                        results.retrySearch()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityIdentifier("leafspan-global-search-retry")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        } else if !results.items.isEmpty {
            Divider().opacity(0.4)
            HStack(spacing: 10) {
                Text(resultCountText)
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 0)

                Text(chinese ? "↑↓ 选择" : "↑↓ Select")
                Text(chinese ? "↵ 打开" : "↵ Open")
                Text("Esc")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .accessibilityHidden(true)
        }
    }
}

struct GlobalSearchSettingsView: View {
    @AppStorage(GlobalSearchPreferences.enabledKey) private var enabled = false
    @AppStorage(GlobalSearchPreferences.indexedFoldersEnabledKey) private var indexedFoldersEnabled = false
    @AppStorage(GlobalSearchPreferences.shortcutKey) private var shortcut = GlobalSearchShortcut.defaultChoice.rawValue
    @ObservedObject private var controller = GlobalSearchController.shared
    @StateObject private var librarySettings = EmbeddedPKSLibrarySettingsModel()
    @State private var recording = false
    @State private var recordingMonitor: Any?
    @State private var recordingHint: String?

    private var chinese: Bool { AppLanguage.current.resolved == .simplifiedChinese }

    var body: some View {
        Form {
            Section(chinese ? "搜索资料库" : "Search Library") {
                Toggle(
                    chinese ? "搜索额外资料库文件夹" : "Search additional library folders",
                    isOn: $indexedFoldersEnabled
                )
                Text(chinese
                     ? "当前工作区始终由 Leafspan 本地搜索；这里添加的文件夹使用离线 PKS 索引，不需要后台服务。"
                     : "The active workspace is always searched locally. Added folders use Leafspan's offline PKS index and require no background service.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if librarySettings.sources.isEmpty {
                    Text(chinese ? "尚未添加额外资料库" : "No additional library folders")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(librarySettings.sources) { source in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name).lineLimit(1)
                                Text(source.lastKnownPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            Spacer(minLength: 4)
                            if librarySettings.workingSourceID == source.id {
                                ProgressView().controlSize(.small)
                            }
                            Button {
                                Task { _ = try? await librarySettings.refresh(source) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                            .help(chinese ? "刷新索引" : "Refresh Index")
                            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
                            Button(role: .destructive) {
                                Task { await librarySettings.remove(source) }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help(chinese ? "移除资料库" : "Remove Library")
                            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
                        }
                    }
                }

                HStack {
                    Button(chinese ? "添加文件夹…" : "Add Folder…") {
                        chooseLibraryFolder()
                    }
                    .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
                    Button(chinese ? "全部刷新" : "Refresh All") {
                        Task { await librarySettings.refreshAll() }
                    }
                    .disabled(librarySettings.sources.isEmpty || librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil)
                    Button(chinese ? "优化索引" : "Optimize Index") {
                        Task { await librarySettings.optimizeIndexStorage() }
                    }
                    .disabled(librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil || librarySettings.isAuditingAttachments)
                    Button(chinese ? "检查孤立附件" : "Check Orphaned Attachments") {
                        Task { await librarySettings.auditOrphanedAttachments() }
                    }
                    .disabled(librarySettings.sources.isEmpty || librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil || librarySettings.isAuditingAttachments)
                    if librarySettings.isRefreshingAll || librarySettings.isAuditingAttachments {
                        ProgressView().controlSize(.small)
                    }
                }
                if librarySettings.indexDatabaseBytes > 0 {
                    let sizeText = ByteCountFormatter.string(
                        fromByteCount: Int64(min(librarySettings.indexDatabaseBytes, UInt64(Int64.max))),
                        countStyle: .file
                    )
                    Text(chinese ? "离线派生索引占用：\(sizeText)" : "Offline derived index: \(sizeText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let audit = librarySettings.lastAttachmentAuditReport, !audit.orphanedAttachments.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(audit.orphanedAttachments.prefix(5), id: \.url) { item in
                            let itemSize = ByteCountFormatter.string(
                                fromByteCount: Int64(min(item.byteSize, UInt64(Int64.max))),
                                countStyle: .file
                            )
                            Text("• \(item.relativePath) (\(itemSize))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if audit.orphanedAttachments.count > 5 {
                            Text(chinese
                                 ? "另有 \(audit.orphanedAttachments.count - 5) 个未显示…"
                                 : "and \(audit.orphanedAttachments.count - 5) more…")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let status = librarySettings.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(librarySettings.statusIsError ? Color.red : Color.secondary)
                }
            }

            Section(chinese ? "快捷键" : "Shortcut") {
            Toggle(chinese ? "启用全局快捷键" : "Enable global shortcut", isOn: $enabled)
            HStack {
                Text(chinese ? "全局快捷键" : "Global shortcut")
                Spacer()
                Button(recording
                       ? (chinese ? "按下快捷键…" : "Press shortcut…")
                       : GlobalSearchKeyBinding.resolved(shortcut).label) {
                    if recording { stopRecording() } else { beginRecording() }
                }
                .disabled(!enabled)
                .accessibilityIdentifier("leafspan-global-search-record-shortcut")
            }
            if recording {
                Text(chinese ? "同时按至少两个修饰键和一个键；Esc 取消"
                             : "Press two modifiers and a key; Esc cancels")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let recordingHint {
                Text(recordingHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if enabled {
                Text(controller.shortcutStatus)
                    .font(.caption)
                    .foregroundStyle(controller.shortcutStatusIsError ? Color.red : Color.secondary)
                    .accessibilityIdentifier("leafspan-global-search-shortcut-status")
            }
            Button(chinese ? "打开全局搜索" : "Open Global Search") { controller.present() }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 12)
        .onAppear { controller.configure() }
        .task { await librarySettings.reload() }
        .task { await librarySettings.refreshDiagnostics() }
        .onDisappear { stopRecording() }
        .onChange(of: enabled) { _, newValue in
            if !newValue { stopRecording() }
            controller.configure()
        }
    }

    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = chinese ? "添加" : "Add"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let workspace = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?.root
        Task {
            let registered = await librarySettings.add(folder: folder, excludingWorkspace: workspace)
            if registered { indexedFoldersEnabled = true }
        }
    }

    private func beginRecording() {
        stopRecording()
        recordingHint = nil
        recording = true
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            guard let binding = GlobalSearchKeyBinding.captured(event) else {
                recordingHint = chinese
                    ? "请使用至少两个修饰键，避免与系统快捷键冲突"
                    : "Use at least two modifiers to avoid system shortcuts"
                return nil
            }
            let accepted = controller.applyRecordedShortcut(binding)
            if accepted {
                shortcut = binding.storedValue
                recordingHint = nil
            } else {
                recordingHint = chinese
                    ? "快捷键被占用，原快捷键已保留"
                    : "Shortcut unavailable; previous shortcut retained"
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
            self.recordingMonitor = nil
        }
        recording = false
    }
}


@MainActor
private enum GlobalSearchIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let store = NSCache<NSString, NSImage>()
        store.countLimit = 256
        return store
    }()

    static func icon(for item: GlobalSearchItem) -> NSImage {
        let key: String
        switch item.kind {
        case .application, .folder:
            key = "path:" + item.url.path
        case .file:
            let ext = item.url.pathExtension.lowercased()
            key = ext.isEmpty ? ("path:" + item.url.path) : ("ext:" + ext)
        }
        let nsKey = key as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: item.url.path)
        cache.setObject(image, forKey: nsKey)
        return image
    }
}
