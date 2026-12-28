import AppKit
import Foundation
import LeafspanShared

struct LiveMarkdownCachedStructure {
    let frontmatter: LeafspanLiveFrontmatterSummary?
    let richBlocks: [LeafspanLiveRichBlock]
    let segments: [MacLiveDocumentSegment]
    let referenceDefinitions: [String: String]
}

/// Bounded LRU cache for parsed `LeafspanLiveMarkdownDocument` snapshots and derived
/// segmented editor structure. Shared between `LiveMarkdownTextEditor` (structural
/// rich-block scan) and `MacLiveMarkdownStyler` (TextKit styling) so switching
/// documents never parses or splits the same Markdown source twice and switching back
/// hits in O(1).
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
        var structure: LiveMarkdownCachedStructure?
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

    /// Fast O(1) MRU check avoiding full-document UTF-8 hashing when the same String buffer
    /// is queried back-to-back across `resolveActiveSegmentState`, `refreshDocumentStructure`,
    /// and `MacLiveMarkdownStyler.applyLiveStyling`.
    private static func mruMatchKey(
        utf8Count: Int,
        source: String,
        externalReferenceDefinitions: [String: String]
    ) -> Key? {
        guard let lastKey = order.last,
              lastKey.utf8Count == utf8Count,
              lastKey.externalRefCount == externalReferenceDefinitions.count,
              let cached = entries[lastKey],
              cached.document.source == source,
              cached.externalReferenceDefinitions == externalReferenceDefinitions else {
            return nil
        }
        return lastKey
    }

    static func parse(
        _ source: String,
        externalReferenceDefinitions: [String: String] = [:]
    ) -> LeafspanLiveMarkdownDocument {
        let utf8Count = source.utf8.count
        lock.lock()
        registerGovernorIfNeeded()
        if let hitKey = mruMatchKey(
            utf8Count: utf8Count,
            source: source,
            externalReferenceDefinitions: externalReferenceDefinitions
        ), let cached = entries[hitKey] {
            lock.unlock()
            return cached.document
        }
        lock.unlock()

        let key = Key(
            utf8Count: utf8Count,
            contentHash: fnv1a(source),
            externalRefCount: externalReferenceDefinitions.count,
            externalRefHash: refsHash(externalReferenceDefinitions)
        )
        lock.lock()
        if let cached = entries[key],
           cached.document.source == source,
           cached.externalReferenceDefinitions == externalReferenceDefinitions {
            if order.last != key {
                order.removeAll { $0 == key }
                order.append(key)
            }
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
            externalReferenceDefinitions: externalReferenceDefinitions,
            structure: nil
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

    /// Returns cached segmented editor structure `(frontmatter, richBlocks, segments, refs)`
    /// for `source`, computing and attaching it at most once per unique document revision.
    static func structure(for source: String) -> LiveMarkdownCachedStructure {
        let utf8Count = source.utf8.count
        lock.lock()
        registerGovernorIfNeeded()
        if let hitKey = mruMatchKey(utf8Count: utf8Count, source: source, externalReferenceDefinitions: [:]),
           let cached = entries[hitKey]?.structure {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let key = Key(
            utf8Count: utf8Count,
            contentHash: fnv1a(source),
            externalRefCount: 0,
            externalRefHash: 0
        )
        lock.lock()
        if let cached = entries[key], cached.document.source == source {
            if let existing = cached.structure {
                if order.last != key {
                    order.removeAll { $0 == key }
                    order.append(key)
                }
                lock.unlock()
                return existing
            }
            let doc = cached.document
            lock.unlock()
            let built = buildStructure(from: doc, source: source)
            lock.lock()
            if var latest = entries[key], latest.document.source == source {
                latest.structure = built
                entries[key] = latest
                if order.last != key {
                    order.removeAll { $0 == key }
                    order.append(key)
                }
            }
            lock.unlock()
            return built
        }
        lock.unlock()

        let parsed = LeafspanLiveMarkdownEngine.parse(source)
        let built = buildStructure(from: parsed, source: source)
        lock.lock()
        entries[key] = Entry(
            document: parsed,
            externalReferenceDefinitions: [:],
            structure: built
        )
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        lock.unlock()
        return built
    }

    private static func buildStructure(
        from doc: LeafspanLiveMarkdownDocument,
        source: String
    ) -> LiveMarkdownCachedStructure {
        let segments = doc.richBlocks.isEmpty
            ? []
            : MacLiveDocumentSegment.split(text: source, richBlocks: doc.richBlocks)
        let refs = source.contains("]:")
            ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: source)
            : [:]
        return LiveMarkdownCachedStructure(
            frontmatter: doc.frontmatter,
            richBlocks: doc.richBlocks,
            segments: segments,
            referenceDefinitions: refs
        )
    }

    static func clear() {
        lock.lock()
        entries.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
        lock.unlock()
    }
}

/// Bounded main-actor height cache for inline `LiveMarkdownInlineNSTextViewRepresentable`
/// segments so `LazyVStack` (used on very long >28-segment documents) knows the exact
/// height of recycled segments above the viewport when scrolling UP quickly — eliminating
/// height-estimate jumps and scroll-momentum stalls.
@MainActor
enum LiveMarkdownSegmentHeightCache {
    private static let cache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 256
        LeafspanResourceGovernor.shared.registerCache(id: "macos_live_segment_heights") { scale in
            Task { @MainActor in
                if scale <= 0 {
                    LiveMarkdownSegmentHeightCache.cache.removeAllObjects()
                } else {
                    LiveMarkdownSegmentHeightCache.cache.countLimit = max(32, Int(Double(256) * scale))
                }
            }
        }
        return c
    }()

    static func cacheKey(
        documentIdentity: String,
        stableID: String,
        textLength: Int,
        textHash: Int
    ) -> NSString {
        "\(documentIdentity)|\(stableID)|\(textLength)|\(textHash)" as NSString
    }

    static func height(
        documentIdentity: String,
        stableID: String,
        text: String
    ) -> CGFloat? {
        guard !documentIdentity.isEmpty else { return nil }
        let key = cacheKey(
            documentIdentity: documentIdentity,
            stableID: stableID,
            textLength: text.utf8.count,
            textHash: text.hashValue
        )
        return cache.object(forKey: key).map { CGFloat($0.doubleValue) }
    }

    static func store(
        _ height: CGFloat,
        documentIdentity: String,
        stableID: String,
        text: String
    ) {
        guard !documentIdentity.isEmpty, height.isFinite, height >= 24 else { return }
        let key = cacheKey(
            documentIdentity: documentIdentity,
            stableID: stableID,
            textLength: text.utf8.count,
            textHash: text.hashValue
        )
        cache.setObject(NSNumber(value: Double(height)), forKey: key)
    }

    static func clear() {
        cache.removeAllObjects()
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

    /// Only filters full-document scrollable text views (`scrollView.documentView === textView`)
    /// using `textView.visibleRect` in local coordinates. Inline segment text views inside a
    /// SwiftUI `ScrollView` are bounded slices that must never thrash copy buttons mid-scroll.
    static func nearVisibleCharacterRange(
        in textView: NSTextView,
        textStorage: NSTextStorage,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        overscan: CGFloat = 600
    ) -> NSRange? {
        guard let scrollView = textView.enclosingScrollView,
              scrollView.documentView === textView else { return nil }
        let visible = textView.visibleRect
        let viewportHeight = visible.height > 1 ? visible.height : scrollView.contentView.bounds.height
        let viewportWidth = visible.width > 1 ? visible.width : scrollView.contentView.bounds.width
        let viewportMinY = visible.height > 1 ? visible.minY : scrollView.contentView.bounds.minY
        guard viewportHeight > 1 else { return nil }
        let origin = textView.textContainerOrigin
        let expandedRect = NSRect(
            x: 0,
            y: max(0, viewportMinY - origin.y - overscan),
            width: max(viewportWidth, textContainer.containerSize.width),
            height: viewportHeight + overscan * 2
        )
        var glyphRange = layoutManager.glyphRange(
            forBoundingRectWithoutAdditionalLayout: expandedRect,
            in: textContainer
        )
        if glyphRange.length == 0 {
            let tightRect = NSRect(
                x: 0,
                y: max(0, viewportMinY - origin.y),
                width: max(viewportWidth, textContainer.containerSize.width),
                height: viewportHeight + 120
            )
            glyphRange = layoutManager.glyphRange(forBoundingRect: tightRect, in: textContainer)
        }
        guard glyphRange.length > 0 else { return NSRange(location: 0, length: 0) }
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        return NSIntersectionRange(charRange, NSRange(location: 0, length: textStorage.length))
    }
}

/// Deferred AppKit scroll observer for full-document `LiveMarkdownNSTextView` copy buttons.
/// Never mutates subviews (`addSubview`/`removeFromSuperview`/`sizeToFit`) during active
/// trackpad live scrolling; repositions once when live scrolling ends or after a short
/// idle debounce for discrete mouse-wheel scrolling.
@MainActor
final class LiveMarkdownCopyButtonScrollTracker {
    private weak var observedScrollView: NSScrollView?
    private weak var observedClipView: NSClipView?
    private var observers: [NSObjectProtocol] = []
    private var pendingDebounce: DispatchWorkItem?
    private var isLiveScrolling = false
    private var lastReportedScrollY: CGFloat = -.greatestFiniteMagnitude

    deinit {
        pendingDebounce?.cancel()
        let center = NotificationCenter.default
        observers.forEach(center.removeObserver)
    }

    func update(
        scrollView: NSScrollView?,
        active: Bool,
        onViewportSettled: @escaping @MainActor () -> Void
    ) {
        guard active, let scrollView else {
            detach()
            return
        }
        let clipView = scrollView.contentView
        guard observedScrollView !== scrollView || observedClipView !== clipView else { return }
        detach()
        observedScrollView = scrollView
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isLiveScrolling = true
                    self?.pendingDebounce?.cancel()
                    self?.pendingDebounce = nil
                }
            }
        )
        observers.append(
            center.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLiveScrolling = false
                    self.pendingDebounce?.cancel()
                    self.pendingDebounce = nil
                    self.flushIfMoved(onViewportSettled: onViewportSettled)
                }
            }
        )
        observers.append(
            center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleDiscreteWheelFlush(onViewportSettled: onViewportSettled)
                }
            }
        )
    }

    func detach() {
        pendingDebounce?.cancel()
        pendingDebounce = nil
        let center = NotificationCenter.default
        observers.forEach(center.removeObserver)
        observers.removeAll()
        observedScrollView = nil
        observedClipView = nil
        isLiveScrolling = false
        lastReportedScrollY = -.greatestFiniteMagnitude
    }

    private func scheduleDiscreteWheelFlush(onViewportSettled: @escaping @MainActor () -> Void) {
        guard !isLiveScrolling else { return }
        pendingDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isLiveScrolling else { return }
                self.pendingDebounce = nil
                self.flushIfMoved(onViewportSettled: onViewportSettled)
            }
        }
        pendingDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    private func flushIfMoved(onViewportSettled: @escaping @MainActor () -> Void) {
        guard let clipView = observedClipView else { return }
        let originY = clipView.bounds.origin.y
        guard abs(originY - lastReportedScrollY) >= 80 else { return }
        lastReportedScrollY = originY
        onViewportSettled()
    }
}
