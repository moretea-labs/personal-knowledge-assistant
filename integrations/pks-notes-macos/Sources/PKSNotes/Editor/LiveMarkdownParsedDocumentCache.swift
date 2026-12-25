import AppKit
import Foundation
import LeafspanShared

/// Bounded LRU cache for parsed `LeafspanLiveMarkdownDocument` snapshots.
/// Shared between `LiveMarkdownTextEditor` (structural rich-block scan) and
/// `MacLiveMarkdownStyler` (TextKit styling) so switching documents never parses
/// the same Markdown source twice and switching back hits in O(1).
enum LiveMarkdownParsedDocumentCache {
    private struct Key: Hashable {
        let utf8Count: Int
        let contentHash: UInt64
        let externalRefCount: Int
        let externalRefHash: UInt64
    }

    private struct Entry {
        let document: LeafspanLiveMarkdownDocument
        let externalReferenceDefinitions: [String: String]
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var entries: [Key: Entry] = [:]
    private nonisolated(unsafe) static var order: [Key] = []
    private nonisolated(unsafe) static var maxEntries: Int = 16
    private nonisolated(unsafe) static var governorRegistered = false

    private static func registerGovernorIfNeeded() {
        guard !governorRegistered else { return }
        governorRegistered = true
        LeafspanResourceGovernor.shared.registerCache(id: "macos_live_markdown_parsed_docs") { scale in
            lock.lock()
            defer { lock.unlock() }
            if scale <= 0 {
                entries.removeAll(keepingCapacity: false)
                order.removeAll(keepingCapacity: false)
            } else {
                maxEntries = max(4, Int(Double(16) * scale))
                while order.count > maxEntries {
                    let evicted = order.removeFirst()
                    entries.removeValue(forKey: evicted)
                }
            }
        }
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    private static func refsHash(_ refs: [String: String]) -> UInt64 {
        guard !refs.isEmpty else { return 0 }
        var acc: UInt64 = 14695981039346656037
        for (k, v) in refs {
            let pairHash = fnv1a(k) &* 1099511628211 ^ fnv1a(v)
            acc ^= pairHash
        }
        return acc
    }

    static func parse(
        _ source: String,
        externalReferenceDefinitions: [String: String] = [:]
    ) -> LeafspanLiveMarkdownDocument {
        let key = Key(
            utf8Count: source.utf8.count,
            contentHash: fnv1a(source),
            externalRefCount: externalReferenceDefinitions.count,
            externalRefHash: refsHash(externalReferenceDefinitions)
        )
        lock.lock()
        registerGovernorIfNeeded()
        if let cached = entries[key],
           cached.document.source == source,
           cached.externalReferenceDefinitions == externalReferenceDefinitions {
            order.removeAll { $0 == key }
            order.append(key)
            lock.unlock()
            return cached.document
        }
        lock.unlock()

        let parsed = LeafspanLiveMarkdownEngine.parse(
            source,
            externalReferenceDefinitions: externalReferenceDefinitions
        )

        lock.lock()
        entries[key] = Entry(
            document: parsed,
            externalReferenceDefinitions: externalReferenceDefinitions
        )
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        lock.unlock()
        return parsed
    }

    static func clear() {
        lock.lock()
        entries.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
        lock.unlock()
    }
}

/// Fast TextKit geometry helpers for `LiveMarkdownNSTextView`.
/// Keeps 120Hz scrolling free of O(lines) `boundingRect(forGlyphRange:in:)` sweeps
/// and preserves `allowsNonContiguousLayout` when placing code-block copy buttons.
enum LiveMarkdownGlyphGeometry {
    static func verticalSpan(
        forGlyphRange glyphRange: NSRange,
        in layoutManager: NSLayoutManager
    ) -> (minY: CGFloat, maxY: CGFloat)? {
        guard glyphRange.length > 0 else { return nil }
        let totalGlyphs = layoutManager.numberOfGlyphs
        guard glyphRange.location >= 0, glyphRange.location < totalGlyphs else { return nil }
        let lastGlyph = min(NSMaxRange(glyphRange) - 1, totalGlyphs - 1)
        let firstLine = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
        let lastLine = (lastGlyph == glyphRange.location)
            ? firstLine
            : layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
        guard lastLine.maxY > firstLine.minY else { return nil }
        return (firstLine.minY, lastLine.maxY)
    }

    static func nearVisibleCharacterRange(
        in textView: NSTextView,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        overscan: CGFloat = 600
    ) -> NSRange? {
        guard let scrollView = textView.enclosingScrollView else { return nil }
        let clipBounds = scrollView.contentView.bounds
        guard clipBounds.height > 1 else { return nil }
        let origin = textView.textContainerOrigin
        let expandedRect = NSRect(
            x: 0,
            y: max(0, clipBounds.minY - origin.y - overscan),
            width: max(clipBounds.width, textContainer.containerSize.width),
            height: clipBounds.height + overscan * 2
        )
        var glyphRange = layoutManager.glyphRange(
            forBoundingRectWithoutAdditionalLayout: expandedRect,
            in: textContainer
        )
        if glyphRange.length == 0 {
            let tightRect = NSRect(
                x: 0,
                y: max(0, clipBounds.minY - origin.y),
                width: max(clipBounds.width, textContainer.containerSize.width),
                height: clipBounds.height + 120
            )
            glyphRange = layoutManager.glyphRange(forBoundingRect: tightRect, in: textContainer)
        }
        guard glyphRange.length > 0 else { return NSRange(location: 0, length: 0) }
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        return NSIntersectionRange(charRange, NSRange(location: 0, length: textStorage.length))
    }
}

/// Throttled AppKit clip-view scroll observer that notifies `LiveMarkdownNSTextView`
/// only when visible code-block copy buttons may have entered or left the viewport.
@MainActor
final class LiveMarkdownCopyButtonScrollTracker {
    private weak var observedClipView: NSClipView?
    private var observer: NSObjectProtocol?
    private var lastScrollY: CGFloat = -.greatestFiniteMagnitude
    private var lastCheckTime: TimeInterval = 0

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func update(clipView: NSClipView?, active: Bool, onViewportShift: @escaping @MainActor () -> Void) {
        guard active, let clipView else {
            detach()
            return
        }
        guard observedClipView !== clipView else { return }
        detach()
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScroll(onViewportShift: onViewportShift)
            }
        }
    }

    func detach() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        observedClipView = nil
        lastScrollY = -.greatestFiniteMagnitude
    }

    private func handleScroll(onViewportShift: @escaping @MainActor () -> Void) {
        guard let clipView = observedClipView else { return }
        let originY = clipView.bounds.origin.y
        let now = ProcessInfo.processInfo.systemUptime
        guard abs(originY - lastScrollY) >= 80,
              (now - lastCheckTime) >= 0.06 else {
            return
        }
        lastScrollY = originY
        lastCheckTime = now
        onViewportShift()
    }
}
