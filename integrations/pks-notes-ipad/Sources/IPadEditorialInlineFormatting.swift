import Foundation
import LeafspanShared
import SwiftUI
import UIKit

enum IPadEditorialInlineFormatter {
    private static let inlineSyntaxChars = CharacterSet(charactersIn: "*_`[~\\<")

    static func resolvedInlineCodeFont(
        codeFontName: String?,
        size: CGFloat,
        weight: Font.Weight = .regular
    ) -> Font {
        if let codeFontName, !codeFontName.isEmpty {
            return .custom(codeFontName, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    static func buildInlineAttributed(
        _ source: String,
        accentColor: Color? = nil,
        linkColor: Color = Color(uiColor: .link),
        linkUnderlinePolicy: IPadLinkUnderlinePolicy = .subtle,
        inlineCodeColor: Color? = nil,
        codeBackgroundColor: Color? = nil,
        codeFontName: String? = nil,
        codeFontSize: CGFloat? = nil,
        isHeading: Bool = false
    ) -> AttributedString {
        var base: AttributedString
        if let cached = IPadRenderMemoCache.inline(for: source) {
            base = cached
        } else if source.rangeOfCharacter(from: inlineSyntaxChars) == nil {
            let plain = AttributedString(source)
            IPadRenderMemoCache.storeInline(plain, for: source)
            return plain
        } else {
            let expanded = expandWikiLinks(in: source)
            let normalized = LeafspanMarkdownLinkNormalizer.normalizeLinkDestinations(in: expanded)
            let built = (try? AttributedString(
                markdown: normalized,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )) ?? AttributedString(source)
            IPadRenderMemoCache.storeInline(built, for: source)
            base = built
        }
        if inlineCodeColor != nil || codeBackgroundColor != nil || codeFontName != nil || codeFontSize != nil {
            applyInlineCodeStyles(
                to: &base,
                inlineCodeColor: inlineCodeColor,
                codeBackgroundColor: codeBackgroundColor,
                codeFontName: codeFontName,
                codeFontSize: codeFontSize,
                isHeading: isHeading
            )
        }
        if let accentColor {
            applyLinkStyles(
                to: &base,
                accentColor: accentColor,
                linkColor: linkColor,
                linkUnderlinePolicy: linkUnderlinePolicy
            )
        }
        return base
    }

    static func applyInlineCodeStyles(
        to attributed: inout AttributedString,
        inlineCodeColor: Color?,
        codeBackgroundColor: Color?,
        codeFontName: String? = nil,
        codeFontSize: CGFloat? = nil,
        isHeading: Bool = false
    ) {
        let codeRuns = attributed.runs.compactMap { run -> (Range<AttributedString.Index>, Bool)? in
            guard run.inlinePresentationIntent?.contains(.code) == true else { return nil }
            return (run.range, run.link != nil)
        }
        let resolvedFontSize = codeFontSize ?? (codeFontName != nil ? 15 : nil)
        for (range, hasLink) in codeRuns {
            if let resolvedFontSize {
                attributed[range].font = resolvedInlineCodeFont(
                    codeFontName: codeFontName,
                    size: resolvedFontSize,
                    weight: isHeading ? .semibold : .regular
                )
            }
            if !hasLink, let inlineCodeColor {
                attributed[range].foregroundColor = inlineCodeColor
            }
            if let codeBackgroundColor {
                attributed[range].backgroundColor = codeBackgroundColor
            }
        }
    }

    static func applyLinkStyles(
        to attributed: inout AttributedString,
        accentColor: Color,
        linkColor: Color = Color(uiColor: .link),
        linkUnderlinePolicy: IPadLinkUnderlinePolicy = .subtle
    ) {
        for run in attributed.runs {
            guard let linkURL = run.link else { continue }
            let range = run.range
            switch LeafspanLinkKind.classify(url: linkURL, rawString: linkURL.absoluteString) {
            case .externalWeb:
                attributed[range].foregroundColor = linkColor
                switch linkUnderlinePolicy {
                case .always:
                    attributed[range].underlineStyle = Text.LineStyle(pattern: .solid)
                case .subtle:
                    attributed[range].underlineStyle = Text.LineStyle(pattern: .solid, color: linkColor.opacity(0.32))
                case .none, .hoverOnly:
                    attributed[range].underlineStyle = nil
                }
            case .sameDocumentAnchor:
                attributed[range].foregroundColor = accentColor.opacity(0.9)
                attributed[range].underlineStyle = linkUnderlinePolicy.showsInternalUnderline
                    ? Text.LineStyle(pattern: .dot)
                    : nil
            case .internalWorkspace:
                attributed[range].foregroundColor = accentColor
                attributed[range].underlineStyle = linkUnderlinePolicy.showsInternalUnderline
                    ? Text.LineStyle(pattern: .dash)
                    : nil
                attributed[range].backgroundColor = accentColor.opacity(0.08)
            }
        }
    }

    static func expandWikiLinks(in source: String) -> String {
        guard source.contains("[[") else { return source }
        let ns = source as NSString
        let matches = scanWikiLinks(in: ns)
        guard !matches.isEmpty else { return source }

        let codeRanges = inlineCodeSpanRanges(in: ns)
        var result = source
        for match in matches.reversed() {
            if overlaps(match.fullRange, with: codeRanges) { continue }
            if hasOddPrecedingBackslashes(in: ns, before: match.fullRange.location) { continue }

            let target = ns.substring(with: match.targetRange).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawAlias = match.aliasRange.map {
                ns.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? target
            let alias = rawAlias.isEmpty ? target : rawAlias
            guard !target.isEmpty,
                  let wikiURL = LeafspanWikiLinkCodec.wikiLinkURL(for: target) else { continue }

            var replaceNSRange = match.fullRange
            if replaceNSRange.location > 0,
               ns.character(at: replaceNSRange.location - 1) == 0x21,
               !hasOddPrecedingBackslashes(in: ns, before: replaceNSRange.location - 1),
               !overlaps(NSRange(location: replaceNSRange.location - 1, length: 1), with: codeRanges) {
                replaceNSRange = NSRange(location: replaceNSRange.location - 1, length: replaceNSRange.length + 1)
            }
            guard let swiftRange = Range(replaceNSRange, in: result) else { continue }
            let escapedAlias = escapeMarkdownLinkLabel(alias)
            result.replaceSubrange(swiftRange, with: "[\(escapedAlias)](\(wikiURL.absoluteString))")
        }
        return result
    }

    private struct WikiLinkMatch {
        let fullRange: NSRange
        let targetRange: NSRange
        let aliasRange: NSRange?
    }

    private static func scanWikiLinks(in ns: NSString) -> [WikiLinkMatch] {
        let length = ns.length
        var results: [WikiLinkMatch] = []
        var i = 0
        while i + 3 < length {
            guard ns.character(at: i) == 0x5B && ns.character(at: i + 1) == 0x5B else {
                i += 1
                continue
            }
            let contentStart = i + 2
            var cursor = contentStart
            var pipeIndex: Int?
            var singleBracketDepth = 0
            var matchedEnd: Int?
            while cursor < length {
                let ch = ns.character(at: cursor)
                if ch == 0x0A || ch == 0x0D {
                    break
                }
                if ch == 0x5B { // '['
                    if cursor + 1 < length, ns.character(at: cursor + 1) == 0x5B {
                        break
                    }
                    if pipeIndex != nil {
                        singleBracketDepth += 1
                    }
                    cursor += 1
                    continue
                }
                if ch == 0x7C && pipeIndex == nil { // '|'
                    pipeIndex = cursor
                    cursor += 1
                    continue
                }
                if ch == 0x5D { // ']'
                    if pipeIndex != nil && singleBracketDepth > 0 {
                        singleBracketDepth -= 1
                        cursor += 1
                        continue
                    }
                    if cursor + 1 < length, ns.character(at: cursor + 1) == 0x5D {
                        matchedEnd = cursor
                        break
                    }
                }
                cursor += 1
            }

            if let end = matchedEnd {
                let targetRange: NSRange
                let aliasRange: NSRange?
                if let pipe = pipeIndex {
                    targetRange = NSRange(location: contentStart, length: pipe - contentStart)
                    aliasRange = NSRange(location: pipe + 1, length: end - (pipe + 1))
                } else {
                    targetRange = NSRange(location: contentStart, length: end - contentStart)
                    aliasRange = nil
                }
                if targetRange.length > 0 {
                    results.append(
                        WikiLinkMatch(
                            fullRange: NSRange(location: i, length: (end + 2) - i),
                            targetRange: targetRange,
                            aliasRange: aliasRange
                        )
                    )
                }
                i = end + 2
            } else {
                i += 2
            }
        }
        return results
    }

    private static func escapeMarkdownLinkLabel(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            if ch == "\\" || ch == "[" || ch == "]" {
                out.append("\\")
            }
            out.append(ch)
        }
        return out
    }

    private static func hasOddPrecedingBackslashes(in ns: NSString, before location: Int) -> Bool {
        var count = 0
        var idx = location - 1
        while idx >= 0, ns.character(at: idx) == 0x5C {
            count += 1
            idx -= 1
        }
        return count % 2 == 1
    }

    private static func overlaps(_ range: NSRange, with ranges: [NSRange]) -> Bool {
        let start = range.location
        let end = NSMaxRange(range)
        for candidate in ranges {
            if candidate.location < end && start < NSMaxRange(candidate) {
                return true
            }
        }
        return false
    }

    private static func inlineCodeSpanRanges(in ns: NSString) -> [NSRange] {
        let length = ns.length
        var ranges: [NSRange] = []
        var i = 0
        while i < length {
            let ch = ns.character(at: i)
            if ch == 0x5C {
                i += 2
                continue
            }
            if ch != 0x60 {
                i += 1
                continue
            }
            var tickCount = 0
            while i + tickCount < length, ns.character(at: i + tickCount) == 0x60 {
                tickCount += 1
            }
            var search = i + tickCount
            var closed = false
            while search < length {
                if ns.character(at: search) == 0x60 {
                    var closeCount = 0
                    while search + closeCount < length, ns.character(at: search + closeCount) == 0x60 {
                        closeCount += 1
                    }
                    if closeCount == tickCount {
                        ranges.append(NSRange(location: i, length: (search + closeCount) - i))
                        i = search + closeCount
                        closed = true
                        break
                    }
                    search += closeCount
                } else {
                    search += 1
                }
            }
            if !closed {
                i += tickCount
            }
        }
        return ranges
    }
}
