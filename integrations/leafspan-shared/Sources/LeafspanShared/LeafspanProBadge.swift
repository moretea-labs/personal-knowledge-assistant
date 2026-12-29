import SwiftUI

/// Subtle, restrained `PRO` capsule badge shown on gated actions only while Pro is locked.
public struct LeafspanProBadge: View {
    public var compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        Text("PRO")
            .font(.system(size: compact ? 8.5 : 9.5, weight: .bold, design: .rounded))
            .tracking(0.4)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, compact ? 4.5 : 5.5)
            .padding(.vertical, compact ? 1.5 : 2)
            .background(
                Capsule()
                    .fill(Color.accentColor.opacity(0.14))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.75)
            )
            .accessibilityLabel("Pro")
    }
}
