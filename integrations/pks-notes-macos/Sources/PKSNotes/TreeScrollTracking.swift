import SwiftUI

/// Scroll feedback stays in the scroll view. Only explicit restoration requests
/// publish; a wheel gesture must never invalidate the document/window body.
@MainActor
final class TreeScrollTracking: ObservableObject {
    var currentPath: String?
    @Published private(set) var restoration: String?

    func restore(_ path: String?) {
        currentPath = path
        restoration = path
    }
}

private struct TreeScrollTrackingModifier: ViewModifier {
    @ObservedObject var tracking: TreeScrollTracking
    @State private var position: String?

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: $position, anchor: .top)
            .onChange(of: position) { _, path in tracking.currentPath = path }
            .onReceive(tracking.$restoration) { path in position = path }
    }
}

extension View {
    func trackTreeScroll(_ tracking: TreeScrollTracking) -> some View {
        modifier(TreeScrollTrackingModifier(tracking: tracking))
    }
}
