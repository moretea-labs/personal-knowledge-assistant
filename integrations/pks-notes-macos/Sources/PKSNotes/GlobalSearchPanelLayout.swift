import AppKit
import SwiftUI

/// Spotlight / HapiGo style floating panel geometry, top-anchored animated
/// expansion, and glass surface styling for `GlobalSearchFeature`.
@MainActor
enum GlobalSearchPanelLayout {
    static let compactSize = NSSize(width: 680, height: 60)
    static let expandedSize = NSSize(width: 760, height: 520)

    static func configureFloatingPanel(
        _ window: NSPanel,
        contentView: NSView,
        initialSize: NSSize
    ) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isFloatingPanel = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = true
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.transient, .fullScreenAuxiliary]
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = contentView
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let topAnchorY = frame.maxY - 120
            window.setFrameOrigin(NSPoint(
                x: frame.midX - initialSize.width / 2,
                y: topAnchorY - initialSize.height
            ))
        } else {
            window.center()
        }
    }

    static func animateExpansion(of panel: NSPanel, expanded: Bool) {
        let targetSize = expanded ? expandedSize : compactSize
        let currentFrame = panel.frame
        let newFrame = NSRect(
            x: currentFrame.midX - targetSize.width / 2,
            y: currentFrame.maxY - targetSize.height,
            width: targetSize.width,
            height: targetSize.height
        )
        NSAnimationContext.runAnimationGroup { context in
            context.duration = expanded ? 0.18 : 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(newFrame, display: true)
        }
    }
}

struct GlobalSearchGlassSurfaceModifier: ViewModifier {
    let isExpanded: Bool

    func body(content: Content) -> some View {
        let cornerRadius: CGFloat = isExpanded ? 14 : 16
        content
            .frame(
                width: isExpanded ? GlobalSearchPanelLayout.expandedSize.width : GlobalSearchPanelLayout.compactSize.width,
                height: isExpanded ? GlobalSearchPanelLayout.expandedSize.height : GlobalSearchPanelLayout.compactSize.height,
                alignment: .top
            )
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .animation(.spring(response: 0.2, dampingFraction: 0.88), value: isExpanded)
    }
}


struct GlobalSearchCompactEscBadge: View {
    var body: some View {
        Text("Esc")
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct GlobalSearchCloseCircleButton: View {
    let language: AppLanguage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.05), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(language.localized(en: "Close (Esc)", zh: "关闭 (Esc)", ja: "閉じる (Esc)"))
        .accessibilityLabel(language.localized(en: "Close global search", zh: "关闭全局搜索", ja: "グローバル検索を閉じる"))
        .accessibilityIdentifier("leafspan-global-search-cancel")
    }
}
