import CoreGraphics
import Foundation

public enum LeafspanPaneClass: String, Sendable {
    case compact
    case balanced
    case expanded
}

public struct LeafspanAdaptiveLayout: Equatable, Sendable {
    public let paneClass: LeafspanPaneClass
    public let showsPersistentSidebar: Bool
    public let supportsThreeColumns: Bool
    public let supportsInspectorBesideContent: Bool

    public init(
        paneClass: LeafspanPaneClass,
        showsPersistentSidebar: Bool,
        supportsThreeColumns: Bool,
        supportsInspectorBesideContent: Bool
    ) {
        self.paneClass = paneClass
        self.showsPersistentSidebar = showsPersistentSidebar
        self.supportsThreeColumns = supportsThreeColumns
        self.supportsInspectorBesideContent = supportsInspectorBesideContent
    }

    public static func resolve(width: CGFloat) -> LeafspanAdaptiveLayout {
        switch width {
        case ..<700:
            return .init(
                paneClass: .compact,
                showsPersistentSidebar: false,
                supportsThreeColumns: false,
                supportsInspectorBesideContent: false
            )
        case ..<1050:
            return .init(
                paneClass: .balanced,
                showsPersistentSidebar: true,
                supportsThreeColumns: false,
                supportsInspectorBesideContent: false
            )
        default:
            return .init(
                paneClass: .expanded,
                showsPersistentSidebar: true,
                supportsThreeColumns: true,
                supportsInspectorBesideContent: width >= 1280
            )
        }
    }
}
