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

@MainActor
final class MarkdownEditorPositionTracker: ObservableObject {
    // Only the small outline overlay subscribes to scroll presentation changes.
    let outlineActivity = MarkdownEditorOutlineActivity()
    /// Disable expensive glyph-layout outline queries when the editor outline rail is hidden (e.g. Split mode).
    var tracksOutlineActivity = true
    private weak var textView: NSTextView?
    private weak var clipView: NSClipView?
    private var identity = ""
    private var observers: [NSObjectProtocol] = []
    private var pendingPersist: DispatchWorkItem?
    private var latestPosition: DocumentEditorPosition?
    private var lastVisiblePositionScrollY: Double?
    private var isRestoring = false
    private var outlineScrollGate = MarkdownOutlineScrollGate()

    func attach(to textView: NSTextView, identity: String) {
        guard !identity.isEmpty else {
            detach()
            return
        }
        if self.textView === textView, self.identity == identity { return }

        detach()
        self.textView = textView
        self.clipView = textView.enclosingScrollView?.contentView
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
                MainActor.assumeIsolated { self?.captureAndSchedulePersist() }
            }
        )
        if let clipView {
            observers.append(
                center.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clipView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.captureAndSchedulePersist() }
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
        clipView = nil
        identity = ""
        latestPosition = nil
        lastVisiblePositionScrollY = nil
        outlineActivity.visibleUTF16Offset = 0
        outlineActivity.scrollActivity = 0
        outlineScrollGate = MarkdownOutlineScrollGate()
        isRestoring = false
    }

    private func captureAndSchedulePersist() {
        guard !isRestoring, !identity.isEmpty, let position = snapshot() else { return }
        guard position != latestPosition else { return }

        if position.scrollY != latestPosition?.scrollY, tracksOutlineActivity {
            if let previous = latestPosition?.scrollY,
               outlineScrollGate.record(delta: CGFloat(position.scrollY - previous)) {
                outlineActivity.scrollActivity &+= 1
            }
            updateVisiblePosition(scrollY: position.scrollY)
        }
        latestPosition = position
        schedulePersistIfNeeded()
    }

    private func schedulePersistIfNeeded() {
        guard pendingPersist == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.pendingPersist = nil
                self.persistLatest()
            }
        }
        pendingPersist = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60, execute: work)
    }

    private func updateVisiblePosition(scrollY: Double? = nil, force: Bool = false) {
        guard let textView else { return }
        let visible = textView.visibleRect
        let currentScrollY = scrollY ?? Double(max(0, visible.minY))
        if !force, let previous = lastVisiblePositionScrollY,
           abs(currentScrollY - previous) < 24 {
            return
        }
        lastVisiblePositionScrollY = currentScrollY

        let offset = textView.characterIndexForInsertion(
            at: NSPoint(x: textView.textContainerOrigin.x + 1, y: visible.minY + 24)
        )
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
}
