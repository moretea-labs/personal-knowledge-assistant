import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum LeafspanRichBlockInteractionMode: Equatable {
    case embedded
    case interactive
}

/// Shared interaction surface for document-native diagrams.
///
/// Embedded diagrams deliberately yield scroll-wheel events to the Markdown reader.
/// The expanded surface switches the same renderer into an interactive viewport so
/// trackpad pan/magnification belongs to the diagram instead of the document.
struct LeafspanDiagramSurface: View {
    let source: String
    let theme: NotesTheme
    let isChinese: Bool

    @StateObject private var rendererController = LeafspanRichWebBlockController()
    @Environment(\.leafspanDiagramExpand) private var expandDiagram
    @State private var showingSource = false
    @State private var isHovering = false
    @State private var copiedSource = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if showingSource {
                    LeafspanDiagramSourceView(source: source, theme: theme)
                        .transition(.opacity)
                } else {
                    LeafspanRichWebBlockView(
                        kind: .mermaid,
                        source: source,
                        theme: theme,
                        interactionMode: .embedded,
                        controller: rendererController
                    )
                    .padding(.top, 18)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)

            controls
                .padding(.top, 4)
                .padding(.trailing, 4)
                .opacity(isHovering || showingSource ? 1 : 0.58)
                .animation(.easeOut(duration: 0.14), value: isHovering)
        }
        .frame(maxWidth: .infinity)
        .background(theme.canvas)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .alert(
            isChinese ? "操作失败" : "Action failed",
            isPresented: errorBinding
        ) {
            Button(isChinese ? "好" : "OK", role: .cancel) {
                rendererController.errorMessage = nil
            }
        } message: {
            Text(rendererController.errorMessage ?? "")
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            Menu {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showingSource.toggle()
                    }
                } label: {
                    Label(
                        showingSource
                            ? (isChinese ? "显示图表" : "Show diagram")
                            : (isChinese ? "显示源码" : "Show source"),
                        systemImage: showingSource ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right"
                    )
                }

                Button {
                    copySource()
                } label: {
                    Label(
                        copiedSource
                            ? (isChinese ? "已复制源码" : "Source copied")
                            : (isChinese ? "复制为代码" : "Copy as code"),
                        systemImage: copiedSource ? "checkmark" : "doc.on.doc"
                    )
                }

                Divider()

                Button {
                    rendererController.copyRenderedImage()
                } label: {
                    Label(isChinese ? "复制图片" : "Copy image", systemImage: "photo.on.rectangle")
                }
                .disabled(showingSource)

                Button {
                    rendererController.exportPNG()
                } label: {
                    Label(isChinese ? "导出 PNG" : "Export PNG", systemImage: "square.and.arrow.down")
                }
                .disabled(showingSource)

                Button {
                    rendererController.exportSVG()
                } label: {
                    Label(isChinese ? "导出 SVG" : "Export SVG", systemImage: "curlybraces.square")
                }
                .disabled(showingSource)
            } label: {
                controlIcon("ellipsis")
                    .help(isChinese ? "图表操作" : "Diagram actions")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button {
                expandDiagram(source)
            } label: {
                controlIcon("arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.plain)
            .help(isChinese ? "在内容区展开" : "Expand in content area")
        }
    }

    private func controlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(theme.ink.opacity(0.72))
            .frame(width: 28, height: 28)
            .background(.ultraThinMaterial, in: Circle())
            .contentShape(Circle())
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { rendererController.errorMessage != nil },
            set: { presented in
                if !presented {
                    rendererController.errorMessage = nil
                }
            }
        )
    }

    private func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        copiedSource = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            copiedSource = false
        }
    }
}

private struct LeafspanDiagramSourceView: View {
    let source: String
    let theme: NotesTheme

    var body: some View {
        ScrollView(.horizontal) {
            Text(source)
                .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.ink.opacity(0.82))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 40)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.codeBackground)
        )
    }
}

private struct LeafspanDiagramExpandKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var leafspanDiagramExpand: (String) -> Void {
        get { self[LeafspanDiagramExpandKey.self] }
        set { self[LeafspanDiagramExpandKey.self] = newValue }
    }
}

struct LeafspanDiagramExpandedView: View {
    let source: String
    let theme: NotesTheme
    let isChinese: Bool
    let onClose: () -> Void

    @StateObject private var rendererController = LeafspanRichWebBlockController()
    @State private var showingSource = false
    @State private var copiedSource = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                Group {
                    if showingSource {
                        LeafspanDiagramSourceView(source: source, theme: theme)
                            .padding(20)
                    } else {
                        LeafspanRichWebBlockView(
                            kind: .mermaid,
                            source: source,
                            theme: theme,
                            interactionMode: .interactive,
                            viewportHeight: max(320, proxy.size.height - 40),
                            controller: rendererController
                        )
                        .padding(20)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }

            HStack(spacing: 5) {
                Menu {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showingSource.toggle()
                        }
                    } label: {
                        Label(
                            showingSource
                                ? (isChinese ? "显示图表" : "Show diagram")
                                : (isChinese ? "显示源码" : "Show source"),
                            systemImage: showingSource ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right"
                        )
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copiedSource = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            copiedSource = false
                        }
                    } label: {
                        Label(
                            copiedSource
                                ? (isChinese ? "已复制源码" : "Source copied")
                                : (isChinese ? "复制为代码" : "Copy as code"),
                            systemImage: copiedSource ? "checkmark" : "doc.on.doc"
                        )
                    }

                    if !showingSource {
                        Divider()

                        Button {
                            rendererController.copyRenderedImage()
                        } label: {
                            Label(isChinese ? "复制图片" : "Copy image", systemImage: "photo.on.rectangle")
                        }

                        Button {
                            rendererController.exportPNG()
                        } label: {
                            Label(isChinese ? "导出 PNG" : "Export PNG", systemImage: "square.and.arrow.down")
                        }

                        Button {
                            rendererController.exportSVG()
                        } label: {
                            Label(isChinese ? "导出 SVG" : "Export SVG", systemImage: "curlybraces.square")
                        }

                        Button {
                            rendererController.zoomOut()
                        } label: {
                            Label(isChinese ? "缩小" : "Zoom out", systemImage: "minus.magnifyingglass")
                        }

                        Button {
                            rendererController.zoomIn()
                        } label: {
                            Label(isChinese ? "放大" : "Zoom in", systemImage: "plus.magnifyingglass")
                        }

                        Button {
                            rendererController.fitDiagramToViewport()
                        } label: {
                            Label(isChinese ? "适合窗口" : "Fit to window", systemImage: "arrow.down.right.and.arrow.up.left")
                        }

                        Button {
                            rendererController.resetZoom()
                        } label: {
                            Label(isChinese ? "实际大小" : "Actual size", systemImage: "1.magnifyingglass")
                        }
                    }
                } label: {
                    expandedControlIcon("ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Button {
                    onClose()
                } label: {
                    expandedControlIcon("xmark")
                }
                .buttonStyle(.plain)
                .help(isChinese ? "关闭" : "Close")
            }
            .padding(.top, 12)
            .padding(.trailing, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .ignoresSafeArea()
        .onExitCommand {
            onClose()
        }
        .alert(
            isChinese ? "操作失败" : "Action failed",
            isPresented: Binding(
                get: { rendererController.errorMessage != nil },
                set: { presented in
                    if !presented {
                        rendererController.errorMessage = nil
                    }
                }
            )
        ) {
            Button(isChinese ? "好" : "OK", role: .cancel) {
                rendererController.errorMessage = nil
            }
        } message: {
            Text(rendererController.errorMessage ?? "")
        }
    }

    private func expandedControlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(theme.ink.opacity(0.74))
            .frame(width: 30, height: 30)
            .background(.ultraThinMaterial, in: Circle())
            .contentShape(Circle())
    }
}

final class LeafspanRichWebBlockController: ObservableObject {
    @Published var errorMessage: String?

    private weak var webView: WKWebView?

    func attach(_ webView: WKWebView) {
        self.webView = webView
    }

    func detach(_ webView: WKWebView) {
        if self.webView === webView {
            self.webView = nil
        }
    }

    func resetZoom() {
        guard let webView else { return }
        let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        webView.setMagnification(1, centeredAt: center)
        webView.evaluateJavaScript("window.scrollTo(0, 0)")
    }

    func zoomIn() {
        adjustZoom(multiplier: 1.2)
    }

    func zoomOut() {
        adjustZoom(multiplier: 1 / 1.2)
    }

    func fitDiagramToViewport() {
        guard let webView else { return }
        webView.evaluateJavaScript("""
            (() => {
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const box = svg.getBoundingClientRect();
              return { width: box.width, height: box.height };
            })()
            """) { [weak webView] value, _ in
                guard let webView,
                      let metrics = value as? [String: Any],
                      let width = metrics["width"] as? Double,
                      let height = metrics["height"] as? Double,
                      width > 1,
                      height > 1 else { return }

                DispatchQueue.main.async {
                    let usableWidth = max(1, webView.bounds.width - 72)
                    let usableHeight = max(1, webView.bounds.height - 72)
                    let scale = min(usableWidth / width, usableHeight / height)
                    let fitted = min(1.8, max(0.35, scale))
                    let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
                    webView.setMagnification(fitted, centeredAt: center)
                    webView.evaluateJavaScript("window.scrollTo(0, 0)")
                }
            }
    }

    private func adjustZoom(multiplier: CGFloat) {
        guard let webView else { return }
        let next = min(3, max(0.35, webView.magnification * multiplier))
        let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        webView.setMagnification(next, centeredAt: center)
    }

    func copyRenderedImage() {
        snapshotDiagramPNG { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    NSPasteboard.general.clearContents()
                    if !NSPasteboard.general.setData(data, forType: .png) {
                        self?.errorMessage = "Could not copy the rendered diagram."
                    }
                case .failure(let error):
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportPNG() {
        snapshotDiagramPNG { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    self?.save(
                        data: data,
                        suggestedName: "Leafspan Diagram.png",
                        contentType: .png
                    )
                case .failure(let error):
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportSVG() {
        styledSVGData { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    self?.save(
                        data: data,
                        suggestedName: "Leafspan Diagram.svg",
                        contentType: .svg
                    )
                case .failure(let error):
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// PNG export deliberately snapshots WebKit's already-painted result instead of
    /// asking AppKit to re-render Mermaid SVG. This preserves exactly the same
    /// text, foreign glyph shaping, colors and line styles the reader sees.
    private func snapshotDiagramPNG(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript("""
            (() => {
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const rect = svg.getBoundingClientRect();
              return {
                x: rect.left + window.scrollX,
                y: rect.top + window.scrollY,
                width: rect.width,
                height: rect.height
              };
            })()
            """) { value, error in
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let metrics = value as? [String: Any],
                      let x = metrics["x"] as? Double,
                      let y = metrics["y"] as? Double,
                      let width = metrics["width"] as? Double,
                      let height = metrics["height"] as? Double,
                      width > 1,
                      height > 1 else {
                    completion(.failure(DiagramExportError.diagramBoundsUnavailable))
                    return
                }

                let padding: CGFloat = 8
                let rect = CGRect(
                    x: max(0, CGFloat(x) - padding),
                    y: max(0, CGFloat(y) - padding),
                    width: CGFloat(width) + padding * 2,
                    height: CGFloat(height) + padding * 2
                ).integral

                let configuration = WKSnapshotConfiguration()
                configuration.rect = rect
                configuration.afterScreenUpdates = true

                webView.takeSnapshot(with: configuration) { image, snapshotError in
                    if let snapshotError {
                        completion(.failure(snapshotError))
                        return
                    }
                    guard let image,
                          let tiff = image.tiffRepresentation,
                          let bitmap = NSBitmapImageRep(data: tiff),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        completion(.failure(DiagramExportError.pngEncodingFailed))
                        return
                    }
                    completion(.success(png))
                }
            }
    }

    /// SVG export deliberately keeps the WebKit work tiny: retrieve Mermaid's
    /// already-rendered SVG markup and the document background as plain strings,
    /// then make the file self-contained on the Swift side. This avoids WebKit
    /// DOM-cloning/serialization edge cases while preserving native SVG text.
    private func styledSVGData(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript("document.querySelector('#root svg') ? document.querySelector('#root svg').outerHTML : ''") { value, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let svg = value as? String, !svg.isEmpty else {
                completion(.failure(DiagramExportError.svgUnavailable))
                return
            }

            webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor || '#ffffff'") { backgroundValue, backgroundError in
                if let backgroundError {
                    completion(.failure(backgroundError))
                    return
                }
                let background = (backgroundValue as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "#ffffff"
                guard let data = Self.selfContainedSVGData(svg: svg, background: background) else {
                    completion(.failure(DiagramExportError.svgUnavailable))
                    return
                }
                completion(.success(data))
            }
        }
    }

    private static func selfContainedSVGData(svg: String, background: String) -> Data? {
        guard let openingEnd = svg.firstIndex(of: ">") else { return nil }

        var opening = String(svg[...openingEnd])
        if !opening.contains("xmlns=") {
            opening = opening.replacingOccurrences(
                of: "<svg",
                with: "<svg xmlns=\"http://www.w3.org/2000/svg\"",
                options: [],
                range: opening.range(of: "<svg")
            )
        }

        var x = "0"
        var y = "0"
        var width = "100%"
        var height = "100%"

        if let range = opening.range(of: #"viewBox="[^"]+""#, options: .regularExpression) {
            let attribute = String(opening[range])
            if let firstQuote = attribute.firstIndex(of: "\""),
               let lastQuote = attribute.lastIndex(of: "\""),
               firstQuote < lastQuote {
                let raw = attribute[attribute.index(after: firstQuote)..<lastQuote]
                let parts = raw
                    .split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" || $0 == "\n" })
                    .map(String.init)
                if parts.count == 4 {
                    x = parts[0]
                    y = parts[1]
                    width = parts[2]
                    height = parts[3]
                }
            }
        }

        let exportStyle = """
        <style>
        .node rect { rx: 12px; ry: 12px; }
        .node rect, .node polygon, .node path { stroke-width: 0.75px !important; }
        .flowchart-link, .edgePath path { stroke-width: 1px !important; opacity: 0.68 !important; }
        marker path, .marker { opacity: 0.72 !important; }
        .nodeLabel, .label, text { font-weight: 500; letter-spacing: -0.01em; }
        .edgeLabel { background: transparent !important; }
        .edgeLabel rect { fill: transparent !important; stroke: none !important; opacity: 0 !important; }
        .cluster rect { fill: transparent !important; stroke-dasharray: 3 4; stroke-width: 0.75px !important; }
        </style>
        """

        let safeBackground = background
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        let backgroundRect = """
        <rect x="\(x)" y="\(y)" width="\(width)" height="\(height)" fill="\(safeBackground)" stroke="none"/>
        """

        let remainder = String(svg[svg.index(after: openingEnd)...])
        let output = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            + opening
            + exportStyle
            + backgroundRect
            + remainder
        return output.data(using: .utf8)
    }

    private func save(data: Data, suggestedName: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private enum DiagramExportError: LocalizedError {
    case rendererUnavailable
    case diagramBoundsUnavailable
    case pngEncodingFailed
    case svgUnavailable

    var errorDescription: String? {
        switch self {
        case .rendererUnavailable:
            return "The diagram renderer is not available yet."
        case .diagramBoundsUnavailable:
            return "The rendered diagram bounds are not available yet."
        case .pngEncodingFailed:
            return "The rendered diagram could not be encoded as PNG."
        case .svgUnavailable:
            return "The rendered SVG is not available yet."
        }
    }
}
