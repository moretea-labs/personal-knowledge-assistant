import AppKit
import SwiftUI

/// Keeps the requested pointer cursor stable while the mouse crosses nested or
/// adjacent interactive SwiftUI regions. A simple per-view arrow reset can
/// otherwise cancel the pointing hand while another clickable region is still hovered.
private final class PointingHandCursorCoordinator {
    static let shared = PointingHandCursorCoordinator()

    private var activeRegionCount = 0

    func enterRegion() {
        activeRegionCount += 1
        NSCursor.pointingHand.set()
    }

    func leaveRegion() {
        activeRegionCount = max(0, activeRegionCount - 1)
        if activeRegionCount == 0 {
            NSCursor.arrow.set()
        } else {
            NSCursor.pointingHand.set()
        }
    }
}

private struct PointingHandCursorModifier: ViewModifier {
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                guard hovering != isHovering else { return }
                isHovering = hovering
                if hovering {
                    PointingHandCursorCoordinator.shared.enterRegion()
                } else {
                    PointingHandCursorCoordinator.shared.leaveRegion()
                }
            }
            .onDisappear {
                guard isHovering else { return }
                isHovering = false
                PointingHandCursorCoordinator.shared.leaveRegion()
            }
    }
}

extension View {
    func pointingHandCursor() -> some View {
        modifier(PointingHandCursorModifier())
    }
}
