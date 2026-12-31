import SwiftUI
import MarkdownUI
import AppKit

/// Presentation only: the full outline and Markdown navigation remain the owners
/// of heading identity and source positions.
struct MarkdownScrollOutline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notesLanguage) private var language
    let headings: [MarkdownOutlineHeading]
    let activeID: Int?
    let activity: UInt64
    let ink: Color
    let onSelect: (MarkdownOutlineHeading) -> Void
    @State private var pointerInside = false
    @State private var hovering = false
    @State private var recentlyScrolled = false
    @State private var hoverCloseTask: Task<Void, Never>?
    @FocusState private var focusedID: Int?

    private var expanded: Bool { hovering || focusedID != nil }

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 6) {
                if expanded {
                    let minimumHeadingLevel = headings.map(\.level).min() ?? 1
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(headings) { heading in
                                    LeafspanHoverContainer { isRowHovered in
                                        Button {
                                            onSelect(heading)
                                            hoverCloseTask?.cancel()
                                            hoverCloseTask = nil
                                            hovering = false
                                            focusedID = nil
                                        } label: {
                                            Text(verbatim: heading.title)
                                                .font(.system(size: 12, weight: heading.id == activeID ? .semibold : .regular))
                                                .foregroundStyle(ink.opacity(heading.id == activeID ? 0.96 : (isRowHovered ? 0.92 : 0.70)))
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.leading, heading.level == minimumHeadingLevel ? 6 : 16)
                                                .padding(.trailing, 6)
                                                .padding(.vertical, 4)
                                                .background(
                                                    (isRowHovered || heading.id == activeID)
                                                        ? ink.opacity(isRowHovered ? 0.09 : 0.05)
                                                        : .clear,
                                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                )
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .focused($focusedID, equals: heading.id)
                                        .accessibilityAddTraits(heading.id == activeID ? .isSelected : [])
                                        .accessibilityRemoveTraits(heading.id == activeID ? [] : .isSelected)
                                        .accessibilityIdentifier("pks-scroll-outline-heading-\(heading.id)")
                                    }
                                    .id(heading.id)
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 10)
                            .padding(.vertical, 8)
                        }
                        .scrollIndicators(.hidden)
                        .frame(width: min(240, max(100, geometry.size.width - 72)),
                               height: min(CGFloat(headings.count) * 28 + 16, max(44, min(320, geometry.size.height - 48))))
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(ink.opacity(0.08), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                        .onAppear {
                            if let activeID { proxy.scrollTo(activeID, anchor: .center) }
                        }
                    }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                }
                Button {
                    hoverCloseTask?.cancel()
                    hoverCloseTask = nil
                    hovering.toggle()
                } label: {
                    VStack(spacing: 3.5) {
                        Circle()
                            .fill(ink.opacity(expanded || pointerInside ? 0.45 : 0.30))
                            .frame(width: 4, height: 4)
                        Circle()
                            .fill(ink.opacity(expanded || pointerInside ? 0.78 : 0.52))
                            .frame(width: 5, height: 5)
                        Circle()
                            .fill(ink.opacity(expanded || pointerInside ? 0.45 : 0.30))
                            .frame(width: 4, height: 4)
                    }
                    .frame(width: 28, height: 40)
                    .background(
                        (expanded || pointerInside)
                            ? ink.opacity(0.07)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Document Outline"))
            }
            .contentShape(Rectangle())
            .onHover { isInside in
                handleHoverChange(isInside)
            }
            .onDisappear {
                hoverCloseTask?.cancel()
                hoverCloseTask = nil
            }
            .opacity((recentlyScrolled || pointerInside || hovering || focusedID != nil) ? 1 : 0.38)
            .allowsHitTesting(true)
            .accessibilityHidden(false)
            // Keep clear of the vertical scrollbar gutter on the trailing edge.
            .padding(.trailing, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expanded)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: recentlyScrolled)
        }
        .task(id: activity) {
            guard activity > 0 else {
                recentlyScrolled = false
                return
            }
            recentlyScrolled = true
            do {
                try await Task.sleep(for: .seconds(1.4))
                while hovering || focusedID != nil {
                    try await Task.sleep(for: .milliseconds(200))
                }
            } catch { return }
            recentlyScrolled = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AppLanguage.current.text("Outline"))
        .accessibilityIdentifier("pks-markdown-scroll-outline")
    }

    private func handleHoverChange(_ isInside: Bool) {
        pointerInside = isInside
        hoverCloseTask?.cancel()
        hoverCloseTask = nil
        if isInside {
            hovering = true
        } else {
            hoverCloseTask = Task { @MainActor in
                do {
                    try await Task.sleep(for: .milliseconds(180))
                } catch {
                    return
                }
                guard !Task.isCancelled, !pointerInside else { return }
                hovering = false
            }
        }
    }
}

/// Require a deliberate scroll burst, not minor reading adjustments.
/// Reference-backed so per-frame scroll samples do not write SwiftUI state and
/// invalidate the outline overlay on every scroll tick. Only the one-shot activity
/// counter is observable by the view.
final class MarkdownOutlineScrollGate {
    private static let burstGap: TimeInterval = 0.42
    private static let revealDistance: CGFloat = 120
    private static let activityRefreshInterval: TimeInterval = 0.8

    private var lastTime: TimeInterval?
    private var lastActivityEmission: TimeInterval?
    private var travel: CGFloat = 0
    private var sampleCount = 0
    private var triggered = false

    func record(delta: CGFloat, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let distance = abs(delta)
        guard distance > 0.5 else { return false }

        if lastTime.map({ now - $0 > Self.burstGap }) ?? true {
            travel = 0
            sampleCount = 0
            triggered = false
            lastActivityEmission = nil
        }

        lastTime = now
        if triggered {
            guard let lastActivityEmission,
                  now - lastActivityEmission >= Self.activityRefreshInterval else { return false }
            self.lastActivityEmission = now
            return true
        }

        travel += distance
        sampleCount += 1
        guard distance >= Self.revealDistance
                || (sampleCount >= 2 && travel >= Self.revealDistance) else {
            return false
        }

        triggered = true
        lastActivityEmission = now
        return true
    }
}

struct MarkdownHeadingLocation: Equatable {
    let id: UUID
    let title: String
    let level: Int
    let sectionID: Int?
    let y: CGFloat
}

/// The parent keeps this reference in @State without observing it. Scroll-frame
/// samples update the tracker directly; only heading transitions, layout changes,
/// or a deliberate scroll burst publish to the floating outline.
@MainActor
final class MarkdownHeadingLocationStore: ObservableObject {
    @Published private(set) var locations: [MarkdownHeadingLocation] = []
    @Published private(set) var activeHeadingID: Int?
    @Published private(set) var scrollActivity: UInt64 = 0

    private var headings: [MarkdownOutlineHeading] = []
    private var titles: [Int: String] = [:]
    private var targetLocations: [Int: MarkdownHeadingLocation] = [:]
    private var orderedTargets: [MarkdownScrollTargetPosition] = []
    private var contentOriginY: CGFloat = 0
    private var viewportHeight: CGFloat = 0
    private var scrollGate = MarkdownOutlineScrollGate()
    private weak var observedClipView: NSClipView?
    private var scrollObserver: NSObjectProtocol?

    deinit {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
    }

    /// Observes AppKit `NSClipView` bounds changes directly instead of running a
    /// SwiftUI `GeometryReader` + `PreferenceKey` inside `ScrollView` on every 120Hz frame.
    func attachScrollView(_ scrollView: NSScrollView) {
        let clipView = scrollView.contentView
        guard observedClipView !== clipView else { return }
        detachScrollView()
        observedClipView = clipView
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncFromClipView()
            }
        }
        syncFromClipView()
    }

    func detachScrollView() {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        observedClipView = nil
    }

    private func syncFromClipView() {
        guard !headings.isEmpty, let clipView = observedClipView else { return }
        let bounds = clipView.bounds
        let rawOriginY: CGFloat
        if clipView.isFlipped {
            rawOriginY = -bounds.origin.y
        } else {
            let docHeight = clipView.documentRect.height
            let scrolledDown = max(0, docHeight - bounds.height - bounds.origin.y)
            rawOriginY = -scrolledDown
        }
        // Quantize to 48pt buckets to eliminate unnecessary active-heading recomputation.
        let quantized = (rawOriginY / 48).rounded() * 48
        updateContentOrigin(quantized, viewportHeight: bounds.height)
    }

    func configure(
        headings: [MarkdownOutlineHeading],
        titles: [Int: String],
        viewportHeight: CGFloat
    ) {
        let contentChanged = self.headings != headings || self.titles != titles
        let viewportChanged = self.viewportHeight != viewportHeight
        self.viewportHeight = viewportHeight

        if contentChanged {
            self.headings = headings
            self.titles = titles
            rebuildTargets()
        } else if viewportChanged {
            updateActiveHeading()
        }
    }

    func replace(with next: [MarkdownHeadingLocation]) {
        guard locations != next else { return }
        locations = next
        rebuildTargets()
    }

    func updateContentOrigin(_ next: CGFloat, viewportHeight: CGFloat) {
        let delta = next - contentOriginY
        let viewportChanged = self.viewportHeight != viewportHeight
        guard delta != 0 || viewportChanged else { return }

        contentOriginY = next
        self.viewportHeight = viewportHeight
        if scrollGate.record(delta: delta) {
            scrollActivity &+= 1
        }
        updateActiveHeading()
    }

    func reset() {
        if !locations.isEmpty {
            locations = []
        }
        targetLocations = [:]
        orderedTargets = []
        contentOriginY = 0
        scrollGate = MarkdownOutlineScrollGate()
        if activeHeadingID != nil {
            activeHeadingID = nil
        }
        if scrollActivity != 0 {
            scrollActivity = 0
        }
    }

    func targetID(for headingID: Int) -> UUID? {
        targetLocations[headingID]?.id
    }

    private func rebuildTargets() {
        targetLocations = MarkdownScrollOutlineTracking.targets(
            headings: headings,
            titles: titles,
            locations: locations
        )
        orderedTargets = MarkdownScrollOutlineTracking.orderedTargetPositions(
            headings: headings,
            targets: targetLocations
        )
        updateActiveHeading()
    }

    private func updateActiveHeading() {
        let nextID = MarkdownScrollOutlineTracking.activeHeadingID(
            headings: headings,
            orderedTargets: orderedTargets,
            contentOriginY: contentOriginY,
            threshold: max(80, viewportHeight * 0.25)
        )
        if activeHeadingID != nextID {
            activeHeadingID = nextID
        }
    }
}

struct MarkdownEditorScrollOutline: View {
    let headings: [MarkdownOutlineHeading]
    @ObservedObject var activity: MarkdownEditorOutlineActivity
    let ink: Color
    let onSelect: (MarkdownOutlineHeading) -> Void

    var body: some View {
        MarkdownScrollOutline(
            headings: headings,
            activeID: MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                visibleUTF16Offset: activity.visibleUTF16Offset
            ),
            activity: activity.scrollActivity,
            ink: ink,
            onSelect: onSelect
        )
    }
}

/// Scroll-frame changes invalidate only this overlay, rather than rebuilding
/// the Markdown renderer on every scroll tick.
struct MarkdownPreviewScrollOutline: View {
    let headings: [MarkdownOutlineHeading]
    let titles: [Int: String]
    @ObservedObject var headingLocationStore: MarkdownHeadingLocationStore
    let ink: Color
    let viewportHeight: CGFloat
    let onSelect: (MarkdownOutlineHeading, UUID?) -> Void

    var body: some View {
        MarkdownScrollOutline(
            headings: headings,
            activeID: headingLocationStore.activeHeadingID ?? headings.first?.id,
            activity: headingLocationStore.scrollActivity,
            ink: ink
        ) { heading in
            onSelect(heading, headingLocationStore.targetID(for: heading.id))
        }
        .onAppear(perform: configureTracker)
        .onChange(of: headings) { _, _ in configureTracker() }
        .onChange(of: titles) { _, _ in configureTracker() }
        .onChange(of: viewportHeight) { _, _ in configureTracker() }
    }

    private func configureTracker() {
        headingLocationStore.configure(
            headings: headings,
            titles: titles,
            viewportHeight: viewportHeight
        )
    }
}

/// Heading positions are stable in content coordinates; viewport origin changes
/// every scroll frame. Separate preferences keep that scalar motion from
/// re-aggregating the full heading-location array on every frame.
struct MarkdownHeadingLocationsKey: PreferenceKey {
    static let defaultValue: [MarkdownHeadingLocation] = []

    static func reduce(
        value: inout [MarkdownHeadingLocation],
        nextValue: () -> [MarkdownHeadingLocation]
    ) {
        value.append(contentsOf: nextValue())
    }
}

struct MarkdownContentOriginKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// IDs belong to the rendered heading instance, so duplicate titles are distinct
/// even in whole-document previews that preserve cross-section reference links.
private struct MarkdownHeadingLocator: ViewModifier {
    let title: String
    let level: Int
    let sectionID: Int?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .id(id)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: MarkdownHeadingLocationsKey.self,
                        value: [
                            MarkdownHeadingLocation(
                                id: id,
                                title: title,
                                level: level,
                                sectionID: sectionID,
                                y: geometry.frame(in: .named("markdown-reading-content")).minY
                            )
                        ]
                    )
                }
            }
    }
}

extension View {
    @ViewBuilder
    func markdownHeadingLocator(_ content: MarkdownContent, level: Int, sectionID: Int?, enabled: Bool) -> some View {
        if enabled {
            modifier(MarkdownHeadingLocator(title: content.renderPlainText(), level: level, sectionID: sectionID))
        } else {
            self
        }
    }
}

struct MarkdownScrollTargetPosition: Equatable {
    let headingID: Int
    let y: CGFloat
}

enum MarkdownScrollOutlineTracking {
    private struct BaseKey: Hashable {
        let title: String
        let level: Int
    }

    private struct ScopedKey: Hashable {
        let title: String
        let level: Int
        let sectionID: Int
    }

    static func title(for heading: MarkdownOutlineHeading) -> String {
        MarkdownContent(String(repeating: "#", count: heading.level) + " " + heading.title).renderPlainText()
    }

    static func activeHeadingID(
        headings: [MarkdownOutlineHeading],
        visibleUTF16Offset: Int
    ) -> Int? {
        guard !headings.isEmpty else { return nil }

        var lower = 0
        var upper = headings.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if headings[middle].utf16Offset <= visibleUTF16Offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return headings[max(0, lower - 1)].id
    }

    static func orderedTargetPositions(
        headings: [MarkdownOutlineHeading],
        targets: [Int: MarkdownHeadingLocation]
    ) -> [MarkdownScrollTargetPosition] {
        headings.compactMap { heading in
            targets[heading.id].map {
                MarkdownScrollTargetPosition(headingID: heading.id, y: $0.y)
            }
        }
        .sorted { lhs, rhs in
            if lhs.y == rhs.y { return lhs.headingID < rhs.headingID }
            return lhs.y < rhs.y
        }
    }

    static func activeHeadingID(
        headings: [MarkdownOutlineHeading],
        orderedTargets: [MarkdownScrollTargetPosition],
        contentOriginY: CGFloat,
        threshold: CGFloat
    ) -> Int? {
        guard let firstHeading = headings.first else { return nil }
        guard let firstTarget = orderedTargets.first else { return firstHeading.id }

        let documentCutoffY = threshold - contentOriginY
        var lower = 0
        var upper = orderedTargets.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if orderedTargets[middle].y <= documentCutoffY {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        if lower > 0 {
            return orderedTargets[lower - 1].headingID
        }

        // Lazy sections may not have mounted the preceding heading locator yet.
        // Preserve the previous behavior by selecting the canonical heading just
        // before the first rendered target until that target crosses the threshold.
        let upcomingID = firstTarget.headingID
        var headingLower = 0
        var headingUpper = headings.count
        while headingLower < headingUpper {
            let middle = headingLower + (headingUpper - headingLower) / 2
            if headings[middle].id < upcomingID {
                headingLower = middle + 1
            } else {
                headingUpper = middle
            }
        }
        return headingLower > 0 ? headings[headingLower - 1].id : upcomingID
    }

    static func targets(
        headings: [MarkdownOutlineHeading],
        titles: [Int: String],
        locations: [MarkdownHeadingLocation]
    ) -> [Int: MarkdownHeadingLocation] {
        var unscoped: [BaseKey: [MarkdownOutlineHeading]] = [:]
        var scoped: [ScopedKey: MarkdownOutlineHeading] = [:]
        for heading in headings {
            guard let renderedTitle = titles[heading.id] else { continue }
            let base = BaseKey(title: renderedTitle, level: heading.level)
            unscoped[base, default: []].append(heading)
            scoped[ScopedKey(title: renderedTitle, level: heading.level, sectionID: heading.sectionID)] = heading
        }

        var cursors: [BaseKey: Int] = [:]
        var result: [Int: MarkdownHeadingLocation] = [:]
        for location in locations.sorted(by: { $0.y < $1.y }) {
            let base = BaseKey(title: location.title, level: location.level)
            let heading: MarkdownOutlineHeading?
            if let sectionID = location.sectionID {
                heading = scoped[ScopedKey(title: location.title, level: location.level, sectionID: sectionID)]
            } else {
                let cursor = cursors[base, default: 0]
                let bucket = unscoped[base] ?? []
                heading = bucket.indices.contains(cursor) ? bucket[cursor] : nil
                if heading != nil {
                    cursors[base] = cursor + 1
                }
            }
            if let heading, result[heading.id] == nil {
                result[heading.id] = location
            }
        }
        return result
    }
}
