import Foundation

struct RegisteredVault: Codable, Equatable, Identifiable {
    let path: String
    let name: String
    let bookmarkData: Data
    let lastOpenedAt: Date

    var id: String { path }
}

/// Local list of folders the user explicitly granted access to.
/// This stores only security-scoped bookmarks and display metadata, never note contents.
struct VaultRegistry {
    private static let storageKey = "LeafspanRegisteredVaultsV1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func all() -> [RegisteredVault] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([RegisteredVault].self, from: data) else {
            return []
        }
        return entries.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    func register(url: URL, bookmarkData: Data, lastOpenedAt: Date = Date()) {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = canonical.path
        let entry = RegisteredVault(
            path: path,
            name: canonical.lastPathComponent.isEmpty ? path : canonical.lastPathComponent,
            bookmarkData: bookmarkData,
            lastOpenedAt: lastOpenedAt
        )
        var entries = all().filter { $0.path != path }
        entries.insert(entry, at: 0)
        persist(entries)
    }

    func remove(path: String) {
        let normalized = URL(fileURLWithPath: path, isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        persist(all().filter { $0.path != path && $0.path != normalized })
    }

    private func persist(_ entries: [RegisteredVault]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
