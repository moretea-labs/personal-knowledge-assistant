import Foundation
import LeafspanShared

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
