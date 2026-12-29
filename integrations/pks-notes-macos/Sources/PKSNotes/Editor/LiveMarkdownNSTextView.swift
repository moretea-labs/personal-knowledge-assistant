import AppKit
import LeafspanShared

enum LiveMarkdownBulletGeometry {
    static func bulletDotRect(
        firstLineRect: NSRect,
        origin: NSPoint,
        padding: CGFloat,
        level: Int,
        contentLineHeight: CGFloat? = nil
    ) -> NSRect {
        let clampedLevel = max(0, level)
        let size: CGFloat = clampedLevel >= 2 ? 4.8 : 5.4
        let cx = origin.x + padding + 12.0 + CGFloat(clampedLevel) * 18.0
        let visibleHeight = contentLineHeight.map { min(firstLineRect.height, max(size, $0)) } ?? firstLineRect.height
        let cy = origin.y + firstLineRect.minY + visibleHeight * 0.52
        return NSRect(x: cx - size / 2, y: cy - size / 2, width: size, height: size)
    }

    static func contentLineHeight(
        after attrRange: NSRange,
        in textStorage: NSTextStorage,
        nsText: NSString
    ) -> CGFloat? {
        var sampleIdx = NSMaxRange(attrRange)
        while sampleIdx < textStorage.length {
            let ch = nsText.character(at: sampleIdx)
            if ch == 10 || ch == 13 { break }
            if ch != 32 && ch != 9,
               let font = textStorage.attribute(.font, at: sampleIdx, effectiveRange: nil) as? NSFont,
               font.pointSize >= 1.0 {
                return ceil(font.ascender - font.descender + font.leading)
            }
            sampleIdx += 1
        }
        return nil
    }
}

private final class CodeBlockCopyButton: NSButton {
    var codeBody: String = ""
    var blockRange: NSRange = NSRange(location: 0, length: 0)
}

/// Subclassed NSTextView for Typora-style live Markdown editing:
/// - In-place checkbox click toggling (`- [ ]` <-> `- [x]`)
/// - Smart Return/Tab list continuation via `MarkdownSmartEditing`
/// - Rounded fenced code block cards with one-click top-right Copy button
/// - Preserves native UndoManager & IME (`hasMarkedText()`)
final class LiveMarkdownNSTextView: NSTextView {
    struct EmptyDocumentPlaceholder: Equatable, Sendable {
        let text: String
        let isHeadingStub: Bool
    }

    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)?
    var onFocusChanged: ((Bool) -> Void)?
    var onDidMoveToWindow: (() -> Void)?
    var language: AppLanguage = .english {
        didSet { guard oldValue.resolved != language.resolved else { return }; codeButtonsDirty = true; needsDisplay = true }
    }
    var showsEmptyDocumentPlaceholder: Bool = false
    var placeholderFontSize: CGFloat = 15
    var placeholderUseSerifFont: Bool = false
    var placeholderColor: NSColor = .placeholderTextColor
    var activeDecorations: LiveMarkdownDecorationFlags = .all

    private var codeCopyButtons: [CodeBlockCopyButton] = []
    private var copiedCodeRange: NSRange?
    private var copyResetTask: Task<Void, Never>?
    private var cachedCodeBlocks: [LiveMarkdownFencedCodeBlock] = []
    private var lastCodeBlocksTextHash: Int = 0
    private var lastCodeBlocksLength: Int = -1
    private var lastLayoutWidth: CGFloat = -1
    private var lastLayoutAppearanceName: NSAppearance.Name?
    private var lastLayoutCopiedRange: NSRange?
    private var lastLayoutLanguage: AppLanguage = .english
    private var codeButtonsDirty: Bool = true
    private let copyButtonScrollTracker = LiveMarkdownCopyButtonScrollTracker()
    private let linkHoverController = LiveMarkdownLinkHoverController()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            updateCopyButtonScrollObserver()
            onDidMoveToWindow?()
        } else {
            copyButtonScrollTracker.detach()
            linkHoverController.hide()
        }
    }

    private func updateCopyButtonScrollObserver() {
        // Only full-document scrollable text views need deferred viewport copy-button updates.
        // Inline segments inside SwiftUI ScrollView are bounded slices and must never thrash
        // subviews during outer scroll.
        let ownScrollView = (window != nil && enclosingScrollView?.documentView === self)
            ? enclosingScrollView
            : nil
        copyButtonScrollTracker.update(
            scrollView: ownScrollView,
            active: !cachedCodeBlocks.isEmpty && ownScrollView != nil
        ) { [weak self] in
            guard let self else { return }
            self.codeButtonsDirty = true
            self.repositionCodeBlockCopyButtons()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            onFocusChanged?(true)
            if showsEmptyDocumentPlaceholder && (string as NSString).length <= 2 { needsDisplay = true }
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            onFocusChanged?(false)
            if showsEmptyDocumentPlaceholder && (string as NSString).length <= 2 { needsDisplay = true }
        }
        return ok
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if showsEmptyDocumentPlaceholder && (self.string as NSString).length <= 4 { needsDisplay = true }
    }

    override func unmarkText() {
        super.unmarkText()
        if showsEmptyDocumentPlaceholder && (string as NSString).length <= 4 { needsDisplay = true }
    }

    nonisolated static func emptyDocumentPlaceholder(
        for text: String,
        hasMarkedText: Bool,
        showsPlaceholder: Bool,
        language: AppLanguage
    ) -> EmptyDocumentPlaceholder? {
        guard showsPlaceholder, !hasMarkedText else { return nil }
        if text.isEmpty {
            return EmptyDocumentPlaceholder(text: MarkdownPasteboardHelper.emptyDocumentPlaceholderText(language: language), isHeadingStub: false)
        }
        if text == "# " {
            return EmptyDocumentPlaceholder(text: MarkdownPasteboardHelper.headingStubPlaceholderText(language: language), isHeadingStub: true)
        }
        return nil
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawEmptyDocumentPlaceholderIfNeeded(in: rect)
        guard !activeDecorations.isEmpty,
              let visibleRange = Self.visibleCharacterRange(for: rect, in: self),
              visibleRange.length > 0 else { return }
        if activeDecorations.contains(.codeBlockCards) {
            drawCodeBlockCards(in: rect, visibleCharRange: visibleRange)
        }
        if activeDecorations.contains(.inlineCodePills) {
            drawInlineCodePills(in: rect, visibleCharRange: visibleRange)
        }
        if activeDecorations.contains(.blockquoteBars) {
            drawBlockquoteBars(in: rect, visibleCharRange: visibleRange)
        }
        if activeDecorations.contains(.horizontalRules) {
            drawHorizontalRules(in: rect, visibleCharRange: visibleRange)
        }
        if activeDecorations.contains(.bulletMarkers) {
            drawBulletMarkers(in: rect, visibleCharRange: visibleRange)
        }
        if activeDecorations.contains(.taskCheckboxes) {
            drawTaskCheckboxes(in: rect, visibleCharRange: visibleRange)
        }
    }

    static func visibleCharacterRange(for rect: NSRect, in textView: NSTextView) -> NSRange? {
        guard let textStorage = textView.textStorage,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              textStorage.length > 0 else { return nil }
        let origin = textView.textContainerOrigin
        let containerRect = NSRect(
            x: max(0, rect.minX - origin.x),
            y: max(0, rect.minY - origin.y - 40),
            width: max(rect.width, textContainer.containerSize.width),
            height: rect.height + 80
        )
        let glyphRange = layoutManager.glyphRange(forBoundingRectWithoutAdditionalLayout: containerRect, in: textContainer)
        let effectiveGlyphRange = glyphRange.length > 0
            ? glyphRange
            : layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard effectiveGlyphRange.length > 0 else { return nil }
        let rawCharRange = layoutManager.characterRange(forGlyphRange: effectiveGlyphRange, actualGlyphRange: nil)
        guard rawCharRange.length > 0, rawCharRange.location < textStorage.length else { return nil }
        let clamped = NSIntersectionRange(rawCharRange, NSRange(location: 0, length: textStorage.length))
        guard clamped.length > 0 else { return nil }
        return textStorage.mutableString.lineRange(for: clamped)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            codeButtonsDirty = true
            repositionCodeBlockCopyButtons()
        }
    }

    override func layout() {
        super.layout()
        repositionCodeBlockCopyButtons()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        codeButtonsDirty = true
        repositionCodeBlockCopyButtons()
    }

    func refreshCodeBlockCopyButtons(precomputedBlocks: [LiveMarkdownFencedCodeBlock]? = nil) {
        let current = string
        let h = current.hashValue
        let len = (current as NSString).length
        if let precomputedBlocks {
            lastCodeBlocksTextHash = h
            lastCodeBlocksLength = len
            if cachedCodeBlocks != precomputedBlocks {
                cachedCodeBlocks = precomputedBlocks
                codeButtonsDirty = true
            } else if !cachedCodeBlocks.isEmpty {
                codeButtonsDirty = true
            }
        } else if h != lastCodeBlocksTextHash || len != lastCodeBlocksLength {
            lastCodeBlocksTextHash = h
            lastCodeBlocksLength = len
            cachedCodeBlocks = LiveMarkdownCodeBlockExtractor.extract(from: current)
            codeButtonsDirty = true
        }
        updateCopyButtonScrollObserver()
        repositionCodeBlockCopyButtons()
    }

    private func repositionCodeBlockCopyButtons() {
        guard let textStorage, let layoutManager, let textContainer,
              textStorage.length > 0, !cachedCodeBlocks.isEmpty else {
            if !codeCopyButtons.isEmpty {
                codeCopyButtons.forEach { $0.removeFromSuperview() }
                codeCopyButtons.removeAll()
            }
            codeButtonsDirty = false
            return
        }

        let origin = textContainerOrigin
        let padding = textContainer.lineFragmentPadding
        let cardWidth = max(0, textContainer.containerSize.width - padding * 2)
        guard cardWidth > 60 else { return }

        let appearanceName = effectiveAppearance.name
        let needsStyleRefresh = codeButtonsDirty
            || appearanceName != lastLayoutAppearanceName
            || copiedCodeRange != lastLayoutCopiedRange
            || language.resolved != lastLayoutLanguage.resolved
        let widthChanged = abs(cardWidth - lastLayoutWidth) > 0.5
        guard needsStyleRefresh || widthChanged else { return }

        lastLayoutWidth = cardWidth
        lastLayoutAppearanceName = appearanceName
        lastLayoutCopiedRange = copiedCodeRange
        lastLayoutLanguage = language
        codeButtonsDirty = false

        let visibleCharFilter = LiveMarkdownGlyphGeometry.nearVisibleCharacterRange(
            in: self,
            textStorage: textStorage,
            layoutManager: layoutManager,
            textContainer: textContainer
        )

        var validBlocks: [(LiveMarkdownFencedCodeBlock, NSRect)] = []
        let totalLen = textStorage.length
        for block in cachedCodeBlocks {
            guard block.fullRange.location >= 0,
                  NSMaxRange(block.fullRange) <= totalLen,
                  block.fullRange.length > 0 else { continue }
            if let filter = visibleCharFilter {
                if filter.length == 0 { continue }
                if NSMaxRange(block.fullRange) < filter.location { continue }
                if block.fullRange.location > NSMaxRange(filter) { break }
            }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: block.fullRange, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager),
                  (span.maxY - span.minY) > 12 else { continue }
            let cardRect = NSRect(
                x: origin.x + padding,
                y: origin.y + span.minY - 4,
                width: cardWidth,
                height: (span.maxY - span.minY) + 8
            )
            validBlocks.append((block, cardRect))
        }

        while codeCopyButtons.count > validBlocks.count {
            codeCopyButtons.removeLast().removeFromSuperview()
        }
        while codeCopyButtons.count < validBlocks.count {
            let btn = makeCopyButton()
            addSubview(btn)
            codeCopyButtons.append(btn)
        }

        for (idx, (block, cardRect)) in validBlocks.enumerated() {
            let btn = codeCopyButtons[idx]
            btn.codeBody = block.codeBody
            btn.blockRange = block.fullRange
            let isCopied = copiedCodeRange == block.fullRange
            if needsStyleRefresh {
                let cardFill = textStorage.attribute(.leafspanCodeBlockBackground, at: block.fullRange.location, effectiveRange: nil) as? NSColor
                styleCopyButton(btn, isCopied: isCopied, cardFill: cardFill)
                btn.sizeToFit()
            }
            let btnWidth = max(isCopied ? 68 : 56, btn.frame.width + 14)
            let btnHeight: CGFloat = 22
            let newFrame = NSRect(
                x: max(cardRect.minX + 6, cardRect.maxX - btnWidth - 8),
                y: cardRect.minY + 5,
                width: btnWidth,
                height: btnHeight
            )
            if !btn.frame.equalTo(newFrame) {
                btn.frame = newFrame
            }
        }
    }

    private func makeCopyButton() -> CodeBlockCopyButton {
        let btn = CodeBlockCopyButton(title: "", target: self, action: #selector(handleCopyCodeBlock(_:)))
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.imagePosition = .imageLeading
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.layer?.borderWidth = 0.5
        btn.setAccessibilityIdentifier("leafspan.liveCodeBlock.copy")
        return btn
    }

    static func copyButtonInkColor(forCardFill cardFill: NSColor?) -> NSColor {
        guard let fill = cardFill?.usingColorSpace(.sRGB) else { return .secondaryLabelColor }
        let lum = 0.299 * fill.redComponent + 0.587 * fill.greenComponent + 0.114 * fill.blueComponent
        return lum < 0.5 ? NSColor(white: 0.92, alpha: 0.85) : NSColor(white: 0.18, alpha: 0.78)
    }

    private func styleCopyButton(_ btn: CodeBlockCopyButton, isCopied: Bool, cardFill: NSColor? = nil) {
        let title = language.text(isCopied ? "Copied" : "Copy")
        let symbolName = isCopied ? "checkmark" : "doc.on.doc"
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        let copyTooltip = MarkdownPasteboardHelper.copyCodeBlockAccessibilityLabel(language: language)
        btn.toolTip = copyTooltip
        btn.setAccessibilityTitle(copyTooltip)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let inkBase = Self.copyButtonInkColor(forCardFill: cardFill)
            let tint: NSColor = isCopied ? .controlAccentColor : inkBase
            btn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
                .withSymbolConfiguration(config)
            btn.contentTintColor = tint
            btn.attributedTitle = NSAttributedString(
                string: " " + title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: tint
                ]
            )
            let bgColor: NSColor = {
                guard let fill = cardFill else { return NSColor.controlBackgroundColor.withAlphaComponent(0.86) }
                return (fill.blended(withFraction: 0.14, of: backgroundColor) ?? fill).withAlphaComponent(0.92)
            }()
            let borderColor: NSColor = isCopied
                ? NSColor.controlAccentColor.withAlphaComponent(0.55)
                : inkBase.withAlphaComponent(0.22)
            btn.layer?.backgroundColor = bgColor.cgColor
            btn.layer?.borderColor = borderColor.cgColor
        }
    }

    @objc private func handleCopyCodeBlock(_ sender: Any?) {
        guard let btn = sender as? CodeBlockCopyButton else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(btn.codeBody, forType: .string)
        copiedCodeRange = btn.blockRange
        repositionCodeBlockCopyButtons()
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            self?.copiedCodeRange = nil
            self?.repositionCodeBlockCopyButtons()
        }
    }

    private func drawCodeBlockCards(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let origin = textContainerOrigin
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
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            fillColor.setFill()
            path.fill()
            let strokeColor = fillColor.blended(withFraction: 0.12, of: .labelColor) ?? fillColor
            strokeColor.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.5
            path.stroke()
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

    private func drawInlineCodePills(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let origin = textContainerOrigin

        textStorage.enumerateAttribute(.leafspanInlineCodeBackground, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let fillColor = value as? NSColor, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            fillColor.setFill()
            for pillRect in Self.inlineCodePillRects(
                forGlyphRange: glyphRange,
                layoutManager: layoutManager,
                textContainer: textContainer,
                origin: origin
            ) where pillRect.intersects(rect) {
                NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()
            }
        }
    }

    private func drawBulletMarkers(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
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

    private func drawTaskCheckboxes(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let origin = textContainerOrigin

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

    private func drawBlockquoteBars(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let origin = textContainerOrigin
        let padding = textContainer.lineFragmentPadding

        var lastDrawnEnd = -1
        textStorage.enumerateAttribute(.leafspanBlockquoteBar, in: visibleCharRange, options: []) { value, attrRange, _ in
            guard let bar = value as? LiveMarkdownBlockquoteBar, attrRange.length > 0 else { return }
            var effective = NSRange(location: 0, length: 0)
            _ = textStorage.attribute(.leafspanBlockquoteBar, at: attrRange.location, longestEffectiveRange: &effective, in: fullRange)
            guard effective.length > 0, NSMaxRange(effective) > lastDrawnEnd else { return }
            lastDrawnEnd = NSMaxRange(effective)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: effective, actualCharacterRange: nil)
            guard let span = LiveMarkdownGlyphGeometry.verticalSpan(forGlyphRange: glyphRange, in: layoutManager) else { return }
            let yMin = origin.y + span.minY + 1
            let height = max(10, (span.maxY - span.minY) - 2)
            bar.color.setFill()
            for level in 0..<max(1, bar.depth) {
                let barRect = NSRect(
                    x: origin.x + padding + 3 + CGFloat(level) * 12,
                    y: yMin,
                    width: 3,
                    height: height
                )
                guard barRect.intersects(rect) else { continue }
                NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    private func drawHorizontalRules(in rect: NSRect, visibleCharRange: NSRange) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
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

    private func drawEmptyDocumentPlaceholderIfNeeded(in rect: NSRect) {
        guard let placeholder = Self.emptyDocumentPlaceholder(
            for: string,
            hasMarkedText: hasMarkedText(),
            showsPlaceholder: showsEmptyDocumentPlaceholder,
            language: language
        ) else { return }

        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 0
        let font: NSFont
        let drawPoint: NSPoint
        if placeholder.isHeadingStub {
            font = LiveMarkdownFontCache.bodyFont(
                size: (placeholderFontSize * 1.65).rounded(),
                serif: placeholderUseSerifFont,
                bold: true,
                italic: false
            )
            let isFocused = window?.firstResponder === self
            if isFocused,
               let layoutManager,
               let textContainer,
               layoutManager.numberOfGlyphs > 0 {
                layoutManager.ensureLayout(for: textContainer)
                let usedRect = layoutManager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
                drawPoint = NSPoint(x: origin.x + usedRect.maxX + 1, y: origin.y + usedRect.minY)
            } else {
                drawPoint = NSPoint(x: origin.x + padding, y: origin.y + 10)
            }
        } else {
            font = LiveMarkdownFontCache.bodyFont(
                size: placeholderFontSize,
                serif: placeholderUseSerifFont,
                bold: false,
                italic: false
            )
            drawPoint = NSPoint(x: origin.x + padding, y: origin.y)
        }

        let attrString = NSAttributedString(
            string: placeholder.text,
            attributes: [.font: font, .foregroundColor: placeholderColor]
        )
        let placeholderRect = NSRect(origin: drawPoint, size: attrString.size())
        guard placeholderRect.intersects(rect) else { return }
        attrString.draw(at: drawPoint)
    }

    override func mouseDown(with event: NSEvent) {
        if !hasMarkedText(),
           let layoutManager,
           let textContainer {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let containerPoint = NSPoint(
                x: viewPoint.x - textContainerOrigin.x,
                y: viewPoint.y - textContainerOrigin.y
            )
            var fraction: CGFloat = 0
            let charIndex = layoutManager.characterIndex(
                for: containerPoint,
                in: textContainer,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            if charIndex < (string as NSString).length,
               let toggled = LeafspanLiveMarkdownEngine.togglingCheckbox(in: string, atUTF16Index: charIndex) {
                applyProgrammaticEdit(toggled)
                onCheckboxToggled?(toggled)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func updateTrackingAreas() { super.updateTrackingAreas(); linkHoverController.installTrackingArea(on: self) }
    override func mouseMoved(with event: NSEvent) { linkHoverController.update(in: self, event: event, language: language); super.mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { linkHoverController.hide(); super.mouseExited(with: event) }

    override func doCommand(by selector: Selector) {
        if !hasMarkedText() {
            if selector == #selector(insertNewline(_:)),
               let result = MarkdownSmartEditing.continueLineOnReturn(in: string, selection: selectedRange()) {
                applyProgrammaticEdit(result)
                return
            }
            if selector == #selector(insertTab(_:)),
               let result = MarkdownSmartEditing.indentListLines(in: string, selection: selectedRange(), outdent: false) {
                applyProgrammaticEdit(result)
                return
            }
            if selector == #selector(insertBacktab(_:)),
               let result = MarkdownSmartEditing.indentListLines(in: string, selection: selectedRange(), outdent: true) {
                applyProgrammaticEdit(result)
                return
            }
        }
        super.doCommand(by: selector)
    }

    override func paste(_ sender: Any?) {
        if !hasMarkedText(),
           case .plainText(let pasted) = MarkdownPasteboardHelper.classify(.general),
           !pasted.isEmpty {
            let result = MarkdownSmartEditing.smartPaste(pasted, into: string, selection: selectedRange())
            applyProgrammaticEdit(result)
            return
        }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if !hasMarkedText(),
           let pasted = NSPasteboard.general.string(forType: .string),
           !pasted.isEmpty {
            let current = string as NSString
            let sel = selectedRange()
            let safeRange = NSRange(
                location: min(sel.location, current.length),
                length: min(sel.length, max(0, current.length - min(sel.location, current.length)))
            )
            if shouldChangeText(in: safeRange, replacementString: pasted) {
                textStorage?.replaceCharacters(in: safeRange, with: pasted)
                didChangeText()
                let nextLoc = min(safeRange.location + (pasted as NSString).length, (string as NSString).length)
                setSelectedRange(NSRange(location: nextLoc, length: 0))
                return
            }
        }
        super.pasteAsPlainText(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if resolvedDroppedMarkdown(from: sender) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if resolvedDroppedMarkdown(from: sender) != nil {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let markdown = resolvedDroppedMarkdown(from: sender) {
            let viewPoint = convert(sender.draggingLocation, from: nil)
            let dropIndex = characterIndexForInsertion(at: viewPoint)
            let safeLoc = min(max(0, dropIndex), (string as NSString).length)
            let range = NSRange(location: safeLoc, length: 0)
            if shouldChangeText(in: range, replacementString: markdown) {
                textStorage?.replaceCharacters(in: range, with: markdown)
                didChangeText()
                setSelectedRange(NSRange(location: safeLoc + (markdown as NSString).length, length: 0))
                return true
            }
        }
        return super.performDragOperation(sender)
    }

    private func resolvedDroppedMarkdown(from sender: NSDraggingInfo) -> String? {
        guard let resolver = onResolveDroppedFileURLs,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return nil
        }
        return resolver(urls)
    }

    func applyExternalTextPreservingUndo(_ newText: String, selection: NSRange) {
        let oldNS = string as NSString
        let newNS = newText as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length
        if oldLen == 0 && newLen == 0 {
            let safeLoc = min(max(0, selection.location), newLen)
            let safeLen = min(max(0, selection.length), newLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
            return
        }
        var prefix = 0
        let minLen = min(oldLen, newLen)
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minLen - prefix) &&
            oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) {
            suffix += 1
        }
        let replaceRange = NSRange(location: prefix, length: oldLen - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newLen - prefix - suffix))
        if shouldChangeText(in: replaceRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: replaceRange, with: replacement)
            didChangeText()
            let updatedLen = (string as NSString).length
            let safeLoc = min(max(0, selection.location), updatedLen)
            let safeLen = min(max(0, selection.length), updatedLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
        }
    }

    func applyNoteSwitchText(_ newText: String) {
        SlashCommandPopoverController.shared.dismiss()
        WikiLinkPopoverController.shared.dismiss()
        if hasMarkedText() {
            unmarkText()
        }
        string = newText
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func applyProgrammaticEdit(_ result: MarkdownEditResult) {
        let oldNS = string as NSString
        let newNS = result.text as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length

        var prefix = 0
        let minLen = min(oldLen, newLen)
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minLen - prefix) &&
            oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) {
            suffix += 1
        }

        let replaceRange = NSRange(location: prefix, length: oldLen - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newLen - prefix - suffix))
        if shouldChangeText(in: replaceRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: replaceRange, with: replacement)
            didChangeText()
            let updatedLen = (string as NSString).length
            let safeLoc = min(max(0, result.selection.location), updatedLen)
            let safeLen = min(max(0, result.selection.length), updatedLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
        }
    }

    var isCaretInTrailingSeparatorBlankLines: Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let isFocused = window?.firstResponder === self
        guard isFocused else { return false }
        let ns = storage.string as NSString
        var lastVisibleChar = storage.length - 1
        while lastVisibleChar >= 0 {
            let ch = ns.character(at: lastVisibleChar)
            if ch == 10 || ch == 13 || ch == 32 || ch == 9 { lastVisibleChar -= 1 } else { break }
        }
        return lastVisibleChar >= 0 && lastVisibleChar < storage.length - 1 && selectedRange().location > lastVisibleChar + 1
    }

    func measureInlineContentHeight(
        targetWidth: CGFloat,
        trimTrailingSeparatorBlankLines: Bool
    ) -> CGFloat {
        guard let textContainer, let layoutManager else { return 28 }
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
            if let storage = textStorage, storage.length > 0 {
                layoutManager.invalidateLayout(
                    forCharacterRange: NSRange(location: 0, length: storage.length),
                    actualCharacterRange: nil
                )
            }
        }
        layoutManager.ensureLayout(for: textContainer)
        var contentHeight = layoutManager.usedRect(for: textContainer).height
        if trimTrailingSeparatorBlankLines, let storage = textStorage, storage.length > 0 {
            let ns = storage.string as NSString
            var lastVisibleChar = storage.length - 1
            while lastVisibleChar >= 0 {
                let ch = ns.character(at: lastVisibleChar)
                if ch == 10 || ch == 13 || ch == 32 || ch == 9 { lastVisibleChar -= 1 } else { break }
            }
            let caretInTrailingBlank = isCaretInTrailingSeparatorBlankLines
            if lastVisibleChar >= 0 && lastVisibleChar < storage.length - 1 && !caretInTrailingBlank {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: lastVisibleChar)
                if glyphIndex < layoutManager.numberOfGlyphs {
                    let lineRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                    contentHeight = min(contentHeight, lineRect.maxY)
                }
            }
        }
        return max(24, ceil(contentHeight + textContainerInset.height * 2 + 4))
    }
}
