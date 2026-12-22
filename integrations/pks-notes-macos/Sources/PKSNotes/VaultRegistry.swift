import Foundation
import os

struct RegisteredVault: Codable, Equatable, Identifiable {
    let path: String
    let name: String
    let bookmarkData: Data
    let lastOpenedAt: Date

    var id: String { path }
}

/// Local list of real directories the user explicitly granted access to.
/// The legacy type and defaults key remain to preserve existing security-scoped bookmarks.
struct VaultRegistry {
    private static let storageKey = "LeafspanRegisteredVaultsV1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.moretea.pks.notes",
        category: "VaultRegistry"
    )

    func all() -> [RegisteredVault] {
        guard let data = defaults.data(forKey: Self.storageKey) else {
            return []
        }
        let entries: [RegisteredVault]
        do {
            entries = try JSONDecoder().decode([RegisteredVault].self, from: data)
        } catch {
            let backupKey = "\(Self.storageKey).corruptBackup"
            if defaults.data(forKey: backupKey) == nil {
                defaults.set(data, forKey: backupKey)
            }
            Self.logger.error("Failed to decode registered vaults (\(data.count) bytes): \(error.localizedDescription, privacy: .public)")
            return []
        }

        var seen: Set<String> = []
        let normalized = entries.sorted { $0.lastOpenedAt > $1.lastOpenedAt }.compactMap { entry -> RegisteredVault? in
            let directory = URL(fileURLWithPath: entry.path, isDirectory: true)
                .standardizedFileURL
                .resolvingSymlinksInPath()
            guard seen.insert(directory.path).inserted else { return nil }
            let name = directory.lastPathComponent.isEmpty ? directory.path : directory.lastPathComponent
            return RegisteredVault(
                path: directory.path,
                name: name,
                bookmarkData: entry.bookmarkData,
                lastOpenedAt: entry.lastOpenedAt
            )
        }
        if normalized != entries { persist(normalized) }
        return normalized
    }

    func register(url: URL, bookmarkData: Data, lastOpenedAt: Date = Date()) {
        guard let canonical = WorkspaceFiles.canonicalDirectoryURL(url) else { return }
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
