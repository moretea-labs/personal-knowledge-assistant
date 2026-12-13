import AppKit
import QuickLookUI
import SwiftUI

enum WindowTitlebarDoubleClickAction: Equatable {
    case zoom
    case minimize
    case none

    static func resolve(defaultsValue: String?) -> Self {
        switch defaultsValue?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "Minimize":
            return .minimize
        case "None":
            return .none
        default:
            return .zoom
        }
    }
}

/// Lightweight floating Quick Look panel for sidebar Spacebar preview.
@MainActor
final class SidebarQuickLookPresenter: NSObject, NSWindowDelegate {
    static let shared = SidebarQuickLookPresenter()

    private var panel: NSPanel?
    private var previewView: QLPreviewView?
    private var currentURL: URL?

    func toggle(url: URL) {
        let std = url.standardizedFileURL
        if let panel, panel.isVisible, currentURL == std {
            panel.orderOut(nil)
            currentURL = nil
            return
        }
        preview(url: std)
    }

    func preview(url: URL) {
        let std = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: std.path) else { return }
        currentURL = std
        if let panel, let previewView {
            previewView.previewItem = std as NSURL
            panel.title = std.lastPathComponent
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let frame = NSRect(x: 0, y: 0, width: 760, height: 560)
        guard let qlView = QLPreviewView(frame: frame, style: .normal) else { return }
        qlView.shouldCloseWithWindow = false
        qlView.autoresizingMask = [.width, .height]
        qlView.previewItem = std as NSURL

        let newPanel = NSPanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = std.lastPathComponent
        newPanel.isFloatingPanel = true
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.contentView = qlView
        newPanel.center()
        self.previewView = qlView
        self.panel = newPanel
        newPanel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        currentURL = nil
    }
}

/// Installs native macOS window behaviors (close guard, representedURL/isDocumentEdited,
/// blank titlebar/toolbar double-click zoom/minimize, and two-finger swipe navigation)
/// without replacing SwiftUI's existing window delegate behavior.
struct WindowCloseGuard: NSViewRepresentable {
    let model: NotesModel
    let chromeColor: NSColor
    var representedURL: URL? = nil
    var isDocumentEdited: Bool = false
    var onSwipeBack: (() -> Void)? = nil
    var onSwipeForward: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            model: model,
            chromeColor: chromeColor,
            representedURL: representedURL,
            isDocumentEdited: isDocumentEdited,
            onSwipeBack: onSwipeBack,
            onSwipeForward: onSwipeForward
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            context.coordinator.attach(to: view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.model = model
        context.coordinator.chromeColor = chromeColor
        context.coordinator.representedURL = representedURL
        context.coordinator.isDocumentEdited = isDocumentEdited
        context.coordinator.onSwipeBack = onSwipeBack
        context.coordinator.onSwipeForward = onSwipeForward
        context.coordinator.attach(to: view.window)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        weak var model: NotesModel?
        weak var window: NSWindow?
        var chromeColor: NSColor
        var representedURL: URL?
        var isDocumentEdited: Bool
        var onSwipeBack: (() -> Void)?
        var onSwipeForward: (() -> Void)?
        private var downstreamDelegate: NSWindowDelegate?
        private var mouseUpMonitor: Any?
        private var swipeMonitor: Any?

        init(
            model: NotesModel,
            chromeColor: NSColor,
            representedURL: URL?,
            isDocumentEdited: Bool,
            onSwipeBack: (() -> Void)?,
            onSwipeForward: (() -> Void)?
        ) {
            self.model = model
            self.chromeColor = chromeColor
            self.representedURL = representedURL
            self.isDocumentEdited = isDocumentEdited
            self.onSwipeBack = onSwipeBack
            self.onSwipeForward = onSwipeForward
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            window.backgroundColor = chromeColor
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.toolbar?.showsBaselineSeparator = false
            LeafspanSplitDividerSuppressor.installIfNeeded()
            LeafspanSplitDividerSuppressor.apply(to: window)
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                LeafspanSplitDividerSuppressor.apply(to: window)
            }
            if window.representedURL != representedURL {
                window.representedURL = representedURL
            }
            if window.isDocumentEdited != isDocumentEdited {
                window.isDocumentEdited = isDocumentEdited
            }
            installMonitorsIfNeeded()

            if self.window === window, window.delegate === self { return }

            if let previousWindow = self.window, previousWindow.delegate === self {
                previousWindow.delegate = downstreamDelegate
            }
            downstreamDelegate = nil

            self.window = window
            if let currentDelegate = window.delegate, currentDelegate !== self {
                downstreamDelegate = currentDelegate
            }
            window.delegate = self
        }

        func detach() {
            if let mouseUpMonitor {
                NSEvent.removeMonitor(mouseUpMonitor)
                self.mouseUpMonitor = nil
            }
            if let swipeMonitor {
                NSEvent.removeMonitor(swipeMonitor)
                self.swipeMonitor = nil
            }
            if let window, window.delegate === self {
                window.delegate = downstreamDelegate
            }
            window = nil
            downstreamDelegate = nil
        }

        private func installMonitorsIfNeeded() {
            if mouseUpMonitor == nil {
                mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                    self?.handleTitlebarDoubleClick(event)
                    return event
                }
            }
            if swipeMonitor == nil {
                swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
                    self?.handleSwipe(event)
                    return event
                }
            }
        }

        private func handleTitlebarDoubleClick(_ event: NSEvent) {
            guard event.clickCount == 2,
                  let window,
                  event.window === window,
                  !window.styleMask.contains(.fullScreen) else { return }

            // Check if click is inside the titlebar/toolbar chrome band.
            let point = event.locationInWindow
            let inTitlebarBand = point.y >= window.contentLayoutRect.maxY - 2
            guard inTitlebarBand else { return }

            // Ignore double-clicks on interactive controls (buttons, text fields, segmented controls, popups).
            if let themeFrame = window.contentView?.superview,
               let hitView = themeFrame.hitTest(themeFrame.convert(point, from: nil)) {
                var cursor: NSView? = hitView
                while let view = cursor {
                    if view is NSControl || view is NSText {
                        return
                    }
                    let className = NSStringFromClass(type(of: view))
                    if className.contains("TitlebarAccessory") == false &&
                        (className.contains("Button") || className.contains("TextField") || className.contains("PopUp") || className.contains("Menu")) {
                        return
                    }
                    cursor = view.superview
                }
            }

            let action = WindowTitlebarDoubleClickAction.resolve(
                defaultsValue: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
            )
            switch action {
            case .zoom:
                window.performZoom(nil)
            case .minimize:
                window.miniaturize(nil)
            case .none:
                break
            }
        }

        private func handleSwipe(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            if event.deltaX > 0 {
                onSwipeBack?()
            } else if event.deltaX < 0 {
                onSwipeForward?()
            }
        }

        func window(
            _ window: NSWindow,
            willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
        ) -> NSApplication.PresentationOptions {
            let options = downstreamDelegate?.window?(
                window, willUseFullScreenPresentationOptions: proposedOptions
            ) ?? proposedOptions
            return options.subtracting(.autoHideToolbar)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if downstreamDelegate?.windowShouldClose?(sender) == false {
                return false
            }
            return model?.confirmClosingNote() ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || downstreamDelegate?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if let downstreamDelegate, downstreamDelegate.responds(to: selector) {
                return downstreamDelegate
            }
            return super.forwardingTarget(for: selector)
        }
    }
}

private enum LeafspanSplitDividerSuppressor {
    private static let installOnce: Void = {
        swizzle(
            NSSplitView.self,
            original: #selector(getter: NSSplitView.dividerColor),
            swizzled: #selector(getter: NSSplitView.leafspan_clearDividerColor)
        )
        swizzle(
            NSSplitView.self,
            original: #selector(NSSplitView.drawDivider(in:)),
            swizzled: #selector(NSSplitView.leafspan_drawDivider(in:))
        )
        swizzle(
            NSSplitView.self,
            original: #selector(NSView.layout),
            swizzled: #selector(NSSplitView.leafspan_splitViewLayout)
        )
    }()

    private static func swizzle(_ cls: AnyClass, original: Selector, swizzled: Selector) {
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let swizzledMethod = class_getInstanceMethod(cls, swizzled) else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }

    static func installIfNeeded() {
        _ = installOnce
    }

    @MainActor
    static func apply(to window: NSWindow) {
        if let rootVC = window.contentViewController {
            clearSplitViewControllers(in: rootVC)
        }
        if let rootView = window.contentView?.superview ?? window.contentView {
            clearSplitViewDividers(in: rootView)
        }
    }

    @MainActor
    fileprivate static func hideSplitChrome(in splitView: NSSplitView) {
        for subview in splitView.subviews {
            let className = NSStringFromClass(type(of: subview))
            let isSplitDividerOrShadow =
                className.contains("SplitDivider")
                || className.contains("SplitViewShadow")
                || ((className.contains("Divider") || className.contains("Separator"))
                    && (subview.bounds.width <= 2.5 || subview.bounds.height <= 2.5))
            if isSplitDividerOrShadow {
                if subview.alphaValue != 0 {
                    subview.alphaValue = 0
                }
                if let layer = subview.layer {
                    if layer.opacity != 0 {
                        layer.opacity = 0
                    }
                    for sublayer in layer.sublayers ?? [] where sublayer.opacity != 0 {
                        sublayer.opacity = 0
                    }
                }
            }
        }
    }

    @MainActor
    private static func clearSplitViewControllers(in controller: NSViewController) {
        if let splitVC = controller as? NSSplitViewController {
            for item in splitVC.splitViewItems {
                item.titlebarSeparatorStyle = .none
            }
        }
        for child in controller.children {
            clearSplitViewControllers(in: child)
        }
    }

    @MainActor
    private static func clearSplitViewDividers(in view: NSView) {
        if let splitView = view as? NSSplitView {
            hideSplitChrome(in: splitView)
            splitView.needsDisplay = true
        }
        for subview in view.subviews {
            clearSplitViewDividers(in: subview)
        }
    }
}

private extension NSSplitView {
    @objc dynamic var leafspan_clearDividerColor: NSColor {
        .clear
    }

    @objc dynamic func leafspan_drawDivider(in rect: NSRect) {
        // Intentionally suppress native split-view divider line drawing.
    }

    @objc dynamic func leafspan_splitViewLayout() {
        self.leafspan_splitViewLayout()
        LeafspanSplitDividerSuppressor.hideSplitChrome(in: self)
    }
}
