import SwiftUI
import MarkdownUI
import AppKit

/// Presentation only: the full outline and Markdown navigation remain the owners
/// of heading identity and source positions.
struct MarkdownScrollOutline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let headings: [MarkdownOutlineHeading]
    let activeID: Int?
    let activity: UInt64
    let ink: Color
    let onSelect: (MarkdownOutlineHeading) -> Void
    @State private var hovering = false
    @State private var recentlyScrolled = false
    @FocusState private var focusedID: Int?

    private var expanded: Bool { hovering || focusedID != nil }

    var body: some View {
        let minimumHeadingLevel = headings.map(\.level).min() ?? 1
        GeometryReader { geometry in
            HStack(spacing: 0) {
                if expanded {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(headings) { heading in
                                    Button {
                                        onSelect(heading)
                                        hovering = false
                                        focusedID = nil
                                    } label: {
                                        Text(.init(heading.title))
                                            .font(.system(size: 12, weight: heading.id == activeID ? .semibold : .regular))
                                            .foregroundStyle(ink.opacity(heading.id == activeID ? 0.95 : 0.68))
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.leading, heading.level == minimumHeadingLevel ? 0 : 10)
                                            .padding(.vertical, 4)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .focused($focusedID, equals: heading.id)
                                    .accessibilityAddTraits(heading.id == activeID ? .isSelected : [])
                                    .accessibilityIdentifier("pks-scroll-outline-heading-\(heading.id)")
                                    .id(heading.id)
                                }
                            }
                            .padding(10)
                        }
                        .scrollIndicators(.hidden)
                        .frame(width: min(220, max(80, geometry.size.width - 60)),
                               height: min(CGFloat(headings.count) * 26 + 20, max(40, min(260, geometry.size.height - 48))))
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .onAppear {
                            if let activeID { proxy.scrollTo(activeID, anchor: .center) }
                        }
                    }
                }
                Button {
                    hovering = true
                } label: {
                    VStack(spacing: 3) {
                        Circle()
                            .fill(ink.opacity(0.28))
                            .frame(width: 4, height: 4)
                        Circle()
                            .fill(ink.opacity(0.50))
                            .frame(width: 5, height: 5)
                        Circle()
                            .fill(ink.opacity(0.28))
                            .frame(width: 4, height: 4)
                    }
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Document outline")
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .opacity((recentlyScrolled || hovering || focusedID != nil) ? 1 : 0.32)
            .allowsHitTesting(true)
            .accessibilityHidden(false)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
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
        .accessibilityIdentifier("pks-markdown-scroll-outline")
    }
}

/// Require a deliberate scroll burst, not minor reading adjustments.
struct MarkdownOutlineScrollGate {
    private static let burstGap: TimeInterval = 0.42
    private static let revealDistance: CGFloat = 120

    private var lastTime: TimeInterval?
    private var travel: CGFloat = 0
    private var sampleCount = 0
    private var triggered = false

    mutating func record(delta: CGFloat, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let distance = abs(delta)
        guard distance > 0.5 else { return false }

        if lastTime.map({ now - $0 > Self.burstGap }) ?? true {
            travel = 0
            sampleCount = 0
            triggered = false
        }

        lastTime = now
        guard !triggered else { return false }

        travel += distance
        sampleCount += 1
        if distance >= Self.revealDistance || (sampleCount >= 2 && travel >= Self.revealDistance) {
            triggered = true
            return true
        }
        return false
    }
}

struct MarkdownHeadingLocation: Equatable {
    let id: UUID
    let title: String
    let level: Int
    let sectionID: Int?
    let y: CGFloat
}

struct MarkdownEditorScrollOutline: View {
    let headings: [MarkdownOutlineHeading]
    @ObservedObject var activity: MarkdownEditorOutlineActivity
    let ink: Color
    let onSelect: (MarkdownOutlineHeading) -> Void

    var body: some View {
        MarkdownScrollOutline(
            headings: headings,
            activeID: headings.last(where: { $0.utf16Offset <= activity.visibleUTF16Offset })?.id ?? headings.first?.id,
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
    let locations: [MarkdownHeadingLocation]
    let contentOriginY: CGFloat
    let ink: Color
    let viewportHeight: CGFloat
    let onSelect: (MarkdownOutlineHeading, UUID?) -> Void
    @State private var activity: UInt64 = 0
    @State private var activeID: Int?
    @State private var targets: [Int: MarkdownHeadingLocation] = [:]
    @State private var scrollGate = MarkdownOutlineScrollGate()

    var body: some View {
        MarkdownScrollOutline(headings: headings, activeID: activeID ?? headings.first?.id,
                              activity: activity, ink: ink) { heading in
            onSelect(heading, targets[heading.id]?.id)
        }
        .onChange(of: locations, initial: true) { _, new in
            targets = MarkdownScrollOutlineTracking.targets(headings: headings, titles: titles, locations: new)
            updateActiveID()
        }
        .onChange(of: contentOriginY, initial: true) { old, new in
            if scrollGate.record(delta: new - old) {
                activity &+= 1
            }
            updateActiveID()
        }
    }

    private func updateActiveID() {
        let threshold = max(80, viewportHeight * 0.25)
        let nextID: Int?
        if let current = headings.last(where: {
            targets[$0.id].map { $0.y + contentOriginY <= threshold } ?? false
        }) {
            nextID = current.id
        } else if let upcoming = headings.first(where: { targets[$0.id] != nil }) {
            nextID = headings.last(where: { $0.id < upcoming.id })?.id ?? upcoming.id
        } else {
            nextID = headings.first?.id
        }
        if activeID != nextID {
            activeID = nextID
        }
    }
}

struct MarkdownScrollMetrics: Equatable {
    var locations: [MarkdownHeadingLocation] = []
    var contentOriginY: CGFloat?
}

struct MarkdownScrollMetricsKey: PreferenceKey {
    static let defaultValue = MarkdownScrollMetrics(contentOriginY: nil)

    static func reduce(value: inout MarkdownScrollMetrics, nextValue: () -> MarkdownScrollMetrics) {
        let next = nextValue()
        value.locations.append(contentsOf: next.locations)
        if let contentOriginY = next.contentOriginY {
            value.contentOriginY = contentOriginY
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
                        key: MarkdownScrollMetricsKey.self,
                        value: MarkdownScrollMetrics(locations: [
                            MarkdownHeadingLocation(
                                id: id,
                                title: title,
                                level: level,
                                sectionID: sectionID,
                                y: geometry.frame(in: .named("markdown-reading-content")).minY
                            )
                        ], contentOriginY: nil)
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
