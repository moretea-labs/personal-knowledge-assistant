import AppKit
import LeafspanShared
import PDFKit
import SwiftUI

struct MacPDFRegionExcerptButton: View {
    @Binding var isRegionExcerptMode: Bool
    let copiedRegionExcerpt: Bool
    let disabled: Bool
    let language: AppLanguage

    var body: some View {
        Button {
            isRegionExcerptMode.toggle()
        } label: {
            Image(systemName: copiedRegionExcerpt ? "checkmark" : (isRegionExcerptMode ? "crop.rotate" : "crop"))
                .foregroundStyle(isRegionExcerptMode || copiedRegionExcerpt ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .disabled(disabled)
        .help(language.localized(
            en: "Box Excerpt with Page Backlink (⌘⇧E)",
            zh: "区域框选摘录并带页码回链 (⌘⇧E)",
            ja: "ページバックリンク付き範囲抜粋 (⌘⇧E)"
        ))
        .accessibilityLabel(language.localized(en: "Box Excerpt", zh: "区域框选摘录", ja: "範囲抜粋"))
        .accessibilityIdentifier("pks-pdf-region-excerpt")
    }
}

@MainActor
enum MacPDFRegionExcerptRenderer {
    static func makeSelectionLayer() -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.strokeColor = NSColor.controlAccentColor.cgColor
        shape.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        shape.lineWidth = 1.5
        shape.lineDashPattern = [5, 3]
        shape.zPosition = 999
        return shape
    }

    static func rect(from start: NSPoint, to current: NSPoint) -> CGRect {
        CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    nonisolated static let preferredScale: CGFloat = 2.0
    nonisolated static let maxPixelDimension: CGFloat = 3000
    nonisolated static let minPointDimension: CGFloat = 8
    nonisolated static let maxPointDimension: CGFloat = 20_000

    nonisolated static func effectiveScale(
        for size: CGSize,
        preferredScale: CGFloat = preferredScale,
        maxPixelDimension: CGFloat = maxPixelDimension,
        maxPointDimension: CGFloat = maxPointDimension
    ) -> CGFloat? {
        guard size.width.isFinite, size.height.isFinite,
              preferredScale.isFinite, maxPixelDimension.isFinite, maxPointDimension.isFinite,
              preferredScale > 0, maxPixelDimension > 0, maxPointDimension > 0,
              size.width >= minPointDimension, size.height >= minPointDimension,
              size.width <= maxPointDimension, size.height <= maxPointDimension else {
            return nil
        }
        let maxSide = max(size.width, size.height)
        let cappedScale = min(preferredScale, maxPixelDimension / maxSide)
        return cappedScale.isFinite && cappedScale > 0 ? cappedScale : nil
    }

    static func renderCroppedImage(viewRect: CGRect, in pdfView: PDFView) -> (NSImage, Int)? {
        guard viewRect.width >= 16, viewRect.height >= 16,
              let page = pdfView.page(for: CGPoint(x: viewRect.midX, y: viewRect.midY), nearest: true),
              let doc = pdfView.document else {
            return nil
        }
        let pageRect = pdfView.convert(viewRect, to: page)
        let cropBounds = pageRect.intersection(page.bounds(for: .cropBox))
        let displayRect = cropBounds.applying(page.transform(for: .cropBox)).standardized
        guard displayRect.origin.x.isFinite,
              displayRect.origin.y.isFinite,
              let scale = effectiveScale(for: displayRect.size) else { return nil }

        let rawW = (displayRect.width * scale).rounded()
        let rawH = (displayRect.height * scale).rounded()
        guard rawW.isFinite, rawH.isFinite else { return nil }
        let pixelW = max(1, min(Int(maxPixelDimension), Int(rawW)))
        let pixelH = max(1, min(Int(maxPixelDimension), Int(rawH)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = displayRect.size
        guard let graphicsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsCtx
        let cg = graphicsCtx.cgContext
        cg.setFillColor(NSColor.white.cgColor)
        cg.fill(CGRect(origin: .zero, size: displayRect.size))
        cg.translateBy(x: -displayRect.minX, y: -displayRect.minY)
        page.draw(with: .cropBox, to: cg)
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: displayRect.size)
        image.addRepresentation(rep)
        return (image, doc.index(for: page) + 1)
    }

    private static func findEditableEditorTextView(in view: NSView?) -> NSTextView? {
        guard let view, !view.isHidden else { return nil }
        if let tv = view as? NSTextView, tv.isEditable, !tv.isFieldEditor {
            return tv
        }
        for sub in view.subviews {
            if let found = findEditableEditorTextView(in: sub) { return found }
        }
        return nil
    }

    enum Outcome {
        case failed
        case insertedIntoNote
        case copiedToClipboard
    }

    static func persistAndInsertAsync(image: NSImage, pageNumber: Int, pdfURL: URL, root: URL?) async -> Outcome {
        guard let root, let tiff = image.tiffRepresentation else {
            return .failed
        }
        let targetDir = pdfURL.deletingLastPathComponent()
        let markdown: String? = await Task.detached(priority: .userInitiated) {
            guard let rep = NSBitmapImageRep(data: tiff),
                  let pngData = rep.representation(using: .png, properties: [:]) else {
                return nil
            }
            return try? LeafspanPDFStudyHelper.saveRegionExcerptPNG(
                pngData,
                pdfURL: pdfURL,
                page: pageNumber,
                targetDirectory: targetDir,
                root: root
            )
        }.value
        guard let markdown else { return .failed }

        if let textView = MarkdownNativeCommand.activeTextView()
            ?? findEditableEditorTextView(in: NSApp.keyWindow?.contentView) {
            _ = MarkdownNativeCommand.replaceSelection(markdown, in: textView)
            return .insertedIntoNote
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown, forType: .string)
            return .copiedToClipboard
        }
    }
    static func persistAndInsertToastAsync(image: NSImage, pageNumber: Int, pdfURL: URL, root: URL?, language: AppLanguage) async -> String? {
        let out = await persistAndInsertAsync(image: image, pageNumber: pageNumber, pdfURL: pdfURL, root: root)
        guard out != .failed else { return nil }
        return language.text(out == .insertedIntoNote ? "Box excerpt inserted into study note" : "Box excerpt saved · Link copied to clipboard")
    }
}



struct MacPDFRegionExcerptToast: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.bottom, 18)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

struct MacPDFUnavailableView: View {
    let url: URL
    let loadFailureMessage: String?
    var isCloudUnavailable: Bool = false
    let language: AppLanguage
    let onReload: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: isCloudUnavailable ? "icloud.and.arrow.down" : "doc.richtext")
                .font(.system(size: 27, weight: .ultraLight))
                .foregroundStyle(.tertiary)
            Text(language.text("Cannot preview this PDF"))
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text(language.text(loadFailureMessage ?? "The original file may be unavailable or damaged."))
                .accessibilityIdentifier("pks-pdf-load-failure")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button(language.text("Reload PDF"), action: onReload)
                .padding(.top, 6)
            Button(language.text("Open with Default App")) {
                NSWorkspace.shared.open(url)
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class StudyPDFView: PDFView {
    var quoteTitle = "Add to Study Note"
    var copyCitationTitle = "Copy Quote with Source"
    var onQuoteToCurrentNote: (() -> Void)?
    var onCopySelectedCitation: (() -> Void)?
    var citedRegions: [PDFCitedRegion] = []
    var onJumpToCitedNote: ((URL, Int) -> Void)?
    var isRegionExcerptMode = false {
        didSet {
            if !isRegionExcerptMode {
                clearRegionSelectionBox()
            }
            window?.invalidateCursorRects(for: self)
        }
    }
    var onCaptureRegionExcerpt: ((NSImage, Int) -> Void)?
    var onCancelRegionExcerpt: (() -> Void)?
    private var pendingMenuCitedRegion: PDFCitedRegion?
    private var regionDragStartPoint: NSPoint?
    private var regionSelectionLayer: CAShapeLayer?

    private func ensureRegionSelectionLayer() -> CAShapeLayer {
        wantsLayer = true
        if let existing = regionSelectionLayer { return existing }
        let shape = MacPDFRegionExcerptRenderer.makeSelectionLayer()
        layer?.addSublayer(shape); regionSelectionLayer = shape; return shape
    }

    private func clearRegionSelectionBox() {
        regionDragStartPoint = nil
        regionSelectionLayer?.isHidden = true
    }

    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    static func citedRegionTooltip(noteName: String, language: AppLanguage) -> String {
        language.localized(
            en: "Option-click to jump to citing note: \(noteName)",
            zh: "按住 Option 点击跳转回引用笔记：\(noteName)",
            ja: "Option キーを押しながらクリックして引用元ノートへ移動：\(noteName)"
        )
    }

    static func citedRegionMenuTitle(sourceTitle: String, lineIndex: Int, language: AppLanguage) -> String {
        language.localized(
            en: "Jump to Citing Note \"\(sourceTitle)\" L\(lineIndex + 1)",
            zh: "跳回引用笔记「\(sourceTitle)」L\(lineIndex + 1)",
            ja: "引用元ノート「\(sourceTitle)」L\(lineIndex + 1) へ移動"
        )
    }

    override func mouseMoved(with event: NSEvent) {
        if !isRegionExcerptMode, let region = citedRegion(at: event.locationInWindow) {
            let noteName = region.sourceNote.deletingPathExtension().lastPathComponent
            toolTip = Self.citedRegionTooltip(noteName: noteName, language: AppLanguage.current)
        } else if toolTip != nil {
            toolTip = nil
        }
        super.mouseMoved(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isRegionExcerptMode {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func keyDown(with event: NSEvent) {
        if isRegionExcerptMode && event.keyCode == 53 { // Escape
            isRegionExcerptMode = false
            onCancelRegionExcerpt?()
            return
        }
        super.keyDown(with: event)
    }

    private func citedRegion(at windowPoint: NSPoint) -> PDFCitedRegion? {
        let viewPoint = convert(windowPoint, from: nil)
        guard let page = page(for: viewPoint, nearest: false),
              let doc = document else { return nil }
        let pageNumber = doc.index(for: page) + 1
        let pagePoint = convert(viewPoint, to: page)
        let pageBounds = page.bounds(for: .cropBox)
        for region in citedRegions where region.anchor.page == pageNumber {
            if region.anchor.rects(in: pageBounds).contains(where: { $0.insetBy(dx: -4, dy: -4).contains(pagePoint) }) {
                return region
            }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        if isRegionExcerptMode {
            let pt = convert(event.locationInWindow, from: nil)
            regionDragStartPoint = pt
            let shape = ensureRegionSelectionLayer()
            shape.path = CGPath(rect: CGRect(origin: pt, size: .zero), transform: nil)
            shape.isHidden = false
            return
        }
        if event.modifierFlags.contains(.option),
           let region = citedRegion(at: event.locationInWindow),
           let onJumpToCitedNote {
            onJumpToCitedNote(region.sourceNote, region.lineIndex)
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if isRegionExcerptMode, let start = regionDragStartPoint {
            let rect = MacPDFRegionExcerptRenderer.rect(from: start, to: convert(event.locationInWindow, from: nil))
            ensureRegionSelectionLayer().path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isRegionExcerptMode, let start = regionDragStartPoint {
            let viewRect = MacPDFRegionExcerptRenderer.rect(from: start, to: convert(event.locationInWindow, from: nil))
            clearRegionSelectionBox()
            isRegionExcerptMode = false
            if let (image, pageNumber) = MacPDFRegionExcerptRenderer.renderCroppedImage(viewRect: viewRect, in: self) {
                onCaptureRegionExcerpt?(image, pageNumber)
            } else {
                onCancelRegionExcerpt?()
            }
            return
        }
        super.mouseUp(with: event)
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions = super.accessibilityCustomActions() ?? []
        guard hasNonEmptySelection else { return actions.isEmpty ? nil : actions }

        if onQuoteToCurrentNote != nil {
            actions.append(NSAccessibilityCustomAction(name: quoteTitle) { [weak self] in
                guard let self, self.hasNonEmptySelection,
                      let action = self.onQuoteToCurrentNote else { return false }
                action()
                return true
            })
        }
        if onCopySelectedCitation != nil {
            actions.append(NSAccessibilityCustomAction(name: copyCitationTitle) { [weak self] in
                guard let self, self.hasNonEmptySelection,
                      let action = self.onCopySelectedCitation else { return false }
                action()
                return true
            })
        }
        return actions.isEmpty ? nil : actions
    }

    private var hasNonEmptySelection: Bool {
        guard let selectedText = currentSelection?.string else { return false }
        return !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let standard = super.menu(for: event)
        let hitRegion = citedRegion(at: event.locationInWindow)
        let hasSelection = (currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let wantsQuoteActions = (onQuoteToCurrentNote != nil || onCopySelectedCitation != nil) && hasSelection
        guard hitRegion != nil || wantsQuoteActions else {
            return standard
        }
        let menu = (standard?.copy() as? NSMenu) ?? NSMenu()
        if let hitRegion, onJumpToCitedNote != nil {
            pendingMenuCitedRegion = hitRegion
            let title = Self.citedRegionMenuTitle(
                sourceTitle: hitRegion.sourceTitle,
                lineIndex: hitRegion.lineIndex,
                language: AppLanguage.current
            )
            let jumpItem = NSMenuItem(title: title, action: #selector(jumpToCitedNoteAction(_:)), keyEquivalent: "")
            jumpItem.target = self
            menu.insertItem(NSMenuItem.separator(), at: 0)
            menu.insertItem(jumpItem, at: 0)
        }
        guard wantsQuoteActions else { return menu }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if onQuoteToCurrentNote != nil {
            let item = NSMenuItem(title: quoteTitle,
                                  action: #selector(quoteSelection(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if onCopySelectedCitation != nil {
            let item = NSMenuItem(title: copyCitationTitle,
                                  action: #selector(copySelectedCitation(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func quoteSelection(_ sender: NSMenuItem) {
        onQuoteToCurrentNote?()
    }

    @objc private func copySelectedCitation(_ sender: NSMenuItem) {
        onCopySelectedCitation?()
    }

    @objc private func jumpToCitedNoteAction(_ sender: NSMenuItem) {
        guard let region = pendingMenuCitedRegion else { return }
        onJumpToCitedNote?(region.sourceNote, region.lineIndex)
    }
}
