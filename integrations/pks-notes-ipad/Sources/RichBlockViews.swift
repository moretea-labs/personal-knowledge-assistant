import LeafspanShared
import SwiftUI
import UIKit
import WebKit

struct IPadExpandedRichBlock: Equatable {
    let kind: LeafspanRichBlockKind
    let source: String
}

struct IPadRichBlockSurface: View {
    let block: LeafspanMarkdownRichBlock
    let onExpand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @StateObject private var controller = IPadRichWebBlockController()
    @State private var renderedHeight: CGFloat = 110
    @State private var showingSource = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if showingSource {
                    sourceView
                } else {
                    IPadRichWebBlockView(
                        kind: block.kind,
                        source: block.source,
                        palette: palette,
                        interactionMode: .embedded,
                        renderedHeight: $renderedHeight,
                        controller: controller
                    )
                    .frame(
                        minHeight: block.kind == .math ? 56 : 110,
                        idealHeight: renderedHeight,
                        maxHeight: max(
                            block.kind == .math ? 56 : 110,
                            renderedHeight
                        )
                    )
                    .padding(.top, 18)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 4) {
                Menu {
                    Button {
                        showingSource.toggle()
                    } label: {
                        Label(
                            showingSource
                                ? String(localized: "Show Diagram")
                                : String(localized: "Show Source"),
                            systemImage: showingSource
                                ? "point.3.connected.trianglepath.dotted"
                                : "chevron.left.forwardslash.chevron.right"
                        )
                    }

                    Button {
                        platform.copyText(block.source)
                    } label: {
                        Label(
                            String(localized: "Copy as Code"),
                            systemImage: "doc.on.doc"
                        )
                    }

                    if !showingSource && block.kind == .mermaid {
                        Divider()

                        Button {
                            copyRenderedImage()
                        } label: {
                            Label(
                                String(localized: "Copy Image"),
                                systemImage: "photo.on.rectangle"
                            )
                        }

                        Button {
                            exportPNG()
                        } label: {
                            Label(
                                String(localized: "Export PNG"),
                                systemImage: "square.and.arrow.down"
                            )
                        }

                        Button {
                            exportSVG()
                        } label: {
                            Label(
                                String(localized: "Export SVG"),
                                systemImage: "curlybraces.square"
                            )
                        }
                    }
                } label: {
                    controlIcon("ellipsis")
                }

                Button(action: onExpand) {
                    controlIcon("arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Expand in Content Area"))
            }
            .padding(.top, 4)
            .padding(.trailing, 4)
        }
        .background(appearance.theme.canvas)
        .alert(
            String(localized: "Action Failed"),
            isPresented: errorBinding
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                controller.errorMessage = nil
            }
        } message: {
            Text(controller.errorMessage ?? "")
        }
    }

    private var sourceView: some View {
        ScrollView(.horizontal) {
            Text(block.source)
                .font(.system(.footnote, design: .monospaced))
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
                .fill(appearance.theme.codeBackground)
        )
    }

    private func controlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(
                width: LeafspanDesignMetrics.minimumInteractiveTarget,
                height: LeafspanDesignMetrics.minimumInteractiveTarget
            )
            .contentShape(Rectangle())
    }

    private var palette: LeafspanRichRenderPalette {
        colorScheme == .dark ? .dark : .light
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { controller.errorMessage != nil },
            set: { presented in
                if !presented {
                    controller.errorMessage = nil
                }
            }
        )
    }

    private func copyRenderedImage() {
        controller.renderedImage { result in
            switch result {
            case .success(let image):
                platform.copyImage(image)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportPNG() {
        controller.exportPNG { result in
            switch result {
            case .success(let url):
                platform.share(url: url)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportSVG() {
        controller.exportSVG { result in
            switch result {
            case .success(let url):
                platform.share(url: url)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }
}

struct IPadRichBlockExpandedView: View {
    let block: IPadExpandedRichBlock
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var platform: IPadPlatformServices
    @StateObject private var controller = IPadRichWebBlockController()
    @State private var renderedHeight: CGFloat = 420
    @State private var showingSource = false

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                Group {
                    if showingSource {
                        ScrollView([.horizontal, .vertical]) {
                            Text(block.source)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(24)
                                .frame(
                                    minWidth: proxy.size.width,
                                    alignment: .topLeading
                                )
                        }
                    } else {
                        IPadRichWebBlockView(
                            kind: block.kind,
                            source: block.source,
                            palette: palette,
                            interactionMode: .interactive,
                            renderedHeight: $renderedHeight,
                            controller: controller
                        )
                        .frame(
                            width: proxy.size.width,
                            height: proxy.size.height
                        )
                    }
                }
                .frame(
                    width: proxy.size.width,
                    height: proxy.size.height
                )

                HStack(spacing: 4) {
                    Menu {
                        Button {
                            showingSource.toggle()
                        } label: {
                            Label(
                                showingSource
                                    ? String(localized: "Show Diagram")
                                    : String(localized: "Show Source"),
                                systemImage: showingSource
                                    ? "point.3.connected.trianglepath.dotted"
                                    : "chevron.left.forwardslash.chevron.right"
                            )
                        }

                        Button {
                            platform.copyText(block.source)
                        } label: {
                            Label(
                                String(localized: "Copy as Code"),
                                systemImage: "doc.on.doc"
                            )
                        }

                        if !showingSource && block.kind == .mermaid {
                            Divider()

                            Button {
                                copyRenderedImage()
                            } label: {
                                Label(
                                    String(localized: "Copy Image"),
                                    systemImage: "photo.on.rectangle"
                                )
                            }

                            Button {
                                exportPNG()
                            } label: {
                                Label(
                                    String(localized: "Export PNG"),
                                    systemImage: "square.and.arrow.down"
                                )
                            }

                            Button {
                                exportSVG()
                            } label: {
                                Label(
                                    String(localized: "Export SVG"),
                                    systemImage: "curlybraces.square"
                                )
                            }

                            Divider()

                            Button {
                                controller.zoomOut()
                            } label: {
                                Label(
                                    String(localized: "Zoom Out"),
                                    systemImage: "minus.magnifyingglass"
                                )
                            }

                            Button {
                                controller.zoomIn()
                            } label: {
                                Label(
                                    String(localized: "Zoom In"),
                                    systemImage: "plus.magnifyingglass"
                                )
                            }

                            Button {
                                controller.fitDiagramToViewport()
                            } label: {
                                Label(
                                    String(localized: "Fit to Window"),
                                    systemImage: "arrow.down.right.and.arrow.up.left"
                                )
                            }

                            Button {
                                controller.resetZoom()
                            } label: {
                                Label(
                                    String(localized: "Actual Size"),
                                    systemImage: "1.magnifyingglass"
                                )
                            }
                        }
                    } label: {
                        expandedControlIcon("ellipsis")
                    }

                    Button(action: onClose) {
                        expandedControlIcon("xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Close"))
                }
                .padding(.top, 8)
                .padding(.trailing, 8)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .alert(
            String(localized: "Action Failed"),
            isPresented: errorBinding
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                controller.errorMessage = nil
            }
        } message: {
            Text(controller.errorMessage ?? "")
        }
    }

    private func expandedControlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(
                width: LeafspanDesignMetrics.minimumInteractiveTarget,
                height: LeafspanDesignMetrics.minimumInteractiveTarget
            )
            .contentShape(Rectangle())
    }

    private var palette: LeafspanRichRenderPalette {
        colorScheme == .dark ? .dark : .light
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { controller.errorMessage != nil },
            set: { presented in
                if !presented {
                    controller.errorMessage = nil
                }
            }
        )
    }

    private func copyRenderedImage() {
        controller.renderedImage { result in
            switch result {
            case .success(let image):
                platform.copyImage(image)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportPNG() {
        controller.exportPNG { result in
            switch result {
            case .success(let url):
                platform.share(url: url)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }

    private func exportSVG() {
        controller.exportSVG { result in
            switch result {
            case .success(let url):
                platform.share(url: url)
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
final class IPadRichWebBlockController: NSObject, ObservableObject {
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
        webView.pageZoom = 1
        webView.scrollView.setContentOffset(.zero, animated: false)
    }

    func zoomIn() {
        adjustZoom(multiplier: 1.2)
    }

    func zoomOut() {
        adjustZoom(multiplier: 1 / 1.2)
    }

    func fitDiagramToViewport() {
        guard let webView else { return }
        webView.evaluateJavaScript(
            """
            (() => {
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const box = svg.getBoundingClientRect();
              return { width: box.width, height: box.height };
            })()
            """
        ) { [weak webView] value, _ in
            guard let webView,
                  let metrics = value as? [String: Any],
                  let width = metrics["width"] as? Double,
                  let height = metrics["height"] as? Double,
                  width > 1,
                  height > 1 else {
                return
            }

            let usableWidth = max(1, webView.bounds.width - 72)
            let usableHeight = max(1, webView.bounds.height - 72)
            let scale = min(
                usableWidth / CGFloat(width),
                usableHeight / CGFloat(height)
            )
            webView.pageZoom = min(1.8, max(0.35, scale))
            webView.scrollView.setContentOffset(.zero, animated: false)
        }
    }

    func renderedImage(
        completion: @escaping (Result<UIImage, Error>) -> Void
    ) {
        snapshotPNG { result in
            switch result {
            case .success(let data):
                guard let image = UIImage(data: data) else {
                    completion(
                        .failure(IPadDiagramExportError.pngEncodingFailed)
                    )
                    return
                }
                completion(.success(image))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func exportPNG(
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        snapshotPNG { result in
            switch result {
            case .success(let data):
                completion(
                    Self.writeTemporaryFile(
                        data: data,
                        name: "Leafspan Diagram.png"
                    )
                )
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func exportSVG(
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        styledSVGData { result in
            switch result {
            case .success(let data):
                completion(
                    Self.writeTemporaryFile(
                        data: data,
                        name: "Leafspan Diagram.svg"
                    )
                )
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private func adjustZoom(multiplier: CGFloat) {
        guard let webView else { return }
        webView.pageZoom = min(
            3,
            max(0.35, webView.pageZoom * multiplier)
        )
    }

    private func snapshotPNG(
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        guard let webView else {
            completion(.failure(IPadDiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript(
            """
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
            """
        ) { value, error in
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
                completion(
                    .failure(
                        IPadDiagramExportError.diagramBoundsUnavailable
                    )
                )
                return
            }

            let padding: CGFloat = 8
            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(
                x: max(0, CGFloat(x) - padding),
                y: max(0, CGFloat(y) - padding),
                width: CGFloat(width) + padding * 2,
                height: CGFloat(height) + padding * 2
            ).integral
            configuration.afterScreenUpdates = true

            webView.takeSnapshot(with: configuration) { image, snapshotError in
                if let snapshotError {
                    completion(.failure(snapshotError))
                    return
                }
                guard let data = image?.pngData() else {
                    completion(
                        .failure(IPadDiagramExportError.pngEncodingFailed)
                    )
                    return
                }
                completion(.success(data))
            }
        }
    }

    private func styledSVGData(
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        guard let webView else {
            completion(.failure(IPadDiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript(
            "document.querySelector('#root svg') ? document.querySelector('#root svg').outerHTML : ''"
        ) { value, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let svg = value as? String, !svg.isEmpty else {
                completion(.failure(IPadDiagramExportError.svgUnavailable))
                return
            }

            webView.evaluateJavaScript(
                "getComputedStyle(document.body).backgroundColor || '#ffffff'"
            ) { backgroundValue, backgroundError in
                if let backgroundError {
                    completion(.failure(backgroundError))
                    return
                }
                let background = (backgroundValue as? String)
                    .flatMap { $0.isEmpty ? nil : $0 }
                    ?? "#ffffff"
                guard let data = LeafspanDiagramExport.selfContainedSVGData(
                    svg: svg,
                    background: background
                ) else {
                    completion(.failure(IPadDiagramExportError.svgUnavailable))
                    return
                }
                completion(.success(data))
            }
        }
    }

    private static func writeTemporaryFile(
        data: Data,
        name: String
    ) -> Result<URL, Error> {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LeafspanExports",
                isDirectory: true
            )
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let url = directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(error)
        }
    }
}

final class IPadRichAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "leafspan-rich"
    static let host = "local"

    private let lock = NSLock()
    private var currentHTML: Data = Data()
    private var assetsDirectory: URL?

    func update(html: String, assetsDirectory: URL?) {
        lock.lock()
        self.currentHTML = Data(html.utf8)
        self.assetsDirectory = assetsDirectory
        lock.unlock()
    }

    static func resolveAssetURL(for requestPath: String, in directory: URL) -> URL? {
        let trimmed = requestPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = root.appendingPathComponent(trimmed).standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else { return nil }
        return candidate
    }

    static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        default: return "application/octet-stream"
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        lock.lock()
        let htmlData = currentHTML
        let assetsDir = assetsDirectory
        lock.unlock()

        let path = url.path
        if path.isEmpty || path == "/" || path == "/index.html" {
            let response = URLResponse(
                url: url,
                mimeType: "text/html",
                expectedContentLength: htmlData.count,
                textEncodingName: "utf-8"
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(htmlData)
            urlSchemeTask.didFinish()
            return
        }

        guard let assetsDir,
              let fileURL = Self.resolveAssetURL(for: path, in: assetsDir),
              let data = try? Data(contentsOf: fileURL) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let mime = Self.mimeType(for: fileURL.pathExtension)
        let response = URLResponse(
            url: url,
            mimeType: mime,
            expectedContentLength: data.count,
            textEncodingName: mime.contains("charset=utf-8") ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

struct IPadRichWebBlockView: UIViewRepresentable {
    let kind: LeafspanRichBlockKind
    let source: String
    let palette: LeafspanRichRenderPalette
    let interactionMode: LeafspanRichBlockInteractionMode
    @Binding var renderedHeight: CGFloat
    let controller: IPadRichWebBlockController

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var lastRenderKey = ""
        var onHeight: ((CGFloat) -> Void)?
        let schemeHandler = IPadRichAssetSchemeHandler()

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == "leafspanHeight",
                  let value = message.body as? NSNumber else {
                return
            }
            let height = CGFloat(value.doubleValue)
            guard height.isFinite, height > 16 else { return }
            Task { @MainActor in
                self.onHeight?(ceil(height))
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onHeight = { height in
            if abs(renderedHeight - height) > 1 {
                renderedHeight = height
            }
        }
        return coordinator
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(
            context.coordinator,
            name: "leafspanHeight"
        )
        configuration.setURLSchemeHandler(
            context.coordinator.schemeHandler,
            forURLScheme: IPadRichAssetSchemeHandler.scheme
        )

        let webView = WKWebView(
            frame: .zero,
            configuration: configuration
        )
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled =
            interactionMode == .interactive
        webView.scrollView.bounces =
            interactionMode == .interactive
        controller.attach(webView)
        loadContent(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(
        _ webView: WKWebView,
        context: Context
    ) {
        context.coordinator.onHeight = { height in
            if abs(renderedHeight - height) > 1 {
                renderedHeight = height
            }
        }
        controller.attach(webView)
        let key = renderKey
        if context.coordinator.lastRenderKey != key {
            loadContent(
                into: webView,
                coordinator: context.coordinator
            )
        }
    }

    static func dismantleUIView(
        _ webView: WKWebView,
        coordinator: Coordinator
    ) {
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "leafspanHeight")
    }

    private var renderKey: String {
        "\(kind.rawValue)-\(interactionMode.rawValue)-\(palette.isDark)-\(palette.inkHex)-\(palette.accentHex)-\(palette.backgroundHex)-\(palette.canvasHex)-\(source.hashValue)"
    }

    private func loadContent(
        into webView: WKWebView,
        coordinator: Coordinator
    ) {
        coordinator.lastRenderKey = renderKey
        guard let assets = LeafspanRichRenderAssets.directoryURL else {
            let message = String(localized: "Diagram Renderer Assets Missing")
            Task { @MainActor in
                controller.errorMessage = message
            }
            return
        }
        let html = LeafspanRichRenderHTML.document(
            kind: kind,
            source: source,
            palette: palette,
            interactionMode: interactionMode
        )
        coordinator.schemeHandler.update(html: html, assetsDirectory: assets)
        if let entryURL = URL(string: "\(IPadRichAssetSchemeHandler.scheme)://\(IPadRichAssetSchemeHandler.host)/index.html") {
            webView.load(URLRequest(url: entryURL))
        }
    }
}

private enum IPadDiagramExportError: LocalizedError {
    case rendererUnavailable
    case diagramBoundsUnavailable
    case pngEncodingFailed
    case svgUnavailable

    var errorDescription: String? {
        switch self {
        case .rendererUnavailable:
            return String(localized: "Diagram Renderer Not Ready")
        case .diagramBoundsUnavailable:
            return String(localized: "Diagram Bounds Not Ready")
        case .pngEncodingFailed:
            return String(localized: "Unable to Encode PNG")
        case .svgUnavailable:
            return String(localized: "Unable to Export SVG")
        }
    }
}
