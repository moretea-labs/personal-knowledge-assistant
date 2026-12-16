import AppKit
import LeafspanShared

struct LeafspanLiveMarkdownTheme {
    let bodyFontSize: CGFloat
    let lineSpacing: CGFloat
    let useSerifFont: Bool
    let inkColor: NSColor
    let mutedInkColor: NSColor
    let syntaxRevealColor: NSColor
    let accentColor: NSColor
    let linkColor: NSColor
    let codeBackgroundColor: NSColor
    let codeTextColor: NSColor
    let highlightBackgroundColor: NSColor
}

enum MacLiveMarkdownStyler {
    static func applyLiveStyling(
        to textStorage: NSTextStorage,
        selection: NSRange,
        theme: LeafspanLiveMarkdownTheme
    ) {
        let totalRange = NSRange(location: 0, length: textStorage.length)
        guard totalRange.length > 0 else { return }

        let doc = LeafspanLiveMarkdownEngine.parse(textStorage.string)
        let baseFont = makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: false, italic: false)
        let monoFont = NSFont.monospacedSystemFont(ofSize: max(12, theme.bodyFontSize - 1.5), weight: .regular)
        let hiddenFont = NSFont.systemFont(ofSize: 0.01)

        let baseParagraph = NSMutableParagraphStyle()
        baseParagraph.lineSpacing = theme.lineSpacing
        baseParagraph.paragraphSpacing = max(4, theme.lineSpacing * 0.65)

        textStorage.beginEditing()
        defer { textStorage.endEditing() }

        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: theme.inkColor,
            .paragraphStyle: baseParagraph
        ], range: totalRange)

        applyFrontmatter(doc.frontmatter, to: textStorage, selection: selection, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)

        for line in doc.lines where line.kind != .frontmatter {
            let isActive = line.isActive(selection: selection)
            applyLineStyle(line, to: textStorage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
            for span in line.inlineSpans {
                applyInlineSpan(span, to: textStorage, isActiveLine: isActive, theme: theme, hiddenFont: hiddenFont, monoFont: monoFont)
            }
        }
    }

    private static func applyFrontmatter(
        _ fm: LeafspanLiveFrontmatterSummary?,
        to storage: NSTextStorage,
        selection: NSRange,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        guard let fm else { return }
        if LeafspanLiveMarkdownEngine.selectionIntersects(selection, range: fm.range) {
            storage.addAttributes([.font: monoFont, .foregroundColor: theme.syntaxRevealColor], range: fm.range)
        } else {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = 0.01
            p.maximumLineHeight = 0.01
            p.lineSpacing = 0
            p.paragraphSpacing = 0
            p.paragraphSpacingBefore = 0
            storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear, .paragraphStyle: p], range: fm.range)
        }
    }

    private static func applyLineStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        switch line.kind {
        case .frontmatter, .paragraph:
            break
        case .heading(let level):
            applyHeading(line, level: level, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .taskItem(let checked, let checkboxRange):
            applyTaskItem(line, checked: checked, checkboxRange: checkboxRange, to: storage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        case .bulletList, .orderedList:
            let p = NSMutableParagraphStyle()
            p.lineSpacing = theme.lineSpacing
            p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
            p.firstLineHeadIndent = 6
            p.headIndent = 22
            storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)
            if let prefix = line.syntaxPrefixRange {
                storage.addAttribute(.foregroundColor, value: isActive ? theme.syntaxRevealColor : theme.accentColor, range: prefix)
            }
        case .blockquote:
            let p = NSMutableParagraphStyle()
            p.lineSpacing = theme.lineSpacing
            p.paragraphSpacing = max(4, theme.lineSpacing * 0.65)
            p.firstLineHeadIndent = 14
            p.headIndent = 14
            storage.addAttributes([.paragraphStyle: p, .foregroundColor: theme.mutedInkColor], range: line.lineRange)
            hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
        case .codeFence:
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.45),
                .backgroundColor: theme.codeBackgroundColor
            ], range: line.lineRange)
        case .codeBlockBody:
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.45)
            p.firstLineHeadIndent = 10
            p.headIndent = 10
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: theme.codeTextColor,
                .backgroundColor: theme.codeBackgroundColor,
                .paragraphStyle: p
            ], range: line.lineRange)
        case .mathBlockDelimiter:
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.32),
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.55)
            ], range: line.lineRange)
        case .mathBlockBody:
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.5)
            p.firstLineHeadIndent = 12
            p.headIndent = 12
            let mathFont = makeBodyFont(size: theme.bodyFontSize, serif: true, bold: false, italic: true)
            storage.addAttributes([
                .font: mathFont,
                .foregroundColor: theme.accentColor,
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.45),
                .paragraphStyle: p
            ], range: line.lineRange)
        case .tableRow(let isSeparator):
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.4)
            p.paragraphSpacing = 2
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: (isSeparator && !isActive) ? theme.mutedInkColor.withAlphaComponent(0.35) : theme.inkColor,
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(isSeparator ? 0.35 : 0.2),
                .paragraphStyle: p
            ], range: line.lineRange)
        case .horizontalRule:
            storage.addAttribute(.foregroundColor, value: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.35), range: line.lineRange)
        }
    }

    private static func applyHeading(
        _ line: LeafspanLiveMarkdownLine,
        level: Int,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let scale: CGFloat = switch level {
        case 1: 1.65
        case 2: 1.38
        case 3: 1.20
        case 4: 1.10
        default: 1.03
        }
        let font = makeBodyFont(size: (theme.bodyFontSize * scale).rounded(), serif: theme.useSerifFont, bold: true, italic: false)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.6)
        p.paragraphSpacingBefore = level == 1 ? 10 : 8
        p.paragraphSpacing = 6
        storage.addAttributes([.font: font, .paragraphStyle: p], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttributes([.font: font, .foregroundColor: theme.syntaxRevealColor], range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: prefix)
            }
        }
    }

    private static func applyTaskItem(
        _ line: LeafspanLiveMarkdownLine,
        checked: Bool,
        checkboxRange: NSRange,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = theme.lineSpacing
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
        p.firstLineHeadIndent = 6
        p.headIndent = 24
        storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)
        hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
        storage.addAttributes([.font: monoFont, .foregroundColor: checked ? theme.accentColor : theme.mutedInkColor], range: checkboxRange)
        if checked {
            let bodyStart = NSMaxRange(checkboxRange)
            let bodyLen = NSMaxRange(line.lineRange) - bodyStart
            if bodyLen > 0 {
                storage.addAttributes([
                    .foregroundColor: theme.mutedInkColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue
                ], range: NSRange(location: bodyStart, length: bodyLen))
            }
        }
    }

    private static func hideOrRevealPrefix(
        _ prefix: NSRange?,
        in storage: NSTextStorage,
        isActive: Bool,
        revealColor: NSColor,
        hiddenFont: NSFont
    ) {
        guard let prefix else { return }
        if isActive {
            storage.addAttribute(.foregroundColor, value: revealColor, range: prefix)
        } else {
            storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: prefix)
        }
    }

    private static func applyInlineSpan(
        _ span: LeafspanLiveMarkdownInlineSpan,
        to storage: NSTextStorage,
        isActiveLine: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont,
        monoFont: NSFont
    ) {
        func styleMarker(_ range: NSRange) {
            if isActiveLine {
                storage.addAttributes([.font: monoFont, .foregroundColor: theme.syntaxRevealColor], range: range)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: range)
            }
        }

        switch span {
        case .bold(let content, let lead, let trail):
            storage.addAttribute(.font, value: makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: true, italic: false), range: content)
            styleMarker(lead); styleMarker(trail)
        case .italic(let content, let lead, let trail):
            storage.addAttribute(.font, value: makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: false, italic: true), range: content)
            styleMarker(lead); styleMarker(trail)
        case .boldItalic(let content, let lead, let trail):
            storage.addAttribute(.font, value: makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: true, italic: true), range: content)
            styleMarker(lead); styleMarker(trail)
        case .strikethrough(let content, let lead, let trail):
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: theme.mutedInkColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .highlight(let content, let lead, let trail):
            storage.addAttribute(.backgroundColor, value: theme.highlightBackgroundColor, range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineCode(let content, let lead, let trail):
            storage.addAttributes([.font: monoFont, .foregroundColor: theme.codeTextColor, .backgroundColor: theme.codeBackgroundColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineMath(let content, let lead, let trail):
            storage.addAttributes([.font: monoFont, .foregroundColor: theme.accentColor, .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.55)], range: content)
            styleMarker(lead); styleMarker(trail)
        case .image(let alt, _, let lead, let trail):
            if alt.length > 0 {
                storage.addAttributes([
                    .foregroundColor: theme.accentColor,
                    .backgroundColor: theme.accentColor.withAlphaComponent(0.10),
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: alt)
                styleMarker(lead); styleMarker(trail)
            } else {
                storage.addAttributes([.font: monoFont, .foregroundColor: theme.accentColor], range: lead)
                storage.addAttributes([.font: monoFont, .foregroundColor: isActiveLine ? theme.syntaxRevealColor : theme.mutedInkColor], range: trail)
            }
        case .link(let label, let urlString, let lead, let trail):
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: theme.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
            let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmedURL)
                ?? trimmedURL.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: label)
            styleMarker(lead); styleMarker(trail)
        case .wikiLink(let label, let target, let lead, let trail):
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: theme.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
            if let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let url = URL(string: "leafspan-wikilink://\(encoded)") {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: label)
            styleMarker(lead); styleMarker(trail)
        }
    }

    private static func makeBodyFont(size: CGFloat, serif: Bool, bold: Bool, italic: Bool) -> NSFont {
        var base: NSFont
        if serif, let serifDesc = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif),
           let serifFont = NSFont(descriptor: serifDesc, size: size) {
            base = serifFont
        } else {
            base = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        }
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        return traits.isEmpty ? base : NSFontManager.shared.convert(base, toHaveTrait: traits)
    }
}
