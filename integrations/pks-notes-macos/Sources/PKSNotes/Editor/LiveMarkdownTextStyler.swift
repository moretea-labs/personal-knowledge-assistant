import AppKit
import LeafspanShared

extension NSAttributedString.Key {
    static let leafspanCodeBlockBackground = NSAttributedString.Key("leafspan.liveMarkdown.codeBlockBackground")
    static let leafspanInlineCodeBackground = NSAttributedString.Key("leafspan.liveMarkdown.inlineCodeBackground")
    static let leafspanBulletMarker = NSAttributedString.Key("leafspan.liveMarkdown.bulletMarker")
    static let leafspanTaskCheckbox = NSAttributedString.Key("leafspan.liveMarkdown.taskCheckbox")
    static let leafspanBlockquoteBar = NSAttributedString.Key("leafspan.liveMarkdown.blockquoteBar")
    static let leafspanHorizontalRule = NSAttributedString.Key("leafspan.liveMarkdown.horizontalRule")
}

final class LiveMarkdownBulletMarker: NSObject {
    let level: Int
    let color: NSColor

    init(level: Int, color: NSColor) {
        self.level = level
        self.color = color
    }
}

final class LiveMarkdownTaskCheckbox: NSObject {
    let checked: Bool
    let accentColor: NSColor
    let mutedColor: NSColor

    init(checked: Bool, accentColor: NSColor, mutedColor: NSColor) {
        self.checked = checked
        self.accentColor = accentColor
        self.mutedColor = mutedColor
    }
}

final class LiveMarkdownBlockquoteBar: NSObject {
    let depth: Int
    let color: NSColor

    init(depth: Int, color: NSColor) {
        self.depth = depth
        self.color = color
    }
}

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

struct LiveMarkdownFencedCodeBlock: Equatable {
    let fullRange: NSRange
    let codeBody: String
    let language: String
}

struct LiveMarkdownDecorationFlags: OptionSet {
    let rawValue: UInt8

    static let codeBlockCards   = LiveMarkdownDecorationFlags(rawValue: 1 << 0)
    static let inlineCodePills  = LiveMarkdownDecorationFlags(rawValue: 1 << 1)
    static let blockquoteBars   = LiveMarkdownDecorationFlags(rawValue: 1 << 2)
    static let horizontalRules  = LiveMarkdownDecorationFlags(rawValue: 1 << 3)
    static let bulletMarkers    = LiveMarkdownDecorationFlags(rawValue: 1 << 4)
    static let taskCheckboxes   = LiveMarkdownDecorationFlags(rawValue: 1 << 5)

    static let all: LiveMarkdownDecorationFlags = [
        .codeBlockCards, .inlineCodePills, .blockquoteBars,
        .horizontalRules, .bulletMarkers, .taskCheckboxes
    ]
}

struct MacLiveMarkdownStylingResult {
    let document: LeafspanLiveMarkdownDocument
    let fencedCodeBlocks: [LiveMarkdownFencedCodeBlock]
    let presentDecorations: LiveMarkdownDecorationFlags
}

enum LiveMarkdownCodeBlockExtractor {
    /// Extracts fenced code blocks from live Markdown source along with their clean
    /// code body (excluding opening and closing fence lines) for one-click copying.
    static func extract(from source: String) -> [LiveMarkdownFencedCodeBlock] {
        let ns = source as NSString
        guard ns.length > 0, (source.contains("```") || source.contains("~~~")) else { return [] }
        let doc = LeafspanLiveMarkdownEngine.parse(source)
        return extract(from: doc, nsText: ns)
    }

    static func extract(from doc: LeafspanLiveMarkdownDocument, nsText: NSString) -> [LiveMarkdownFencedCodeBlock] {
        guard nsText.length > 0 else { return [] }
        var results: [LiveMarkdownFencedCodeBlock] = []
        var openStart: Int?
        var openLanguage = ""
        var bodyLines: [String] = []

        for line in doc.lines {
            switch line.kind {
            case .codeFence(let isOpening):
                if isOpening {
                    openStart = line.fullLineRange.location
                    let raw = nsText.substring(with: line.lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                    let stripped = raw.drop(while: { $0 == "`" || $0 == "~" })
                    openLanguage = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
                        .split(whereSeparator: { $0.isWhitespace })
                        .first
                        .map { String($0).lowercased() } ?? ""
                    bodyLines.removeAll(keepingCapacity: true)
                } else if let start = openStart {
                    let end = NSMaxRange(line.fullLineRange)
                    let fullRange = NSRange(location: start, length: max(0, end - start))
                    results.append(LiveMarkdownFencedCodeBlock(
                        fullRange: fullRange,
                        codeBody: bodyLines.joined(separator: "\n"),
                        language: openLanguage
                    ))
                    openStart = nil
                    openLanguage = ""
                    bodyLines.removeAll(keepingCapacity: true)
                }
            case .codeBlockBody:
                if openStart != nil {
                    bodyLines.append(nsText.substring(with: line.lineRange))
                }
            default:
                break
            }
        }
        return results
    }
}

enum MacLiveMarkdownStyler {
    @discardableResult
    static func applyLiveStyling(
        to textStorage: NSTextStorage,
        selection: NSRange,
        theme: LeafspanLiveMarkdownTheme,
        externalReferenceDefinitions: [String: String] = [:],
        isFocused: Bool = true
    ) -> MacLiveMarkdownStylingResult? {
        let totalRange = NSRange(location: 0, length: textStorage.length)
        guard totalRange.length > 0 else { return nil }

        let source = textStorage.string
        let nsText = source as NSString
        let doc = LiveMarkdownParsedDocumentCache.parse(
            source,
            externalReferenceDefinitions: externalReferenceDefinitions
        )
        let baseFont = makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: false, italic: false)
        let monoFont = cachedMonoFont(size: max(12, theme.bodyFontSize - 1.5), weight: .regular)
        let hiddenFont = Self.cachedHiddenFont
        let baseParagraph = makeBaseParagraph(lineSpacing: theme.lineSpacing)

        textStorage.beginEditing()
        defer { textStorage.endEditing() }

        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: theme.inkColor,
            .paragraphStyle: baseParagraph
        ], range: totalRange)

        applyFrontmatter(doc.frontmatter, to: textStorage, selection: selection, isFocused: isFocused, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)

        var activeCodeLanguage: String?
        var presentDecorations: LiveMarkdownDecorationFlags = []
        for line in doc.lines where line.kind != .frontmatter {
            switch line.kind {
            case .codeFence(let isOpening):
                presentDecorations.insert(.codeBlockCards)
                if isOpening {
                    activeCodeLanguage = parseFenceLanguage(from: nsText.substring(with: line.lineRange))
                } else {
                    activeCodeLanguage = nil
                }
            case .codeBlockBody:
                presentDecorations.insert(.codeBlockCards)
            case .blockquote, .calloutHeader:
                presentDecorations.insert(.blockquoteBars)
            case .horizontalRule:
                presentDecorations.insert(.horizontalRules)
            case .bulletList:
                presentDecorations.insert(.bulletMarkers)
            case .taskItem:
                presentDecorations.insert(.taskCheckboxes)
            default:
                break
            }
            if !presentDecorations.contains(.inlineCodePills) {
                for span in line.inlineSpans {
                    switch span {
                    case .inlineCode, .inlineMath:
                        presentDecorations.insert(.inlineCodePills)
                    default:
                        break
                    }
                    if presentDecorations.contains(.inlineCodePills) { break }
                }
            }
            let isActive = isFocused && line.isActive(selection: selection)
            applyLineAndSpans(
                line,
                nsText: nsText,
                activeCodeLanguage: activeCodeLanguage,
                to: textStorage,
                isActive: isActive,
                theme: theme,
                monoFont: monoFont,
                hiddenFont: hiddenFont
            )
        }
        let fencedCodeBlocks = (source.contains("```") || source.contains("~~~"))
            ? LiveMarkdownCodeBlockExtractor.extract(from: doc, nsText: nsText)
            : []
        return MacLiveMarkdownStylingResult(
            document: doc,
            fencedCodeBlocks: fencedCodeBlocks,
            presentDecorations: presentDecorations
        )
    }

    /// Incrementally restyles ONLY the lines whose active syntax-reveal state changed
    /// when the selection/focus moved without editing the underlying text.
    /// Returns `true` if handled incrementally, or `false` if a full restyle is required.
    static func applySelectionChangeStyling(
        to textStorage: NSTextStorage,
        document doc: LeafspanLiveMarkdownDocument,
        oldSelection: NSRange,
        oldIsFocused: Bool,
        newSelection: NSRange,
        newIsFocused: Bool,
        theme: LeafspanLiveMarkdownTheme
    ) -> Bool {
        let totalLen = textStorage.length
        guard totalLen > 0 else { return true }
        if let fm = doc.frontmatter {
            let wasFmActive = oldIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(oldSelection, range: fm.range)
            let isFmActive = newIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(newSelection, range: fm.range)
            if wasFmActive != isFmActive { return false }
        }

        let nsText = textStorage.string as NSString
        var activeCodeLanguage: String?
        var changedLines: [(line: LeafspanLiveMarkdownLine, isActive: Bool, codeLanguage: String?)] = []

        for line in doc.lines where line.kind != .frontmatter {
            if case .codeFence(let isOpening) = line.kind {
                if isOpening {
                    activeCodeLanguage = parseFenceLanguage(from: nsText.substring(with: line.lineRange))
                } else {
                    activeCodeLanguage = nil
                }
            }
            let wasActive = oldIsFocused && line.isActive(selection: oldSelection)
            let isActive = newIsFocused && line.isActive(selection: newSelection)
            if wasActive != isActive {
                guard NSMaxRange(line.fullLineRange) <= totalLen else { return false }
                changedLines.append((line, isActive, activeCodeLanguage))
            }
        }

        guard !changedLines.isEmpty else { return true }

        let baseFont = makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: false, italic: false)
        let monoFont = cachedMonoFont(size: max(12, theme.bodyFontSize - 1.5), weight: .regular)
        let hiddenFont = Self.cachedHiddenFont
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: theme.inkColor,
            .paragraphStyle: makeBaseParagraph(lineSpacing: theme.lineSpacing)
        ]

        textStorage.beginEditing()
        defer { textStorage.endEditing() }

        for entry in changedLines {
            textStorage.setAttributes(baseAttrs, range: entry.line.fullLineRange)
            applyLineAndSpans(
                entry.line,
                nsText: nsText,
                activeCodeLanguage: entry.codeLanguage,
                to: textStorage,
                isActive: entry.isActive,
                theme: theme,
                monoFont: monoFont,
                hiddenFont: hiddenFont
            )
        }
        return true
    }

    private static func makeBaseParagraph(lineSpacing: CGFloat) -> NSParagraphStyle {
        cachedParagraph(key: "base:\(lineSpacing)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = lineSpacing
            p.paragraphSpacing = max(4, lineSpacing * 0.65)
            return p
        }
    }

    private static let cachedHiddenFont = NSFont.systemFont(ofSize: 0.01)
    private static let styleCacheLock = NSLock()
    private nonisolated(unsafe) static var paragraphStyleCache: [String: NSParagraphStyle] = [:]
    private nonisolated(unsafe) static var monoFontCache: [String: NSFont] = [:]

    private static func cachedParagraph(key: String, builder: () -> NSParagraphStyle) -> NSParagraphStyle {
        styleCacheLock.lock()
        if let existing = paragraphStyleCache[key] {
            styleCacheLock.unlock()
            return existing
        }
        styleCacheLock.unlock()
        let built = builder()
        styleCacheLock.lock()
        if paragraphStyleCache.count >= 256 { paragraphStyleCache.removeAll(keepingCapacity: true) }
        paragraphStyleCache[key] = built
        styleCacheLock.unlock()
        return built
    }

    static func cachedMonoFont(size: CGFloat, weight: NSFont.Weight, digits: Bool = false) -> NSFont {
        let key = "\(Int((size * 10).rounded()))|\(weight.rawValue)|\(digits)"
        styleCacheLock.lock()
        if let existing = monoFontCache[key] {
            styleCacheLock.unlock()
            return existing
        }
        styleCacheLock.unlock()
        let built = digits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        styleCacheLock.lock()
        if monoFontCache.count >= 48 { monoFontCache.removeAll(keepingCapacity: true) }
        monoFontCache[key] = built
        styleCacheLock.unlock()
        return built
    }

    private static func applyLineAndSpans(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: String?,
        to textStorage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        applyLineStyle(
            line,
            nsText: nsText,
            activeCodeLanguage: activeCodeLanguage,
            to: textStorage,
            isActive: isActive,
            theme: theme,
            monoFont: monoFont,
            hiddenFont: hiddenFont
        )
        let lineFontSize = fontSize(for: line.kind, theme: theme)
        let isHeadingLine: Bool = if case .heading = line.kind { true } else { false }
        for span in line.inlineSpans {
            applyInlineSpan(
                span,
                to: textStorage,
                isActiveLine: isActive,
                baseFontSize: lineFontSize,
                preserveBold: isHeadingLine,
                theme: theme,
                hiddenFont: hiddenFont,
                monoFont: monoFont
            )
        }
    }

    private static func applyFrontmatter(
        _ fm: LeafspanLiveFrontmatterSummary?,
        to storage: NSTextStorage,
        selection: NSRange,
        isFocused: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        guard let fm else { return }
        if isFocused && LeafspanLiveMarkdownEngine.selectionIntersects(selection, range: fm.range) {
            storage.addAttributes([.font: monoFont, .foregroundColor: theme.syntaxRevealColor], range: fm.range)
        } else {
            let p = cachedParagraph(key: "collapsed") {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = 0.01
                p.maximumLineHeight = 0.01
                p.lineSpacing = 0
                p.paragraphSpacing = 0
                p.paragraphSpacingBefore = 0
                return p
            }
            storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear, .paragraphStyle: p], range: fm.range)
        }
    }

    private static func indentLevel(for line: LeafspanLiveMarkdownLine, in nsText: NSString) -> Int {
        let raw = nsText.substring(with: line.lineRange)
        var spaces = 0
        for ch in raw {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 2 }
            else { break }
        }
        return min(6, spaces / 2)
    }

    private static func blockquoteDepth(for line: LeafspanLiveMarkdownLine, in nsText: NSString) -> Int {
        guard let prefix = line.syntaxPrefixRange else { return 1 }
        let raw = nsText.substring(with: prefix)
        return max(1, min(6, raw.filter { $0 == ">" }.count))
    }

    private static func fontSize(for kind: LeafspanLiveMarkdownLineKind, theme: LeafspanLiveMarkdownTheme) -> CGFloat {
        if case .heading(let level) = kind {
            let scale: CGFloat = switch level {
            case 1: 1.65
            case 2: 1.38
            case 3: 1.20
            case 4: 1.10
            default: 1.03
            }
            return (theme.bodyFontSize * scale).rounded()
        }
        return theme.bodyFontSize
    }

    private static func applyListStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let levelInt = indentLevel(for: line, in: nsText)
        let level = CGFloat(levelInt)
        let isOrdered: Bool = if case .orderedList = line.kind { true } else { false }
        let extraChars = max(0, (line.syntaxPrefixRange?.length ?? 0) - 3)
        let orderedExtra: CGFloat = isOrdered ? CGFloat(extraChars) * 8 : 0
        let contentIndent = (isOrdered ? 28 + orderedExtra : 24) + level * 18
        let firstIndent = (!isActive && !isOrdered) ? contentIndent : (8 + level * 18)
        let isPrefixOnly = !isActive
            && !isOrdered
            && (line.syntaxPrefixRange.map { NSMaxRange($0) >= NSMaxRange(line.lineRange) } ?? false)
        let p = cachedParagraph(key: "list:\(theme.lineSpacing):\(levelInt):\(isOrdered):\(extraChars):\(isActive):\(isPrefixOnly):\(Int((theme.bodyFontSize * 10).rounded()))") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = theme.lineSpacing
            p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
            p.firstLineHeadIndent = firstIndent
            p.headIndent = contentIndent
            if isPrefixOnly {
                let bodyFont = makeBodyFont(size: theme.bodyFontSize, serif: theme.useSerifFont, bold: false, italic: false)
                p.minimumLineHeight = ceil(bodyFont.ascender - bodyFont.descender + bodyFont.leading)
            }
            return p
        }
        storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)

        guard let prefix = line.syntaxPrefixRange else { return }
        if !isActive, prefix.location > line.lineRange.location {
            let indentRange = NSRange(location: line.lineRange.location, length: prefix.location - line.lineRange.location)
            storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: indentRange)
        }
        if isActive {
            storage.addAttribute(.foregroundColor, value: theme.syntaxRevealColor, range: prefix)
        } else if isOrdered {
            let numFont = cachedMonoFont(size: theme.bodyFontSize, weight: .semibold, digits: true)
            storage.addAttributes([
                .font: numFont,
                .foregroundColor: theme.accentColor
            ], range: prefix)
        } else {
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .leafspanBulletMarker: LiveMarkdownBulletMarker(level: levelInt, color: theme.accentColor)
            ], range: prefix)
        }
    }

    private static func applyBlockquoteStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let depthInt = blockquoteDepth(for: line, in: nsText)
        let depth = CGFloat(depthInt)
        let p = cachedParagraph(key: "bq:\(theme.lineSpacing):\(depthInt)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = theme.lineSpacing
            p.paragraphSpacing = max(4, theme.lineSpacing * 0.65)
            p.firstLineHeadIndent = 14 * depth
            p.headIndent = 14 * depth
            return p
        }
        storage.addAttributes([
            .paragraphStyle: p,
            .foregroundColor: theme.mutedInkColor,
            .leafspanBlockquoteBar: LiveMarkdownBlockquoteBar(depth: depthInt, color: theme.accentColor.withAlphaComponent(0.52))
        ], range: line.lineRange)
        hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
    }

    private static func applyCodeFenceStyle(
        _ line: LeafspanLiveMarkdownLine,
        isOpeningFence: Bool,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        if isActive {
            let p = cachedParagraph(key: "codeFence:active") {
                let p = NSMutableParagraphStyle()
                p.firstLineHeadIndent = 12
                p.headIndent = 12
                p.tailIndent = -12
                return p
            }
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: theme.syntaxRevealColor,
                .paragraphStyle: p
            ], range: line.lineRange)
            storage.addAttribute(.leafspanCodeBlockBackground, value: theme.codeBackgroundColor, range: line.fullLineRange)
        } else if isOpeningFence,
                  let langRange = fenceLanguageRange(in: nsText.substring(with: line.lineRange), lineLocation: line.lineRange.location) {
            let p = cachedParagraph(key: "codeFence:openLang") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 1
                p.paragraphSpacing = 3
                p.paragraphSpacingBefore = 8
                p.firstLineHeadIndent = 12
                p.headIndent = 12
                p.tailIndent = -12
                return p
            }
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .paragraphStyle: p
            ], range: line.lineRange)
            storage.addAttribute(.leafspanCodeBlockBackground, value: theme.codeBackgroundColor, range: line.fullLineRange)
            storage.addAttributes([
                .font: cachedMonoFont(size: 11, weight: .semibold),
                .foregroundColor: theme.mutedInkColor.withAlphaComponent(0.75)
            ], range: langRange)
        } else {
            let p = cachedParagraph(key: isOpeningFence ? "codeFence:openHidden" : "codeFence:closeHidden") {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = 0.01
                p.maximumLineHeight = 0.01
                p.lineSpacing = 0
                p.paragraphSpacing = isOpeningFence ? 2 : 6
                p.paragraphSpacingBefore = isOpeningFence ? 4 : 0
                return p
            }
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .paragraphStyle: p
            ], range: line.lineRange)
        }
    }

    private static func applyCodeBlockBodyStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: String?,
        to storage: NSTextStorage,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont
    ) {
        let p = cachedParagraph(key: "codeBody:\(theme.lineSpacing)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.45)
            p.firstLineHeadIndent = 12
            p.headIndent = 12
            p.tailIndent = -12
            return p
        }
        storage.addAttributes([
            .font: monoFont,
            .foregroundColor: theme.codeTextColor,
            .paragraphStyle: p
        ], range: line.lineRange)
        storage.addAttribute(.leafspanCodeBlockBackground, value: theme.codeBackgroundColor, range: line.fullLineRange)
        LiveMarkdownCodeSyntaxHighlighter.apply(
            in: storage,
            nsText: nsText,
            lineRange: line.lineRange,
            language: activeCodeLanguage ?? "",
            theme: theme
        )
    }

    private static func applyMathBlockBodyStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        theme: LeafspanLiveMarkdownTheme
    ) {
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
    }

    private static func applyLineStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: String?,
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
            applyTaskItem(line, nsText: nsText, checked: checked, checkboxRange: checkboxRange, to: storage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        case .bulletList, .orderedList:
            applyListStyle(line, nsText: nsText, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .blockquote:
            applyBlockquoteStyle(line, nsText: nsText, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .calloutHeader(let kind):
            applyCalloutHeaderStyle(line, kind: kind, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .codeFence(let isOpeningFence):
            applyCodeFenceStyle(
                line,
                isOpeningFence: isOpeningFence,
                nsText: nsText,
                to: storage,
                isActive: isActive,
                theme: theme,
                monoFont: monoFont,
                hiddenFont: hiddenFont
            )
        case .codeBlockBody:
            applyCodeBlockBodyStyle(
                line,
                nsText: nsText,
                activeCodeLanguage: activeCodeLanguage,
                to: storage,
                theme: theme,
                monoFont: monoFont
            )
        case .mathBlockDelimiter:
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.32),
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.55)
            ], range: line.lineRange)
        case .mathBlockBody:
            applyMathBlockBodyStyle(line, to: storage, theme: theme)
        case .tableRow(let isSeparator):
            let p = cachedParagraph(key: "tableRow:\(theme.lineSpacing)") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = max(2, theme.lineSpacing * 0.4)
                p.paragraphSpacing = 2
                return p
            }
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: (isSeparator && !isActive) ? theme.mutedInkColor.withAlphaComponent(0.35) : theme.inkColor,
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(isSeparator ? 0.35 : 0.2),
                .paragraphStyle: p
            ], range: line.lineRange)
        case .horizontalRule:
            let p = cachedParagraph(key: "hr") {
                let p = NSMutableParagraphStyle()
                p.paragraphSpacingBefore = 8
                p.paragraphSpacing = 8
                return p
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: isActive ? theme.syntaxRevealColor : NSColor.clear,
                .paragraphStyle: p
            ]
            if !isActive {
                attrs[.leafspanHorizontalRule] = theme.mutedInkColor.withAlphaComponent(0.30)
            }
            storage.addAttributes(attrs, range: line.lineRange)
        case .referenceDefinition:
            if isActive {
                let refFont = cachedMonoFont(size: max(11, theme.bodyFontSize - 2.5), weight: .regular)
                storage.addAttributes([
                    .font: refFont,
                    .foregroundColor: theme.syntaxRevealColor
                ], range: line.lineRange)
            } else {
                let collapsed = cachedParagraph(key: "collapsed") {
                    let p = NSMutableParagraphStyle()
                    p.minimumLineHeight = 0.01
                    p.maximumLineHeight = 0.01
                    p.lineSpacing = 0
                    p.paragraphSpacing = 0
                    p.paragraphSpacingBefore = 0
                    return p
                }
                storage.addAttributes([
                    .font: hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .paragraphStyle: collapsed
                ], range: line.fullLineRange)
            }
        case .footnoteDefinition:
            applyFootnoteDefinitionStyle(line, to: storage, isActive: isActive, theme: theme)
        }
    }

    private static func applyFootnoteDefinitionStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.65)
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.45)
        p.firstLineHeadIndent = 6
        p.headIndent = 20
        let fnBodyFont = makeBodyFont(size: max(11.5, theme.bodyFontSize - 1.5), serif: theme.useSerifFont, bold: false, italic: false)
        storage.addAttributes([
            .font: fnBodyFont,
            .foregroundColor: theme.mutedInkColor,
            .paragraphStyle: p
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            let fnTagFont = NSFont.monospacedSystemFont(ofSize: max(11, theme.bodyFontSize - 2), weight: .semibold)
            storage.addAttributes([
                .font: fnTagFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.accentColor
            ], range: prefix)
        }
    }

    private static let calloutTipColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemGreen
            : NSColor(calibratedRed: 0.08, green: 0.48, blue: 0.23, alpha: 1)
    }
    private static let calloutImportantColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemPurple
            : NSColor(calibratedRed: 0.43, green: 0.24, blue: 0.66, alpha: 1)
    }
    private static let calloutWarningColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemOrange
            : NSColor(calibratedRed: 0.70, green: 0.37, blue: 0.00, alpha: 1)
    }
    private static let calloutCautionColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemRed
            : NSColor(calibratedRed: 0.71, green: 0.14, blue: 0.09, alpha: 1)
    }

    private static func calloutTint(for kind: LeafspanCalloutKind, theme: LeafspanLiveMarkdownTheme) -> NSColor {
        switch kind {
        case .note: return theme.accentColor
        case .tip: return calloutTipColor
        case .important: return calloutImportantColor
        case .warning: return calloutWarningColor
        case .caution: return calloutCautionColor
        }
    }

    private static func applyCalloutHeaderStyle(
        _ line: LeafspanLiveMarkdownLine,
        kind: LeafspanCalloutKind,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let tint = calloutTint(for: kind, theme: theme)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 0
        p.paragraphSpacingBefore = 6
        p.paragraphSpacing = 4
        p.firstLineHeadIndent = 14
        p.headIndent = 14
        let headerFont = makeBodyFont(size: theme.bodyFontSize, serif: false, bold: true, italic: false)
        storage.addAttributes([
            .font: headerFont,
            .foregroundColor: tint,
            .backgroundColor: tint.withAlphaComponent(0.10),
            .paragraphStyle: p,
            .leafspanBlockquoteBar: LiveMarkdownBlockquoteBar(depth: 1, color: tint.withAlphaComponent(0.85))
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttribute(.foregroundColor, value: theme.syntaxRevealColor, range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: prefix)
            }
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
        let p = cachedParagraph(key: "heading:\(level == 1 ? 1 : 2):\(theme.lineSpacing)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.6)
            p.paragraphSpacingBefore = level == 1 ? 10 : 8
            p.paragraphSpacing = 6
            return p
        }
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
        nsText: NSString,
        checked: Bool,
        checkboxRange: NSRange,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont,
        hiddenFont: NSFont
    ) {
        let levelInt = indentLevel(for: line, in: nsText)
        let level = CGFloat(levelInt)
        let p = cachedParagraph(key: "task:\(theme.lineSpacing):\(levelInt)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = theme.lineSpacing
            p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
            p.firstLineHeadIndent = 8 + level * 18
            p.headIndent = 30 + level * 18
            return p
        }
        storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)
        if !isActive, checkboxRange.location > line.lineRange.location {
            let hideLen = checkboxRange.location - line.lineRange.location
            storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: NSRange(location: line.lineRange.location, length: hideLen))
        } else {
            hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
        }
        if isActive {
            storage.addAttributes([.font: monoFont, .foregroundColor: checked ? theme.accentColor : theme.mutedInkColor], range: checkboxRange)
        } else {
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: NSColor.clear,
                .leafspanTaskCheckbox: LiveMarkdownTaskCheckbox(checked: checked, accentColor: theme.accentColor, mutedColor: theme.mutedInkColor)
            ], range: checkboxRange)
        }
        if checked {
            var bodyStart = NSMaxRange(checkboxRange)
            let lineEnd = NSMaxRange(line.lineRange)
            while bodyStart < lineEnd {
                let ch = nsText.character(at: bodyStart)
                if ch == 32 || ch == 9 { // space or tab
                    bodyStart += 1
                } else {
                    break
                }
            }
            let bodyLen = lineEnd - bodyStart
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
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont,
        monoFont: NSFont
    ) {
        MacLiveMarkdownInlineStyler.applyInlineSpan(
            span,
            to: storage,
            isActiveLine: isActiveLine,
            baseFontSize: baseFontSize,
            preserveBold: preserveBold,
            theme: theme,
            hiddenFont: hiddenFont,
            monoFont: monoFont
        )
    }

    private static func parseFenceLanguage(from rawLine: String) -> String {
        MacLiveMarkdownInlineStyler.parseFenceLanguage(from: rawLine)
    }

    private static func fenceLanguageRange(in rawLine: String, lineLocation: Int) -> NSRange? {
        MacLiveMarkdownInlineStyler.fenceLanguageRange(in: rawLine, lineLocation: lineLocation)
    }

    private static func makeBodyFont(size: CGFloat, serif: Bool, bold: Bool, italic: Bool) -> NSFont {
        LiveMarkdownFontCache.bodyFont(size: size, serif: serif, bold: bold, italic: italic)
    }
}

enum MacLiveMarkdownInlineStyler {
    static func applyInlineSpan(
        _ span: LeafspanLiveMarkdownInlineSpan,
        to storage: NSTextStorage,
        isActiveLine: Bool,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont,
        monoFont: NSFont
    ) {
        let spanMonoFont = baseFontSize > theme.bodyFontSize
            ? MacLiveMarkdownStyler.cachedMonoFont(size: max(12, baseFontSize - 1.5), weight: preserveBold ? .semibold : .regular)
            : monoFont
        func styleMarker(_ range: NSRange) {
            if isActiveLine {
                storage.addAttributes([.font: spanMonoFont, .foregroundColor: theme.syntaxRevealColor], range: range)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: range)
            }
        }

        switch span {
        case .bold(let content, let lead, let trail):
            applyFontTrait(.boldFontMask, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, theme: theme)
            styleMarker(lead); styleMarker(trail)
        case .italic(let content, let lead, let trail):
            applyFontTrait(.italicFontMask, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, theme: theme)
            styleMarker(lead); styleMarker(trail)
        case .boldItalic(let content, let lead, let trail):
            storage.addAttribute(.font, value: LiveMarkdownFontCache.bodyFont(size: baseFontSize, serif: theme.useSerifFont, bold: true, italic: true), range: content)
            styleMarker(lead); styleMarker(trail)
        case .strikethrough(let content, let lead, let trail):
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: theme.mutedInkColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .highlight(let content, let lead, let trail):
            storage.addAttribute(.backgroundColor, value: theme.highlightBackgroundColor, range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineCode(let content, let lead, let trail):
            storage.addAttributes([.font: spanMonoFont, .foregroundColor: theme.codeTextColor, .leafspanInlineCodeBackground: theme.codeBackgroundColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineMath(let content, let lead, let trail):
            let mathFont = LiveMarkdownFontCache.bodyFont(size: baseFontSize, serif: true, bold: preserveBold, italic: true)
            storage.addAttributes([.font: mathFont, .foregroundColor: theme.inkColor, .leafspanInlineCodeBackground: theme.codeBackgroundColor.withAlphaComponent(0.28)], range: content)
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
            storage.addAttributes(LiveMarkdownLinkStyleHelper.attributes(forURLString: urlString, theme: theme), range: label)
            styleMarker(lead); styleMarker(trail)
        case .wikiLink(let label, let target, let lead, let trail):
            storage.addAttributes(LiveMarkdownLinkStyleHelper.wikiLinkAttributes(forTarget: target, theme: theme), range: label)
            styleMarker(lead); styleMarker(trail)
        case .footnoteReference(let label, let lead, let trail):
            let fnFont = NSFont.systemFont(ofSize: max(10, baseFontSize - 4), weight: .semibold)
            storage.addAttributes([
                .font: fnFont,
                .foregroundColor: theme.accentColor,
                .baselineOffset: 4
            ], range: label)
            styleMarker(lead); styleMarker(trail)
        }
    }

    static func parseFenceLanguage(from rawLine: String) -> String {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.drop(while: { $0 == "`" || $0 == "~" })
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map { String($0).lowercased() } ?? ""
    }

    static func fenceLanguageRange(in rawLine: String, lineLocation: Int) -> NSRange? {
        let ns = rawLine as NSString
        var idx = 0
        while idx < ns.length {
            let ch = ns.character(at: idx)
            if ch == 32 || ch == 9 || ch == 96 || ch == 126 { idx += 1 } else { break }
        }
        var end = ns.length
        while end > idx {
            let ch = ns.character(at: end - 1)
            if ch == 32 || ch == 9 || ch == 10 || ch == 13 { end -= 1 } else { break }
        }
        guard end > idx else { return nil }
        return NSRange(location: lineLocation + idx, length: end - idx)
    }

    private static func applyFontTrait(
        _ trait: NSFontTraitMask,
        to content: NSRange,
        in storage: NSTextStorage,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: LeafspanLiveMarkdownTheme
    ) {
        guard content.location >= 0, content.length > 0, NSMaxRange(content) <= storage.length else { return }
        let unstyledFont = LiveMarkdownFontCache.bodyFont(
            size: baseFontSize,
            serif: theme.useSerifFont,
            bold: preserveBold,
            italic: false
        )
        var effective = NSRange(location: 0, length: 0)
        if let firstFont = storage.attribute(.font, at: content.location, longestEffectiveRange: &effective, in: content) as? NSFont,
           effective == content,
           firstFont === unstyledFont {
            let resolved = LiveMarkdownFontCache.bodyFont(
                size: baseFontSize,
                serif: theme.useSerifFont,
                bold: preserveBold || trait == .boldFontMask,
                italic: trait == .italicFontMask
            )
            storage.addAttribute(.font, value: resolved, range: content)
            return
        }
        var updates: [(NSRange, Bool, Bool)] = []
        storage.enumerateAttribute(.font, in: content, options: []) { value, subrange, _ in
            if let currentFont = value as? NSFont, currentFont === unstyledFont {
                updates.append((subrange, preserveBold || trait == .boldFontMask, trait == .italicFontMask))
                return
            }
            let traits = (value as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            let bold = preserveBold || trait == .boldFontMask || traits.contains(.boldFontMask)
            let italic = trait == .italicFontMask || traits.contains(.italicFontMask)
            updates.append((subrange, bold, italic))
        }
        for (subrange, bold, italic) in updates {
            storage.addAttribute(.font, value: LiveMarkdownFontCache.bodyFont(size: baseFontSize, serif: theme.useSerifFont, bold: bold, italic: italic), range: subrange)
        }
    }
}
