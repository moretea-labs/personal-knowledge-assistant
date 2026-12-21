import LeafspanShared
import SwiftUI
import UIKit

/// Subclassed UITextView for Typora-style live Markdown editing on iPadOS & iOS:
/// - In-place checkbox tap toggling (`- [ ]` <-> `- [x]`)
/// - Strict protection for Chinese/CJK IME (`markedTextRange`) and Apple Pencil Scribble (`UIScribbleInteraction`)
final class LiveMarkdownUITextView: UITextView {
    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var isScribbleWriting = false

    static func makeConfigured() -> LiveMarkdownUITextView {
        let storage = NSTextStorage()
        let layoutManager = IPadLiveMarkdownLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        return LiveMarkdownUITextView(frame: .zero, textContainer: container)
    }

    func replaceTextPreservingUndo(_ newText: String) {
        let current = text ?? ""
        let oldNS = current as NSString
        let newNS = newText as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length
        if oldLen == 0 && newLen == 0 {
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
        if let start = position(from: beginningOfDocument, offset: replaceRange.location),
           let end = position(from: start, offset: replaceRange.length),
           let uiRange = textRange(from: start, to: end) {
            replace(uiRange, withText: replacement)
        } else {
            text = newText
        }
    }

    func applyExternalTextPreservingUndo(_ newText: String, selection: NSRange) -> NSRange {
        replaceTextPreservingUndo(newText)
        let maxLen = ((text ?? "") as NSString).length
        let clampedLoc = min(max(0, selection.location), maxLen)
        let clampedLen = min(max(0, selection.length), maxLen - clampedLoc)
        let finalRange = NSRange(location: clampedLoc, length: clampedLen)
        selectedRange = finalRange
        return finalRange
    }

    func applyNoteSwitchText(_ newText: String) -> NSRange {
        if markedTextRange != nil {
            unmarkText()
        }
        isScribbleWriting = false
        text = newText
        undoManager?.removeAllActions()
        let zero = NSRange(location: 0, length: 0)
        selectedRange = zero
        return zero
    }

    /// Returns the UTF-16 character index of a rendered task checkbox if `point` lands
    /// inside its visual hit target (generously padded for touch, without stealing taps on body text).
    func taskCheckboxHitCharacterIndex(at point: CGPoint) -> Int? {
        guard markedTextRange == nil, !isScribbleWriting else { return nil }
        let storage = textStorage
        guard storage.length > 0 else { return nil }
        let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
        let containerBand = CGRect(
            x: 0,
            y: max(0, point.y - origin.y - 36),
            width: max(bounds.width, textContainer.size.width),
            height: 72
        )
        let fastGlyphs = layoutManager.glyphRange(forBoundingRectWithoutAdditionalLayout: containerBand, in: textContainer)
        let glyphBand = fastGlyphs.length > 0
            ? fastGlyphs
            : layoutManager.glyphRange(forBoundingRect: containerBand, in: textContainer)
        guard glyphBand.length > 0 else { return nil }
        let rawCharRange = layoutManager.characterRange(forGlyphRange: glyphBand, actualGlyphRange: nil)
        let searchRange = NSIntersectionRange(rawCharRange, NSRange(location: 0, length: storage.length))
        guard searchRange.length > 0 else { return nil }
        var hitIndex: Int?
        storage.enumerateAttribute(
            .leafspanIPadTaskCheckbox,
            in: searchRange,
            options: []
        ) { value, attrRange, stop in
            guard value is IPadLiveMarkdownTaskCheckbox else { return }
            let glyphRange = self.layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound, glyphRange.length > 0 else { return }
            let glyphRect = self.layoutManager.boundingRect(forGlyphRange: glyphRange, in: self.textContainer)
            let firstLineRect = self.layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let boxRect = IPadLiveMarkdownLayoutManager.taskCheckboxRect(
                glyphRect: glyphRect,
                firstLineRect: firstLineRect,
                origin: origin
            )
            if boxRect.insetBy(dx: -12, dy: -8).contains(point) {
                hitIndex = attrRange.location
                stop.pointee = true
            }
        }
        return hitIndex
    }

    func handleCheckboxTap(at point: CGPoint) -> Bool {
        guard let charIndex = taskCheckboxHitCharacterIndex(at: point),
              charIndex < (text as NSString).length,
              let toggled = LeafspanLiveMarkdownEngine.togglingCheckbox(in: text, atUTF16Index: charIndex) else {
            return false
        }
        replaceTextPreservingUndo(toggled.text)
        onCheckboxToggled?(toggled)
        return true
    }
}
