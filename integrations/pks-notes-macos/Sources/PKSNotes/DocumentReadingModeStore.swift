import Foundation

/// Lightweight per-document UI state. Markdown remains the content authority.
enum DocumentReadingModeStore {
    static let defaultsKey = "LeafspanReadingModeByDocumentV1"

    static func mode(for identity: String, defaults: UserDefaults = .standard) -> ReadingMode {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty,
              let raw = defaults.dictionary(forKey: defaultsKey)?[key] as? String,
              let mode = ReadingMode(rawValue: raw) else {
            return .read
        }
        return mode
    }

    static func set(_ mode: ReadingMode, for identity: String, defaults: UserDefaults = .standard) {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty else { return }

        var values = defaults.dictionary(forKey: defaultsKey) ?? [:]
        if mode == .read {
            values.removeValue(forKey: key)
        } else {
            values[key] = mode.rawValue
        }

        if values.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(values, forKey: defaultsKey)
        }
    }

    private static func normalizedIdentity(_ identity: String) -> String {
        let trimmed = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("draft:") {
            return trimmed
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        return trimmed
    }
}
