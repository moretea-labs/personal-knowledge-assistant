import AppKit
import SwiftUI

/// Pure proportional scroll mapping math for Split mode (Editor <-> Preview).
enum SplitScrollMath {
    struct ScrollRange: Equatable {
        let minOriginY: CGFloat
        let maxOriginY: CGFloat
        let isFlipped: Bool

        var scrollableSpan: CGFloat {
            max(0, maxOriginY - minOriginY)
        }

        var isScrollable: Bool {
            scrollableSpan > 1
        }

        /// Normalized reading progress in [0, 1], where 0 is always the top of the
        /// document and 1 is always the bottom, regardless of AppKit coordinate flip.
        func progress(for originY: CGFloat) -> CGFloat? {
            guard isScrollable else { return nil }
            let clamped = min(max(minOriginY, originY), maxOriginY)
            let raw = (clamped - minOriginY) / scrollableSpan
            return isFlipped ? raw : (1 - raw)
        }

        func originY(for progress: CGFloat) -> CGFloat? {
            guard isScrollable else { return nil }
            let clampedProgress = min(max(0, progress), 1)
            let directed = isFlipped ? clampedProgress : (1 - clampedProgress)
            return min(max(minOriginY, minOriginY + directed * scrollableSpan), maxOriginY)
        }
    }

    static func scrollRange(
        documentMinY: CGFloat,
        documentHeight: CGFloat,
        viewportHeight: CGFloat,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 0,
        isFlipped: Bool = true
    ) -> ScrollRange {
        let minY = documentMinY - topInset
        let maxY = max(minY, documentMinY + documentHeight + bottomInset - viewportHeight)
        return ScrollRange(minOriginY: minY, maxOriginY: maxY, isFlipped: isFlipped)
    }

    static func targetOriginY(
        sourceOriginY: CGFloat,
        sourceRange: ScrollRange,
        targetRange: ScrollRange
    ) -> CGFloat? {
        guard let progress = sourceRange.progress(for: sourceOriginY) else { return nil }
        return targetRange.originY(for: progress)
    }

    static func targetOriginY(
        sourceOriginY: CGFloat,
        sourceContentHeight: CGFloat,
        sourceViewportHeight: CGFloat,
        targetContentHeight: CGFloat,
        targetViewportHeight: CGFloat
    ) -> CGFloat? {
        let sourceRange = scrollRange(
            documentMinY: 0,
            documentHeight: sourceContentHeight,
            viewportHeight: sourceViewportHeight,
            isFlipped: true
        )
        let targetRange = scrollRange(
            documentMinY: 0,
            documentHeight: targetContentHeight,
            viewportHeight: targetViewportHeight,
            isFlipped: true
        )
        return targetOriginY(
            sourceOriginY: sourceOriginY,
            sourceRange: sourceRange,
            targetRange: targetRange
        )
    }

    /// Suppresses boundsDidChange notifications caused by content layout reflow
    /// (e.g. live Markdown preview re-measuring while typing) where the clip view's
    /// scroll origin did not actually move.
    static func shouldSync(previousOriginY: CGFloat?, currentOriginY: CGFloat) -> Bool {
        guard let previousOriginY else {
            return abs(currentOriginY) >= 0.5
        }
        return abs(currentOriginY - previousOriginY) >= 0.5
    }
}

/// Native AppKit bidirectional scroll synchronizer for Markdown Split mode.
/// Operates directly on NSClipView / NSScrollView notifications without triggering SwiftUI
/// view re-evaluations, keeping 120Hz trackpad scrolling smooth and feedback-loop free.
@MainActor
final class SplitScrollSynchronizer {
    private enum Source {
        case editor
        case preview
    }

    var isEnabled = false {
        didSet {
            if !isEnabled {
                lastProgrammaticSyncTime = 0
                lastSyncSource = nil
                hasPerformedInitialAlignment = false
            } else if !oldValue {
                hasPerformedInitialAlignment = false
                alignInitialScrollIfReady()
            }
        }
    }

    private weak var editorScrollView: NSScrollView?
    private weak var previewScrollView: NSScrollView?
    private var editorObservers: [NSObjectProtocol] = []
    private var previewObservers: [NSObjectProtocol] = []
    private var isSyncing = false
    private var lastSyncSource: Source?
    private var lastProgrammaticSyncTime: TimeInterval = 0
    private var lastEditorOriginY: CGFloat?
    private var lastPreviewOriginY: CGFloat?
    private var hasPerformedInitialAlignment = false
    private var suppressSyncUntil: TimeInterval = 0

    func attachEditor(_ scrollView: NSScrollView?) {
        guard editorScrollView !== scrollView else {
            alignInitialScrollIfReady()
            return
        }
        removeObservers(&editorObservers)
        editorScrollView = scrollView
        lastEditorOriginY = scrollView?.contentView.bounds.origin.y
        hasPerformedInitialAlignment = false
        guard let scrollView else { return }
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        editorObservers.append(
            center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScroll(from: .editor, isLiveScroll: false)
                }
            }
        )
        editorObservers.append(
            center.addObserver(
                forName: NSScrollView.didLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScroll(from: .editor, isLiveScroll: true)
                }
            }
        )
        alignInitialScrollIfReady()
    }

    func attachPreview(_ scrollView: NSScrollView?) {
        guard previewScrollView !== scrollView else {
            alignInitialScrollIfReady()
            return
        }
        removeObservers(&previewObservers)
        previewScrollView = scrollView
        lastPreviewOriginY = scrollView?.contentView.bounds.origin.y
        hasPerformedInitialAlignment = false
        guard let scrollView else { return }
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        previewObservers.append(
            center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScroll(from: .preview, isLiveScroll: false)
                }
            }
        )
        previewObservers.append(
            center.addObserver(
                forName: NSScrollView.didLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScroll(from: .preview, isLiveScroll: true)
                }
            }
        )
        alignInitialScrollIfReady()
    }

    func detachAll() {
        removeObservers(&editorObservers)
        removeObservers(&previewObservers)
        editorScrollView = nil
        previewScrollView = nil
        isSyncing = false
        lastSyncSource = nil
        lastProgrammaticSyncTime = 0
        lastEditorOriginY = nil
        lastPreviewOriginY = nil
        hasPerformedInitialAlignment = false
        suppressSyncUntil = 0
    }

    /// Briefly pauses bidirectional scroll mirroring (e.g. during programmatic outline jumps
    /// that position both Editor and Preview independently) so neither pane yanks the other.
    func suppressSync(for duration: TimeInterval) {
        let target = ProcessInfo.processInfo.systemUptime + max(0, duration)
        if target > suppressSyncUntil {
            suppressSyncUntil = target
        }
    }

    private func removeObservers(_ observers: inout [NSObjectProtocol]) {
        let center = NotificationCenter.default
        observers.forEach(center.removeObserver)
        observers.removeAll()
    }

    private func scrollRange(for scrollView: NSScrollView) -> SplitScrollMath.ScrollRange? {
        let clipView = scrollView.contentView
        let docRect = clipView.documentRect
        guard docRect.height > 0, clipView.bounds.height > 0 else { return nil }
        let insets = scrollView.contentInsets
        return SplitScrollMath.scrollRange(
            documentMinY: docRect.minY,
            documentHeight: docRect.height,
            viewportHeight: clipView.bounds.height,
            topInset: insets.top,
            bottomInset: insets.bottom,
            isFlipped: clipView.isFlipped
        )
    }

    /// When entering Split mode with both panes attached, align the pane that is still
    /// at the top to the pane that already has a restored scroll offset.
    private func alignInitialScrollIfReady() {
        guard isEnabled, !hasPerformedInitialAlignment,
              let editorSV = editorScrollView,
              let previewSV = previewScrollView,
              let editorRange = scrollRange(for: editorSV),
              let previewRange = scrollRange(for: previewSV) else { return }

        hasPerformedInitialAlignment = true
        let editorOriginY = editorSV.contentView.bounds.origin.y
        let previewOriginY = previewSV.contentView.bounds.origin.y
        let editorProgress = editorRange.progress(for: editorOriginY) ?? 0
        let previewProgress = previewRange.progress(for: previewOriginY) ?? 0

        if editorProgress > 0.01 && previewProgress <= 0.01 {
            applyScroll(from: .editor, sourceSV: editorSV, targetSV: previewSV,
                        sourceOriginY: editorOriginY, sourceRange: editorRange, targetRange: previewRange)
        } else if previewProgress > 0.01 && editorProgress <= 0.01 {
            applyScroll(from: .preview, sourceSV: previewSV, targetSV: editorSV,
                        sourceOriginY: previewOriginY, sourceRange: previewRange, targetRange: editorRange)
        }
    }

    private func handleScroll(from source: Source, isLiveScroll: Bool) {
        guard isEnabled, !isSyncing else { return }
        if ProcessInfo.processInfo.systemUptime < suppressSyncUntil {
            if let sv = (source == .editor ? editorScrollView : previewScrollView) {
                let y = sv.contentView.bounds.origin.y
                if source == .editor { lastEditorOriginY = y } else { lastPreviewOriginY = y }
            }
            return
        }

        let sourceSV = source == .editor ? editorScrollView : previewScrollView
        let targetSV = source == .editor ? previewScrollView : editorScrollView
        guard let sourceSV, let targetSV else { return }

        let sourceClip = sourceSV.contentView
        let currentSourceY = sourceClip.bounds.origin.y
        let previousSourceY = source == .editor ? lastEditorOriginY : lastPreviewOriginY

        // boundsDidChange and didLiveScroll are commonly emitted for the same
        // trackpad frame. Deduplicate by actual origin movement for both paths.
        // Live-scroll still bypasses the 50ms opposite-pane echo suppression
        // below, so direct user input can immediately reclaim scroll ownership.
        guard SplitScrollMath.shouldSync(
            previousOriginY: previousSourceY,
            currentOriginY: currentSourceY
        ) else {
            return
        }

        if source == .editor {
            lastEditorOriginY = currentSourceY
        } else {
            lastPreviewOriginY = currentSourceY
        }

        let now = ProcessInfo.processInfo.systemUptime
        // Ignore echoed bounds notifications from the opposite pane within 50ms,
        // unless the user is actively live-scrolling the opposite pane.
        if !isLiveScroll,
           let lastSource = lastSyncSource,
           lastSource != source,
           (now - lastProgrammaticSyncTime) < 0.05 {
            return
        }

        guard let sourceRange = scrollRange(for: sourceSV),
              let targetRange = scrollRange(for: targetSV) else { return }

        applyScroll(
            from: source,
            sourceSV: sourceSV,
            targetSV: targetSV,
            sourceOriginY: currentSourceY,
            sourceRange: sourceRange,
            targetRange: targetRange
        )
    }

    private func applyScroll(
        from source: Source,
        sourceSV: NSScrollView,
        targetSV: NSScrollView,
        sourceOriginY: CGFloat,
        sourceRange: SplitScrollMath.ScrollRange,
        targetRange: SplitScrollMath.ScrollRange
    ) {
        guard let targetY = SplitScrollMath.targetOriginY(
            sourceOriginY: sourceOriginY,
            sourceRange: sourceRange,
            targetRange: targetRange
        ) else { return }

        let targetClip = targetSV.contentView
        let proposedOrigin = NSPoint(x: targetClip.bounds.origin.x, y: targetY)
        let constrainedOrigin = targetClip.constrainBoundsRect(
            NSRect(origin: proposedOrigin, size: targetClip.bounds.size)
        ).origin

        guard abs(constrainedOrigin.y - targetClip.bounds.origin.y) >= 0.5 else { return }

        isSyncing = true
        lastSyncSource = source
        lastProgrammaticSyncTime = ProcessInfo.processInfo.systemUptime
        if source == .editor {
            lastPreviewOriginY = constrainedOrigin.y
        } else {
            lastEditorOriginY = constrainedOrigin.y
        }
        targetClip.scroll(to: constrainedOrigin)
        targetSV.reflectScrolledClipView(targetClip)
        isSyncing = false
    }
}

/// Zero-overhead invisible probe that resolves its enclosing NSScrollView reliably,
/// including when SwiftUI finishes attaching the hosting view on the next runloop turn.
struct EnclosingScrollViewProbe: NSViewRepresentable {
    let onResolve: (NSScrollView) -> Void

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onResolve = onResolve
        nsView.resolveIfNeeded()
    }

    final class ProbeNSView: NSView {
        var onResolve: ((NSScrollView) -> Void)?
        private weak var resolvedScrollView: NSScrollView?
        private var scheduledDeferredResolve = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolveIfNeeded()
            scheduleDeferredResolveIfNeeded()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            resolveIfNeeded()
            scheduleDeferredResolveIfNeeded()
        }

        private func scheduleDeferredResolveIfNeeded() {
            guard resolvedScrollView == nil, !scheduledDeferredResolve, window != nil else { return }
            scheduledDeferredResolve = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduledDeferredResolve = false
                self.resolveIfNeeded()
            }
        }

        func resolveIfNeeded() {
            guard let scrollView = findEnclosingScrollView(),
                  scrollView !== resolvedScrollView else { return }
            resolvedScrollView = scrollView
            onResolve?(scrollView)
        }

        private func findEnclosingScrollView() -> NSScrollView? {
            if let direct = enclosingScrollView { return direct }
            var cursor = superview
            while let current = cursor {
                if let sv = current as? NSScrollView { return sv }
                cursor = current.superview
            }
            return nil
        }
    }
}

/// Zero-overhead invisible probe attached beside a SwiftUI TextEditor to locate
/// its owning NSTextView and NSScrollView directly within the local view subtree,
/// without depending on NSApp.keyWindow or fragile fixed delays.
struct EditorTextViewProbe: NSViewRepresentable {
    let onResolve: (NSTextView, NSScrollView) -> Void

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onResolve = onResolve
        nsView.resolveIfNeeded()
    }

    final class ProbeNSView: NSView {
        var onResolve: ((NSTextView, NSScrollView) -> Void)?
        private weak var resolvedTextView: NSTextView?
        private weak var resolvedScrollView: NSScrollView?
        private weak var resolvedWindow: NSWindow?
        private var scheduledDeferredResolve = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                resolvedWindow = nil
            }
            resolveIfNeeded()
            scheduleDeferredResolveIfNeeded()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            resolveIfNeeded()
            scheduleDeferredResolveIfNeeded()
        }

        override func layout() {
            super.layout()
            resolveIfNeeded()
        }

        private func scheduleDeferredResolveIfNeeded() {
            guard (resolvedTextView == nil || resolvedWindow == nil), !scheduledDeferredResolve, window != nil else { return }
            scheduledDeferredResolve = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduledDeferredResolve = false
                self.resolveIfNeeded()
            }
        }

        func resolveIfNeeded() {
            guard let textView = findLocalEditableTextView(),
                  let scrollView = textView.enclosingScrollView else { return }
            let attachedWindow = textView.window
            if attachedWindow == nil {
                resolvedWindow = nil
            }
            let needsWindowAttachResolve = attachedWindow != nil && attachedWindow !== resolvedWindow
            guard textView !== resolvedTextView || scrollView !== resolvedScrollView || needsWindowAttachResolve else { return }
            resolvedTextView = textView
            resolvedScrollView = scrollView
            resolvedWindow = attachedWindow
            onResolve?(textView, scrollView)
        }

        private func findLocalEditableTextView() -> NSTextView? {
            // Walk up a few ancestors (SwiftUI wraps TextEditor and its background in sibling views)
            // and search the smallest ancestor that contains an editable NSTextView.
            var cursor = superview
            for _ in 0..<6 {
                guard let container = cursor else { break }
                if let match = firstEditableTextView(in: container) {
                    return match
                }
                cursor = container.superview
            }
            return nil
        }

        private func firstEditableTextView(in view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView,
               textView.isEditable,
               !textView.isFieldEditor {
                return textView
            }
            for subview in view.subviews {
                if let match = firstEditableTextView(in: subview) {
                    return match
                }
            }
            return nil
        }
    }
}
