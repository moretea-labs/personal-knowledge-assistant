import UIKit

extension NSAttributedString.Key {
    static let leafspanIPadBulletMarker = NSAttributedString.Key("leafspan.ipad.liveMarkdown.bulletMarker")
    static let leafspanIPadTaskCheckbox = NSAttributedString.Key("leafspan.ipad.liveMarkdown.taskCheckbox")
    static let leafspanIPadBlockquoteBar = NSAttributedString.Key("leafspan.ipad.liveMarkdown.blockquoteBar")
    static let leafspanIPadHorizontalRule = NSAttributedString.Key("leafspan.ipad.liveMarkdown.horizontalRule")
    static let leafspanIPadCodeBlockBackground = NSAttributedString.Key("leafspan.ipad.liveMarkdown.codeBlockBackground")
    static let leafspanIPadCodeBlockCornerRadius = NSAttributedString.Key("leafspan.ipad.liveMarkdown.codeBlockCornerRadius")
    static let leafspanIPadInlineCodeBackground = NSAttributedString.Key("leafspan.ipad.liveMarkdown.inlineCodeBackground")
    static let leafspanIPadInlineCodeBorder = NSAttributedString.Key("leafspan.ipad.liveMarkdown.inlineCodeBorder")
    static let leafspanIPadHeadingDecoration = NSAttributedString.Key("leafspan.ipad.liveMarkdown.headingDecoration")
}

final class IPadLiveMarkdownHeadingDecoration: NSObject {
    let style: IPadHeadingRuleStyle
    let color: UIColor

    init(style: IPadHeadingRuleStyle, color: UIColor) {
        self.style = style
        self.color = color
    }
}

final class IPadLiveMarkdownTaskCheckbox: NSObject {
    let checked: Bool
    let accentColor: UIColor
    let mutedColor: UIColor

    init(checked: Bool, accentColor: UIColor, mutedColor: UIColor) {
        self.checked = checked
        self.accentColor = accentColor
        self.mutedColor = mutedColor
    }
}

final class IPadLiveMarkdownBulletMarker: NSObject {
    let level: Int
    let color: UIColor

    init(level: Int, color: UIColor) {
        self.level = level
        self.color = color
    }
}

final class IPadLiveMarkdownBlockquoteBar: NSObject {
    let depth: Int
    let color: UIColor
    let backgroundColor: UIColor?
    let width: CGFloat
    let cornerRadius: CGFloat
    let inset: CGFloat

    init(
        depth: Int,
        color: UIColor,
        backgroundColor: UIColor? = nil,
        width: CGFloat = 2.5,
        cornerRadius: CGFloat = 7,
        inset: CGFloat = 14
    ) {
        self.depth = depth
        self.color = color
        self.backgroundColor = backgroundColor
        self.width = width
        self.cornerRadius = cornerRadius
        self.inset = inset
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? IPadLiveMarkdownBlockquoteBar else { return false }
        return depth == other.depth
            && color == other.color
            && backgroundColor == other.backgroundColor
            && width == other.width
            && cornerRadius == other.cornerRadius
            && inset == other.inset
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(depth)
        hasher.combine(color)
        hasher.combine(backgroundColor)
        hasher.combine(width)
        hasher.combine(cornerRadius)
        hasher.combine(inset)
        return hasher.finalize()
    }
}

/// Lossless TextKit 1 layout manager for iOS/iPadOS live Markdown decorations.
/// Draws bullet dots, blockquote vertical bars, and horizontal rules without
/// mutating underlying UTF-16 text (safe for CJK IME and Apple Pencil Scribble).
final class IPadLiveMarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)

        guard let storage = textStorage,
              let ctx = UIGraphicsGetCurrentContext() else {
            return
        }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0, NSMaxRange(charRange) <= storage.length else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }

        drawBlockquoteBackgroundCards(in: charRange, storage: storage, origin: origin, context: ctx)
        drawCodeBlockCards(in: charRange, storage: storage, origin: origin, context: ctx)
        drawInlineCodePills(in: charRange, storage: storage, origin: origin, context: ctx)
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)

        guard let storage = textStorage,
              let ctx = UIGraphicsGetCurrentContext() else {
            return
        }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0, NSMaxRange(charRange) <= storage.length else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }

        var cachedNS: NSString?
        let resolveNS: () -> NSString = {
            if let existing = cachedNS { return existing }
            let bridged = storage.string as NSString
            cachedNS = bridged
            return bridged
        }

        drawBulletMarkers(in: charRange, storage: storage, origin: origin, context: ctx, nsProvider: resolveNS)
        drawTaskCheckboxes(in: charRange, storage: storage, origin: origin, context: ctx, nsProvider: resolveNS)
        drawBlockquoteBars(in: charRange, storage: storage, origin: origin, context: ctx)
        drawHeadingOrnaments(in: charRange, storage: storage, origin: origin, context: ctx)
        drawHorizontalRules(in: charRange, storage: storage, origin: origin, context: ctx)
    }

    private func drawInlineCodePills(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        storage.enumerateAttribute(.leafspanIPadInlineCodeBackground, in: charRange, options: []) { value, attrRange, _ in
            guard let color = value as? UIColor else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let borderColor = storage.attribute(.leafspanIPadInlineCodeBorder, at: attrRange.location, effectiveRange: nil) as? UIColor
            self.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { rect, _ in
                let pillRect = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -1)
                let path = UIBezierPath(roundedRect: pillRect, cornerRadius: 4)
                ctx.setFillColor(color.cgColor)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
                if let borderColor {
                    ctx.setStrokeColor(borderColor.cgColor)
                    ctx.setLineWidth(1)
                    ctx.addPath(path.cgPath)
                    ctx.strokePath()
                }
            }
        }
    }

    private func drawCodeBlockCards(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        storage.enumerateAttribute(.leafspanIPadCodeBlockBackground, in: charRange, options: []) { value, attrRange, _ in
            guard let color = value as? UIColor else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let cornerRadius = (storage.attribute(.leafspanIPadCodeBlockCornerRadius, at: attrRange.location, effectiveRange: nil) as? CGFloat) ?? 8
            var rect = self.boundingRect(forGlyphRange: glyphRange, in: container)
            let cardWidth = max(rect.width, container.size.width)
            rect = CGRect(
                x: origin.x,
                y: origin.y + rect.minY - 2,
                width: cardWidth,
                height: rect.height + 4
            )
            let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
            ctx.setFillColor(color.cgColor)
            ctx.addPath(path.cgPath)
            ctx.fillPath()
        }
    }

    static func taskCheckboxRect(
        glyphRect: CGRect,
        firstLineRect: CGRect,
        origin: CGPoint,
        textLineHeight: CGFloat? = nil,
        baselineOffsetInLine: CGFloat? = nil,
        capHeight: CGFloat? = nil
    ) -> CGRect {
        let side: CGFloat = 15.0
        let centerY: CGFloat
        if let baselineOffsetInLine, let capHeight, capHeight > 0 {
            centerY = origin.y + firstLineRect.minY + baselineOffsetInLine - capHeight * 0.45
        } else {
            let visibleHeight = textLineHeight.map { min(firstLineRect.height, max(side, $0)) } ?? firstLineRect.height
            centerY = origin.y + firstLineRect.minY + visibleHeight / 2
        }
        return CGRect(
            x: origin.x + glyphRect.minX + max(0, (glyphRect.width - side) / 2),
            y: centerY - side / 2,
            width: side,
            height: side
        )
    }

    func firstContentSample(
        after attrRange: NSRange,
        in storage: NSTextStorage,
        ns: NSString
    ) -> (index: Int, font: UIFont?, baselineOffsetInLine: CGFloat?) {
        guard storage.length > 0 else { return (0, nil, nil) }
        var sampleIndex = min(NSMaxRange(attrRange), max(0, storage.length - 1))
        var resolvedFont: UIFont?
        while sampleIndex < storage.length {
            let ch = ns.character(at: sampleIndex)
            if ch == 10 || ch == 13 {
                break
            }
            if ch == 32 || ch == 9 {
                sampleIndex += 1
                continue
            }
            if let font = storage.attribute(.font, at: sampleIndex, effectiveRange: nil) as? UIFont,
               font.pointSize >= 1.0 {
                resolvedFont = font
                break
            }
            sampleIndex += 1
        }
        guard let font = resolvedFont else {
            return (sampleIndex, nil, nil)
        }
        let glyphIndex = glyphIndexForCharacter(at: sampleIndex)
        let baselineOffset = (glyphIndex != NSNotFound && glyphIndex < numberOfGlyphs)
            ? location(forGlyphAt: glyphIndex).y
            : nil
        return (sampleIndex, font, baselineOffset)
    }

    private func drawTaskCheckboxes(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext,
        nsProvider: () -> NSString
    ) {
        storage.enumerateAttribute(.leafspanIPadTaskCheckbox, in: charRange, options: []) { value, attrRange, _ in
            guard let box = value as? IPadLiveMarkdownTaskCheckbox else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let glyphRect = self.boundingRect(forGlyphRange: glyphRange, in: container)
            let firstLineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let sample = self.firstContentSample(after: attrRange, in: storage, ns: nsProvider())
            let boxRect = Self.taskCheckboxRect(
                glyphRect: glyphRect,
                firstLineRect: firstLineRect,
                origin: origin,
                textLineHeight: sample.font?.lineHeight,
                baselineOffsetInLine: sample.baselineOffsetInLine,
                capHeight: sample.font?.capHeight
            )
            let rounded = UIBezierPath(roundedRect: boxRect, cornerRadius: 4.0)

            if box.checked {
                ctx.setFillColor(box.accentColor.cgColor)
                ctx.addPath(rounded.cgPath)
                ctx.fillPath()

                let check = UIBezierPath()
                check.move(to: CGPoint(x: boxRect.minX + 3.6, y: boxRect.midY + 0.2))
                check.addLine(to: CGPoint(x: boxRect.minX + 6.4, y: boxRect.maxY - 3.6))
                check.addLine(to: CGPoint(x: boxRect.maxX - 3.4, y: boxRect.minY + 4.0))
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(1.75)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(check.cgPath)
                ctx.strokePath()
            } else {
                ctx.setStrokeColor(box.mutedColor.withAlphaComponent(0.65).cgColor)
                ctx.setLineWidth(1.35)
                ctx.addPath(rounded.cgPath)
                ctx.strokePath()
            }
        }
    }

    static func bulletDotRect(
        firstLineRect: CGRect,
        origin: CGPoint,
        level: Int,
        textLineHeight: CGFloat? = nil,
        baselineOffsetInLine: CGFloat? = nil,
        capHeight: CGFloat? = nil
    ) -> CGRect {
        let dotSize: CGFloat = level == 0 ? 6.0 : 5.0
        let centerY: CGFloat
        if let baselineOffsetInLine, let capHeight, capHeight > 0 {
            centerY = origin.y + firstLineRect.minY + baselineOffsetInLine - capHeight * 0.45
        } else {
            let visibleHeight = textLineHeight.map { min(firstLineRect.height, max(dotSize, $0)) } ?? firstLineRect.height
            centerY = origin.y + firstLineRect.minY + visibleHeight / 2
        }
        let dotX = origin.x + 11.0 + CGFloat(max(0, level)) * 18.0
        return CGRect(
            x: dotX - dotSize / 2,
            y: centerY - dotSize / 2,
            width: dotSize,
            height: dotSize
        )
    }

    static func horizontalRuleEndpoints(originX: CGFloat, containerWidth: CGFloat) -> (startX: CGFloat, endX: CGFloat) {
        let startX = originX + 4
        let endX = max(startX + 40, originX + containerWidth - 4)
        return (startX, endX)
    }

    private func drawBulletMarkers(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext,
        nsProvider: () -> NSString
    ) {
        storage.enumerateAttribute(.leafspanIPadBulletMarker, in: charRange, options: []) { value, attrRange, _ in
            guard let marker = value as? IPadLiveMarkdownBulletMarker else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0 else {
                return
            }
            let sample = self.firstContentSample(after: attrRange, in: storage, ns: nsProvider())
            let firstLineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let dotRect = Self.bulletDotRect(
                firstLineRect: firstLineRect,
                origin: origin,
                level: marker.level,
                textLineHeight: sample.font?.lineHeight,
                baselineOffsetInLine: sample.baselineOffsetInLine,
                capHeight: sample.font?.capHeight
            )

            ctx.setFillColor(marker.color.cgColor)
            ctx.setStrokeColor(marker.color.cgColor)
            ctx.setLineWidth(1.25)

            switch marker.level % 3 {
            case 0:
                ctx.fillEllipse(in: dotRect)
            case 1:
                ctx.strokeEllipse(in: dotRect)
            default:
                let sq = UIBezierPath(roundedRect: dotRect, cornerRadius: 1.0)
                ctx.addPath(sq.cgPath)
                ctx.fillPath()
            }
        }
    }

    private func drawBlockquoteBackgroundCards(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        let fullRange = NSRange(location: 0, length: storage.length)
        var lastDrawnEnd = -1
        storage.enumerateAttribute(.leafspanIPadBlockquoteBar, in: charRange, options: []) { value, attrRange, _ in
            guard let bar = value as? IPadLiveMarkdownBlockquoteBar,
                  let cardColor = bar.backgroundColor else { return }
            var effective = NSRange(location: 0, length: 0)
            _ = storage.attribute(.leafspanIPadBlockquoteBar, at: attrRange.location, longestEffectiveRange: &effective, in: fullRange)
            guard effective.length > 0, NSMaxRange(effective) > lastDrawnEnd else { return }
            lastDrawnEnd = NSMaxRange(effective)
            let glyphRange = self.glyphRange(forCharacterRange: effective, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let rect = self.boundingRect(forGlyphRange: glyphRange, in: container)
            let cardWidth = max(rect.width, container.size.width)
            let cardRect = CGRect(
                x: origin.x,
                y: origin.y + rect.minY - 2,
                width: cardWidth,
                height: rect.height + 4
            )
            let path = UIBezierPath(roundedRect: cardRect, cornerRadius: bar.cornerRadius)
            ctx.setFillColor(cardColor.cgColor)
            ctx.addPath(path.cgPath)
            ctx.fillPath()
        }
    }

    private func drawBlockquoteBars(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        let fullRange = NSRange(location: 0, length: storage.length)
        var lastDrawnEnd = -1
        storage.enumerateAttribute(.leafspanIPadBlockquoteBar, in: charRange, options: []) { value, attrRange, _ in
            guard let bar = value as? IPadLiveMarkdownBlockquoteBar else { return }
            var effective = NSRange(location: 0, length: 0)
            _ = storage.attribute(.leafspanIPadBlockquoteBar, at: attrRange.location, longestEffectiveRange: &effective, in: fullRange)
            guard effective.length > 0, NSMaxRange(effective) > lastDrawnEnd else { return }
            lastDrawnEnd = NSMaxRange(effective)
            let glyphRange = self.glyphRange(forCharacterRange: effective, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let rect = self.boundingRect(forGlyphRange: glyphRange, in: container)
            let top = origin.y + rect.minY + 1
            let height = max(12, rect.height - 2)
            let barWidth = max(1.0, bar.width)

            ctx.setFillColor(bar.color.cgColor)
            for idx in 0..<max(1, bar.depth) {
                let x = origin.x + 4.0 + CGFloat(idx) * max(8.0, bar.inset)
                let barRect = CGRect(x: x, y: top, width: barWidth, height: height)
                let path = UIBezierPath(roundedRect: barRect, cornerRadius: barWidth / 2)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
            }
        }
    }

    private func drawHeadingOrnaments(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        storage.enumerateAttribute(.leafspanIPadHeadingDecoration, in: charRange, options: []) { value, attrRange, _ in
            guard let deco = value as? IPadLiveMarkdownHeadingDecoration, deco.style != .none else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let rect = self.boundingRect(forGlyphRange: glyphRange, in: container)
            ctx.setFillColor(deco.color.cgColor)
            switch deco.style {
            case .none:
                break
            case .underlined:
                let y = floor(origin.y + rect.maxY + 3.5) + 0.5
                let ruleRect = CGRect(x: origin.x, y: y, width: max(40, container.size.width), height: 1.0)
                ctx.fill(ruleRect)
            case .accentBar:
                let barRect = CGRect(
                    x: origin.x + 1.0,
                    y: origin.y + rect.minY + 2.0,
                    width: 4.0,
                    height: max(14, rect.height - 4.0)
                )
                let path = UIBezierPath(roundedRect: barRect, cornerRadius: 2.0)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
            }
        }
    }

    private func drawHorizontalRules(
        in charRange: NSRange,
        storage: NSTextStorage,
        origin: CGPoint,
        context ctx: CGContext
    ) {
        storage.enumerateAttribute(.leafspanIPadHorizontalRule, in: charRange, options: []) { value, attrRange, _ in
            guard let color = value as? UIColor else { return }
            let glyphRange = self.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound,
                  glyphRange.length > 0,
                  let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil) else {
                return
            }
            let lineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let y = origin.y + lineRect.midY
            let endpoints = Self.horizontalRuleEndpoints(originX: origin.x, containerWidth: container.size.width)

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: endpoints.startX, y: y))
            ctx.addLine(to: CGPoint(x: endpoints.endX, y: y))
            ctx.strokePath()
        }
    }
}
