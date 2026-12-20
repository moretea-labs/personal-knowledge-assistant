import Foundation

/// Configuration for rendering a Leafspan Markdown note into standalone HTML / print-ready PDF.
public struct LeafspanMarkdownExportOptions: Sendable {
    public let title: String
    public let theme: LeafspanCommunityTheme?
    public let isDark: Bool
    public let documentBaseURL: URL?
    public let richAssetsDirectory: URL?
    public let inlineRichAssets: Bool

    public init(
        title: String,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        documentBaseURL: URL? = nil,
        richAssetsDirectory: URL? = LeafspanRichRenderAssets.directoryURL,
        inlineRichAssets: Bool = false
    ) {
        self.title = title
        self.theme = theme
        self.isDark = isDark
        self.documentBaseURL = documentBaseURL
        self.richAssetsDirectory = richAssetsDirectory
        self.inlineRichAssets = inlineRichAssets
    }
}

/// Converts Leafspan Markdown (including GFM tables, task lists, reference-style PDF citations,
/// `[[wikilinks]]`, KaTeX math, and Mermaid diagrams) into clean, self-contained HTML styled
/// with the active `LeafspanCommunityTheme` and print-ready `@page` CSS.
public enum LeafspanMarkdownHTMLExporter {
    public static func renderHTML(
        markdown: String,
        options: LeafspanMarkdownExportOptions
    ) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let (frontmatter, bodyWithoutFM) = extractFrontmatter(from: normalized)
        let (referenceMap, bodyClean) = extractReferenceDefinitions(from: bodyWithoutFM)
        let rendered = renderBlocks(bodyClean, references: referenceMap, baseURL: options.documentBaseURL)

        let bgHex = resolveColor(options.theme?.colors.canvas, isDark: options.isDark, fallback: options.isDark ? "#111318" : "#FFFFFF")
        let surfaceHex = resolveColor(options.theme?.colors.codeBackground, isDark: options.isDark, fallback: options.isDark ? "#1B1F27" : "#F6F8FA")
        let inkHex = resolveColor(options.theme?.colors.ink, isDark: options.isDark, fallback: options.isDark ? "#E6E8EC" : "#1F2328")
        let mutedHex = options.isDark ? "#9AA4B2" : "#59636E"
        let accentHex = resolveColor(options.theme?.chrome?.accent ?? options.theme?.colors.link, isDark: options.isDark, fallback: options.isDark ? "#7AA2F7" : "#2E7DE9")
        let hairlineHex = options.isDark ? "#2D333B" : "#D8DEE4" 

        let richHead = buildRichAssetsHead(
            hasMath: rendered.hasMath,
            hasMermaid: rendered.hasMermaid,
            directory: options.richAssetsDirectory,
            inline: options.inlineRichAssets
        )
        let richScript = buildRichRenderScript(
            hasMath: rendered.hasMath,
            hasMermaid: rendered.hasMermaid,
            isDark: options.isDark,
            inkHex: inkHex,
            accentHex: accentHex,
            surfaceHex: surfaceHex
        )

        let metaBanner = renderFrontmatterBanner(frontmatter)
        let safeTitle = escapeHTML(options.title.isEmpty ? "Leafspan Document" : options.title)

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(safeTitle)</title>
        \(richHead)
        <style>
        :root {
          --bg: \(bgHex);
          --surface: \(surfaceHex);
          --ink: \(inkHex);
          --muted: \(mutedHex);
          --accent: \(accentHex);
          --hairline: \(hairlineHex);
        }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--ink);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", "Helvetica Neue", sans-serif;
          font-size: 15px;
          line-height: 1.72;
          -webkit-font-smoothing: antialiased;
        }
        main.leafspan-doc {
          max-width: 780px;
          margin: 0 auto;
          padding: 40px 36px 56px;
        }
        h1, h2, h3, h4, h5, h6 {
          line-height: 1.3;
          font-weight: 680;
          margin: 1.45em 0 0.55em;
          color: var(--ink);
          page-break-after: avoid;
          break-after: avoid;
        }
        h1 { font-size: 1.95em; margin-top: 0; padding-bottom: 0.3em; border-bottom: 1px solid var(--hairline); }
        h2 { font-size: 1.45em; }
        h3 { font-size: 1.2em; }
        p { margin: 0.75em 0; }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        .wikilink {
          color: var(--accent);
          background: color-mix(in srgb, var(--accent) 10%, transparent);
          padding: 1px 5px;
          border-radius: 4px;
        }
        .pdf-cite {
          font-size: 0.85em;
          font-weight: 500;
          color: var(--accent);
          background: color-mix(in srgb, var(--accent) 11%, transparent);
          padding: 1px 6px;
          border-radius: 999px;
          white-space: nowrap;
        }
        blockquote {
          margin: 1em 0;
          padding: 0.5em 1em;
          border-left: 3px solid var(--accent);
          background: var(--surface);
          border-radius: 0 8px 8px 0;
          color: var(--muted);
        }
        blockquote p { margin: 0.35em 0; }
        code {
          font-family: ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 0.88em;
          background: var(--surface);
          padding: 0.15em 0.4em;
          border-radius: 5px;
        }
        pre {
          margin: 1em 0;
          padding: 14px 16px;
          background: var(--surface);
          border: 1px solid var(--hairline);
          border-radius: 9px;
          overflow-x: auto;
          line-height: 1.5;
          break-inside: avoid;
        }
        pre code { background: transparent; padding: 0; font-size: 0.86em; }
        ul, ol { margin: 0.7em 0; padding-left: 1.65em; }
        li { margin: 0.3em 0; }
        li.task-item { list-style: none; margin-left: -1.3em; }
        li.task-item input[type="checkbox"] { margin-right: 0.5em; accent-color: var(--accent); }
        hr { border: 0; border-top: 1px solid var(--hairline); margin: 1.8em 0; }
        table {
          width: 100%;
          border-collapse: collapse;
          margin: 1.1em 0;
          font-size: 0.94em;
          break-inside: avoid;
        }
        th, td {
          border: 1px solid var(--hairline);
          padding: 8px 11px;
          text-align: left;
          vertical-align: top;
        }
        th { background: var(--surface); font-weight: 600; }
        img { max-width: 100%; height: auto; border-radius: 6px; }
        .leafspan-meta {
          display: flex;
          flex-wrap: wrap;
          gap: 8px;
          margin-bottom: 18px;
          font-size: 0.82em;
          color: var(--muted);
        }
        .leafspan-meta span {
          background: var(--surface);
          border: 1px solid var(--hairline);
          padding: 2px 9px;
          border-radius: 999px;
        }
        .leafspan-math-block {
          margin: 1.1em 0;
          padding: 10px 14px;
          text-align: center;
          overflow-x: auto;
          break-inside: avoid;
        }
        .leafspan-mermaid {
          margin: 1.2em 0;
          padding: 12px;
          background: var(--surface);
          border: 1px solid var(--hairline);
          border-radius: 10px;
          text-align: center;
          break-inside: avoid;
        }
        .leafspan-mermaid svg { max-width: 100%; height: auto; }
        \(LeafspanDiagramStyle.css(scope: ".leafspan-mermaid", inkColor: inkHex))
        @page {
          size: auto;
          margin: 18mm 16mm;
        }
        @media print {
          html, body { background: #FFFFFF; color: #1F2328; font-size: 13.5px; }
          main.leafspan-doc { max-width: none; padding: 0; }
          a { color: #1F2328; text-decoration: none; }
        }
        </style>
        </head>
        <body>
        <main class="leafspan-doc">
        \(metaBanner)
        \(rendered.html)
        </main>
        \(richScript)
        </body>
        </html>
        """
    }

    private static func resolveColor(
        _ pair: LeafspanCommunityTheme.ColorPair?,
        isDark: Bool,
        fallback: String
    ) -> String {
        guard let pair else { return fallback }
        return isDark ? pair.dark : pair.light
    }

    // MARK: - Frontmatter & Reference Definitions

    private static func extractFrontmatter(from text: String) -> ([String: String], String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return ([:], text)
        }
        var endIndex: Int?
        for i in 1..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                endIndex = i
                break
            }
        }
        guard let end = endIndex else { return ([:], text) }
        var meta: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !key.isEmpty && !val.isEmpty {
                meta[key] = val
            }
        }
        let body = lines[(end + 1)...].joined(separator: "\n")
        return (meta, body)
    }

    private static func renderFrontmatterBanner(_ meta: [String: String]) -> String {
        let keys = ["date", "author", "tags", "category"]
        let pills: [String] = keys.compactMap { key in
            guard let value = meta[key], !value.isEmpty else { return nil }
            return "<span>\(escapeHTML(key)): \(escapeHTML(value))</span>"
        }
        guard !pills.isEmpty else { return "" }
        return "<div class=\"leafspan-meta\">\(pills.joined())</div>"
    }

    private static func extractReferenceDefinitions(from text: String) -> ([String: String], String) {
        var refs: [String: String] = [:]
        var keptLines: [String] = []
        let regex = try? NSRegularExpression(pattern: #"^\s*\[([^\]]+)\]:\s*(\S+)(?:\s+.*)?$"#)
        var inFence = false

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                keptLines.append(line)
                continue
            }
            if !inFence, let regex {
                let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
                if let match = regex.firstMatch(in: line, options: [], range: nsRange),
                   let keyRange = Range(match.range(at: 1), in: line),
                   let urlRange = Range(match.range(at: 2), in: line) {
                    let key = String(line[keyRange]).lowercased()
                    let url = String(line[urlRange])
                    refs[key] = url
                    continue
                }
            }
            keptLines.append(line)
        }
        return (refs, keptLines.joined(separator: "\n"))
    }

    // MARK: - Block Renderer

    private struct BlockRenderResult {
        let html: String
        let hasMath: Bool
        let hasMermaid: Bool
    }

    private static func renderBlocks(
        _ markdown: String,
        references: [String: String],
        baseURL: URL?
    ) -> BlockRenderResult {
        let lines = markdown.components(separatedBy: "\n")
        var out: [String] = []
        var hasMath = false
        var hasMermaid = false
        var i = 0

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                out.append(consumeFencedBlock(lines: lines, index: &i, trimmed: trimmed, hasMath: &hasMath, hasMermaid: &hasMermaid))
            } else if trimmed.hasPrefix("$$") {
                hasMath = true
                out.append(consumeDisplayMathBlock(lines: lines, index: &i, trimmed: trimmed))
            } else if let heading = parseHeading(trimmed) {
                let inline = renderInline(heading.text, references: references, baseURL: baseURL)
                if inline.hasMath { hasMath = true }
                out.append("<h\(heading.level)>\(inline.html)</h\(heading.level)>")
                i += 1
            } else if trimmed.range(of: #"^(\*{3,}|-{3,}|_{3,})$"#, options: .regularExpression) != nil {
                out.append("<hr>")
                i += 1
            } else if trimmed.hasPrefix(">") {
                out.append(consumeBlockquote(lines: lines, index: &i, references: references, baseURL: baseURL, hasMath: &hasMath, hasMermaid: &hasMermaid))
            } else if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                out.append(consumeGFMTable(lines: lines, index: &i, headerLine: trimmed, references: references, baseURL: baseURL, hasMath: &hasMath))
            } else if isUnorderedListLine(trimmed) {
                out.append(consumeUnorderedList(lines: lines, index: &i, references: references, baseURL: baseURL, hasMath: &hasMath))
            } else if isOrderedListLine(trimmed) {
                out.append(consumeOrderedList(lines: lines, index: &i, references: references, baseURL: baseURL, hasMath: &hasMath))
            } else {
                out.append(consumeParagraph(lines: lines, index: &i, references: references, baseURL: baseURL, hasMath: &hasMath))
            }
        }

        return BlockRenderResult(html: out.joined(separator: "\n"), hasMath: hasMath, hasMermaid: hasMermaid)
    }

    private static func consumeFencedBlock(
        lines: [String],
        index i: inout Int,
        trimmed: String,
        hasMath: inout Bool,
        hasMermaid: inout Bool
    ) -> String {
        let fenceChar = trimmed.hasPrefix("```") ? "```" : "~~~"
        let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        var codeLines: [String] = []
        i += 1
        while i < lines.count {
            if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fenceChar) {
                i += 1
                break
            }
            codeLines.append(lines[i])
            i += 1
        }
        let code = codeLines.joined(separator: "\n")
        if let richKind = LeafspanRichBlockKind.detect(language: lang) {
            switch richKind {
            case .mermaid:
                hasMermaid = true
                return "<div class=\"leafspan-mermaid\" data-source=\"\(escapeAttribute(code))\">\(escapeHTML(code))</div>"
            case .math:
                hasMath = true
                return "<div class=\"leafspan-math-block\" data-math=\"\(escapeAttribute(code))\">\(escapeHTML(code))</div>"
            }
        }
        let cls = lang.isEmpty ? "" : " class=\"language-\(escapeAttribute(lang))\""
        return "<pre><code\(cls)>\(escapeHTML(code))</code></pre>"
    }

    private static func consumeDisplayMathBlock(
        lines: [String],
        index i: inout Int,
        trimmed: String
    ) -> String {
        if trimmed.count > 4 && trimmed.hasSuffix("$$") {
            let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            i += 1
            return "<div class=\"leafspan-math-block\" data-math=\"\(escapeAttribute(expr))\">\(escapeHTML(expr))</div>"
        }
        var mathLines: [String] = []
        let afterOpen = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        if !afterOpen.isEmpty { mathLines.append(afterOpen) }
        i += 1
        while i < lines.count {
            let cur = lines[i].trimmingCharacters(in: .whitespaces)
            if cur.hasSuffix("$$") {
                let beforeClose = String(cur.dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                i += 1
                break
            }
            mathLines.append(lines[i])
            i += 1
        }
        let expr = mathLines.joined(separator: "\n")
        return "<div class=\"leafspan-math-block\" data-math=\"\(escapeAttribute(expr))\">\(escapeHTML(expr))</div>"
    }

    private static func consumeBlockquote(
        lines: [String],
        index i: inout Int,
        references: [String: String],
        baseURL: URL?,
        hasMath: inout Bool,
        hasMermaid: inout Bool
    ) -> String {
        var quoteLines: [String] = []
        while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            var content = lines[i].trimmingCharacters(in: .whitespaces)
            content = String(content.dropFirst())
            if content.hasPrefix(" ") { content = String(content.dropFirst()) }
            quoteLines.append(content)
            i += 1
        }
        let inner = renderBlocks(quoteLines.joined(separator: "\n"), references: references, baseURL: baseURL)
        if inner.hasMath { hasMath = true }
        if inner.hasMermaid { hasMermaid = true }
        return "<blockquote>\(inner.html)</blockquote>"
    }

    private static func consumeGFMTable(
        lines: [String],
        index i: inout Int,
        headerLine: String,
        references: [String: String],
        baseURL: URL?,
        hasMath: inout Bool
    ) -> String {
        let headerCells = splitTableRow(headerLine)
        i += 2
        var bodyRows: [[String]] = []
        while i < lines.count {
            let rowTrim = lines[i].trimmingCharacters(in: .whitespaces)
            guard !rowTrim.isEmpty && rowTrim.contains("|") else { break }
            bodyRows.append(splitTableRow(rowTrim))
            i += 1
        }
        var tableHTML = "<table><thead><tr>"
        for cell in headerCells {
            let r = renderInline(cell, references: references, baseURL: baseURL)
            if r.hasMath { hasMath = true }
            tableHTML += "<th>\(r.html)</th>"
        }
        tableHTML += "</tr></thead><tbody>"
        for row in bodyRows {
            tableHTML += "<tr>"
            for colIdx in 0..<max(headerCells.count, row.count) {
                let cell = colIdx < row.count ? row[colIdx] : ""
                let r = renderInline(cell, references: references, baseURL: baseURL)
                if r.hasMath { hasMath = true }
                tableHTML += "<td>\(r.html)</td>"
            }
            tableHTML += "</tr>"
        }
        tableHTML += "</tbody></table>"
        return tableHTML
    }

    private static func consumeUnorderedList(
        lines: [String],
        index i: inout Int,
        references: [String: String],
        baseURL: URL?,
        hasMath: inout Bool
    ) -> String {
        var itemsHTML: [String] = []
        while i < lines.count && isUnorderedListLine(lines[i].trimmingCharacters(in: .whitespaces)) {
            let itemText = stripUnorderedListPrefix(lines[i].trimmingCharacters(in: .whitespaces))
            if itemText.hasPrefix("[ ] ") || itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ") {
                let checked = itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ")
                let body = String(itemText.dropFirst(4))
                let r = renderInline(body, references: references, baseURL: baseURL)
                if r.hasMath { hasMath = true }
                itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" disabled\(checked ? " checked" : "")>\(r.html)</li>")
            } else {
                let r = renderInline(itemText, references: references, baseURL: baseURL)
                if r.hasMath { hasMath = true }
                itemsHTML.append("<li>\(r.html)</li>")
            }
            i += 1
        }
        return "<ul>\(itemsHTML.joined())</ul>"
    }

    private static func consumeOrderedList(
        lines: [String],
        index i: inout Int,
        references: [String: String],
        baseURL: URL?,
        hasMath: inout Bool
    ) -> String {
        var itemsHTML: [String] = []
        var startNumber: Int?
        var activeDelimiter: Character?
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            guard let parsed = parseOrderedListLine(trimmed) else { break }
            if let existingDelim = activeDelimiter, existingDelim != parsed.delimiter {
                break
            }
            if startNumber == nil {
                startNumber = parsed.number
                activeDelimiter = parsed.delimiter
            }
            let r = renderInline(parsed.body, references: references, baseURL: baseURL)
            if r.hasMath { hasMath = true }
            itemsHTML.append("<li>\(r.html)</li>")
            i += 1
        }
        if let startNumber, startNumber != 1 {
            return "<ol start=\"\(startNumber)\">\(itemsHTML.joined())</ol>"
        }
        return "<ol>\(itemsHTML.joined())</ol>"
    }

    private static func consumeParagraph(
        lines: [String],
        index i: inout Int,
        references: [String: String],
        baseURL: URL?,
        hasMath: inout Bool
    ) -> String {
        var paraLines: [String] = []
        while i < lines.count {
            let cur = lines[i].trimmingCharacters(in: .whitespaces)
            if cur.isEmpty || cur.hasPrefix("```") || cur.hasPrefix("~~~") || cur.hasPrefix("$$")
                || cur.hasPrefix(">") || parseHeading(cur) != nil
                || isUnorderedListLine(cur) || isOrderedListLine(cur) {
                break
            }
            paraLines.append(cur)
            i += 1
        }
        let r = renderInline(paraLines.joined(separator: " "), references: references, baseURL: baseURL)
        if r.hasMath { hasMath = true }
        return "<p>\(r.html)</p>"
    }

    // MARK: - Inline Renderer

    private static func renderInline(
        _ raw: String,
        references: [String: String],
        baseURL: URL?
    ) -> (html: String, hasMath: Bool) {
        var placeholders: [String] = []
        var hasMath = false

        func stash(_ html: String) -> String {
            let idx = placeholders.count
            placeholders.append(html)
            return "\u{0000}PH\(idx)\u{0000}"
        }

        var working = raw

        // 1. Inline code spans `...`
        working = replaceRegex(working, pattern: #"`([^`\n]+)`"#) { groups in
            stash("<code>\(escapeHTML(groups[1]))</code>")
        }

        // 2. Inline math $...$ (avoiding currency like $10 and $$)
        working = replaceRegex(working, pattern: #"(?<!\\)\$(?!\s)([^$\n]+?)(?<!\s)\$"#) { groups in
            let expr = groups[1]
            // Avoid matching plain currency amounts like "$10 to $20"
            if expr.range(of: #"^\d+([.,]\d+)?$"#, options: .regularExpression) != nil {
                return "$\(expr)$"
            }
            hasMath = true
            return stash("<span class=\"leafspan-math-inline\" data-math=\"\(escapeAttribute(expr))\">\(escapeHTML(expr))</span>")
        }

        // 3. Images ![alt](src)
        working = replaceRegex(working, pattern: #"!\[([^\]]*)\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)"#) { groups in
            let alt = escapeAttribute(groups[1])
            let resolved = resolveResourceURL(groups[2], baseURL: baseURL)
            return stash("<img src=\"\(escapeAttribute(resolved))\" alt=\"\(alt)\">")
        }

        // 4. Reference-style links [label][ref] (including [p.1][pdf-1])
        working = replaceRegex(working, pattern: #"\[([^\]]+)\]\[([^\]]+)\]"#) { groups in
            let label = groups[1]
            let key = groups[2].lowercased()
            guard let target = references[key] else {
                return groups[0]
            }
            if target.lowercased().contains(".pdf") {
                return stash("<span class=\"pdf-cite\" title=\"\(escapeAttribute(target))\">↗ \(escapeHTML(label))</span>")
            }
            return stash("<a href=\"\(escapeAttribute(target))\">\(escapeHTML(label))</a>")
        }

        // 5. Inline links [label](url)
        working = replaceRegex(working, pattern: #"\[([^\]]+)\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)"#) { groups in
            let label = groups[1]
            let url = groups[2]
            if url.lowercased().contains(".pdf#page=") {
                return stash("<span class=\"pdf-cite\" title=\"\(escapeAttribute(url))\">↗ \(escapeHTML(label))</span>")
            }
            return stash("<a href=\"\(escapeAttribute(url))\">\(escapeHTML(label))</a>")
        }

        // 6. Wikilinks [[Target]] or [[Target|Alias]]
        working = replaceRegex(working, pattern: #"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#) { groups in
            let label = groups.count > 2 && !groups[2].isEmpty ? groups[2] : groups[1]
            return stash("<span class=\"wikilink\">\(escapeHTML(label))</span>")
        }

        // Escape remaining raw HTML
        working = escapeHTML(working)

        // 7. Bold, Italic, Strikethrough
        working = replaceRegex(working, pattern: #"\*\*([^\*\n]+)\*\*"#) { "<strong>\($0[1])</strong>" }
        working = replaceRegex(working, pattern: #"__([^_\n]+)__"#) { "<strong>\($0[1])</strong>" }
        working = replaceRegex(working, pattern: #"\*([^\*\n]+)\*"#) { "<em>\($0[1])</em>" }
        working = replaceRegex(working, pattern: #"~~([^~\n]+)~~"#) { "<del>\($0[1])</del>" }

        // Restore stashed HTML tokens
        for (idx, html) in placeholders.enumerated() {
            working = working.replacingOccurrences(of: "\u{0000}PH\(idx)\u{0000}", with: html)
        }
        return (working, hasMath)
    }

    // MARK: - Rich Assets & Scripts

    private static func buildRichAssetsHead(
        hasMath: Bool,
        hasMermaid: Bool,
        directory: URL?,
        inline: Bool
    ) -> String {
        guard let directory else { return "" }
        var tags: [String] = []
        if hasMath {
            let cssURL = directory.appendingPathComponent("katex.min.css")
            let jsURL = directory.appendingPathComponent("katex.min.js")
            if inline,
               let css = try? String(contentsOf: cssURL, encoding: .utf8),
               let js = try? String(contentsOf: jsURL, encoding: .utf8) {
                tags.append("<style>\(css)</style>")
                tags.append("<script>\(js)</script>")
            } else {
                tags.append("<link rel=\"stylesheet\" href=\"katex.min.css\">")
                tags.append("<script src=\"katex.min.js\"></script>")
            }
        }
        if hasMermaid {
            let mermaidURL = directory.appendingPathComponent("mermaid.min.js")
            if inline,
               let js = try? String(contentsOf: mermaidURL, encoding: .utf8) {
                tags.append("<script>\(js)</script>")
            } else {
                tags.append("<script src=\"mermaid.min.js\"></script>")
            }
        }
        return tags.joined(separator: "\n")
    }

    private static func buildRichRenderScript(
        hasMath: Bool,
        hasMermaid: Bool,
        isDark: Bool,
        inkHex: String,
        accentHex: String,
        surfaceHex: String
    ) -> String {
        guard hasMath || hasMermaid else {
            return "<script>window.__leafspanExportReady = true;</script>"
        }
        return """
        <script>
        (async () => {
          window.__leafspanExportReady = false;
          try {
            if (typeof katex !== 'undefined') {
              document.querySelectorAll('.leafspan-math-block').forEach((el) => {
                const expr = el.getAttribute('data-math') || el.textContent || '';
                katex.render(expr, el, { displayMode: true, throwOnError: false });
              });
              document.querySelectorAll('.leafspan-math-inline').forEach((el) => {
                const expr = el.getAttribute('data-math') || el.textContent || '';
                katex.render(expr, el, { displayMode: false, throwOnError: false });
              });
            }
            if (typeof mermaid !== 'undefined') {
              mermaid.initialize({
                startOnLoad: false,
                theme: '\(isDark ? "dark" : "default")',
                securityLevel: 'strict',
                themeVariables: {
                  primaryColor: '\(surfaceHex)',
                  primaryTextColor: '\(inkHex)',
                  lineColor: '\(accentHex)'
                }
              });
              const nodes = Array.from(document.querySelectorAll('.leafspan-mermaid'));
              for (let idx = 0; idx < nodes.length; idx++) {
                const el = nodes[idx];
                const src = el.getAttribute('data-source') || el.textContent || '';
                const { svg } = await mermaid.render('leafspan-m-' + idx, src);
                el.innerHTML = svg;
              }
            }
          } catch (e) {
            console.error(e);
          } finally {
            window.__leafspanExportReady = true;
          }
        })();
        </script>
        """
    }

    // MARK: - Helpers

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var count = 0
        for ch in line {
            if ch == "#" { count += 1 } else { break }
        }
        guard (1...6).contains(count) else { return nil }
        let rest = line.dropFirst(count)
        guard rest.first == " " else { return nil }
        return (count, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let stripped = trimmed.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
        return stripped.isEmpty
    }

    private static func splitTableRow(_ row: String) -> [String] {
        var trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isUnorderedListLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
    }

    private static func stripUnorderedListPrefix(_ trimmed: String) -> String {
        String(trimmed.dropFirst(2))
    }

    private static func parseOrderedListLine(_ trimmed: String) -> (number: Int, delimiter: Character, body: String)? {
        var digits = 0
        for ch in trimmed {
            if ch.isASCII && ch.isNumber { digits += 1 } else { break }
        }
        guard digits > 0, digits <= 9 else { return nil }
        let afterDigits = trimmed.dropFirst(digits)
        guard let delim = afterDigits.first, delim == "." || delim == ")",
              afterDigits.dropFirst().hasPrefix(" "),
              let number = Int(trimmed.prefix(digits)) else {
            return nil
        }
        return (number, delim, String(afterDigits.dropFirst(2)))
    }

    private static func isOrderedListLine(_ trimmed: String) -> Bool {
        parseOrderedListLine(trimmed) != nil
    }

    private static func resolveResourceURL(_ raw: String, baseURL: URL?) -> String {
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") || raw.hasPrefix("data:") || raw.hasPrefix("file://") {
            return raw
        }
        guard let baseURL else { return raw }
        let resolved = baseURL.deletingLastPathComponent().appendingPathComponent(raw).standardizedFileURL
        return resolved.absoluteString
    }

    private static func replaceRegex(
        _ input: String,
        pattern: String,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return input
        }
        let nsInput = input as NSString
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        var result = ""
        var lastEnd = 0
        for match in matches {
            let fullRange = match.range
            if fullRange.location > lastEnd {
                result += nsInput.substring(with: NSRange(location: lastEnd, length: fullRange.location - lastEnd))
            }
            var groups: [String] = []
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location == NSNotFound ? "" : nsInput.substring(with: r))
            }
            result += transform(groups)
            lastEnd = fullRange.location + fullRange.length
        }
        if lastEnd < nsInput.length {
            result += nsInput.substring(from: lastEnd)
        }
        return result
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapeAttribute(_ text: String) -> String {
        escapeHTML(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
