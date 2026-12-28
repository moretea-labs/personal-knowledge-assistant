import AppKit

@MainActor
enum LeafspanScrollChrome {
    static func apply(to scrollView: NSScrollView) {
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        if !scrollView.hasHorizontalScroller, scrollView.horizontalScrollElasticity != .none {
            scrollView.horizontalScrollElasticity = .none
        }

        if scrollView.hasVerticalScroller {
            installScroller(in: scrollView, vertical: true)
        }
        if scrollView.hasHorizontalScroller {
            installScroller(in: scrollView, vertical: false)
        }
        // Re-assert overlay style after installing custom scrollers so AppKit never
        // falls back to legacy scrollers that steal clipView width and cause layout loops.
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
    }

    private static func installScroller(in scrollView: NSScrollView, vertical: Bool) {
        let current = vertical ? scrollView.verticalScroller : scrollView.horizontalScroller
        if let existing = current as? LeafspanOverlayScroller {
            if existing.scrollerStyle != .overlay {
                existing.scrollerStyle = .overlay
            }
            return
        }

        let replacement = LeafspanOverlayScroller(frame: current?.frame ?? .zero)
        replacement.controlSize = .small
        replacement.scrollerStyle = .overlay
        replacement.knobStyle = .default

        if vertical {
            scrollView.verticalScroller = replacement
        } else {
            scrollView.horizontalScroller = replacement
        }
    }
}

private final class LeafspanOverlayScroller: NSScroller {
    /// Required by AppKit whenever a custom `NSScroller` overrides `drawKnob` / `drawKnobSlot`;
    /// otherwise AppKit silently downgrades the owning `NSScrollView` to `.legacy` scroller style,
    /// which resizes `NSClipView` width whenever the scrollbar shows/hides and triggers infinite
    /// TextKit re-layout loops in `NSTextView`.
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    private let verticalMaximumLength: CGFloat = 54
    private let horizontalMaximumLength: CGFloat = 64
    private let visualThickness: CGFloat = 3

    override func drawKnob() {
        let rawRect = rect(for: .knob)
        guard rawRect.width > 0, rawRect.height > 0 else { return }

        let vertical = bounds.height >= bounds.width
        var visualRect = rawRect

        if vertical {
            let length = min(rawRect.height, verticalMaximumLength)
            visualRect.origin.y += (rawRect.height - length) / 2
            visualRect.size.height = length
            let thickness = min(visualThickness, rawRect.width)
            visualRect.origin.x += (rawRect.width - thickness) / 2
            visualRect.size.width = thickness
        } else {
            let length = min(rawRect.width, horizontalMaximumLength)
            visualRect.origin.x += (rawRect.width - length) / 2
            visualRect.size.width = length
            let thickness = min(visualThickness, rawRect.height)
            visualRect.origin.y += (rawRect.height - thickness) / 2
            visualRect.size.height = thickness
        }

        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let alpha: CGFloat
        if isHighlighted {
            alpha = dark ? 0.42 : 0.30
        } else {
            alpha = dark ? 0.27 : 0.18
        }

        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(
            roundedRect: visualRect,
            xRadius: visualThickness / 2,
            yRadius: visualThickness / 2
        ).fill()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Leafspan keeps the track visually transparent. The thumb alone communicates position.
    }
}
