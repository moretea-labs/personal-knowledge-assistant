import LeafspanShared
import SwiftUI
import UIKit
import WebKit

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
            interactionMode == .interactive || kind == .math
        webView.scrollView.bounces =
            interactionMode == .interactive
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.isDirectionalLockEnabled = true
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
