import Foundation

/// Canonical path mutation for one workspace item (file or directory).
///
/// The filesystem remains authoritative. This value only defines how path-keyed
/// derived/session state follows a successful old -> new mutation.
struct WorkspacePathMutation: Equatable {
    let oldURL: URL
    let newURL: URL

    init(oldURL: URL, newURL: URL) {
        self.oldURL = oldURL.standardizedFileURL
        self.newURL = newURL.standardizedFileURL
    }

    private var oldPath: String { oldURL.path }
    private var newPath: String { newURL.path }

    func rebased(_ url: URL?) -> URL? {
        guard let url else { return nil }
        let candidate = url.standardizedFileURL
        let path = candidate.path
        if path == oldPath { return newURL }
        let prefix = oldPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let suffix = String(path.dropFirst(prefix.count))
        return newURL.appendingPathComponent(suffix).standardizedFileURL
    }

    func rebasedIdentity(_ identity: String) -> String {
        guard identity.hasPrefix("/") else { return identity }
        let url = URL(fileURLWithPath: identity).standardizedFileURL
        return rebased(url)?.path ?? identity
    }

    func affectsIdentity(_ identity: String) -> Bool {
        guard identity.hasPrefix("/") else { return false }
        return rebased(URL(fileURLWithPath: identity)) != nil
    }

    func targetsIdentity(_ identity: String) -> Bool {
        guard identity.hasPrefix("/") else { return false }
        let path = URL(fileURLWithPath: identity).standardizedFileURL.path
        return path == newPath || path.hasPrefix(newPath + "/")
    }

    func rebasingPathKeys<Value>(_ values: [String: Value]) -> [String: Value] {
        let moved = values.compactMap { key, value -> (String, Value)? in
            guard affectsIdentity(key) else { return nil }
            return (rebasedIdentity(key), value)
        }

        var result = values
        for key in Array(result.keys)
        where affectsIdentity(key) || targetsIdentity(key) {
            result.removeValue(forKey: key)
        }
        for (key, value) in moved {
            result[key] = value
        }
        return result
    }
}


struct WorkspacePathRemoval: Equatable {
    let id = UUID()
    let url: URL

    init(url: URL) {
        self.url = url.standardizedFileURL
    }

    func contains(_ candidate: URL?) -> Bool {
        guard let candidate else { return false }
        let rootPath = url.path
        let path = candidate.standardizedFileURL.path
        return path == rootPath || path.hasPrefix(rootPath + "/")
    }

    func containsIdentity(_ identity: String) -> Bool {
        guard identity.hasPrefix("/") else { return false }
        return contains(URL(fileURLWithPath: identity))
    }

    func removingPathKeys<Value>(_ values: [String: Value]) -> [String: Value] {
        values.filter { !containsIdentity($0.key) }
    }
}
