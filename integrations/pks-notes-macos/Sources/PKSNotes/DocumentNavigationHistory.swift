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
    @State private var section: Int?
    @State private var restored = false

    func body(content: Content) -> some View {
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
    }
}

struct DocumentHistoryControls: View {
    @ObservedObject var history: DocumentNavigationHistory
    let loading: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    @Environment(\.notesLanguage) private var language

    var body: some View {
        HStack(spacing: 3) {
            Button(action: onBack) { Image(systemName: "chevron.left").frame(width: 24, height: 28) }
                .disabled(!history.canGoBack || loading)
                .help(language.text("Back") + (history.backName.map { " · " + $0 } ?? ""))
                .accessibilityLabel(language.text("Back"))
                .accessibilityIdentifier("pks-navigation-back")
                .keyboardShortcut("[", modifiers: .command)
            Button(action: onForward) { Image(systemName: "chevron.right").frame(width: 24, height: 28) }
                .disabled(!history.canGoForward || loading)
                .help(language.text("Forward") + (history.forwardName.map { " · " + $0 } ?? ""))
                .accessibilityLabel(language.text("Forward"))
                .accessibilityIdentifier("pks-navigation-forward")
                .keyboardShortcut("]", modifiers: .command)
        }.buttonStyle(.plain)
    }
}
