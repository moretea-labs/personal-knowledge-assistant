import AppKit
import LeafspanShared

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
        let baseFont = LiveMarkdownFontCache.font(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false)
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
            case .heading(let level) where level == 2 && theme.heading2RuleStyle != .none:
                presentDecorations.insert(.headingDecorations)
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

        let baseFont = LiveMarkdownFontCache.font(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false)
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
        let spanDesign: NSFontDescriptor.SystemDesign = isHeadingLine ? theme.headingDesign : theme.bodyDesign
        let spanBaseWeight: NSFont.Weight = {
            if case .heading(let level) = line.kind {
                return level <= 3 ? theme.headingWeight : .semibold
            }
            return .regular
        }()
        let spanBaseItalic: Bool = {
            if case .blockquote = line.kind { return theme.blockquoteItalic }
            return false
        }()
        for span in line.inlineSpans {
            applyInlineSpan(
                span,
                to: textStorage,
                isActiveLine: isActive,
                baseFontSize: lineFontSize,
                preserveBold: isHeadingLine,
                fontDesign: spanDesign,
                baseWeight: spanBaseWeight,
                baseItalic: spanBaseItalic,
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
            case 1: theme.heading1Scale
            case 2: theme.heading2Scale
            case 3: theme.heading3Scale
            case 4: theme.heading4Scale
            default: theme.heading5Scale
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
            let markerColor = theme.listMarkerColor ?? theme.accentColor
            let numFont = cachedMonoFont(size: theme.bodyFontSize, weight: .semibold, digits: true)
            storage.addAttributes([
                .font: numFont,
                .foregroundColor: markerColor
            ], range: prefix)
        } else {
            let markerColor = theme.listMarkerColor ?? theme.accentColor
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .leafspanBulletMarker: LiveMarkdownBulletMarker(level: levelInt, color: markerColor)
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
        var bqAttrs: [NSAttributedString.Key: Any] = [
            .paragraphStyle: p,
            .foregroundColor: theme.mutedInkColor,
            .leafspanBlockquoteBar: LiveMarkdownBlockquoteBar(
                depth: depthInt,
                color: theme.blockquoteBorderColor ?? theme.accentColor.withAlphaComponent(0.52),
                backgroundColor: theme.blockquoteBackgroundColor,
                width: theme.blockquoteRuleWidth
            )
        ]
        if theme.blockquoteItalic {
            bqAttrs[.font] = LiveMarkdownFontCache.font(
                size: theme.bodyFontSize,
                design: theme.bodyDesign,
                weight: .regular,
                italic: true
            )
        }
        storage.addAttributes(bqAttrs, range: line.lineRange)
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
            MacLiveMarkdownBlockStyler.applyCalloutHeaderStyle(line, kind: kind, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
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
            applyTableRowStyle(line, isSeparator: isSeparator, to: storage, isActive: isActive, theme: theme, monoFont: monoFont)
        case .horizontalRule:
            applyHorizontalRuleStyle(line, to: storage, isActive: isActive, theme: theme)
        case .referenceDefinition:
            applyReferenceDefinitionStyle(line, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .footnoteDefinition:
            MacLiveMarkdownBlockStyler.applyFootnoteDefinitionStyle(line, to: storage, isActive: isActive, theme: theme)
        }
    }

    private static func applyTableRowStyle(
        _ line: LeafspanLiveMarkdownLine,
        isSeparator: Bool,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        monoFont: NSFont
    ) {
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
    }

    private static func applyHorizontalRuleStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme
    ) {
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
    }

    private static func applyReferenceDefinitionStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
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
        case 1: theme.heading1Scale
        case 2: theme.heading2Scale
        case 3: theme.heading3Scale
        case 4: theme.heading4Scale
        default: theme.heading5Scale
        }
        let font = LiveMarkdownFontCache.font(
            size: (theme.bodyFontSize * scale).rounded(),
            design: theme.headingDesign,
            weight: level <= 3 ? theme.headingWeight : .semibold,
            italic: false
        )
        let before = level == 1 ? theme.headingSpacingBeforeH1 : theme.headingSpacingBeforeH2
        let after = theme.headingSpacingAfter
        let hasAccentBar = level == 2 && theme.heading2RuleStyle == .accentBar
        let extraIndent: CGFloat = hasAccentBar ? 10 : 0
        let p = cachedParagraph(key: "heading:\(level == 1 ? 1 : 2):\(theme.lineSpacing):\(Int(before)):\(Int(after)):\(hasAccentBar)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.6)
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = hasAccentBar ? max(after, 7) : (level == 2 && theme.heading2RuleStyle == .underlined ? max(after, 9) : after)
            p.firstLineHeadIndent = extraIndent
            p.headIndent = extraIndent
            return p
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.headingColor ?? theme.inkColor,
            .paragraphStyle: p
        ]
        if level == 2 && theme.heading2RuleStyle != .none {
            let decoColor = theme.heading2RuleStyle == .accentBar
                ? (theme.listMarkerColor ?? theme.accentColor)
                : (theme.headingColor ?? theme.inkColor).withAlphaComponent(0.18)
            attrs[.leafspanHeadingDecoration] = LiveMarkdownHeadingDecoration(
                style: theme.heading2RuleStyle,
                color: decoColor
            )
        }
        storage.addAttributes(attrs, range: line.lineRange)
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
        fontDesign: NSFontDescriptor.SystemDesign,
        baseWeight: NSFont.Weight,
        baseItalic: Bool,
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
            fontDesign: fontDesign,
            baseWeight: baseWeight,
            baseItalic: baseItalic,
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
