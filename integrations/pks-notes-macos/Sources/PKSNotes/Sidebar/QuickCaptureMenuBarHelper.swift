import Foundation

enum QuickCaptureMode: String, CaseIterable, Identifiable {
    case text
    case voice

    var id: String { rawValue }
}

enum QuickCaptureClipboardHelper {
    struct FormattedClip: Equatable {
        let body: String
        let tags: [String]
        let isURL: Bool
    }

    static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func singleHTTPURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    static func formatClipboardMarkdown(_ raw: String?) -> FormattedClip? {
        guard let raw else { return nil }
        let normalized = normalizeLineEndings(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        if let url = singleHTTPURL(from: normalized) {
            let label = url.host ?? url.absoluteString
            return FormattedClip(
                body: "[\(label)](\(url.absoluteString))",
                tags: ["clip", "link"],
                isURL: true
            )
        }

        return FormattedClip(
            body: normalized,
            tags: ["clip"],
            isURL: false
        )
    }

    static func clipboardPreview(from raw: String?, maxLength: Int = 44) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        let limit = max(8, maxLength)
        if collapsed.count <= limit {
            return collapsed
        }
        let endIndex = collapsed.index(collapsed.startIndex, offsetBy: limit - 1)
        return String(collapsed[..<endIndex]) + "…"
    }
}
