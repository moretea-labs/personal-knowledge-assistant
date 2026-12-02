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

    private func titleOpacity(at index: Int) -> Double {
        guard let center = headings.firstIndex(where: { $0.id == (hoveredID ?? focusedID ?? activeID) }) else { return 0.68 }
        switch abs(index - center) {
        case 0: return 0.95
        case 1: return 0.70
        case 2: return 0.56
        default: return 0.44
        }
    }

    @State private var hoveredID: Int?

    var body: some View {
        GeometryReader { geometry in
            HStack {
                Spacer(minLength: 0)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(Array(headings.enumerated()), id: \.element.id) { index, heading in
                                Button {
                                    onSelect(heading)
                                } label: {
                                    HStack(spacing: 10) {
                                        if expanded {
                                            Text(.init(heading.title))
                                                .font(.system(size: 12, weight: heading.id == activeID ? .semibold : .regular))
                                                .foregroundStyle(ink.opacity(titleOpacity(at: index)))
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.leading, heading.level == headings.map(\.level).min() ? 0 : 12)
                                        }
                                        Circle()
                                            .fill(ink.opacity(heading.id == activeID ? 0.78 : (expanded ? titleOpacity(at: index) * 0.42 : 0.26)))
                                            .frame(width: heading.id == activeID ? 7 : 4,
                                                   height: heading.id == activeID ? 7 : 4)
                                            .frame(width: 12, height: 24)
                                    }
                                    .foregroundStyle(ink)
                                    .padding(.horizontal, expanded ? 10 : 5)
                                    .frame(minHeight: 24)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { inside in
                                    if inside { hoveredID = heading.id }
                                    else if hoveredID == heading.id { hoveredID = nil }
                                }
                                .focused($focusedID, equals: heading.id)
                                .accessibilityLabel(Text(.init(heading.title)))
                                .accessibilityAddTraits(heading.id == activeID ? .isSelected : [])
                                .accessibilityIdentifier("pks-scroll-outline-heading-\(heading.id)")
                                .id(heading.id)
                            }
                        }
                        .padding(.vertical, 8)
                        .opacity(recentlyScrolled || expanded ? 1 : 0)
                    }
                    .scrollIndicators(.hidden)
                    .frame(width: expanded ? min(260, geometry.size.width - 32) : 24,
                           height: min(CGFloat(headings.count) * 24 + 16, max(24, geometry.size.height - 48)))
                    .background {
                        if expanded {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(.thinMaterial)
                                .shadow(color: .black.opacity(0.045), radius: 5, y: 2)
                        }
                    }
                    .onChange(of: activeID) { _, value in
                        guard !expanded, let value else { return }
                        proxy.scrollTo(value, anchor: .center)
                    }
                    .contentShape(Rectangle())
                    .background { MarkdownOutlineHoverRegion { hovering = $0 } }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: recentlyScrolled)
                }
                .padding(.trailing, 12)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .task(id: activity) {
            guard activity > 0 else { return }
            recentlyScrolled = true
            do { try await Task.sleep(for: .seconds(1.8)) }
            catch { return }
            recentlyScrolled = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-markdown-scroll-outline")
    }
}

/// NSScrollView can consume SwiftUI hover regions. Track the viewport without
/// intercepting text selection, wheel events, or the heading buttons.
private struct MarkdownOutlineHoverRegion: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> HoverView {
        let view = HoverView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ view: HoverView, context: Context) {
        view.onHover = onHover
    }

    final class HoverView: NSView {
        var onHover: (Bool) -> Void = { _ in }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil
            ))
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { onHover(true) }
        override func mouseExited(with event: NSEvent) { onHover(false) }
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
    let ink: Color
    let viewportHeight: CGFloat
    let onSelect: (MarkdownOutlineHeading, UUID?) -> Void
    @State private var activity: UInt64 = 0
    @State private var activeID: Int?

    var body: some View {
        let targets = MarkdownScrollOutlineTracking.targets(headings: headings, titles: titles, locations: locations)
        MarkdownScrollOutline(headings: headings, activeID: activeID ?? headings.first?.id,
                              activity: activity, ink: ink) { heading in
            onSelect(heading, targets[heading.id]?.id)
        }
        .onChange(of: locations, initial: true) { old, new in
            let oldY = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0.y) })
            if new.contains(where: { item in oldY[item.id].map { abs($0 - item.y) > 0.5 } ?? false }) {
                activity &+= 1
            }
            if let current = headings.last(where: {
                targets[$0.id].map { $0.y <= max(80, viewportHeight * 0.25) } ?? false
            }) {
                activeID = current.id
            } else if let upcoming = headings.first(where: { targets[$0.id] != nil }) {
                activeID = headings.last(where: { $0.id < upcoming.id })?.id ?? upcoming.id
            }
        }
    }
}

struct MarkdownHeadingLocationsKey: PreferenceKey {
    static let defaultValue: [MarkdownHeadingLocation] = []
    static func reduce(value: inout [MarkdownHeadingLocation], nextValue: () -> [MarkdownHeadingLocation]) {
        value.append(contentsOf: nextValue())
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
                    Color.clear.preference(key: MarkdownHeadingLocationsKey.self, value: [
                        MarkdownHeadingLocation(id: id, title: title, level: level, sectionID: sectionID,
                                                y: geometry.frame(in: .named("markdown-reading-viewport")).minY)
                    ])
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
    static func title(for heading: MarkdownOutlineHeading) -> String {
        MarkdownContent(String(repeating: "#", count: heading.level) + " " + heading.title).renderPlainText()
    }

    static func targets(
        headings: [MarkdownOutlineHeading],
        titles: [Int: String],
        locations: [MarkdownHeadingLocation]
    ) -> [Int: MarkdownHeadingLocation] {
        var result: [Int: MarkdownHeadingLocation] = [:]
        for location in locations.sorted(by: { $0.y < $1.y }) {
            if let heading = headings.first(where: {
                result[$0.id] == nil && titles[$0.id] == location.title && $0.level == location.level
                    && (location.sectionID == nil || $0.sectionID == location.sectionID)
            }) {
                result[heading.id] = location
            }
        }
        return result
    }
}
