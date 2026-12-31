import Foundation
import LeafspanShared
import MarkdownUI
import SwiftUI

/// Differentiates external web URLs, same-document `#anchor` links, and internal workspace links
/// inside macOS Read Preview (`MarkdownUI`) and inline Markdown table cells using the shared
/// `LeafspanLinkKind` classification authority.
enum MarkdownPreviewLinkRenderer {
    private final class CacheBox: NSObject {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }

    private static let cache: NSCache<NSString, CacheBox> = {
        let cache = NSCache<NSString, CacheBox>()
        cache.countLimit = 256
        return cache
    }()

    /// Fast pre-filter: skip custom parsing for blocks without Markdown links or containing images/raw HTML links.
    static func canRender(_ markdown: String) -> Bool {
        guard !markdown.isEmpty else { return false }
        guard !markdown.contains("!["),
              !markdown.contains("<img"),
              !markdown.contains("<a ") else {
            return false
        }
        return markdown.contains("](")
            || markdown.contains("<http://")
            || markdown.contains("<https://")
            || markdown.contains("<mailto:")
    }

    /// Delegates to `LeafspanMarkdownLinkNormalizer` in `LeafspanShared` so macOS and iPadOS
    /// share a single CJK/space link destination encoder.
    static func normalizeLinkDestinations(in markdown: String) -> String {
        LeafspanMarkdownLinkNormalizer.normalizeLinkDestinations(in: markdown)
    }

    /// Applies 3-type link styling (matching Live Editor's `LiveMarkdownLinkStyleHelper`) onto any
    /// parsed `AttributedString`, returning `true` if at least one link run was found and styled.
    @discardableResult
    static func applyLinkStyles(
        to attributed: inout AttributedString,
        theme: NotesTheme,
        codeFontSize: CGFloat,
        isHeader: Bool = false
    ) -> Bool {
        var foundLink = false
        for run in attributed.runs {
            let range = run.range
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attributed[range].font = NotesThemeInlineStyling.resolvedCodeFont(
                    for: theme,
                    size: codeFontSize,
                    weight: isHeader ? .semibold : .regular
                )
                if run.link == nil {
                    attributed[range].foregroundColor = theme.inlineCodeColor
                }
                attributed[range].backgroundColor = theme.codeBackground
            }
            if let linkURL = run.link {
                foundLink = true
                let kind = LeafspanLinkKind.classify(url: linkURL, rawString: linkURL.absoluteString)
                switch kind {
                case .externalWeb:
                    attributed[range].foregroundColor = theme.linkColor
                    switch theme.linkUnderlinePolicy {
                    case .none, .hoverOnly:
                        attributed[range].underlineStyle = nil
                    case .subtle:
                        attributed[range].underlineStyle = Text.LineStyle(
                            pattern: .solid,
                            color: theme.linkColor.opacity(0.32)
                        )
                    case .always:
                        attributed[range].underlineStyle = Text.LineStyle(
                            pattern: .solid,
                            color: theme.linkColor.opacity(0.72)
                        )
                    }
                case .sameDocumentAnchor:
                    attributed[range].foregroundColor = theme.chromeAccent.opacity(0.92)
                    attributed[range].underlineStyle = theme.linkUnderlinePolicy.showsInternalUnderline
                        ? Text.LineStyle(pattern: .solid, color: theme.chromeAccent.opacity(0.28))
                        : nil
                case .internalWorkspace:
                    attributed[range].foregroundColor = theme.chromeAccent
                    attributed[range].underlineStyle = theme.linkUnderlinePolicy.showsInternalUnderline
                        ? Text.LineStyle(pattern: .solid, color: theme.chromeAccent.opacity(0.28))
                        : nil
                }
            }
        }
        return foundLink
    }

    /// Parses inline Markdown and returns a styled `AttributedString` when it contains at least one link.
    static func attributedString(
        fromMarkdown markdown: String,
        theme: NotesTheme,
        bodySize: CGFloat,
        isHeader: Bool = false
    ) -> AttributedString? {
        guard canRender(markdown) else { return nil }
        let key = "\(NotesThemeInlineStyling.cacheKey(for: theme))|\(Int((bodySize * 10).rounded()))|\(isHeader ? "h" : "b")|\(markdown)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.attributed
        }

        let normalized = normalizeLinkDestinations(in: markdown)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true,
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        guard var parsed = try? AttributedString(markdown: normalized, options: options) else {
            return nil
        }
        let codeFontSize = max(10, bodySize * theme.inlineCodeScale)
        guard applyLinkStyles(
            to: &parsed,
            theme: theme,
            codeFontSize: codeFontSize,
            isHeader: isHeader
        ) else {
            return nil
        }

        cache.setObject(CacheBox(parsed), forKey: key)
        return parsed
    }
}

/// Renders a Markdown block's inline content with differentiated link styles when links are present,
/// falling back to `MarkdownUI`'s default label with zero overhead otherwise.
struct MarkdownStyledLinkBlockView<Fallback: View>: View {
    let content: MarkdownContent
    let fallback: Fallback
    let theme: NotesTheme
    let bodySize: CGFloat
    var isHeader: Bool = false

    init(_ content: MarkdownContent, fallback: Fallback, theme: NotesTheme, bodySize: CGFloat, isHeader: Bool = false) {
        self.content = content
        self.fallback = fallback
        self.theme = theme
        self.bodySize = bodySize
        self.isHeader = isHeader
    }

    var body: some View {
        let raw = content.renderMarkdown()
        if let attributed = MarkdownPreviewLinkRenderer.attributedString(
            fromMarkdown: raw,
            theme: theme,
            bodySize: bodySize,
            isHeader: isHeader
        ) {
            Text(attributed)
        } else {
            fallback
        }
    }
}
