import AppKit

enum LiveMarkdownFontCache {
    private struct Key: Hashable {
        let sizeTenths: Int
        let designRaw: String
        let fontName: String
        let weightRaw: CGFloat
        let italic: Bool
    }
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [Key: NSFont] = [:]

    static func bodyFont(size: CGFloat, serif: Bool, bold: Bool, italic: Bool, fontName: String? = nil) -> NSFont {
        font(
            size: size,
            design: serif ? .serif : .default,
            weight: bold ? .semibold : .regular,
            italic: italic,
            fontName: fontName
        )
    }

    static func font(
        size: CGFloat,
        design: NSFontDescriptor.SystemDesign,
        weight: NSFont.Weight,
        italic: Bool = false,
        fontName: String? = nil
    ) -> NSFont {
        let normalizedName = fontName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = Key(
            sizeTenths: Int((size * 10).rounded()),
            designRaw: design.rawValue,
            fontName: normalizedName,
            weightRaw: weight.rawValue,
            italic: italic
        )
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let base: NSFont
        if !normalizedName.isEmpty, let custom = NSFont(name: normalizedName, size: size) {
            if weight.rawValue >= NSFont.Weight.semibold.rawValue {
                base = NSFontManager.shared.convert(custom, toHaveTrait: .boldFontMask)
            } else {
                base = custom
            }
        } else if design == .monospaced {
            base = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        } else if design != .default,
                  let desc = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(design),
                  let designed = NSFont(descriptor: desc, size: size) {
            base = designed
        } else {
            base = NSFont.systemFont(ofSize: size, weight: weight)
        }
        let resolved = italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
        lock.lock()
        if cache.count > 256 { cache.removeAll(keepingCapacity: true) }
        cache[key] = resolved
        lock.unlock()
        return resolved
    }
}

enum LiveMarkdownCodeSyntaxHighlighter {
    private static let codeKeywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "protocol", "extension",
        "import", "return", "if", "else", "guard", "switch", "case", "default",
        "for", "while", "in", "break", "continue", "async", "await", "throws",
        "throw", "try", "catch", "finally", "private", "public", "protected",
        "static", "final", "abstract", "override", "synchronized", "extends",
        "implements", "void", "boolean", "int", "long", "double", "float",
        "this", "super", "record", "sealed", "self", "nil", "true", "false",
        "init", "def", "from", "as", "with", "None", "True", "False",
        "const", "function", "export", "interface", "type", "new", "null",
        "fn", "pub", "mut", "match", "impl", "package", "go", "defer", "select",
        "SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "CREATE", "TABLE",
        "flowchart", "graph", "subgraph", "end", "sequenceDiagram", "classDiagram",
        "stateDiagram", "erDiagram", "gantt", "participant", "actor"
    ]
    private static let hashCommentLanguages: Set<String> = [
        "py", "python", "sh", "bash", "zsh", "yaml", "yml", "toml", "ruby"
    ]

    private static let liveCodeStringColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedRed: 0.54, green: 0.82, blue: 0.56, alpha: 1)
            : NSColor(calibratedRed: 0.16, green: 0.50, blue: 0.25, alpha: 1)
    }
    private static let liveCodeNumberColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedRed: 0.88, green: 0.68, blue: 0.42, alpha: 1)
            : NSColor(calibratedRed: 0.68, green: 0.38, blue: 0.10, alpha: 1)
    }

    private enum CommentStyle {
        case slash
        case hash
        case mermaid
    }

    private static func commentStyle(for language: String) -> CommentStyle {
        if language == "mermaid" { return .mermaid }
        return hashCommentLanguages.contains(language) ? .hash : .slash
    }

    @inline(__always)
    private static func isIdentStart(_ ch: unichar) -> Bool {
        (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95
    }

    @inline(__always)
    private static func isDigit(_ ch: unichar) -> Bool {
        ch >= 48 && ch <= 57
    }

    @inline(__always)
    private static func isIdentContinue(_ ch: unichar) -> Bool {
        isIdentStart(ch) || isDigit(ch)
    }

    /// Single-pass UTF-16 code-line highlighter replacing 4–5 per-line `NSRegularExpression`
    /// scans. Preserves exact string/comment precedence (comments never trigger inside
    /// strings; comments override trailing tokens) with zero regex engine overhead.
    static func apply(
        in storage: NSTextStorage,
        nsText: NSString,
        lineRange: NSRange,
        language: String,
        theme: LeafspanLiveMarkdownTheme
    ) {
        guard lineRange.length > 0, lineRange.length <= 2_000 else { return }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        let style = commentStyle(for: language)

        var idx = start
        while idx < end {
            let ch = nsText.character(at: idx)
            if isLineCommentStart(ch, at: idx, in: nsText, end: end, style: style) {
                storage.addAttribute(.foregroundColor, value: theme.mutedInkColor, range: NSRange(location: idx, length: end - idx))
                return
            }
            if ch == 34 || ch == 39 {
                idx = highlightStringOrAdvance(at: idx, quote: ch, in: nsText, end: end, storage: storage)
            } else if isIdentStart(ch) {
                idx = highlightIdentifierToken(from: idx, in: nsText, end: end, storage: storage, accentColor: theme.accentColor)
            } else if isDigit(ch) {
                idx = highlightNumericToken(from: idx, in: nsText, start: start, end: end, storage: storage)
            } else {
                idx += 1
            }
        }
    }

    private static func isLineCommentStart(
        _ ch: unichar,
        at idx: Int,
        in nsText: NSString,
        end: Int,
        style: CommentStyle
    ) -> Bool {
        switch style {
        case .slash:
            return ch == 47 && idx + 1 < end && nsText.character(at: idx + 1) == 47
        case .hash:
            return ch == 35
        case .mermaid:
            return ch == 37 && idx + 1 < end && nsText.character(at: idx + 1) == 37
        }
    }

    private static func highlightStringOrAdvance(
        at idx: Int,
        quote: unichar,
        in nsText: NSString,
        end: Int,
        storage: NSTextStorage
    ) -> Int {
        var scan = idx + 1
        while scan < end {
            let cur = nsText.character(at: scan)
            if cur == 92 { // backslash escape
                scan += 2
                continue
            }
            if cur == quote {
                let endIdx = scan + 1
                storage.addAttribute(.foregroundColor, value: liveCodeStringColor, range: NSRange(location: idx, length: endIdx - idx))
                return endIdx
            }
            scan += 1
        }
        return idx + 1
    }

    private static func highlightIdentifierToken(
        from idx: Int,
        in nsText: NSString,
        end: Int,
        storage: NSTextStorage,
        accentColor: NSColor
    ) -> Int {
        var scan = idx + 1
        while scan < end && isIdentContinue(nsText.character(at: scan)) {
            scan += 1
        }
        let tokenRange = NSRange(location: idx, length: scan - idx)
        if tokenRange.length >= 2 && tokenRange.length <= 16 {
            let token = nsText.substring(with: tokenRange)
            if codeKeywords.contains(token) {
                storage.addAttribute(.foregroundColor, value: accentColor, range: tokenRange)
            }
        }
        return scan
    }

    private static func highlightNumericToken(
        from idx: Int,
        in nsText: NSString,
        start: Int,
        end: Int,
        storage: NSTextStorage
    ) -> Int {
        let prevIsWord = idx > start && isIdentContinue(nsText.character(at: idx - 1))
        var scan = idx + 1
        while scan < end && isDigit(nsText.character(at: scan)) {
            scan += 1
        }
        if scan + 1 < end && nsText.character(at: scan) == 46 && isDigit(nsText.character(at: scan + 1)) {
            scan += 2
            while scan < end && isDigit(nsText.character(at: scan)) {
                scan += 1
            }
        }
        let nextIsWord = scan < end && isIdentContinue(nsText.character(at: scan))
        if !prevIsWord && !nextIsWord {
            storage.addAttribute(.foregroundColor, value: liveCodeNumberColor, range: NSRange(location: idx, length: scan - idx))
        }
        return scan
    }
}
