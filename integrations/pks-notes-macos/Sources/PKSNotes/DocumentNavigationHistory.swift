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
            .opacity(history.canGoBack && !loading ? 1 : 0.36)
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
            .opacity(history.canGoForward && !loading ? 1 : 0.36)
            .help(language.text("Forward") + (history.forwardName.map { " · " + $0 } ?? ""))
            .accessibilityLabel(language.text("Forward"))
            .accessibilityIdentifier("pks-navigation-forward")
            .keyboardShortcut("]", modifiers: .command)
        }
    }

    private func historySymbol(_ symbol: String, hovered: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(hovered ? Color.primary : Color.secondary)
            .frame(width: 28, height: 28)
            .background(
                hovered ? Color.primary.opacity(0.06) : .clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
    }
}
