import Foundation

/// Configuration for rendering a Leafspan Markdown note into standalone HTML / print-ready PDF.
public struct LeafspanMarkdownExportOptions: Sendable {
    public let title: String
    public let theme: LeafspanCommunityTheme?
    public let isDark: Bool
    public let documentBaseURL: URL?
    public let richAssetsDirectory: URL?
    public let inlineRichAssets: Bool
    public let inlineLocalImages: Bool
    public let leafnotePreviewRenderer: (@Sendable (_ packageURL: URL, _ pageIndex: Int) -> Data?)?

    public init(
        title: String,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        documentBaseURL: URL? = nil,
        richAssetsDirectory: URL? = LeafspanRichRenderAssets.directoryURL,
        inlineRichAssets: Bool = false,
        inlineLocalImages: Bool? = nil,
        leafnotePreviewRenderer: (@Sendable (_ packageURL: URL, _ pageIndex: Int) -> Data?)? = nil
    ) {
        self.title = title
        self.theme = theme
        self.isDark = isDark
        self.documentBaseURL = documentBaseURL
        self.richAssetsDirectory = richAssetsDirectory
        self.inlineRichAssets = inlineRichAssets
        self.inlineLocalImages = inlineLocalImages ?? inlineRichAssets
        self.leafnotePreviewRenderer = leafnotePreviewRenderer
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
        let normalized = LeafspanLineEnding.normalizeToLF(markdown)

        let (frontmatter, bodyWithoutFM) = LeafspanTagAndFrontmatterParser.extractFrontmatterAndBody(from: normalized)
        let (referenceMap, bodyClean) = extractReferenceDefinitions(from: bodyWithoutFM)
        let assetInliner = options.inlineLocalImages
            ? LeafspanMarkdownHTMLAssetInliner(leafnotePreviewRenderer: options.leafnotePreviewRenderer)
            : nil
        let rendered = renderBlocks(
            bodyClean,
            references: referenceMap,
            baseURL: options.documentBaseURL,
            assetInliner: assetInliner
        )

        let themeCSS = LeafspanMarkdownHTMLThemeCSS.buildStylesheet(
            theme: options.theme,
            isDark: options.isDark
        )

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
            inkHex: themeCSS.inkHex,
            accentHex: themeCSS.accentHex,
            surfaceHex: themeCSS.surfaceHex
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
        \(themeCSS.css)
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

    // MARK: - Frontmatter & Reference Definitions

    private static func renderFrontmatterBanner(_ frontmatter: LeafspanFrontmatter?) -> String {
        guard let frontmatter else { return "" }
        let keys = ["date", "author", "tags", "category"]
        let pills: [String] = keys.compactMap { key in
            let values = frontmatter.values(forKey: key)
            guard !values.isEmpty else { return nil }
            let joined = values.joined(separator: ", ")
            guard !joined.isEmpty else { return nil }
            return "<span>\(escapeHTML(key)): \(escapeHTML(joined))</span>"
        }
        guard !pills.isEmpty else { return "" }
        return "<div class=\"leafspan-meta\">\(pills.joined())</div>"
    }

    private static func extractReferenceDefinitions(from text: String) -> ([String: String], String) {
        var refs: [String: String] = [:]
        var keptLines: [String] = []
        let regex = try? NSRegularExpression(pattern: #"^\s{0,3}\[([^\]]+)\]:\s*(?:<([^>\n]+)>|(\S+))(?:\s+.*)?$"#)
        var activeFence: LeafspanPreviewCodeFence?

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = activeFence {
                if fence.isClosed(by: trimmed) {
                    activeFence = nil
                }
                keptLines.append(line)
                continue
            }
            if let opening = LeafspanPreviewCodeFence.parse(trimmed) {
                activeFence = opening
                keptLines.append(line)
                continue
            }
            if let regex {
                let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
                if let match = regex.firstMatch(in: line, options: [], range: nsRange),
                   let keyRange = Range(match.range(at: 1), in: line) {
                    let angleRange = Range(match.range(at: 2), in: line)
                    let plainRange = Range(match.range(at: 3), in: line)
                    if let targetRange = angleRange ?? plainRange {
                        let key = String(line[keyRange]).trimmingCharacters(in: .whitespaces).lowercased()
                        let url = String(line[targetRange])
                        if !key.isEmpty && !url.isEmpty {
                            refs[key] = url
                            continue
                        }
                    }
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
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?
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

            if let fence = LeafspanPreviewCodeFence.parse(trimmed) {
                out.append(consumeFencedBlock(lines: lines, index: &i, openingFence: fence, hasMath: &hasMath, hasMermaid: &hasMermaid))
            } else if canConsumeDisplayMathBlock(lines: lines, at: i, trimmed: trimmed) {
                hasMath = true
                out.append(consumeDisplayMathBlock(lines: lines, index: &i, trimmed: trimmed))
            } else if let heading = parseHeading(trimmed) {
                let inline = renderInline(heading.text, references: references, baseURL: baseURL, assetInliner: assetInliner)
                if inline.hasMath { hasMath = true }
                out.append("<h\(heading.level)>\(inline.html)</h\(heading.level)>")
                i += 1
            } else if isHorizontalRule(trimmed) {
                out.append("<hr>")
                i += 1
            } else if trimmed.hasPrefix(">") {
                out.append(consumeBlockquote(lines: lines, index: &i, references: references, baseURL: baseURL, assetInliner: assetInliner, hasMath: &hasMath, hasMermaid: &hasMermaid))
            } else if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                out.append(consumeGFMTable(lines: lines, index: &i, headerLine: trimmed, references: references, baseURL: baseURL, assetInliner: assetInliner, hasMath: &hasMath))
            } else if isUnorderedListLine(trimmed) {
                out.append(consumeUnorderedList(lines: lines, index: &i, references: references, baseURL: baseURL, assetInliner: assetInliner, hasMath: &hasMath))
            } else if isOrderedListLine(trimmed) {
                out.append(consumeOrderedList(lines: lines, index: &i, references: references, baseURL: baseURL, assetInliner: assetInliner, hasMath: &hasMath))
            } else {
                out.append(consumeParagraph(lines: lines, index: &i, references: references, baseURL: baseURL, assetInliner: assetInliner, hasMath: &hasMath))
            }
        }

        return BlockRenderResult(html: out.joined(separator: "\n"), hasMath: hasMath, hasMermaid: hasMermaid)
    }

    private static func consumeFencedBlock(
        lines: [String],
        index i: inout Int,
        openingFence: LeafspanPreviewCodeFence,
        hasMath: inout Bool,
        hasMermaid: inout Bool
    ) -> String {
        let lang = openingFence.language
        var codeLines: [String] = []
        i += 1
        while i < lines.count {
            if openingFence.isClosed(by: lines[i].trimmingCharacters(in: .whitespaces)) {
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

    private static func canConsumeDisplayMathBlock(
        lines: [String],
        at index: Int,
        trimmed: String
    ) -> Bool {
        guard trimmed.hasPrefix("$$") else { return false }
        if trimmed == "$$$$" { return true }
        if trimmed.count > 4 && trimmed.hasSuffix("$$") {
            let inner = String(trimmed.dropFirst(2).dropLast(2))
            return !inner.contains("$$")
        }
        var fence: LeafspanPreviewCodeFence?
        for scan in (index + 1)..<lines.count {
            let scanTrimmed = lines[scan].trimmingCharacters(in: .whitespaces)
            if let parsed = LeafspanPreviewCodeFence.parse(scanTrimmed) {
                if let active = fence {
                    if active.isClosed(by: scanTrimmed) { fence = nil }
                } else {
                    fence = parsed
                }
                continue
            }
            if fence == nil && scanTrimmed.hasSuffix("$$") {
                return true
            }
        }
        return false
    }

    private static func consumeDisplayMathBlock(
        lines: [String],
        index i: inout Int,
        trimmed: String
    ) -> String {
        if trimmed == "$$$$" {
            i += 1
            return "<div class=\"leafspan-math-block\" data-math=\"\"></div>"
        }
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
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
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
        if let first = quoteLines.first,
           let callout = parseCalloutHeader(first) {
            let titleText = callout.customTitle.isEmpty ? callout.displayTitle : callout.customTitle
            let titleRendered = renderInline(titleText, references: references, baseURL: baseURL, assetInliner: assetInliner)
            if titleRendered.hasMath { hasMath = true }

            let bodySource = quoteLines.dropFirst().joined(separator: "\n")
            let bodyRendered = renderBlocks(bodySource, references: references, baseURL: baseURL, assetInliner: assetInliner)
            if bodyRendered.hasMath { hasMath = true }
            if bodyRendered.hasMermaid { hasMermaid = true }

            let classes = "leafspan-callout leafspan-callout-\(callout.kind.rawValue)"
            let dataAttr = "data-callout-kind=\"\(escapeAttribute(callout.rawType))\""
            let bodyHTML = bodyRendered.html.isEmpty
                ? ""
                : "<div class=\"leafspan-callout-body\">\(bodyRendered.html)</div>"

            if let isOpen = callout.isOpen {
                let openAttr = isOpen ? " open" : ""
                return "<details class=\"\(classes)\" \(dataAttr)\(openAttr)><summary class=\"leafspan-callout-title\">\(titleRendered.html)</summary>\(bodyHTML)</details>"
            }
            return "<aside class=\"\(classes)\" \(dataAttr) role=\"note\"><div class=\"leafspan-callout-title\">\(titleRendered.html)</div>\(bodyHTML)</aside>"
        }
        let inner = renderBlocks(quoteLines.joined(separator: "\n"), references: references, baseURL: baseURL, assetInliner: assetInliner)
        if inner.hasMath { hasMath = true }
        if inner.hasMermaid { hasMermaid = true }
        return "<blockquote>\(inner.html)</blockquote>"
    }

    private struct ParsedCalloutHeader {
        let kind: LeafspanCalloutKind
        let rawType: String
        let displayTitle: String
        let customTitle: String
        let isOpen: Bool?
    }

    private static let calloutHeaderRegex = try? NSRegularExpression(
        pattern: #"^\[!([A-Za-z0-9_-]+)\]([+-])?(?:[ \t]+(.*))?$"#
    )

    private static func parseCalloutHeader(_ line: String) -> ParsedCalloutHeader? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let regex = calloutHeaderRegex else { return nil }
        let ns = trimmed as NSString
        guard let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let rawType = ns.substring(with: match.range(at: 1)).lowercased()
        guard let kind = mapCalloutKind(rawType) else { return nil }
        let foldRange = match.range(at: 2)
        let isOpen: Bool?
        if foldRange.location != NSNotFound {
            let token = ns.substring(with: foldRange)
            isOpen = token == "+"
        } else {
            isOpen = nil
        }
        let titleRange = match.range(at: 3)
        let customTitle = titleRange.location != NSNotFound
            ? ns.substring(with: titleRange).trimmingCharacters(in: .whitespaces)
            : ""
        let displayTitle = rawType.prefix(1).uppercased() + rawType.dropFirst()
        return ParsedCalloutHeader(
            kind: kind,
            rawType: rawType,
            displayTitle: displayTitle,
            customTitle: customTitle,
            isOpen: isOpen
        )
    }

    private static func mapCalloutKind(_ rawType: String) -> LeafspanCalloutKind? {
        if let direct = LeafspanCalloutKind(rawValue: rawType) {
            return direct
        }
        switch rawType {
        case "info", "abstract", "summary", "tldr":
            return .note
        case "hint", "success", "check", "done":
            return .tip
        case "attention":
            return .warning
        case "danger", "error", "bug", "failure", "fail", "missing":
            return .caution
        default:
            return nil
        }
    }

    private static func consumeGFMTable(
        lines: [String],
        index i: inout Int,
        headerLine: String,
        references: [String: String],
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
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
            let r = renderInline(cell, references: references, baseURL: baseURL, assetInliner: assetInliner)
            if r.hasMath { hasMath = true }
            tableHTML += "<th>\(r.html)</th>"
        }
        tableHTML += "</tr></thead><tbody>"
        for row in bodyRows {
            tableHTML += "<tr>"
            for colIdx in 0..<max(headerCells.count, row.count) {
                let cell = colIdx < row.count ? row[colIdx] : ""
                let r = renderInline(cell, references: references, baseURL: baseURL, assetInliner: assetInliner)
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
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
        hasMath: inout Bool
    ) -> String {
        var itemsHTML: [String] = []
        while i < lines.count && isUnorderedListLine(lines[i].trimmingCharacters(in: .whitespaces)) {
            let itemText = stripUnorderedListPrefix(lines[i].trimmingCharacters(in: .whitespaces))
            if itemText.hasPrefix("[ ] ") || itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ") {
                let checked = itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ")
                let body = String(itemText.dropFirst(4))
                let r = renderInline(body, references: references, baseURL: baseURL, assetInliner: assetInliner)
                if r.hasMath { hasMath = true }
                itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" disabled\(checked ? " checked" : "")>\(r.html)</li>")
            } else {
                let r = renderInline(itemText, references: references, baseURL: baseURL, assetInliner: assetInliner)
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
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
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
            let r = renderInline(parsed.body, references: references, baseURL: baseURL, assetInliner: assetInliner)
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
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
        hasMath: inout Bool
    ) -> String {
        var paraLines: [String] = []
        while i < lines.count {
            let cur = lines[i].trimmingCharacters(in: .whitespaces)
            if cur.isEmpty || LeafspanPreviewCodeFence.parse(cur) != nil || canConsumeDisplayMathBlock(lines: lines, at: i, trimmed: cur)
                || cur.hasPrefix(">") || parseHeading(cur) != nil
                || isHorizontalRule(cur)
                || (cur.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1]))
                || isUnorderedListLine(cur) || isOrderedListLine(cur) {
                break
            }
            paraLines.append(cur)
            i += 1
        }
        let r = renderInline(paraLines.joined(separator: " "), references: references, baseURL: baseURL, assetInliner: assetInliner)
        if r.hasMath { hasMath = true }
        return "<p>\(r.html)</p>"
    }

    // MARK: - Inline Renderer

    private static func renderInline(
        _ raw: String,
        references: [String: String],
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?
    ) -> (html: String, hasMath: Bool) {
        LeafspanMarkdownHTMLInlineRenderer.renderInline(
            raw,
            references: references,
            baseURL: baseURL,
            assetInliner: assetInliner
        )
    }

    private static func escapeHTML(_ text: String) -> String {
        LeafspanMarkdownHTMLInlineRenderer.escapeHTML(text)
    }

    private static func escapeAttribute(_ text: String) -> String {
        LeafspanMarkdownHTMLInlineRenderer.escapeAttribute(text)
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
                tags.append("<style>\(escapeInlineRawText(css, tag: "style"))</style>")
                tags.append("<script>\(escapeInlineRawText(js, tag: "script"))</script>")
            } else {
                tags.append("<link rel=\"stylesheet\" href=\"katex.min.css\">")
                tags.append("<script src=\"katex.min.js\"></script>")
            }
        }
        if hasMermaid {
            let mermaidURL = directory.appendingPathComponent("mermaid.min.js")
            if inline,
               let js = try? String(contentsOf: mermaidURL, encoding: .utf8) {
                tags.append("<script>\(escapeInlineRawText(js, tag: "script"))</script>")
            } else {
                tags.append("<script src=\"mermaid.min.js\"></script>")
            }
        }
        return tags.joined(separator: "\n")
    }

    private static func escapeInlineRawText(_ raw: String, tag: String) -> String {
        raw.replacingOccurrences(of: "</\(tag)", with: "<\\/\(tag)", options: .caseInsensitive)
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
                katex.render(expr, el, { displayMode: true, throwOnError: false, trust: false });
              });
              document.querySelectorAll('.leafspan-math-inline').forEach((el) => {
                const expr = el.getAttribute('data-math') || el.textContent || '';
                katex.render(expr, el, { displayMode: false, throwOnError: false, trust: false });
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
                try {
                  const { svg } = await mermaid.render('leafspan-m-' + idx, src);
                  el.innerHTML = svg;
                } catch (diagramErr) {
                  console.error(diagramErr);
                }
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

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        trimmed.range(of: #"^(\*{3,}|-{3,}|_{3,})$"#, options: .regularExpression) != nil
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
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in trimmed {
            if escaped {
                current.append(ch == "|" ? "|" : "\\\(ch)")
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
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
}
