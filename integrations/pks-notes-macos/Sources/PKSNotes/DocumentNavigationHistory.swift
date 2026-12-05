import SwiftUI

@MainActor
final class DocumentNavigationHistory: ObservableObject {
    struct Visit: Equatable {
        let url: URL
        let page: Int?
        let anchor: PDFSourceAnchor?
    }
    @Published private(set) var visits: [Visit] = []
    @Published private(set) var index = -1
    // Session-local presentation metadata; scroll feedback never publishes.
    var readingSections: [String: Int] = [:]
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index >= 0 && index + 1 < visits.count }
    var backName: String? { canGoBack ? visits[index - 1].url.deletingPathExtension().lastPathComponent : nil }
    var forwardName: String? { canGoForward ? visits[index + 1].url.deletingPathExtension().lastPathComponent : nil }

    func reset() {
        visits = []
        index = -1
        readingSections = [:]
    }

    func removePath(_ item: URL) {
        let removal = WorkspacePathRemoval(url: item)
        let oldVisits = visits
        let oldIndex = index
        let indexed = oldVisits.enumerated()
        let kept = indexed.filter { !removal.contains($0.element.url) }

        if kept.count != oldVisits.count {
            visits = kept.map(\.element)
            if visits.isEmpty {
                index = -1
            } else {
                let keptThroughCursor = kept.filter { $0.offset <= oldIndex }.count
                index = keptThroughCursor > 0 ? keptThroughCursor - 1 : 0
            }
        }
        readingSections = removal.removingPathKeys(readingSections)
    }

    func replacePath(_ old: URL, with new: URL) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        let rebasedVisits = visits.map { visit in
            guard let url = mutation.rebased(visit.url) else { return visit }
            return Visit(url: url, page: visit.page, anchor: visit.anchor)
        }
        if rebasedVisits != visits {
            visits = rebasedVisits
        }
        readingSections = mutation.rebasingPathKeys(readingSections)
    }

    func record(_ visit: Visit, restoring target: Int? = nil) {
        if let target, visits.indices.contains(target), visits[target] == visit {
            if index != target { index = target }
            return
        }
        if visits.indices.contains(index), visits[index] == visit { return }
        visits = Array(visits.prefix(index + 1)) + [visit]
        if visits.count > 100 { visits.removeFirst(visits.count - 100) }
        index = visits.count - 1
    }
}

struct ReadingPositionRestoration: ViewModifier {
    let identity: String
    let history: DocumentNavigationHistory
    let ready: Bool
    let hasExplicitTarget: Bool
    var enabled: Bool = true
    @State private var section: Int?
    @State private var restored = false

    func body(content: Content) -> some View {
        if enabled {
            content
                .scrollPosition(id: $section, anchor: .top)
                .onChange(of: section) { _, value in
                    if ready, restored, let value { history.readingSections[identity] = value }
                }
                .task(id: ready) {
                    guard ready, !restored else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if !hasExplicitTarget { section = history.readingSections[identity] }
                    restored = true
                }
        } else {
            content
        }
    }
}

struct DocumentHistoryControls: View {
    @ObservedObject var history: DocumentNavigationHistory
    let loading: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    @Environment(\.notesLanguage) private var language
    @State private var hoveringBack = false
    @State private var hoveringForward = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onBack) {
                historySymbol("chevron.left", hovered: hoveringBack)
            }
            .buttonStyle(.plain)
            .onHover { hoveringBack = $0 }
            .disabled(!history.canGoBack || loading)
            .opacity(LeafspanSemanticTokens.enabledOpacity(history.canGoBack && !loading))
            .help(language.text("Back") + (history.backName.map { " · " + $0 } ?? ""))
            .accessibilityLabel(language.text("Back"))
            .accessibilityIdentifier("pks-navigation-back")
            .keyboardShortcut("[", modifiers: .command)

            Button(action: onForward) {
                historySymbol("chevron.right", hovered: hoveringForward)
            }
            .buttonStyle(.plain)
            .onHover { hoveringForward = $0 }
            .disabled(!history.canGoForward || loading)
            .opacity(LeafspanSemanticTokens.enabledOpacity(history.canGoForward && !loading))
            .help(language.text("Forward") + (history.forwardName.map { " · " + $0 } ?? ""))
            .accessibilityLabel(language.text("Forward"))
            .accessibilityIdentifier("pks-navigation-forward")
            .keyboardShortcut("]", modifiers: .command)
        }
    }

    private func historySymbol(_ symbol: String, hovered: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: LeafspanRawTokens.Control.compactSymbol, weight: .semibold))
            .modifier(LeafspanChromeIconLabel(hovered: hovered))
    }
}
