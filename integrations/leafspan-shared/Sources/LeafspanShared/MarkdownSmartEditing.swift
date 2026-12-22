import Foundation

public enum MarkdownSmartEditing {
    /// Smart `Return` continuation for Markdown lists, task lists, ordered lists,
    /// and blockquotes. Returns `nil` for ordinary lines so the native text view
    /// handles standard newline insertion.
    public static func continueLineOnReturn(in text: String, selection: NSRange) -> MarkdownEditResult? {
        guard selection.length == 0 else { return nil }
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
        let rawLine = ns.substring(with: lineRange)
        let lineEnding = detectedLineEnding(in: rawLine) ?? detectedLineEnding(in: text) ?? "\n"
        let lineContent = strippingTrailingLineEnding(rawLine)
        let contentEnd = lineRange.location + (lineContent as NSString).length
        let offsetInLine = location - lineRange.location
        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: offsetInLine))

        guard !LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: location,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) else {
            return nil
        }

        let (_, cleanLine, bomUTF16Length) = splittingLeadingBOM(from: lineContent, lineLocation: lineRange.location)
        guard let marker = parseContinuableLine(cleanLine) else { return nil }
        // Only intervene when caret is at or past the end of the marker prefix.
        guard offsetInLine >= bomUTF16Length + marker.prefixUTF16Length else { return nil }

        // Pressing Return on an empty list/quote item exits the list cleanly.
        let bodyAfterPrefix = (cleanLine as NSString).substring(from: marker.prefixUTF16Length)
        if bodyAfterPrefix.trimmingCharacters(in: .whitespaces).isEmpty && location == contentEnd {
            let replaceStart = lineRange.location + bomUTF16Length
            let replaceRange = NSRange(location: replaceStart, length: (cleanLine as NSString).length)
            let updated = ns.replacingCharacters(in: replaceRange, with: "")
            return MarkdownEditResult(
                text: updated,
                selection: NSRange(location: replaceStart, length: 0)
            )
        }

        let insertion = lineEnding + marker.nextPrefix
        let inserted = ns.replacingCharacters(in: NSRange(location: location, length: 0), with: insertion)
        let nextCaret = location + (insertion as NSString).length
        let finalText: String
        if let ordered = marker.orderedMeta {
            finalText = renumberingFollowingOrderedItems(
                in: inserted,
                insertedLineLocation: lineRange.location + (lineContent as NSString).length + (lineEnding as NSString).length,
                indent: ordered.indent,
                delimiter: ordered.delimiter,
                insertedNumber: ordered.nextNumber
            )
        } else {
            finalText = inserted
        }
        return MarkdownEditResult(
            text: finalText,
            selection: NSRange(location: nextCaret, length: 0)
        )
    }

    /// Smart `Backspace` at the end of an empty list, task, ordered list, or blockquote
    /// prefix (`- `, `+ `, `* `, `1. `, `1) `, `- [ ] `, `> `).
    /// - When indented, outdents the empty item by one level.
    /// - At top level, removes the entire prefix cleanly in one keystroke (and renumbers
    ///   contiguous sibling ordered items if an ordered item was removed).
    public static func handleBackspaceAtEmptyPrefix(
        in text: String,
        selection: NSRange,
        indentUnit: String = "  "
    ) -> MarkdownEditResult? {
        guard selection.length == 0 else { return nil }
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
        let rawLine = ns.substring(with: lineRange)
        let lineContent = strippingTrailingLineEnding(rawLine)
        let contentEnd = lineRange.location + (lineContent as NSString).length
        guard location == contentEnd else { return nil }

        let linePrefix = lineContent
        guard !LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: location,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) else {
            return nil
        }

        let (_, cleanLine, bomUTF16Length) = splittingLeadingBOM(from: lineContent, lineLocation: lineRange.location)
        guard let marker = parseContinuableLine(cleanLine) else { return nil }
        let bodyAfterPrefix = (cleanLine as NSString).substring(from: marker.prefixUTF16Length)
        guard bodyAfterPrefix.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        let indent = leadingWhitespace(of: cleanLine)
        let replaceStart = lineRange.location + bomUTF16Length
        let replaceRange = NSRange(location: replaceStart, length: (cleanLine as NSString).length)
        if !indent.isEmpty {
            let reducedIndent: String
            if indent.hasSuffix("\t") {
                reducedIndent = String(indent.dropLast())
            } else if indent.hasSuffix(indentUnit) {
                reducedIndent = String(indent.dropLast(indentUnit.count))
            } else {
                reducedIndent = String(indent.dropLast())
            }
            let rest = String(cleanLine.dropFirst(indent.count))
            let newLine = reducedIndent + rest
            let updated = ns.replacingCharacters(in: replaceRange, with: newLine)
            return MarkdownEditResult(
                text: updated,
                selection: NSRange(location: replaceStart + (newLine as NSString).length, length: 0)
            )
        }

        let updated = ns.replacingCharacters(in: replaceRange, with: "")
        return MarkdownEditResult(
            text: updated,
            selection: NSRange(location: replaceStart, length: 0)
        )
    }

    /// Indent (`Tab`) or outdent (`Shift+Tab`) Markdown list/task lines in the
    /// active selection. Returns `nil` when none of the covered lines is a list.
    public static func indentListLines(
        in text: String,
        selection: NSRange,
        outdent: Bool,
        indentUnit: String = "  "
    ) -> MarkdownEditResult? {
        let ns = text as NSString
        let safeLoc = min(max(0, selection.location), ns.length)
        let safeLen = min(max(0, selection.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let blockRange = ns.lineRange(for: safeRange)
        let block = ns.substring(with: blockRange)
        let protectedStarts = LeafspanMarkdownCursorContext.protectedLineStartsUTF16(
            in: ns,
            upToUTF16: NSMaxRange(blockRange)
        )

        var lines: [(location: Int, bom: String, content: String, ending: String, isProtected: Bool)] = []
        var cursor = 0
        let blockNS = block as NSString
        while cursor < blockNS.length {
            let lr = blockNS.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = blockNS.substring(with: lr)
            let ending = detectedLineEnding(in: raw) ?? ""
            let globalLocation = blockRange.location + lr.location
            let isProtected = protectedStarts.contains(globalLocation)
            let lineContent = strippingTrailingLineEnding(raw)
            let (bom, cleanLine, _) = splittingLeadingBOM(from: lineContent, lineLocation: globalLocation)
            lines.append((globalLocation, bom, cleanLine, ending, isProtected))
            cursor = NSMaxRange(lr)
        }
        if lines.isEmpty { return nil }

        let hasAnyListLine = lines.contains { !$0.isProtected && parseListIndentCandidate($0.content) }
        guard hasAnyListLine else { return nil }

        var changed = false
        var firstDelta = 0
        var totalDelta = 0
        var rebuilt = ""

        for idx in lines.indices {
            let entry = lines[idx]
            let newLine: String
            if entry.isProtected {
                newLine = entry.content
            } else if outdent {
                if entry.content.hasPrefix("\t") {
                    newLine = String(entry.content.dropFirst())
                    changed = true
                } else if entry.content.hasPrefix(indentUnit) {
                    newLine = String(entry.content.dropFirst(indentUnit.count))
                    changed = true
                } else if entry.content.hasPrefix(" ") {
                    newLine = String(entry.content.dropFirst())
                    changed = true
                } else {
                    newLine = entry.content
                }
            } else {
                newLine = indentUnit + entry.content
                changed = true
            }
            let delta = (newLine as NSString).length - (entry.content as NSString).length
            if idx == 0 { firstDelta = delta }
            totalDelta += delta
            rebuilt += entry.bom + newLine + entry.ending
        }

        guard changed else { return nil }
        let updated = ns.replacingCharacters(in: blockRange, with: rebuilt)
        let nextSelection: NSRange
        if safeRange.length == 0 {
            let shifted = max(blockRange.location, safeRange.location + firstDelta)
            nextSelection = NSRange(location: min(shifted, (updated as NSString).length), length: 0)
        } else {
            let newStart = max(blockRange.location, safeRange.location + firstDelta)
            let newEnd = max(newStart, NSMaxRange(safeRange) + totalDelta)
            nextSelection = NSRange(location: newStart, length: newEnd - newStart)
        }
        return MarkdownEditResult(text: updated, selection: nextSelection)
    }

    /// Toggle Markdown task checkboxes (`- [ ] ` <-> `- [x] `) on all lines
    /// touched by the selection. Returns `nil` if no task line is covered.
    public static func toggleTaskCompletion(in text: String, selection: NSRange) -> MarkdownEditResult? {
        let ns = text as NSString
        let safeLoc = min(max(0, selection.location), ns.length)
        let safeLen = min(max(0, selection.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let blockRange = ns.lineRange(for: safeRange)
        let block = ns.substring(with: blockRange)
        let blockNS = block as NSString
        let protectedStarts = LeafspanMarkdownCursorContext.protectedLineStartsUTF16(
            in: ns,
            upToUTF16: NSMaxRange(blockRange)
        )

        var cursor = 0
        var rebuilt = ""
        var changed = false

        while cursor < blockNS.length {
            let lr = blockNS.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = blockNS.substring(with: lr)
            let ending = detectedLineEnding(in: raw) ?? ""
            let line = strippingTrailingLineEnding(raw)
            let globalLocation = blockRange.location + lr.location
            if !protectedStarts.contains(globalLocation) {
                let (bom, cleanLine, _) = splittingLeadingBOM(from: line, lineLocation: globalLocation)
                if let toggled = togglingTaskMarker(in: cleanLine) {
                    rebuilt += bom + toggled + ending
                    changed = true
                    cursor = NSMaxRange(lr)
                    continue
                }
            }
            rebuilt += line + ending
            cursor = NSMaxRange(lr)
        }

        guard changed else { return nil }
        let updated = ns.replacingCharacters(in: blockRange, with: rebuilt)
        return MarkdownEditResult(text: updated, selection: safeRange)
    }

    /// Smart paste for Markdown: when non-empty single-line text is selected
    /// and a valid `http://`/`https://` URL is pasted, wraps the selection as
    /// `[selected](url)`. Otherwise inserts the pasted text verbatim.
    public static func smartPaste(_ value: String, into text: String, selection: NSRange) -> MarkdownEditResult {
        let ns = text as NSString
        let safeLoc = min(max(0, selection.location), ns.length)
        let safeLen = min(max(0, selection.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)

        if safeRange.length > 0 {
            let selected = ns.substring(with: safeRange)
            let trimmedURL = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if isWrappableWebURL(trimmedURL), isWrappableLinkLabel(selected) {
                let lineRange = ns.lineRange(for: NSRange(location: safeRange.location, length: 0))
                let linePrefix = ns.substring(
                    with: NSRange(location: lineRange.location, length: safeRange.location - lineRange.location)
                )
                let isProtected = LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
                    in: ns,
                    caretUTF16Offset: safeRange.location,
                    currentLineStartUTF16: lineRange.location,
                    currentLinePrefix: linePrefix
                ) || LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: linePrefix)
                if !isProtected {
                    let replacement = "[\(selected)](\(trimmedURL))"
                    return MarkdownEditing.insert(replacement, into: text, selection: safeRange)
                }
            }
        }
        return MarkdownEditing.insert(value, into: text, selection: safeRange)
    }

    // MARK: - Private Helpers

    private struct OrderedMarkerMeta {
        let indent: String
        let number: Int
        let nextNumber: Int
        let delimiter: Character
    }

    private struct ContinuableMarker {
        let prefixUTF16Length: Int
        let nextPrefix: String
        let orderedMeta: OrderedMarkerMeta?
    }

    /// Renumbers contiguous sibling ordered list items immediately following the
    /// newly inserted line, preserving nested sub-lists and original line endings.
    private static func renumberingFollowingOrderedItems(
        in text: String,
        insertedLineLocation: Int,
        indent: String,
        delimiter: Character,
        insertedNumber: Int
    ) -> String {
        let ns = text as NSString
        guard insertedLineLocation >= 0, insertedLineLocation <= ns.length else { return text }
        let insertedLineRange = ns.lineRange(for: NSRange(location: insertedLineLocation, length: 0))
        var cursor = NSMaxRange(insertedLineRange)
        guard cursor < ns.length else { return text }

        let targetIndentWidth = indentVisualWidth(indent)
        var expectedNumber = insertedNumber + 1
        var suffixRebuilt = ""
        var changed = false
        let tailStart = cursor

        while cursor < ns.length {
            let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = ns.substring(with: lr)
            let ending = detectedLineEnding(in: raw) ?? ""
            let line = strippingTrailingLineEnding(raw)
            let lineIndent = leadingWhitespace(of: line)
            let lineIndentWidth = indentVisualWidth(lineIndent)
            let rest = String(line.dropFirst(lineIndent.count))

            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                break
            }
            if lineIndentWidth < targetIndentWidth {
                break
            }
            if lineIndentWidth > targetIndentWidth {
                suffixRebuilt += raw
                cursor = NSMaxRange(lr)
                continue
            }

            if let parsed = parseOrderedListPrefix(in: rest), parsed.delimiter == delimiter {
                let body = String(rest.dropFirst(parsed.prefixCharCount))
                let updatedLine = "\(lineIndent)\(expectedNumber)\(delimiter) \(body)"
                if updatedLine != line {
                    changed = true
                }
                suffixRebuilt += updatedLine + ending
                expectedNumber += 1
                cursor = NSMaxRange(lr)
                continue
            }
            break
        }

        guard changed else { return text }
        let replaceRange = NSRange(location: tailStart, length: cursor - tailStart)
        return ns.replacingCharacters(in: replaceRange, with: suffixRebuilt)
    }

    private static func indentVisualWidth(_ indent: String) -> Int {
        var width = 0
        for ch in indent {
            width += (ch == "\t") ? 2 : 1
        }
        return width
    }

    private static func parseOrderedListPrefix(in rest: String) -> (number: Int, delimiter: Character, prefixCharCount: Int)? {
        var digitCount = 0
        for ch in rest {
            if ch.isASCII && ch.isNumber {
                digitCount += 1
            } else {
                break
            }
        }
        guard digitCount > 0, digitCount <= 9 else { return nil }
        let afterDigits = rest.dropFirst(digitCount)
        guard let delim = afterDigits.first, (delim == "." || delim == ")"),
              let sep = afterDigits.dropFirst().first, (sep == " " || sep == "\t"),
              let num = Int(rest.prefix(digitCount)) else {
            return nil
        }
        return (num, delim, digitCount + 2)
    }

    private static func parseContinuableLine(_ line: String) -> ContinuableMarker? {
        let indent = leadingWhitespace(of: line)
        let rest = String(line.dropFirst(indent.count))

        // Task list: - [ ] , * [x] , + [X] (including empty `- [ ]` without trailing space, or tab separator)
        if rest.count >= 5, let marker = rest.first, marker == "-" || marker == "*" || marker == "+" {
            let afterMarker = rest.dropFirst()
            if let sep = afterMarker.first, sep == " " || sep == "\t" {
                let afterSep = afterMarker.dropFirst()
                let hasSpaceAfterBox = afterSep.hasPrefix("[ ] ") || afterSep.hasPrefix("[x] ") || afterSep.hasPrefix("[X] ")
                    || afterSep.hasPrefix("[ ]\t") || afterSep.hasPrefix("[x]\t") || afterSep.hasPrefix("[X]\t")
                let isExactEmptyBox = afterSep == "[ ]" || afterSep == "[x]" || afterSep == "[X]"
                if hasSpaceAfterBox || isExactEmptyBox {
                    let prefixLen = (indent as NSString).length + (hasSpaceAfterBox ? 6 : 5)
                    return ContinuableMarker(
                        prefixUTF16Length: prefixLen,
                        nextPrefix: "\(indent)\(marker) [ ] ",
                        orderedMeta: nil
                    )
                }
            }
        }

        // Unordered list: - , * , + (space or tab separator)
        if rest.count >= 2, let marker = rest.first, marker == "-" || marker == "*" || marker == "+",
           let sep = rest.dropFirst().first, sep == " " || sep == "\t" {
            return ContinuableMarker(
                prefixUTF16Length: (indent as NSString).length + 2,
                nextPrefix: "\(indent)\(marker) ",
                orderedMeta: nil
            )
        }

        // Ordered list: 1. , 12)
        if let parsed = parseOrderedListPrefix(in: rest) {
            let nextNumber = parsed.number + 1
            return ContinuableMarker(
                prefixUTF16Length: (indent as NSString).length + parsed.prefixCharCount,
                nextPrefix: "\(indent)\(nextNumber)\(parsed.delimiter) ",
                orderedMeta: OrderedMarkerMeta(
                    indent: indent,
                    number: parsed.number,
                    nextNumber: nextNumber,
                    delimiter: parsed.delimiter
                )
            )
        }

        // Blockquote: >
        if rest.hasPrefix("> ") {
            return ContinuableMarker(
                prefixUTF16Length: (indent as NSString).length + 2,
                nextPrefix: "\(indent)> ",
                orderedMeta: nil
            )
        }

        return nil
    }

    private static func parseListIndentCandidate(_ line: String) -> Bool {
        let indent = leadingWhitespace(of: line)
        let rest = String(line.dropFirst(indent.count))
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            return true
        }
        var digits = 0
        for ch in rest {
            if ch.isASCII && ch.isNumber { digits += 1 } else { break }
        }
        if digits > 0 {
            let after = rest.dropFirst(digits)
            if (after.hasPrefix(". ") || after.hasPrefix(") ")) {
                return true
            }
        }
        return false
    }

    private static func togglingTaskMarker(in line: String) -> String? {
        let indent = leadingWhitespace(of: line)
        let rest = String(line.dropFirst(indent.count))
        guard let marker = rest.first, marker == "-" || marker == "*" || marker == "+",
              let markerSep = rest.dropFirst().first, markerSep == " " || markerSep == "\t" else {
            return nil
        }
        let afterSep = rest.dropFirst(2)
        if afterSep == "[ ]" {
            return "\(indent)\(marker)\(markerSep)[x]"
        }
        if afterSep == "[x]" || afterSep == "[X]" {
            return "\(indent)\(marker)\(markerSep)[ ]"
        }
        if afterSep.hasPrefix("[ ] ") || afterSep.hasPrefix("[ ]\t") {
            let bodySep = afterSep.dropFirst(3).first!
            return "\(indent)\(marker)\(markerSep)[x]\(bodySep)" + afterSep.dropFirst(4)
        }
        if afterSep.hasPrefix("[x] ") || afterSep.hasPrefix("[X] ") || afterSep.hasPrefix("[x]\t") || afterSep.hasPrefix("[X]\t") {
            let bodySep = afterSep.dropFirst(3).first!
            return "\(indent)\(marker)\(markerSep)[ ]\(bodySep)" + afterSep.dropFirst(4)
        }
        return nil
    }

    private static func leadingWhitespace(of line: String) -> String {
        var result = ""
        for ch in line {
            if ch == " " || ch == "\t" {
                result.append(ch)
            } else {
                break
            }
        }
        return result
    }

    private static func splittingLeadingBOM(
        from line: String,
        lineLocation: Int
    ) -> (bom: String, content: String, bomUTF16Length: Int) {
        if lineLocation == 0, line.hasPrefix("\u{FEFF}") {
            return ("\u{FEFF}", String(line.dropFirst()), 1)
        }
        return ("", line, 0)
    }

    private static func detectedLineEnding(in string: String) -> String? {
        if string.hasSuffix("\r\n") { return "\r\n" }
        if string.hasSuffix("\n") { return "\n" }
        if string.hasSuffix("\r") { return "\r" }
        if string.contains("\r\n") { return "\r\n" }
        if string.contains("\n") { return "\n" }
        if string.contains("\r") { return "\r" }
        return nil
    }

    private static func strippingTrailingLineEnding(_ line: String) -> String {
        if line.hasSuffix("\r\n") { return String(line.dropLast(2)) }
        if line.hasSuffix("\n") || line.hasSuffix("\r") { return String(line.dropLast()) }
        return line
    }

    private static func isWrappableWebURL(_ value: String) -> Bool {
        guard !value.isEmpty,
              !value.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    private static func isWrappableLinkLabel(_ selected: String) -> Bool {
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !selected.contains(where: { $0.isNewline }),
              !selected.contains("]("),
              !isWrappableWebURL(trimmed) else {
            return false
        }
        return true
    }
}
