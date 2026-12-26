import CoreGraphics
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
            return mathDocument(
                source: source,
                palette: palette,
                interactionMode: interactionMode
            )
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
        palette: LeafspanRichRenderPalette,
        interactionMode: LeafspanRichBlockInteractionMode = .embedded
    ) -> String {
        let escaped = jsonEscaped(source)
        let fallback = palette.isDark ? LeafspanRichRenderPalette.dark : .light
        let inkHex = sanitizedHexColor(palette.inkHex, fallback: fallback.inkHex)
        let canvasHex = sanitizedHexColor(palette.canvasHex, fallback: fallback.canvasHex)
        let interactive = interactionMode == .interactive
        let bodyBackground = interactive ? canvasHex : "transparent"
        let overflowX = interactive ? "hidden" : "auto"
        let bodyCursor = interactive ? "cursor: grab;" : ""
        let rootCSS = interactive
            ? """
            position: fixed;
            inset: 0;
            width: 100vw;
            height: 100vh;
            overflow: hidden;
            display: block;
            padding: 0;
            background: \(canvasHex);
            touch-action: none;
            user-select: none;
            -webkit-user-select: none;
            """
            : """
            box-sizing: border-box;
            padding: 14px 18px;
            width: max-content;
            min-width: 100%;
            display: flex;
            justify-content: center;
            align-items: center;
            min-height: 28px;
            """
        let stageHTML = interactive ? #"<div id="stage"></div>"# : ""
        let mountTarget = interactive ? "stage" : "root"
        let interactiveScript = interactive ? interactiveCanvasScript(
            contentExpression: "stage ? (stage.querySelector('.katex-display') || stage.firstElementChild || stage) : null",
            preferViewBox: false,
            minScale: 0.25,
            minFitScale: 0.35,
            maxFitScale: 2.2,
            fitPadding: 112
        ) : ""
        let interactiveAfterRender = interactive ? """
          fitToViewport();
          hasInitialFit = true;
          if (document.fonts && document.fonts.ready) {
            document.fonts.ready.then(() => fitToViewport());
          }
          setTimeout(() => fitToViewport(), 90);
        """ : ""
        let katexScale = interactive ? "1.45em" : "1.18em"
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
            width: 100%; height: 100%;
            background: \(bodyBackground);
            color: \(inkHex);
            overflow-x: \(overflowX); overflow-y: hidden;
            \(bodyCursor)
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
          }
          #root {
            \(rootCSS)
          }
          #stage {
            position: absolute;
            left: 0;
            top: 0;
            padding: 0;
            width: max-content;
            transform-origin: 0 0;
            will-change: transform;
          }
          .katex-display { margin: 0 !important; }
          .katex { font-size: \(katexScale); color: \(inkHex); }
          .err {
            font-family: ui-monospace, SFMono-Regular, monospace;
            font-size: 12px;
            color: #E05A5A;
            white-space: pre-wrap;
          }
        </style>
        </head>
        <body>
        <div id="root">\(stageHTML)</div>
        <script>
          const expr = \(escaped);
          const root = document.getElementById('root');
          \(interactiveScript)
          const mountTarget = document.getElementById('\(mountTarget)') || root;
          try {
            if (typeof katex === 'undefined') {
              throw new Error('KaTeX runtime unavailable');
            }
            katex.render(expr, mountTarget, {
              displayMode: true,
              throwOnError: false,
              strict: false,
              trust: false
            });
          } catch (e) {
            const err = document.createElement('div');
            err.className = 'err';
            err.textContent = String(e);
            mountTarget.replaceChildren(err);
          }
          \(interactiveAfterRender)
          function report() {
            const h = Math.ceil(
              mountTarget.getBoundingClientRect().height
            );
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.leafspanHeight) {
              window.webkit.messageHandlers.leafspanHeight.postMessage(h);
            }
          }
          if (!\(interactive ? "true" : "false") && typeof ResizeObserver !== 'undefined') {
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
        let accentHex = sanitizedHexColor(palette.accentHex, fallback: fallback.accentHex)
        let canvasHex = sanitizedHexColor(palette.canvasHex, fallback: fallback.canvasHex)
        let backgroundHex = sanitizedHexColor(palette.backgroundHex, fallback: fallback.backgroundHex)
        let nodeBackground = palette.isDark ? "#1E2A3D" : "#EBF3FD"
        let border = palette.isDark ? "#3B4F6B" : "#C5D7EC"
        let edge = palette.isDark ? "#9AA8BE" : "#5F6C7B"
        let ganttGrid = palette.isDark ? "#2F3A4C" : "#DCE4EE"
        let ganttSection = palette.isDark ? "#18202D" : "#F5F8FC"
        let ganttActiveTask = palette.isDark ? "#263B59" : "#D6E7FC"
        let interactive = interactionMode == .interactive
        let overflowY = "hidden"
        let overflowX = "hidden"
        let svgMaxWidth = interactive ? "none" : "100%"
        let useMaxWidth = interactive ? "false" : "true"
        let bodyCursor = interactive ? "cursor: grab;" : ""
        let rootCSS = interactive
            ? """
            position: fixed;
            inset: 0;
            width: 100vw;
            height: 100vh;
            overflow: hidden;
            display: block;
            padding: 0;
            background: \(canvasHex);
            touch-action: none;
            user-select: none;
            -webkit-user-select: none;
            """
            : """
            box-sizing: border-box;
            padding: 18px 14px;
            background: \(canvasHex);
            width: 100%;
            display: flex;
            justify-content: center;
            justify-content: safe center;
            align-items: flex-start;
            """
        let stageHTML = interactive ? #"<div id="stage"></div>"# : ""
        let interactiveScript = interactive ? interactiveCanvasScript(
            contentExpression: "stage ? stage.querySelector('svg') : null",
            preferViewBox: true,
            minScale: 0.15,
            minFitScale: 0.2,
            maxFitScale: 1.5,
            fitPadding: 96
        ) : ""
        let mountTarget = interactive ? "stage" : "root"
        let interactiveAfterRender = interactive ? """
              if (rendered) {
                const vb = (rendered.getAttribute('viewBox') || '').trim().split(/[\\s,]+/).map(Number);
                if (vb.length === 4 && vb.every(Number.isFinite) && vb[2] > 1 && vb[3] > 1) {
                  rendered.style.width = `${Math.ceil(vb[2])}px`;
                  rendered.style.height = `${Math.ceil(vb[3])}px`;
                }
              }
              fitToViewport();
              hasInitialFit = true;
              setTimeout(() => fitToViewport(), 80);
        """ : ""

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <script src="mermaid.min.js"></script>
        <style>
          html, body {
            margin: 0; padding: 0;
            width: 100%; height: 100%;
            background: \(canvasHex);
            color: \(inkHex);
            overflow-x: \(overflowX); overflow-y: \(overflowY);
            \(bodyCursor)
            font-family: -apple-system, BlinkMacSystemFont,
              "SF Pro Text", sans-serif;
          }
          #root {
            \(rootCSS)
          }
          #stage {
            position: absolute;
            left: 0;
            top: 0;
            transform-origin: 0 0;
            will-change: transform;
          }
          #root svg {
            flex: 0 0 auto;
            max-width: \(svgMaxWidth);
            height: auto;
            overflow: visible;
          }
          #root .grid .tick line {
            stroke: \(ganttGrid) !important;
            stroke-opacity: 0.85;
          }
          #root .grid .tick text {
            fill: \(edge) !important;
            font-size: 11px;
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
        <div id="root">\(stageHTML)</div>
        <script>
          const src = \(escaped);
          const root = document.getElementById('root');
          \(interactiveScript)
          const mountTarget = document.getElementById('\(mountTarget)') || root;
          const isInteractive = \(interactive ? "true" : "false");
          function report() {
            if (isInteractive) {
              const target = mountTarget.querySelector('svg') || root;
              const h = Math.ceil(target.getBoundingClientRect().height);
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.leafspanHeight) {
                window.webkit.messageHandlers.leafspanHeight.postMessage(h);
              }
              return;
            }
            const svg = mountTarget.querySelector('svg');
            const rootStyle = getComputedStyle(root);
            const padY = (parseFloat(rootStyle.paddingTop) || 0) + (parseFloat(rootStyle.paddingBottom) || 0);
            const svgHeightWithPadding = svg ? (svg.getBoundingClientRect().height + padY) : 0;
            const h = Math.ceil(Math.max(root.getBoundingClientRect().height, svgHeightWithPadding));
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.leafspanHeight) {
              window.webkit.messageHandlers.leafspanHeight.postMessage(h);
            }
          }
          if (!isInteractive && typeof ResizeObserver !== 'undefined') {
            new ResizeObserver(report).observe(root);
          }
          (async () => {
            const renderId = 'leafspan-mmd-' + Math.floor(Math.random() * 1e9);
            try {
              if (typeof mermaid === 'undefined') {
                throw new Error('Mermaid runtime unavailable');
              }
              // Mermaid Gantt computes its x-scale from parent offsetWidth (which can be 0
              // while WKWebView is laying out from an initial zero frame), producing negative
              // task-bar widths and a squished chart. Wait one frame if needed and always
              // provide an explicit floor via gantt.useWidth.
              const readViewportWidth = () =>
                Math.max(
                  root.clientWidth || 0,
                  document.documentElement.clientWidth || 0,
                  window.innerWidth || 0
                );
              if (!isInteractive && readViewportWidth() < 120 && typeof requestAnimationFrame === 'function') {
                await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
              }
              const measuredWidth = Math.floor(readViewportWidth() - 28);
              const ganttMinWidth = isInteractive ? 960 : 720;
              const ganttWidth = Math.max(ganttMinWidth, Math.min(1280, measuredWidth > 0 ? measuredWidth : 0));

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
                gantt: {
                  useMaxWidth: \(useMaxWidth),
                  useWidth: ganttWidth,
                  leftPadding: 96,
                  rightPadding: 28,
                  topPadding: 48,
                  barHeight: 24,
                  barGap: 6,
                  fontSize: 12,
                  sectionFontSize: 12
                },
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
                  titleColor: '\(inkHex)',
                  mainBkg: '\(nodeBackground)',
                  nodeBorder: '\(border)',
                  edgeLabelBackground: '\(canvasHex)',
                  clusterBkg: '\(backgroundHex)',
                  clusterBorder: '\(border)',
                  gridColor: '\(ganttGrid)',
                  sectionBkgColor: '\(ganttSection)',
                  sectionBkgColor2: '\(ganttSection)',
                  altSectionBkgColor: '\(canvasHex)',
                  taskBkgColor: '\(nodeBackground)',
                  taskBorderColor: '\(border)',
                  taskTextColor: '\(inkHex)',
                  taskTextLightColor: '\(inkHex)',
                  taskTextDarkColor: '\(inkHex)',
                  taskTextOutsideColor: '\(inkHex)',
                  activeTaskBkgColor: '\(ganttActiveTask)',
                  activeTaskBorderColor: '\(accentHex)',
                  todayLineColor: '\(accentHex)',
                  fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
                  fontSize: '13px'
                }
              });
              const { svg, bindFunctions } = await mermaid.render(renderId, src);
              mountTarget.innerHTML = svg;
              if (typeof bindFunctions === 'function') {
                bindFunctions(mountTarget);
              }
              const rendered = mountTarget.querySelector('svg');
              if (rendered) {
                try {
                  const vb = (rendered.getAttribute('viewBox') || '').trim().split(/[\\s,]+/).map(Number);
                  // Mermaid Gantt appends an unclipped <g class="today"><line x1="..."/></g>
                  // even when today falls months/years outside the chart's date range, which
                  // explodes getBBox() and shrinks the visible timeline to a sliver.
                  if (vb.length === 4 && vb.every(Number.isFinite) && vb[2] > 1) {
                    const minBoundX = vb[0];
                    const maxBoundX = vb[0] + vb[2];
                    rendered.querySelectorAll('line.today').forEach((line) => {
                      const x1 = parseFloat(line.getAttribute('x1') || '');
                      if (Number.isFinite(x1) && (x1 < minBoundX || x1 > maxBoundX)) {
                        const group = line.closest('g.today');
                        if (group) { group.remove(); } else { line.remove(); }
                      }
                    });
                  }
                  // Prevent dense Gantt x-axis date ticks (e.g. daily YYYY-MM-DD labels) from overlapping.
                  const gridTicks = Array.from(rendered.querySelectorAll('.grid .tick'));
                  if (gridTicks.length > 1) {
                    let lastRight = -Infinity;
                    const minGap = 12;
                    for (const tick of gridTicks) {
                      const label = tick.querySelector('text');
                      if (!label) continue;
                      const match = (tick.getAttribute('transform') || '').match(/translate\\(\\s*([-\\d.]+)/);
                      const tx = match ? parseFloat(match[1]) : NaN;
                      const box = label.getBBox();
                      if (!Number.isFinite(tx) || !box || box.width <= 0) continue;
                      const left = tx + box.x;
                      const right = left + box.width;
                      if (left < lastRight + minGap) {
                        label.style.display = 'none';
                      } else {
                        lastRight = right;
                      }
                    }
                  }
                  const bbox = rendered.getBBox();
                  if (bbox && bbox.width > 0 && bbox.height > 0 && vb.length === 4 && vb.every(Number.isFinite)) {
                    const pad = 8;
                    const minX = Math.min(vb[0], bbox.x - pad);
                    const minY = Math.min(vb[1], bbox.y - pad);
                    const maxX = Math.max(vb[0] + vb[2], bbox.x + bbox.width + pad);
                    const maxY = Math.max(vb[1] + vb[3], bbox.y + bbox.height + pad);
                    const finalW = Math.ceil(maxX - minX);
                    const finalH = Math.ceil(maxY - minY);
                    if (minX < vb[0] || minY < vb[1] || maxX > vb[0] + vb[2] || maxY > vb[1] + vb[3]) {
                      rendered.setAttribute('viewBox', `${minX} ${minY} ${finalW} ${finalH}`);
                      if (isInteractive) {
                        rendered.style.width = `${finalW}px`;
                        rendered.style.height = `${finalH}px`;
                      } else {
                        rendered.removeAttribute('height');
                      }
                    }
                    if (!isInteractive && finalW > 1) {
                      rendered.setAttribute('width', '100%');
                      rendered.style.maxWidth = `min(100%, ${finalW}px)`;
                    }
                  }
                } catch (_) {}
                rendered.setAttribute('role', 'img');
                rendered.setAttribute('aria-label', 'Mermaid diagram');
              }
              \(interactiveAfterRender)
            } catch (e) {
              const orphan = document.getElementById('d' + renderId);
              if (orphan) { orphan.remove(); }
              const err = document.createElement('div');
              err.className = 'err';
              err.textContent = String(e);
              mountTarget.replaceChildren(err);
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

    private static func interactiveCanvasScript(
        contentExpression: String,
        preferViewBox: Bool,
        minScale: Double,
        minFitScale: Double,
        maxFitScale: Double,
        fitPadding: Int
    ) -> String {
        let viewBoxBranch = preferViewBox ? """
            const vb = (el.getAttribute('viewBox') || '').trim().split(/[\\s,]+/).map(Number);
            if (vb.length === 4 && vb.every(Number.isFinite) && vb[2] > 1 && vb[3] > 1) {
              contentW = vb[2];
              contentH = vb[3];
              return true;
            }
        """ : ""
        return """
          const stage = document.getElementById('stage');
          let tx = 0, ty = 0, scale = 1;
          let contentW = 0, contentH = 0;
          let dragging = false, lastX = 0, lastY = 0;
          let pinchActive = false, pinchDist = 0, pinchMidX = 0, pinchMidY = 0;
          let hasInitialFit = false;

          function applyTransform() {
            if (!stage) return;
            stage.style.transform = `translate3d(${tx}px, ${ty}px, 0) scale(${scale})`;
          }

          function getContentEl() {
            return \(contentExpression);
          }

          function measureContent() {
            const el = getContentEl();
            if (!el) return false;
            \(viewBoxBranch)
            const rect = el.getBoundingClientRect();
            const unscaledW = rect.width / (scale || 1);
            const unscaledH = rect.height / (scale || 1);
            if (unscaledW > 1 && unscaledH > 1) {
              contentW = unscaledW;
              contentH = unscaledH;
              return true;
            }
            return false;
          }

          function centerAtScale(nextScale) {
            const vw = window.innerWidth || document.documentElement.clientWidth || 1;
            const vh = window.innerHeight || document.documentElement.clientHeight || 1;
            scale = Math.min(4, Math.max(\(minScale), nextScale));
            tx = (vw - contentW * scale) / 2;
            ty = (vh - contentH * scale) / 2;
            applyTransform();
          }

          function fitToViewport() {
            if (!measureContent()) return;
            const vw = Math.max(1, (window.innerWidth || document.documentElement.clientWidth || 1) - \(fitPadding));
            const vh = Math.max(1, (window.innerHeight || document.documentElement.clientHeight || 1) - \(fitPadding));
            const fit = Math.min(vw / contentW, vh / contentH);
            centerAtScale(Math.min(\(maxFitScale), Math.max(\(minFitScale), fit)));
          }

          function resetZoom() {
            if (!measureContent()) return;
            centerAtScale(1);
          }

          function zoomAround(cx, cy, multiplier) {
            const next = Math.min(4, Math.max(\(minScale), scale * multiplier));
            const ratio = next / scale;
            tx = cx - (cx - tx) * ratio;
            ty = cy - (cy - ty) * ratio;
            scale = next;
            applyTransform();
          }

          window.__leafspanCanvas = {
            zoomIn() { zoomAround(window.innerWidth / 2, window.innerHeight / 2, 1.2); },
            zoomOut() { zoomAround(window.innerWidth / 2, window.innerHeight / 2, 1 / 1.2); },
            resetZoom,
            fitToViewport,
            getContentRect() {
              const el = getContentEl();
              if (!el) return null;
              const rect = el.getBoundingClientRect();
              return { x: rect.left, y: rect.top, width: rect.width, height: rect.height };
            }
          };

          root.addEventListener('pointerdown', (e) => {
            if (!e.isPrimary || pinchActive || e.button !== 0) return;
            dragging = true;
            lastX = e.clientX;
            lastY = e.clientY;
            document.body.style.cursor = 'grabbing';
            try { root.setPointerCapture(e.pointerId); } catch (_) {}
          });
          root.addEventListener('pointermove', (e) => {
            if (!dragging || pinchActive || !e.isPrimary) return;
            tx += e.clientX - lastX;
            ty += e.clientY - lastY;
            lastX = e.clientX;
            lastY = e.clientY;
            applyTransform();
          });
          function endDrag(e) {
            if (!dragging) return;
            dragging = false;
            document.body.style.cursor = 'grab';
            try { root.releasePointerCapture(e.pointerId); } catch (_) {}
          }
          root.addEventListener('pointerup', endDrag);
          root.addEventListener('pointercancel', endDrag);
          root.addEventListener('touchstart', (e) => {
            if (e.touches && e.touches.length === 2) {
              dragging = false;
              pinchActive = true;
              const t0 = e.touches[0], t1 = e.touches[1];
              pinchDist = Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
              pinchMidX = (t0.clientX + t1.clientX) / 2;
              pinchMidY = (t0.clientY + t1.clientY) / 2;
            }
          }, { passive: true });
          root.addEventListener('touchmove', (e) => {
            if (!pinchActive || !e.touches || e.touches.length !== 2) return;
            e.preventDefault();
            const t0 = e.touches[0], t1 = e.touches[1];
            const nextDist = Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
            const nextMidX = (t0.clientX + t1.clientX) / 2;
            const nextMidY = (t0.clientY + t1.clientY) / 2;
            tx += nextMidX - pinchMidX;
            ty += nextMidY - pinchMidY;
            if (pinchDist > 4 && nextDist > 4) {
              zoomAround(nextMidX, nextMidY, nextDist / pinchDist);
            } else {
              applyTransform();
            }
            pinchDist = nextDist;
            pinchMidX = nextMidX;
            pinchMidY = nextMidY;
          }, { passive: false });
          function endTouch(e) {
            if (!e.touches || e.touches.length < 2) {
              pinchActive = false;
              pinchDist = 0;
            }
          }
          root.addEventListener('touchend', endTouch, { passive: true });
          root.addEventListener('touchcancel', endTouch, { passive: true });
          root.addEventListener('wheel', (e) => {
            e.preventDefault();
            if (e.ctrlKey || e.metaKey) {
              const factor = Math.exp(-e.deltaY * 0.008);
              zoomAround(e.clientX, e.clientY, factor);
            } else {
              tx -= e.deltaX;
              ty -= e.deltaY;
              applyTransform();
            }
          }, { passive: false });
          root.addEventListener('dblclick', () => fitToViewport());
          window.addEventListener('resize', () => {
            if (!hasInitialFit) fitToViewport();
          });
        """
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
    /// Computes an integral `WKSnapshotConfiguration.rect` from content bounds,
    /// clamped to `viewportBounds` when non-empty so panned/zoomed canvases crop cleanly.
    public static func snapshotCropRect(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        padding: CGFloat = 8,
        viewportBounds: CGRect = .zero
    ) -> CGRect? {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              padding.isFinite, padding >= 0,
              width > 1, height > 1 else {
            return nil
        }
        let raw = CGRect(
            x: CGFloat(x) - padding,
            y: CGFloat(y) - padding,
            width: CGFloat(width) + padding * 2,
            height: CGFloat(height) + padding * 2
        )
        let bounded: CGRect
        if !viewportBounds.isNull, !viewportBounds.isEmpty,
           viewportBounds.width > 1, viewportBounds.height > 1 {
            bounded = raw.intersection(viewportBounds)
        } else {
            let maxX = max(0, raw.maxX)
            let maxY = max(0, raw.maxY)
            let minX = max(0, raw.minX)
            let minY = max(0, raw.minY)
            bounded = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        }
        guard !bounded.isNull, !bounded.isEmpty else { return nil }
        let integral = bounded.integral
        guard integral.width > 1, integral.height > 1 else { return nil }
        return integral
    }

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
