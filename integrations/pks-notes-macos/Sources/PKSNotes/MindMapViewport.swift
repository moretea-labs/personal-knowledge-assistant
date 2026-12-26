import AppKit
import SwiftUI
import LeafspanShared

/// Geometry only: the Markdown layout is never rewritten for viewport moves.
enum MindMapViewportGeometry {
    static let minimumInitialZoom = LeafspanMindMapViewportGeometry.minimumInitialZoom

    static func initialInset(for dimension: CGFloat) -> CGFloat {
        LeafspanMindMapViewportGeometry.initialInset(for: dimension)
    }

    static func visibleNodeIDs(
        in layout: MindMapLayoutSnapshot,
        viewport: CGSize,
        offset: CGSize,
        zoom: CGFloat,
        overscan: CGFloat = 320,
        pinnedIDs: Set<Int> = []
    ) -> Set<Int> {
        guard !layout.placements.isEmpty else { return [] }
        guard let visibleRect = visibleRect(
            mapSize: layout.size,
            viewport: viewport,
            offset: offset,
            zoom: zoom,
            overscan: overscan
        ) else {
            return Set(layout.placements.map(\.id))
        }
        return layout.visiblePlacementIDs(
            in: visibleRect,
            pinnedIDs: pinnedIDs
        )
    }

    static func visibleRect(
        mapSize: CGSize,
        viewport: CGSize,
        offset: CGSize,
        zoom: CGFloat,
        overscan: CGFloat = 320
    ) -> CGRect? {
        LeafspanMindMapViewportGeometry.visibleRect(
            mapSize: mapSize,
            viewport: viewport,
            offset: offset,
            zoom: zoom,
            overscan: overscan
        )
    }

    static func mapPoint(
        fromScreenPoint point: CGPoint,
        mapSize: CGSize,
        viewport: CGSize,
        offset: CGSize,
        zoom: CGFloat
    ) -> CGPoint? {
        LeafspanMindMapViewportGeometry.mapPoint(
            fromScreenPoint: point,
            mapSize: mapSize,
            viewport: viewport,
            offset: offset,
            zoom: zoom
        )
    }

    static func connectorIntersectsViewport(
        start: CGPoint,
        end: CGPoint,
        control1: CGPoint,
        control2: CGPoint,
        viewport: CGRect,
        lineWidth: CGFloat
    ) -> Bool {
        LeafspanMindMapViewportGeometry.connectorIntersectsViewport(
            start: start,
            end: end,
            control1: control1,
            control2: control2,
            viewport: viewport,
            lineWidth: lineWidth
        )
    }

    static func fittingViewport(
        placements: [MindMapPlacement],
        mapSize: CGSize,
        viewport: CGSize
    ) -> (zoom: CGFloat, offset: CGSize)? {
        LeafspanMindMapViewportGeometry.fittingViewport(
            placements: placements.map(sharedPlacement),
            mapSize: mapSize,
            viewport: viewport
        )
    }

    static func initialRootViewport(
        root: MindMapPlacement,
        visiblePlacements: [MindMapPlacement],
        mapSize: CGSize,
        viewport: CGSize
    ) -> (zoom: CGFloat, offset: CGSize) {
        LeafspanMindMapViewportGeometry.initialRootViewport(
            root: sharedPlacement(root),
            visiblePlacements: visiblePlacements.map(sharedPlacement),
            mapSize: mapSize,
            viewport: viewport
        )
    }

    static func isAtInitialRootViewport(
        root: MindMapPlacement,
        visiblePlacements: [MindMapPlacement],
        mapSize: CGSize,
        viewport: CGSize,
        zoom: CGFloat,
        offset: CGSize
    ) -> Bool {
        LeafspanMindMapViewportGeometry.isAtInitialRootViewport(
            root: sharedPlacement(root),
            visiblePlacements: visiblePlacements.map(sharedPlacement),
            mapSize: mapSize,
            viewport: viewport,
            zoom: zoom,
            offset: offset
        )
    }

    static func centeredOffset(
        for node: CGPoint,
        mapSize: CGSize,
        zoom: CGFloat
    ) -> CGSize {
        LeafspanMindMapViewportGeometry.centeredOffset(
            for: node,
            mapSize: mapSize,
            zoom: zoom
        )
    }

    static func offsetPreservingAnchor(
        _ offset: CGSize,
        from oldZoom: CGFloat,
        to newZoom: CGFloat,
        anchor: CGPoint,
        viewport: CGSize
    ) -> CGSize {
        LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            offset,
            from: oldZoom,
            to: newZoom,
            anchor: anchor,
            viewport: viewport
        )
    }

    private static func sharedPlacement(
        _ placement: MindMapPlacement
    ) -> LeafspanMindMapPlacementGeometry {
        .init(
            id: placement.id,
            parentID: placement.parentID,
            center: placement.center,
            size: placement.size
        )
    }
}

enum MindMapViewportRenderingPolicy {
    static let minimumInteractiveNodeZoom =
        LeafspanMindMapRenderingPolicy.minimumInteractiveNodeZoom
    static let maximumInteractiveNodeCount =
        LeafspanMindMapRenderingPolicy.maximumInteractiveNodeCount

    static func usesOverviewNodeRendering(
        zoom: CGFloat,
        visibleNodeCount: Int
    ) -> Bool {
        LeafspanMindMapRenderingPolicy.usesOverviewNodeRendering(
            zoom: zoom,
            visibleNodeCount: visibleNodeCount
        )
    }

    static func interactiveNodeIDs(
        visibleNodeIDs: Set<Int>,
        pinnedIDs: Set<Int>,
        zoom: CGFloat
    ) -> Set<Int> {
        LeafspanMindMapRenderingPolicy.interactiveNodeIDs(
            visibleNodeIDs: visibleNodeIDs,
            pinnedIDs: pinnedIDs,
            zoom: zoom
        )
    }
}

/// Prevents the initial `selectedID` / `mapContentVersion` updates emitted by a
/// document load from immediately overriding `focusOnRoot`'s opening overview.
struct MindMapInitialFocusGuard: Equatable {
    private var pendingInitialOpen = false
    private var contentVersion: Int?
    private var selectionID: Int?

    mutating func beginInitialOpen(selectionID: Int?) {
        pendingInitialOpen = true
        contentVersion = nil
        self.selectionID = selectionID
    }

    mutating func recordInitialFocus(contentVersion: Int, selectionID: Int?) {
        pendingInitialOpen = false
        self.contentVersion = contentVersion
        self.selectionID = selectionID
    }

    mutating func reset() {
        pendingInitialOpen = false
        contentVersion = nil
        selectionID = nil
    }

    mutating func shouldSuppressSelectionReveal(_ selected: Int?) -> Bool {
        if pendingInitialOpen { return true }
        guard let suppressed = selectionID else { return false }
        if selected == suppressed { return true }
        selectionID = nil
        contentVersion = nil
        return false
    }

    func shouldSuppressLayoutReveal(contentVersion version: Int, selectedID: Int? = nil, isEditing: Bool = false) -> Bool {
        if isEditing { return false }
        if pendingInitialOpen || contentVersion == version { return true }
        guard let suppressed = selectionID else { return false }
        return selectedID == suppressed
    }
}

/// A transparent, non-hit-testing receiver for macOS trackpad two-finger
/// scrolling and mouse-wheel panning. Node dragging/selection remain SwiftUI.
struct MindMapWheelCapture: NSViewRepresentable {
    let onScroll: (CGSize) -> Void

    static func contains(_ pointInWindow: NSPoint, in view: NSView, window: NSWindow) -> Bool {
        guard view.window === window else { return false }
        let screenPoint = window.convertPoint(toScreen: pointInWindow)
        return view.bounds.contains(view.convert(screenPoint, from: nil))
    }

    static func sanitizedScrollDelta(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseDeltas: Bool
    ) -> CGSize? {
        let multiplier: CGFloat = hasPreciseDeltas ? 1 : 16
        let width = deltaX * multiplier
        let height = deltaY * multiplier
        let safeWidth = width.isFinite ? width : 0
        let safeHeight = height.isFinite ? height : 0
        guard safeWidth != 0 || safeHeight != 0 else { return nil }
        return CGSize(width: safeWidth, height: safeHeight)
    }

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) {
        view.onScroll = onScroll
    }

    final class WheelView: NSView {
        var onScroll: (CGSize) -> Void = { _ in }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window,
                      event.window === window,
                      MindMapWheelCapture.contains(event.locationInWindow, in: self, window: window) else {
                    return event
                }
                if let delta = MindMapWheelCapture.sanitizedScrollDelta(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    hasPreciseDeltas: event.hasPreciseScrollingDeltas
                ) {
                    self.onScroll(delta)
                }
                // This event belongs to the hovered canvas, not a surrounding scroll view.
                return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
