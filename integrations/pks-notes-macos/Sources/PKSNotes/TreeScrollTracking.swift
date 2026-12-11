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
    let isActive: Bool
    @State private var position: String?

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: $position, anchor: .top)
            .onChange(of: position) { _, path in
                guard isActive else { return }
                tracking.currentPath = path
            }
            .onReceive(tracking.$restoration) { path in
                guard isActive else { return }
                position = path
            }
    }
}

extension View {
    func trackTreeScroll(_ tracking: TreeScrollTracking, isActive: Bool = true) -> some View {
        modifier(TreeScrollTrackingModifier(tracking: tracking, isActive: isActive))
    }
}
