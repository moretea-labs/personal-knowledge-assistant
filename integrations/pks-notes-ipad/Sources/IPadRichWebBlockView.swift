import LeafspanShared
import SwiftUI
import UIKit
import WebKit

/// Process-wide cache for rendered Mermaid/KaTeX heights and embedded snapshots
/// so scrolling back to previously rendered blocks shows instant geometry and imagery.
enum IPadRichBlockCache {
    private static let heightCache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 256
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    private static let snapshotCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 16 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak c] _ in
            c?.removeAllObjects()
        }
        return c
    }()

    static func renderKey(
        kind: LeafspanRichBlockKind,
        source: String,
        palette: LeafspanRichRenderPalette,
        interactionMode: LeafspanRichBlockInteractionMode
    ) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in source.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(kind.rawValue)-\(interactionMode.rawValue)-\(palette.isDark ? "d" : "l")-\(palette.inkHex)-\(palette.accentHex)-\(palette.backgroundHex)-\(palette.canvasHex)-\(source.utf8.count)-\(String(hash, radix: 16))"
    }

    static func height(for key: String) -> CGFloat? {
        guard let num = heightCache.object(forKey: key as NSString) else { return nil }
        let value = CGFloat(num.doubleValue)
        return (value.isFinite && value > 16) ? value : nil
    }

    static func setHeight(_ height: CGFloat, for key: String) {
        guard height.isFinite, height > 16 else { return }
        heightCache.setObject(NSNumber(value: Double(height)), forKey: key as NSString)
    }

    static func snapshot(for key: String) -> UIImage? {
        snapshotCache.object(forKey: key as NSString)
    }

    static func setSnapshot(_ image: UIImage, for key: String) {
        let bytes = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        snapshotCache.setObject(image, forKey: key as NSString, cost: max(1, bytes))
    }

    static func evictAll() {
        heightCache.removeAllObjects()
        snapshotCache.removeAllObjects()
    }
}

/// Weak `WKScriptMessageHandler` proxy preventing retain cycles in pooled `WKWebView`s.
final class WeakRichScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Bounded `@MainActor` pool reusing warm `WKWebView` instances for Mermaid & KaTeX blocks.
@MainActor
final class IPadRichWebViewPool {
    static let shared = IPadRichWebViewPool()
    static let maxIdleCount = 4

    final class Entry {
        let webView: WKWebView
        let proxy: WeakRichScriptMessageProxy
        let schemeHandler: IPadRichAssetSchemeHandler

        init(webView: WKWebView, proxy: WeakRichScriptMessageProxy, schemeHandler: IPadRichAssetSchemeHandler) {
            self.webView = webView
            self.proxy = proxy
            self.schemeHandler = schemeHandler
        }
    }

    private var idleEntries: [Entry] = []
    private var memoryObserver: NSObjectProtocol?

    var idleCount: Int { idleEntries.count }

    private init() {
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drain()
            }
        }
    }

    func acquire(
        handler: WKScriptMessageHandler,
        interactionMode: LeafspanRichBlockInteractionMode,
        kind: LeafspanRichBlockKind
    ) -> Entry {
        let entry: Entry
        if let reused = idleEntries.popLast() {
            entry = reused
        } else {
            let proxy = WeakRichScriptMessageProxy()
            let schemeHandler = IPadRichAssetSchemeHandler()
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(proxy, name: "leafspanHeight")
            configuration.setURLSchemeHandler(
                schemeHandler,
                forURLScheme: IPadRichAssetSchemeHandler.scheme
            )
            let webView = WKWebView(
                frame: CGRect(x: 0, y: 0, width: 680, height: 220),
                configuration: configuration
            )
            webView.isOpaque = false
            webView.backgroundColor = .clear
            webView.scrollView.backgroundColor = .clear
            webView.scrollView.alwaysBounceVertical = false
            webView.scrollView.showsVerticalScrollIndicator = false
            webView.scrollView.isDirectionalLockEnabled = true
            entry = Entry(webView: webView, proxy: proxy, schemeHandler: schemeHandler)
        }
        entry.proxy.target = handler
        entry.webView.scrollView.isScrollEnabled = interactionMode == .interactive || kind == .math
        entry.webView.scrollView.bounces = interactionMode == .interactive
        entry.webView.pageZoom = 1.0
        entry.webView.scrollView.setContentOffset(.zero, animated: false)
        return entry
    }

    func release(_ entry: Entry) {
        entry.proxy.target = nil
        entry.webView.stopLoading()
        entry.schemeHandler.update(html: "", assetsDirectory: nil)
        if idleEntries.count < Self.maxIdleCount {
            idleEntries.append(entry)
        } else {
            entry.webView.configuration.userContentController.removeScriptMessageHandler(forName: "leafspanHeight")
        }
    }

    func drain() {
        for entry in idleEntries {
            entry.proxy.target = nil
            entry.webView.stopLoading()
            entry.webView.configuration.userContentController.removeScriptMessageHandler(forName: "leafspanHeight")
        }
        idleEntries.removeAll()
    }
}

struct IPadRichWebBlockView: UIViewRepresentable {
    let kind: LeafspanRichBlockKind
    let source: String
    let palette: LeafspanRichRenderPalette
    let interactionMode: LeafspanRichBlockInteractionMode
    @Binding var renderedHeight: CGFloat
    let controller: IPadRichWebBlockController
    var onRenderReady: (() -> Void)? = nil

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var lastRenderKey = ""
        var onHeight: ((CGFloat) -> Void)?
        var onReady: (() -> Void)?
        var poolEntry: IPadRichWebViewPool.Entry?
        var snapshotTask: Task<Void, Never>?
        var allowSnapshot = false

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
            let rounded = ceil(height)
            let activeKey = lastRenderKey
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !activeKey.isEmpty {
                    IPadRichBlockCache.setHeight(rounded, for: activeKey)
                }
                self.onHeight?(rounded)
                self.onReady?()
                self.scheduleSnapshotIfNeeded(for: activeKey)
            }
        }

        @MainActor
        private func scheduleSnapshotIfNeeded(for key: String) {
            guard allowSnapshot, !key.isEmpty,
                  IPadRichBlockCache.snapshot(for: key) == nil,
                  let webView = poolEntry?.webView else { return }
            snapshotTask?.cancel()
            snapshotTask = Task { @MainActor [weak self, weak webView] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, let webView,
                      self.lastRenderKey == key,
                      webView.window != nil,
                      webView.bounds.width > 16,
                      webView.bounds.height > 16,
                      IPadRichBlockCache.snapshot(for: key) == nil else { return }
                let config = WKSnapshotConfiguration()
                config.afterScreenUpdates = false
                webView.takeSnapshot(with: config) { image, _ in
                    if let image {
                        IPadRichBlockCache.setSnapshot(image, for: key)
                    }
                }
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
        coordinator.onReady = onRenderReady
        coordinator.allowSnapshot = (interactionMode == .embedded)
        return coordinator
    }

    func makeUIView(context: Context) -> WKWebView {
        let entry = IPadRichWebViewPool.shared.acquire(
            handler: context.coordinator,
            interactionMode: interactionMode,
            kind: kind
        )
        context.coordinator.poolEntry = entry
        context.coordinator.allowSnapshot = (interactionMode == .embedded)
        if let cachedHeight = IPadRichBlockCache.height(for: renderKey),
           abs(renderedHeight - cachedHeight) > 1 {
            DispatchQueue.main.async {
                renderedHeight = cachedHeight
            }
        }
        controller.attach(entry.webView)
        loadContent(into: entry, coordinator: context.coordinator)
        return entry.webView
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
        context.coordinator.onReady = onRenderReady
        context.coordinator.allowSnapshot = (interactionMode == .embedded)
        controller.attach(webView)
        let key = renderKey
        if context.coordinator.lastRenderKey != key, let entry = context.coordinator.poolEntry {
            loadContent(into: entry, coordinator: context.coordinator)
        }
    }

    static func dismantleUIView(
        _ webView: WKWebView,
        coordinator: Coordinator
    ) {
        coordinator.snapshotTask?.cancel()
        coordinator.snapshotTask = nil
        if let entry = coordinator.poolEntry {
            coordinator.poolEntry = nil
            IPadRichWebViewPool.shared.release(entry)
        } else {
            webView.configuration.userContentController
                .removeScriptMessageHandler(forName: "leafspanHeight")
        }
    }

    private var renderKey: String {
        IPadRichBlockCache.renderKey(
            kind: kind,
            source: source,
            palette: palette,
            interactionMode: interactionMode
        )
    }

    private func loadContent(
        into entry: IPadRichWebViewPool.Entry,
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
        entry.schemeHandler.update(html: html, assetsDirectory: assets)
        if let entryURL = URL(string: "\(IPadRichAssetSchemeHandler.scheme)://\(IPadRichAssetSchemeHandler.host)/index.html") {
            entry.webView.load(URLRequest(url: entryURL))
        }
    }
}

enum IPadDiagramExportError: LocalizedError {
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
