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
    var onConvertMermaidToCanvas: ((String) -> Void)? = nil
    let onExpand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @StateObject private var controller = IPadRichWebBlockController()
    @State private var renderedHeight: CGFloat = 110
    @State private var showingSource = false
    @State private var readyRenderKey = ""

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if showingSource {
                    sourceView
                } else {
                    let key = IPadRichBlockCache.renderKey(
                        kind: block.kind,
                        source: block.source,
                        palette: palette,
                        interactionMode: .embedded
                    )
                    let resolvedHeight = IPadRichBlockCache.height(for: key) ?? renderedHeight
                    ZStack {
                        if readyRenderKey != key, let snapshot = IPadRichBlockCache.snapshot(for: key) {
                            Image(uiImage: snapshot)
                                .resizable()
                                .scaledToFit()
                                .allowsHitTesting(false)
                        }
                        IPadRichWebBlockView(
                            kind: block.kind,
                            source: block.source,
                            palette: palette,
                            interactionMode: .embedded,
                            renderedHeight: $renderedHeight,
                            controller: controller,
                            onRenderReady: {
                                if readyRenderKey != key {
                                    readyRenderKey = key
                                }
                            }
                        )
                        .opacity(readyRenderKey == key || IPadRichBlockCache.snapshot(for: key) == nil ? 1 : 0)
                    }
                    .frame(
                        minHeight: block.kind == .math ? 56 : 110,
                        idealHeight: resolvedHeight,
                        maxHeight: max(
                            block.kind == .math ? 56 : 110,
                            resolvedHeight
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
                    .accessibilityIdentifier("leafspan.richBlock.toggleSource")

                    Button {
                        platform.copyText(block.source)
                    } label: {
                        Label(
                            String(localized: "Copy as Code"),
                            systemImage: "doc.on.doc"
                        )
                    }
                    .accessibilityIdentifier("leafspan.richBlock.copyCode")

                    if !showingSource && block.kind == .mermaid {
                        Divider()

                        if let onConvertMermaidToCanvas {
                            Button {
                                onConvertMermaidToCanvas(block.source)
                            } label: {
                                Label(
                                    String(localized: "Convert to Interactive Canvas"),
                                    systemImage: "flowchart"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.convertToCanvas")
                        }

                        Button {
                            copyRenderedImage()
                        } label: {
                            Label(
                                String(localized: "Copy Image"),
                                systemImage: "photo.on.rectangle"
                            )
                        }
                        .accessibilityIdentifier("leafspan.richBlock.copyImage")

                        Button {
                            exportPNG()
                        } label: {
                            Label(
                                String(localized: "Export PNG"),
                                systemImage: "square.and.arrow.down"
                            )
                        }
                        .accessibilityIdentifier("leafspan.richBlock.exportPNG")

                        Button {
                            exportSVG()
                        } label: {
                            Label(
                                String(localized: "Export SVG"),
                                systemImage: "curlybraces.square"
                            )
                        }
                        .accessibilityIdentifier("leafspan.richBlock.exportSVG")
                    }
                } label: {
                    controlIcon("ellipsis")
                }

                Button(action: onExpand) {
                    controlIcon("arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Expand in Content Area"))
                .accessibilityIdentifier("leafspan.richBlock.expand")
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
                        .accessibilityIdentifier("leafspan.richBlock.expanded.toggleSource")

                        Button {
                            platform.copyText(block.source)
                        } label: {
                            Label(
                                String(localized: "Copy as Code"),
                                systemImage: "doc.on.doc"
                            )
                        }
                        .accessibilityIdentifier("leafspan.richBlock.expanded.copyCode")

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
                            .accessibilityIdentifier("leafspan.richBlock.expanded.copyImage")

                            Button {
                                exportPNG()
                            } label: {
                                Label(
                                    String(localized: "Export PNG"),
                                    systemImage: "square.and.arrow.down"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.exportPNG")

                            Button {
                                exportSVG()
                            } label: {
                                Label(
                                    String(localized: "Export SVG"),
                                    systemImage: "curlybraces.square"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.exportSVG")

                            Divider()

                            Button {
                                controller.zoomOut()
                            } label: {
                                Label(
                                    String(localized: "Zoom Out"),
                                    systemImage: "minus.magnifyingglass"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.zoomOut")

                            Button {
                                controller.zoomIn()
                            } label: {
                                Label(
                                    String(localized: "Zoom In"),
                                    systemImage: "plus.magnifyingglass"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.zoomIn")

                            Button {
                                controller.fitDiagramToViewport()
                            } label: {
                                Label(
                                    String(localized: "Fit to Window"),
                                    systemImage: "arrow.down.right.and.arrow.up.left"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.fit")

                            Button {
                                controller.resetZoom()
                            } label: {
                                Label(
                                    String(localized: "Actual Size"),
                                    systemImage: "1.magnifyingglass"
                                )
                            }
                            .accessibilityIdentifier("leafspan.richBlock.expanded.actualSize")
                        }
                    } label: {
                        expandedControlIcon("ellipsis")
                    }

                    Button(action: onClose) {
                        expandedControlIcon("xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Close"))
                    .accessibilityIdentifier("leafspan.richBlock.expanded.close")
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

    private static let assetDataCache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.countLimit = 64
        c.totalCostLimit = 12 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    private static func cachedAssetData(at fileURL: URL) -> Data? {
        let key = fileURL.path as NSString
        if let cached = assetDataCache.object(forKey: key) {
            return cached as Data
        }
        guard let loaded = try? Data(contentsOf: fileURL) else { return nil }
        assetDataCache.setObject(loaded as NSData, forKey: key, cost: loaded.count)
        return loaded
    }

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
              let data = Self.cachedAssetData(at: fileURL) else {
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
