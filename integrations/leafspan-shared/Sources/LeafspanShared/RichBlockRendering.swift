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
        func selector(_ value: String) -> String { prefix + value }

        return """
        \(selector(".node rect")) { rx: 12px; ry: 12px; }
        \(selector(".node rect")),
        \(selector(".node polygon")),
        \(selector(".node path")) {
          stroke-width: 0.75px !important;
        }
        \(selector(".flowchart-link")),
        \(selector(".edgePath path")) {
          stroke-width: 1px !important;
          opacity: 0.68 !important;
        }
        \(selector("marker path")),
        \(selector(".marker")) {
          opacity: 0.72 !important;
        }
        \(selector(".nodeLabel")),
        \(selector(".label")),
        \(selector("foreignObject div")),
        \(selector("text")) {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif !important;
          font-size: 13px !important;
          font-weight: 500 !important;
          letter-spacing: -0.01em;
          fill: \(inkColor) !important;
          color: \(inkColor) !important;
        }
        \(selector(".edgeLabel")),
        \(selector(".edgeLabel p")),
        \(selector(".edgeLabel span")),
        \(selector(".edgeLabel div")) {
          background: transparent !important;
          background-color: transparent !important;
          color: \(inkColor) !important;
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
            color: \(palette.inkHex);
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
          .katex { font-size: 1.18em; color: \(palette.inkHex); }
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
            katex.render(expr, root, {
              displayMode: true,
              throwOnError: false,
              strict: false
            });
          } catch (e) {
            root.innerHTML = '<div class="err">' + String(e) + '</div>';
          }
          function report() {
            const h = Math.ceil(
              document.getElementById('root').getBoundingClientRect().height
            );
            window.webkit.messageHandlers.leafspanHeight.postMessage(h);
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
        let nodeBackground = palette.isDark
            ? "rgba(122,162,247,0.13)"
            : "rgba(46,125,233,0.085)"
        let border = palette.isDark
            ? "rgba(165,185,220,0.20)"
            : "rgba(57,94,135,0.14)"
        let edge = palette.isDark
            ? "rgba(214,220,230,0.55)"
            : "rgba(69,79,91,0.48)"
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
            background: \(palette.canvasHex);
            color: \(palette.inkHex);
            overflow-x: auto; overflow-y: \(overflowY);
            font-family: -apple-system, BlinkMacSystemFont,
              "SF Pro Text", sans-serif;
          }
          #root {
            box-sizing: border-box;
            padding: \(rootPadding);
            background: \(palette.canvasHex);
            display: flex;
            justify-content: center;
            align-items: flex-start;
            min-width: 100%;
          }
          #root svg {
            max-width: \(svgMaxWidth);
            height: auto;
            overflow: visible;
          }
          \(LeafspanDiagramStyle.css(scope: "#root", inkColor: palette.inkHex))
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
          mermaid.initialize({
            startOnLoad: false,
            securityLevel: 'strict',
            theme: 'base',
            flowchart: {
              curve: 'step',
              nodeSpacing: 46,
              rankSpacing: 50,
              padding: 12,
              useMaxWidth: \(useMaxWidth),
              htmlLabels: false
            },
            themeVariables: {
              darkMode: \(palette.isDark ? "true" : "false"),
              background: 'transparent',
              primaryColor: '\(nodeBackground)',
              primaryTextColor: '\(palette.inkHex)',
              primaryBorderColor: '\(border)',
              lineColor: '\(edge)',
              secondaryColor: '\(palette.backgroundHex)',
              tertiaryColor: '\(nodeBackground)',
              textColor: '\(palette.inkHex)',
              mainBkg: '\(nodeBackground)',
              nodeBorder: '\(border)',
              edgeLabelBackground: 'transparent',
              clusterBkg: 'transparent',
              clusterBorder: '\(border)',
              fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
              fontSize: '13px'
            }
          });
          function report() {
            const h = Math.ceil(
              document.getElementById('root').getBoundingClientRect().height
            );
            window.webkit.messageHandlers.leafspanHeight.postMessage(h);
          }
          (async () => {
            try {
              const { svg } = await mermaid.render(
                'leafspan-mmd-' + Math.floor(Math.random() * 1e9),
                src
              );
              root.innerHTML = svg;
              const rendered = root.querySelector('svg');
              if (rendered) {
                rendered.setAttribute('role', 'img');
                rendered.setAttribute('aria-label', 'Mermaid diagram');
              }
            } catch (e) {
              root.innerHTML = '<div class="err">' + String(e) + '</div>';
            }
            report();
            if (document.fonts && document.fonts.ready) {
              document.fonts.ready.then(report);
            }
            setTimeout(report, 120);
          })();
        </script>
        </body>
        </html>
        """
    }

    private static func jsonEscaped(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let raw = String(data: data, encoding: .utf8),
              raw.count >= 2 else {
            return #""""#
        }
        return String(raw.dropFirst().dropLast())
    }
}

public enum LeafspanDiagramExport {
    public static func selfContainedSVGData(
        svg: String,
        background: String,
        inkColor: String = "#22262C"
    ) -> Data? {
        guard let openingEnd = svg.firstIndex(of: ">") else {
            return nil
        }

        var opening = String(svg[...openingEnd])
        if !opening.contains("xmlns="),
           let range = opening.range(of: "<svg") {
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
            of: #"viewBox="[^"]+""#,
            options: .regularExpression
        ) {
            let attribute = String(opening[range])
            if let firstQuote = attribute.firstIndex(of: "\""),
               let lastQuote = attribute.lastIndex(of: "\""),
               firstQuote < lastQuote {
                let raw = attribute[
                    attribute.index(after: firstQuote)..<lastQuote
                ]
                let parts = raw
                    .split {
                        $0 == " " || $0 == ","
                            || $0 == "\t" || $0 == "\n"
                    }
                    .map(String.init)
                if parts.count == 4 {
                    x = parts[0]
                    y = parts[1]
                    width = parts[2]
                    height = parts[3]
                }
            }
        }

        let style = """
        <style>
        \(LeafspanDiagramStyle.css(inkColor: inkColor))
        </style>
        """

        let safeBackground = background
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let backgroundRect =
            "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(width)\" height=\"\(height)\" "
            + "fill=\"\(safeBackground)\" stroke=\"none\"/>"

        let remainder = String(svg[svg.index(after: openingEnd)...])
        let output = #"<?xml version="1.0" encoding="UTF-8"?>"#
            + "\n"
            + opening
            + style
            + backgroundRect
            + remainder
        return output.data(using: .utf8)
    }
}
