import Foundation

/// Pure, canonical YAML frontmatter tag editor for Markdown files.
/// Writes tags directly into the source `.md` file's YAML frontmatter without
/// introducing any sidecar or hidden database.
public enum LeafspanFrontmatterTagEditor {
    public static func normalizedTags(_ rawTags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawTags {
            var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while cleaned.hasPrefix("#") {
                cleaned.removeFirst()
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    public static func updatingTags(in markdown: String, tags rawTags: [String]) -> String {
        let tags = normalizedTags(rawTags)
        let hasBOM = markdown.hasPrefix("\u{FEFF}")
        let source = hasBOM ? String(markdown.dropFirst()) : markdown
        let bomPrefix = hasBOM ? "\u{FEFF}" : ""
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        let normalizedInput = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalizedInput.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" {
            if let closeIndex = lines.dropFirst().firstIndex(where: {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t == "---" || t == "..."
            }) {
                var yamlLines = Array(lines[1..<closeIndex])
                let bodyLines = Array(lines[(closeIndex + 1)...])
                yamlLines = replacingTagsProperty(in: yamlLines, with: tags)

                let rendered: String
                if yamlLines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    // Frontmatter became completely empty; drop the empty delimiter block.
                    var trimmedBody = bodyLines
                    while let firstBody = trimmedBody.first, firstBody.trimmingCharacters(in: .whitespaces).isEmpty {
                        trimmedBody.removeFirst()
                    }
                    rendered = trimmedBody.joined(separator: "\n")
                } else {
                    var rebuilt: [String] = ["---"]
                    rebuilt.append(contentsOf: yamlLines)
                    rebuilt.append("---")
                    rebuilt.append(contentsOf: bodyLines)
                    rendered = rebuilt.joined(separator: "\n")
                }
                let converted = newline == "\r\n" ? rendered.replacingOccurrences(of: "\n", with: "\r\n") : rendered
                return bomPrefix + converted
            }
        }

        // No existing YAML frontmatter block.
        guard !tags.isEmpty else { return markdown }
        let tagLine = formatTagsLine(tags)
        let body = normalizedInput
        let separator = body.isEmpty ? "" : (body.hasPrefix("\n") ? "\n" : "\n\n")
        let rendered = "---\n\(tagLine)\n---\(separator)\(body)"
        let converted = newline == "\r\n" ? rendered.replacingOccurrences(of: "\n", with: "\r\n") : rendered
        return bomPrefix + converted
    }

    @discardableResult
    public static func saveTags(_ rawTags: [String], to url: URL) throws -> String {
        let rawData = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        let current = String(decoding: rawData, as: UTF8.self)
        let updated = updatingTags(in: current, tags: rawTags)
        if updated != current {
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(updated.utf8), to: url)
        }
        return updated
    }

    private static func replacingTagsProperty(in yamlLines: [String], with tags: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        var replaced = false

        while index < yamlLines.count {
            let line = yamlLines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isTopLevel = !line.hasPrefix(" ") && !line.hasPrefix("\t")
            if isTopLevel, let colon = trimmed.firstIndex(of: ":") {
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "tags" || key == "tag" {
                    // Advance past any indented list items belonging to this key.
                    var nextIndex = index + 1
                    while nextIndex < yamlLines.count {
                        let nextLine = yamlLines[nextIndex]
                        let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty {
                            break
                        }
                        if nextLine.hasPrefix(" ") || nextLine.hasPrefix("\t") || nextTrimmed.hasPrefix("- ") {
                            nextIndex += 1
                        } else {
                            break
                        }
                    }
                    if !replaced && !tags.isEmpty {
                        result.append(formatTagsLine(tags))
                        replaced = true
                    }
                    index = nextIndex
                    continue
                }
            }
            result.append(line)
            index += 1
        }

        if !replaced && !tags.isEmpty {
            result.append(formatTagsLine(tags))
        }
        return result
    }

    private static func formatTagsLine(_ tags: [String]) -> String {
        let encoded = tags.map { formatYAMLValue($0) }.joined(separator: ", ")
        return "tags: [\(encoded)]"
    }

    private static func formatYAMLValue(_ value: String) -> String {
        let specialCharacters = CharacterSet(charactersIn: ":,[]{}#\"'\\&*!|>%@`")
        let needsQuoting = value.isEmpty
            || value.hasPrefix("-")
            || value.hasPrefix("?")
            || value.rangeOfCharacter(from: specialCharacters) != nil
        guard needsQuoting else { return value }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
