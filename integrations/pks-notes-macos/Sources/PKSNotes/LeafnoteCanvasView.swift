import AppKit
import LeafspanShared
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

enum LeafnoteCanvasTool: String, CaseIterable {
    case select
    case pan
    case connect
}

/// Pure Figma-compatible keyboard shortcut actions for the whiteboard canvas.
enum LeafnoteCanvasShortcutAction: Equatable {
    case selectTool(LeafnoteCanvasTool)
    case addShape(LeafspanCanvasNodeShape)
    case zoomIn
    case zoomOut
    case zoomReset100
    case zoomToFit
    case zoomToSelection
    case nudge(dx: Double, dy: Double)
}

enum LeafnoteCanvasShortcutResolver {
    static func resolve(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) -> LeafnoteCanvasShortcutAction? {
        let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
        guard modifiers.intersection(disallowed).isEmpty else { return nil }

        let shift = modifiers.contains(.shift)

        // Arrow keys nudge the selected node (4pt normal, 16pt with Shift)
        let nudgeStep = shift ? 16.0 : 4.0
        switch keyCode {
        case 123: return .nudge(dx: -nudgeStep, dy: 0)
        case 124: return .nudge(dx: nudgeStep, dy: 0)
        case 125: return .nudge(dx: 0, dy: nudgeStep)
        case 126: return .nudge(dx: 0, dy: -nudgeStep)
        default: break
        }

        // Figma Shift+0 / Shift+1 / Shift+2 viewport shortcuts (checked by physical keyCode)
        if shift {
            switch keyCode {
            case 29: return .zoomReset100      // Shift+0
            case 18: return .zoomToFit         // Shift+1
            case 19: return .zoomToSelection   // Shift+2
            default: break
            }
        }

        guard let raw = charactersIgnoringModifiers?.lowercased(), raw.count == 1 else {
            return nil
        }

        switch raw {
        case "v": return .selectTool(.select)
        case "h": return .selectTool(.pan)
        case "a", "l": return .selectTool(.connect)
        case "r": return .addShape(.rectangle)
        case "d": return .addShape(.diamond)
        case "o": return .addShape(.rounded)
        case "e": return .addShape(.ellipse)
        case "t": return .addShape(.text)
        case "s": return .addShape(.sticky)
        case "+", "=": return .zoomIn
        case "-", "_": return .zoomOut
        default: return nil
        }
    }
}

enum LeafnoteConnectorHandleSide: CaseIterable {
    case top
    case right
    case bottom
    case left

    func unitOffset() -> CGPoint {
        switch self {
        case .top: CGPoint(x: 0, y: -0.5)
        case .right: CGPoint(x: 0.5, y: 0)
        case .bottom: CGPoint(x: 0, y: 0.5)
        case .left: CGPoint(x: -0.5, y: 0)
        }
    }
}

/// Smart alignment snapping for moving existing nodes or dropping new shapes from the dock.
struct LeafnoteSnapGuideResult: Equatable {
    let snappedWorldPoint: CGPoint
    let verticalGuideX: CGFloat?
    let horizontalGuideY: CGFloat?
}

enum LeafnoteSnapGuideEngine {
    static let defaultThreshold: CGFloat = 7.0

    static func snap(
        point: CGPoint,
        excluding excludedID: String?,
        against nodes: [LeafspanCanvasNode],
        threshold: CGFloat = defaultThreshold
    ) -> LeafnoteSnapGuideResult {
        var bestX = point.x
        var bestY = point.y
        var bestDX = threshold + 0.001
        var bestDY = threshold + 0.001
        var guideX: CGFloat?
        var guideY: CGFloat?

        for node in nodes where node.id != excludedID {
            let nx = CGFloat(node.x)
            let ny = CGFloat(node.y)
            let dx = abs(point.x - nx)
            if dx <= threshold && dx < bestDX {
                bestDX = dx
                bestX = nx
                guideX = nx
            }
            let dy = abs(point.y - ny)
            if dy <= threshold && dy < bestDY {
                bestDY = dy
                bestY = ny
                guideY = ny
            }
        }

        return LeafnoteSnapGuideResult(
            snappedWorldPoint: CGPoint(x: bestX, y: bestY),
            verticalGuideX: guideX,
            horizontalGuideY: guideY
        )
    }

    static func clampedNodeSize(_ proposed: CGSize) -> CGSize {
        CGSize(
            width: max(96, min(640, proposed.width)),
            height: max(44, min(420, proposed.height))
        )
    }

    /// Returns IDs of all nodes whose bounding box intersects `worldRect` (used by V-tool marquee select).
    static func nodeIDsIntersecting(
        worldRect: CGRect,
        in nodes: [LeafspanCanvasNode]
    ) -> Set<String> {
        let normalized = worldRect.standardized
        guard normalized.width > 1 || normalized.height > 1 else { return [] }
        var result: Set<String> = []
        for node in nodes {
            let nodeRect = CGRect(
                x: node.x - node.width * 0.5,
                y: node.y - node.height * 0.5,
                width: node.width,
                height: node.height
            )
            if nodeRect.intersects(normalized) {
                result.insert(node.id)
            }
        }
        return result
    }
}

/// Pure viewport math for the macOS infinite flowchart canvas.
enum LeafnoteInfiniteViewportGeometry {
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 3.0

    static func clampZoom(_ zoom: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, zoom))
    }

    static func screenPoint(
        fromWorld world: CGPoint,
        panOffset: CGSize,
        zoom: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: world.x * zoom + panOffset.width,
            y: world.y * zoom + panOffset.height
        )
    }

    static func worldPoint(
        fromScreen screen: CGPoint,
        panOffset: CGSize,
        zoom: CGFloat
    ) -> CGPoint {
        let safeZoom = max(0.05, zoom)
        return CGPoint(
            x: (screen.x - panOffset.width) / safeZoom,
            y: (screen.y - panOffset.height) / safeZoom
        )
    }

    static func panOffsetPreservingAnchor(
        _ panOffset: CGSize,
        from oldZoom: CGFloat,
        to newZoom: CGFloat,
        screenAnchor: CGPoint
    ) -> CGSize {
        let worldAnchor = worldPoint(fromScreen: screenAnchor, panOffset: panOffset, zoom: oldZoom)
        return CGSize(
            width: screenAnchor.x - worldAnchor.x * newZoom,
            height: screenAnchor.y - worldAnchor.y * newZoom
        )
    }

    static func fittingViewport(
        nodes: [LeafspanCanvasNode],
        defaultCenter: CGPoint,
        viewportSize: CGSize,
        padding: CGFloat = 96
    ) -> (zoom: CGFloat, panOffset: CGSize) {
        let vw = max(240, viewportSize.width)
        let vh = max(200, viewportSize.height)

        guard !nodes.isEmpty else {
            let zoom: CGFloat = 1.0
            return (
                zoom,
                CGSize(
                    width: vw * 0.5 - defaultCenter.x * zoom,
                    height: vh * 0.5 - defaultCenter.y * zoom
                )
            )
        }

        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for node in nodes {
            let halfW = CGFloat(node.width) * 0.5
            let halfH = CGFloat(node.height) * 0.5
            minX = min(minX, CGFloat(node.x) - halfW)
            maxX = max(maxX, CGFloat(node.x) + halfW)
            minY = min(minY, CGFloat(node.y) - halfH)
            maxY = max(maxY, CGFloat(node.y) + halfH)
        }

        let contentW = max(160, (maxX - minX) + padding * 2)
        let contentH = max(120, (maxY - minY) + padding * 2)
        let zoom = clampZoom(min(1.0, min(vw / contentW, vh / contentH)))
        let centerX = (minX + maxX) * 0.5
        let centerY = (minY + maxY) * 0.5
        return (
            zoom,
            CGSize(
                width: vw * 0.5 - centerX * zoom,
                height: vh * 0.5 - centerY * zoom
            )
        )
    }
}

/// Transparent AppKit gesture & keyboard receiver for infinite-canvas trackpad scroll-panning,
/// Cmd+scroll zooming, trackpad pinch-to-zoom, middle-mouse pan, hold-Space temporary pan,
/// and Figma-compatible single-key shortcuts without hijacking node hit-testing or text editing.
private struct LeafnoteViewportGestureCapture: NSViewRepresentable {
    let isEnabled: Bool
    let isShortcutsEnabled: Bool
    let onPan: (CGSize) -> Void
    let onZoom: (CGFloat, CGPoint) -> Void
    let onSpacePanChanged: (Bool) -> Void
    let onShortcut: (LeafnoteCanvasShortcutAction) -> Bool

    func makeNSView(context: Context) -> GestureCaptureView {
        let view = GestureCaptureView()
        view.isEnabled = isEnabled
        view.isShortcutsEnabled = isShortcutsEnabled
        view.onPan = onPan
        view.onZoom = onZoom
        view.onSpacePanChanged = onSpacePanChanged
        view.onShortcut = onShortcut
        return view
    }

    func updateNSView(_ view: GestureCaptureView, context: Context) {
        view.isEnabled = isEnabled
        view.isShortcutsEnabled = isShortcutsEnabled
        view.onPan = onPan
        view.onZoom = onZoom
        view.onSpacePanChanged = onSpacePanChanged
        view.onShortcut = onShortcut
    }

    final class GestureCaptureView: NSView {
        var isEnabled: Bool = true
        var isShortcutsEnabled: Bool = true
        var onPan: (CGSize) -> Void = { _ in }
        var onZoom: (CGFloat, CGPoint) -> Void = { _, _ in }
        var onSpacePanChanged: (Bool) -> Void = { _ in }
        var onShortcut: (LeafnoteCanvasShortcutAction) -> Bool = { _ in false }

        private var scrollMonitor: Any?
        private var magnifyMonitor: Any?
        private var middleMouseMonitor: Any?
        private var keyDownMonitor: Any?
        private var keyUpMonitor: Any?
        private var resignObserver: NSObjectProtocol?
        private var isSpaceHeld = false
        private var isMiddleDragging = false

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func isTextInputFocused(in window: NSWindow) -> Bool {
            if window.attachedSheet != nil { return true }
            guard let responder = window.firstResponder else { return false }
            if responder is NSTextView || responder is NSTextField { return true }
            let name = NSStringFromClass(type(of: responder))
            return name.contains("TextField") || name.contains("TextEditor") || name.contains("FieldEditor")
        }

        private func releaseSpaceIfNeeded() {
            guard isSpaceHeld else { return }
            isSpaceHeld = false
            onSpacePanChanged(false)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            teardownMonitors()
            guard let attachedWindow = window else { return }

            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: attachedWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.releaseSpaceIfNeeded()
                }
            }

            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isEnabled, let window = self.window, event.window === window else {
                    return event
                }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }

                if event.modifierFlags.contains(.command) {
                    let deltaY = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
                    if abs(deltaY) > 0.01 {
                        let factor = exp(deltaY * 0.004)
                        self.onZoom(factor, local)
                    }
                    return nil
                }

                let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
                let delta = CGSize(
                    width: event.scrollingDeltaX * multiplier,
                    height: event.scrollingDeltaY * multiplier
                )
                if delta != .zero {
                    self.onPan(delta)
                }
                return nil
            }

            magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, self.isEnabled, let window = self.window, event.window === window else {
                    return event
                }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }
                let factor = max(0.5, min(2.0, 1.0 + event.magnification))
                self.onZoom(factor, local)
                return nil
            }

            middleMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp]
            ) { [weak self] event in
                guard let self, self.isEnabled, let window = self.window,
                      event.window === window, event.buttonNumber == 2 else {
                    return event
                }
                let local = self.convert(event.locationInWindow, from: nil)
                switch event.type {
                case .otherMouseDown:
                    guard self.bounds.contains(local) else { return event }
                    self.isMiddleDragging = true
                    NSCursor.closedHand.set()
                    return nil
                case .otherMouseDragged:
                    guard self.isMiddleDragging else { return event }
                    self.onPan(CGSize(width: event.deltaX, height: event.deltaY))
                    return nil
                case .otherMouseUp:
                    guard self.isMiddleDragging else { return event }
                    self.isMiddleDragging = false
                    NSCursor.arrow.set()
                    return nil
                default:
                    return event
                }
            }

            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isShortcutsEnabled, let window = self.window,
                      event.window === window, !self.isTextInputFocused(in: window) else {
                    return event
                }

                // Spacebar (keyCode 49) hold -> temporary Figma Hand/Pan mode
                if event.keyCode == 49,
                   event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                    if !self.isSpaceHeld {
                        self.isSpaceHeld = true
                        self.onSpacePanChanged(true)
                    }
                    return nil
                }

                if let action = LeafnoteCanvasShortcutResolver.resolve(
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                    keyCode: event.keyCode,
                    modifiers: event.modifierFlags
                ) {
                    if self.onShortcut(action) {
                        return nil
                    }
                }
                return event
            }

            keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
                guard let self, event.keyCode == 49 else { return event }
                if self.isSpaceHeld {
                    self.releaseSpaceIfNeeded()
                    return nil
                }
                return event
            }
        }

        private func teardownMonitors() {
            releaseSpaceIfNeeded()
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            if let magnifyMonitor { NSEvent.removeMonitor(magnifyMonitor) }
            if let middleMouseMonitor { NSEvent.removeMonitor(middleMouseMonitor) }
            if let keyDownMonitor { NSEvent.removeMonitor(keyDownMonitor) }
            if let keyUpMonitor { NSEvent.removeMonitor(keyUpMonitor) }
            if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
            scrollMonitor = nil
            magnifyMonitor = nil
            middleMouseMonitor = nil
            keyDownMonitor = nil
            keyUpMonitor = nil
            resignObserver = nil
        }

        deinit {
            teardownMonitors()
        }
    }
}

/// Native macOS reader and mouse/keyboard vector whiteboard editor for `.leafnote` packages.
///
/// Shares the exact `LeafspanInkDocumentDescriptor` schema with Leafspan iPad so
/// Apple Pencil sketches and Excalidraw-style vector diagrams stay 100% synced across devices.
enum LeafspanConnectorHitTester {
    static func distanceToSegment(point: CGPoint, start: CGPoint, end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0.0001 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let projX = start.x + t * dx
        let projY = start.y + t * dy
        return hypot(point.x - projX, point.y - projY)
    }

    static func distanceToPolyline(point: CGPoint, waypoints: [CGPoint]) -> CGFloat {
        guard waypoints.count >= 2 else {
            if let only = waypoints.first {
                return hypot(point.x - only.x, point.y - only.y)
            }
            return .greatestFiniteMagnitude
        }
        var best = CGFloat.greatestFiniteMagnitude
        for idx in 0..<(waypoints.count - 1) {
            let d = distanceToSegment(point: point, start: waypoints[idx], end: waypoints[idx + 1])
            if d < best { best = d }
        }
        return best
    }

    static func closestConnectorID(
        at point: CGPoint,
        routes: [(id: String, waypoints: [CGPoint], labelPoint: CGPoint, hasLabel: Bool)],
        tolerance: CGFloat = 12
    ) -> String? {
        var bestID: String?
        var bestDistance = tolerance
        for route in routes {
            let lineDistance = distanceToPolyline(point: point, waypoints: route.waypoints)
            let labelDistance: CGFloat = route.hasLabel
                ? max(0, hypot(point.x - route.labelPoint.x, point.y - route.labelPoint.y) - 18)
                : .greatestFiniteMagnitude
            let effective = min(lineDistance, labelDistance)
            if effective <= bestDistance {
                bestDistance = effective
                bestID = route.id
            }
        }
        return bestID
    }
}

struct LeafnoteCanvasView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let url: URL
    var targetPage: Int? = nil
    var navigationSequence: UInt64 = 0
    var isActive: Bool = true
    var proUnlocked: Bool = true
    var onRequestPro: (() -> Void)? = nil

    @State private var descriptor: LeafspanInkDocumentDescriptor?
    @State private var currentPageIndex = 0
    @State private var inkImage: NSImage?
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var canvasDragBaseOffset: CGSize?
    @State private var viewportSize: CGSize = CGSize(width: 960, height: 680)
    @State private var hasFramedInitialViewport = false

    @State private var isEditingVectors = true
    /// Default to `.pan` (H — Freehand mode): drag any node to move it, drag empty space to pan canvas.
    /// Switch to `.select` (V) for marquee multi-select on empty space, `.connect` (A) for batch arrows,
    /// or hold Spacebar anytime to force canvas panning even over dense nodes.
    @State private var activeTool: LeafnoteCanvasTool = .pan
    @State private var isSpacePanning = false
    @State private var isOptionDuplicateDrag = false
    @State private var activeThemePreset: LeafspanDiagramThemePreset = .sketch
    @State private var showingMoreShapesPopover = false
    @State private var selectedNodeID: String?
    @State private var selectedNodeIDs: Set<String> = []
    @State private var marqueeStartScreen: CGPoint?
    @State private var marqueeCurrentScreen: CGPoint?
    @State private var selectedConnectorID: String?
    @State private var connectingFromNodeID: String?
    @State private var pendingConnectorStyle: LeafspanCanvasConnectorStyle = .curved

    /// Live drag-to-connect state (from a node edge handle to cursor / target node).
    @State private var dragConnectSourceID: String?
    @State private var dragConnectWorldPoint: CGPoint?
    @State private var dragConnectHoveredTargetID: String?

    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var resizePreviewSizes: [String: CGSize] = [:]
    @GestureState private var isNodeDragGestureActive = false
    @State private var draggingNodeID: String?
    @State private var hoveredNodeID: String?
    @State private var lastTappedNodeID: String?
    @State private var lastTapTimestamp: Date = .distantPast
    @State private var activeSnapGuideX: CGFloat?
    @State private var activeSnapGuideY: CGFloat?

    /// Drag-to-place from bottom creation dock / shape tray directly onto canvas.
    @GestureState private var isDockDragGestureActive = false
    @State private var dockDragShape: LeafspanCanvasNodeShape?
    @State private var dockDragTitle: String = ""
    @State private var dockDragScreenPoint: CGPoint?
    @State private var dockDragSnappedWorldPoint: CGPoint?

    @State private var inlineEditingNodeID: String?
    @State private var inlineEditingText = ""
    @FocusState private var inlineFieldFocused: Bool

    @State private var stylePopoverNodeID: String?
    @State private var connectorPopoverID: String?
    @State private var connectorPopoverAnchor: CGPoint?
    @State private var editingConnectorLabel = ""
    @State private var editingConnectorStyle: LeafspanCanvasConnectorStyle = .curved
    @State private var editingConnectorFont: LeafspanCanvasFontFamily = .handwritten

    @State private var loadError: String?
    @State private var saveError: String?
    @State private var statusBanner: String?
    @State private var undoStack: [([LeafspanCanvasNode], [LeafspanCanvasConnector])] = []
    @State private var redoStack: [([LeafspanCanvasNode], [LeafspanCanvasConnector])] = []
    /// Tail of the serial save queue; each `persist` waits for the previous write.
    @State private var persistTask: Task<Void, Never>?

    private var store: LeafspanInkPackageStore {
        LeafspanInkPackageStore(rootURL: url)
    }

    private var isInfiniteCanvas: Bool {
        descriptor?.canvasMode == .infinite
    }

    private var effectiveTool: LeafnoteCanvasTool {
        isSpacePanning ? .pan : activeTool
    }

    private var activePage: LeafspanInkPageDescriptor? {
        guard let descriptor, descriptor.pages.indices.contains(currentPageIndex) else { return nil }
        return descriptor.pages[currentPageIndex]
    }

    private var activePageID: LeafspanInkPageID {
        activePage?.id ?? LeafspanInkPageID(rawValue: "page-1")
    }

    private var canvasSize: CGSize {
        if let size = activePage?.coordinateSpace.canvasSize {
            return CGSize(width: max(320, size.width), height: max(320, size.height))
        }
        return CGSize(width: 4800, height: 3600)
    }

    private var defaultInfiniteCenter: CGPoint {
        CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
    }

    private var activeNodes: [LeafspanCanvasNode] {
        (descriptor?.nodes ?? []).filter { $0.pageID == activePageID }
    }

    private var activeConnectors: [LeafspanCanvasConnector] {
        (descriptor?.connectors ?? []).filter { $0.pageID == activePageID }
    }

    private var pageCount: Int {
        max(1, descriptor?.pages.count ?? 1)
    }

    private var modeLabel: String {
        guard let descriptor else { return language.text("Infinite Canvas") }
        if descriptor.canvasMode == .infinite {
            return language.text("Infinite Canvas")
        }
        let preset: String = switch descriptor.paperPreset {
        case .a4: "A4"
        case .a3: "A3"
        case .b5: "B5"
        case .widescreen16x9: "16:9"
        case .infinite: language.text("Infinite")
        }
        let orientation = descriptor.orientation == .landscape
            ? language.text("Landscape")
            : language.text("Portrait")
        return "\(preset) · \(orientation)"
    }

    private var canvasBackdropColor: Color {
        colorScheme == .dark
            ? Color(red: 0.118, green: 0.122, blue: 0.132)
            : Color(red: 0.980, green: 0.984, blue: 0.988)
    }

    private var pagedSurroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.105, green: 0.109, blue: 0.118)
            : Color(red: 0.945, green: 0.949, blue: 0.956)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            if let saveError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("\(language.text("Failed to save whiteboard")): \(saveError)")
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button(language.text("Dismiss")) {
                        self.saveError = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                Divider()
            }

            if let loadError {
                ContentUnavailableView(
                    language.text("Unable to Open Leafnote"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isInfiniteCanvas {
                infiniteCanvasBody
            } else {
                pagedCanvasBody
            }
        }
        .background {
            if isActive {
                keyboardShortcutBridges
            }
        }
        .task(id: url) {
            await loadPackage()
        }
        .onChange(of: navigationSequence) { _, _ in
            applyRequestedTargetPage()
        }
        .onChange(of: currentPageIndex) { _, newIdx in
            Task { await loadInkForPage(at: newIdx) }
        }
        .onChange(of: inlineFieldFocused) { _, focused in
            if !focused, inlineEditingNodeID != nil {
                commitInlineEdit()
            }
        }
        .onChange(of: isDockDragGestureActive) { _, active in
            if !active && dockDragShape != nil {
                clearDockDragState()
            }
        }
        .onChange(of: isNodeDragGestureActive) { _, active in
            if !active && (draggingNodeID != nil || !dragOffsets.isEmpty) {
                draggingNodeID = nil
                isOptionDuplicateDrag = false
                dragOffsets.removeAll()
                activeSnapGuideX = nil
                activeSnapGuideY = nil
                restoreToolCursor()
            }
        }
    }

    // MARK: - Infinite Canvas Body

    private var infiniteCanvasBody: some View {
        GeometryReader { geo in
            ZStack {
                canvasBackdropColor

                // Crisp dot grid synced to pan & zoom
                infiniteDotGrid(in: geo.size)
                    .allowsHitTesting(false)

                // Background hit target: click to clear selection, double-click to create node, drag to pan
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        guard isEditingVectors else { return }
                        commitInlineEdit()
                        let worldPt = LeafnoteInfiniteViewportGeometry.worldPoint(
                            fromScreen: location,
                            panOffset: panOffset,
                            zoom: zoomScale
                        )
                        let node = addNode(
                            shape: .rectangle,
                            title: language.text("New Step"),
                            at: worldPt
                        )
                        if let node {
                            beginInlineEdit(for: node)
                        }
                    }
                    .onTapGesture { location in
                        showingMoreShapesPopover = false
                        if isEditingVectors, let hit = hitTestConnector(at: location) {
                            openConnectorEditor(for: hit, at: location)
                            return
                        }
                        commitInlineEdit()
                        selectedNodeID = nil
                        selectedNodeIDs.removeAll()
                        selectedConnectorID = nil
                        connectingFromNodeID = nil
                        stylePopoverNodeID = nil
                        connectorPopoverID = nil
                        connectorPopoverAnchor = nil
                    }
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named("leafnote-canvas"))
                            .onChanged { val in
                                // In V (Select/Marquee) mode (unless Space is held), dragging empty space draws a multi-select box!
                                if effectiveTool == .select && isEditingVectors {
                                    if marqueeStartScreen == nil {
                                        commitInlineEdit()
                                        showingMoreShapesPopover = false
                                        marqueeStartScreen = val.startLocation
                                    }
                                    marqueeCurrentScreen = val.location
                                    if let start = marqueeStartScreen {
                                        let wStart = worldPoint(forScreen: start)
                                        let wEnd = worldPoint(forScreen: val.location)
                                        let worldRect = CGRect(
                                            x: min(wStart.x, wEnd.x),
                                            y: min(wStart.y, wEnd.y),
                                            width: abs(wEnd.x - wStart.x),
                                            height: abs(wEnd.y - wStart.y)
                                        )
                                        let hits = LeafnoteSnapGuideEngine.nodeIDsIntersecting(worldRect: worldRect, in: activeNodes)
                                        selectedNodeIDs = hits
                                        selectedNodeID = hits.count == 1 ? hits.first : nil
                                    }
                                    return
                                }
                                // In H (default Freehand), Connect, or Hold-Space mode: dragging empty space pans the canvas
                                if canvasDragBaseOffset == nil {
                                    canvasDragBaseOffset = panOffset
                                    NSCursor.closedHand.set()
                                }
                                if let base = canvasDragBaseOffset {
                                    panOffset = CGSize(
                                        width: base.width + val.translation.width,
                                        height: base.height + val.translation.height
                                    )
                                }
                            }
                            .onEnded { _ in
                                if marqueeStartScreen != nil {
                                    marqueeStartScreen = nil
                                    marqueeCurrentScreen = nil
                                    return
                                }
                                canvasDragBaseOffset = nil
                                restoreToolCursor()
                            }
                    )

                // PencilKit ink layer (positioned in world space)
                if let inkImage {
                    let topLeft = screenPoint(forWorld: .zero)
                    Image(nsImage: inkImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: canvasSize.width * zoomScale, height: canvasSize.height * zoomScale)
                        .position(
                            x: topLeft.x + (canvasSize.width * zoomScale) * 0.5,
                            y: topLeft.y + (canvasSize.height * zoomScale) * 0.5
                        )
                        .allowsHitTesting(false)
                }

                // Vector flowchart connectors + live drag-connect preview
                connectorCanvas
                    .allowsHitTesting(false)

                // Smart X/Y alignment snap guides when dragging or placing nodes
                if activeSnapGuideX != nil || activeSnapGuideY != nil {
                    snapGuidesCanvas
                        .allowsHitTesting(false)
                }

                if isEditingVectors {
                    connectorHitHandles
                }

                // Vector flowchart nodes
                ForEach(activeNodes) { node in
                    nodeLayer(for: node)
                }

                // Live ghost preview when dragging a shape directly from the dock onto the canvas
                if let dragShape = dockDragShape, let dragScreen = dockDragScreenPoint {
                    dockDragGhostPreview(shape: dragShape, title: dockDragTitle, atScreen: dragScreen)
                        .allowsHitTesting(false)
                }

                // Live marquee selection rectangle when dragging empty space in V (Select/Marquee) mode
                if let mStart = marqueeStartScreen, let mCurr = marqueeCurrentScreen {
                    let rect = CGRect(
                        x: min(mStart.x, mCurr.x),
                        y: min(mStart.y, mCurr.y),
                        width: abs(mCurr.x - mStart.x),
                        height: abs(mCurr.y - mStart.y)
                    )
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.10))
                        .overlay(
                            Rectangle()
                                .strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 1)
                        )
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                        .zIndex(45)
                }

                // Empty state guidance
                if activeNodes.isEmpty && inkImage == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.7))
                        Text(language.text("Double-click anywhere or pick a shape below to start"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(language.text("Scroll or drag empty space to pan · ⌘+Scroll or pinch to zoom"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .allowsHitTesting(false)
                }

                // Transparent AppKit scroll-pan, pinch/Cmd-scroll zoom, hold-Space pan & Figma shortcuts
                LeafnoteViewportGestureCapture(
                    isEnabled: true,
                    isShortcutsEnabled: isActive && inlineEditingNodeID == nil && connectorPopoverID == nil && stylePopoverNodeID == nil,
                    onPan: { delta in
                        panOffset = CGSize(
                            width: panOffset.width + delta.width,
                            height: panOffset.height + delta.height
                        )
                    },
                    onZoom: { factor, anchor in
                        applyZoom(zoomScale * factor, around: anchor)
                    },
                    onSpacePanChanged: { held in
                        isSpacePanning = held
                        if held {
                            NSCursor.openHand.set()
                        } else if effectiveTool == .pan {
                            NSCursor.openHand.set()
                        } else if effectiveTool == .connect {
                            NSCursor.crosshair.set()
                        } else {
                            NSCursor.arrow.set()
                        }
                    },
                    onShortcut: { action in
                        handleCanvasShortcut(action)
                    }
                )
            }
            .clipped()
            .overlay(alignment: .bottom) {
                if isEditingVectors {
                    VStack(spacing: 8) {
                        if showingMoreShapesPopover {
                            moreShapesTray
                                .opacity(dockDragShape == nil ? 1 : 0.001)
                                .allowsHitTesting(dockDragShape == nil)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        floatingCreationDock
                    }
                    .padding(.bottom, 16)
                }
            }
            .overlay(alignment: .top) {
                if connectingFromNodeID != nil || activeTool == .connect {
                    connectingBanner
                        .padding(.top, 10)
                } else if selectedNodeIDs.count > 1 {
                    multiSelectBanner
                        .padding(.top, 10)
                }
            }
            .coordinateSpace(name: "leafnote-canvas")
            .onAppear {
                viewportSize = geo.size
                if !hasFramedInitialViewport && descriptor != nil {
                    fitToContent(in: geo.size)
                    hasFramedInitialViewport = true
                }
            }
            .onChange(of: geo.size) { _, newSize in
                let oldSize = viewportSize
                viewportSize = newSize
                if !hasFramedInitialViewport && descriptor != nil {
                    fitToContent(in: newSize)
                    hasFramedInitialViewport = true
                } else if oldSize.width > 0 && oldSize.height > 0 {
                    // Preserve visual center when window resizes
                    panOffset = CGSize(
                        width: panOffset.width + (newSize.width - oldSize.width) * 0.5,
                        height: panOffset.height + (newSize.height - oldSize.height) * 0.5
                    )
                }
            }
        }
    }

    private func infiniteDotGrid(in size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let worldStep: CGFloat = zoomScale < 0.45 ? 48 : 24
            let step = max(10, worldStep * zoomScale)
            let startX = ((panOffset.width.truncatingRemainder(dividingBy: step)) + step).truncatingRemainder(dividingBy: step)
            let startY = ((panOffset.height.truncatingRemainder(dividingBy: step)) + step).truncatingRemainder(dividingBy: step)
            let dotRadius: CGFloat = zoomScale < 0.5 ? 0.85 : 1.05
            let dotColor = Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.085)

            var path = Path()
            var x = startX
            while x <= canvasSize.width {
                var y = startY
                while y <= canvasSize.height {
                    path.addEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                    y += step
                }
                x += step
            }
            context.fill(path, with: .color(dotColor))
        }
    }

    // MARK: - Paged Canvas Body (iPad compatibility)

    private var pagedCanvasBody: some View {
        ZStack(alignment: .bottom) {
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                        .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                        .onTapGesture { location in
                            if isEditingVectors, let hit = hitTestConnector(at: location) {
                                openConnectorEditor(for: hit, at: location)
                                return
                            }
                            commitInlineEdit()
                            selectedNodeID = nil
                            selectedConnectorID = nil
                            connectingFromNodeID = nil
                            stylePopoverNodeID = nil
                            connectorPopoverID = nil
                            connectorPopoverAnchor = nil
                        }

                    if let inkImage {
                        Image(nsImage: inkImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: canvasSize.width * zoomScale, height: canvasSize.height * zoomScale)
                            .allowsHitTesting(false)
                    }

                    connectorCanvas
                        .allowsHitTesting(false)

                    if activeSnapGuideX != nil || activeSnapGuideY != nil {
                        snapGuidesCanvas
                            .allowsHitTesting(false)
                    }

                    if isEditingVectors {
                        connectorHitHandles
                    }

                    ForEach(activeNodes) { node in
                        nodeLayer(for: node)
                    }
                }
                .frame(
                    width: canvasSize.width * zoomScale,
                    height: canvasSize.height * zoomScale
                )
                .coordinateSpace(name: "leafnote-canvas")
                .padding(36)
            }
            .background(pagedSurroundColor)

            if isEditingVectors {
                VStack(spacing: 8) {
                    if showingMoreShapesPopover {
                        moreShapesTray
                            .opacity(dockDragShape == nil ? 1 : 0.001)
                            .allowsHitTesting(dockDragShape == nil)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    floatingCreationDock
                }
                .padding(.bottom, 16)
            }
        }
    }

    private var snapGuidesCanvas: some View {
        Canvas { context, size in
            let guideStyle = StrokeStyle(lineWidth: 1, dash: [4, 4])
            if let wx = activeSnapGuideX {
                let sx = screenPoint(forWorld: CGPoint(x: wx, y: 0)).x
                var path = Path()
                path.move(to: CGPoint(x: sx, y: 0))
                path.addLine(to: CGPoint(x: sx, y: size.height))
                context.stroke(path, with: .color(Color.accentColor.opacity(0.6)), style: guideStyle)
            }
            if let wy = activeSnapGuideY {
                let sy = screenPoint(forWorld: CGPoint(x: 0, y: wy)).y
                var path = Path()
                path.move(to: CGPoint(x: 0, y: sy))
                path.addLine(to: CGPoint(x: size.width, y: sy))
                context.stroke(path, with: .color(Color.accentColor.opacity(0.6)), style: guideStyle)
            }
        }
    }

    @ViewBuilder
    private func dockDragGhostPreview(
        shape: LeafspanCanvasNodeShape,
        title: String,
        atScreen screenPt: CGPoint
    ) -> some View {
        let dims = LeafspanDiagramMutator.defaultDimensions(for: shape)
        let w = CGFloat(dims.width) * zoomScale
        let h = CGFloat(dims.height) * zoomScale
        let presetStyle = LeafspanDiagramMutator.style(for: activeThemePreset, shape: shape)
        let fill = LeafspanDiagramPalette.color(fromHex: presetStyle.fillHex) ?? Color.accentColor.opacity(0.14)
        let stroke = LeafspanDiagramPalette.color(fromHex: presetStyle.strokeHex) ?? Color.accentColor
        let drawCenter: CGPoint = {
            if let snappedWorld = dockDragSnappedWorldPoint {
                return screenPoint(forWorld: snappedWorld)
            }
            return screenPt
        }()

        ZStack {
            switch shape {
            case .rectangle, .sticky, .subprocess:
                RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                    .fill(fill.opacity(0.65))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                            .strokeBorder(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3]))
                    )
            case .rounded:
                Capsule()
                    .fill(fill.opacity(0.65))
                    .overlay(Capsule().strokeBorder(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .ellipse:
                Ellipse()
                    .fill(fill.opacity(0.65))
                    .overlay(Ellipse().strokeBorder(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .diamond:
                LeafspanDiamondShape()
                    .fill(fill.opacity(0.65))
                    .overlay(LeafspanDiamondShape().stroke(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .parallelogram:
                LeafspanParallelogramShape()
                    .fill(fill.opacity(0.65))
                    .overlay(LeafspanParallelogramShape().stroke(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .hexagon:
                LeafspanHexagonShape()
                    .fill(fill.opacity(0.65))
                    .overlay(LeafspanHexagonShape().stroke(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .database:
                LeafspanDatabaseShape()
                    .fill(fill.opacity(0.65))
                    .overlay(LeafspanDatabaseShape().stroke(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .document:
                LeafspanDocumentShape()
                    .fill(fill.opacity(0.65))
                    .overlay(LeafspanDocumentShape().stroke(stroke, style: StrokeStyle(lineWidth: 1.8, dash: [5, 3])))
            case .text:
                RoundedRectangle(cornerRadius: 6 * zoomScale)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
            }
            Text(title)
                .font(LeafspanSketchFont.swiftUIFont(for: presetStyle.fontFamily, size: max(10, 13 * zoomScale), bold: shape != .text))
                .foregroundStyle(Color.primary.opacity(0.8))
                .lineLimit(1)
        }
        .frame(width: w, height: h)
        .shadow(color: Color.accentColor.opacity(0.18), radius: 10, y: 4)
        .position(x: drawCenter.x, y: drawCenter.y)
        .zIndex(50)
    }

    // MARK: - Floating Creation Dock & Banners

    private var connectingBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.right.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text(
                connectingFromNodeID != nil
                    ? language.text("Click another shape to connect")
                    : language.text("Arrow Mode: drag or click two shapes to connect · Esc to exit")
            )
            .font(.caption.weight(.medium))
            Button(language.text("Done")) {
                connectingFromNodeID = nil
                selectTool(.pan)
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 0.75))
    }

    private var multiSelectBanner: some View {
        HStack(spacing: 10) {
            Text("\(selectedNodeIDs.count) \(language.text("selected"))")
                .font(.caption.weight(.semibold))
            Button {
                duplicateSelectedNodes()
            } label: {
                Label(language.text("Duplicate"), systemImage: "plus.square.on.square")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            Button(role: .destructive) {
                deleteSelectedNodes()
            } label: {
                Label(language.text("Delete"), systemImage: "trash")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            Button(language.text("Clear")) {
                selectedNodeIDs.removeAll()
                selectedNodeID = nil
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75))
    }

    private var floatingCreationDock: some View {
        HStack(spacing: 4) {
            if isInfiniteCanvas {
                dockToolButton(
                    icon: "hand.raised",
                    label: "\(language.text("Move & Pan")) (H)",
                    selected: effectiveTool == .pan
                ) {
                    selectTool(.pan)
                }
                dockToolButton(
                    icon: "cursorarrow",
                    label: "\(language.text("Box Select")) (V)",
                    selected: effectiveTool == .select
                ) {
                    selectTool(.select)
                }
                dockToolButton(
                    icon: "arrow.up.right",
                    label: "\(language.text("Connect Arrow")) (A)",
                    selected: effectiveTool == .connect
                ) {
                    selectTool(.connect)
                }
                Divider().frame(height: 18).padding(.horizontal, 3)
            }

            dockShapeButton(icon: "rectangle", label: language.text("Process Box"), shape: .rectangle, defaultTitle: language.text("Process"))
            dockShapeButton(icon: "capsule", label: language.text("Start / End"), shape: .rounded, defaultTitle: language.text("Start"))
            dockShapeButton(icon: "diamond", label: language.text("Decision"), shape: .diamond, defaultTitle: language.text("Decision?"))
            dockTextGlyphButton(label: language.text("Text Box"), defaultTitle: language.text("Note"))
            dockShapeButton(icon: "note.text", label: language.text("Sticky Note"), shape: .sticky, defaultTitle: language.text("Idea"))

            Button {
                if !isDockDragGestureActive {
                    clearDockDragState()
                }
                withAnimation(.easeOut(duration: 0.14)) {
                    showingMoreShapesPopover.toggle()
                }
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 12.5, weight: .regular))
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(showingMoreShapesPopover ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .foregroundStyle(showingMoreShapesPopover ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)
            .help(language.text("More shapes"))
            .accessibilityLabel(language.text("More shapes"))
            .accessibilityIdentifier("leafspan.canvas.dock.moreShapes")

            if activeNodes.count >= 2 {
                Divider().frame(height: 18).padding(.horizontal, 3)
                Button {
                    autoArrangeFlowchart()
                } label: {
                    Image(systemName: "rectangle.3.group")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .help(language.text("Auto-arrange flowchart nodes into clean layers"))
                .accessibilityLabel(language.text("Auto-arrange flowchart nodes into clean layers"))
                .accessibilityIdentifier("leafspan.canvas.dock.autoArrange")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func dockToolButton(
        icon: String,
        label: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                )
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("leafspan.canvas.dock.tool.\(icon)")
    }

    private func clearDockDragState() {
        dockDragShape = nil
        dockDragScreenPoint = nil
        dockDragSnappedWorldPoint = nil
        activeSnapGuideX = nil
        activeSnapGuideY = nil
    }

    private func dockShapeDragGesture(
        shape: LeafspanCanvasNodeShape,
        defaultTitle: String,
        closeTrayOnDrop: Bool = false
    ) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("leafnote-canvas"))
            .updating($isDockDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { val in
                let dist = hypot(val.translation.width, val.translation.height)
                guard dist >= 6, isInfiniteCanvas else { return }
                if dockDragShape == nil {
                    activeTool = .pan
                    commitInlineEdit()
                    dockDragShape = shape
                    dockDragTitle = defaultTitle
                }
                dockDragScreenPoint = val.location
                let rawWorld = worldPoint(forScreen: val.location)
                let snap = LeafnoteSnapGuideEngine.snap(point: rawWorld, excluding: nil, against: activeNodes)
                dockDragSnappedWorldPoint = snap.snappedWorldPoint
                activeSnapGuideX = snap.verticalGuideX
                activeSnapGuideY = snap.horizontalGuideY
            }
            .onEnded { val in
                let dist = hypot(val.translation.width, val.translation.height)
                let wasDragging = dockDragShape != nil
                let dropWorld = dockDragSnappedWorldPoint ?? worldPoint(forScreen: val.location)
                clearDockDragState()
                if closeTrayOnDrop {
                    showingMoreShapesPopover = false
                }

                activeTool = .pan
                commitInlineEdit()
                if wasDragging && isInfiniteCanvas {
                    // Drop directly at the exact cursor/snapped world coordinate; keep selected & immediately draggable.
                    if val.location.y < viewportSize.height - 56 {
                        _ = addNode(shape: shape, title: defaultTitle, at: dropWorld)
                    }
                } else if dist < 6 {
                    // Single click on dock icon places at viewport center without locking dragging.
                    _ = addNodeAtViewportCenter(shape: shape, title: defaultTitle)
                }
            }
    }

    private func dockShapeButton(
        icon: String,
        label: String,
        shape: LeafspanCanvasNodeShape,
        defaultTitle: String
    ) -> some View {
        LeafspanHoverContainer { hovered in
            Image(systemName: icon)
                .font(.system(
                    size: LeafspanRawTokens.HorizontalRhythm.opticalSymbolSize(for: icon, base: 13),
                    weight: .regular
                ))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(hovered ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07) : Color.clear)
                )
                .foregroundStyle(.primary)
                .contentShape(Circle())
        }
        .gesture(dockShapeDragGesture(shape: shape, defaultTitle: defaultTitle))
        .help("\(label) · \(language.text("Click or drag onto canvas"))")
    }

    private func dockTextGlyphButton(label: String, defaultTitle: String) -> some View {
        LeafspanHoverContainer { hovered in
            Text("T")
                .font(.system(size: 13.5, weight: .semibold, design: .serif))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(hovered ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07) : Color.clear)
                )
                .foregroundStyle(.primary)
                .contentShape(Circle())
        }
        .gesture(dockShapeDragGesture(shape: .text, defaultTitle: defaultTitle))
        .help("\(label) · \(language.text("Click or drag onto canvas"))")
    }

    private var moreShapesTray: some View {
        let items: [(LeafspanCanvasNodeShape, String, String, String)] = [
            (.rectangle, "rectangle", language.text("Process Box"), language.text("Process")),
            (.rounded, "capsule", language.text("Start / End"), language.text("Start")),
            (.diamond, "diamond", language.text("Decision"), language.text("Decision?")),
            (.parallelogram, "trapezoid.and.line.horizontal", language.text("Input / Output"), language.text("Data")),
            (.database, "cylinder", language.text("Database"), language.text("Database")),
            (.document, "doc.text", language.text("Document"), language.text("Document")),
            (.subprocess, "rectangle.split.3x1", language.text("Subprocess"), language.text("Subprocess")),
            (.hexagon, "hexagon", language.text("Preparation"), language.text("Prepare")),
            (.ellipse, "oval", language.text("Ellipse"), language.text("Concept")),
            (.sticky, "note.text", language.text("Sticky Note"), language.text("Idea")),
            (.text, "character.textbox", language.text("Text Box"), language.text("Note")),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(language.text("Flowchart Shapes"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(language.text("Click or drag onto canvas"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: [GridItem(.fixed(88)), GridItem(.fixed(88)), GridItem(.fixed(88)), GridItem(.fixed(88))], spacing: 6) {
                ForEach(items, id: \.0) { item in
                    LeafspanHoverContainer { hovered in
                        VStack(spacing: 5) {
                            if item.0 == .text {
                                Text("T")
                                    .font(.system(size: 14.5, weight: .semibold, design: .serif))
                                    .frame(height: 18)
                            } else {
                                Image(systemName: item.1)
                                    .font(.system(size: 13.5, weight: .regular))
                                    .frame(height: 18)
                            }
                            Text(item.2)
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(hovered ? (colorScheme == .dark ? 0.14 : 0.08) : (colorScheme == .dark ? 0.06 : 0.035)))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .gesture(dockShapeDragGesture(shape: item.0, defaultTitle: item.3, closeTrayOnDrop: true))
                }
            }
        }
        .padding(12)
        .frame(width: 392)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
    }

    private func themePresetLabel(_ preset: LeafspanDiagramThemePreset) -> String {
        switch preset {
        case .sketch: language.text("Sketch")
        case .modern: language.text("Modern")
        case .blueprint: language.text("Blueprint")
        case .colorful: language.text("Colorful")
        }
    }

    // MARK: - Top Bar (Canonical 38pt Horizontal Alignment System)

    private var topBar: some View {
        LeafspanSecondaryToolbarBar {
            // Group 1: Canvas mode & Whole-diagram style preset
            HStack(alignment: .center, spacing: LeafspanRawTokens.HorizontalRhythm.itemSpacing) {
                Menu {
                    Button {
                        switchCanvasMode(to: .infinite)
                    } label: {
                        Label(
                            language.text("Infinite Canvas"),
                            systemImage: isInfiniteCanvas ? "checkmark" : "infinity"
                        )
                    }
                    Button {
                        switchCanvasMode(to: .paged)
                    } label: {
                        Label(
                            language.text("Paged Sheet (16:9)"),
                            systemImage: !isInfiniteCanvas ? "checkmark" : "doc"
                        )
                    }
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(
                            title: modeLabel,
                            systemImage: isInfiniteCanvas ? "infinity" : "doc",
                            showsChevron: true,
                            hovered: hovered
                        )
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(language.text("Switch canvas mode"))

                Menu {
                    ForEach(LeafspanDiagramThemePreset.allCases, id: \.self) { preset in
                        Button {
                            applyWholeDiagramThemePreset(preset)
                        } label: {
                            Label(
                                themePresetLabel(preset),
                                systemImage: activeThemePreset == preset ? "checkmark" : "paintpalette"
                            )
                        }
                    }
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(
                            title: themePresetLabel(activeThemePreset),
                            systemImage: "paintpalette",
                            showsChevron: true,
                            hovered: hovered
                        )
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(language.text("Switch whole diagram style"))

                Menu {
                    ForEach(LeafspanCanvasConnectorStyle.allCases, id: \.self) { style in
                        Button {
                            applyGlobalConnectorStyle(style)
                        } label: {
                            Label(
                                connectorStyleLabel(style),
                                systemImage: pendingConnectorStyle == style ? "checkmark" : "arrow.up.right"
                            )
                        }
                    }
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(
                            title: connectorStyleLabel(pendingConnectorStyle),
                            systemImage: "arrow.up.right",
                            showsChevron: true,
                            hovered: hovered
                        )
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(language.text("Switch global connector line style"))
            }

            if !isInfiniteCanvas && (pageCount > 1 || isEditingVectors) {
                LeafspanToolbarGroupDivider()
                HStack(alignment: .center, spacing: 2) {
                    if pageCount > 1 {
                        Button { currentPageIndex = max(0, currentPageIndex - 1) } label: {
                            LeafspanHoverContainer { hovered in
                                LeafspanToolbarPillLabel(title: nil, systemImage: "chevron.left", hovered: hovered)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(currentPageIndex <= 0)
                        .opacity(LeafspanSemanticTokens.enabledOpacity(currentPageIndex > 0))

                        Text("\(currentPageIndex + 1) / \(pageCount)")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 38)

                        Button { currentPageIndex = min(pageCount - 1, currentPageIndex + 1) } label: {
                            LeafspanHoverContainer { hovered in
                                LeafspanToolbarPillLabel(title: nil, systemImage: "chevron.right", hovered: hovered)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(currentPageIndex + 1 >= pageCount)
                        .opacity(LeafspanSemanticTokens.enabledOpacity(currentPageIndex + 1 < pageCount))
                    }

                    if isEditingVectors {
                        Menu {
                            Button(language.text("Add Page")) {
                                Task { await addNewPage() }
                            }
                            Button(language.text("Duplicate Current Page")) {
                                Task { await duplicateCurrentPage() }
                            }
                            if pageCount > 1 {
                                Divider()
                                Button(language.text("Delete Current Page"), role: .destructive) {
                                    Task { await deleteCurrentPage() }
                                }
                            }
                        } label: {
                            LeafspanHoverContainer { hovered in
                                LeafspanToolbarPillLabel(title: nil, systemImage: "doc.badge.plus", showsChevron: true, hovered: hovered)
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(language.text("Manage whiteboard pages"))
                    }
                }
            }

            if isEditingVectors {
                LeafspanToolbarGroupDivider()
                HStack(alignment: .center, spacing: 2) {
                    Button {
                        performUndo()
                    } label: {
                        LeafspanHoverContainer { hovered in
                            LeafspanToolbarPillLabel(title: nil, systemImage: "arrow.uturn.backward", hovered: hovered)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(undoStack.isEmpty)
                    .opacity(LeafspanSemanticTokens.enabledOpacity(!undoStack.isEmpty))
                    .modifier(LeafnoteConditionalShortcut(enabled: isActive, key: "z", modifiers: .command))
                    .help(language.text("Undo shape edit (⌘Z)"))

                    Button {
                        performRedo()
                    } label: {
                        LeafspanHoverContainer { hovered in
                            LeafspanToolbarPillLabel(title: nil, systemImage: "arrow.uturn.forward", hovered: hovered)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(redoStack.isEmpty)
                    .opacity(LeafspanSemanticTokens.enabledOpacity(!redoStack.isEmpty))
                    .modifier(LeafnoteConditionalShortcut(enabled: isActive, key: "z", modifiers: [.command, .shift]))
                    .help(language.text("Redo shape edit (⇧⌘Z)"))
                }
            }

            LeafspanToolbarGroupDivider()

            // Group 2: Share / Embed / Export
            HStack(alignment: .center, spacing: LeafspanRawTokens.HorizontalRhythm.itemSpacing) {
                if !activeNodes.isEmpty {
                    Button {
                        copyAsMermaid()
                    } label: {
                        LeafspanHoverContainer { hovered in
                            LeafspanToolbarPillLabel(
                                title: "Mermaid",
                                systemImage: "chevron.left.forwardslash.chevron.right",
                                hovered: hovered
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .help(language.text("Copy flowchart as Mermaid Markdown"))
                }

                Button {
                    let embed = "![[\(url.lastPathComponent)]]"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(embed, forType: .string)
                    flashStatus("\(language.text("Copied")) ![[\(url.lastPathComponent)]]")
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(
                            title: language.text("Embed"),
                            systemImage: "link",
                            hovered: hovered
                        )
                    }
                }
                .buttonStyle(.plain)
                .help(language.text("Copy Markdown embed link (![[...leafnote]])"))

                Menu {
                    Button(language.text("Export PNG…")) {
                        if proUnlocked {
                            Task { await exportPNG() }
                        } else {
                            onRequestPro?()
                        }
                    }
                    Button(language.text("Export PDF…")) {
                        if proUnlocked {
                            Task { await exportPDF() }
                        } else {
                            onRequestPro?()
                        }
                    }
                } label: {
                    LeafspanHoverContainer { hovered in
                        HStack(spacing: 4) {
                            LeafspanToolbarPillLabel(
                                title: language.text("Export"),
                                systemImage: "square.and.arrow.up",
                                showsChevron: true,
                                hovered: hovered
                            )
                            if !proUnlocked {
                                LeafspanProBadge(compact: true)
                            }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(language.text("Export whiteboard as PNG or PDF"))
            }

            Spacer(minLength: 8)

            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    .transition(.opacity)
            }

            // Group 3: Read / Edit mode toggle + Zoom controls (all locked to 26pt height)
            HStack(alignment: .center, spacing: 2) {
                modeToggleSegment(title: language.text("Read"), active: !isEditingVectors) {
                    isEditingVectors = false
                }
                modeToggleSegment(title: language.text("Edit"), active: isEditingVectors) {
                    isEditingVectors = true
                }
            }
            .padding(2)
            .frame(height: LeafspanRawTokens.HorizontalRhythm.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.compactControl, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
            )

            LeafspanToolbarGroupDivider()

            HStack(alignment: .center, spacing: 2) {
                Button {
                    stepZoom(by: -0.15)
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(title: nil, systemImage: "minus.magnifyingglass", hovered: hovered)
                    }
                }
                .buttonStyle(.plain)
                .help(language.text("Zoom Out"))

                Button {
                    resetZoomTo100()
                } label: {
                    LeafspanHoverContainer { hovered in
                        Text("\(Int(round(zoomScale * 100)))%")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(hovered ? .primary : .secondary)
                            .frame(width: 42, height: LeafspanRawTokens.HorizontalRhythm.controlHeight)
                            .background(
                                LeafspanSemanticTokens.controlFill(active: false, hovered: hovered, for: colorScheme),
                                in: RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.smallControl, style: .continuous)
                            )
                    }
                }
                .buttonStyle(.plain)
                .modifier(LeafnoteConditionalShortcut(enabled: isActive, key: "0", modifiers: .command))
                .help(language.text("Reset zoom to 100% (⌘0)"))

                Button {
                    stepZoom(by: 0.15)
                } label: {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(title: nil, systemImage: "plus.magnifyingglass", hovered: hovered)
                    }
                }
                .buttonStyle(.plain)
                .help(language.text("Zoom In"))

                if isInfiniteCanvas {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            fitToContent(in: viewportSize)
                        }
                    } label: {
                        LeafspanHoverContainer { hovered in
                            LeafspanToolbarPillLabel(title: nil, systemImage: "arrow.up.left.and.arrow.down.right", hovered: hovered)
                        }
                    }
                    .buttonStyle(.plain)
                    .modifier(LeafnoteConditionalShortcut(enabled: isActive, key: "1", modifiers: .command))
                    .help(language.text("Fit all shapes to canvas (⌘1)"))
                }
            }
        }
    }

    private func modeToggleSegment(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 9)
                .frame(height: LeafspanRawTokens.HorizontalRhythm.controlHeight - 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? LeafspanSemanticTokens.modeSelectionFill(for: colorScheme) : .clear)
                )
                .shadow(
                    color: active ? LeafspanSemanticTokens.modeSelectionShadow(for: colorScheme) : .clear,
                    radius: 1.5,
                    y: 0.5
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Hidden Keyboard Shortcuts

    private var keyboardShortcutBridges: some View {
        Group {
            if inlineEditingNodeID == nil && connectorPopoverID == nil && stylePopoverNodeID == nil {
                Button("") {
                    guard isActive, isEditingVectors, inlineEditingNodeID == nil else { return }
                    if selectedNodeIDs.count > 1 {
                        deleteSelectedNodes()
                    } else if let nodeID = selectedNodeID {
                        deleteNode(nodeID)
                    } else if let connID = selectedConnectorID {
                        deleteConnector(connID)
                        selectedConnectorID = nil
                    }
                }
                .keyboardShortcut(.delete, modifiers: [])

                Button("") {
                    guard isActive, isEditingVectors, inlineEditingNodeID == nil else { return }
                    if selectedNodeIDs.count > 1 {
                        duplicateSelectedNodes()
                    } else if let nodeID = selectedNodeID,
                              let node = activeNodes.first(where: { $0.id == nodeID }) {
                        duplicateNode(node)
                    }
                }
                .keyboardShortcut("d", modifiers: .command)

                Button("") {
                    guard isActive, isEditingVectors, inlineEditingNodeID == nil,
                          let nodeID = selectedNodeID,
                          let node = activeNodes.first(where: { $0.id == nodeID }) else { return }
                    let created = addConnectedStep(from: node)
                    if let created {
                        beginInlineEdit(for: created)
                    }
                }
                .keyboardShortcut(.tab, modifiers: [])

                Button("") { stepZoom(by: 0.15) }
                    .keyboardShortcut("=", modifiers: .command)

                Button("") { stepZoom(by: -0.15) }
                    .keyboardShortcut("-", modifiers: .command)
            }

            Button("") {
                guard isActive else { return }
                if inlineEditingNodeID != nil {
                    inlineEditingNodeID = nil
                    inlineFieldFocused = false
                } else if connectingFromNodeID != nil {
                    connectingFromNodeID = nil
                    if activeTool == .connect { selectTool(.pan) }
                } else if activeTool != .pan {
                    selectTool(.pan)
                } else {
                    selectedNodeID = nil
                    selectedNodeIDs.removeAll()
                    selectedConnectorID = nil
                    stylePopoverNodeID = nil
                    connectorPopoverID = nil
                    showingMoreShapesPopover = false
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .labelsHidden()
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Connectors

    private func routedConnectorScreenGeometry(
        for conn: LeafspanCanvasConnector,
        nodesByID: [String: LeafspanCanvasNode],
        allNodes: [LeafspanCanvasNode]
    ) -> LeafspanDiagramLayoutEngine.RoutedConnector? {
        guard let from = nodesByID[conn.fromNodeID],
              let to = nodesByID[conn.toNodeID] else { return nil }
        let c1 = nodeScreenCenter(from)
        let c2 = nodeScreenCenter(to)
        let size1 = nodeEffectiveSize(from)
        let size2 = nodeEffectiveSize(to)
        let s1 = CGSize(width: size1.width * zoomScale, height: size1.height * zoomScale)
        let s2 = CGSize(width: size2.width * zoomScale, height: size2.height * zoomScale)
        let obstacles: [CGRect] = allNodes.compactMap { other in
            guard other.id != from.id && other.id != to.id else { return nil }
            let oc = nodeScreenCenter(other)
            let os = nodeEffectiveSize(other)
            let ow = os.width * zoomScale
            let oh = os.height * zoomScale
            return CGRect(x: oc.x - ow * 0.5, y: oc.y - oh * 0.5, width: ow, height: oh)
        }
        return LeafspanDiagramLayoutEngine.routeConnector(
            fromCenter: c1,
            fromSize: s1,
            fromShape: from.shape,
            toCenter: c2,
            toSize: s2,
            toShape: to.shape,
            obstacleRects: obstacles,
            style: conn.style,
            clearance: max(10, 14 * zoomScale)
        )
    }

    private var connectorCanvas: some View {
        Canvas { context, _ in
            let nodes = activeNodes
            let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            for conn in activeConnectors {
                guard let route = routedConnectorScreenGeometry(
                    for: conn,
                    nodesByID: nodesByID,
                    allNodes: nodes
                ) else { continue }
                let sketch = LeafspanSketchGeometry.routedConnectorSketch(
                    waypoints: route.waypoints,
                    style: conn.style,
                    seed: conn.id,
                    roughness: max(0.7, min(1.3, zoomScale)),
                    arrowLength: max(8, 10 * zoomScale)
                )

                let isSelected = selectedConnectorID == conn.id
                let lineWidth: CGFloat = isSelected ? 2.6 : 2.0
                let style: StrokeStyle = conn.style == .dashed
                    ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [7, 5])
                    : StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                context.stroke(
                    Path(sketch.curve.cgPath()),
                    with: .color(isSelected ? Color.accentColor : Color.accentColor.opacity(0.85)),
                    style: style
                )
                context.stroke(
                    Path(sketch.arrowhead.cgPath()),
                    with: .color(.accentColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
                if let label = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    let mid = route.labelPoint
                    let resolved = context.resolve(
                        Text(label)
                            .font(LeafspanSketchFont.swiftUIFont(for: conn.effectiveFontFamily, size: max(10, 12 * zoomScale), bold: false))
                            .foregroundStyle(Color.primary)
                    )
                    let textSize = resolved.measure(in: CGSize(width: 180, height: 40))
                    let pillRect = CGRect(x: mid.x - textSize.width / 2 - 7, y: mid.y - textSize.height / 2 - 3, width: textSize.width + 14, height: textSize.height + 6)
                    let pillPath = Path(roundedRect: pillRect, cornerRadius: pillRect.height / 2)
                    context.fill(pillPath, with: .color(Color(nsColor: .windowBackgroundColor)))
                    context.stroke(pillPath, with: .color(Color.primary.opacity(0.18)), lineWidth: 0.8)
                    context.draw(resolved, at: mid, anchor: .center)
                }
            }

            // Live drag-to-connect preview arrow
            if let sourceID = dragConnectSourceID,
               let source = nodesByID[sourceID],
               let dragWorld = dragConnectWorldPoint {
                let c1 = nodeScreenCenter(source)
                let s1 = CGSize(width: source.width * zoomScale, height: source.height * zoomScale)
                let targetScreen: CGPoint
                if let hoveredID = dragConnectHoveredTargetID,
                   let targetNode = nodesByID[hoveredID] {
                    let c2 = nodeScreenCenter(targetNode)
                    let s2 = CGSize(width: targetNode.width * zoomScale, height: targetNode.height * zoomScale)
                    targetScreen = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: targetNode.shape, toward: c1)
                } else {
                    targetScreen = screenPoint(forWorld: dragWorld)
                }
                let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: source.shape, toward: targetScreen)
                let sketch = LeafspanSketchGeometry.connectorSketch(
                    from: start,
                    to: targetScreen,
                    style: .curved,
                    seed: "drag-preview",
                    roughness: 0.6,
                    arrowLength: max(8, 10 * zoomScale)
                )
                context.stroke(
                    Path(sketch.curve.cgPath()),
                    with: .color(Color.accentColor.opacity(0.9)),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4])
                )
                context.stroke(
                    Path(sketch.arrowhead.cgPath()),
                    with: .color(Color.accentColor),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    private func openConnectorEditor(for conn: LeafspanCanvasConnector, at anchor: CGPoint) {
        commitInlineEdit()
        selectedNodeID = nil
        selectedNodeIDs.removeAll()
        stylePopoverNodeID = nil
        selectedConnectorID = conn.id
        editingConnectorLabel = conn.label ?? ""
        editingConnectorStyle = conn.style
        editingConnectorFont = conn.effectiveFontFamily
        connectorPopoverAnchor = anchor
        connectorPopoverID = conn.id
    }

    private func hitTestConnector(at screenPoint: CGPoint) -> LeafspanCanvasConnector? {
        let nodes = activeNodes
        let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let routes: [(id: String, waypoints: [CGPoint], labelPoint: CGPoint, hasLabel: Bool)] = activeConnectors.compactMap { conn in
            guard let route = routedConnectorScreenGeometry(
                for: conn,
                nodesByID: nodesByID,
                allNodes: nodes
            ) else { return nil }
            let hasLabel = !(conn.label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            return (id: conn.id, waypoints: route.waypoints, labelPoint: route.labelPoint, hasLabel: hasLabel)
        }
        guard let hitID = LeafspanConnectorHitTester.closestConnectorID(at: screenPoint, routes: routes, tolerance: 12) else {
            return nil
        }
        return activeConnectors.first(where: { $0.id == hitID })
    }

    private var connectorHitHandles: some View {
        let nodes = activeNodes
        let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        return ZStack(alignment: .topLeading) {
            ForEach(activeConnectors) { conn in
                if let route = routedConnectorScreenGeometry(
                    for: conn,
                    nodesByID: nodesByID,
                    allNodes: nodes
                ) {
                    let mid = route.labelPoint
                    let isSelected = selectedConnectorID == conn.id
                    let popoverAnchor = (connectorPopoverID == conn.id ? connectorPopoverAnchor : nil) ?? mid
                    Button {
                        openConnectorEditor(for: conn, at: mid)
                    } label: {
                        Circle()
                            .fill(isSelected ? Color.accentColor : Color.accentColor.opacity(0.18))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(language.text("Edit, reverse, or delete connector"))
                    .accessibilityLabel(language.text("Edit, reverse, or delete connector"))
                    .accessibilityIdentifier("leafspan.canvas.connector.edit.\(conn.id)")
                    .position(x: mid.x, y: mid.y)

                    // Attach popover BEFORE .position so NSPopover anchors to the 20x20
                    // click point rather than the full-canvas .position wrapper bounds.
                    Color.clear
                        .frame(width: 20, height: 20)
                        .allowsHitTesting(false)
                        .popover(
                            isPresented: Binding(
                                get: { connectorPopoverID == conn.id },
                                set: {
                                    if !$0 && connectorPopoverID == conn.id {
                                        connectorPopoverID = nil
                                        connectorPopoverAnchor = nil
                                    }
                                }
                            ),
                            attachmentAnchor: .rect(.bounds),
                            arrowEdge: .top
                        ) {
                            connectorEditorPopover(for: conn)
                        }
                        .position(x: popoverAnchor.x, y: popoverAnchor.y)
                }
            }
        }
    }

    private func connectorEditorPopover(for conn: LeafspanCanvasConnector) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text("Edit Connector"))
                .font(.subheadline.weight(.semibold))

            TextField(language.text("Label (optional)"), text: $editingConnectorLabel)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit {
                    updateConnector(
                        conn.id,
                        label: editingConnectorLabel,
                        style: editingConnectorStyle,
                        fontFamily: editingConnectorFont
                    )
                    connectorPopoverID = nil
                }

            HStack(spacing: 6) {
                Text(language.text("Style"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                ForEach(LeafspanCanvasConnectorStyle.allCases, id: \.self) { style in
                    let selected = editingConnectorStyle == style
                    Button {
                        editingConnectorStyle = style
                        updateConnector(conn.id, label: editingConnectorLabel, style: style, fontFamily: editingConnectorFont)
                    } label: {
                        Text(connectorStyleLabel(style))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Text(language.text("Font"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                ForEach(LeafspanCanvasFontFamily.allCases, id: \.self) { font in
                    let selected = editingConnectorFont == font
                    Button {
                        editingConnectorFont = font
                        updateConnector(conn.id, label: editingConnectorLabel, style: editingConnectorStyle, fontFamily: font)
                    } label: {
                        Text(fontFamilyLabel(font))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                Button(language.text("Reverse")) {
                    reverseConnector(conn.id)
                }
                Button(language.text("Delete"), role: .destructive) {
                    deleteConnector(conn.id)
                    connectorPopoverID = nil
                    selectedConnectorID = nil
                }
                Spacer()
                Button(language.text("Done")) {
                    updateConnector(
                        conn.id,
                        label: editingConnectorLabel,
                        style: editingConnectorStyle,
                        fontFamily: editingConnectorFont
                    )
                    connectorPopoverID = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
    }

    // MARK: - Nodes & Handles

    private func shapeLabel(_ shape: LeafspanCanvasNodeShape) -> String {
        switch shape {
        case .rectangle: language.text("Process")
        case .rounded: language.text("Start / End")
        case .diamond: language.text("Decision")
        case .ellipse: language.text("Ellipse")
        case .parallelogram: language.text("Input / Output")
        case .database: language.text("Database")
        case .document: language.text("Document")
        case .subprocess: language.text("Subprocess")
        case .hexagon: language.text("Preparation")
        case .sticky: language.text("Sticky")
        case .text: language.text("Text")
        }
    }

    private func connectorStyleLabel(_ style: LeafspanCanvasConnectorStyle) -> String {
        switch style {
        case .curved: language.text("Curved")
        case .elbow: language.text("Elbow")
        case .straight: language.text("Straight")
        case .dashed: language.text("Dashed")
        }
    }

    private func fillStyleLabel(_ style: LeafspanCanvasFillStyle) -> String {
        switch style {
        case .hachure: language.text("Hachure")
        case .crossHatch: language.text("Cross-Hatch")
        case .solid: language.text("Solid")
        }
    }

    private func fontFamilyLabel(_ font: LeafspanCanvasFontFamily) -> String {
        switch font {
        case .handwritten: language.text("Handwritten")
        case .sans: language.text("Sans")
        case .code: language.text("Code")
        }
    }

    private func nodeEffectiveSize(_ node: LeafspanCanvasNode) -> CGSize {
        if let preview = resizePreviewSizes[node.id] {
            return preview
        }
        return CGSize(width: node.width, height: node.height)
    }

    private func nodeLayer(for node: LeafspanCanvasNode) -> some View {
        let isInMultiSelection = selectedNodeIDs.contains(node.id)
        let isSelected = (selectedNodeID == node.id || isInMultiSelection) && isEditingVectors
        let isSingleSelected = selectedNodeID == node.id && selectedNodeIDs.count <= 1 && isEditingVectors
        let isHovered = hoveredNodeID == node.id && isEditingVectors
        let isDragging = draggingNodeID == node.id || (draggingNodeID != nil && dragOffsets[node.id] != nil)
        let isSource = connectingFromNodeID == node.id && isEditingVectors
        let isDropTarget = dragConnectHoveredTargetID == node.id
        let isInlineEditing = inlineEditingNodeID == node.id && isEditingVectors
        let pos = nodeScreenCenter(node)
        let logicalSize = nodeEffectiveSize(node)
        let w = logicalSize.width * zoomScale
        let h = logicalSize.height * zoomScale
        let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
        let border: Color = isDropTarget
            ? .green
            : (isSource ? .orange : (isSelected ? .accentColor : (isHovered ? Color.accentColor.opacity(0.65) : (stroke ?? Color.primary.opacity(0.24)))))
        let fillStyle = node.effectiveFillStyle
        let roughness = CGFloat(node.effectiveRoughness)

        return ZStack {
            let lw: CGFloat = (isSelected || isDropTarget) ? 2.1 : 1.45
            if node.shape == .text {
                RoundedRectangle(cornerRadius: 6 * zoomScale)
                    .fill(fill?.opacity(0.55) ?? .clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6 * zoomScale)
                            .strokeBorder(
                                isSelected ? Color.accentColor : (isDropTarget ? Color.green : .clear),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
            } else {
                let washFill = fill ?? (node.shape == .sticky ? Color.yellow.opacity(0.24) : (node.shape == .rounded ? Color.accentColor.opacity(0.10) : Color(nsColor: .windowBackgroundColor)))
                Group {
                    switch node.shape {
                    case .rectangle, .sticky, .subprocess:
                        RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .rounded:
                        Capsule()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .ellipse:
                        Ellipse()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .diamond:
                        LeafspanDiamondShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .parallelogram:
                        LeafspanParallelogramShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .hexagon:
                        LeafspanHexagonShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .database:
                        LeafspanDatabaseShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .document:
                        LeafspanDocumentShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .text:
                        Color.clear
                    }
                }
                if fillStyle == .hachure || fillStyle == .crossHatch {
                    let hachure = LeafspanSketchHachureShape(
                        shape: node.shape,
                        seed: node.id,
                        crossHatch: fillStyle == .crossHatch,
                        roughness: roughness
                    )
                    .stroke(
                        (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
                        style: StrokeStyle(lineWidth: max(1.0, 1.3 * zoomScale), lineCap: .round)
                    )
                    if node.shape == .database {
                        hachure.clipShape(LeafspanDatabaseShape())
                    } else if node.shape == .document {
                        hachure.clipShape(LeafspanDocumentShape())
                    } else {
                        hachure
                    }
                }
                let outlineStroke = node.shape == .sticky && stroke == nil && !isSelected && !isSource && !isDropTarget
                    ? Color.orange.opacity(0.55)
                    : border
                if node.shape == .database {
                    let ry = min(11 * zoomScale, h * 0.16)
                    // Subtle top cylinder cap highlight
                    Ellipse()
                        .fill(washFill.opacity(fillStyle == .solid ? 0.92 : 0.6))
                        .frame(width: max(4, w - 1), height: max(4, ry * 2.1))
                        .position(x: w * 0.5, y: ry)
                        .allowsHitTesting(false)
                    LeafspanDatabaseShape()
                        .stroke(outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                        .allowsHitTesting(false)
                    if roughness > 0.05 {
                        LeafspanDatabaseShape()
                            .stroke(outlineStroke.opacity(0.55), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
                            .offset(x: 0.7, y: 0.5)
                            .allowsHitTesting(false)
                    }
                    // Cylinder top rim curve
                    Path { p in
                        p.move(to: CGPoint(x: 0.5, y: ry))
                        p.addCurve(
                            to: CGPoint(x: max(1, w - 0.5), y: ry),
                            control1: CGPoint(x: 0.5, y: ry * 2.15),
                            control2: CGPoint(x: max(1, w - 0.5), y: ry * 2.15)
                        )
                    }
                    .stroke(outlineStroke.opacity(0.8), style: StrokeStyle(lineWidth: max(1.0, lw * 0.85), lineCap: .round))
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
                } else if node.shape == .document {
                    LeafspanDocumentShape()
                        .stroke(outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                        .allowsHitTesting(false)
                    if roughness > 0.05 {
                        LeafspanDocumentShape()
                            .stroke(outlineStroke.opacity(0.55), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
                            .offset(x: 0.7, y: 0.5)
                            .allowsHitTesting(false)
                    }
                } else if roughness <= 0.05 {
                    Group {
                        switch node.shape {
                        case .rectangle, .sticky, .subprocess:
                            RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                                .stroke(outlineStroke, lineWidth: lw)
                        case .rounded:
                            Capsule().stroke(outlineStroke, lineWidth: lw)
                        case .ellipse:
                            Ellipse().stroke(outlineStroke, lineWidth: lw)
                        case .diamond:
                            LeafspanDiamondShape().stroke(outlineStroke, lineWidth: lw)
                        case .parallelogram:
                            LeafspanParallelogramShape().stroke(outlineStroke, lineWidth: lw)
                        case .hexagon:
                            LeafspanHexagonShape().stroke(outlineStroke, lineWidth: lw)
                        default:
                            EmptyView()
                        }
                    }
                } else {
                    LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                        .stroke(outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                    LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                        .stroke(outlineStroke.opacity(0.6), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
                }
                if node.shape == .subprocess {
                    HStack {
                        Rectangle().fill(outlineStroke.opacity(0.75)).frame(width: max(1.1, lw * 0.8))
                        Spacer()
                        Rectangle().fill(outlineStroke.opacity(0.75)).frame(width: max(1.1, lw * 0.8))
                    }
                    .padding(.horizontal, max(10, 12 * zoomScale))
                    .padding(.vertical, 1)
                }
            }

            if isInlineEditing {
                TextField("", text: $inlineEditingText)
                    .textFieldStyle(.plain)
                    .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: max(11, 14 * zoomScale), bold: node.shape != .text))
                    .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                    .focused($inlineFieldFocused)
                    .onSubmit {
                        commitInlineEdit()
                    }
                    .padding(.horizontal, (node.shape == .diamond ? 20 : 10) * zoomScale)
                    .padding(.vertical, 6 * zoomScale)
            } else {
                Text(node.title)
                    .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: max(10, 14 * zoomScale), bold: node.shape != .text))
                    .foregroundStyle(fillStyle == .solid && fill != nil ? Color(red: 0.14, green: 0.16, blue: 0.20) : Color.primary)
                    .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                    .lineLimit(nil)
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, (node.shape == .diamond ? 22 : 12) * zoomScale)
                    .padding(.vertical, 8 * zoomScale)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .shadow(
            color: isDragging ? Color.black.opacity(0.16) : (isHovered ? Color.black.opacity(0.06) : .clear),
            radius: isDragging ? 12 : 4,
            y: isDragging ? 5 : 2
        )
        .onHover { hovering in
            if hovering {
                hoveredNodeID = node.id
                if isEditingVectors && !isInlineEditing && draggingNodeID == nil {
                    if isSpacePanning {
                        NSCursor.openHand.set()
                    } else if effectiveTool == .connect {
                        NSCursor.crosshair.set()
                    } else {
                        NSCursor.openHand.set()
                    }
                }
            } else {
                if hoveredNodeID == node.id {
                    hoveredNodeID = nil
                    if draggingNodeID == nil {
                        restoreToolCursor()
                    }
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("leafnote-canvas"))
                .updating($isNodeDragGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    guard isEditingVectors, !isInlineEditing else { return }
                    let dist = hypot(val.translation.width, val.translation.height)
                    // Only Hold-Space forces canvas pan over nodes; H (Move & Pan) and V (Box Select) BOTH drag nodes!
                    if isInfiniteCanvas && isSpacePanning {
                        guard dist >= 2 else { return }
                        if canvasDragBaseOffset == nil {
                            canvasDragBaseOffset = panOffset
                            NSCursor.closedHand.set()
                        }
                        if let base = canvasDragBaseOffset {
                            panOffset = CGSize(
                                width: base.width + val.translation.width,
                                height: base.height + val.translation.height
                            )
                        }
                        return
                    }
                    // Connect Arrow tool (A): drag from any node to connect to another node or spawn a connected step
                    if effectiveTool == .connect {
                        guard dist >= 4 else { return }
                        dragConnectSourceID = node.id
                        let worldPt = worldPoint(forScreen: val.location)
                        dragConnectWorldPoint = worldPt
                        dragConnectHoveredTargetID = hitTestNodeID(atWorld: worldPt, excluding: node.id)
                        return
                    }
                    guard dist >= 3 else { return }
                    if draggingNodeID != node.id {
                        draggingNodeID = node.id
                        isOptionDuplicateDrag = NSEvent.modifierFlags.contains(.option)
                        if !selectedNodeIDs.contains(node.id) {
                            selectedNodeIDs = [node.id]
                            selectedNodeID = node.id
                        }
                        selectedConnectorID = nil
                        connectingFromNodeID = nil
                        stylePopoverNodeID = nil
                        connectorPopoverID = nil
                        showingMoreShapesPopover = false
                        NSCursor.closedHand.set()
                    }

                    let groupIDs: Set<String> = (!isOptionDuplicateDrag && selectedNodeIDs.count > 1 && selectedNodeIDs.contains(node.id))
                        ? selectedNodeIDs
                        : [node.id]

                    if groupIDs.count > 1 {
                        activeSnapGuideX = nil
                        activeSnapGuideY = nil
                        for id in groupIDs {
                            dragOffsets[id] = val.translation
                        }
                    } else {
                        let proposedWorld = CGPoint(
                            x: CGFloat(node.x) + val.translation.width / max(0.25, zoomScale),
                            y: CGFloat(node.y) + val.translation.height / max(0.25, zoomScale)
                        )
                        let snap = LeafnoteSnapGuideEngine.snap(
                            point: proposedWorld,
                            excluding: isOptionDuplicateDrag ? nil : node.id,
                            against: activeNodes
                        )
                        activeSnapGuideX = snap.verticalGuideX
                        activeSnapGuideY = snap.horizontalGuideY
                        dragOffsets[node.id] = CGSize(
                            width: (snap.snappedWorldPoint.x - CGFloat(node.x)) * zoomScale,
                            height: (snap.snappedWorldPoint.y - CGFloat(node.y)) * zoomScale
                        )
                    }
                }
                .onEnded { val in
                    guard isEditingVectors, !isInlineEditing else { return }
                    if isInfiniteCanvas && isSpacePanning {
                        canvasDragBaseOffset = nil
                        NSCursor.openHand.set()
                        return
                    }
                    if effectiveTool == .connect {
                        let dist = hypot(val.translation.width, val.translation.height)
                        let wasDragConnect = dragConnectSourceID == node.id
                        dragConnectSourceID = nil
                        dragConnectWorldPoint = nil
                        dragConnectHoveredTargetID = nil
                        if wasDragConnect || dist >= 4 {
                            let worldPt = worldPoint(forScreen: val.location)
                            if let targetID = hitTestNodeID(atWorld: worldPt, excluding: node.id) {
                                connectNodes(from: node.id, to: targetID)
                                selectedNodeID = targetID
                                selectedNodeIDs = [targetID]
                            } else {
                                _ = addConnectedNode(from: node, at: worldPt)
                            }
                        } else {
                            // Click-to-connect in Arrow tool mode
                            if let src = connectingFromNodeID, src != node.id {
                                connectNodes(from: src, to: node.id)
                                connectingFromNodeID = nil
                                selectedNodeID = node.id
                                selectedNodeIDs = [node.id]
                            } else {
                                connectingFromNodeID = node.id
                                selectedNodeID = node.id
                                selectedNodeIDs = [node.id]
                            }
                        }
                        return
                    }
                    let wasDragging = (draggingNodeID == node.id)
                    let wasOptionDuplicate = isOptionDuplicateDrag
                    let dist = hypot(val.translation.width, val.translation.height)
                    let groupIDs: Set<String> = (!wasOptionDuplicate && selectedNodeIDs.count > 1 && selectedNodeIDs.contains(node.id))
                        ? selectedNodeIDs
                        : [node.id]
                    draggingNodeID = nil
                    isOptionDuplicateDrag = false
                    activeSnapGuideX = nil
                    activeSnapGuideY = nil
                    dragOffsets.removeAll()
                    if hoveredNodeID == node.id {
                        NSCursor.openHand.set()
                    } else {
                        restoreToolCursor()
                    }

                    if wasDragging || dist >= 3 {
                        if groupIDs.count > 1 {
                            let dx = Double(val.translation.width / max(0.25, zoomScale))
                            let dy = Double(val.translation.height / max(0.25, zoomScale))
                            moveNodes(groupIDs, dx: dx, dy: dy)
                        } else {
                            let proposedWorld = CGPoint(
                                x: CGFloat(node.x) + val.translation.width / max(0.25, zoomScale),
                                y: CGFloat(node.y) + val.translation.height / max(0.25, zoomScale)
                            )
                            let snap = LeafnoteSnapGuideEngine.snap(
                                point: proposedWorld,
                                excluding: wasOptionDuplicate ? nil : node.id,
                                against: activeNodes
                            )
                            if wasOptionDuplicate {
                                duplicateNode(node, at: snap.snappedWorldPoint)
                            } else {
                                moveNode(node.id, to: snap.snappedWorldPoint)
                            }
                        }
                    } else {
                        let now = Date()
                        if lastTappedNodeID == node.id,
                           now.timeIntervalSince(lastTapTimestamp) < 0.35,
                           connectingFromNodeID == nil {
                            lastTappedNodeID = nil
                            beginInlineEdit(for: node)
                        } else {
                            lastTappedNodeID = node.id
                            lastTapTimestamp = now
                            if inlineEditingNodeID != node.id {
                                commitInlineEdit()
                            }
                            handleNodeTap(node.id)
                        }
                    }
                }
        )
        .overlay {
            // Quick drag-to-connect handles on all 4 edges + bottom-right resize handle
            if isSingleSelected && !isInlineEditing && !isDragging {
                ForEach(LeafnoteConnectorHandleSide.allCases, id: \.self) { side in
                    let unit = side.unitOffset()
                    let offsetX = unit.x * (w + 16)
                    let offsetY = unit.y * (h + 16)
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.8))
                        .padding(6)
                        .contentShape(Circle())
                        .offset(x: offsetX, y: offsetY)
                        .help(language.text("Drag to connect to another shape, or click to add next step"))
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("leafnote-canvas"))
                                .onChanged { val in
                                    let dist = hypot(val.translation.width, val.translation.height)
                                    guard dist >= 5 else { return }
                                    dragConnectSourceID = node.id
                                    let worldPt = worldPoint(forScreen: val.location)
                                    dragConnectWorldPoint = worldPt
                                    dragConnectHoveredTargetID = hitTestNodeID(atWorld: worldPt, excluding: node.id)
                                }
                                .onEnded { val in
                                    let dist = hypot(val.translation.width, val.translation.height)
                                    let wasConnecting = dragConnectSourceID == node.id
                                    dragConnectSourceID = nil
                                    dragConnectWorldPoint = nil
                                    dragConnectHoveredTargetID = nil

                                    if !wasConnecting && dist < 5 {
                                        _ = addConnectedStep(from: node, toward: side)
                                        return
                                    }

                                    let worldPt = worldPoint(forScreen: val.location)
                                    let targetID = hitTestNodeID(atWorld: worldPt, excluding: node.id)
                                    if let targetID {
                                        connectNodes(from: node.id, to: targetID)
                                        selectedNodeID = targetID
                                    } else {
                                        _ = addConnectedNode(from: node, at: worldPt)
                                    }
                                }
                        )
                }

                // Bottom-right resize handle
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .frame(width: 9, height: 9)
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 1.6)
                    )
                    .padding(6)
                    .contentShape(Rectangle())
                    .offset(x: w * 0.5, y: h * 0.5)
                    .help(language.text("Drag to resize shape"))
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("leafnote-canvas"))
                            .onChanged { val in
                                let proposed = CGSize(
                                    width: CGFloat(node.width) + val.translation.width / max(0.25, zoomScale),
                                    height: CGFloat(node.height) + val.translation.height / max(0.25, zoomScale)
                                )
                                resizePreviewSizes[node.id] = LeafnoteSnapGuideEngine.clampedNodeSize(proposed)
                            }
                            .onEnded { val in
                                let proposed = CGSize(
                                    width: CGFloat(node.width) + val.translation.width / max(0.25, zoomScale),
                                    height: CGFloat(node.height) + val.translation.height / max(0.25, zoomScale)
                                )
                                let finalSize = LeafnoteSnapGuideEngine.clampedNodeSize(proposed)
                                resizePreviewSizes[node.id] = nil
                                resizeNode(node.id, to: finalSize)
                            }
                    )
            }
        }
        .overlay(alignment: .top) {
            if isSingleSelected && !isInlineEditing && !isDragging {
                let hasAttachedArrows = activeConnectors.contains { $0.fromNodeID == node.id || $0.toNodeID == node.id }
                HStack(spacing: 6) {
                    Button {
                        beginInlineEdit(for: node)
                    } label: { Image(systemName: "pencil") }
                    .help(language.text("Edit text (Double-click)"))
                    .accessibilityLabel(language.text("Edit text (Double-click)"))
                    .accessibilityIdentifier("leafspan.canvas.node.editText")

                    Button {
                        stylePopoverNodeID = (stylePopoverNodeID == node.id) ? nil : node.id
                    } label: { Image(systemName: "paintpalette") }
                    .help(language.text("Shape & style"))
                    .accessibilityLabel(language.text("Shape & style"))
                    .accessibilityIdentifier("leafspan.canvas.node.style")
                    .popover(
                        isPresented: Binding(
                            get: { stylePopoverNodeID == node.id },
                            set: { if !$0 && stylePopoverNodeID == node.id { stylePopoverNodeID = nil } }
                        ),
                        arrowEdge: .top
                    ) {
                        nodeStylePopover(for: node)
                    }

                    Button {
                        _ = addConnectedStep(from: node)
                    } label: { Image(systemName: "plus.circle") }
                    .help(language.text("Add connected next step (Tab)"))
                    .accessibilityLabel(language.text("Add connected next step (Tab)"))
                    .accessibilityIdentifier("leafspan.canvas.node.addNextStep")

                    Button {
                        duplicateNode(node)
                    } label: { Image(systemName: "plus.square.on.square") }
                    .help(language.text("Duplicate shape (⌘D)"))
                    .accessibilityLabel(language.text("Duplicate shape (⌘D)"))
                    .accessibilityIdentifier("leafspan.canvas.node.duplicate")

                    Button {
                        connectingFromNodeID = (connectingFromNodeID == node.id) ? nil : node.id
                    } label: { Image(systemName: "arrow.right.circle") }
                    .help(language.text("Connect arrow to another shape"))
                    .accessibilityLabel(language.text("Connect arrow to another shape"))
                    .accessibilityIdentifier("leafspan.canvas.node.connect")

                    if hasAttachedArrows {
                        Button {
                            disconnectArrows(for: node.id)
                        } label: { Image(systemName: "link.badge.minus") }
                        .help(language.text("Disconnect arrows"))
                        .accessibilityLabel(language.text("Disconnect arrows"))
                        .accessibilityIdentifier("leafspan.canvas.node.disconnect")
                    }

                    Button {
                        deleteNode(node.id)
                    } label: { Image(systemName: "trash").foregroundStyle(.red) }
                    .help(language.text("Delete shape (⌫)"))
                    .accessibilityLabel(language.text("Delete shape (⌫)"))
                    .accessibilityIdentifier("leafspan.canvas.node.delete")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .offset(y: -38)
            }
        }
        .position(x: pos.x, y: pos.y)
        .zIndex(isDragging ? 30 : (isSelected ? 10 : 1))
    }

    private func nodeStylePopover(for node: LeafspanCanvasNode) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text("Shape & Style"))
                .font(.subheadline.weight(.semibold))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 5)], alignment: .leading, spacing: 5) {
                ForEach(LeafspanCanvasNodeShape.allCases, id: \.self) { shape in
                    let selected = node.shape == shape
                    Button {
                        updateNode(
                            node.id,
                            title: node.title,
                            shape: shape,
                            fillHex: node.fillColorHex,
                            strokeHex: node.strokeColorHex,
                            fillStyle: node.effectiveFillStyle,
                            fontFamily: node.effectiveFontFamily
                        )
                    } label: {
                        Text(shapeLabel(shape))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 260)

            HStack(spacing: 10) {
                ForEach(LeafspanDiagramPalette.swatches) { swatch in
                    let selected = node.fillColorHex == swatch.fillHex
                    Button {
                        updateNode(
                            node.id,
                            title: node.title,
                            shape: node.shape,
                            fillHex: swatch.fillHex,
                            strokeHex: swatch.strokeHex,
                            fillStyle: node.effectiveFillStyle,
                            fontFamily: node.effectiveFontFamily
                        )
                    } label: {
                        Circle()
                            .fill(swatch.previewColor)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: selected ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(swatch.id.capitalized)
                }
            }

            HStack(spacing: 8) {
                Text(language.text("Fill"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                ForEach(LeafspanCanvasFillStyle.allCases, id: \.self) { style in
                    let selected = node.effectiveFillStyle == style
                    Button {
                        updateNode(
                            node.id,
                            title: node.title,
                            shape: node.shape,
                            fillHex: node.fillColorHex,
                            strokeHex: node.strokeColorHex,
                            fillStyle: style,
                            fontFamily: node.effectiveFontFamily
                        )
                    } label: {
                        Text(fillStyleLabel(style))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Text(language.text("Font"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                ForEach(LeafspanCanvasFontFamily.allCases, id: \.self) { font in
                    let selected = node.effectiveFontFamily == font
                    Button {
                        updateNode(
                            node.id,
                            title: node.title,
                            shape: node.shape,
                            fillHex: node.fillColorHex,
                            strokeHex: node.strokeColorHex,
                            fillStyle: node.effectiveFillStyle,
                            fontFamily: font
                        )
                    } label: {
                        Text(fontFamilyLabel(font))
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
    }

    // MARK: - Coordinate & Viewport Helpers

    private func screenPoint(forWorld world: CGPoint) -> CGPoint {
        if isInfiniteCanvas {
            return LeafnoteInfiniteViewportGeometry.screenPoint(
                fromWorld: world,
                panOffset: panOffset,
                zoom: zoomScale
            )
        }
        return CGPoint(x: world.x * zoomScale, y: world.y * zoomScale)
    }

    private func worldPoint(forScreen screen: CGPoint) -> CGPoint {
        if isInfiniteCanvas {
            return LeafnoteInfiniteViewportGeometry.worldPoint(
                fromScreen: screen,
                panOffset: panOffset,
                zoom: zoomScale
            )
        }
        return CGPoint(x: screen.x / max(0.05, zoomScale), y: screen.y / max(0.05, zoomScale))
    }

    private func nodeScreenCenter(_ node: LeafspanCanvasNode) -> CGPoint {
        let base = screenPoint(forWorld: CGPoint(x: node.x, y: node.y))
        let offset = dragOffsets[node.id] ?? .zero
        return CGPoint(x: base.x + offset.width, y: base.y + offset.height)
    }

    private func hitTestNodeID(atWorld worldPt: CGPoint, excluding excludedID: String) -> String? {
        for node in activeNodes.reversed() where node.id != excludedID {
            let rect = CGRect(
                x: node.x - node.width * 0.5 - 10,
                y: node.y - node.height * 0.5 - 10,
                width: node.width + 20,
                height: node.height + 20
            )
            if rect.contains(worldPt) {
                return node.id
            }
        }
        return nil
    }

    private func applyZoom(_ proposed: CGFloat, around screenAnchor: CGPoint) {
        let nextZoom = LeafnoteInfiniteViewportGeometry.clampZoom(proposed)
        guard abs(nextZoom - zoomScale) > 0.0001 else { return }
        if isInfiniteCanvas {
            panOffset = LeafnoteInfiniteViewportGeometry.panOffsetPreservingAnchor(
                panOffset,
                from: zoomScale,
                to: nextZoom,
                screenAnchor: screenAnchor
            )
        }
        zoomScale = nextZoom
    }

    private func stepZoom(by delta: CGFloat) {
        let anchor = CGPoint(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5)
        applyZoom(zoomScale + delta, around: anchor)
    }

    private func resetZoomTo100() {
        let anchor = CGPoint(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5)
        applyZoom(1.0, around: anchor)
    }

    private func fitToContent(in size: CGSize) {
        let fitted = LeafnoteInfiniteViewportGeometry.fittingViewport(
            nodes: activeNodes,
            defaultCenter: defaultInfiniteCenter,
            viewportSize: size
        )
        zoomScale = fitted.zoom
        panOffset = fitted.panOffset
    }

    private func zoomToSelection() {
        let targetNodes: [LeafspanCanvasNode]
        if let selectedID = selectedNodeID,
           let node = activeNodes.first(where: { $0.id == selectedID }) {
            targetNodes = [node]
        } else {
            targetNodes = activeNodes
        }
        let fitted = LeafnoteInfiniteViewportGeometry.fittingViewport(
            nodes: targetNodes,
            defaultCenter: defaultInfiniteCenter,
            viewportSize: viewportSize,
            padding: 140
        )
        withAnimation(.easeOut(duration: 0.18)) {
            zoomScale = fitted.zoom
            panOffset = fitted.panOffset
        }
    }

    private func restoreToolCursor() {
        if isSpacePanning {
            NSCursor.openHand.set()
            return
        }
        switch activeTool {
        case .select:
            NSCursor.arrow.set()
        case .pan:
            NSCursor.arrow.set()
        case .connect:
            NSCursor.crosshair.set()
        }
    }

    private func selectTool(_ tool: LeafnoteCanvasTool) {
        activeTool = tool
        if tool != .connect {
            connectingFromNodeID = nil
        } else if let selectedNodeID {
            connectingFromNodeID = selectedNodeID
        }
        restoreToolCursor()
    }

    private func defaultTitle(for shape: LeafspanCanvasNodeShape) -> String {
        switch shape {
        case .rectangle: language.text("Process")
        case .rounded: language.text("Start")
        case .diamond: language.text("Decision?")
        case .ellipse: language.text("Concept")
        case .parallelogram: language.text("Data")
        case .database: language.text("Database")
        case .document: language.text("Document")
        case .subprocess: language.text("Subprocess")
        case .hexagon: language.text("Prepare")
        case .sticky: language.text("Idea")
        case .text: language.text("Note")
        }
    }

    private func handleCanvasShortcut(_ action: LeafnoteCanvasShortcutAction) -> Bool {
        switch action {
        case .selectTool(let tool):
            guard isEditingVectors || tool == .pan else { return false }
            selectTool(tool)
            return true
        case .addShape(let shape):
            guard isEditingVectors else { return false }
            selectTool(.pan)
            _ = addNodeAtViewportCenter(shape: shape, title: defaultTitle(for: shape))
            return true
        case .zoomIn:
            stepZoom(by: 0.15)
            return true
        case .zoomOut:
            stepZoom(by: -0.15)
            return true
        case .zoomReset100:
            resetZoomTo100()
            return true
        case .zoomToFit:
            guard isInfiniteCanvas else { return false }
            withAnimation(.easeOut(duration: 0.18)) {
                fitToContent(in: viewportSize)
            }
            return true
        case .zoomToSelection:
            guard isInfiniteCanvas else { return false }
            zoomToSelection()
            return true
        case .nudge(let dx, let dy):
            guard isEditingVectors else { return false }
            if selectedNodeIDs.count > 1 {
                moveNodes(selectedNodeIDs, dx: dx, dy: dy)
                return true
            }
            guard let selectedID = selectedNodeID else { return false }
            nudgeNode(selectedID, dx: dx, dy: dy)
            return true
        }
    }

    private func moveNodes(_ ids: Set<String>, dx: Double, dy: Double) {
        guard !ids.isEmpty, var current = descriptor else { return }
        pushUndoSnapshot(current)
        for idx in current.nodes.indices where ids.contains(current.nodes[idx].id) {
            let nx = current.nodes[idx].x + dx
            let ny = current.nodes[idx].y + dy
            current.nodes[idx].x = isInfiniteCanvas ? nx : max(60, nx)
            current.nodes[idx].y = isInfiniteCanvas ? ny : max(60, ny)
        }
        descriptor = current
        persist(current)
    }

    private func duplicateSelectedNodes() {
        guard !selectedNodeIDs.isEmpty, var current = descriptor else { return }
        let sources = current.nodes.filter { selectedNodeIDs.contains($0.id) }
        guard !sources.isEmpty else { return }
        pushUndoSnapshot(current)
        var newIDs: Set<String> = []
        for source in sources {
            let clone = LeafspanDiagramMutator.duplicateNode(source, in: &current)
            newIDs.insert(clone.id)
        }
        descriptor = current
        selectedNodeIDs = newIDs
        selectedNodeID = newIDs.count == 1 ? newIDs.first : nil
        persist(current)
        flashStatus(language.text("Duplicated shape"))
    }

    private func deleteSelectedNodes() {
        guard !selectedNodeIDs.isEmpty, var current = descriptor else { return }
        pushUndoSnapshot(current)
        for id in selectedNodeIDs {
            LeafspanDiagramMutator.deleteNode(id, in: &current)
        }
        descriptor = current
        selectedNodeID = nil
        selectedNodeIDs.removeAll()
        persist(current)
    }

    private func nudgeNode(_ id: String, dx: Double, dy: Double) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        let nextX = current.nodes[idx].x + dx
        let nextY = current.nodes[idx].y + dy
        if isInfiniteCanvas {
            current.nodes[idx].x = nextX
            current.nodes[idx].y = nextY
        } else {
            current.nodes[idx].x = max(60, nextX)
            current.nodes[idx].y = max(60, nextY)
        }
        descriptor = current
        persist(current)
    }

    // MARK: - Inline Editing

    private func beginInlineEdit(for node: LeafspanCanvasNode) {
        selectedNodeID = node.id
        selectedConnectorID = nil
        stylePopoverNodeID = nil
        connectorPopoverID = nil
        inlineEditingNodeID = node.id
        inlineEditingText = node.title
        DispatchQueue.main.async {
            inlineFieldFocused = true
        }
    }

    private func commitInlineEdit() {
        guard let editingID = inlineEditingNodeID else { return }
        let cleaned = inlineEditingText.trimmingCharacters(in: .whitespacesAndNewlines)
        inlineEditingNodeID = nil
        inlineFieldFocused = false
        guard !cleaned.isEmpty,
              let node = activeNodes.first(where: { $0.id == editingID }),
              node.title != cleaned else { return }
        updateNode(
            node.id,
            title: cleaned,
            shape: node.shape,
            fillHex: node.fillColorHex,
            strokeHex: node.strokeColorHex,
            fillStyle: node.effectiveFillStyle,
            fontFamily: node.effectiveFontFamily
        )
    }

    // MARK: - Canvas Mode & Whole-Diagram Style Switching

    private func applyGlobalConnectorStyle(_ style: LeafspanCanvasConnectorStyle) {
        pendingConnectorStyle = style
        guard var current = descriptor else { return }
        if !activeConnectors.isEmpty {
            pushUndoSnapshot(current)
            LeafspanDiagramMutator.applyConnectorStyle(style, to: &current, pageID: activePageID)
            descriptor = current
            persist(current)
        }
        flashStatus("\(language.text("Connector style")): \(connectorStyleLabel(style))")
    }

    private func applyWholeDiagramThemePreset(_ preset: LeafspanDiagramThemePreset) {
        activeThemePreset = preset
        let presetStyle = LeafspanDiagramMutator.style(for: preset, shape: .rectangle)
        pendingConnectorStyle = presetStyle.connectorStyle
        guard var current = descriptor else { return }
        if !activeNodes.isEmpty || !activeConnectors.isEmpty {
            pushUndoSnapshot(current)
            LeafspanDiagramMutator.applyThemePreset(preset, to: &current, pageID: activePageID)
            descriptor = current
            persist(current)
        }
        flashStatus("\(language.text("Applied style")): \(themePresetLabel(preset))")
    }

    private func switchCanvasMode(to mode: LeafspanInkCanvasMode) {
        guard var current = descriptor, current.canvasMode != mode else { return }
        current.canvasMode = mode
        if mode == .infinite {
            current.paperPreset = .infinite
            if current.pages.indices.contains(currentPageIndex) {
                current.pages[currentPageIndex].coordinateSpace = LeafspanInkCoordinateSpace(
                    canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: current.orientation)
                )
            }
            descriptor = current
            hasFramedInitialViewport = false
            fitToContent(in: viewportSize)
            hasFramedInitialViewport = true
            flashStatus(language.text("Switched to Infinite Canvas"))
        } else {
            current.paperPreset = .widescreen16x9
            current.orientation = .landscape
            if current.pages.indices.contains(currentPageIndex) {
                current.pages[currentPageIndex].coordinateSpace = LeafspanInkCoordinateSpace(
                    canvasSize: LeafspanInkPaperPreset.widescreen16x9.canvasSize(orientation: .landscape)
                )
            }
            descriptor = current
            zoomScale = 0.85
            flashStatus(language.text("Switched to Paged Sheet"))
        }
        persist(current)
    }

    private func copyAsMermaid() {
        let nodes = activeNodes
        guard !nodes.isEmpty else { return }
        let mermaid = LeafspanDiagramExporter.mermaid(nodes: nodes, connectors: activeConnectors)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(mermaid, forType: .string)
        flashStatus(language.text("Copied Mermaid"))
    }

    // MARK: - Persistence & Loading

    private func loadPackage() async {
        loadError = nil
        saveError = nil
        selectedNodeID = nil
        selectedConnectorID = nil
        connectingFromNodeID = nil
        inlineEditingNodeID = nil
        stylePopoverNodeID = nil
        connectorPopoverID = nil
        hasFramedInitialViewport = false
        undoStack.removeAll()
        redoStack.removeAll()
        do {
            let loaded = try await store.loadDocument()
            descriptor = loaded
            let requestedIndex = resolvedTargetPageIndex(for: loaded)
            currentPageIndex = requestedIndex
            await loadInkForPage(at: requestedIndex)
            // Default to editable mode for vector flowcharts so users can create immediately;
            // keep Read mode only if the user explicitly switched or for ink-heavy paged sheets.
            isEditingVectors = (loaded?.canvasMode == .infinite) || (inkImage == nil)
            if loaded?.canvasMode == .infinite {
                fitToContent(in: viewportSize)
                hasFramedInitialViewport = true
            } else {
                zoomScale = 0.85
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func resolvedTargetPageIndex(for document: LeafspanInkDocumentDescriptor?) -> Int {
        guard let document, !document.pages.isEmpty, let targetPage else { return 0 }
        return max(0, min(document.pages.count - 1, targetPage - 1))
    }

    private func applyRequestedTargetPage() {
        guard let descriptor, !descriptor.pages.isEmpty, let targetPage else { return }
        let clamped = max(0, min(descriptor.pages.count - 1, targetPage - 1))
        if currentPageIndex != clamped {
            currentPageIndex = clamped
        }
    }

    private func loadInkForPage(at index: Int) async {
        guard let descriptor, descriptor.pages.indices.contains(index) else {
            inkImage = nil
            return
        }
        let page = descriptor.pages[index]
        guard let layer = descriptor.layers.first(where: { $0.pageID == page.id }),
              let payload = try? await store.loadPayload(for: layer),
              let drawing = try? PKDrawing(data: payload),
              !drawing.bounds.isEmpty else {
            inkImage = nil
            return
        }
        let rect = CGRect(
            x: 0,
            y: 0,
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        inkImage = drawing.image(from: rect, scale: 1.5)
    }

    // MARK: - Diagram Mutations

    @discardableResult
    private func addNodeAtViewportCenter(shape: LeafspanCanvasNodeShape, title: String) -> LeafspanCanvasNode? {
        let targetPoint: CGPoint
        if isInfiniteCanvas {
            let centerScreen = CGPoint(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5)
            let centerWorld = worldPoint(forScreen: centerScreen)
            let stagger = Double((activeNodes.count % 5) * 24)
            targetPoint = CGPoint(x: centerWorld.x + stagger, y: centerWorld.y + stagger)
        } else {
            let count = activeNodes.count
            targetPoint = CGPoint(
                x: 240 + Double((count % 3) * 190),
                y: 180 + Double((count / 3) * 110)
            )
        }
        return addNode(shape: shape, title: title, at: targetPoint)
    }

    @discardableResult
    private func addNode(
        shape: LeafspanCanvasNodeShape,
        title: String,
        at worldPoint: CGPoint
    ) -> LeafspanCanvasNode? {
        guard var current = descriptor else { return nil }
        pushUndoSnapshot(current)
        let x = isInfiniteCanvas ? Double(worldPoint.x) : max(80, Double(worldPoint.x))
        let y = isInfiniteCanvas ? Double(worldPoint.y) : max(60, Double(worldPoint.y))
        let node = LeafspanDiagramMutator.addNode(
            to: &current,
            pageID: activePageID,
            shape: shape,
            title: title,
            x: x,
            y: y
        )
        let style = LeafspanDiagramMutator.style(for: activeThemePreset, shape: shape)
        if let idx = current.nodes.firstIndex(where: { $0.id == node.id }) {
            current.nodes[idx].fillColorHex = style.fillHex
            current.nodes[idx].strokeColorHex = style.strokeHex
            current.nodes[idx].fillStyle = style.fillStyle
            current.nodes[idx].fontFamily = style.fontFamily
            current.nodes[idx].roughness = style.roughness
        }
        let styledNode = current.nodes.first(where: { $0.id == node.id }) ?? node
        descriptor = current
        selectedNodeID = styledNode.id
        selectedConnectorID = nil
        persist(current)
        return styledNode
    }

    @discardableResult
    private func addConnectedNode(
        from source: LeafspanCanvasNode,
        at worldPoint: CGPoint
    ) -> LeafspanCanvasNode? {
        guard var current = descriptor else { return nil }
        pushUndoSnapshot(current)
        let x = isInfiniteCanvas ? Double(worldPoint.x) : max(80, Double(worldPoint.x))
        let y = isInfiniteCanvas ? Double(worldPoint.y) : max(60, Double(worldPoint.y))
        let node = LeafspanDiagramMutator.addNode(
            to: &current,
            pageID: activePageID,
            shape: .rectangle,
            title: language.text("Next Step"),
            x: x,
            y: y
        )
        let style = LeafspanDiagramMutator.style(for: activeThemePreset, shape: .rectangle)
        if let idx = current.nodes.firstIndex(where: { $0.id == node.id }) {
            current.nodes[idx].fillColorHex = style.fillHex
            current.nodes[idx].strokeColorHex = style.strokeHex
            current.nodes[idx].fillStyle = style.fillStyle
            current.nodes[idx].fontFamily = style.fontFamily
            current.nodes[idx].roughness = style.roughness
        }
        _ = LeafspanDiagramMutator.connectNodes(
            in: &current,
            pageID: activePageID,
            from: source.id,
            to: node.id,
            style: pendingConnectorStyle
        )
        let styledNode = current.nodes.first(where: { $0.id == node.id }) ?? node
        descriptor = current
        selectedNodeID = styledNode.id
        selectedConnectorID = nil
        persist(current)
        return styledNode
    }

    private func connectNodes(from srcID: String, to dstID: String) {
        guard srcID != dstID, let original = descriptor else { return }
        var updated = original
        if LeafspanDiagramMutator.connectNodes(
            in: &updated,
            pageID: activePageID,
            from: srcID,
            to: dstID,
            style: pendingConnectorStyle
        ) != nil {
            pushUndoSnapshot(original)
            descriptor = updated
            persist(updated)
        }
    }

    private func handleNodeTap(_ id: String) {
        selectedConnectorID = nil
        connectorPopoverID = nil
        if let srcID = connectingFromNodeID, srcID != id {
            connectNodes(from: srcID, to: id)
            connectingFromNodeID = nil
            selectedNodeID = id
            selectedNodeIDs = [id]
        } else if NSEvent.modifierFlags.contains(.shift) {
            if selectedNodeIDs.contains(id) {
                selectedNodeIDs.remove(id)
                selectedNodeID = selectedNodeIDs.count == 1 ? selectedNodeIDs.first : nil
            } else {
                selectedNodeIDs.insert(id)
                selectedNodeID = selectedNodeIDs.count == 1 ? id : nil
            }
            connectingFromNodeID = nil
        } else {
            selectedNodeID = id
            selectedNodeIDs = [id]
            connectingFromNodeID = nil
        }
    }

    private func moveNode(_ id: String, to pt: CGPoint) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        if isInfiniteCanvas {
            current.nodes[idx].x = Double(pt.x)
            current.nodes[idx].y = Double(pt.y)
        } else {
            current.nodes[idx].x = max(60, Double(pt.x))
            current.nodes[idx].y = max(60, Double(pt.y))
        }
        descriptor = current
        persist(current)
    }

    private func resizeNode(_ id: String, to size: CGSize) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        let clamped = LeafnoteSnapGuideEngine.clampedNodeSize(size)
        guard abs(current.nodes[idx].width - Double(clamped.width)) > 1
                || abs(current.nodes[idx].height - Double(clamped.height)) > 1 else { return }
        pushUndoSnapshot(current)
        current.nodes[idx].width = Double(clamped.width)
        current.nodes[idx].height = Double(clamped.height)
        descriptor = current
        persist(current)
    }

    private func updateNode(
        _ id: String,
        title: String,
        shape: LeafspanCanvasNodeShape,
        fillHex: String?,
        strokeHex: String?,
        fillStyle: LeafspanCanvasFillStyle,
        fontFamily: LeafspanCanvasFontFamily
    ) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        current.nodes[idx].title = cleaned
        current.nodes[idx].shape = shape
        current.nodes[idx].fillColorHex = fillHex
        current.nodes[idx].strokeColorHex = strokeHex
        current.nodes[idx].fillStyle = fillStyle
        current.nodes[idx].fontFamily = fontFamily
        descriptor = current
        persist(current)
    }

    private func duplicateNode(_ source: LeafspanCanvasNode, at worldPoint: CGPoint? = nil) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        let clone = LeafspanDiagramMutator.duplicateNode(source, in: &current)
        if let worldPoint,
           let idx = current.nodes.firstIndex(where: { $0.id == clone.id }) {
            current.nodes[idx].x = isInfiniteCanvas ? Double(worldPoint.x) : max(60, Double(worldPoint.x))
            current.nodes[idx].y = isInfiniteCanvas ? Double(worldPoint.y) : max(60, Double(worldPoint.y))
        }
        descriptor = current
        selectedNodeID = clone.id
        persist(current)
        flashStatus(language.text("Duplicated shape"))
    }

    private func updateConnector(
        _ id: String,
        label: String,
        style: LeafspanCanvasConnectorStyle,
        fontFamily: LeafspanCanvasFontFamily
    ) {
        guard var current = descriptor,
              let idx = current.connectors.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        current.connectors[idx].label = cleaned.isEmpty ? nil : cleaned
        current.connectors[idx].style = style
        current.connectors[idx].fontFamily = fontFamily
        descriptor = current
        persist(current)
        flashStatus(language.text("Updated connector"))
    }

    private func reverseConnector(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.reverseConnector(id, in: &current)
        descriptor = current
        persist(current)
        flashStatus(language.text("Reversed connector"))
    }

    private func deleteConnector(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        current.connectors.removeAll { $0.id == id }
        descriptor = current
        persist(current)
        flashStatus(language.text("Deleted connector"))
    }

    @MainActor
    private func addNewPage() async {
        guard var current = descriptor else { return }
        do {
            let addedIndex = try await LeafnotePageOperations.addPage(to: &current, store: store)
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            var latest = descriptor ?? current
            let newIndex = LeafnotePageOperations.mergeInsertedPage(
                current.pages[addedIndex].id,
                from: current,
                into: &latest,
                after: nil
            ) ?? addedIndex
            descriptor = latest
            persist(latest)
            currentPageIndex = newIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            saveError = nil
            await loadInkForPage(at: newIndex)
            flashStatus("\(language.text("Added page")) \(newIndex + 1)")
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor
    private func duplicateCurrentPage() async {
        guard var current = descriptor else { return }
        let sourcePageID = activePage?.id
        do {
            guard let insertIndex = try await LeafnotePageOperations.duplicatePage(
                at: currentPageIndex,
                in: &current,
                store: store
            ) else { return }
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            var latest = descriptor ?? current
            let newIndex = LeafnotePageOperations.mergeInsertedPage(
                current.pages[insertIndex].id,
                from: current,
                into: &latest,
                after: sourcePageID
            ) ?? insertIndex
            descriptor = latest
            persist(latest)
            currentPageIndex = newIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            saveError = nil
            await loadInkForPage(at: newIndex)
            flashStatus(language.text("Duplicated page"))
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor
    private func deleteCurrentPage() async {
        guard var current = descriptor, current.pages.count > 1,
              let deletedPageID = activePage?.id else { return }
        do {
            guard let deletedNextIndex = try await LeafnotePageOperations.deletePage(
                at: currentPageIndex,
                in: &current,
                store: store
            ) else { return }
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            var latest = descriptor ?? current
            let nextIndex = LeafnotePageOperations.mergeDeletedPage(deletedPageID, into: &latest)
                ?? max(0, min(deletedNextIndex, latest.pages.count - 1))
            descriptor = latest
            persist(latest)
            currentPageIndex = nextIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            undoStack.removeAll()
            redoStack.removeAll()
            saveError = nil
            await loadInkForPage(at: nextIndex)
            flashStatus(language.text("Deleted page"))
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func deleteNode(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.deleteNode(id, in: &current)
        descriptor = current
        if selectedNodeID == id { selectedNodeID = nil }
        if stylePopoverNodeID == id { stylePopoverNodeID = nil }
        if inlineEditingNodeID == id { inlineEditingNodeID = nil }
        persist(current)
    }

    @discardableResult
    private func addConnectedStep(
        from source: LeafspanCanvasNode,
        toward side: LeafnoteConnectorHandleSide? = nil
    ) -> LeafspanCanvasNode? {
        if let side, isInfiniteCanvas {
            let offsetX: Double
            let offsetY: Double
            switch side {
            case .right:
                offsetX = source.width + 76
                offsetY = 0
            case .left:
                offsetX = -(source.width + 76)
                offsetY = 0
            case .top:
                offsetX = 0
                offsetY = -(source.height + 68)
            case .bottom:
                offsetX = 0
                offsetY = source.height + 68
            }
            return addConnectedNode(
                from: source,
                at: CGPoint(x: source.x + offsetX, y: source.y + offsetY)
            )
        }
        guard var current = descriptor else { return nil }
        pushUndoSnapshot(current)
        let created = LeafspanDiagramMutator.addConnectedStep(
            from: source,
            in: &current,
            nextTitle: language.text("Next Step"),
            connectorStyle: pendingConnectorStyle,
            canvasSize: CGSize(width: canvasSize.width, height: canvasSize.height),
            isInfinite: current.canvasMode == .infinite
        )
        descriptor = current
        selectedNodeID = created.node.id
        persist(current)
        return created.node
    }

    private func disconnectArrows(for nodeID: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.disconnectNode(nodeID, in: &current)
        descriptor = current
        persist(current)
        flashStatus(language.text("Disconnected arrows"))
    }

    private func pushUndoSnapshot(_ current: LeafspanInkDocumentDescriptor) {
        undoStack.append((current.nodes, current.connectors))
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    private func performUndo() {
        guard var current = descriptor, let previous = undoStack.popLast() else { return }
        redoStack.append((current.nodes, current.connectors))
        current.nodes = previous.0
        current.connectors = previous.1
        descriptor = current
        persist(current)
        flashStatus(language.text("Undo"))
    }

    private func performRedo() {
        guard var current = descriptor, let next = redoStack.popLast() else { return }
        undoStack.append((current.nodes, current.connectors))
        current.nodes = next.0
        current.connectors = next.1
        descriptor = current
        persist(current)
        flashStatus(language.text("Redo"))
    }

    private func flashStatus(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if statusBanner == text {
                statusBanner = nil
            }
        }
    }

    private func autoArrangeFlowchart() {
        guard let current = descriptor else { return }
        var draft = current
        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &draft,
            pageID: activePageID,
            canvasSize: CGSize(width: canvasSize.width, height: canvasSize.height),
            isInfinite: current.canvasMode == .infinite
        )
        guard arranged >= 2 else { return }
        pushUndoSnapshot(current)
        descriptor = draft
        persist(draft)
        if isInfiniteCanvas {
            withAnimation(.easeOut(duration: 0.2)) {
                fitToContent(in: viewportSize)
            }
        }
        flashStatus("\(language.text("Arranged")) \(arranged) \(language.text("nodes"))")
    }

    private func persist(_ updated: LeafspanInkDocumentDescriptor) {
        let targetStore = store
        let packageURL = url
        let previous = persistTask
        persistTask = Task {
            // Wait for the previous save so writes land in the order they were requested.
            _ = await previous?.value
            do {
                try await targetStore.saveDocument(updated)
                LeafspanWorkspaceSearchCache.shared.invalidate(path: packageURL.standardizedFileURL.path)
                await MainActor.run {
                    if saveError != nil {
                        saveError = nil
                    }
                }
            } catch {
                await MainActor.run {
                    saveError = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func exportPNG() async {
        guard let page = activePage else { return }
        let pageInk = await renderInkImage(for: page)
        guard let data = LeafnoteCanvasExporter.pngData(
            page: page,
            inkImage: pageInk,
            nodes: activeNodes,
            connectors: activeConnectors
        ) else {
            flashStatus(language.text("Export failed"))
            return
        }
        presentSavePanel(
            data: data,
            suggestedFilename: url.deletingPathExtension().lastPathComponent + ".png",
            contentType: .png
        )
    }

    @MainActor
    private func exportPDF() async {
        guard let descriptor, !descriptor.pages.isEmpty else { return }
        var pageInputs: [(page: LeafspanInkPageDescriptor, inkImage: NSImage?, nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector])] = []
        for page in descriptor.pages {
            let pageInk = await renderInkImage(for: page)
            let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
            let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
            pageInputs.append((page, pageInk, pageNodes, pageConnectors))
        }
        guard let data = LeafnoteCanvasExporter.pdfData(pages: pageInputs) else {
            flashStatus(language.text("Export failed"))
            return
        }
        presentSavePanel(
            data: data,
            suggestedFilename: url.deletingPathExtension().lastPathComponent + ".pdf",
            contentType: .pdf
        )
    }

    private func renderInkImage(for page: LeafspanInkPageDescriptor) async -> NSImage? {
        guard let descriptor,
              let layer = descriptor.layers.first(where: { $0.pageID == page.id }),
              let payload = try? await store.loadPayload(for: layer),
              let drawing = try? PKDrawing(data: payload),
              !drawing.bounds.isEmpty else {
            return nil
        }
        let rect = CGRect(
            x: 0,
            y: 0,
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        return drawing.image(from: rect, scale: 2.0)
    }

    @MainActor
    private func presentSavePanel(data: Data, suggestedFilename: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try data.write(to: destination, options: .atomic)
            flashStatus("\(language.text("Exported")) \(destination.lastPathComponent)")
        } catch {
            flashStatus(error.localizedDescription)
        }
    }
}

@MainActor
enum LeafnoteCanvasExporter {
    static func pngData(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> Data? {
        let bounds = exportBounds(page: page, inkImage: inkImage, nodes: nodes)
        let view = exportSurface(bounds: bounds, inkImage: inkImage, nodes: nodes, connectors: connectors)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func pdfData(
        pages: [(page: LeafspanInkPageDescriptor, inkImage: NSImage?, nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector])]
    ) -> Data? {
        guard !pages.isEmpty else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        let firstBounds = exportBounds(page: pages[0].page, inkImage: pages[0].inkImage, nodes: pages[0].nodes)
        var initialBox = CGRect(origin: .zero, size: firstBounds.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &initialBox, nil) else { return nil }

        for entry in pages {
            let bounds = exportBounds(page: entry.page, inkImage: entry.inkImage, nodes: entry.nodes)
            var mediaBox = CGRect(origin: .zero, size: bounds.size)
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            let view = exportSurface(bounds: bounds, inkImage: entry.inkImage, nodes: entry.nodes, connectors: entry.connectors)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            renderer.render { _, draw in
                draw(ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    private static func exportBounds(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode]
    ) -> CGRect {
        let pageW = max(320, page.coordinateSpace.canvasSize.width)
        let pageH = max(320, page.coordinateSpace.canvasSize.height)
        // For huge infinite canvases with vector nodes and no full-sheet ink, crop tightly around the diagram.
        if pageW >= 3000, inkImage == nil, !nodes.isEmpty {
            let padding: CGFloat = 72
            var minX = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for node in nodes {
                minX = min(minX, CGFloat(node.x - node.width * 0.5))
                maxX = max(maxX, CGFloat(node.x + node.width * 0.5))
                minY = min(minY, CGFloat(node.y - node.height * 0.5))
                maxY = max(maxY, CGFloat(node.y + node.height * 0.5))
            }
            return CGRect(
                x: minX - padding,
                y: minY - padding,
                width: max(320, (maxX - minX) + padding * 2),
                height: max(240, (maxY - minY) + padding * 2)
            )
        }
        return CGRect(x: 0, y: 0, width: pageW, height: pageH)
    }

    @ViewBuilder
    private static func exportSurface(
        bounds: CGRect,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> some View {
        let size = bounds.size
        let origin = bounds.origin
        ZStack(alignment: .topLeading) {
            Color.white
            if let inkImage {
                Image(nsImage: inkImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
            Canvas { context, _ in
                let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
                for conn in connectors {
                    guard let from = nodesByID[conn.fromNodeID],
                          let to = nodesByID[conn.toNodeID] else { continue }
                    let c1 = CGPoint(x: from.x - origin.x, y: from.y - origin.y)
                    let c2 = CGPoint(x: to.x - origin.x, y: to.y - origin.y)
                    let s1 = CGSize(width: from.width, height: from.height)
                    let s2 = CGSize(width: to.width, height: to.height)
                    let obstacles: [CGRect] = nodes.compactMap { other in
                        guard other.id != from.id && other.id != to.id else { return nil }
                        return CGRect(
                            x: (other.x - origin.x) - other.width * 0.5,
                            y: (other.y - origin.y) - other.height * 0.5,
                            width: other.width,
                            height: other.height
                        )
                    }
                    let route = LeafspanDiagramLayoutEngine.routeConnector(
                        fromCenter: c1,
                        fromSize: s1,
                        fromShape: from.shape,
                        toCenter: c2,
                        toSize: s2,
                        toShape: to.shape,
                        obstacleRects: obstacles,
                        style: conn.style
                    )
                    let sketch = LeafspanSketchGeometry.routedConnectorSketch(
                        waypoints: route.waypoints,
                        style: conn.style,
                        seed: conn.id,
                        roughness: 1.0,
                        arrowLength: 10
                    )
                    let strokeStyle: StrokeStyle = conn.style == .dashed
                        ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5])
                        : StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    context.stroke(Path(sketch.curve.cgPath()), with: .color(.accentColor.opacity(0.85)), style: strokeStyle)
                    context.stroke(Path(sketch.arrowhead.cgPath()), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: size.width, height: size.height)

            ForEach(nodes) { node in
                let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
                let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
                let fillStyle = node.effectiveFillStyle
                let roughness = CGFloat(node.effectiveRoughness)
                let washFill = fill ?? (node.shape == .sticky ? Color(red: 1.0, green: 0.96, blue: 0.72) : Color(red: 0.97, green: 0.97, blue: 0.98))
                let outlineStroke = stroke ?? (node.shape == .sticky ? Color.orange.opacity(0.65) : Color(white: 0.22))
                ZStack {
                    if node.shape != .text {
                        Group {
                            switch node.shape {
                            case .rectangle, .sticky, .subprocess:
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .rounded:
                                Capsule()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .ellipse:
                                Ellipse()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .diamond:
                                LeafspanDiamondShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .parallelogram:
                                LeafspanParallelogramShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .hexagon:
                                LeafspanHexagonShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .database:
                                LeafspanDatabaseShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .document:
                                LeafspanDocumentShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .text:
                                Color.clear
                            }
                        }
                        if fillStyle == .hachure || fillStyle == .crossHatch {
                            LeafspanSketchHachureShape(
                                shape: node.shape,
                                seed: node.id,
                                crossHatch: fillStyle == .crossHatch,
                                roughness: roughness
                            )
                            .stroke(
                                (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
                                style: StrokeStyle(lineWidth: 1.3, lineCap: .round)
                            )
                        }
                        LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                            .stroke(outlineStroke, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                            .stroke(outlineStroke.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    }
                    Text(node.title.isEmpty ? "Node" : node.title)
                        .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: 13, bold: node.shape != .text))
                        .foregroundStyle(Color(white: 0.12))
                        .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                        .padding(.horizontal, node.shape == .diamond ? 20 : 10)
                        .padding(.vertical, 6)
                }
                .frame(width: node.width, height: node.height)
                .position(x: node.x - origin.x, y: node.y - origin.y)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

enum LeafnotePageOperations {
    @discardableResult
    static func addPage(
        to descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int {
        let baseSize = descriptor.pages.last?.coordinateSpace.canvasSize
            ?? descriptor.paperPreset.canvasSize(orientation: descriptor.orientation)
        let newPageID = LeafspanInkPageID(rawValue: "page-\(descriptor.pages.count + 1)-\(UUID().uuidString.prefix(6))")
        let newLayerID = LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)")
        let newPage = LeafspanInkPageDescriptor(
            id: newPageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: baseSize)
        )
        let newLayer = LeafspanInkLayerDescriptor(id: newLayerID, pageID: newPageID)
        descriptor.pages.append(newPage)
        descriptor.layers.append(newLayer)
        try await store.saveDocument(descriptor)
        return descriptor.pages.count - 1
    }

    @discardableResult
    static func duplicatePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard let result = LeafspanDiagramMutator.duplicatePage(at: index, in: &descriptor) else {
            return nil
        }
        if let sourceLayer = result.sourceLayer,
           let payload = try await store.loadPayload(for: sourceLayer) {
            try await store.savePayload(payload, for: result.newLayer)
        }
        try await store.saveDocument(descriptor)
        return result.insertIndex
    }

    @discardableResult
    static func deletePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard descriptor.pages.count > 1, descriptor.pages.indices.contains(index) else {
            return nil
        }
        let removedLayers = LeafspanDiagramMutator.deletePage(at: index, in: &descriptor)
        try await store.saveDocument(descriptor)
        for layer in removedLayers {
            try? await store.deletePayload(for: layer)
        }
        return min(index, descriptor.pages.count - 1)
    }

    /// Re-applies a page that `updated` gained (added or duplicated) onto `latest`, a newer
    /// copy of the document that may hold shape edits made while the page operation was
    /// awaiting the store. The page goes right after `anchorPageID` (or at the end) and
    /// brings its layers, nodes, connectors and recognized text along.
    /// Returns the page's index in `latest`, or nil if `updated` has no such page.
    @discardableResult
    static func mergeInsertedPage(
        _ pageID: LeafspanInkPageID,
        from updated: LeafspanInkDocumentDescriptor,
        into latest: inout LeafspanInkDocumentDescriptor,
        after anchorPageID: LeafspanInkPageID?
    ) -> Int? {
        if let existing = latest.pages.firstIndex(where: { $0.id == pageID }) {
            return existing
        }
        guard let page = updated.pages.first(where: { $0.id == pageID }) else { return nil }
        let insertIndex: Int
        if let anchorPageID,
           let anchorIndex = latest.pages.firstIndex(where: { $0.id == anchorPageID }) {
            insertIndex = anchorIndex + 1
        } else {
            insertIndex = latest.pages.count
        }
        latest.pages.insert(page, at: insertIndex)
        latest.layers.append(contentsOf: updated.layers.filter { $0.pageID == pageID })
        latest.nodes.append(contentsOf: updated.nodes.filter { $0.pageID == pageID })
        latest.connectors.append(contentsOf: updated.connectors.filter { $0.pageID == pageID })
        if let text = updated.recognizedTextByPage[pageID.rawValue] {
            latest.recognizedTextByPage[pageID.rawValue] = text
        }
        return insertIndex
    }

    /// Removes `pageID` (and its layers, nodes and connectors) from `latest`.
    /// Returns the index of the page to show next, or nil if `latest` has no such page.
    @discardableResult
    static func mergeDeletedPage(
        _ pageID: LeafspanInkPageID,
        into latest: inout LeafspanInkDocumentDescriptor
    ) -> Int? {
        guard let index = latest.pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        _ = LeafspanDiagramMutator.deletePage(at: index, in: &latest)
        return max(0, min(index, latest.pages.count - 1))
    }
}

private struct LeafnoteConditionalShortcut: ViewModifier {
    let enabled: Bool
    let key: KeyEquivalent
    let modifiers: EventModifiers

    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}
