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
        case "Fill", "Maximize", nil, "":
            return .zoom
        default:
            return .zoom
        }
    }
}

enum WindowTitlebarDoubleClickPolicy {
    static let maxDragDistance: CGFloat = 6

    static func shouldTrigger(
        clickCount: Int,
        isFullScreen: Bool,
        inTitlebarBand: Bool,
        isInteractiveControl: Bool,
        mouseDownLocation: NSPoint?,
        mouseUpLocation: NSPoint,
        mouseDownWindowFrame: NSRect?,
        currentWindowFrame: NSRect
    ) -> Bool {
        guard clickCount == 2,
              !isFullScreen,
              inTitlebarBand,
              !isInteractiveControl else {
            return false
        }
        if let downLocation = mouseDownLocation {
            let distance = hypot(mouseUpLocation.x - downLocation.x, mouseUpLocation.y - downLocation.y)
            if distance > maxDragDistance {
                return false
            }
        }
        // If macOS already zoomed/moved the window on mouseDown, do not toggle it back on mouseUp.
        if let downFrame = mouseDownWindowFrame, !downFrame.equalTo(currentWindowFrame) {
            return false
        }
        return true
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
    var secondarySession: DocumentSession? = nil
    let chromeColor: NSColor
    var representedURL: URL? = nil
    var isDocumentEdited: Bool = false
    var onSwipeBack: (() -> Void)? = nil
    var onSwipeForward: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            model: model,
            secondarySession: secondarySession,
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
        context.coordinator.secondarySession = secondarySession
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
        weak var secondarySession: DocumentSession?
        weak var window: NSWindow?
        var chromeColor: NSColor
        var representedURL: URL?
        var isDocumentEdited: Bool
        var onSwipeBack: (() -> Void)?
        var onSwipeForward: (() -> Void)?
        private var downstreamDelegate: NSWindowDelegate?
        private var mouseDownMonitor: Any?
        private var mouseUpMonitor: Any?
        private var swipeMonitor: Any?
        private var lastTitlebarMouseDownLocation: NSPoint?
        private var lastTitlebarMouseDownFrame: NSRect?

        init(
            model: NotesModel,
            secondarySession: DocumentSession? = nil,
            chromeColor: NSColor,
            representedURL: URL?,
            isDocumentEdited: Bool,
            onSwipeBack: (() -> Void)?,
            onSwipeForward: (() -> Void)?
        ) {
            self.model = model
            self.secondarySession = secondarySession
            self.chromeColor = chromeColor
            self.representedURL = representedURL
            self.isDocumentEdited = isDocumentEdited
            self.onSwipeBack = onSwipeBack
            self.onSwipeForward = onSwipeForward
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            let isNewWindow = (self.window !== window)
            if window.backgroundColor != chromeColor {
                window.backgroundColor = chromeColor
            }
            if isNewWindow {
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
            }
            if window.representedURL != representedURL {
                window.representedURL = representedURL
            }
            if window.isDocumentEdited != isDocumentEdited {
                window.isDocumentEdited = isDocumentEdited
            }
            (NSApp?.delegate as? PKSNotesAppDelegate)?.registerSecondarySession(
                secondarySession,
                for: ObjectIdentifier(self)
            )
            model?.registerSecondarySession(secondarySession, for: ObjectIdentifier(self))
            installMonitorsIfNeeded()

            if !isNewWindow, window.delegate === self { return }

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
            (NSApp?.delegate as? PKSNotesAppDelegate)?.registerSecondarySession(
                nil,
                for: ObjectIdentifier(self)
            )
            model?.registerSecondarySession(nil, for: ObjectIdentifier(self))
            if let mouseDownMonitor {
                NSEvent.removeMonitor(mouseDownMonitor)
                self.mouseDownMonitor = nil
            }
            if let mouseUpMonitor {
                NSEvent.removeMonitor(mouseUpMonitor)
                self.mouseUpMonitor = nil
            }
            if let swipeMonitor {
                NSEvent.removeMonitor(swipeMonitor)
                self.swipeMonitor = nil
            }
            lastTitlebarMouseDownLocation = nil
            lastTitlebarMouseDownFrame = nil
            if let window, window.delegate === self {
                window.delegate = downstreamDelegate
            }
            window = nil
            downstreamDelegate = nil
        }

        private func installMonitorsIfNeeded() {
            if mouseDownMonitor == nil {
                mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    self?.recordTitlebarMouseDown(event)
                    return event
                }
            }
            if mouseUpMonitor == nil {
                mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                    if self?.handleTitlebarDoubleClick(event) == true {
                        return nil
                    }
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

        private func recordTitlebarMouseDown(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            let point = event.locationInWindow
            if point.y >= window.contentLayoutRect.maxY - 2 {
                lastTitlebarMouseDownLocation = point
                lastTitlebarMouseDownFrame = window.frame
            } else {
                lastTitlebarMouseDownLocation = nil
                lastTitlebarMouseDownFrame = nil
            }
        }

        @discardableResult
        private func handleTitlebarDoubleClick(_ event: NSEvent) -> Bool {
            defer {
                if event.clickCount >= 2 {
                    lastTitlebarMouseDownLocation = nil
                    lastTitlebarMouseDownFrame = nil
                }
            }
            guard let window, event.window === window else { return false }

            let point = event.locationInWindow
            let inTitlebarBand = point.y >= window.contentLayoutRect.maxY - 2

            // Ignore double-clicks on interactive controls (buttons, text fields, segmented controls,
            // popups, or renameable draft title controls).
            var isInteractiveControl = false
            if inTitlebarBand,
               let themeFrame = window.contentView?.superview,
               let hitView = themeFrame.hitTest(themeFrame.convert(point, from: nil)) {
                var cursor: NSView? = hitView
                while let view = cursor {
                    if view is NSControl || view is NSText {
                        isInteractiveControl = true
                        break
                    }
                    if model?.isAnonymousDraft == true,
                       view.accessibilityIdentifier() == "pks-document-title-control" {
                        isInteractiveControl = true
                        break
                    }
                    let className = NSStringFromClass(type(of: view))
                    if className.contains("TitlebarAccessory") == false &&
                        (className.contains("Button") || className.contains("TextField") || className.contains("PopUp") || className.contains("Menu")) {
                        isInteractiveControl = true
                        break
                    }
                    cursor = view.superview
                }
            }

            guard WindowTitlebarDoubleClickPolicy.shouldTrigger(
                clickCount: event.clickCount,
                isFullScreen: window.styleMask.contains(.fullScreen),
                inTitlebarBand: inTitlebarBand,
                isInteractiveControl: isInteractiveControl,
                mouseDownLocation: lastTitlebarMouseDownLocation,
                mouseUpLocation: point,
                mouseDownWindowFrame: lastTitlebarMouseDownFrame,
                currentWindowFrame: window.frame
            ) else {
                return false
            }

            let action = WindowTitlebarDoubleClickAction.resolve(
                defaultsValue: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
            )
            switch action {
            case .zoom:
                window.performZoom(nil)
                return true
            case .minimize:
                window.miniaturize(nil)
                return true
            case .none:
                return false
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
            return DualPaneCloseGuard.confirmClosing(
                model: model,
                secondarySessions: secondarySession.map { [$0] } ?? []
            )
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
            if subview is LeafspanSplitDividerHoverView { continue }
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
        installOrUpdateHoverOverlay(in: splitView)
    }

    @MainActor
    private static func installOrUpdateHoverOverlay(in splitView: NSSplitView) {
        guard splitView.isVertical, splitView.arrangedSubviews.count >= 2 else { return }
        if let existing = splitView.subviews.first(where: { $0 is LeafspanSplitDividerHoverView }) as? LeafspanSplitDividerHoverView {
            existing.syncGeometry(in: splitView)
            return
        }
        let overlay = LeafspanSplitDividerHoverView(splitView: splitView)
        splitView.addSubview(overlay, positioned: .above, relativeTo: nil)
        overlay.syncGeometry(in: splitView)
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

/// Non-hit-testing seam affordance attached to the main sidebar NSSplitView.
/// Invisible at rest to preserve Leafspan's borderless floating-card chrome;
/// smoothly reveals a hairline + capsule grabber centered in the seam right next
/// to the document card edge on hover or while actively dragging the sidebar width.
@MainActor
private final class LeafspanSplitDividerHoverView: NSView {
    private weak var hostSplitView: NSSplitView?
    private var seamTrackingArea: NSTrackingArea?
    private var trackingRect: NSRect = .zero
    private var resizeObserver: NSObjectProtocol?
    private var mouseUpMonitor: Any?
    private var isHovered = false
    private var isDragging = false

    init(splitView: NSSplitView) {
        self.hostSplitView = splitView
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0
        isHidden = true

        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSSplitView.willResizeSubviewsNotification,
            object: splitView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if (NSEvent.pressedMouseButtons & 1) != 0 {
                    self.setInteractionState(hovered: self.isHovered, dragging: true)
                    self.installDragEndMonitorIfNeeded()
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            removeSeamTrackingArea()
            removeDragEndMonitor()
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    func syncGeometry(in splitView: NSSplitView) {
        hostSplitView = splitView
        guard splitView.isVertical,
              splitView.arrangedSubviews.count >= 2 else {
            hideAndClearTracking()
            return
        }
        let leading = splitView.arrangedSubviews[0]
        guard !splitView.isSubviewCollapsed(leading),
              leading.frame.width > 12,
              !leading.isHidden else {
            hideAndClearTracking()
            return
        }

        let dividerX = leading.frame.maxX
        let cardVerticalSpan = documentCardVerticalSpan(in: splitView)
        guard cardVerticalSpan.height > 48 else {
            hideAndClearTracking()
            return
        }

        // Center the 12pt indicator frame slightly toward the 4pt seam right beside the card's left edge
        // so the 1.5pt hairline & 3.5pt pill sit cleanly at dividerX + 2 without overlapping card content.
        let targetFrame = NSRect(
            x: round(dividerX - 4),
            y: cardVerticalSpan.minY,
            width: 12,
            height: cardVerticalSpan.height
        )
        if !frame.equalTo(targetFrame) {
            frame = targetFrame
        }
        if isHidden {
            isHidden = false
        }

        // Match the native divider hit zone and reach the document card's left edge (dividerX + 4).
        let targetHitRect = NSRect(
            x: dividerX - 5,
            y: cardVerticalSpan.minY,
            width: 12,
            height: cardVerticalSpan.height
        )
        if !trackingRect.equalTo(targetHitRect) || seamTrackingArea == nil {
            installSeamTrackingArea(in: splitView, rect: targetHitRect)
        }

        if isDragging && (NSEvent.pressedMouseButtons & 1) == 0 {
            setInteractionState(hovered: isPointerInsideTrackingRect(in: splitView), dragging: false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        setInteractionState(hovered: true, dragging: isDragging)
    }

    override func mouseExited(with event: NSEvent) {
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            setInteractionState(hovered: false, dragging: false)
        } else {
            setInteractionState(hovered: false, dragging: isDragging)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let centerX = floor(bounds.midX) + 0.5
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let lineWidth: CGFloat = isDragging ? 1.5 : 1.0
        let lineAlpha: CGFloat = isDragging ? (dark ? 0.28 : 0.22) : (dark ? 0.16 : 0.12)
        NSColor.labelColor.withAlphaComponent(lineAlpha).setFill()
        NSBezierPath(
            roundedRect: NSRect(
                x: centerX - lineWidth / 2,
                y: bounds.minY,
                width: lineWidth,
                height: bounds.height
            ),
            xRadius: lineWidth / 2,
            yRadius: lineWidth / 2
        ).fill()

        let pillWidth: CGFloat = 3.5
        let pillHeight: CGFloat = min(36, max(20, bounds.height * 0.12))
        let pillAlpha: CGFloat = isDragging ? (dark ? 0.56 : 0.44) : (dark ? 0.34 : 0.26)
        let pillRect = NSRect(
            x: centerX - pillWidth / 2,
            y: bounds.midY - pillHeight / 2,
            width: pillWidth,
            height: pillHeight
        )
        NSColor.labelColor.withAlphaComponent(pillAlpha).setFill()
        NSBezierPath(
            roundedRect: pillRect,
            xRadius: pillWidth / 2,
            yRadius: pillWidth / 2
        ).fill()
    }

    private func documentCardVerticalSpan(in splitView: NSSplitView) -> (minY: CGFloat, height: CGFloat) {
        let inset = NotesGeometry.workspacePanelInset + 10
        guard let window = splitView.window else {
            let height = max(0, splitView.bounds.height - inset * 2)
            return (splitView.bounds.minY + inset, height)
        }
        let layoutRectInSplit = splitView.convert(window.contentLayoutRect, from: nil)
        let minY = max(splitView.bounds.minY, layoutRectInSplit.minY) + inset
        let maxY = min(splitView.bounds.maxY, layoutRectInSplit.maxY) - inset
        return (minY, max(0, maxY - minY))
    }

    private func installSeamTrackingArea(in splitView: NSSplitView, rect: NSRect) {
        removeSeamTrackingArea()
        trackingRect = rect
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        splitView.addTrackingArea(area)
        seamTrackingArea = area
    }

    private func removeSeamTrackingArea() {
        if let seamTrackingArea, let hostSplitView {
            hostSplitView.removeTrackingArea(seamTrackingArea)
        }
        seamTrackingArea = nil
        trackingRect = .zero
    }

    private func hideAndClearTracking() {
        removeSeamTrackingArea()
        removeDragEndMonitor()
        isHovered = false
        isDragging = false
        alphaValue = 0
        isHidden = true
    }

    private func installDragEndMonitorIfNeeded() {
        guard mouseUpMonitor == nil else { return }
        mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                let stillHovered = self.hostSplitView.map { self.isPointerInsideTrackingRect(in: $0) } ?? false
                self.setInteractionState(hovered: stillHovered, dragging: false)
                self.removeDragEndMonitor()
            }
            return event
        }
    }

    private func removeDragEndMonitor() {
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
            self.mouseUpMonitor = nil
        }
    }

    private func isPointerInsideTrackingRect(in splitView: NSSplitView) -> Bool {
        guard let window = splitView.window else { return false }
        let point = splitView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return trackingRect.contains(point)
    }

    private func setInteractionState(hovered: Bool, dragging: Bool) {
        let changed = (hovered != isHovered) || (dragging != isDragging)
        isHovered = hovered
        isDragging = dragging
        let targetAlpha: CGFloat = (hovered || dragging) ? 1.0 : 0.0
        if changed {
            needsDisplay = true
        }
        if abs(alphaValue - targetAlpha) > 0.01 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = targetAlpha > 0 ? 0.14 : 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = targetAlpha
            }
        }
    }
}
