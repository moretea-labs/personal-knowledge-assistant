import Foundation

/// Inline Markdown span parser for `LeafspanLiveMarkdownEngine`.
/// Handles inline code (single & multi-backtick), embeds/images, inline/reference/autolinks,
/// wiki-links, inline math, backslash escapes, and nested emphasis spans.
enum LiveMarkdownInlineParser {
    private static let inlineMathRegex = try? NSRegularExpression(pattern: #"(?<!\\)(?<!\$)\$(?!\$)(?=\S)([^$\n]+?)(?<=\S)(?<!\\)\$(?!\$)(?!\d)"#)
    private static let leafnoteEmbedRegex = try? NSRegularExpression(pattern: #"!\[\[([^\]\n|#]+?\.leafnote)(?:#([^\]\n|]+))?(?:\|([^\]\n]+))?\]\]"#, options: [.caseInsensitive])
    private static let markdownImageRegex = try? NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\(([^)\n]+)\)"#)
    private static let markdownLinkRegex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\]\(([^)\n]+)\)"#)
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
        var codeAndEmbedSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var linkSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var mathSpans: [LeafspanLiveMarkdownInlineSpan] = []
        var emphasisSpans: [LeafspanLiveMarkdownInlineSpan] = []
        if mask.contains(.backtick) || mask.contains(.bang) {
            collectInlineCodeAndEmbeds(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, mask: mask, escaped: escaped, occupied: &occupied, into: &codeAndEmbedSpans)
        }
        if mask.contains(.bracket) {
            collectFootnoteReferences(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &linkSpans)
        }
        if mask.contains(.bracket) || mask.contains(.lessThan) {
            collectInlineLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, mask: mask, escaped: escaped, occupied: &occupied, into: &linkSpans)
        }
        if mask.contains(.dollar) {
            collectInlineMath(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &mathSpans)
        }
        if !mask.intersection([.star, .underscore, .tilde, .equals]).isEmpty {
            collectInlineEmphasis(in: content, searchRange: searchRange, lineOrigin: lineOrigin, length: ns.length, mask: mask, escaped: escaped, occupied: &occupied, into: &emphasisSpans)
        }
        return emphasisSpans + linkSpans + mathSpans + codeAndEmbedSpans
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

    private static func collectInlineCodeAndEmbeds(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        mask: TriggerMask,
        escaped: IndexSet,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        if mask.contains(.backtick) {
            collectInlineCodeSpans(in: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
        }
        if mask.contains(.bang) && mask.contains(.bracket) {
            collectLeafnoteEmbeds(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
            collectMarkdownImages(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
        }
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
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        escaped: IndexSet,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let embedRegex = Self.leafnoteEmbedRegex else { return }
        for m in embedRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let pathRange = m.range(at: 1)
            let fragmentRange = m.range(at: 2)
            let captionRange = m.range(at: 3)
            guard !escaped.contains(full.location),
                  canClaim(full, length: ns.length, occupied: occupied),
                  pathRange.length > 0 else { continue }
            claim(full, in: &occupied)
            let rawPath = ns.substring(with: pathRange).trimmingCharacters(in: .whitespaces)
            let fragment = (fragmentRange.location != NSNotFound && fragmentRange.length > 0)
                ? ns.substring(with: fragmentRange).trimmingCharacters(in: .whitespaces)
                : nil
            let fullPath = fragment.map { "\(rawPath)#\($0)" } ?? rawPath
            let visibleRange = (captionRange.location != NSNotFound && captionRange.length > 0) ? captionRange : pathRange
            let trailStart = NSMaxRange(visibleRange)
            spans.append(.image(
                altRange: shift(visibleRange, by: lineOrigin),
                path: fullPath,
                leadingSyntax: shift(NSRange(location: full.location, length: visibleRange.location - full.location), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: trailStart, length: NSMaxRange(full) - trailStart), by: lineOrigin)
            ))
        }
    }

    private static func collectMarkdownImages(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        escaped: IndexSet,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let imageRegex = Self.markdownImageRegex else { return }
        for m in imageRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let alt = m.range(at: 1)
            let pathRange = m.range(at: 2)
            guard !escaped.contains(full.location),
                  canClaim(full, length: ns.length, occupied: occupied),
                  pathRange.length > 0 else { continue }
            claim(full, in: &occupied)
            let trailStart = NSMaxRange(alt)
            spans.append(.image(
                altRange: shift(alt, by: lineOrigin),
                path: ns.substring(with: pathRange).trimmingCharacters(in: .whitespaces),
                leadingSyntax: shift(NSRange(location: full.location, length: alt.location - full.location), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: trailStart, length: NSMaxRange(full) - trailStart), by: lineOrigin)
            ))
        }
    }

    private static func collectInlineLinks(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        referenceDefinitions: [String: String],
        mask: TriggerMask,
        escaped: IndexSet,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        if mask.contains(.bracket) {
            collectMarkdownLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
            if !referenceDefinitions.isEmpty {
                collectReferenceLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, escaped: escaped, occupied: &occupied, into: &spans)
                collectShortcutReferenceLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, referenceDefinitions: referenceDefinitions, escaped: escaped, occupied: &occupied, into: &spans)
            }
        }
        if mask.contains(.lessThan) {
            collectAutolinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
        }
        if mask.contains(.bracket) {
            collectWikiLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, escaped: escaped, occupied: &occupied, into: &spans)
        }
    }

    private static func collectMarkdownLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        escaped: IndexSet, occupied: inout IndexSet, into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let linkRegex = Self.markdownLinkRegex else { return }
        for m in linkRegex.matches(in: content, range: searchRange) {
            let full = m.range, label = m.range(at: 1), urlRange = m.range(at: 2)
            guard !escaped.contains(full.location), canClaim(full, length: ns.length, occupied: occupied), label.length > 0, urlRange.length > 0 else { continue }
            claim(full, in: &occupied)
            spans.append(.link(
                labelRange: shift(label, by: lineOrigin),
                urlString: ns.substring(with: urlRange),
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(label), length: NSMaxRange(full) - NSMaxRange(label)), by: lineOrigin)
            ))
        }
    }

    private static func collectReferenceLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        referenceDefinitions: [String: String], escaped: IndexSet, occupied: inout IndexSet, into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let refLinkRegex = Self.markdownReferenceLinkRegex else { return }
        for m in refLinkRegex.matches(in: content, range: searchRange) {
            let full = m.range, label = m.range(at: 1), refRange = m.range(at: 2)
            guard !escaped.contains(full.location), canClaim(full, length: ns.length, occupied: occupied), label.length > 0 else { continue }
            let rawKey = refRange.length > 0 ? ns.substring(with: refRange) : ns.substring(with: label)
            guard let resolvedURL = referenceDefinitions[rawKey.trimmingCharacters(in: .whitespaces).lowercased()] else { continue }
            claim(full, in: &occupied)
            spans.append(.link(
                labelRange: shift(label, by: lineOrigin),
                urlString: resolvedURL,
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(label), length: NSMaxRange(full) - NSMaxRange(label)), by: lineOrigin)
            ))
        }
    }

    private static func collectShortcutReferenceLinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        referenceDefinitions: [String: String], escaped: IndexSet, occupied: inout IndexSet, into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let shortcutRegex = Self.markdownShortcutRefLinkRegex else { return }
        for m in shortcutRegex.matches(in: content, range: searchRange) {
            let full = m.range, label = m.range(at: 1)
            guard !escaped.contains(full.location), canClaim(full, length: ns.length, occupied: occupied), label.length > 0 else { continue }
            guard let resolvedURL = referenceDefinitions[ns.substring(with: label).trimmingCharacters(in: .whitespaces).lowercased()] else { continue }
            claim(full, in: &occupied)
            spans.append(.link(
                labelRange: shift(label, by: lineOrigin),
                urlString: resolvedURL,
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(label), length: 1), by: lineOrigin)
            ))
        }
    }

    private static func collectAutolinks(
        in content: String, ns: NSString, searchRange: NSRange, lineOrigin: Int,
        escaped: IndexSet, occupied: inout IndexSet, into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let autolinkRegex = Self.autolinkRegex else { return }
        for m in autolinkRegex.matches(in: content, range: searchRange) {
            let full = m.range, urlRange = m.range(at: 1)
            guard !escaped.contains(full.location), canClaim(full, length: ns.length, occupied: occupied), urlRange.length > 0 else { continue }
            claim(full, in: &occupied)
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
        escaped: IndexSet, occupied: inout IndexSet, into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let wikiRegex = Self.wikiLinkRegex else { return }
        for m in wikiRegex.matches(in: content, range: searchRange) {
            let full = m.range, targetRange = m.range(at: 1), aliasRange = m.range(at: 2)
            guard !escaped.contains(full.location), canClaim(full, length: ns.length, occupied: occupied), targetRange.length > 0 else { continue }
            claim(full, in: &occupied)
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
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let fnRegex = Self.footnoteRefRegex else { return }
        for m in fnRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let label = m.range(at: 1)
            guard !escaped.contains(full.location),
                  canClaim(full, length: ns.length, occupied: occupied),
                  label.length > 0 else { continue }
            claim(full, in: &occupied)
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
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let mathRegex = Self.inlineMathRegex else { return }
        for m in mathRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let inner = m.range(at: 1)
            guard !escaped.contains(full.location),
                  canClaim(full, length: ns.length, occupied: occupied),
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
