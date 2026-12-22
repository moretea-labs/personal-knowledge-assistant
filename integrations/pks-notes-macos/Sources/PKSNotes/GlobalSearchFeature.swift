import AppKit
import Carbon.HIToolbox
import Foundation
import LeafspanShared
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
            return ["md", "markdown", "leafnote"].contains(item.url.pathExtension.lowercased())
        case .pdf:
            guard case .file = item.kind else { return false }
            return item.url.pathExtension.lowercased() == "pdf"
        case .otherFiles:
            guard case .file = item.kind else { return false }
            return !["md", "markdown", "leafnote", "pdf"].contains(item.url.pathExtension.lowercased())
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
        return ["md", "markdown", "pdf", "leafnote"].contains(item.url.pathExtension.lowercased())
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
        let qKey = WorkspaceSearch.queryTransliterationKey(q)
        return apps.compactMap { app -> (Int, GlobalSearchItem)? in
            let title = app.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let bundle = app.url.deletingPathExtension().lastPathComponent
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if title == q || bundle == q { return (0, app) }
            if title.hasPrefix(q) || bundle.hasPrefix(q) { return (1, app) }
            if title.contains(q) || bundle.contains(q) { return (2, app) }
            if WorkspaceSearch.transliteratedContains(app.title, queryKey: qKey, useASCIIIndexFastPath: true) { return (3, app) }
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
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.pathComponents
        var raw = url.deletingLastPathComponent().standardizedFileURL.pathComponents
        if raw.starts(with: home) { raw.removeFirst(home.count) }
        else if raw.count >= 2 && raw[0] == "/" && raw[1] == "Users" { raw.removeFirst(min(3, raw.count)) }
        let folders = raw.filter { $0 != "/" }.map {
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
    private var spotlightTimeoutTask: Task<Void, Never>?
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
        workspaceSearchTask?.cancel(); workspaceSearchTask = nil
        spotlightTimeoutTask?.cancel(); spotlightTimeoutTask = nil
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

    /// Active Leafspan workspace notes and bodies are always searchable whenever
    /// a workspace is open, independent of the optional Additional Indexed Folders setting.
    static func shouldSearchActiveWorkspace(
        shouldStartSearch: Bool,
        hasActiveWorkspace: Bool
    ) -> Bool {
        shouldStartSearch && hasActiveWorkspace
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
        let ok: (GlobalSearchItem) -> Bool = { [filter = typeFilter, unavailablePaths] in filter.includes($0) && !unavailablePaths.contains($0.url.standardizedFileURL.path) }
        let combined = GlobalSearchRanker.merge(apps: workspaceOnly ? [] : appHits.filter(ok), documents: documents.filter(ok), spotlight: workspaceOnly ? [] : spotlightHits.filter(ok), related: workspaceOnly ? [] : relatedHits.filter(ok), query: query)
        items = combined
        if let selectedID, let index = combined.firstIndex(where: { $0.id == selectedID }) {
            selectedIndex = index
        } else {
            selectedIndex = max(0, min(selectedIndex, max(0, combined.count - 1)))
        }
        if selected?.id != selectedID { prefetchSelectedFile() }
    }

    private func isCurrentSearch(generation: UInt64, text: String) -> Bool {
        !Task.isCancelled && searchGeneration == generation && query.trimmingCharacters(in: .whitespacesAndNewlines) == text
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
        let indexedFoldersEnabled = shouldSearch && UserDefaults.standard.bool(forKey: GlobalSearchPreferences.indexedFoldersEnabledKey)
        let activeModel = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel
        let notesModel = Self.shouldSearchActiveWorkspace(shouldStartSearch: shouldSearch, hasActiveWorkspace: activeModel?.root != nil) ? activeModel : nil
        spotlightSearchPending = shouldSearch && !workspaceOnly
        workspaceSearchPending = notesModel != nil
        librarySearchPending = shouldSearch && indexedFoldersEnabled && !workspaceOnly
        updateLoadingState()
        appHits = workspaceOnly ? [] : GlobalApplicationCatalog.matches(applications ?? [], query: text)
        pksHits = []
        workspaceHits = []
        relatedHits = []
        spotlightHits = []
        publish()
        guard shouldSearch else { return }
        if let notesModel {
            startWorkspaceSearchTask(notesModel: notesModel, text: text, scopedDirectory: scopedDirectory, generation: generation)
        }
        startExternalSearchTask(text: text, workspaceOnly: workspaceOnly, indexedFoldersEnabled: indexedFoldersEnabled, generation: generation)
    }

    private func startWorkspaceSearchTask(notesModel: NotesModel, text: String, scopedDirectory: URL?, generation: UInt64) {
        // Start local active-workspace search quickly (35ms debounce) so note titles and bodies appear quickly.
        workspaceSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000)
            guard let self, !Task.isCancelled, self.searchGeneration == generation else { return }
            let result = await notesModel.searchWorkspace(text, within: scopedDirectory) { [weak self] partial in
                guard let self, self.isCurrentSearch(generation: generation, text: text) else { return }
                self.workspaceHits = partial.hits
                self.workspaceCoverage = partial.coverage
                self.publish()
            }
            guard self.isCurrentSearch(generation: generation, text: text) else { return }
            self.workspaceHits = result.hits
            self.workspaceCoverage = result.coverage
            self.updateStatusMessage()
            self.publish()
            self.workspaceSearchPending = false
            self.workspaceSearchTask = nil
            self.updateLoadingState()
        }
    }

    private func startExternalSearchTask(text: String, workspaceOnly: Bool, indexedFoldersEnabled: Bool, generation: UInt64) {
        searchTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, self.searchGeneration == generation else { return }
            if !workspaceOnly { self.startSpotlightSearch(text: text, generation: generation) }
            guard indexedFoldersEnabled, !workspaceOnly else {
                self.searchTask = nil
                self.updateLoadingState()
                return
            }
            guard await self.runLibrarySearch(text: text, generation: generation), self.searchGeneration == generation else { return }
            self.librarySearchPending = false
            self.updateLoadingState()
            self.searchTask = nil
        }
    }

    private func startSpotlightSearch(text: String, generation: UInt64) {
        // Global discovery remains unchanged outside an explicit workspace or folder scope.
        spotlight.start(text) { [weak self] hits in
            guard let self, self.searchGeneration == generation, self.query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
            self.spotlightTimeoutTask?.cancel(); self.spotlightTimeoutTask = nil
            self.spotlightHits = hits
            self.spotlightSearchPending = false
            self.updateLoadingState()
            self.publish()
        }
        // A slow or unavailable metadata index must not leave the palette stuck; late results are still accepted.
        spotlightTimeoutTask?.cancel()
        spotlightTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled, self.searchGeneration == generation, self.spotlightSearchPending else { return }
            self.spotlightSearchPending = false
            self.spotlightTimeoutTask = nil
            self.updateLoadingState()
        }
    }

    private func runLibrarySearch(text: String, generation: UInt64) async -> Bool {
        do {
            let hits = try await libraryProvider.search(text, mode: "auto", limit: 40)
            guard isCurrentSearch(generation: generation, text: text) else { return false }
            pksHits = Self.deduplicatedHits(hits)
            librarySearchUnavailable = false
            updateStatusMessage()
            // Primary results are ready; optional related retrieval must not hold the main spinner.
            librarySearchPending = false
            updateLoadingState()
            publish()
            if GlobalSearchRanker.shouldFindRelated(text), pksHits.count < 15 {
                await fetchRelatedLibraryHits(text: text, generation: generation)
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrentSearch(generation: generation, text: text) else { return false }
            librarySearchUnavailable = true
            updateStatusMessage()
            librarySearchPending = false
            updateLoadingState()
            return true
        }
    }

    private func fetchRelatedLibraryHits(text: String, generation: UInt64) async {
        do {
            let relatedResults = try await libraryProvider.search(text, mode: "related", limit: 12)
            guard isCurrentSearch(generation: generation, text: text) else { return }
            relatedHits = Self.deduplicatedHits(relatedResults).compactMap { hit in
                hit.localFileURL.map { GlobalSearchItem.file(hit, url: $0, isRelated: true) }
            }
            publish()
        } catch {
            // Optional related suggestions must not break primary search.
        }
    }

    private static func deduplicatedHits(_ hits: [SearchHit]) -> [SearchHit] {
        var seen = Set<String>()
        return hits.filter { hit in
            hit.localFileURL.map { seen.insert($0.standardizedFileURL.path).inserted } ?? false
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
    private var panelExpanded = false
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

    /// True while an input method (e.g. Pinyin) has uncommitted marked text in the
    /// panel's field editor. Palette shortcuts must not steal keys from candidate
    /// selection, cancellation or commit in that state.
    static func isComposingText(in window: NSWindow) -> Bool {
        guard let textView = window.firstResponder as? NSTextView else { return false }
        return textView.hasMarkedText()
    }

    /// ⌘1 / ⌘2 select Global / This Workspace. Uses physical key codes for the
    /// digit row so the shortcut stays on the same keys on AZERTY layouts.
    static func paletteScopeShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> GlobalSearchScope? {
        let mods = modifiers.intersection([.command, .control, .option, .shift, .capsLock])
        guard mods == .command else { return nil }
        switch Int(keyCode) {
        case kVK_ANSI_1: return .global
        case kVK_ANSI_2: return .workspace
        default: return nil
        }
    }

    /// ⌘↵ (main Return or keypad Enter) reveals the selection in Finder.
    nonisolated static func isRevealShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let mods = modifiers.intersection([.command, .control, .option, .shift, .capsLock])
        guard mods == .command else { return false }
        return Int(keyCode) == kVK_Return || Int(keyCode) == kVK_ANSI_KeypadEnter
    }

    /// ⌘Y opens Quick Look. Matches the character the active layout produces
    /// (QWERTZ puts Y where QWERTY has Z); for non-Latin layouts falls back to
    /// the physical QWERTY Y key, like AppKit menu key equivalents.
    nonisolated static func isQuickLookShortcut(
        characters: String?,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        let mods = modifiers.intersection([.command, .control, .option, .shift, .capsLock])
        guard mods == .command else { return false }
        if let characters = characters?.lowercased(), !characters.isEmpty,
           characters.unicodeScalars.allSatisfy({ $0.isASCII }) {
            return characters == "y"
        }
        return Int(keyCode) == kVK_ANSI_Y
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
        panelExpanded = !results.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || results.directoryScope != nil
        let initialSize = panelExpanded ? GlobalSearchPanelLayout.expandedSize : GlobalSearchPanelLayout.compactSize
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: initialSize), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.delegate = self
        GlobalSearchPanelLayout.configureFloatingPanel(window, contentView: NSHostingView(rootView: GlobalSearchPalette(results: results)), initialSize: initialSize)
        panel = window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let panel = self.panel,
                  Self.shouldRoutePaletteKey(
                    eventWindowNumber: event.windowNumber,
                    panelWindowNumber: panel.windowNumber,
                    keyWindowNumber: NSApp.keyWindow?.windowNumber
                  ) else { return event }

            // Let the input method finish composing before the palette claims
            // ↑↓ / Esc / ⌘1 / ⌘2 / ⌘↵ / ⌘Y.
            if Self.isComposingText(in: panel) { return event }

            if Self.shouldHandlePaletteKey(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                switch event.keyCode {
                case 53: self.dismiss(); return nil
                case 125: self.results.moveSelection(1); return nil
                case 126: self.results.moveSelection(-1); return nil
                default: return event
                }
            }

            // ⌘1 / ⌘2 switch Global / This Workspace. Tab is left to the focus
            // chain so Full Keyboard Access can reach scope, filter and preview controls.
            if let scope = Self.paletteScopeShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags) {
                if scope == .global || self.results.hasActiveWorkspace {
                    self.results.setScope(scope)
                }
                return nil
            }
            // ⌘↵ reveals the selected file/folder/app in Finder.
            if Self.isRevealShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags),
               let selected = self.results.selected {
                self.reveal(selected)
                return nil
            }
            // ⌘Y opens Quick Look preview for the selected item when supported.
            if Self.isQuickLookShortcut(
                characters: event.charactersIgnoringModifiers,
                keyCode: event.keyCode,
                modifiers: event.modifierFlags
               ),
               let selected = self.results.selected,
               selected.supportsQuickLook {
                self.preview(selected)
                return nil
            }
            return event
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func setPanelExpanded(_ expanded: Bool) {
        guard let panel, expanded != panelExpanded else { return }
        panelExpanded = expanded
        GlobalSearchPanelLayout.animateExpansion(of: panel, expanded: expanded)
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
               let delegate = NSApplication.shared.delegate as? PKSNotesAppDelegate,
               let model = delegate.notesModel {
                dismiss()
                // Reuse the sole note-navigation authority, including dirty-draft
                // confirmation and exact Markdown match handling.
                delegate.showMainWindow()
                model.openResult(hit, query: results.query)
            } else if let delegate = NSApplication.shared.delegate as? PKSNotesAppDelegate,
                      let model = delegate.notesModel,
                      GlobalSearchItem.isLeafspanWorkspaceDocument(item, in: model.root) {
                dismiss()
                delegate.showMainWindow()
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
        guard let delegate = NSApplication.shared.delegate as? PKSNotesAppDelegate,
              let model = delegate.notesModel else { return }
        delegate.showMainWindow()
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
        guard let delegate = NSApplication.shared.delegate as? PKSNotesAppDelegate,
              let model = delegate.notesModel,
              let root = model.root,
              GlobalSearchItem.isLeafspanWorkspaceItem(item, in: root) else { return }
        guard GlobalSearchItem.actionTargetExists(item) else {
            results.discardUnavailable(item)
            return
        }
        dismiss()
        delegate.showMainWindow()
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


enum GlobalSearchHighlight {
    static func attributed(
        _ text: String,
        query: String,
        baseFont: Font,
        highlightColor: Color = .accentColor
    ) -> AttributedString {
        var result = AttributedString(text)
        result.font = baseFont
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return result }

        let tokens = trimmed
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        let terms = tokens.isEmpty ? [trimmed] : tokens

        for term in terms {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(
                    of: term,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchStart..<text.endIndex
                  ) {
                if let attrLower = AttributedString.Index(range.lowerBound, within: result),
                   let attrUpper = AttributedString.Index(range.upperBound, within: result) {
                    result[attrLower..<attrUpper].foregroundColor = highlightColor
                    result[attrLower..<attrUpper].backgroundColor = highlightColor.opacity(0.14)
                }
                searchStart = range.upperBound
            }
        }
        return result
    }
}

enum GlobalSearchPreviewText {
    /// Decodes a byte prefix read from a UTF-8 file. A fixed-size read can end in
    /// the middle of a multi-byte character (CJK is 3 bytes), which makes strict
    /// decoding fail; drop up to 3 trailing bytes before falling back to lenient decoding.
    static func decodeUTF8Prefix(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }
        let minimumEnd = max(0, data.count - 3)
        var end = data.count
        while end > minimumEnd {
            if let text = String(data: data.prefix(end), encoding: .utf8) {
                return text
            }
            end -= 1
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct GlobalSearchPalette: View {
    @ObservedObject var results: GlobalSearchResults
    @FocusState private var searchFocused: Bool
    @State private var hoveredID: String?
    @State private var previewExcerpt: String?
    @State private var previewItemID: String?

    private var chinese: Bool {
        AppLanguage.current.resolved == .simplifiedChinese
    }

    private var trimmedQuery: String {
        results.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resultCountText: String {
        chinese ? "\(results.items.count) 个结果" : "\(results.items.count) results"
    }

    private var workspaceRoot: URL? {
        (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?.root
    }

    private var isExpanded: Bool {
        !trimmedQuery.isEmpty || results.directoryScope != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if isExpanded {
                filterBar
                    .transition(.opacity)
                Divider().opacity(0.55)
                resultBody
                    .transition(.opacity)
                footer
                    .transition(.opacity)
            }
        }
        .modifier(GlobalSearchGlassSurfaceModifier(isExpanded: isExpanded))
        .onAppear {
            GlobalSearchController.shared.setPanelExpanded(isExpanded)
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: isExpanded) { _, expanded in
            GlobalSearchController.shared.setPanelExpanded(expanded)
        }
        .task(id: results.selected?.id) {
            await loadPreviewForSelectedItem()
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(
                chinese ? "搜索笔记正文、文件名、PDF 或应用…" : "Search note content, files, PDFs, or apps…",
                text: $results.query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 17.5, weight: .regular))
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
                    .scaleEffect(0.85)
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

            if isExpanded {
                scopeSegmentedControl
                GlobalSearchCloseCircleButton(chinese: chinese) { GlobalSearchController.shared.dismiss() }
            } else {
                GlobalSearchCompactEscBadge()
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var scopeSegmentedControl: some View {
        HStack(spacing: 2) {
            scopeSegmentButton(
                title: chinese ? "全局" : "Global",
                isActive: results.scope == .global && results.directoryScope == nil,
                disabled: false
            ) {
                results.setScope(.global)
                searchFocused = true
            }
            scopeSegmentButton(
                title: chinese ? "工作区" : "Workspace",
                isActive: results.scope == .workspace && results.directoryScope == nil,
                disabled: !results.hasActiveWorkspace
            ) {
                results.setScope(.workspace)
                searchFocused = true
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chinese ? "搜索范围" : "Search scope")
        .accessibilityValue(results.directoryScope?.lastPathComponent ?? results.scope.title(chinese: chinese))
        .accessibilityIdentifier("leafspan-global-search-scope-filter")
    }

    private func scopeSegmentButton(
        title: String,
        isActive: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive ? Color.primary : (disabled ? Color.secondary.opacity(0.45) : Color.secondary))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    isActive ? Color.primary.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(results.availableTypeFilters) { filter in
                        let selected = results.typeFilter == filter
                        Button {
                            results.setTypeFilter(filter)
                            searchFocused = true
                        } label: {
                            Text(filter.title(chinese: chinese))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(chinese ? "结果类型" : "Result type")
            .accessibilityValue(results.typeFilter.title(chinese: chinese))
            .accessibilityIdentifier("leafspan-global-search-type-filter")

            if let folder = results.directoryScope {
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10))
                    Text(folder.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        results.clearDirectoryScope()
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(chinese ? "清除文件夹范围" : "Clear folder scope")
                    .accessibilityIdentifier("leafspan-global-search-clear-folder-scope")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 9)
    }

    @ViewBuilder
    private var resultBody: some View {
        if results.items.isEmpty {
            stateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                resultListPane
                    .frame(width: 420)
                Divider().opacity(0.5)
                previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var resultListPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let root = workspaceRoot
                    ForEach(Array(results.items.enumerated()), id: \.element.id) { index, item in
                        let canLocateInLeafspan = GlobalSearchItem.isLeafspanWorkspaceItem(item, in: root)

                        if item.isRelated && (index == 0 || !results.items[index - 1].isRelated) {
                            Text(chinese ? "可能相关" : "Possibly related")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }

                        resultRow(
                            item: item,
                            index: index,
                            canLocateInLeafspan: canLocateInLeafspan
                        )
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
    }

    @ViewBuilder
    private var previewPane: some View {
        if let item = results.selected {
            let root = workspaceRoot
            let canLocateInLeafspan = GlobalSearchItem.isLeafspanWorkspaceItem(item, in: root)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 11) {
                    Image(nsImage: GlobalSearchIconCache.icon(for: item))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(GlobalSearchHighlight.attributed(
                            item.title,
                            query: trimmedQuery,
                            baseFont: .system(size: 14, weight: .semibold)
                        ))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 5) {
                            if let badge = itemBadge(for: item, inWorkspace: canLocateInLeafspan) {
                                Text(badge)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                            }
                            if item.snippet != nil || item.spotlightContentMatch {
                                Text(chinese ? "正文命中" : "Body match")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                        }
                    }
                }

                Text(abbreviatedParentPath(for: item))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Divider().opacity(0.45)

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let snippet = item.snippet, !snippet.isEmpty {
                            Text(chinese ? "匹配片段" : "Matched Excerpt")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Text(GlobalSearchHighlight.attributed(
                                snippet,
                                query: trimmedQuery,
                                baseFont: .system(size: 12.5)
                            ))
                            .lineSpacing(3)
                            .foregroundStyle(.primary.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        } else if previewItemID == item.id, let excerpt = previewExcerpt, !excerpt.isEmpty {
                            Text(chinese ? "内容预览" : "Note Preview")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            Text(GlobalSearchHighlight.attributed(
                                excerpt,
                                query: trimmedQuery,
                                baseFont: .system(size: 12)
                            ))
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        } else {
                            Text(previewFallbackHint(for: item))
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .scrollIndicators(.hidden)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    compactTextActionButton(
                        title: chinese ? "打开" : "Open",
                        icon: "arrow.up.forward.app",
                        shortcut: "↵"
                    ) {
                        GlobalSearchController.shared.open(item)
                    }

                    if canLocateInLeafspan {
                        compactIconActionButton(
                            icon: "sidebar.left",
                            help: chinese ? "在文件树中定位" : "Reveal in Tree"
                        ) {
                            GlobalSearchController.shared.locateInLeafspan(item)
                        }
                    } else if case .folder = item.kind, results.canSearch(in: item.url) {
                        compactIconActionButton(
                            icon: "folder.badge.magnifyingglass",
                            help: chinese ? "在此文件夹中搜索" : "Search This Folder"
                        ) {
                            results.search(in: item.url)
                        }
                    }

                    Spacer(minLength: 4)

                    if item.supportsQuickLook {
                        compactIconActionButton(
                            icon: "eye",
                            help: chinese ? "快速查看 (⌘Y)" : "Quick Look (⌘Y)"
                        ) {
                            GlobalSearchController.shared.preview(item)
                        }
                    }

                    compactIconActionButton(
                        icon: "folder",
                        help: chinese ? "在 Finder 中显示 (⌘↵)" : "Show in Finder (⌘↵)"
                    ) {
                        GlobalSearchController.shared.reveal(item)
                    }

                    compactIconActionButton(
                        icon: "doc.on.doc",
                        help: chinese ? "复制路径" : "Copy Path"
                    ) {
                        GlobalSearchController.shared.copyPath(item)
                    }
                }
            }
            .padding(14)
        }
    }

    private func compactTextActionButton(
        title: String,
        icon: String,
        shortcut: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Text(shortcut)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary.opacity(0.9))
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func compactIconActionButton(
        icon: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 27, height: 27)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func itemBadge(for item: GlobalSearchItem, inWorkspace: Bool) -> String? {
        if case .application = item.kind {
            return chinese ? "应用" : "App"
        }
        if case .folder = item.kind {
            return inWorkspace ? (chinese ? "工作区文件夹" : "Workspace Folder") : (chinese ? "文件夹" : "Folder")
        }
        if inWorkspace {
            return chinese ? "当前工作区" : "Workspace"
        }
        let ext = item.url.pathExtension.uppercased()
        return ext.isEmpty ? nil : ext
    }

    private func abbreviatedParentPath(for item: GlobalSearchItem) -> String {
        let dir = item.url.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if dir.hasPrefix(home) {
            return "~" + dir.dropFirst(home.count)
        }
        return dir
    }

    private func previewFallbackHint(for item: GlobalSearchItem) -> String {
        switch item.kind {
        case .application:
            return chinese ? "按 ↵ 启动此应用程序，或按 ⌘↵ 在 Finder 中查看。" : "Press ↵ to launch this app, or ⌘↵ to reveal in Finder."
        case .folder:
            return chinese ? "按 ↵ 打开文件夹，右键可限定在此文件夹内搜索。" : "Press ↵ to open folder, or right-click to search inside."
        case .file:
            if item.spotlightContentMatch {
                return chinese ? "Spotlight 索引命中正文内容，按 ↵ 打开定位。" : "Matched indexed content. Press ↵ to open."
            }
            return chinese ? "按 ↵ 打开文档，或按 ⌘Y 快速查看。" : "Press ↵ to open, or ⌘Y for Quick Look."
        }
    }

    private func loadPreviewForSelectedItem() async {
        guard let item = results.selected else {
            previewExcerpt = nil
            previewItemID = nil
            return
        }
        if let snippet = item.snippet, !snippet.isEmpty {
            previewExcerpt = nil
            previewItemID = item.id
            return
        }
        let ext = item.url.pathExtension.lowercased()
        guard case .file = item.kind,
              ["md", "markdown", "txt"].contains(ext),
              GlobalSearchItem.isLeafspanWorkspaceItem(item, in: workspaceRoot) else {
            previewExcerpt = nil
            previewItemID = item.id
            return
        }
        let targetURL = item.url
        let targetID = item.id
        let head = await Task.detached(priority: .utility) { () -> String? in
            guard let handle = try? FileHandle(forReadingFrom: targetURL) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 1400), !data.isEmpty else { return nil }
            let text = GlobalSearchPreviewText.decodeUTF8Prefix(data)
            let cleaned = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            return String(cleaned.prefix(480))
        }.value
        guard !Task.isCancelled, results.selected?.id == targetID else { return }
        previewExcerpt = head
        previewItemID = targetID
    }

    @ViewBuilder
    private var stateView: some View {
        if trimmedQuery.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(chinese ? "输入关键词开始搜索" : "Type to search")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(chinese ? "实时搜索当前工作区笔记正文、文件名、PDF 与本机应用" : "Search active workspace note bodies, files, PDFs, and apps")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                if results.hasActiveWorkspace {
                    Text(chinese ? "按 ⌘1 / ⌘2 切换「全局 / 工作区」范围" : "Press ⌘1 / ⌘2 to switch Global / Workspace scope")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity)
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
            .accessibilityIdentifier("leafspan-global-search-loading")
        } else if results.items.isEmpty, let status = results.statusMessage {
            VStack(spacing: 7) {
                Image(systemName: "exclamationmark.magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(chinese ? "搜索未完全可用" : "Search is partially unavailable")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 48)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("leafspan-global-search-unavailable")
        } else if results.showsNoMatches {
            VStack(spacing: 7) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(AppLanguage.current.text("No matches"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(chinese ? "尝试更短的关键词，或按 ⌘1 / ⌘2 切换搜索范围" : "Try a shorter query or press ⌘1 / ⌘2 to switch scope")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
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
        let hovered = hoveredID == item.id && !selected
        return Button {
            results.select(item)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: GlobalSearchIconCache.icon(for: item))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(GlobalSearchHighlight.attributed(
                            item.title,
                            query: trimmedQuery,
                            baseFont: .system(size: 13, weight: .medium)
                        ))
                        .lineLimit(1)

                        Spacer(minLength: 4)

                        if let badge = itemBadge(for: item, inWorkspace: canLocateInLeafspan) {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(
                                    selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                    in: Capsule()
                                )
                        }
                    }

                    Text(item.subtitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    if let snippet = item.snippet,
                       !snippet.isEmpty,
                       snippet != item.subtitle {
                        Text(GlobalSearchHighlight.attributed(
                            snippet,
                            query: trimmedQuery,
                            baseFont: .system(size: 11)
                        ))
                        .lineLimit(2)
                        .foregroundStyle(.secondary.opacity(0.85))
                    } else if item.spotlightContentMatch {
                        Text(chinese ? "正文匹配" : "Content match")
                            .lineLimit(1)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? Color.accentColor.opacity(0.16)
                    : (hovered ? Color.primary.opacity(0.04) : .clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.accessibilityDetails(chinese: chinese))
        .accessibilityHint(chinese ? "选择此结果；使用「打开」操作或双击打开" : "Selects this result; use the Open action or double-click to open")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(chinese ? "打开" : "Open")) {
            GlobalSearchController.shared.open(item)
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                GlobalSearchController.shared.open(item)
            }
        )
        .onHover { isHovering in
            hoveredID = isHovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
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
        Divider().opacity(0.45)
        HStack(spacing: 12) {
            if let status = results.statusMessage {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if results.canRetrySearch {
                    Button(AppLanguage.current.text("Retry")) {
                        results.retrySearch()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier("leafspan-global-search-retry")
                }
            } else if !results.items.isEmpty {
                Text(resultCountText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                Text(results.scope == .workspace ? (chinese ? "当前工作区" : "This Workspace") : (chinese ? "全局搜索" : "Global Search"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Text(chinese ? "↑↓ 选择" : "↑↓ Select")
                Text(chinese ? "↵ 打开" : "↵ Open")
                Text(chinese ? "⌘↵ Finder" : "⌘↵ Finder")
                if results.hasActiveWorkspace {
                    Text(chinese ? "⌘1/⌘2 范围" : "⌘1/⌘2 Scope")
                }
                Text("Esc")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7.5)
    }
}

private struct AttachmentPreviewItem: Identifiable, Equatable {
    let url: URL
    let title: String
    let subtitle: String
    let byteSize: UInt64

    var id: String { url.path }
}

struct GlobalSearchSettingsView: View {
    @AppStorage(GlobalSearchPreferences.enabledKey) private var enabled = false
    @AppStorage(GlobalSearchPreferences.indexedFoldersEnabledKey) private var indexedFoldersEnabled = false
    @AppStorage(GlobalSearchPreferences.shortcutKey) private var shortcut = GlobalSearchShortcut.defaultChoice.rawValue
    @EnvironmentObject private var purchases: ProPurchases
    @ObservedObject private var controller = GlobalSearchController.shared
    @StateObject private var librarySettings = EmbeddedPKSLibrarySettingsModel()
    @State private var showingProUpsell = false
    @State private var previewAttachment: AttachmentPreviewItem?
    @State private var recording = false
    @State private var recordingMonitor: Any?
    @State private var recordingHint: String?

    private var chinese: Bool { AppLanguage.current.resolved == .simplifiedChinese }

    private func integrityLabel(_ status: LeafspanIntegrityStatus) -> String {
        switch status {
        case .healthy: return chinese ? "正常" : "Healthy"
        case .corrupt: return chinese ? "异常" : "Corrupt"
        case .unavailable: return chinese ? "不可用" : "Unavailable"
        case .unknown: return chinese ? "未检查" : "Not checked"
        }
    }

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

                Toggle(
                    chinese ? "索引额外资料库中的 PDF 正文" : "Index PDF text in additional libraries",
                    isOn: Binding(
                        get: { librarySettings.pdfContentIndexingEnabled },
                        set: { librarySettings.setPDFContentIndexingEnabled($0) }
                    )
                )
                Text(chinese
                     ? "开启后将离线提取额外资料库中 PDF 的内嵌文本以支持全文搜索（不上传内容，不执行 OCR）；更改后将在下次刷新时生效。"
                     : "Extracts embedded text from PDFs in additional library folders locally for full-text search (no uploads, no OCR). Applies on next refresh.")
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
                            .accessibilityLabel(chinese ? "刷新索引" : "Refresh Index")
                            .accessibilityIdentifier("leafspan.search.library.refresh.\(source.id)")
                            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
                            Button(role: .destructive) {
                                Task { await librarySettings.remove(source) }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help(chinese ? "移除资料库" : "Remove Library")
                            .accessibilityLabel(chinese ? "移除资料库" : "Remove Library")
                            .accessibilityIdentifier("leafspan.search.library.remove.\(source.id)")
                            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
                        }
                    }
                }

                HStack {
                    Button {
                        if ProAccess.allows(.indexedLibraries, unlocked: purchases.unlocked) {
                            chooseLibraryFolder()
                        } else {
                            showingProUpsell = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(chinese ? "添加文件夹…" : "Add Folder…")
                            if purchases.shouldShowBadge(for: .indexedLibraries) {
                                LeafspanProBadge(compact: true)
                            }
                        }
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
                if !librarySettings.orphanedAttachmentEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(librarySettings.orphanedAttachmentEntries.prefix(5)) { entry in
                            let item = entry.attachment
                            let itemSize = ByteCountFormatter.string(
                                fromByteCount: Int64(min(item.byteSize, UInt64(Int64.max))),
                                countStyle: .file
                            )
                            HStack(spacing: 6) {
                                Text("• \(item.relativePath) (\(itemSize))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Button(chinese ? "预览" : "Preview") {
                                    previewAttachment = AttachmentPreviewItem(
                                        url: item.url,
                                        title: item.url.lastPathComponent,
                                        subtitle: item.relativePath,
                                        byteSize: item.byteSize
                                    )
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                Button(chinese ? "移入回收站" : "Move to Trash") {
                                    Task { await librarySettings.moveOrphanedAttachmentToTrash(entry) }
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                            }
                        }
                        if librarySettings.orphanedAttachmentEntries.count > 5 {
                            Text(chinese
                                 ? "另有 \(librarySettings.orphanedAttachmentEntries.count - 5) 个未显示…"
                                 : "and \(librarySettings.orphanedAttachmentEntries.count - 5) more…")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !librarySettings.trashedAttachmentEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "附件回收站（可恢复）" : "Attachment Recycle Bin (Recoverable)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(librarySettings.trashedAttachmentEntries.prefix(5)) { entry in
                            let rec = entry.trashed.record
                            let itemSize = ByteCountFormatter.string(
                                fromByteCount: Int64(min(rec.byteSize, UInt64(Int64.max))),
                                countStyle: .file
                            )
                            HStack(spacing: 6) {
                                Text("• \(rec.originalRelativePath) (\(itemSize))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Button(chinese ? "预览" : "Preview") {
                                    previewAttachment = AttachmentPreviewItem(
                                        url: entry.trashed.trashedFileURL,
                                        title: rec.fileName,
                                        subtitle: rec.originalRelativePath,
                                        byteSize: rec.byteSize
                                    )
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                Button(chinese ? "恢复" : "Restore") {
                                    Task { await librarySettings.restoreTrashedAttachment(entry) }
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                            }
                        }
                    }
                }
                if let status = librarySettings.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(librarySettings.statusIsError ? Color.red : Color.secondary)
                }
            }

            Section(chinese ? "维护与本地诊断" : "Maintenance & Diagnostics") {
                Toggle(
                    chinese ? "自动维护（默认开启）" : "Automatic maintenance",
                    isOn: Binding(
                        get: { librarySettings.maintenanceStatus.autoMaintenanceEnabled },
                        set: { librarySettings.setAutoMaintenanceEnabled($0) }
                    )
                )

                if let inventory = librarySettings.storageInventory {
                    let fmt: (UInt64) -> String = { bytes in
                        ByteCountFormatter.string(
                            fromByteCount: Int64(min(bytes, UInt64(Int64.max))),
                            countStyle: .file
                        )
                    }
                    HStack {
                        Text(chinese ? "原始文档（不纳入清理）" : "Original Documents (Excluded)")
                        Spacer()
                        Text("\(fmt(inventory.canonicalDocumentsBytes)) (\(inventory.canonicalDocumentCount))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)

                    HStack {
                        Text(chinese ? "可清理空间" : "Reclaimable Space")
                        Spacer()
                        Text(fmt(inventory.reclaimableBytes))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)

                    Text(
                        chinese
                            ? "索引 \(fmt(inventory.indexBytes)) · 缓存 \(fmt(inventory.cacheBytes)) · 历史/回收站 \(fmt(inventory.historyBytes)) · 临时 \(fmt(inventory.tempFilesBytes))"
                            : "Index \(fmt(inventory.indexBytes)) · Caches \(fmt(inventory.cacheBytes)) · History/Trash \(fmt(inventory.historyBytes)) · Temp \(fmt(inventory.tempFilesBytes))"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                let mStatus = librarySettings.maintenanceStatus
                let lastSuccessText = mStatus.lastSuccessAt.map {
                    DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)
                } ?? (chinese ? "尚未执行" : "Never")
                Text(
                    chinese
                        ? "上次成功：\(lastSuccessText) · 延迟待下载：\(mStatus.deferredCount) · 完整性：\(integrityLabel(mStatus.lastIntegrityStatus))"
                        : "Last success: \(lastSuccessText) · Deferred: \(mStatus.deferredCount) · Integrity: \(integrityLabel(mStatus.lastIntegrityStatus))"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)

                if let err = mStatus.lastErrorSummary, !err.isEmpty {
                    Text(chinese ? "最近错误：\(err)" : "Last error: \(err)")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 8) {
                    Button(chinese ? "清理缓存" : "Clear Caches") {
                        Task { await librarySettings.clearRebuildableCaches() }
                    }
                    Button(chinese ? "优化索引" : "Optimize") {
                        Task { await librarySettings.optimizeIndexStorage() }
                    }
                    Button(chinese ? "重建索引" : "Rebuild Index") {
                        Task { await librarySettings.rebuildIndex() }
                    }
                    Button(chinese ? "完整性检查" : "Check Integrity") {
                        Task { await librarySettings.checkIndexIntegrity() }
                    }
                }
                .disabled(librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil || librarySettings.isRunningMaintenance)

                Text(chinese
                     ? "诊断仅保留在本地，不上传任何文档正文或个人路径。"
                     : "Diagnostics stay local; no document content or personal paths are uploaded.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
        .task { await librarySettings.reload() }
        .task { await librarySettings.refreshDiagnostics() }
        .onDisappear { stopRecording() }
        .onChange(of: enabled) { _, newValue in
            if !newValue { stopRecording() }
            controller.configure()
        }
        .sheet(isPresented: $showingProUpsell) {
            ProSettingsView()
                .environmentObject(purchases)
        }
        .sheet(item: $previewAttachment) { item in
            AttachmentPreviewSheet(item: item, chinese: chinese)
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
    private static let baseCostLimit = 16 * 1024 * 1024
    private static let baseCountLimit = 256
    private static let cache: NSCache<NSString, NSImage> = {
        let store = NSCache<NSString, NSImage>()
        store.countLimit = baseCountLimit
        store.totalCostLimit = baseCostLimit
        let costLimit = baseCostLimit
        let countLimit = baseCountLimit
        LeafspanResourceGovernor.shared.registerCache(id: "macos_global_search_icon") { scale in
            Task { @MainActor in
                if scale <= 0 {
                    GlobalSearchIconCache.cache.removeAllObjects()
                } else {
                    GlobalSearchIconCache.cache.totalCostLimit = max(1024, Int(Double(costLimit) * scale))
                    GlobalSearchIconCache.cache.countLimit = max(16, Int(Double(countLimit) * scale))
                }
            }
        }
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
        let cost = max(1024, Int(image.size.width * image.size.height * 4))
        cache.setObject(image, forKey: nsKey, cost: cost)
        return image
    }
}

private struct AttachmentPreviewSheet: View {
    let item: AttachmentPreviewItem
    let chinese: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(ByteCountFormatter.string(
                    fromByteCount: Int64(min(item.byteSize, UInt64(Int64.max))),
                    countStyle: .file
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let image = NSImage(contentsOf: item.url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 460, maxHeight: 320)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: 40, height: 40)
                    Text(item.url.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button(chinese ? "在 Finder 中显示" : "Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                Spacer()
                Button(chinese ? "关闭" : "Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 420)
    }
}
