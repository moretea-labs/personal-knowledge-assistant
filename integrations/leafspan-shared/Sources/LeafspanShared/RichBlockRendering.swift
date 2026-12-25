import Foundation

public enum LeafspanRichBlockKind: String, Equatable, Sendable {
    case mermaid
    case math

    public static func detect(language: String?) -> Self? {
        let value = (language ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch value {
        case "mermaid":
            return .mermaid
        case "leafspan-math", "math", "latex", "tex", "katex":
            return .math
        default:
            return nil
        }
    }
}

public enum LeafspanRichBlockInteractionMode: String, Equatable, Sendable {
    case embedded
    case interactive
}

public struct LeafspanRichRenderPalette: Equatable, Sendable {
    public let isDark: Bool
    public let inkHex: String
    public let accentHex: String
    public let backgroundHex: String
    public let canvasHex: String

    public init(
        isDark: Bool,
        inkHex: String,
        accentHex: String,
        backgroundHex: String,
        canvasHex: String
    ) {
        self.isDark = isDark
        self.inkHex = inkHex
        self.accentHex = accentHex
        self.backgroundHex = backgroundHex
        self.canvasHex = canvasHex
    }

    public static let light = LeafspanRichRenderPalette(
        isDark: false,
        inkHex: "#22262C",
        accentHex: "#2E7DE9",
        backgroundHex: "#F3F5F7",
        canvasHex: "#FFFFFF"
    )

    public static let dark = LeafspanRichRenderPalette(
        isDark: true,
        inkHex: "#E6E8EC",
        accentHex: "#7AA2F7",
        backgroundHex: "#22252C",
        canvasHex: "#111318"
    )
}

public enum LeafspanDiagramStyle {
    /// One visual specification for Mermaid in both the live WebView and
    /// standalone SVG export. Only selector scoping changes between surfaces.
    public static func css(scope: String = "", inkColor: String) -> String {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = trimmed.isEmpty ? "" : trimmed + " "
        let safeInkColor = sanitizedCSSColor(inkColor, fallback: LeafspanRichRenderPalette.light.inkHex)
        func selector(_ value: String) -> String { prefix + value }

        return """
        \(selector(".node rect")) { rx: 10px; ry: 10px; }
        \(selector(".node rect")),
        \(selector(".node polygon")),
        \(selector(".node path")) {
          stroke-width: 1px !important;
        }
        \(selector(".flowchart-link")),
        \(selector(".edgePath path")) {
          stroke-width: 1.2px !important;
          opacity: 0.78 !important;
        }
        \(selector("marker path")),
        \(selector(".marker")) {
          opacity: 0.82 !important;
        }
        \(selector(".nodeLabel")),
        \(selector(".node .label")),
        \(selector(".node foreignObject div")) {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif !important;
          font-size: 13px !important;
          font-weight: 500 !important;
          letter-spacing: -0.01em;
          color: \(safeInkColor) !important;
        }
        \(selector("text.nodeLabel")) {
          fill: \(safeInkColor) !important;
        }
        \(selector("svg")) {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        }
        \(selector(".edgeLabel")),
        \(selector(".edgeLabel p")),
        \(selector(".edgeLabel span")),
        \(selector(".edgeLabel div")) {
          background: transparent !important;
          background-color: transparent !important;
          color: \(safeInkColor) !important;
        }
        \(selector(".edgeLabel rect")) {
          fill: transparent !important;
          stroke: none !important;
          opacity: 0 !important;
        }
        \(selector(".cluster rect")) {
          fill: transparent !important;
          stroke-dasharray: 3 4;
          stroke-width: 0.75px !important;
        }
        """
    }
}

public enum LeafspanRichRenderAssets {
    public static var directoryURL: URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.resourceURL?
            .appendingPathComponent("RichRender", isDirectory: true),
           FileManager.default.fileExists(
                atPath: url.appendingPathComponent("mermaid.min.js").path
           ) {
            return url
        }
        #endif
        return nil
    }
}

public enum LeafspanRichRenderHTML {
    public static func document(
        kind: LeafspanRichBlockKind,
        source: String,
        palette: LeafspanRichRenderPalette,
        interactionMode: LeafspanRichBlockInteractionMode = .embedded
    ) -> String {
        switch kind {
        case .math:
            return mathDocument(source: source, palette: palette)
        case .mermaid:
            return mermaidDocument(
                source: source,
                palette: palette,
                interactionMode: interactionMode
            )
        }
    }

    private static func mathDocument(
        source: String,
        palette: LeafspanRichRenderPalette
    ) -> String {
        let escaped = jsonEscaped(source)
        let fallback = palette.isDark ? LeafspanRichRenderPalette.dark : .light
        let inkHex = sanitizedHexColor(palette.inkHex, fallback: fallback.inkHex)
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <link rel="stylesheet" href="katex.min.css">
        <script src="katex.min.js"></script>
        <style>
          html, body {
            margin: 0; padding: 0;
            background: transparent;
            color: \(inkHex);
            overflow-x: auto; overflow-y: hidden;
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
          }
          #root {
            box-sizing: border-box;
            padding: 14px 18px;
            width: max-content;
            min-width: 100%;
            display: flex;
            justify-content: center;
            align-items: center;
            min-height: 28px;
          }
          .katex-display { margin: 0 !important; }
          .katex { font-size: 1.18em; color: \(inkHex); }
          .err {
            font-family: ui-monospace, SFMono-Regular, monospace;
            font-size: 12px;
            color: #E05A5A;
            white-space: pre-wrap;
          }
        </style>
        </head>
        <body>
        <div id="root"></div>
        <script>
          const expr = \(escaped);
          const root = document.getElementById('root');
          try {
            if (typeof katex === 'undefined') {
              throw new Error('KaTeX runtime unavailable');
            }
            katex.render(expr, root, {
              displayMode: true,
              throwOnError: false,
              strict: false,
              trust: false
            });
          } catch (e) {
            const err = document.createElement('div');
            err.className = 'err';
            err.textContent = String(e);
            root.replaceChildren(err);
          }
          function report() {
            const h = Math.ceil(
              document.getElementById('root').getBoundingClientRect().height
            );
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.leafspanHeight) {
              window.webkit.messageHandlers.leafspanHeight.postMessage(h);
            }
          }
          if (typeof ResizeObserver !== 'undefined') {
            new ResizeObserver(report).observe(root);
          }
          report();
          if (document.fonts && document.fonts.ready) {
            document.fonts.ready.then(report);
          }
          setTimeout(report, 120);
        </script>
        </body>
        </html>
        """
    }

    private static func mermaidDocument(
        source: String,
        palette: LeafspanRichRenderPalette,
        interactionMode: LeafspanRichBlockInteractionMode
    ) -> String {
        let escaped = jsonEscaped(source)
        let fallback = palette.isDark ? LeafspanRichRenderPalette.dark : .light
        let inkHex = sanitizedHexColor(palette.inkHex, fallback: fallback.inkHex)
        let canvasHex = sanitizedHexColor(palette.canvasHex, fallback: fallback.canvasHex)
        let backgroundHex = sanitizedHexColor(palette.backgroundHex, fallback: fallback.backgroundHex)
        let nodeBackground = palette.isDark ? "#1E2A3D" : "#EBF3FD"
        let border = palette.isDark ? "#3B4F6B" : "#C5D7EC"
        let edge = palette.isDark ? "#9AA8BE" : "#5F6C7B"
        let interactive = interactionMode == .interactive
        let overflowY = interactive ? "auto" : "hidden"
        let svgMaxWidth = interactive ? "none" : "100%"
        let useMaxWidth = interactive ? "false" : "true"
        let rootPadding = interactive ? "34px 42px" : "18px 14px"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <script src="mermaid.min.js"></script>
        <style>
          html, body {
            margin: 0; padding: 0;
            background: \(canvasHex);
            color: \(inkHex);
            overflow-x: auto; overflow-y: \(overflowY);
            font-family: -apple-system, BlinkMacSystemFont,
              "SF Pro Text", sans-serif;
          }
          #root {
            box-sizing: border-box;
            padding: \(rootPadding);
            background: \(canvasHex);
            width: max-content;
            min-width: 100%;
            display: flex;
            justify-content: center;
            justify-content: safe center;
            align-items: flex-start;
          }
          #root svg {
            flex: 0 0 auto;
            max-width: \(svgMaxWidth);
            height: auto;
            overflow: visible;
          }
          \(LeafspanDiagramStyle.css(scope: "#root", inkColor: inkHex))
          .err {
            font-family: ui-monospace, SFMono-Regular, monospace;
            font-size: 12px;
            color: #E05A5A;
            white-space: pre-wrap;
            width: 100%;
          }
        </style>
        </head>
        <body>
        <div id="root"></div>
        <script>
          const src = \(escaped);
          const root = document.getElementById('root');
          function report() {
            const h = Math.ceil(
              document.getElementById('root').getBoundingClientRect().height
            );
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.leafspanHeight) {
              window.webkit.messageHandlers.leafspanHeight.postMessage(h);
            }
          }
          if (typeof ResizeObserver !== 'undefined') {
            new ResizeObserver(report).observe(root);
          }
          (async () => {
            const renderId = 'leafspan-mmd-' + Math.floor(Math.random() * 1e9);
            try {
              if (typeof mermaid === 'undefined') {
                throw new Error('Mermaid runtime unavailable');
              }
              mermaid.initialize({
                startOnLoad: false,
                securityLevel: 'strict',
                theme: 'base',
                flowchart: {
                  curve: 'basis',
                  nodeSpacing: 44,
                  rankSpacing: 48,
                  padding: 12,
                  useMaxWidth: \(useMaxWidth),
                  htmlLabels: true
                },
                sequence: { useMaxWidth: \(useMaxWidth) },
                gantt: { useMaxWidth: \(useMaxWidth) },
                er: { useMaxWidth: \(useMaxWidth) },
                journey: { useMaxWidth: \(useMaxWidth) },
                class: { useMaxWidth: \(useMaxWidth) },
                state: { useMaxWidth: \(useMaxWidth) },
                pie: { useMaxWidth: \(useMaxWidth) },
                gitGraph: { useMaxWidth: \(useMaxWidth) },
                mindmap: { useMaxWidth: \(useMaxWidth) },
                timeline: { useMaxWidth: \(useMaxWidth) },
                themeVariables: {
                  darkMode: \(palette.isDark ? "true" : "false"),
                  background: '\(canvasHex)',
                  primaryColor: '\(nodeBackground)',
                  primaryTextColor: '\(inkHex)',
                  primaryBorderColor: '\(border)',
                  lineColor: '\(edge)',
                  secondaryColor: '\(backgroundHex)',
                  tertiaryColor: '\(nodeBackground)',
                  textColor: '\(inkHex)',
                  mainBkg: '\(nodeBackground)',
                  nodeBorder: '\(border)',
                  edgeLabelBackground: '\(canvasHex)',
                  clusterBkg: '\(backgroundHex)',
                  clusterBorder: '\(border)',
                  fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
                  fontSize: '13px'
                }
              });
              const { svg, bindFunctions } = await mermaid.render(renderId, src);
              root.innerHTML = svg;
              if (typeof bindFunctions === 'function') {
                bindFunctions(root);
              }
              const rendered = root.querySelector('svg');
              if (rendered) {
                try {
                  const bbox = rendered.getBBox();
                  const vb = (rendered.getAttribute('viewBox') || '').trim().split(/[\\s,]+/).map(Number);
                  if (bbox && bbox.width > 0 && bbox.height > 0 && vb.length === 4 && vb.every(Number.isFinite)) {
                    const pad = 8;
                    const minX = Math.min(vb[0], bbox.x - pad);
                    const minY = Math.min(vb[1], bbox.y - pad);
                    const maxX = Math.max(vb[0] + vb[2], bbox.x + bbox.width + pad);
                    const maxY = Math.max(vb[1] + vb[3], bbox.y + bbox.height + pad);
                    if (minX < vb[0] || minY < vb[1] || maxX > vb[0] + vb[2] || maxY > vb[1] + vb[3]) {
                      const nextW = Math.ceil(maxX - minX);
                      const nextH = Math.ceil(maxY - minY);
                      rendered.setAttribute('viewBox', `${minX} ${minY} ${nextW} ${nextH}`);
                      if (rendered.style.maxWidth === 'none' || !rendered.getAttribute('width')) {
                        rendered.style.width = `${nextW}px`;
                      }
                    }
                  }
                } catch (_) {}
                rendered.setAttribute('role', 'img');
                rendered.setAttribute('aria-label', 'Mermaid diagram');
              }
            } catch (e) {
              const orphan = document.getElementById('d' + renderId);
              if (orphan) { orphan.remove(); }
              const err = document.createElement('div');
              err.className = 'err';
              err.textContent = String(e);
              root.replaceChildren(err);
            }
            report();
            if (document.fonts && document.fonts.ready) {
              document.fonts.ready.then(report);
            }
            setTimeout(report, 150);
          })();
        </script>
        </body>
        </html>
        """
    }

    private static func sanitizedHexColor(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(
            of: #"^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#,
            options: .regularExpression
        ) != nil else {
            return fallback
        }
        return trimmed
    }

    private static func jsonEscaped(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let raw = String(data: data, encoding: .utf8),
              raw.count >= 2 else {
            return #""""#
        }
        return String(raw.dropFirst().dropLast())
            .replacingOccurrences(of: "<", with: "\\u003C")
            .replacingOccurrences(of: ">", with: "\\u003E")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

public enum LeafspanDiagramExport {
    public static func selfContainedSVGData(
        svg: String,
        background: String,
        inkColor: String = "#22262C"
    ) -> Data? {
        guard let svgStart = svg.range(
            of: #"<svg(?=\s|>|/)"#,
            options: [.regularExpression, .caseInsensitive]
        ),
              let openingEnd = svg[svgStart.lowerBound...].firstIndex(of: ">") else {
            return nil
        }

        var opening = String(svg[svgStart.lowerBound...openingEnd])
        let isSelfClosing = opening
            .dropLast()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .hasSuffix("/")
        if isSelfClosing,
           let slashIndex = opening.lastIndex(of: "/") {
            opening.remove(at: slashIndex)
        }

        if opening.range(
            of: #"\sxmlns\s*="#,
            options: .regularExpression
        ) == nil,
           let range = opening.range(of: #"<svg(?=\s|>)"#, options: [.regularExpression, .caseInsensitive]) {
            opening.replaceSubrange(
                range,
                with: #"<svg xmlns="http://www.w3.org/2000/svg""#
            )
        }

        var x = "0"
        var y = "0"
        var width = "100%"
        var height = "100%"

        if let range = opening.range(
            of: #"\sviewBox\s*=\s*["']([^"']+)["']"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            let attribute = String(opening[range])
            if let firstQuote = attribute.firstIndex(where: { $0 == "\"" || $0 == "'" }),
               let lastQuote = attribute.lastIndex(where: { $0 == "\"" || $0 == "'" }),
               firstQuote < lastQuote {
                let raw = attribute[
                    attribute.index(after: firstQuote)..<lastQuote
                ]
                let parts = raw
                    .split {
                        $0 == " " || $0 == ","
                            || $0 == "\t" || $0 == "\n" || $0 == "\r"
                    }
                    .map(String.init)
                if parts.count == 4,
                   let vx = Double(parts[0]), vx.isFinite,
                   let vy = Double(parts[1]), vy.isFinite,
                   let vw = Double(parts[2]), vw.isFinite, vw >= 0,
                   let vh = Double(parts[3]), vh.isFinite, vh >= 0 {
                    x = parts[0]
                    y = parts[1]
                    width = parts[2]
                    height = parts[3]
                }
            }
        }

        let safeInkColor = sanitizedCSSColor(inkColor, fallback: LeafspanRichRenderPalette.light.inkHex)

        let style = """
        <style>
        \(LeafspanDiagramStyle.css(inkColor: safeInkColor))
        </style>
        """

        let safeBackground = sanitizedCSSColor(background, fallback: LeafspanRichRenderPalette.light.canvasHex)

        let backgroundRect =
            "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(width)\" height=\"\(height)\" "
            + "fill=\"\(safeBackground)\" stroke=\"none\"/>"

        let remainder = isSelfClosing
            ? "</svg>" + String(svg[svg.index(after: openingEnd)...])
            : String(svg[svg.index(after: openingEnd)...])
        let output = #"<?xml version="1.0" encoding="UTF-8"?>"#
            + "\n"
            + opening
            + style
            + backgroundRect
            + remainder
        return output.data(using: .utf8)
    }
}

private func sanitizedCSSColor(_ raw: String, fallback: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.range(
        of: #"^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#,
        options: .regularExpression
    ) != nil {
        return trimmed
    }
    if trimmed.range(
        of: #"^(?:rgb|rgba|hsl|hsla)\([0-9.\s,%\/+-]+\)$"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil {
        return trimmed
    }
    if trimmed.range(
        of: #"^[A-Za-z]+$"#,
        options: .regularExpression
    ) != nil {
        return trimmed
    }
    return fallback
}
