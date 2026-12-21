import UIKit

enum IPadLiveMarkdownFontCache {
    static func applyFontTrait(
        _ trait: UIFontDescriptor.SymbolicTraits,
        to content: NSRange,
        in storage: NSTextStorage,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: IPadLiveMarkdownTheme
    ) {
        guard content.location >= 0, content.length > 0, NSMaxRange(content) <= storage.length else { return }
        var updates: [(NSRange, Bool, Bool)] = []
        storage.enumerateAttribute(.font, in: content, options: []) { value, subrange, _ in
            let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let bold = preserveBold || trait == .traitBold || traits.contains(.traitBold)
            let italic = trait == .traitItalic || traits.contains(.traitItalic)
            updates.append((subrange, bold, italic))
        }
        for (subrange, bold, italic) in updates {
            storage.addAttribute(.font, value: makeBodyFont(size: baseFontSize, serif: theme.useSerifFont, bold: bold, italic: italic), range: subrange)
        }
    }

    private struct BodyFontKey: Hashable {
        let sizeTenths: Int
        let serif: Bool
        let bold: Bool
        let italic: Bool
    }

    private enum SystemFontVariant: Hashable {
        case system
        case monospaced
        case monospacedDigit
    }

    private struct SystemFontKey: Hashable {
        let sizeTenths: Int
        let weightRaw: CGFloat
        let variant: SystemFontVariant
    }

    private static let fontCacheLock = NSLock()
    private static var bodyFontCache: [BodyFontKey: UIFont] = [:]
    private static var systemFontCache: [SystemFontKey: UIFont] = [:]

    static func cachedSystemFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .system)
        fontCacheLock.lock()
        if let existing = systemFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        fontCacheLock.lock()
        if systemFontCache.count >= 64 { systemFontCache.removeAll(keepingCapacity: true) }
        systemFontCache[key] = font
        fontCacheLock.unlock()
        return font
    }

    static func cachedMonospacedFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .monospaced)
        fontCacheLock.lock()
        if let existing = systemFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        fontCacheLock.lock()
        if systemFontCache.count >= 64 { systemFontCache.removeAll(keepingCapacity: true) }
        systemFontCache[key] = font
        fontCacheLock.unlock()
        return font
    }

    static func cachedMonospacedDigitFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .monospacedDigit)
        fontCacheLock.lock()
        if let existing = systemFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        fontCacheLock.lock()
        if systemFontCache.count >= 64 { systemFontCache.removeAll(keepingCapacity: true) }
        systemFontCache[key] = font
        fontCacheLock.unlock()
        return font
    }

    static func makeBodyFont(size: CGFloat, serif: Bool, bold: Bool, italic: Bool) -> UIFont {
        let key = BodyFontKey(sizeTenths: Int((size * 10).rounded()), serif: serif, bold: bold, italic: italic)
        fontCacheLock.lock()
        if let existing = bodyFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        var descriptor = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular).fontDescriptor
        if serif, let serifDesc = descriptor.withDesign(.serif) {
            descriptor = serifDesc
        }
        var symbolic: UIFontDescriptor.SymbolicTraits = []
        if bold { symbolic.insert(.traitBold) }
        if italic { symbolic.insert(.traitItalic) }
        if !symbolic.isEmpty, let styled = descriptor.withSymbolicTraits(symbolic) {
            descriptor = styled
        }
        let font = UIFont(descriptor: descriptor, size: size)
        fontCacheLock.lock()
        if bodyFontCache.count >= 64 { bodyFontCache.removeAll(keepingCapacity: true) }
        bodyFontCache[key] = font
        fontCacheLock.unlock()
        return font
    }
}
