import AppKit
import Foundation
import SwiftUI
import WebKit
import LeafspanShared

/// Delegates directly to `LeafspanShared.LeafspanMarkdownMathPreprocessor` so
/// macOS and iPadOS share a single math preprocessing implementation.
typealias MarkdownMathPreprocessor = LeafspanShared.LeafspanMarkdownMathPreprocessor

typealias LeafspanRichBlockKind = LeafspanShared.LeafspanRichBlockKind

enum LeafspanRichBlockHeightCache {
    private static let lock = NSLock()
    private static let maxEntries = 256
    private nonisolated(unsafe) static var heights: [String: CGFloat] = [:]

    static func height(for key: String) -> CGFloat? {
        lock.lock()
        defer { lock.unlock() }
        return heights[key]
    }

    static func set(_ height: CGFloat, for key: String) {
        guard height.isFinite, height > 16 else { return }
        lock.lock()
        if heights.count >= maxEntries, heights[key] == nil {
            heights.removeAll(keepingCapacity: true)
        }
        heights[key] = height
        lock.unlock()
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
    @Environment(\.notesLanguage) private var language
    @State private var renderedHeight: CGFloat? = nil
    @State private var isReadyToMountWebView = false

    struct PaletteHex: Sendable, Equatable {
        let ink: String
        let accent: String
        let bg: String
        let canvas: String
    }

    private static let paletteLock = NSLock()
    private static let maxPaletteCacheEntries = 64
    private nonisolated(unsafe) static var paletteCache: [String: PaletteHex] = [:]

    static func resolvedPaletteHex(theme: NotesTheme, dark: Bool) -> PaletteHex {
        let key = "\(theme.cacheKey)|\(dark ? "d" : "l")"
        paletteLock.lock()
        if let cached = paletteCache[key] {
            paletteLock.unlock()
            return cached
        }
        paletteLock.unlock()

        let built = PaletteHex(
            ink: hexString(from: theme.ink, dark: dark, fallback: dark ? "#E6E8EC" : "#22262C"),
            accent: hexString(from: theme.chromeAccent, dark: dark, fallback: dark ? "#7AA2F7" : "#2E7DE9"),
            bg: hexString(from: theme.codeBackground, dark: dark, fallback: dark ? "#22252C" : "#F3F5F7"),
            canvas: hexString(from: theme.canvas, dark: dark, fallback: dark ? "#111318" : "#FFFFFF")
        )
        paletteLock.lock()
        if paletteCache.count >= maxPaletteCacheEntries, paletteCache[key] == nil {
            paletteCache.removeAll(keepingCapacity: true)
        }
        paletteCache[key] = built
        paletteLock.unlock()
        return built
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let palette = Self.resolvedPaletteHex(theme: theme, dark: isDark)
        let inkHex = palette.ink
        let accentHex = palette.accent
        let bgHex = palette.bg
        let canvasHex = palette.canvas
        let renderKey = Self.stableRenderKey(
            kind: kind,
            interactionMode: interactionMode,
            isDark: isDark,
            inkHex: inkHex,
            accentHex: accentHex,
            bgHex: bgHex,
            canvasHex: canvasHex,
            source: source
        )
        let cachedHeight = LeafspanRichBlockHeightCache.height(for: renderKey)
        let resolvedHeight = renderedHeight
            ?? cachedHeight
            ?? Self.estimatedFallbackHeight(kind: kind, source: source)
        let frameHeight = viewportHeight ?? max(kind == .math ? 56 : 110, resolvedHeight)
        let mountImmediately = interactionMode == .interactive

        Group {
            if mountImmediately || isReadyToMountWebView {
                RichWebBlockRepresentable(
                    kind: kind,
                    source: source,
                    isDark: isDark,
                    inkHex: inkHex,
                    accentHex: accentHex,
                    bgHex: bgHex,
                    canvasHex: canvasHex,
                    interactionMode: interactionMode,
                    controller: controller,
                    renderKey: renderKey,
                    renderedHeight: $renderedHeight
                )
            } else {
                placeholderView
            }
        }
        .frame(height: frameHeight)
        .task(id: renderKey) {
            if mountImmediately {
                isReadyToMountWebView = true
                return
            }
            if isReadyToMountWebView {
                return
            }
            let dwellMs = cachedHeight != nil ? 60 : 120
            do {
                try await Task.sleep(for: .milliseconds(dwellMs))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let acquired = await MacRichBlockLoadQueue.shared.acquire()
            guard acquired, !Task.isCancelled else {
                if acquired {
                    MacRichBlockLoadQueue.shared.release()
                }
                return
            }
            isReadyToMountWebView = true
            MacRichBlockLoadQueue.shared.scheduleRelease(afterMilliseconds: 450)
        }
    }

    private var placeholderView: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(theme.codeBackground.opacity(0.65))
            .overlay {
                HStack(spacing: 6) {
                    Image(systemName: kind == .math ? "function" : "flowchart")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.42))
                    Text(kind == .math
                         ? language.localized(en: "Formula", zh: "公式", ja: "数式")
                         : language.localized(en: "Diagram", zh: "图表", ja: "図"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.42))
                }
            }
            .accessibilityHidden(true)
    }

    /// Estimate a reasonable placeholder height before WKWebView reports its measured SVG size,
    /// reducing layout jumps when uncached diagrams or multi-line math blocks hydrate asynchronously.
    static func estimatedFallbackHeight(kind: LeafspanRichBlockKind, source: String) -> CGFloat {
        let lineCount = max(1, source.split(separator: "\n", omittingEmptySubsequences: false).count)
        if kind == .math {
            return min(240, max(56, CGFloat(36 + lineCount * 22)))
        }
        return min(520, max(160, CGFloat(120 + lineCount * 22)))
    }

    private static func stableRenderKey(
        kind: LeafspanRichBlockKind,
        interactionMode: LeafspanRichBlockInteractionMode,
        isDark: Bool,
        inkHex: String,
        accentHex: String,
        bgHex: String,
        canvasHex: String,
        source: String
    ) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in source.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(kind)-\(interactionMode)-\(isDark ? "d" : "l")-\(inkHex)-\(accentHex)-\(bgHex)-\(canvasHex)-\(source.utf8.count)-\(String(hash, radix: 16))"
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

/// Weak `WKScriptMessageHandler` proxy preventing retain cycles in pooled `RichBlockWebView`s.
final class WeakMacRichScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Bounded `@MainActor` concurrency gate limiting simultaneous WKWebView instantiations
/// and Mermaid/KaTeX JS compilations while scrolling long documents.
@MainActor
final class MacRichBlockLoadQueue {
    static let shared = MacRichBlockLoadQueue()
    static let maxConcurrent = 2

    private var activeCount = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < Self.maxConcurrent {
            activeCount += 1
            return true
        }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else if activeCount < Self.maxConcurrent {
                    activeCount += 1
                    continuation.resume(returning: true)
                } else {
                    waiters.append((id: token, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self,
                      let idx = self.waiters.firstIndex(where: { $0.id == token }) else { return }
                let waiter = self.waiters.remove(at: idx)
                waiter.continuation.resume(returning: false)
            }
        }
    }

    func scheduleRelease(afterMilliseconds delayMs: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            self?.release()
        }
    }

    func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        activeCount = max(0, activeCount - 1)
    }
}

/// Bounded `@MainActor` pool reusing warm `RichBlockWebView` instances on macOS.
@MainActor
final class MacRichWebViewPool {
    static let shared = MacRichWebViewPool()
    static let maxIdleCount = 6

    final class Entry {
        let webView: RichBlockWebView
        let proxy: WeakMacRichScriptMessageProxy

        init(webView: RichBlockWebView, proxy: WeakMacRichScriptMessageProxy) {
            self.webView = webView
            self.proxy = proxy
        }
    }

    private var idleEntries: [Entry] = []

    var idleCount: Int { idleEntries.count }

    func acquire(handler: WKScriptMessageHandler, interactionMode: LeafspanRichBlockInteractionMode) -> Entry {
        let entry: Entry
        if let reused = idleEntries.popLast() {
            entry = reused
        } else {
            let proxy = WeakMacRichScriptMessageProxy()
            let config = WKWebViewConfiguration()
            config.userContentController.add(proxy, name: "leafspanHeight")
            config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
            let webView = RichBlockWebView(
                frame: NSRect(x: 0, y: 0, width: 760, height: 220),
                configuration: config
            )
            webView.setValue(false, forKey: "drawsBackground")
            entry = Entry(webView: webView, proxy: proxy)
        }
        entry.proxy.target = handler
        entry.webView.passesScrollWheelToNextResponder = interactionMode == .embedded
        entry.webView.allowsMagnification = interactionMode == .interactive
        return entry
    }

    func release(_ entry: Entry) {
        entry.proxy.target = nil
        entry.webView.stopLoading()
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

/// Embedded renderers yield hit-testing and wheel events to the Markdown reader.
/// Expanded renderers keep native WebKit scrolling and magnification for pan/zoom.
final class RichBlockWebView: WKWebView {
    var passesScrollWheelToNextResponder = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesScrollWheelToNextResponder {
            return nil
        }
        return super.hitTest(point)
    }

    private func enclosingOuterScrollView() -> NSScrollView? {
        var cursor: NSView? = superview
        while let current = cursor {
            if let scroll = current as? NSScrollView {
                return scroll
            }
            cursor = current.superview
        }
        return nil
    }

    override func scrollWheel(with event: NSEvent) {
        if passesScrollWheelToNextResponder {
            if let outer = enclosingOuterScrollView() {
                outer.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
        } else {
            super.scrollWheel(with: event)
        }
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
    @Binding var renderedHeight: CGFloat?

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var lastRenderKey: String = ""
        var onHeight: ((CGFloat) -> Void)?
        weak var controller: LeafspanRichWebBlockController?
        var poolEntry: MacRichWebViewPool.Entry?

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "leafspanHeight" else { return }
            if let num = message.body as? NSNumber {
                let h = CGFloat(num.doubleValue)
                if h.isFinite && h > 16 {
                    let rounded = ceil(h)
                    let key = lastRenderKey
                    DispatchQueue.main.async {
                        if !key.isEmpty {
                            LeafspanRichBlockHeightCache.set(rounded, for: key)
                        }
                        self.onHeight?(rounded)
                    }
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let c = Coordinator()
        c.onHeight = { newHeight in
            if abs((renderedHeight ?? 0) - newHeight) > 1 {
                renderedHeight = newHeight
            }
        }
        return c
    }

    func makeNSView(context: Context) -> WKWebView {
        let entry = MacRichWebViewPool.shared.acquire(
            handler: context.coordinator,
            interactionMode: interactionMode
        )
        context.coordinator.poolEntry = entry
        context.coordinator.controller = controller
        controller?.attach(entry.webView)
        loadContent(into: entry.webView, coordinator: context.coordinator)
        return entry.webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onHeight = { newHeight in
            if abs((renderedHeight ?? 0) - newHeight) > 1 {
                renderedHeight = newHeight
            }
        }

        if let richWebView = webView as? RichBlockWebView {
            richWebView.passesScrollWheelToNextResponder = interactionMode == .embedded
        }
        webView.allowsMagnification = interactionMode == .interactive

        if context.coordinator.controller !== controller {
            context.coordinator.controller?.detach(webView)
            context.coordinator.controller = controller
            controller?.attach(webView)
        }

        if context.coordinator.lastRenderKey != renderKey {
            loadContent(into: webView, coordinator: context.coordinator)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.controller?.detach(webView)
        if let entry = coordinator.poolEntry {
            coordinator.poolEntry = nil
            MacRichWebViewPool.shared.release(entry)
        } else {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "leafspanHeight")
        }
    }

    private func loadContent(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastRenderKey = renderKey
        guard let assetsDir = LeafspanRichRenderAssets.directoryURL else { return }
        let html = buildHTML()
        webView.loadHTMLString(html, baseURL: assetsDir)
    }

    private func buildHTML() -> String {
        LeafspanRichRenderHTML.document(
            kind: kind,
            source: source,
            palette: .init(
                isDark: isDark,
                inkHex: inkHex,
                accentHex: accentHex,
                backgroundHex: bgHex,
                canvasHex: canvasHex
            ),
            interactionMode: interactionMode
        )
    }
}
