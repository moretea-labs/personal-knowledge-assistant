import AppKit
import SwiftUI

struct LeafspanResizableSplit<Leading: View, Trailing: View>: View {
    let minLeadingWidth: CGFloat
    let minTrailingWidth: CGFloat
    let defaultRatio: Double
    let coordinateSpaceName: String
    @Binding var ratio: Double
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = geometry.size.width
            let effectiveMinLeading = min(minLeadingWidth, max(160, totalWidth * 0.45))
            let effectiveMinTrailing = min(minTrailingWidth, max(160, totalWidth * 0.45))
            let maxLeading = max(effectiveMinLeading, totalWidth - effectiveMinTrailing)
            let clampedLeading = min(max(totalWidth * CGFloat(ratio), effectiveMinLeading), maxLeading)
            let trailingWidth = max(0, totalWidth - clampedLeading)

            HStack(spacing: 0) {
                leading()
                    .frame(width: clampedLeading)
                trailing()
                    .frame(width: trailingWidth)
            }
            .overlay(alignment: .leading) {
                LeafspanSplitDividerOverlay(
                    totalWidth: totalWidth,
                    minLeadingWidth: effectiveMinLeading,
                    maxLeadingWidth: maxLeading,
                    defaultRatio: defaultRatio,
                    coordinateSpaceName: coordinateSpaceName,
                    ratio: $ratio
                )
                .offset(x: clampedLeading - 5)
            }
            .coordinateSpace(name: coordinateSpaceName)
        }
    }
}

struct LeafspanSplitDividerOverlay: View {
    let totalWidth: CGFloat
    let minLeadingWidth: CGFloat
    let maxLeadingWidth: CGFloat
    let defaultRatio: Double
    let coordinateSpaceName: String
    @Binding var ratio: Double

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var cursorPushed = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.primary.opacity(0.22) : (isHovering ? Color.primary.opacity(0.14) : NotesGeometry.chromeHairline(for: colorScheme)))
                .frame(width: isDragging || isHovering ? 1.5 : 0.5)
            Capsule()
                .fill(Color.primary.opacity(isDragging ? 0.48 : (isHovering ? 0.28 : 0)))
                .frame(width: 3.5, height: 34)
                .animation(.easeOut(duration: 0.14), value: isHovering)
                .animation(.easeOut(duration: 0.10), value: isDragging)
        }
        .frame(width: 10)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            updateCursor()
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        updateCursor()
                    }
                    guard totalWidth > 0 else { return }
                    let clamped = min(max(value.location.x, minLeadingWidth), maxLeadingWidth)
                    ratio = Double(clamped / totalWidth)
                }
                .onEnded { _ in
                    isDragging = false
                    updateCursor()
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.18)) {
                ratio = defaultRatio
            }
        }
        .onDisappear {
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
    }

    private func updateCursor() {
        let shouldShow = isHovering || isDragging
        if shouldShow && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}
