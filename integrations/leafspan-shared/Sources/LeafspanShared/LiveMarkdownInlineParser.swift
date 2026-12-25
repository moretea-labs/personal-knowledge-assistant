import Foundation

/// Inline Markdown span parser for `LeafspanLiveMarkdownEngine`.
/// Handles inline code (single & multi-backtick), embeds/images, inline/reference/autolinks,
/// wiki-links, inline math, backslash escapes, and nested emphasis spans.
enum LiveMarkdownInlineParser {
    private static let inlineMathRegex = try? NSRegularExpression(pattern: #"(?<!\$)\$(?!\$)(?=\S)((?:\\.|[^$\\\n])+?)(?<=\S)\$(?!\$)(?!\d)"#)
    private static let markdownReferenceLinkRegex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\]\[([^\]\n]*)\]"#)
    private static let markdownShortcutRefLinkRegex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\](?![(\[])"#)
    private static let autolinkRegex = try? NSRegularExpression(pattern: #"<((?:https?://|mailto:)[^>\s\n]+)>"#, options: [.caseInsensitive])
    private static let wikiLinkRegex = try? NSRegularExpression(pattern: #"\[\[([^\]\n|]+)(?:\|([^\]\n]+))?\]\]"#)
    private static let footnoteRefRegex = try? NSRegularExpression(pattern: #"(?<!!)\[\^([^\]\s]+)\](?!:)"#)
    private static let boldItalicRegex = try? NSRegularExpression(pattern: #"(\*\*\*|___)(?=\S)(.+?)(?<=\S)\1"#)
    private static let boldRegex = try? NSRegularExpression(pattern: #"\*\*(?=\S)(.+?)(?<=\S)\*\*(?!\*)"#)
    private static let underscoreBoldRegex = try? NSRegularExpression(pattern: #"(?<![_\p{L}\p{N}])__(?=\S)(.+?)(?<=\S)__(?![_\p{L}\p{N}])"#)
    private static let strikeRegex = try? NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let highlightRegex = try? NSRegularExpression(pattern: #"==(?=\S)(.+?)(?<=\S)=="#)
    private static let italicRegex = try? NSRegularExpression(pattern: #"(?<!\*)\*(?!\*)(?=\S)([^*\n]+?)(?<=\S)\*"#)
    private static let underscoreItalicRegex = try? NSRegularExpression(pattern: #"(?<![_\p{L}\p{N}])_(?!_)(?=\S)([^_\n]+?)(?<=\S)(?<!_)_(?![_\p{L}\p{N}])"#)

    private struct TriggerMask: OptionSet {
        let rawValue: UInt16
        static let backslash  = TriggerMask(rawValue: 1 << 0)
        static let backtick   = TriggerMask(rawValue: 1 << 1)
        static let bang       = TriggerMask(rawValue: 1 << 2)
        static let bracket    = TriggerMask(rawValue: 1 << 3)
        static let lessThan   = TriggerMask(rawValue: 1 << 4)
        static let dollar     = TriggerMask(rawValue: 1 << 5)
        static let star       = TriggerMask(rawValue: 1 << 6)
        static let underscore = TriggerMask(rawValue: 1 << 7)
        static let tilde      = TriggerMask(rawValue: 1 << 8)
        static let equals     = TriggerMask(rawValue: 1 << 9)
    }

    private static func syntaxTriggerMask(in content: String) -> TriggerMask {
        var mask: TriggerMask = []
        for byte in content.utf8 {
            switch byte {
            case 92: mask.insert(.backslash)
            case 96: mask.insert(.backtick)
            case 33: mask.insert(.bang)
            case 91: mask.insert(.bracket)
            case 60: mask.insert(.lessThan)
            case 36: mask.insert(.dollar)
            case 42: mask.insert(.star)
            case 95: mask.insert(.underscore)
            case 126: mask.insert(.tilde)
            case 61: mask.insert(.equals)
            default: break
            }
        }
        return mask
    }

    static func parse(
        in content: String,
        lineOrigin: Int,
        prefixLength: Int,
        referenceDefinitions: [String: String] = [:]
    ) -> [LeafspanLiveMarkdownInlineSpan] {
        let mask = syntaxTriggerMask(in: content)
        guard !mask.isEmpty else { return [] }
        let ns = content as NSString
        guard ns.length > prefixLength else { return [] }
        let searchRange = NSRange(location: prefixLength, length: ns.length - prefixLength)
        let escaped = mask.contains(.backslash) ? escapedUTF16Indices(in: ns, startOffset: prefixLength) : IndexSet()
        var occupied = IndexSet()
        var codeRanges = IndexSet()
        var protectedRanges: [NSRange] = []
        var codeSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var embedAndImageSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var linkSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var mathSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var emphasisSpans: [LeafspanLiveMarkdownInlineSpan] = []
        if mask.contains(.backtick) {
            collectInlineCodeSpans(in: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &codeSpans)
            codeRanges = occupied
        }
        if mask.contains(.bang) && mask.contains(.bracket) {
            collectLeafnoteEmbeds(in: ns, searchRange: searchRange, lineOrigin: lineOrigin, codeRanges: codeRanges, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &embedAndImageSpans)
            collectMarkdownLinksOrImages(in: ns, searchRange: searchRange, lineOrigin: lineOrigin, isImage: true, codeRanges: codeRanges, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &embedAndImageSpans)
        }
        if mask.contains(.bracket) || mask.contains(.lessThan) {
            collectInlineLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, mask: mask, codeRanges: codeRanges, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &linkSpans)
        }
        if mask.contains(.bracket) {
            collectFootnoteReferences(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &linkSpans)
        }
        if mask.contains(.dollar) {
            collectInlineMath(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, protectedRanges: protectedRanges, into: &mathSpans)
        }
        if !mask.intersection([.star, .underscore, .tilde, .equals]).isEmpty {
            collectInlineEmphasis(in: content, searchRange: searchRange, lineOrigin: lineOrigin, length: ns.length, mask: mask, escaped: escaped, occupied: &occupied, protectedRanges: protectedRanges, into: &emphasisSpans)
        }
        return emphasisSpans + linkSpans + embedAndImageSpans + mathSpans + codeSpans
    }

    private static func escapedUTF16Indices(in ns: NSString, startOffset: Int) -> IndexSet {
        var escaped = IndexSet()
        var i = startOffset
        while i + 1 < ns.length {
            if ns.character(at: i) == 92 {
                escaped.insert(i + 1)
                i += 2
            } else {
                i += 1
            }
        }
        return escaped
    }

    private static func collectInlineCodeSpans(
        in ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        escaped: IndexSet,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        var idx = searchRange.location
        let end = NSMaxRange(searchRange)
        while idx < end {
            guard ns.character(at: idx) == 96, !escaped.contains(idx) else { idx += 1; continue }
            var openLen = 0
            while idx + openLen < end && ns.character(at: idx + openLen) == 96 { openLen += 1 }
            guard let closeStart = findClosingBacktickRun(in: ns, from: idx + openLen, end: end, length: openLen),
                  closeStart > idx + openLen else {
                idx += openLen
                continue
            }
            let full = NSRange(location: idx, length: (closeStart + openLen) - idx)
            let inner = NSRange(location: idx + openLen, length: closeStart - (idx + openLen))
            if canClaim(full, length: ns.length, occupied: occupied) {
                claim(full, in: &occupied)
                spans.append(.inlineCode(
                    contentRange: shift(inner, by: lineOrigin),
                    leadingSyntax: shift(NSRange(location: idx, length: openLen), by: lineOrigin),
                    trailingSyntax: shift(NSRange(location: closeStart, length: openLen), by: lineOrigin)
                ))
            }
            idx = closeStart + openLen
        }
    }

    private static func findClosingBacktickRun(in ns: NSString, from start: Int, end: Int, length openLen: Int) -> Int? {
        var scan = start
        while scan < end {
            guard ns.character(at: scan) == 96 else { scan += 1; continue }
            var runLen = 0
            while scan + runLen < end && ns.character(at: scan + runLen) == 96 { runLen += 1 }
            if runLen == openLen { return scan }
            scan += runLen
        }
        return nil
    }

    private static func collectLeafnoteEmbeds(
        in ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        codeRanges: IndexSet,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: inout [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        let end = NSMaxRange(searchRange)
        var idx = searchRange.location
        while idx + 2 < end {
            guard ns.character(at: idx) == 33,
                  ns.character(at: idx + 1) == 91,
                  ns.character(at: idx + 2) == 91,
                  !escaped.contains(idx),
                  !escaped.contains(idx + 1),
                  !escaped.contains(idx + 2),
                  !occupied.contains(idx) else {
                idx += 1
                continue
            }
            guard let parsed = scanLeafnoteEmbed(in: ns, from: idx, end: end, codeRanges: codeRanges, escaped: escaped),
                  canClaim(parsed.full, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(parsed.full, protected: protectedRanges) else {
                idx += 1
                continue
            }
            claim(parsed.full, in: &occupied)
            protectedRanges.append(parsed.full)
            let trailStart = NSMaxRange(parsed.visibleRange)
            spans.append(.image(
                altRange: shift(parsed.visibleRange, by: lineOrigin),
                path: parsed.fullPath,
                leadingSyntax: shift(NSRange(location: parsed.full.location, length: parsed.visibleRange.location - parsed.full.location), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: trailStart, length: NSMaxRange(parsed.full) - trailStart), by: lineOrigin)
            ))
            idx = NSMaxRange(parsed.full)
        }
    }

    private static func scanLeafnoteEmbed(
        in ns: NSString,
        from start: Int,
        end: Int,
        codeRanges: IndexSet,
        escaped: IndexSet
    ) -> (full: NSRange, visibleRange: NSRange, fullPath: String)? {
        var cursor = start + 3
        var innerBracketDepth = 0
        var pipeIndex: Int?
        var closeIndex: Int?

        while cursor < end {
            if codeRanges.contains(cursor) || escaped.contains(cursor) {
                cursor += 1
                continue
            }
            let ch = ns.character(at: cursor)
            if ch == 92 {
                cursor += 1
                continue
            }
            if ch == 91 {
                if cursor + 1 < end && ns.character(at: cursor + 1) == 91 {
                    return nil
                }
                innerBracketDepth += 1
            } else if ch == 93 {
                if innerBracketDepth > 0 {
                    innerBracketDepth -= 1
                } else if cursor + 1 < end && ns.character(at: cursor + 1) == 93 && !escaped.contains(cursor + 1) {
                    closeIndex = cursor
                    break
                }
            } else if ch == 124 && innerBracketDepth == 0 && pipeIndex == nil {
                pipeIndex = cursor
            }
            cursor += 1
        }

        guard let closeIndex else { return nil }
        let targetEnd = pipeIndex ?? closeIndex
        let targetRange = trimmedHorizontalRange(in: ns, from: start + 3, to: targetEnd)
        guard targetRange.length > 0 else { return nil }
        let (pathRange, fragmentRange) = splitLeafnotePathAndFragment(in: ns, range: targetRange)
        guard pathRange.length > 0 else { return nil }
        let rawPath = ns.substring(with: pathRange)
        guard rawPath.lowercased().hasSuffix(".leafnote") else { return nil }
        let fragment = fragmentRange.flatMap { $0.length > 0 ? ns.substring(with: $0) : nil }
        let fullPath = fragment.map { "\(rawPath)#\($0)" } ?? rawPath
        let captionRange = pipeIndex.map { trimmedHorizontalRange(in: ns, from: $0 + 1, to: closeIndex) }
        let visibleRange = (captionRange?.length ?? 0) > 0 ? captionRange! : pathRange
        return (NSRange(location: start, length: (closeIndex + 2) - start), visibleRange, fullPath)
    }

    private static func trimmedHorizontalRange(in ns: NSString, from start: Int, to end: Int) -> NSRange {
        var lo = start
        var hi = end
        while lo < hi && (ns.character(at: lo) == 32 || ns.character(at: lo) == 9) { lo += 1 }
        while hi > lo && (ns.character(at: hi - 1) == 32 || ns.character(at: hi - 1) == 9) { hi -= 1 }
        return NSRange(location: lo, length: hi - lo)
    }

    static func splitPathAndFragment(_ rawPath: String) -> (String, String?) {
        guard !rawPath.lowercased().hasSuffix(".leafnote"),
              let hashIdx = rawPath.lastIndex(of: "#") else {
            return (rawPath, nil)
        }
        let base = String(rawPath[..<hashIdx])
        let fragment = String(rawPath[rawPath.index(after: hashIdx)...])
        return (base, fragment.isEmpty ? nil : fragment)
    }

    private static func splitLeafnotePathAndFragment(in ns: NSString, range: NSRange) -> (NSRange, NSRange?) {
        let raw = ns.substring(with: range)
        if raw.lowercased().hasSuffix(".leafnote") {
            return (range, nil)
        }
        var cursor = NSMaxRange(range)
        while cursor > range.location {
            cursor -= 1
            if ns.character(at: cursor) == 35 {
                let pathRange = trimmedHorizontalRange(in: ns, from: range.location, to: cursor)
                let fragmentRange = trimmedHorizontalRange(in: ns, from: cursor + 1, to: NSMaxRange(range))
                return (pathRange, fragmentRange.length > 0 ? fragmentRange : nil)
            }
        }
        return (range, nil)
    }

    private static func collectMarkdownLinksOrImages(
        in ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        isImage: Bool,
        codeRanges: IndexSet,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: inout [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        let end = NSMaxRange(searchRange)
        var idx = searchRange.location
        while idx < end {
            guard let labelStart = openerLabelStart(
                in: ns, at: idx, minLoc: searchRange.location, end: end,
                isImage: isImage, escaped: escaped, occupied: occupied
            ),
            let closeBracket = findClosingBracket(
                in: ns, from: labelStart, end: end, codeRanges: codeRanges, escaped: escaped
            ),
            (isImage || closeBracket > labelStart),
            closeBracket + 1 < end,
            ns.character(at: closeBracket + 1) == 40,
            !occupied.contains(closeBracket + 1),
            let destination = parseLinkDestination(in: ns, from: closeBracket + 2, end: end, escaped: escaped) else {
                idx += 1
                continue
            }

            let full = NSRange(location: idx, length: (destination.closeParen + 1) - idx)
            let labelRange = NSRange(location: labelStart, length: closeBracket - labelStart)
            let leadRange = NSRange(location: idx, length: labelStart - idx)
            let trailRange = NSRange(location: closeBracket, length: (destination.closeParen + 1) - closeBracket)
            guard canClaim(leadRange, length: ns.length, occupied: occupied),
                  canClaim(trailRange, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges) else {
                idx += 1
                continue
            }
            claim(leadRange, in: &occupied)
            claim(trailRange, in: &occupied)
            protectedRanges.append(full)
            if isImage {
                spans.append(.image(
                    altRange: shift(labelRange, by: lineOrigin),
                    path: destination.url,
                    leadingSyntax: shift(leadRange, by: lineOrigin),
                    trailingSyntax: shift(trailRange, by: lineOrigin)
                ))
            } else {
                spans.append(.link(
                    labelRange: shift(labelRange, by: lineOrigin),
                    urlString: destination.url,
                    leadingSyntax: shift(leadRange, by: lineOrigin),
                    trailingSyntax: shift(trailRange, by: lineOrigin)
                ))
            }
            idx = destination.closeParen + 1
        }
    }

    private static func openerLabelStart(
        in ns: NSString,
        at idx: Int,
        minLoc: Int,
        end: Int,
        isImage: Bool,
        escaped: IndexSet,
        occupied: IndexSet
    ) -> Int? {
        if isImage {
            guard ns.character(at: idx) == 33, !escaped.contains(idx), !occupied.contains(idx),
                  idx + 1 < end, ns.character(at: idx + 1) == 91, !occupied.contains(idx + 1) else {
                return nil
            }
            return idx + 2
        }
        guard ns.character(at: idx) == 91, !escaped.contains(idx), !occupied.contains(idx) else {
            return nil
        }
        if idx > minLoc && ns.character(at: idx - 1) == 33 && !escaped.contains(idx - 1) {
            return nil
        }
        if idx + 1 < end && ns.character(at: idx + 1) == 91 {
            return nil
        }
        return idx + 1
    }

    private static func findClosingBracket(
        in ns: NSString,
        from start: Int,
        end: Int,
        codeRanges: IndexSet,
        escaped: IndexSet
    ) -> Int? {
        var cursor = start
        var depth = 1
        while cursor < end {
            if codeRanges.contains(cursor) {
                cursor += 1
                continue
            }
            if escaped.contains(cursor) {
                cursor += 1
                continue
            }
            let ch = ns.character(at: cursor)
            if ch == 91 {
                depth += 1
            } else if ch == 93 {
                depth -= 1
                if depth == 0 { return cursor }
            }
            cursor += 1
        }
        return nil
    }

    private static func parseLinkDestination(
        in ns: NSString,
        from start: Int,
        end: Int,
        escaped: IndexSet
    ) -> (url: String, closeParen: Int)? {
        var cursor = skipHorizontalSpace(in: ns, from: start, end: end)
        guard cursor < end else { return nil }

        let url: String
        if ns.character(at: cursor) == 60 { // `<...>`
            cursor += 1
            let destStart = cursor
            var foundClose = false
            while cursor < end {
                if escaped.contains(cursor) { cursor += 1; continue }
                let ch = ns.character(at: cursor)
                if ch == 62 { foundClose = true; break }
                if ch == 60 || ch == 10 || ch == 13 { return nil }
                cursor += 1
            }
            guard foundClose else { return nil }
            url = ns.substring(with: NSRange(location: destStart, length: cursor - destStart))
            cursor += 1
        } else {
            let destStart = cursor
            var parenDepth = 0
            while cursor < end {
                if escaped.contains(cursor) { cursor += 1; continue }
                let ch = ns.character(at: cursor)
                if ch == 92 { cursor += 1; continue }
                if ch == 40 {
                    parenDepth += 1
                } else if ch == 41 {
                    if parenDepth == 0 { break }
                    parenDepth -= 1
                } else if ch == 32 || ch == 9 || ch == 10 || ch == 13 {
                    break
                }
                cursor += 1
            }
            guard parenDepth == 0, cursor > destStart else { return nil }
            url = ns.substring(with: NSRange(location: destStart, length: cursor - destStart))
        }

        guard !url.isEmpty else { return nil }
        let afterDest = skipHorizontalSpace(in: ns, from: cursor, end: end)
        guard afterDest < end else { return nil }
        if ns.character(at: afterDest) == 41 {
            return (url, afterDest)
        }
        guard afterDest > cursor,
              let afterTitle = skipOptionalLinkTitle(in: ns, from: afterDest, end: end, escaped: escaped) else {
            return nil
        }
        let closePos = skipHorizontalSpace(in: ns, from: afterTitle, end: end)
        guard closePos < end, ns.character(at: closePos) == 41 else { return nil }
        return (url, closePos)
    }

    private static func skipHorizontalSpace(in ns: NSString, from start: Int, end: Int) -> Int {
        var cursor = start
        while cursor < end {
            let ch = ns.character(at: cursor)
            if ch == 32 || ch == 9 { cursor += 1 } else { break }
        }
        return cursor
    }

    private static func skipOptionalLinkTitle(
        in ns: NSString,
        from start: Int,
        end: Int,
        escaped: IndexSet
    ) -> Int? {
        guard start < end else { return nil }
        let opener = ns.character(at: start)
        let closer: unichar
        switch opener {
        case 34: closer = 34 // "..."
        case 39: closer = 39 // '...'
        case 40: closer = 41 // (...)
        default: return nil
        }
        var cursor = start + 1
        while cursor < end {
            if escaped.contains(cursor) { cursor += 1; continue }
            let ch = ns.character(at: cursor)
            if ch == 10 || ch == 13 { return nil }
            if ch == closer { return cursor + 1 }
            if opener == 40 && ch == 40 { return nil }
            cursor += 1
        }
        return nil
    }

    private static func collectInlineLinks(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        referenceDefinitions: [String: String],
        mask: TriggerMask,
        codeRanges: IndexSet,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: inout [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        if mask.contains(.bracket) {
            collectMarkdownLinksOrImages(in: ns, searchRange: searchRange, lineOrigin: lineOrigin, isImage: false, codeRanges: codeRanges, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &spans)
            if !referenceDefinitions.isEmpty {
                collectReferenceLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &spans)
                collectShortcutReferenceLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &spans)
            }
        }
        if mask.contains(.lessThan) {
            collectAutolinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &spans)
        }
        if mask.contains(.bracket) {
            collectWikiLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, protectedRanges: &protectedRanges, into: &spans)
        }
    }

    private static func collectReferenceLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        referenceDefinitions: [String: String], escaped: IndexSet, occupied: inout IndexSet, protectedRanges: inout [NSRange], into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let refLinkRegex = Self.markdownReferenceLinkRegex else { return }
        for m in refLinkRegex.matches(in: content, range: searchRange) {
            let full = m.range, label = m.range(at: 1), refRange = m.range(at: 2)
            let lead = NSRange(location: full.location, length: 1)
            let trail = NSRange(location: NSMaxRange(label), length: NSMaxRange(full) - NSMaxRange(label))
            guard !escaped.contains(full.location),
                  !escaped.contains(NSMaxRange(label)),
                  !escaped.contains(refRange.location - 1),
                  !escaped.contains(NSMaxRange(full) - 1),
                  canClaim(lead, length: ns.length, occupied: occupied),
                  canClaim(trail, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges),
                  label.length > 0 else { continue }
            let rawKey = refRange.length > 0 ? ns.substring(with: refRange) : ns.substring(with: label)
            guard let resolvedURL = referenceDefinitions[rawKey.trimmingCharacters(in: .whitespaces).lowercased()] else { continue }
            claim(lead, in: &occupied)
            claim(trail, in: &occupied)
            protectedRanges.append(full)
            spans.append(.link(
                labelRange: shift(label, by: lineOrigin),
                urlString: resolvedURL,
                leadingSyntax: shift(lead, by: lineOrigin),
                trailingSyntax: shift(trail, by: lineOrigin)
            ))
        }
    }

    private static func collectShortcutReferenceLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        referenceDefinitions: [String: String], escaped: IndexSet, occupied: inout IndexSet, protectedRanges: inout [NSRange], into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let shortcutRegex = Self.markdownShortcutRefLinkRegex else { return }
        for m in shortcutRegex.matches(in: content, range: searchRange) {
            let full = m.range, label = m.range(at: 1)
            let lead = NSRange(location: full.location, length: 1)
            let trail = NSRange(location: NSMaxRange(label), length: 1)
            guard !escaped.contains(full.location),
                  !escaped.contains(NSMaxRange(label)),
                  canClaim(lead, length: ns.length, occupied: occupied),
                  canClaim(trail, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges),
                  label.length > 0 else { continue }
            guard let resolvedURL = referenceDefinitions[ns.substring(with: label).trimmingCharacters(in: .whitespaces).lowercased()] else { continue }
            claim(lead, in: &occupied)
            claim(trail, in: &occupied)
            protectedRanges.append(full)
            spans.append(.link(
                labelRange: shift(label, by: lineOrigin),
                urlString: resolvedURL,
                leadingSyntax: shift(lead, by: lineOrigin),
                trailingSyntax: shift(trail, by: lineOrigin)
            ))
        }
    }

    private static func collectAutolinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        escaped: IndexSet, occupied: inout IndexSet, protectedRanges: inout [NSRange], into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let autolinkRegex = Self.autolinkRegex else { return }
        for m in autolinkRegex.matches(in: content, range: searchRange) {
            let full = m.range, urlRange = m.range(at: 1)
            guard !escaped.contains(full.location),
                  !escaped.contains(NSMaxRange(full) - 1),
                  canClaim(full, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges),
                  urlRange.length > 0 else { continue }
            claim(full, in: &occupied)
            protectedRanges.append(full)
            spans.append(.link(
                labelRange: shift(urlRange, by: lineOrigin),
                urlString: ns.substring(with: urlRange),
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(full) - 1, length: 1), by: lineOrigin)
            ))
        }
    }

    private static func collectWikiLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        escaped: IndexSet, occupied: inout IndexSet, protectedRanges: inout [NSRange], into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let wikiRegex = Self.wikiLinkRegex else { return }
        for m in wikiRegex.matches(in: content, range: searchRange) {
            let full = m.range, targetRange = m.range(at: 1), aliasRange = m.range(at: 2)
            let isPrecededByBang = full.location > 0 && ns.character(at: full.location - 1) == 33 && !escaped.contains(full.location - 1)
            let hasEscapedPipe = aliasRange.location != NSNotFound && escaped.contains(NSMaxRange(targetRange))
            guard !isPrecededByBang,
                  !escaped.contains(full.location),
                  !escaped.contains(full.location + 1),
                  !escaped.contains(NSMaxRange(full) - 2),
                  !escaped.contains(NSMaxRange(full) - 1),
                  !hasEscapedPipe,
                  canClaim(full, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges),
                  targetRange.length > 0 else { continue }
            claim(full, in: &occupied)
            protectedRanges.append(full)
            let visibleRange = aliasRange.location != NSNotFound && aliasRange.length > 0 ? aliasRange : targetRange
            spans.append(.wikiLink(
                labelRange: shift(visibleRange, by: lineOrigin),
                target: ns.substring(with: targetRange),
                leadingSyntax: shift(NSRange(location: full.location, length: visibleRange.location - full.location), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(visibleRange), length: NSMaxRange(full) - NSMaxRange(visibleRange)), by: lineOrigin)
            ))
        }
    }

    private static func collectFootnoteReferences(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: inout [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let fnRegex = Self.footnoteRefRegex else { return }
        for m in fnRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let label = m.range(at: 1)
            guard !escaped.contains(full.location),
                  !escaped.contains(full.location + 1),
                  !escaped.contains(NSMaxRange(full) - 1),
                  canClaim(full, length: ns.length, occupied: occupied),
                  !intersectsProtectedRange(full, protected: protectedRanges),
                  label.length > 0 else { continue }
            claim(full, in: &occupied)
            protectedRanges.append(full)
            spans.append(.footnoteReference(
                labelRange: shift(label, by: lineOrigin),
                leadingSyntax: shift(NSRange(location: full.location, length: 2), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(full) - 1, length: 1), by: lineOrigin)
            ))
        }
    }

    private static func collectInlineMath(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let mathRegex = Self.inlineMathRegex else { return }
        for m in mathRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let inner = m.range(at: 1)
            guard !escaped.contains(full.location),
                  !escaped.contains(NSMaxRange(full) - 1),
                  canClaim(full, length: ns.length, occupied: occupied),
                  !straddlesProtectedRange(full, protected: protectedRanges),
                  inner.length > 0 else { continue }
            claim(full, in: &occupied)
            spans.append(.inlineMath(
                contentRange: shift(inner, by: lineOrigin),
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(full) - 1, length: 1), by: lineOrigin)
            ))
        }
    }

    private static func collectInlineEmphasis(
        in content: String,
        searchRange: NSRange,
        lineOrigin: Int,
        length: Int,
        mask: TriggerMask,
        escaped: IndexSet,
        occupied: inout IndexSet,
        protectedRanges: [NSRange],
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        let rules: [(Bool, NSRegularExpression?, Int, (NSRange, NSRange, NSRange) -> LeafspanLiveMarkdownInlineSpan)] = [
            (mask.contains(.star) || mask.contains(.underscore), Self.boldItalicRegex, 2, { .boldItalic(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.star), Self.boldRegex, 1, { .bold(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.underscore), Self.underscoreBoldRegex, 1, { .bold(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.tilde), Self.strikeRegex, 1, { .strikethrough(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.equals), Self.highlightRegex, 1, { .highlight(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.star), Self.italicRegex, 1, { .italic(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (mask.contains(.underscore), Self.underscoreItalicRegex, 1, { .italic(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) })
        ]
        for (enabled, regex, group, builder) in rules where enabled {
            guard let regex else { continue }
            for m in regex.matches(in: content, range: searchRange) {
                let full = m.range
                let inner = m.range(at: group)
                guard inner.length > 0 else { continue }
                let markerLen = (full.length - inner.length) / 2
                let rawLead = NSRange(location: full.location, length: markerLen)
                let rawTrail = NSRange(location: NSMaxRange(full) - markerLen, length: markerLen)
                guard !escaped.contains(rawLead.location),
                      !escaped.contains(rawTrail.location),
                      !straddlesProtectedRange(full, protected: protectedRanges),
                      canClaim(rawLead, length: length, occupied: occupied),
                      canClaim(rawTrail, length: length, occupied: occupied) else { continue }
                claim(rawLead, in: &occupied)
                claim(rawTrail, in: &occupied)
                let lead = shift(rawLead, by: lineOrigin)
                let trail = shift(rawTrail, by: lineOrigin)
                spans.append(builder(shift(inner, by: lineOrigin), lead, trail))
            }
        }
    }

    private static func intersectsProtectedRange(_ range: NSRange, protected: [NSRange]) -> Bool {
        protected.contains { NSIntersectionRange(range, $0).length > 0 }
    }

    private static func straddlesProtectedRange(_ range: NSRange, protected: [NSRange]) -> Bool {
        for item in protected {
            if NSIntersectionRange(range, item).length > 0 {
                let union = NSUnionRange(range, item)
                if union != item && union != range {
                    return true
                }
            }
        }
        return false
    }

    private static func canClaim(_ range: NSRange, length: Int, occupied: IndexSet) -> Bool {
        range.location >= 0 && range.length > 0 && NSMaxRange(range) <= length && !occupied.intersects(integersIn: range.location..<NSMaxRange(range))
    }

    private static func claim(_ range: NSRange, in occupied: inout IndexSet) {
        occupied.insert(integersIn: range.location..<NSMaxRange(range))
    }

    private static func shift(_ range: NSRange, by origin: Int) -> NSRange {
        NSRange(location: origin + range.location, length: range.length)
    }
}
