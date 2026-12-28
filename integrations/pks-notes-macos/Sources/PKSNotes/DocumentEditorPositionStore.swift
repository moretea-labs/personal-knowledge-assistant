import AppKit
import Combine
import Foundation

struct DocumentEditorPosition: Equatable {
    var selectionLocation: Int
    var selectionLength: Int
    var scrollY: Double

    func clampedSelection(utf16Length: Int) -> NSRange {
        let length = max(0, utf16Length)
        let location = min(max(0, selectionLocation), length)
        let remaining = max(0, length - location)
        return NSRange(location: location, length: min(max(0, selectionLength), remaining))
    }

    var normalized: DocumentEditorPosition {
        DocumentEditorPosition(
            selectionLocation: max(0, selectionLocation),
            selectionLength: max(0, selectionLength),
            scrollY: max(0, scrollY)
        )
    }
}

/// Lightweight editor presentation state. The Markdown file remains the only
/// content authority; these values only restore where the user was looking.
enum DocumentEditorPositionStore {
    static let defaultsKey = "LeafspanEditorPositionByDocumentV1"

    static func position(
        for identity: String,
        defaults: UserDefaults = .standard
    ) -> DocumentEditorPosition? {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty,
              let raw = defaults.dictionary(forKey: defaultsKey)?[key] as? [String: Any],
              let location = (raw["selectionLocation"] as? NSNumber)?.intValue,
              let length = (raw["selectionLength"] as? NSNumber)?.intValue,
              let scrollY = (raw["scrollY"] as? NSNumber)?.doubleValue else {
            return nil
        }
        return DocumentEditorPosition(
            selectionLocation: location,
            selectionLength: length,
            scrollY: scrollY
        ).normalized
    }

    static func removePath(
        _ item: URL,
        defaults: UserDefaults = .standard
    ) {
        let removal = WorkspacePathRemoval(url: item)
        guard let existing = defaults.dictionary(forKey: defaultsKey) else { return }
        let kept = removal.removingPathKeys(existing)
        if kept.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(kept, forKey: defaultsKey)
        }
    }

    static func replacePath(
        _ old: URL,
        with new: URL,
        defaults: UserDefaults = .standard
    ) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        guard let existing = defaults.dictionary(forKey: defaultsKey) else { return }
        let rebased = mutation.rebasingPathKeys(existing)
        if rebased.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(rebased, forKey: defaultsKey)
        }
    }

    static func set(
        _ position: DocumentEditorPosition,
        for identity: String,
        defaults: UserDefaults = .standard
    ) {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty else { return }

        let value = position.normalized
        var values = defaults.dictionary(forKey: defaultsKey) ?? [:]
        if values.count > 256 {
            var pruned: [String: Any] = [:]
            pruned.reserveCapacity(256)
            for (entryKey, entryVal) in values {
                if entryKey == key
                    || entryKey.hasPrefix("draft:")
                    || entryKey.withCString({ Darwin.access($0, F_OK) == 0 }) {
                    pruned[entryKey] = entryVal
                }
            }
            values = pruned
        }
        values[key] = [
            "selectionLocation": value.selectionLocation,
            "selectionLength": value.selectionLength,
            "scrollY": value.scrollY
        ]
        defaults.set(values, forKey: defaultsKey)
    }

    private static func normalizedIdentity(_ identity: String) -> String {
        let trimmed = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("draft:") { return trimmed }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        return trimmed
    }
}

@MainActor
final class MarkdownEditorOutlineActivity: ObservableObject {
    @Published var visibleUTF16Offset = 0
    @Published var scrollActivity: UInt64 = 0
}

/// Bounds-change notifications can arrive once per scroll frame. Keep the
/// expensive NSTextView glyph→character lookup at a human-visible cadence.
struct MarkdownVisiblePositionSampleGate {
    static let minimumDistance: Double = 48
    static let minimumInterval: TimeInterval = 0.08

    private(set) var lastScrollY: Double?
    private(set) var lastSampleTime: TimeInterval?

    mutating func shouldSample(
        scrollY: Double,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        force: Bool = false
    ) -> Bool {
        let normalizedY = max(0, scrollY)
        if force || lastScrollY == nil || lastSampleTime == nil {
            lastScrollY = normalizedY
            lastSampleTime = now
            return true
        }
        guard abs(normalizedY - (lastScrollY ?? normalizedY)) >= Self.minimumDistance,
              now - (lastSampleTime ?? now) >= Self.minimumInterval else {
            return false
        }
        lastScrollY = normalizedY
        lastSampleTime = now
        return true
    }

    mutating func reset() {
        lastScrollY = nil
        lastSampleTime = nil
    }
}

@MainActor
final class MarkdownEditorPositionTracker: ObservableObject {
    // Only the small outline overlay subscribes to scroll presentation changes.
    let outlineActivity = MarkdownEditorOutlineActivity()
    /// Disable expensive glyph-layout outline queries when the editor outline rail is hidden (e.g. Split mode).
    var tracksOutlineActivity = true {
        didSet {
            guard oldValue != tracksOutlineActivity else { return }
            visiblePositionSampleGate.reset()
            outlineScrollGate = MarkdownOutlineScrollGate()
            if tracksOutlineActivity {
                updateVisiblePosition(force: true)
            }
        }
    }
    private weak var textView: NSTextView?
    private weak var scrollView: NSScrollView?
    private weak var clipView: NSClipView?
    private var identity = ""
    private var observers: [NSObjectProtocol] = []
    private var pendingPersist: DispatchWorkItem?
    private var latestPosition: DocumentEditorPosition?
    private var isRestoring = false
    private var isLiveScrolling = false
    private var outlineScrollGate = MarkdownOutlineScrollGate()
    private var visiblePositionSampleGate = MarkdownVisiblePositionSampleGate()

    func attach(to textView: NSTextView, identity: String) {
        guard !identity.isEmpty else {
            detach()
            return
        }
        if self.textView === textView, self.identity == identity { return }

        detach()
        self.textView = textView
        self.scrollView = textView.enclosingScrollView
        self.clipView = scrollView?.contentView
        self.identity = identity
        clipView?.postsBoundsChangedNotifications = true

        restoreStoredPosition()
        latestPosition = snapshot()
        updateVisiblePosition(scrollY: latestPosition?.scrollY, force: true)

        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSTextView.didChangeSelectionNotification,
                object: textView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.captureSelectionAndSchedulePersist() }
            }
        )
        if let scrollView {
            observers.append(
                center.addObserver(
                    forName: NSScrollView.willStartLiveScrollNotification,
                    object: scrollView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.isLiveScrolling = true
                        self.pendingPersist?.cancel()
                        self.pendingPersist = nil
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
                        self.updateVisiblePosition(force: true)
                        self.schedulePersistIfNeeded()
                    }
                }
            )
        }
        if let clipView {
            observers.append(
                center.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clipView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.captureScrollAndSchedulePersist() }
                }
            )
        }
    }

    func detach() {
        pendingPersist?.cancel()
        pendingPersist = nil
        persistLatest()
        let center = NotificationCenter.default
        observers.forEach(center.removeObserver)
        observers.removeAll()
        textView = nil
        scrollView = nil
        clipView = nil
        identity = ""
        latestPosition = nil
        isLiveScrolling = false
        visiblePositionSampleGate.reset()
        outlineActivity.visibleUTF16Offset = 0
        outlineActivity.scrollActivity = 0
        outlineScrollGate = MarkdownOutlineScrollGate()
        isRestoring = false
    }

    private func captureSelectionAndSchedulePersist() {
        guard !isRestoring, !identity.isEmpty, let position = snapshot() else { return }
        guard position != latestPosition else { return }

        if let previous = latestPosition?.scrollY, position.scrollY != previous {
            handleScrollPresentation(from: previous, to: position.scrollY)
        }
        latestPosition = position
        schedulePersistIfNeeded()
    }

    private func captureScrollAndSchedulePersist() {
        guard !isRestoring, !identity.isEmpty, let clipView else { return }
        let scrollY = Double(max(0, clipView.bounds.origin.y))

        guard let previous = latestPosition else {
            latestPosition = snapshot()
            updateVisiblePosition(scrollY: scrollY, force: true)
            schedulePersistIfNeeded()
            return
        }
        guard scrollY != previous.scrollY else { return }

        handleScrollPresentation(from: previous.scrollY, to: scrollY)
        latestPosition = DocumentEditorPosition(
            selectionLocation: previous.selectionLocation,
            selectionLength: previous.selectionLength,
            scrollY: scrollY
        )
        schedulePersistIfNeeded()
    }

    private func handleScrollPresentation(from previousScrollY: Double, to scrollY: Double) {
        guard tracksOutlineActivity else { return }
        if outlineScrollGate.record(delta: CGFloat(scrollY - previousScrollY)) {
            outlineActivity.scrollActivity &+= 1
        }
        // Avoid calling NSTextView.characterIndexForInsertion and publishing @Published
        // visibleUTF16Offset on every scroll tick during active live scrolling; sync once
        // when live scroll settles.
        guard !isLiveScrolling else { return }
        updateVisiblePosition(scrollY: scrollY)
    }

    private func schedulePersistIfNeeded() {
        // Never write UserDefaults synchronously while the user is actively live-scrolling;
        // debounce until scrolling settles.
        guard !isLiveScrolling else { return }
        pendingPersist?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.isLiveScrolling else { return }
                self.pendingPersist = nil
                self.persistLatest()
            }
        }
        pendingPersist = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
    }

    private func updateVisiblePosition(scrollY: Double? = nil, force: Bool = false) {
        guard let textView else { return }
        let visible = textView.visibleRect
        guard !visible.isEmpty else { return }
        let currentScrollY = scrollY
            ?? clipView.map { Double(max(0, $0.bounds.origin.y)) }
            ?? Double(max(0, visible.minY))
        guard visiblePositionSampleGate.shouldSample(
            scrollY: currentScrollY,
            force: force
        ) else { return }

        guard let offset = NotesGeometry.visibleUTF16Offset(in: textView) else { return }
        if outlineActivity.visibleUTF16Offset != offset {
            outlineActivity.visibleUTF16Offset = offset
        }
    }

    private func snapshot() -> DocumentEditorPosition? {
        guard let textView else { return nil }
        let selection = textView.selectedRange()
        let scrollY = clipView.map { Double(max(0, $0.bounds.origin.y)) } ?? 0
        return DocumentEditorPosition(
            selectionLocation: selection.location,
            selectionLength: selection.length,
            scrollY: scrollY
        )
    }

    private func persistLatest() {
        guard !identity.isEmpty, let latestPosition else { return }
        DocumentEditorPositionStore.set(latestPosition, for: identity)
    }

    private func restoreStoredPosition() {
        guard let textView,
              let stored = DocumentEditorPositionStore.position(for: identity) else { return }

        isRestoring = true
        let textLength = (textView.string as NSString).length
        textView.setSelectedRange(stored.clampedSelection(utf16Length: textLength))

        if let clipView, let documentView = clipView.documentView {
            let maxY = max(0, documentView.bounds.height - clipView.bounds.height)
            let targetY = min(CGFloat(stored.scrollY), maxY)
            clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: targetY))
            textView.enclosingScrollView?.reflectScrolledClipView(clipView)
        }
        isRestoring = false
    }

    func reveal(utf16Offset: Int) {
        guard let textView else { return }
        let textLength = (textView.string as NSString).length
        let clamped = max(0, min(utf16Offset, textLength))
        let range = NSRange(location: clamped, length: 0)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        if let layoutManager = textView.layoutManager,
           textView.textContainer != nil {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: min(clamped, max(0, textLength - 1)))
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let origin = textView.textContainerOrigin
            let targetY = max(0, lineRect.minY + origin.y - 48)
            if let clipView, let documentView = clipView.documentView {
                let maxY = max(0, documentView.bounds.height - clipView.bounds.height)
                clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: min(targetY, maxY)))
                textView.enclosingScrollView?.reflectScrolledClipView(clipView)
            }
        }
        updateVisiblePosition(force: true)
    }
}
