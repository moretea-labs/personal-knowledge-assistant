import AppKit
import Foundation
import SwiftUI
import WebKit

/// Preprocesses Markdown for Read-mode rendering:
/// 1. Converts block-level `$$...$$` display math into fenced ```leafspan-math``` blocks
///    for offline KaTeX rendering (skipping code fences).
/// 2. Converts inline `$...$` LaTeX math into crisp Unicode typographic math (skipping
///    code fences, inline code spans, escaped `\$`, and currency like `$100`).
enum MarkdownMathPreprocessor {
    static func transformForPreview(_ markdown: String) -> String {
        guard markdown.contains("$") else { return markdown }

        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var output: [String] = []
        var inCodeFence = false
        var fenceChar: Character = "`"
        var fenceLen = 0
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Track fenced code blocks (``` or ~~~)
            if let first = trimmed.first, (first == "`" || first == "~") {
                let count = trimmed.prefix(while: { $0 == first }).count
                if count >= 3 {
                    if !inCodeFence {
                        inCodeFence = true
                        fenceChar = first
                        fenceLen = count
                        output.append(line)
                        i += 1
                        continue
                    } else if first == fenceChar && count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                        inCodeFence = false
                        output.append(line)
                        i += 1
                        continue
                    }
                }
            }

            if inCodeFence {
                output.append(line)
                i += 1
                continue
            }

            // Single-line display math: $$ ... $$
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    output.append("```leafspan-math")
                    output.append(inner)
                    output.append("```")
                    i += 1
                    continue
                }
            }

            // Multi-line display math:
            // $$
            // ...
            // $$
            if trimmed == "$$" {
                var j = i + 1
                var mathLines: [String] = []
                var foundClose = false
                while j < lines.count {
                    if lines[j].trimmingCharacters(in: .whitespaces) == "$$" {
                        foundClose = true
                        break
                    }
                    mathLines.append(lines[j])
                    j += 1
                }
                if foundClose {
                    output.append("```leafspan-math")
                    output.append(contentsOf: mathLines)
                    output.append("```")
                    i = j + 1
                    continue
                }
            }

            // Inline `$...$` conversion on regular prose lines
            output.append(transformInlineMath(in: line))
            i += 1
        }

        return output.joined(separator: "\n")
    }

    static func transformInlineMath(in line: String) -> String {
        guard line.contains("$") else { return line }
        let chars = Array(line)
        let n = chars.count
        var result = ""
        result.reserveCapacity(n)
        var i = 0
        var inInlineCode = false

        while i < n {
            let ch = chars[i]
            if ch == "`" {
                inInlineCode.toggle()
                result.append(ch)
                i += 1
                continue
            }
            if inInlineCode {
                result.append(ch)
                i += 1
                continue
            }
            if ch == "\\" && i + 1 < n && chars[i + 1] == "$" {
                result.append("\\$")
                i += 2
                continue
            }
            if ch == "$" {
                // Skip `$$` (already handled or literal)
                if i + 1 < n && chars[i + 1] == "$" {
                    result.append("$$")
                    i += 2
                    continue
                }
                // Opening `$` cannot be followed by whitespace
                if i + 1 < n && !chars[i + 1].isWhitespace {
                    // Find matching closing `$` on the same line
                    var j = i + 1
                    var foundClose: Int? = nil
                    while j < n {
                        if chars[j] == "\\" && j + 1 < n {
                            j += 2
                            continue
                        }
                        if chars[j] == "`" { break }
                        if chars[j] == "$" {
                            if j > i + 1 && !chars[j - 1].isWhitespace {
                                foundClose = j
                            }
                            break
                        }
                        j += 1
                    }
                    if let close = foundClose {
                        let expr = String(chars[(i + 1)..<close])
                        if looksLikeMath(expr) {
                            let rendered = renderInlineUnicodeMath(expr)
                            result.append("*\(rendered)*")
                            i = close + 1
                            continue
                        }
                    }
                }
            }
            result.append(ch)
            i += 1
        }
        return result
    }

    private static func looksLikeMath(_ expr: String) -> Bool {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        // Reject pure currency amounts like "100", "5.99", "1,200"
        if trimmed.range(of: #"^\d[\d,.]*(?:\s*(?:to|-|–|~)\s*\d[\d,.]*)?$"#, options: .regularExpression) != nil {
            return false
        }
        // Reject prose sentences with many spaces and no math operators/backslashes
        let hasMathCue = trimmed.contains("\\")
            || trimmed.contains("^")
            || trimmed.contains("_")
            || trimmed.contains("=")
            || trimmed.contains("+")
            || trimmed.contains("-")
            || trimmed.contains("*")
            || trimmed.contains("/")
            || trimmed.contains("<")
            || trimmed.contains(">")
            || trimmed.count <= 8
        return hasMathCue
    }

    static func renderInlineUnicodeMath(_ expr: String) -> String {
        var s = expr

        // Fractions: \frac{a}{b} -> (a)/(b)
        if let fracRegex = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#) {
            let range = NSRange(location: 0, length: (s as NSString).length)
            s = fracRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "($1)/($2)")
        }
        // Square root: \sqrt{x} -> √(x)
        if let sqrtRegex = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) {
            let range = NSRange(location: 0, length: (s as NSString).length)
            s = sqrtRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "√($1)")
        }

        // Common LaTeX commands -> crisp Unicode symbols
        let commands: [(String, String)] = [
            ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
            ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"),
            ("\\theta", "θ"), ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"),
            ("\\xi", "ξ"), ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"),
            ("\\tau", "τ"), ("\\phi", "φ"), ("\\varphi", "φ"), ("\\chi", "χ"),
            ("\\psi", "ψ"), ("\\omega", "ω"),
            ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
            ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
            ("\\infty", "∞"), ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"),
            ("\\partial", "∂"), ("\\nabla", "∇"), ("\\forall", "∀"), ("\\exists", "∃"),
            ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
            ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"),
            ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
            ("\\neq", "≠"), ("\\ne", "≠"), ("\\approx", "≈"), ("\\equiv", "≡"),
            ("\\sim", "∼"), ("\\propto", "∝"), ("\\pm", "±"), ("\\mp", "∓"),
            ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"), ("\\circ", "∘"),
            ("\\to", "→"), ("\\rightarrow", "→"), ("\\leftarrow", "←"),
            ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\leftrightarrow", "↔"),
            ("\\Leftrightarrow", "⇔"), ("\\mapsto", "↦"),
            ("\\dots", "…"), ("\\ldots", "…"), ("\\cdots", "⋯"),
            ("\\sqrt", "√"), ("\\angle", "∠"), ("\\degree", "°"),
            ("\\left", ""), ("\\right", ""), ("\\,", " "), ("\\;", " "), ("\\quad", "  ")
        ]
        for (cmd, sym) in commands {
            s = s.replacingOccurrences(of: cmd, with: sym)
        }

        // Superscripts: ^{...} or ^x
        let supMap: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
            "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ", "k": "ᵏ", "t": "ᵗ"
        ]
        let subMap: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
            "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
            "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
            "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
        ]

        func mapScript(_ input: String, marker: Character, table: [Character: Character]) -> String {
            let chars = Array(input)
            var out = ""
            var i = 0
            while i < chars.count {
                if chars[i] == marker && i + 1 < chars.count {
                    if chars[i + 1] == "{" {
                        if let close = chars[(i + 2)...].firstIndex(of: "}") {
                            let body = chars[(i + 2)..<close]
                            if !body.isEmpty && body.allSatisfy({ table[$0] != nil }) {
                                out.append(contentsOf: body.compactMap { table[$0] })
                                i = close + 1
                                continue
                            }
                        }
                    } else if let mapped = table[chars[i + 1]] {
                        out.append(mapped)
                        i += 2
                        continue
                    }
                }
                out.append(chars[i])
                i += 1
            }
            return out
        }

        s = mapScript(s, marker: "^", table: supMap)
        s = mapScript(s, marker: "_", table: subMap)
        return s.trimmingCharacters(in: .whitespaces)
    }
}

enum LeafspanRichBlockKind: Equatable {
    case mermaid
    case math

    static func detect(language: String?) -> Self? {
        let lang = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lang {
        case "mermaid":
            return .mermaid
        case "leafspan-math", "math", "latex", "tex", "katex":
            return .math
        default:
            return nil
        }
    }
}

enum LeafspanRichRenderAssets {
    static var directoryURL: URL? {
        if let mainRes = Bundle.main.resourceURL?.appendingPathComponent("RichRender", isDirectory: true),
           FileManager.default.fileExists(atPath: mainRes.appendingPathComponent("katex.min.js").path) {
            return mainRes
        }
        #if SWIFT_PACKAGE
        if let modRes = Bundle.module.resourceURL?.appendingPathComponent("RichRender", isDirectory: true),
           FileManager.default.fileExists(atPath: modRes.appendingPathComponent("katex.min.js").path) {
            return modRes
        }
        #endif
        return nil
    }
}

/// Offline, transparent, auto-sizing WKWebView renderer for Mermaid diagrams and KaTeX block formulas.
struct LeafspanRichWebBlockView: View {
    let kind: LeafspanRichBlockKind
    let source: String
    let theme: NotesTheme
    var interactionMode: LeafspanRichBlockInteractionMode = .embedded
    var viewportHeight: CGFloat? = nil
    var controller: LeafspanRichWebBlockController? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var renderedHeight: CGFloat = 110

    var body: some View {
        let inkHex = Self.hexString(from: theme.ink, dark: colorScheme == .dark, fallback: colorScheme == .dark ? "#E6E8EC" : "#22262C")
        let accentHex = Self.hexString(from: theme.chromeAccent, dark: colorScheme == .dark, fallback: colorScheme == .dark ? "#7AA2F7" : "#2E7DE9")
        let bgHex = Self.hexString(from: theme.codeBackground, dark: colorScheme == .dark, fallback: colorScheme == .dark ? "#22252C" : "#F3F5F7")
        let canvasHex = Self.hexString(from: theme.canvas, dark: colorScheme == .dark, fallback: colorScheme == .dark ? "#111318" : "#FFFFFF")
        let renderKey = "\(kind)-\(interactionMode)-\(colorScheme == .dark ? "d" : "l")-\(inkHex)-\(accentHex)-\(bgHex)-\(canvasHex)-\(source.hashValue)"

        RichWebBlockRepresentable(
            kind: kind,
            source: source,
            isDark: colorScheme == .dark,
            inkHex: inkHex,
            accentHex: accentHex,
            bgHex: bgHex,
            canvasHex: canvasHex,
            interactionMode: interactionMode,
            controller: controller,
            renderKey: renderKey,
            renderedHeight: $renderedHeight
        )
        .frame(height: viewportHeight ?? max(kind == .math ? 56 : 110, renderedHeight))
    }

    private static func hexString(from color: Color, dark: Bool, fallback: String) -> String {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var hex = fallback
        appearance?.performAsCurrentDrawingAppearance {
            let nsColor = NSColor(color)
            if let rgb = nsColor.usingColorSpace(.sRGB) {
                let r = Int(round(max(0, min(1, rgb.redComponent)) * 255))
                let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255))
                let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255))
                hex = String(format: "#%02X%02X%02X", r, g, b)
            }
        }
        return hex
    }
}

private struct RichWebBlockRepresentable: NSViewRepresentable {
    let kind: LeafspanRichBlockKind
    let source: String
    let isDark: Bool
    let inkHex: String
    let accentHex: String
    let bgHex: String
    let canvasHex: String
    let interactionMode: LeafspanRichBlockInteractionMode
    let controller: LeafspanRichWebBlockController?
    let renderKey: String
    @Binding var renderedHeight: CGFloat

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var lastRenderKey: String = ""
        var onHeight: ((CGFloat) -> Void)?
        weak var controller: LeafspanRichWebBlockController?

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "leafspanHeight" else { return }
            if let num = message.body as? NSNumber {
                let h = CGFloat(num.doubleValue)
                if h.isFinite && h > 16 {
                    DispatchQueue.main.async {
                        self.onHeight?(ceil(h))
                    }
                }
            }
        }
    }

    /// Embedded renderers yield wheel events to the Markdown reader. Expanded
    /// renderers keep native WebKit scrolling and magnification for pan/zoom.
    final class RichBlockWebView: WKWebView {
        var passesScrollWheelToNextResponder = true

        override func scrollWheel(with event: NSEvent) {
            if passesScrollWheelToNextResponder {
                nextResponder?.scrollWheel(with: event)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let c = Coordinator()
        c.onHeight = { newHeight in
            if abs(renderedHeight - newHeight) > 1 {
                renderedHeight = newHeight
            }
        }
        return c
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "leafspanHeight")
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let webView = RichBlockWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.passesScrollWheelToNextResponder = interactionMode == .embedded
        webView.allowsMagnification = interactionMode == .interactive

        context.coordinator.controller = controller
        controller?.attach(webView)
        loadContent(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onHeight = { newHeight in
            if abs(renderedHeight - newHeight) > 1 {
                renderedHeight = newHeight
            }
        }

        if let richWebView = webView as? RichBlockWebView {
            richWebView.passesScrollWheelToNextResponder = interactionMode == .embedded
        }
        webView.allowsMagnification = interactionMode == .interactive

        context.coordinator.controller?.detach(webView)
        context.coordinator.controller = controller
        controller?.attach(webView)

        if context.coordinator.lastRenderKey != renderKey {
            loadContent(into: webView, coordinator: context.coordinator)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.controller?.detach(webView)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "leafspanHeight")
    }

    private func loadContent(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastRenderKey = renderKey
        guard let assetsDir = LeafspanRichRenderAssets.directoryURL else { return }
        let html = buildHTML()
        webView.loadHTMLString(html, baseURL: assetsDir)
    }

    private func jsonEscaped(_ string: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [string]),
              let raw = String(data: data, encoding: .utf8),
              raw.count >= 2 else {
            return "\"\""
        }
        return String(raw.dropFirst().dropLast())
    }

    private func buildHTML() -> String {
        let escapedSource = jsonEscaped(source)
        switch kind {
        case .math:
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
                padding: 14px 18px;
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
              const expr = \(escapedSource);
              const root = document.getElementById('root');
              try {
                katex.render(expr, root, { displayMode: true, throwOnError: false, strict: false });
              } catch (e) {
                root.innerHTML = '<div class="err">' + String(e) + '</div>';
              }
              function report() {
                const h = Math.ceil(document.getElementById('root').getBoundingClientRect().height);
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
        case .mermaid:
            let nodeBg = isDark ? "rgba(122,162,247,0.13)" : "rgba(46,125,233,0.085)"
            let border = isDark ? "rgba(165,185,220,0.20)" : "rgba(57,94,135,0.14)"
            let edge = isDark ? "rgba(214,220,230,0.55)" : "rgba(69,79,91,0.48)"
            let overflowY = interactionMode == .interactive ? "auto" : "hidden"
            let svgMaxWidth = interactionMode == .interactive ? "none" : "100%"
            let useMaxWidth = interactionMode == .embedded ? "true" : "false"
            let rootPadding = interactionMode == .interactive ? "34px 42px" : "18px 14px"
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
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
              }
              #root {
                box-sizing: border-box;
                padding: \(rootPadding);
                background: \(canvasHex);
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
              #root .node rect {
                rx: 12px;
                ry: 12px;
              }
              #root .node rect,
              #root .node polygon,
              #root .node path {
                stroke-width: 0.75px !important;
              }
              #root .flowchart-link,
              #root .edgePath path {
                stroke-width: 1px !important;
                opacity: 0.68;
              }
              #root marker path,
              #root .marker {
                opacity: 0.72;
              }
              #root .nodeLabel,
              #root .label,
              #root foreignObject div {
                font-weight: 500 !important;
                letter-spacing: -0.01em;
              }
              #root .edgeLabel,
              #root .edgeLabel p,
              #root .edgeLabel span,
              #root .edgeLabel div {
                background: transparent !important;
                background-color: transparent !important;
                color: \(inkHex) !important;
              }
              #root .edgeLabel rect {
                fill: transparent !important;
                stroke: none !important;
                opacity: 0 !important;
              }
              #root .cluster rect {
                fill: transparent !important;
                stroke-dasharray: 3 4;
                stroke-width: 0.75px !important;
              }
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
              const src = \(escapedSource);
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
                  darkMode: \(isDark ? "true" : "false"),
                  background: 'transparent',
                  primaryColor: '\(nodeBg)',
                  primaryTextColor: '\(inkHex)',
                  primaryBorderColor: '\(border)',
                  lineColor: '\(edge)',
                  secondaryColor: '\(bgHex)',
                  tertiaryColor: '\(nodeBg)',
                  textColor: '\(inkHex)',
                  mainBkg: '\(nodeBg)',
                  nodeBorder: '\(border)',
                  edgeLabelBackground: 'transparent',
                  clusterBkg: 'transparent',
                  clusterBorder: '\(border)',
                  fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
                  fontSize: '13px'
                }
              });
              function report() {
                const h = Math.ceil(document.getElementById('root').getBoundingClientRect().height);
                window.webkit.messageHandlers.leafspanHeight.postMessage(h);
              }
              (async () => {
                try {
                  const { svg } = await mermaid.render('leafspan-mmd-' + Math.floor(Math.random() * 1e9), src);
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
    }
}
