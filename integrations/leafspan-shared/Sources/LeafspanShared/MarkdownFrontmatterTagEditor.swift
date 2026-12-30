import Foundation

public enum LeafspanFrontmatterTagError: Error, Equatable, LocalizedError, Sendable {
    case evictedPlaceholder
    case symbolicLinkNotAllowed

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .evictedPlaceholder:
            return language.localized(
                en: "File is an evicted iCloud placeholder and cannot be modified until downloaded.",
                zh: "该文件尚未从 iCloud 下载到本地，下载完成后才可修改。",
                ja: "このファイルは iCloud からダウンロードされていないため、ダウンロード完了まで編集できません。"
            )
        case .symbolicLinkNotAllowed:
            return language.localized(
                en: "Symbolic link targets cannot be modified.",
                zh: "不支持修改符号链接目标文件。",
                ja: "シンボリックリンク先は変更できません。"
            )
        }
    }
}

/// Pure, canonical YAML frontmatter tag editor for Markdown files.
/// Writes tags directly into the source `.md` file's YAML frontmatter without
/// introducing any sidecar or hidden database.
public enum LeafspanFrontmatterTagEditor {
    private static let yamlReservedLiterals: Set<String> = [
        "true", "false", "null", "~", "yes", "no", "on", "off"
    ]

    public static func splitDraftTagInput(_ raw: String) -> [String] {
        raw
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .split(separator: ",")
            .map(String.init)
    }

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
        let lineEnding = LeafspanLineEnding.detect(in: source)
        let normalizedInput = LeafspanLineEnding.normalizeToLF(source)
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
                let converted = LeafspanLineEnding.apply(lineEnding, to: rendered)
                return bomPrefix + converted
            }
        }

        // No existing YAML frontmatter block.
        guard !tags.isEmpty else { return markdown }
        let tagLine = formatTagsLine(tags)
        let body = normalizedInput
        let separator = body.isEmpty ? "" : (body.hasPrefix("\n") ? "\n" : "\n\n")
        let rendered = "---\n\(tagLine)\n---\(separator)\(body)"
        let converted = LeafspanLineEnding.apply(lineEnding, to: rendered)
        return bomPrefix + converted
    }

    /// Loads normalized YAML frontmatter tags from a Markdown file, supporting
    /// UTF-8, UTF-8 BOM, and UTF-16LE/BE while rejecting evicted iCloud placeholders
    /// and binary/corrupt payloads.
    public static func loadTags(from url: URL) throws -> [String] {
        let decoded = try readDecodedNote(from: url)
        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: decoded.textNormalizedLF)
        return normalizedTags(parsed.frontmatterTags)
    }

    @discardableResult
    public static func saveTags(_ rawTags: [String], to url: URL) throws -> String {
        let target = url.standardizedFileURL
        let decoded = try readDecodedNote(from: target)

        let updatedNormalized = updatingTags(in: decoded.textNormalizedLF, tags: rawTags)
        if updatedNormalized != decoded.textNormalizedLF {
            let outputData = LeafspanTextEncodingPolicy.encode(
                updatedNormalized,
                preservingLineEnding: decoded.originalLineEnding,
                encoding: decoded.encoding
            )
            try LeafspanCoordinatedFileIO.coordinatedWrite(outputData, to: target)
        }

        let formatted = LeafspanLineEnding.apply(decoded.originalLineEnding, to: updatedNormalized)
        return decoded.encoding == .utf8BOM ? "\u{FEFF}" + formatted : formatted
    }

    private static func readDecodedNote(from url: URL) throws -> LeafspanDecodedText {
        let target = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: target) else {
            throw LeafspanFrontmatterTagError.symbolicLinkNotAllowed
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target) else {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }

        let rawData = try LeafspanCoordinatedFileIO.coordinatedRead(from: target)
        switch LeafspanTextEncodingPolicy.decode(rawData) {
        case .success(let value):
            return value
        case .failure(let error):
            throw error
        }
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
                    let afterColon = trimmed[trimmed.index(after: colon)...]
                    var bracketDepth = flowBracketDelta(in: afterColon)
                    var nextIndex = index + 1
                    while nextIndex < yamlLines.count {
                        if bracketDepth > 0 {
                            bracketDepth += flowBracketDelta(in: yamlLines[nextIndex][...])
                            nextIndex += 1
                            continue
                        }
                        let nextLine = yamlLines[nextIndex]
                        let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.isEmpty {
                            // Consume blank lines only when another indented or `- ` item follows for this key.
                            var lookahead = nextIndex + 1
                            while lookahead < yamlLines.count &&
                                    yamlLines[lookahead].trimmingCharacters(in: .whitespaces).isEmpty {
                                lookahead += 1
                            }
                            if lookahead < yamlLines.count {
                                let aheadLine = yamlLines[lookahead]
                                let aheadTrimmed = aheadLine.trimmingCharacters(in: .whitespaces)
                                if aheadLine.hasPrefix(" ") || aheadLine.hasPrefix("\t") || aheadTrimmed.hasPrefix("- ") {
                                    nextIndex = lookahead
                                    continue
                                }
                            }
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

    private static func flowBracketDelta(in fragment: Substring) -> Int {
        var delta = 0
        var quoteChar: Character?
        var escaping = false
        for ch in fragment {
            if let activeQuote = quoteChar {
                if escaping {
                    escaping = false
                } else if activeQuote == "\"" && ch == "\\" {
                    escaping = true
                } else if ch == activeQuote {
                    quoteChar = nil
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                quoteChar = ch
            } else if ch == "#" {
                break
            } else if ch == "[" {
                delta += 1
            } else if ch == "]" {
                delta -= 1
            }
        }
        return delta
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
            || yamlReservedLiterals.contains(value.lowercased())
            || value.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            || value.rangeOfCharacter(from: specialCharacters) != nil
        guard needsQuoting else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }
}
