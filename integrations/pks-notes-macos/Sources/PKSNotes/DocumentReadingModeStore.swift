import Foundation
import LeafspanShared

/// Lightweight per-document UI state. Markdown remains the content authority.
enum DocumentReadingModeStore {
    static let defaultsKey = "LeafspanReadingModeByDocumentV1"

    static func defaultMode(defaults: UserDefaults = .standard) -> ReadingMode {
        let engine = LeafspanMarkdownEditorEngineMode.restored(
            from: defaults.string(forKey: LeafspanMarkdownEditorEngineMode.userDefaultsKey)
        )
        return engine == .livePreview ? .edit : .read
    }

    static func mode(for identity: String, defaults: UserDefaults = .standard) -> ReadingMode {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty,
              let raw = defaults.dictionary(forKey: defaultsKey)?[key] as? String,
              let mode = ReadingMode(rawValue: raw) else {
            return defaultMode(defaults: defaults)
        }
        return mode
    }

    static func effectiveMode(for identity: String, defaults: UserDefaults = .standard) -> ReadingMode {
        let engine = LeafspanMarkdownEditorEngineMode.restored(
            from: defaults.string(forKey: LeafspanMarkdownEditorEngineMode.userDefaultsKey)
        )
        if engine == .livePreview {
            return .edit
        }
        return mode(for: identity, defaults: defaults)
    }

    static func removePath(
        _ item: URL,
        defaults: UserDefaults = .standard
    ) {
        let removal = WorkspacePathRemoval(url: item)
        guard let existing = defaults.dictionary(forKey: defaultsKey) else { return }
        let kept = removal.removingPathKeys(existing)
        if kept.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(kept, forKey: defaultsKey)
        }
    }

    static func replacePath(
        _ old: URL,
        with new: URL,
        defaults: UserDefaults = .standard
    ) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        guard let existing = defaults.dictionary(forKey: defaultsKey) else { return }
        let rebased = mutation.rebasingPathKeys(existing)
        if rebased.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(rebased, forKey: defaultsKey)
        }
    }

    static func set(_ mode: ReadingMode, for identity: String, defaults: UserDefaults = .standard) {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty else { return }

        var values = defaults.dictionary(forKey: defaultsKey) ?? [:]
        if mode == defaultMode(defaults: defaults) {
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
