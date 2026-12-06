import Foundation
import LeafspanShared

enum WorkspaceSearch {
    typealias Coverage = LeafspanWorkspaceSearch.Coverage
    typealias Result = LeafspanWorkspaceSearch.Result
    typealias Limits = LeafspanWorkspaceSearch.Limits

    static func search(
        entries: [NoteTreePresentation.QuickOpenEntry],
        root: URL,
        query: String,
        draftURL: URL? = nil,
        draft: String? = nil,
        searchBodies: Bool = true,
        limits: Limits = Limits()
    ) -> Result {
        LeafspanWorkspaceSearch.search(
            entries: entries.map(sharedEntry),
            root: root,
            query: query,
            draftURL: draftURL,
            draft: draft,
            searchBodies: searchBodies,
            limits: limits,
            cache: LeafspanWorkspaceSearchCache.shared
        )
    }

    static func merging(local: [SearchHit], remote: [SearchHit]) -> [SearchHit] {
        LeafspanWorkspaceSearch.merging(local: local, remote: remote)
    }

    static func asciiTransliterationMayContain(
        _ text: String,
        query: String
    ) -> Bool? {
        LeafspanWorkspaceSearch.asciiTransliterationMayContain(text, query: query)
    }

    static func contentSnippet(
        _ content: String?,
        matching query: String,
        limit: Int = 120
    ) -> String? {
        LeafspanWorkspaceSearch.contentSnippet(
            content,
            matching: query,
            limit: limit
        )
    }

    static func transliteratedContains(_ text: String, _ query: String) -> Bool {
        LeafspanWorkspaceSearch.transliteratedContains(text, query)
    }

    static func transliteratedContains(
        _ text: String,
        queryKey: NoteTreePresentation.TransliterationKey,
        useASCIIIndexFastPath: Bool = false
    ) -> Bool {
        LeafspanWorkspaceSearch.transliteratedContains(
            text,
            queryKey: queryKey,
            useASCIIIndexFastPath: useASCIIIndexFastPath
        )
    }

    static func queryTransliterationKey(
        _ value: String
    ) -> NoteTreePresentation.TransliterationKey {
        LeafspanWorkspaceSearch.queryTransliterationKey(value)
    }

    static func fuzzyContains(_ text: String, _ query: String) -> Bool {
        LeafspanWorkspaceSearch.fuzzyContains(text, query)
    }

    private static func sharedEntry(
        _ entry: NoteTreePresentation.QuickOpenEntry
    ) -> LeafspanSearchEntry {
        LeafspanSearchEntry(
            item: LeafspanSearchDocument(
                url: entry.item.url,
                name: entry.item.name,
                isMarkdown: entry.item.isMarkdown
            ),
            foldedName: entry.foldedName,
            foldedFolder: entry.foldedFolder,
            pathTransliterationKey: entry.pathTransliterationKey,
            nameTransliterationKey: entry.nameTransliterationKey,
            insertionOrder: entry.insertionOrder
        )
    }
}
