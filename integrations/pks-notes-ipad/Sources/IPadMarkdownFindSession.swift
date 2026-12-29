import Foundation

/// Pure state & navigation coordinator for in-document Find & Replace in `MarkdownFilePreview`.
struct IPadMarkdownFindSession: Equatable {
    var isPresented = false
    var query = ""
    var replacement = ""
    var caseSensitive = false
    var wholeWord = false
    var useRegex = false
    var showsReplaceRow = false
    var matchIndex = 0
    var focusSequence: UInt64 = 0

    var regexError: String? {
        guard isPresented else { return nil }
        return IPadEditorFindReplaceEngine.validateRegex(
            query,
            caseSensitive: caseSensitive,
            useRegex: useRegex
        )
    }

    func matches(in text: String) -> [NSRange] {
        guard isPresented else { return [] }
        return IPadEditorFindReplaceEngine.matches(
            for: query,
            in: text,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
    }

    mutating func open(in text: String) -> NSRange? {
        isPresented = true
        focusSequence &+= 1
        let found = IPadEditorFindReplaceEngine.matches(
            for: query,
            in: text,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        )
        guard !found.isEmpty else { return nil }
        matchIndex = IPadEditorFindReplaceEngine.clampedIndex(matchIndex, count: found.count)
        return found[matchIndex]
    }

    mutating func resetForQueryOrCaseChange(in text: String) -> NSRange? {
        matchIndex = 0
        guard isPresented else { return nil }
        return matches(in: text).first
    }

    mutating func step(delta: Int, in text: String) -> NSRange? {
        let found = matches(in: text)
        guard !found.isEmpty else { return nil }
        let next = IPadEditorFindReplaceEngine.steppedIndex(
            current: matchIndex,
            delta: delta,
            count: found.count
        )
        matchIndex = next
        return found[next]
    }

    mutating func replaceCurrent(in text: String) -> (updated: String, scrollTo: NSRange?)? {
        guard let result = IPadEditorFindReplaceEngine.replacingMatch(
            at: matchIndex,
            in: text,
            query: query,
            replacement: replacement,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        ) else { return nil }
        matchIndex = result.nextIndex
        let scrollTo = result.matches.isEmpty ? nil : result.matches[result.nextIndex]
        return (result.updated, scrollTo)
    }

    mutating func replaceAll(in text: String) -> String? {
        guard let result = IPadEditorFindReplaceEngine.replacingAll(
            in: text,
            query: query,
            replacement: replacement,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            useRegex: useRegex
        ) else { return nil }
        matchIndex = 0
        return result.updated
    }

    mutating func resetForDocumentChange() {
        matchIndex = 0
    }

    mutating func dismiss() {
        isPresented = false
    }
}
