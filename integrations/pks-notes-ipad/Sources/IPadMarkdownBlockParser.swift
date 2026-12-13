import LeafspanShared
import SwiftUI
import UIKit

struct IPadReadingStats {
    let wordOrCharCount: Int
    let isPrimarilyCJK: Bool
    let estimatedMinutes: Int

    var formattedCount: String {
        if isPrimarilyCJK {
            return String(format: String(localized: "%d chars"), wordOrCharCount)
        }
        return String(format: String(localized: "%d words"), wordOrCharCount)
    }

    var formattedMinutes: String {
        String(format: String(localized: "%d min read"), max(1, estimatedMinutes))
    }

    static func compute(from markdown: String) -> IPadReadingStats {
        var cjkCount = 0
        for scalar in markdown.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v) {
                cjkCount += 1
            }
        }
        let words = markdown.split { $0.isWhitespace || $0.isNewline }.count
        if cjkCount > words {
            return IPadReadingStats(
                wordOrCharCount: cjkCount,
                isPrimarilyCJK: true,
                estimatedMinutes: max(1, Int(ceil(Double(cjkCount) / 380.0)))
            )
        }
        return IPadReadingStats(
            wordOrCharCount: words,
            isPrimarilyCJK: false,
            estimatedMinutes: max(1, Int(ceil(Double(words) / 220.0)))
        )
    }
}

struct IPadMarkdownBlock: Identifiable {
    enum Kind {
        case heading(level: Int, text: String, headingIndex: Int)
        case paragraph(String)
        case callout(kind: IPadCalloutKind, body: String)
        case blockquote(String)
        case codeBlock(language: String, code: String)
        case listItem(marker: String, text: String, indentLevel: Int, taskChecked: Bool?, taskIndex: Int?)
        case table(headers: [String], rows: [[String]])
        case leafnoteEmbed(target: String, caption: String?, pageAnchor: String?)
        case thematicBreak
    }

    let id: String
    let kind: Kind
}

enum IPadMarkdownBlockParser {
    static func parse(_ source: String, baseID: String) -> [IPadMarkdownBlock] {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [IPadMarkdownBlock] = []
        var index = 0
        var headingCounter = 0
        var taskCounter = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }
            if let block = consumeSingleOrMultiLineBlock(
                lines: lines,
                index: &index,
                line: line,
                trimmed: trimmed,
                baseID: baseID,
                blockIndex: blocks.count,
                headingCounter: &headingCounter,
                taskCounter: &taskCounter
            ) {
                blocks.append(block)
            } else {
                blocks.append(consumeParagraph(lines: lines, index: &index, baseID: baseID, blockIndex: blocks.count))
            }
        }
        return blocks
    }

    private static func consumeSingleOrMultiLineBlock(
        lines: [String],
        index: inout Int,
        line: String,
        trimmed: String,
        baseID: String,
        blockIndex: Int,
        headingCounter: inout Int,
        taskCounter: inout Int
    ) -> IPadMarkdownBlock? {
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            return consumeCodeBlock(lines: lines, index: &index, trimmed: trimmed, baseID: baseID, blockIndex: blockIndex)
        }
        if let embed = parseLeafnoteEmbed(trimmed) {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-leafnote-\(blockIndex)", kind: embed)
        }
        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-hr-\(blockIndex)", kind: .thematicBreak)
        }
        if let heading = LeafspanMarkdownParser.heading(in: trimmed) {
            let block = IPadMarkdownBlock(
                id: "\(baseID)-h-\(blockIndex)",
                kind: .heading(level: heading.level, text: heading.title, headingIndex: headingCounter)
            )
            headingCounter += 1
            index += 1
            return block
        }
        if trimmed.hasPrefix(">") {
            return consumeBlockquoteOrCallout(lines: lines, index: &index, baseID: baseID, blockIndex: blockIndex)
        }
        if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
            return consumeTable(lines: lines, index: &index, trimmed: trimmed, baseID: baseID, blockIndex: blockIndex)
        }
        if let listItem = parseListItem(line, taskCounter: &taskCounter) {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-li-\(blockIndex)", kind: listItem)
        }
        return nil
    }

    private static func consumeCodeBlock(
        lines: [String],
        index: inout Int,
        trimmed: String,
        baseID: String,
        blockIndex: Int
    ) -> IPadMarkdownBlock {
        let fence = String(trimmed.prefix(3))
        let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        var codeLines: [String] = []
        index += 1
        while index < lines.count {
            let candidate = lines[index]
            if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                index += 1
                break
            }
            codeLines.append(candidate)
            index += 1
        }
        return IPadMarkdownBlock(
            id: "\(baseID)-code-\(blockIndex)",
            kind: .codeBlock(language: language, code: codeLines.joined(separator: "\n"))
        )
    }

    private static func consumeBlockquoteOrCallout(
        lines: [String],
        index: inout Int,
        baseID: String,
        blockIndex: Int
    ) -> IPadMarkdownBlock {
        var quoteLines: [String] = []
        while index < lines.count {
            let t = lines[index].trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix(">") else { break }
            quoteLines.append(t.dropFirst().trimmingCharacters(in: .whitespaces))
            index += 1
        }
        if let first = quoteLines.first, let calloutKind = IPadCalloutKind.parseMarker(first) {
            return IPadMarkdownBlock(
                id: "\(baseID)-callout-\(blockIndex)",
                kind: .callout(kind: calloutKind, body: Array(quoteLines.dropFirst()).joined(separator: "\n"))
            )
        }
        return IPadMarkdownBlock(
            id: "\(baseID)-q-\(blockIndex)",
            kind: .blockquote(quoteLines.joined(separator: "\n"))
        )
    }

    private static func consumeTable(
        lines: [String],
        index: inout Int,
        trimmed: String,
        baseID: String,
        blockIndex: Int
    ) -> IPadMarkdownBlock {
        let headers = splitTableRow(trimmed)
        index += 2
        var rows: [[String]] = []
        while index < lines.count {
            let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
            guard !rowLine.isEmpty, rowLine.contains("|") else { break }
            rows.append(splitTableRow(rowLine))
            index += 1
        }
        return IPadMarkdownBlock(
            id: "\(baseID)-tbl-\(blockIndex)",
            kind: .table(headers: headers, rows: rows)
        )
    }

    private static func consumeParagraph(
        lines: [String],
        index: inout Int,
        baseID: String,
        blockIndex: Int
    ) -> IPadMarkdownBlock {
        var paragraphLines: [String] = [lines[index]]
        index += 1
        while index < lines.count {
            let nextLine = lines[index]
            let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
            if isParagraphBoundary(line: nextLine, trimmed: nextTrimmed) {
                break
            }
            paragraphLines.append(nextLine)
            index += 1
        }
        return IPadMarkdownBlock(
            id: "\(baseID)-p-\(blockIndex)",
            kind: .paragraph(paragraphLines.joined(separator: "\n"))
        )
    }

    private static func isParagraphBoundary(line: String, trimmed: String) -> Bool {
        if trimmed.isEmpty || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") || trimmed.hasPrefix(">") {
            return true
        }
        if trimmed == "---" || trimmed == "***" {
            return true
        }
        return LeafspanMarkdownParser.heading(in: trimmed) != nil
            || parseLeafnoteEmbed(trimmed) != nil
            || isListLine(line)
    }


    private static func parseLeafnoteEmbed(_ trimmed: String) -> IPadMarkdownBlock.Kind? {
        // Obsidian/WikiLink embed: ![[target.leafnote#page-2|Caption]]
        if trimmed.hasPrefix("![[") && trimmed.hasSuffix("]]") {
            let inner = String(trimmed.dropFirst(3).dropLast(2)).trimmingCharacters(in: .whitespaces)
            let pipeParts = inner.split(separator: "|", maxSplits: 1).map(String.init)
            let pathAndAnchor = pipeParts[0].trimmingCharacters(in: .whitespaces)
            let caption = pipeParts.count > 1 ? pipeParts[1].trimmingCharacters(in: .whitespaces) : nil
            let anchorParts = pathAndAnchor.split(separator: "#", maxSplits: 1).map(String.init)
            let target = anchorParts[0].trimmingCharacters(in: .whitespaces)
            let anchor = anchorParts.count > 1 ? anchorParts[1].trimmingCharacters(in: .whitespaces) : nil
            if target.lowercased().hasSuffix(".leafnote") {
                return .leafnoteEmbed(target: target, caption: caption, pageAnchor: anchor)
            }
        }
        // Standard Markdown image-embed syntax: ![Caption](./target.leafnote)
        if trimmed.hasPrefix("![") && trimmed.hasSuffix(")"),
           let midRange = trimmed.range(of: "](") {
            let caption = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<midRange.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let rawDest = String(trimmed[midRange.upperBound..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            let anchorParts = rawDest.split(separator: "#", maxSplits: 1).map(String.init)
            let target = anchorParts[0].trimmingCharacters(in: .whitespaces)
            let anchor = anchorParts.count > 1 ? anchorParts[1].trimmingCharacters(in: .whitespaces) : nil
            if target.lowercased().hasSuffix(".leafnote") {
                return .leafnoteEmbed(
                    target: target,
                    caption: caption.isEmpty ? nil : caption,
                    pageAnchor: anchor
                )
            }
        }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func toggleTaskOccurrence(_ targetIndex: Int, in markdown: String) -> String? {
        var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inFence = false
        var currentTask = 0
        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle(); continue }
            guard !inFence else { continue }
            let leading = lines[idx].prefix { $0 == " " || $0 == "\t" }
            let rest = String(lines[idx].dropFirst(leading.count))
            if rest.hasPrefix("- [ ] ") || rest.hasPrefix("* [ ] ") {
                if currentTask == targetIndex {
                    lines[idx] = String(leading) + "\(rest.prefix(1)) [x] " + String(rest.dropFirst(6))
                    return lines.joined(separator: "\n")
                }
                currentTask += 1
            } else if rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") || rest.hasPrefix("* [x] ") || rest.hasPrefix("* [X] ") {
                if currentTask == targetIndex {
                    lines[idx] = String(leading) + "\(rest.prefix(1)) [ ] " + String(rest.dropFirst(6))
                    return lines.joined(separator: "\n")
                }
                currentTask += 1
            }
        }
        return nil
    }

    private static func isListLine(_ line: String) -> Bool {
        var probe = 0
        return parseListItem(line, taskCounter: &probe) != nil
    }

    private static func parseListItem(_ line: String, taskCounter: inout Int) -> IPadMarkdownBlock.Kind? {
        let leadingSpaces = line.prefix { $0 == " " || $0 == "\t" }
        let indentLevel = leadingSpaces.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        let rest = String(line.dropFirst(leadingSpaces.count))

        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("* [ ] ") {
            let idx = taskCounter; taskCounter += 1
            return .listItem(marker: "", text: String(rest.dropFirst(6)), indentLevel: indentLevel, taskChecked: false, taskIndex: idx)
        }
        if rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") || rest.hasPrefix("* [x] ") || rest.hasPrefix("* [X] ") {
            let idx = taskCounter; taskCounter += 1
            return .listItem(marker: "", text: String(rest.dropFirst(6)), indentLevel: indentLevel, taskChecked: true, taskIndex: idx)
        }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            return .listItem(marker: "•", text: String(rest.dropFirst(2)), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
        }

        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty {
            let afterDigits = rest.dropFirst(digits.count)
            if afterDigits.hasPrefix(". ") {
                return .listItem(marker: "\(digits).", text: String(afterDigits.dropFirst(2)), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
            }
        }
        return nil
    }
}


enum IPadCalloutKind {
    case note, tip, important, warning, caution

    var title: String {
        switch self {
        case .note: String(localized: "Note")
        case .tip: String(localized: "Tip")
        case .important: String(localized: "Important")
        case .warning: String(localized: "Warning")
        case .caution: String(localized: "Caution")
        }
    }

    var symbolName: String {
        switch self {
        case .note: "info.circle.fill"
        case .tip: "lightbulb.fill"
        case .important: "sparkles"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "flame.fill"
        }
    }

    func tint(theme: IPadActiveTheme) -> Color {
        switch self {
        case .note: return theme.accent
        case .tip: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.44, green: 0.80, blue: 0.64, alpha: 1) : UIColor(red: 0.14, green: 0.54, blue: 0.39, alpha: 1) })
        case .important: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.72, green: 0.58, blue: 0.94, alpha: 1) : UIColor(red: 0.44, green: 0.28, blue: 0.74, alpha: 1) })
        case .warning: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.92, green: 0.70, blue: 0.34, alpha: 1) : UIColor(red: 0.72, green: 0.47, blue: 0.10, alpha: 1) })
        case .caution: return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.93, green: 0.48, blue: 0.46, alpha: 1) : UIColor(red: 0.76, green: 0.24, blue: 0.22, alpha: 1) })
        }
    }

    static func parseMarker(_ firstLine: String) -> IPadCalloutKind? {
        let u = firstLine.trimmingCharacters(in: .whitespaces).uppercased()
        if u.hasPrefix("[!NOTE]") { return .note }
        if u.hasPrefix("[!TIP]") { return .tip }
        if u.hasPrefix("[!IMPORTANT]") { return .important }
        if u.hasPrefix("[!WARNING]") { return .warning }
        if u.hasPrefix("[!CAUTION]") { return .caution }
        return nil
    }
}

enum IPadCodeSyntaxHighlighter {
    private static let keywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "protocol", "extension",
        "import", "return", "if", "else", "guard", "switch", "case", "default",
        "for", "while", "in", "break", "continue", "async", "await", "throws",
        "try", "catch", "private", "public", "static", "final", "self", "nil",
        "true", "false", "init", "def", "from", "as", "with", "None", "True",
        "False", "const", "function", "export", "interface", "type", "new", "null",
    ]

    @MainActor
    static func highlight(_ code: String, language: String, theme: IPadActiveTheme) -> AttributedString {
        let cacheKey = "\(theme.rawValue)|\(language.lowercased())|\(code.hashValue)|\(code.count)"
        if let cached = IPadRenderMemoCache.code(for: cacheKey) {
            return cached
        }
        var result = AttributedString(code)
        result.foregroundColor = theme.ink
        guard code.count <= 12_000 else { return result }
        let stringColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.54, green: 0.82, blue: 0.56, alpha: 1) : UIColor(red: 0.16, green: 0.50, blue: 0.25, alpha: 1) })
        let numberColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.88, green: 0.68, blue: 0.42, alpha: 1) : UIColor(red: 0.68, green: 0.38, blue: 0.10, alpha: 1) })
        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)

        apply("\\b\\d+(?:\\.\\d+)?\\b", in: code, full: full, to: &result, color: numberColor)
        if let wr = try? NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b") {
            for m in wr.matches(in: code, range: full) where keywords.contains(ns.substring(with: m.range)) {
                if let r = Range(m.range, in: code),
                   let l = AttributedString.Index(r.lowerBound, within: result),
                   let u = AttributedString.Index(r.upperBound, within: result) {
                    result[l..<u].foregroundColor = theme.accent
                }
            }
        }
        apply("\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'", in: code, full: full, to: &result, color: stringColor)
        let hashLangs: Set<String> = ["py", "python", "sh", "bash", "zsh", "yaml", "yml", "toml", "ruby"]
        apply(hashLangs.contains(language.lowercased()) ? "#[^\\n]*" : "//[^\\n]*", in: code, full: full, to: &result, color: theme.mutedInk)
        IPadRenderMemoCache.storeCode(result, for: cacheKey)
        return result
    }

    private static func apply(_ pattern: String, in source: String, full: NSRange, to attributed: inout AttributedString, color: Color) {
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return }
        for m in rx.matches(in: source, range: full) {
            if let r = Range(m.range, in: source),
               let l = AttributedString.Index(r.lowerBound, within: attributed),
               let u = AttributedString.Index(r.upperBound, within: attributed) {
                attributed[l..<u].foregroundColor = color
            }
        }
    }
}


@MainActor
enum IPadRenderMemoCache {
    private static let lock = NSLock()
    private static var inlineStore: [String: AttributedString] = [:]
    private static var codeStore: [String: AttributedString] = [:]

    static func inline(for key: String) -> AttributedString? {
        lock.lock()
        defer { lock.unlock() }
        return inlineStore[key]
    }

    static func storeInline(_ value: AttributedString, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if inlineStore.count >= 512 {
            inlineStore.removeAll(keepingCapacity: true)
        }
        inlineStore[key] = value
    }

    static func code(for key: String) -> AttributedString? {
        lock.lock()
        defer { lock.unlock() }
        return codeStore[key]
    }

    static func storeCode(_ value: AttributedString, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if codeStore.count >= 256 {
            codeStore.removeAll(keepingCapacity: true)
        }
        codeStore[key] = value
    }
}
