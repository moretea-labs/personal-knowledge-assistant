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
        let design = preserveBold ? theme.headingDesign : theme.bodyDesign
        let fontName = preserveBold ? theme.headingFontName : theme.bodyFontName
        for (subrange, bold, italic) in updates {
            let weight: UIFont.Weight = bold
                ? (preserveBold ? (theme.headingWeight == .regular ? .semibold : theme.headingWeight) : .semibold)
                : .regular
            storage.addAttribute(.font, value: makeFont(size: baseFontSize, design: design, weight: weight, italic: italic, fontName: fontName), range: subrange)
        }
    }

    private struct FontKey: Hashable {
        let sizeTenths: Int
        let designRaw: String
        let weightRaw: CGFloat
        let italic: Bool
        let fontName: String?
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
        let fontName: String?
    }

    private static let fontCacheLock = NSLock()
    private static var bodyFontCache: [FontKey: UIFont] = [:]
    private static var systemFontCache: [SystemFontKey: UIFont] = [:]

    static func cachedSystemFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .system, fontName: nil)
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

    static func cachedMonospacedFont(size: CGFloat, weight: UIFont.Weight = .regular, fontName: String? = nil) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .monospaced, fontName: fontName)
        fontCacheLock.lock()
        if let existing = systemFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        let font: UIFont
        if let fontName, let custom = UIFont(name: fontName, size: size) {
            font = custom
        } else {
            font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
        fontCacheLock.lock()
        if systemFontCache.count >= 64 { systemFontCache.removeAll(keepingCapacity: true) }
        systemFontCache[key] = font
        fontCacheLock.unlock()
        return font
    }

    static func cachedMonospacedDigitFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        let key = SystemFontKey(sizeTenths: Int((size * 10).rounded()), weightRaw: weight.rawValue, variant: .monospacedDigit, fontName: nil)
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
        makeFont(size: size, design: serif ? .serif : .default, weight: bold ? .semibold : .regular, italic: italic)
    }

    static func makeFont(
        size: CGFloat,
        design: UIFontDescriptor.SystemDesign = .default,
        weight: UIFont.Weight = .regular,
        italic: Bool = false,
        fontName: String? = nil
    ) -> UIFont {
        let key = FontKey(sizeTenths: Int((size * 10).rounded()), designRaw: design.rawValue, weightRaw: weight.rawValue, italic: italic, fontName: fontName)
        fontCacheLock.lock()
        if let existing = bodyFontCache[key] {
            fontCacheLock.unlock()
            return existing
        }
        fontCacheLock.unlock()
        var descriptor: UIFontDescriptor
        if let fontName, let custom = UIFont(name: fontName, size: size) {
            descriptor = custom.fontDescriptor
            if weight.rawValue >= UIFont.Weight.semibold.rawValue,
               let boldDesc = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitBold)) {
                descriptor = boldDesc
            }
        } else {
            descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
            if design != .default, let designed = descriptor.withDesign(design) {
                descriptor = designed
            }
        }
        if italic, let styled = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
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
