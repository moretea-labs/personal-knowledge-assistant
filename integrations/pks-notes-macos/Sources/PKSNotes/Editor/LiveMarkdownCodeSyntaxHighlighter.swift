import AppKit

enum LiveMarkdownFontCache {
    private struct Key: Hashable {
        let sizeTenths: Int
        let serif: Bool
        let bold: Bool
        let italic: Bool
    }
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [Key: NSFont] = [:]

    static func bodyFont(size: CGFloat, serif: Bool, bold: Bool, italic: Bool) -> NSFont {
        let key = Key(sizeTenths: Int((size * 10).rounded()), serif: serif, bold: bold, italic: italic)
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let base: NSFont
        if serif, let serifDesc = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif),
           let serifFont = NSFont(descriptor: serifDesc, size: size) {
            base = serifFont
        } else {
            base = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        }
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        let resolved = traits.isEmpty ? base : NSFontManager.shared.convert(base, toHaveTrait: traits)
        lock.lock()
        if cache.count > 128 { cache.removeAll(keepingCapacity: true) }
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

            // Line comments (//, #, %%) consume the rest of the line.
            if (style == .slash && ch == 47 && idx + 1 < end && nsText.character(at: idx + 1) == 47)
                || (style == .hash && ch == 35)
                || (style == .mermaid && ch == 37 && idx + 1 < end && nsText.character(at: idx + 1) == 37) {
                storage.addAttribute(
                    .foregroundColor,
                    value: theme.mutedInkColor,
                    range: NSRange(location: idx, length: end - idx)
                )
                return
            }

            // Quoted string literal ("..." or '...').
            if ch == 34 || ch == 39 {
                let quote = ch
                var scan = idx + 1
                var closed = false
                while scan < end {
                    let cur = nsText.character(at: scan)
                    if cur == 92 { // backslash escape
                        scan += 2
                        continue
                    }
                    if cur == quote {
                        scan += 1
                        closed = true
                        break
                    }
                    scan += 1
                }
                if closed {
                    storage.addAttribute(
                        .foregroundColor,
                        value: liveCodeStringColor,
                        range: NSRange(location: idx, length: scan - idx)
                    )
                    idx = scan
                    continue
                }
                idx += 1
                continue
            }

            // Identifier / keyword token.
            if isIdentStart(ch) {
                var scan = idx + 1
                while scan < end && isIdentContinue(nsText.character(at: scan)) {
                    scan += 1
                }
                let tokenRange = NSRange(location: idx, length: scan - idx)
                if tokenRange.length >= 2 && tokenRange.length <= 16 {
                    let token = nsText.substring(with: tokenRange)
                    if codeKeywords.contains(token) {
                        storage.addAttribute(.foregroundColor, value: theme.accentColor, range: tokenRange)
                    }
                }
                idx = scan
                continue
            }

            // Numeric literal (\b\d+(?:\.\d+)?\b).
            if isDigit(ch) {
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
                    storage.addAttribute(
                        .foregroundColor,
                        value: liveCodeNumberColor,
                        range: NSRange(location: idx, length: scan - idx)
                    )
                }
                idx = scan
                continue
            }

            idx += 1
        }
    }
}
