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
        var wordCount = 0
        var inWord = false
        for scalar in markdown.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v) {
                cjkCount += 1
            }
            if scalar.properties.isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                wordCount += 1
            }
        }
        if cjkCount > wordCount {
            return IPadReadingStats(
                wordOrCharCount: cjkCount,
                isPrimarilyCJK: true,
                estimatedMinutes: max(1, Int(ceil(Double(cjkCount) / 380.0)))
            )
        }
        return IPadReadingStats(
            wordOrCharCount: wordCount,
            isPrimarilyCJK: false,
            estimatedMinutes: max(1, Int(ceil(Double(wordCount) / 220.0)))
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
        case image(alt: String, path: String)
        case leafnoteEmbed(target: String, caption: String?, pageAnchor: String?)
        case thematicBreak
    }

    let id: String
    let kind: Kind
}

enum IPadMarkdownBlockParser {
    private struct CodeFence {
        let marker: Character
        let length: Int
        let info: String
    }

    static func parse(_ source: String, baseID: String) -> [IPadMarkdownBlock] {
        var headingCounter = 0
        var taskCounter = 0
        return parse(
            source,
            baseID: baseID,
            headingCounter: &headingCounter,
            taskCounter: &taskCounter
        )
    }

    static func parse(
        _ source: String,
        baseID: String,
        headingCounter: inout Int,
        taskCounter: inout Int
    ) -> [IPadMarkdownBlock] {
        let lines = source.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map {
            let line = String(decoding: $0, as: UTF8.self)
            return line.hasSuffix("\r") ? String(line.dropLast()) : line
        }
        var blocks: [IPadMarkdownBlock] = []
        var index = 0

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
        if let openingFence = openingCodeFence(in: line) {
            return consumeCodeBlock(
                lines: lines,
                index: &index,
                openingFence: openingFence,
                baseID: baseID,
                blockIndex: blockIndex
            )
        }
        if let embed = parseLeafnoteEmbed(trimmed) {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-leafnote-\(blockIndex)", kind: embed)
        }
        if let imageBlock = parseImageBlock(trimmed) {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-img-\(blockIndex)", kind: imageBlock)
        }
        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            index += 1
            return IPadMarkdownBlock(id: "\(baseID)-hr-\(blockIndex)", kind: .thematicBreak)
        }
        if let heading = LeafspanMarkdownParser.heading(in: line) {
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
        openingFence: CodeFence,
        baseID: String,
        blockIndex: Int
    ) -> IPadMarkdownBlock {
        var codeLines: [String] = []
        index += 1
        while index < lines.count {
            let candidate = lines[index]
            if isClosingCodeFence(candidate, matching: openingFence) {
                index += 1
                break
            }
            codeLines.append(candidate)
            index += 1
        }
        return IPadMarkdownBlock(
            id: "\(baseID)-code-\(blockIndex)",
            kind: .codeBlock(language: openingFence.info, code: codeLines.joined(separator: "\n"))
        )
    }

    private static func openingCodeFence(in line: String) -> CodeFence? {
        var leadingSpaces = 0
        for ch in line {
            if ch == " " {
                leadingSpaces += 1
                if leadingSpaces > 3 { return nil }
            } else {
                break
            }
        }
        let rest = line.dropFirst(leadingSpaces)
        guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
        let length = rest.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let info = String(rest.dropFirst(length)).trimmingCharacters(in: .whitespaces)
        if marker == "`" && info.contains("`") { return nil }
        return CodeFence(marker: marker, length: length, info: info)
    }

    private static func isClosingCodeFence(_ line: String, matching fence: CodeFence) -> Bool {
        var leadingSpaces = 0
        for ch in line {
            if ch == " " {
                leadingSpaces += 1
                if leadingSpaces > 3 { return false }
            } else {
                break
            }
        }
        let rest = line.dropFirst(leadingSpaces)
        guard rest.first == fence.marker else { return false }
        let count = rest.prefix { $0 == fence.marker }.count
        guard count >= fence.length else { return false }
        return rest.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty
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
        if trimmed.isEmpty || openingCodeFence(in: line) != nil || trimmed.hasPrefix(">") {
            return true
        }
        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            return true
        }
        return LeafspanMarkdownParser.heading(in: line) != nil
            || parseLeafnoteEmbed(trimmed) != nil
            || parseImageBlock(trimmed) != nil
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

    private static func parseImageBlock(_ trimmed: String) -> IPadMarkdownBlock.Kind? {
        if trimmed.hasPrefix("![[") && trimmed.hasSuffix("]]") {
            let inner = String(trimmed.dropFirst(3).dropLast(2)).trimmingCharacters(in: .whitespaces)
            let pipeParts = inner.split(separator: "|", maxSplits: 1).map(String.init)
            let pathPart = pipeParts[0].split(separator: "#", maxSplits: 1).first.map(String.init) ?? pipeParts[0]
            let target = pathPart.trimmingCharacters(in: .whitespaces)
            let ext = (target as NSString).pathExtension.lowercased()
            guard !target.isEmpty,
                  ext != "leafnote",
                  IPadLocalImageResolver.supportedExtensions.contains(ext) else {
                return nil
            }
            let caption = pipeParts.count > 1 ? pipeParts[1].trimmingCharacters(in: .whitespaces) : ""
            return .image(alt: caption, path: target)
        }

        guard trimmed.hasPrefix("![") else { return nil }
        var idx = trimmed.index(trimmed.startIndex, offsetBy: 2)
        var alt = ""
        var foundClosingBracket = false
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "\\" {
                let next = trimmed.index(after: idx)
                if next < trimmed.endIndex {
                    alt.append(trimmed[next])
                    idx = trimmed.index(after: next)
                    continue
                }
            }
            if ch == "]" {
                foundClosingBracket = true
                idx = trimmed.index(after: idx)
                break
            }
            if ch == "[" {
                return nil
            }
            alt.append(ch)
            idx = trimmed.index(after: idx)
        }
        guard foundClosingBracket, idx < trimmed.endIndex, trimmed[idx] == "(" else {
            return nil
        }

        idx = trimmed.index(after: idx)
        var depth = 1
        var rawInside = ""
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "\\" {
                let next = trimmed.index(after: idx)
                if next < trimmed.endIndex {
                    rawInside.append(trimmed[next])
                    idx = trimmed.index(after: next)
                    continue
                }
            }
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                depth -= 1
                if depth == 0 {
                    idx = trimmed.index(after: idx)
                    break
                }
            }
            rawInside.append(ch)
            idx = trimmed.index(after: idx)
        }
        guard depth == 0,
              trimmed[idx...].trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }

        let cleaned = stripImageDestinationTitle(rawInside)
        guard !cleaned.isEmpty,
              (cleaned as NSString).pathExtension.lowercased() != "leafnote" else {
            return nil
        }
        return .image(alt: alt.trimmingCharacters(in: .whitespaces), path: cleaned)
    }

    private static func stripImageDestinationTitle(_ rawInside: String) -> String {
        var dest = rawInside.trimmingCharacters(in: .whitespaces)
        if let titleRange = dest.range(of: #"(\s+(?:"[^"]*"|'[^']*'))$"#, options: .regularExpression) {
            dest = String(dest[..<titleRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if dest.hasPrefix("<"), dest.hasSuffix(">"), dest.count >= 2 {
            dest = String(dest.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return dest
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
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        var inWikiLink = false
        var backtickFenceLen = 0
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if escaped {
                current.append(ch == "|" ? "|" : "\\\(ch)")
                escaped = false
                i += 1
                continue
            }
            if ch == "\\" {
                escaped = true
                i += 1
                continue
            }
            if ch == "`" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "`" {
                    current.append("`")
                    run += 1
                }
                if backtickFenceLen == 0 {
                    backtickFenceLen = run
                } else if backtickFenceLen == run {
                    backtickFenceLen = 0
                }
                i += run
                continue
            }
            if backtickFenceLen == 0 {
                if !inWikiLink,
                   ch == "[",
                   i + 1 < chars.count,
                   chars[i + 1] == "[",
                   hasClosingWikiBracket(in: chars, from: i + 2) {
                    inWikiLink = true
                    current.append("[[")
                    i += 2
                    continue
                }
                if inWikiLink, ch == "]", i + 1 < chars.count, chars[i + 1] == "]" {
                    inWikiLink = false
                    current.append("]]")
                    i += 2
                    continue
                }
                if !inWikiLink, ch == "|" {
                    cells.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    i += 1
                    continue
                }
            }
            current.append(ch)
            i += 1
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func hasClosingWikiBracket(in chars: [Character], from index: Int) -> Bool {
        var j = index
        while j + 1 < chars.count {
            if chars[j] == "]" && chars[j + 1] == "]" {
                return true
            }
            if chars[j] == "[" && chars[j + 1] == "[" {
                return false
            }
            j += 1
        }
        return false
    }

    static func toggleTaskOccurrence(_ targetIndex: Int, in markdown: String) -> String? {
        guard targetIndex >= 0 else { return nil }
        let frontmatterLineCount = LeafspanLiveFrontmatterSummary.split(in: markdown).bodyStartLineIndex
        var lines = markdown.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        var activeFence: CodeFence?
        var currentTask = 0
        for idx in lines.indices {
            if idx < frontmatterLineCount { continue }
            let hasCR = lines[idx].hasSuffix("\r")
            let line = hasCR ? String(lines[idx].dropLast()) : lines[idx]
            if let fence = activeFence {
                if isClosingCodeFence(line, matching: fence) {
                    activeFence = nil
                }
                continue
            }
            if let opening = openingCodeFence(in: line) {
                activeFence = opening
                continue
            }
            let leading = line.prefix { $0 == " " || $0 == "\t" }
            let rest = String(line.dropFirst(leading.count))
            if let marker = rest.first, marker == "-" || marker == "*" || marker == "+" {
                let afterMarker = rest.dropFirst()
                if afterMarker == " [ ]" || afterMarker.hasPrefix(" [ ] ") {
                    if currentTask == targetIndex {
                        let isExact = afterMarker == " [ ]"
                        let tail = isExact ? "" : String(afterMarker.dropFirst(5))
                        lines[idx] = String(leading) + "\(marker) [x]" + (isExact ? "" : " " + tail) + (hasCR ? "\r" : "")
                        return lines.joined(separator: "\n")
                    }
                    currentTask += 1
                } else if afterMarker == " [x]" || afterMarker == " [X]" || afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ") {
                    if currentTask == targetIndex {
                        let isExact = afterMarker == " [x]" || afterMarker == " [X]"
                        let tail = isExact ? "" : String(afterMarker.dropFirst(5))
                        lines[idx] = String(leading) + "\(marker) [ ]" + (isExact ? "" : " " + tail) + (hasCR ? "\r" : "")
                        return lines.joined(separator: "\n")
                    }
                    currentTask += 1
                }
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

        if let marker = rest.first, marker == "-" || marker == "*" || marker == "+" {
            let afterMarker = rest.dropFirst()
            if afterMarker == " [ ]" || afterMarker.hasPrefix(" [ ] ") {
                let idx = taskCounter; taskCounter += 1
                let body = afterMarker == " [ ]" ? "" : String(afterMarker.dropFirst(5))
                return .listItem(marker: "", text: body, indentLevel: indentLevel, taskChecked: false, taskIndex: idx)
            }
            if afterMarker == " [x]" || afterMarker == " [X]" || afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ") {
                let idx = taskCounter; taskCounter += 1
                let body = (afterMarker == " [x]" || afterMarker == " [X]") ? "" : String(afterMarker.dropFirst(5))
                return .listItem(marker: "", text: body, indentLevel: indentLevel, taskChecked: true, taskIndex: idx)
            }
            if let sep = afterMarker.first, sep == " " || sep == "\t" {
                return .listItem(marker: "•", text: String(afterMarker.dropFirst()), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
            }
        }

        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let afterDigits = rest.dropFirst(digits.count)
            if let punct = afterDigits.first, punct == "." || punct == ")",
               let sep = afterDigits.dropFirst().first, sep == " " || sep == "\t" {
                return .listItem(marker: "\(digits)\(punct)", text: String(afterDigits.dropFirst(2)), indentLevel: indentLevel, taskChecked: nil, taskIndex: nil)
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
    private static let hashLangs: Set<String> = ["py", "python", "sh", "bash", "zsh", "yaml", "yml", "toml", "ruby"]
    private static let numberRegex = try? NSRegularExpression(pattern: "\\b\\d+(?:\\.\\d+)?\\b")
    private static let wordRegex = try? NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b")
    private static let stringRegex = try? NSRegularExpression(pattern: "\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'")
    private static let hashCommentRegex = try? NSRegularExpression(pattern: "#[^\\n]*")
    private static let slashCommentRegex = try? NSRegularExpression(pattern: "//[^\\n]*")
    private static let stringColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.54, green: 0.82, blue: 0.56, alpha: 1) : UIColor(red: 0.16, green: 0.50, blue: 0.25, alpha: 1) })
    private static let numberColor = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.88, green: 0.68, blue: 0.42, alpha: 1) : UIColor(red: 0.68, green: 0.38, blue: 0.10, alpha: 1) })

    private static func stableCacheKey(theme: IPadActiveTheme, language: String, code: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in code.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(theme.rawValue)|\(language.lowercased())|\(code.utf8.count)|\(String(hash, radix: 16))"
    }

    static func highlight(_ code: String, language: String, theme: IPadActiveTheme) -> AttributedString {
        let cacheKey = stableCacheKey(theme: theme, language: language, code: code)
        if let cached = IPadRenderMemoCache.code(for: cacheKey) {
            return cached
        }
        guard !code.isEmpty, code.count <= 12_000 else {
            var plain = AttributedString(code)
            plain.foregroundColor = theme.ink
            return plain
        }
        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)
        var occupied = IndexSet()
        var spans: [(range: NSRange, color: Color)] = []

        func claim(_ range: NSRange, color: Color) {
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= full.length else { return }
            let intRange = range.location..<NSMaxRange(range)
            guard !occupied.intersects(integersIn: intRange) else { return }
            occupied.insert(integersIn: intRange)
            spans.append((range: range, color: color))
        }

        // Highest priority first: comments > strings > keywords > numbers
        let commentRx = hashLangs.contains(language.lowercased()) ? hashCommentRegex : slashCommentRegex
        if let commentRx {
            for m in commentRx.matches(in: code, range: full) {
                claim(m.range, color: theme.mutedInk)
            }
        }
        if let stringRegex {
            for m in stringRegex.matches(in: code, range: full) {
                claim(m.range, color: stringColor)
            }
        }
        if let wordRegex {
            for m in wordRegex.matches(in: code, range: full) where keywords.contains(ns.substring(with: m.range)) {
                claim(m.range, color: theme.accent)
            }
        }
        if let numberRegex {
            for m in numberRegex.matches(in: code, range: full) {
                claim(m.range, color: numberColor)
            }
        }

        let result = buildAttributedString(from: code, ns: ns, spans: spans, plainColor: theme.ink)
        IPadRenderMemoCache.storeCode(result, for: cacheKey, cost: max(1, code.utf8.count * 4))
        return result
    }

    static func buildAttributedString(
        from source: String,
        ns: NSString,
        spans: [(range: NSRange, color: Color)],
        plainColor: Color
    ) -> AttributedString {
        guard !spans.isEmpty else {
            var plain = AttributedString(source)
            plain.foregroundColor = plainColor
            return plain
        }
        let sorted = spans.sorted { $0.range.location < $1.range.location }
        var result = AttributedString()
        var cursor = 0
        for span in sorted {
            if span.range.location > cursor {
                var plainChunk = AttributedString(ns.substring(with: NSRange(location: cursor, length: span.range.location - cursor)))
                plainChunk.foregroundColor = plainColor
                result.append(plainChunk)
            }
            var coloredChunk = AttributedString(ns.substring(with: span.range))
            coloredChunk.foregroundColor = span.color
            result.append(coloredChunk)
            cursor = NSMaxRange(span.range)
        }
        if cursor < ns.length {
            var tail = AttributedString(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
            tail.foregroundColor = plainColor
            result.append(tail)
        }
        return result
    }
}


enum IPadRenderMemoCache {
    private final class Box: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let inlineCache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 512
        c.totalCostLimit = 4 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    private static let codeCache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 192
        c.totalCostLimit = 6 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    static func inline(for key: String) -> AttributedString? {
        inlineCache.object(forKey: key as NSString)?.value
    }

    static func storeInline(_ value: AttributedString, for key: String) {
        inlineCache.setObject(Box(value), forKey: key as NSString, cost: max(1, key.utf8.count * 2))
    }

    static func code(for key: String) -> AttributedString? {
        codeCache.object(forKey: key as NSString)?.value
    }

    static func storeCode(_ value: AttributedString, for key: String, cost: Int = 1024) {
        codeCache.setObject(Box(value), forKey: key as NSString, cost: cost)
    }
}
