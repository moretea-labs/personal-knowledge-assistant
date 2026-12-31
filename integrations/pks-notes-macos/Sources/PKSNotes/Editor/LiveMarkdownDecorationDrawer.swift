import AppKit

/// Draws non-textual Markdown block and inline decorations behind `LiveMarkdownNSTextView`:
/// rounded code cards, inline code pills, tinted blockquote cards + bars, H2 ornaments,
/// horizontal rules, bullet dots, and task checkboxes.
enum LiveMarkdownDecorationDrawer {
    static func drawDecorations(
        in rect: NSRect,
        visibleCharRange: NSRange,
        activeDecorations: LiveMarkdownDecorationFlags,
        textView: NSTextView
    ) {
        guard let textStorage = textView.textStorage,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              textStorage.length > 0 else { return }
        let origin = textView.textContainerOrigin

        if activeDecorations.contains(.codeBlockCards) {
            drawCodeBlockCards(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.inlineCodePills) {
            drawInlineCodePills(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.blockquoteBars) {
            drawBlockquoteBars(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.headingDecorations) {
            drawHeadingOrnaments(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.horizontalRules) {
            drawHorizontalRules(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.bulletMarkers) {
            drawBulletMarkers(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
        if activeDecorations.contains(.taskCheckboxes) {
            drawTaskCheckboxes(in: rect, visibleCharRange: visibleCharRange, textStorage: textStorage, layoutManager: layoutManager, textContainer: textContainer, origin: origin)
        }
    }

    static func inlineCodePillRects(
        forGlyphRange glyphRange: NSRange,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) -> [NSRect] {
        var rects: [NSRect] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, fragmentGlyphRange, _ in
            let clipped = NSIntersectionRange(glyphRange, fragmentGlyphRange)
            guard clipped.length > 0 else { return }
            let fragmentBounds = layoutManager.boundingRect(forGlyphRange: clipped, in: textContainer)
            let tightRect = fragmentBounds.intersection(usedRect)
            let sourceRect = tightRect.isNull ? fragmentBounds : tightRect
            guard sourceRect.width > 0.5, sourceRect.height > 0.5 else { return }
            rects.append(NSRect(
                x: origin.x + sourceRect.minX - 2.5,
                y: origin.y + sourceRect.minY - 0.5,
                width: sourceRect.width + 5.0,
                height: sourceRect.height + 1.0
            ))
        }
        return rects
    }

    private static func drawCodeBlockCards(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let padding = textContainer.lineFragmentPadding
        let cardWidth = max(0, textContainer.containerSize.width - padding * 2)
        guard cardWidth > 0 else { return }

        var lastDrawnEnd = -1
        textStorage.enumerateAttribute(.leafspanCodeBlockBackground, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let fillColor = value as? NSColor, attrRange.length > 0 else { return }
            var effective = NSRange(location: 0, length: 0)
            _ = textStorage.attribute(.leafspanCodeBlockBackground, at: attrRange.location, longestEffectiveRange: &effective, in: fullRange)
            guard effective.length > 0, NSMaxRange(effective) > lastDrawnEnd else { return }
            lastDrawnEnd = NSMaxRange(effective)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: effective, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager) else { return }
            let cardRect = NSRect(
                x: origin.x + padding,
                y: origin.y + span.minY - 4,
                width: cardWidth,
                height: (span.maxY - span.minY) + 8
            )
            guard cardRect.intersects(rect) else { return }
            let cornerRadius = (textStorage.attribute(.leafspanCodeBlockCornerRadius, at: effective.location, effectiveRange: nil) as? CGFloat) ?? 8
            let path = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
            fillColor.setFill()
            path.fill()
            let strokeColor = fillColor.blended(withFraction: 0.12, of: .labelColor) ?? fillColor
            strokeColor.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }
    }

    private static func drawInlineCodePills(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        textStorage.enumerateAttribute(.leafspanInlineCodeBackground, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let fillColor = value as? NSColor, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let borderColor = textStorage.attribute(.leafspanInlineCodeBorder, at: attrRange.location, effectiveRange: nil) as? NSColor
            for pillRect in inlineCodePillRects(
                forGlyphRange: glyphRange,
                layoutManager: layoutManager,
                textContainer: textContainer,
                origin: origin
            ) where pillRect.intersects(rect) {
                let path = NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4)
                fillColor.setFill()
                path.fill()
                if let borderColor {
                    borderColor.setStroke()
                    path.lineWidth = 1
                    path.stroke()
                }
            }
        }
    }

    private static func drawBlockquoteBars(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let padding = textContainer.lineFragmentPadding
        let cardWidth = max(0, textContainer.containerSize.width - padding * 2)
        var lastDrawnEnd = -1
        textStorage.enumerateAttribute(.leafspanBlockquoteBar, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let bar = value as? LiveMarkdownBlockquoteBar, attrRange.length > 0 else { return }
            var effective = NSRange(location: 0, length: 0)
            _ = textStorage.attribute(.leafspanBlockquoteBar, at: attrRange.location, longestEffectiveRange: &effective, in: fullRange)
            guard effective.length > 0, NSMaxRange(effective) > lastDrawnEnd else { return }
            lastDrawnEnd = NSMaxRange(effective)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: effective, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager) else { return }
            if let cardColor = bar.backgroundColor, cardWidth > 0 {
                let cardRect = NSRect(
                    x: origin.x + padding,
                    y: origin.y + span.minY - 3,
                    width: cardWidth,
                    height: (span.maxY - span.minY) + 6
                )
                if cardRect.intersects(rect) {
                    cardColor.setFill()
                    NSBezierPath(roundedRect: cardRect, xRadius: bar.cornerRadius, yRadius: bar.cornerRadius).fill()
                }
            }
            let yMin = origin.y + span.minY + 1
            let height = max(10, (span.maxY - span.minY) - 2)
            let barWidth = max(1.5, bar.width)
            bar.color.setFill()
            for level in 0..<max(1, bar.depth) {
                let barRect = NSRect(
                    x: origin.x + padding + 4 + CGFloat(level) * max(8, bar.inset),
                    y: yMin,
                    width: barWidth,
                    height: height
                )
                guard barRect.intersects(rect) else { continue }
                NSBezierPath(roundedRect: barRect, xRadius: barWidth * 0.5, yRadius: barWidth * 0.5).fill()
            }
        }
    }

    private static func drawHeadingOrnaments(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        let padding = textContainer.lineFragmentPadding
        let width = max(0, textContainer.containerSize.width - padding * 2)
        guard width > 0 else { return }

        textStorage.enumerateAttribute(.leafspanHeadingDecoration, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let deco = value as? LiveMarkdownHeadingDecoration, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager) else { return }
            switch deco.style {
            case .none:
                break
            case .underlined:
                let y = floor(origin.y + span.maxY + 4) + 0.5
                let ruleRect = NSRect(x: origin.x + padding, y: y, width: width, height: 1)
                guard ruleRect.insetBy(dx: 0, dy: -2).intersects(rect) else { return }
                deco.color.setFill()
                NSBezierPath(rect: ruleRect).fill()
            case .accentBar:
                let barHeight = max(14, (span.maxY - span.minY) - 4)
                let barRect = NSRect(x: origin.x + padding + 1, y: origin.y + span.minY + 2, width: 4, height: barHeight)
                guard barRect.insetBy(dx: -2, dy: -2).intersects(rect) else { return }
                deco.color.setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 2, yRadius: 2).fill()
            }
        }
    }

    private static func drawHorizontalRules(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        let padding = textContainer.lineFragmentPadding
        let width = max(0, textContainer.containerSize.width - padding * 2)
        guard width > 0 else { return }

        textStorage.enumerateAttribute(.leafspanHorizontalRule, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let color = value as? NSColor, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager) else { return }
            let y = floor(origin.y + (span.minY + span.maxY) * 0.5) + 0.5
            let ruleRect = NSRect(x: origin.x + padding, y: y, width: width, height: 1)
            guard ruleRect.insetBy(dx: 0, dy: -2).intersects(rect) else { return }
            color.setFill()
            NSBezierPath(rect: ruleRect).fill()
        }
    }

    private static func drawBulletMarkers(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        let padding = textContainer.lineFragmentPadding
        let nsText = textStorage.string as NSString

        textStorage.enumerateAttribute(.leafspanBulletMarker, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let marker = value as? LiveMarkdownBulletMarker, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.length > 0, glyphRange.location < layoutManager.numberOfGlyphs else { return }
            let firstLineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            guard firstLineRect.height > 0 else { return }
            let lineHeight = LiveMarkdownBulletGeometry.contentLineHeight(after: attrRange, in: textStorage, nsText: nsText)
            let dotRect = LiveMarkdownBulletGeometry.bulletDotRect(
                firstLineRect: firstLineRect,
                origin: origin,
                padding: padding,
                level: marker.level,
                contentLineHeight: lineHeight
            )
            guard dotRect.insetBy(dx: -4, dy: -4).intersects(rect) else { return }
            if marker.level == 0 {
                marker.color.withAlphaComponent(0.88).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            } else if marker.level == 1 {
                let path = NSBezierPath(ovalIn: dotRect)
                path.lineWidth = 1.2
                marker.color.withAlphaComponent(0.82).setStroke()
                path.stroke()
            } else {
                marker.color.withAlphaComponent(0.78).setFill()
                NSBezierPath(roundedRect: dotRect, xRadius: 1.0, yRadius: 1.0).fill()
            }
        }
    }

    private static func drawTaskCheckboxes(
        in rect: NSRect,
        visibleCharRange: NSRange,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) {
        textStorage.enumerateAttribute(.leafspanTaskCheckbox, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let box = value as? LiveMarkdownTaskCheckbox, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let bounding = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            guard bounding.height > 0 else { return }
            let side: CGFloat = 14
            let boxRect = NSRect(
                x: origin.x + bounding.minX + max(0, (bounding.width - side) * 0.35),
                y: origin.y + bounding.minY + (bounding.height - side) * 0.52,
                width: side,
                height: side
            )
            guard boxRect.insetBy(dx: -2, dy: -2).intersects(rect) else { return }
            let rounded = NSBezierPath(roundedRect: boxRect, xRadius: 3.5, yRadius: 3.5)
            if box.checked {
                box.accentColor.setFill()
                rounded.fill()
                let check = NSBezierPath()
                check.move(to: NSPoint(x: boxRect.minX + 3.4, y: boxRect.minY + 7.2))
                check.line(to: NSPoint(x: boxRect.minX + 6.0, y: boxRect.minY + 9.9))
                check.line(to: NSPoint(x: boxRect.minX + 10.7, y: boxRect.minY + 4.3))
                check.lineWidth = 1.65
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor.white.setStroke()
                check.stroke()
            } else {
                rounded.lineWidth = 1.35
                box.mutedColor.withAlphaComponent(0.75).setStroke()
                rounded.stroke()
            }
        }
    }
}
