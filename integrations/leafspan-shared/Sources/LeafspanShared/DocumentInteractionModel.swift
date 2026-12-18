import Foundation

public enum LeafspanDocumentCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case read
    case edit
    case search
    case outline
    case zoom
    case linkNavigation
    case companion
    case export
    case annotate
    case ink
    case objectSelection
}

public enum LeafspanDocumentPresentationMode: String, Codable, Hashable, Sendable {
    case read
    case edit
    case mindMap
    case annotate
    case write
    case select
    case review
}

public enum LeafspanWorkspaceLayoutMode: String, Codable, Hashable, Sendable {
    case browse
    case focus
    case split
}

public enum LeafspanWorkspaceNavigationVisibility: String, Codable, Hashable, Sendable {
    case shown
    case hidden
}

public enum LeafspanWorkspaceFocusedPane: String, Codable, Hashable, Sendable {
    case primary
    case companion
}

public enum LeafspanWorkspaceInspectorMode: String, Codable, Hashable, Sendable {
    case none
    case outline
    case relationships
    case properties
}

public enum LeafspanInputTool: String, Codable, Hashable, Sendable {
    case none
    case text
    case pen
    case highlighter
    case eraser
    case lasso
    case objectSelection
}

public struct LeafspanInputPolicy: Codable, Equatable, Sendable {
    public var pencilTool: LeafspanInputTool
    public var fingerNavigates: Bool
    public var fingerDraws: Bool
    public var keyboardEditsText: Bool
    public var trackpadSelects: Bool

    public init(
        pencilTool: LeafspanInputTool = .none,
        fingerNavigates: Bool = true,
        fingerDraws: Bool = false,
        keyboardEditsText: Bool = true,
        trackpadSelects: Bool = true
    ) {
        self.pencilTool = pencilTool
        self.fingerNavigates = fingerNavigates
        self.fingerDraws = fingerDraws
        self.keyboardEditsText = keyboardEditsText
        self.trackpadSelects = trackpadSelects
    }

    public static let notebookDefault = LeafspanInputPolicy()
}

public struct LeafspanDocumentViewportState: Codable, Equatable, Sendable {
    public var page: Int?
    public var scrollAnchor: String?
    public var zoom: Double
    public var offsetX: Double
    public var offsetY: Double

    public init(
        page: Int? = nil,
        scrollAnchor: String? = nil,
        zoom: Double = 1,
        offsetX: Double = 0,
        offsetY: Double = 0
    ) {
        self.page = page
        self.scrollAnchor = scrollAnchor
        self.zoom = zoom
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

public struct LeafspanDocumentSessionState: Codable, Equatable, Sendable {
    public let documentID: String
    public let kind: LeafspanDocumentKind
    public var presentationMode: LeafspanDocumentPresentationMode
    public var viewport: LeafspanDocumentViewportState
    public var selectedObjectID: String?
    public var activeTool: LeafspanInputTool

    public init(
        documentID: String,
        kind: LeafspanDocumentKind,
        presentationMode: LeafspanDocumentPresentationMode? = nil,
        viewport: LeafspanDocumentViewportState = .init(),
        selectedObjectID: String? = nil,
        activeTool: LeafspanInputTool = .none
    ) {
        self.documentID = documentID
        self.kind = kind
        self.presentationMode = presentationMode ?? kind.defaultPresentationMode
        self.viewport = viewport
        self.selectedObjectID = selectedObjectID
        self.activeTool = activeTool
    }
}

public struct LeafspanWorkspaceInteractionState: Codable, Equatable, Sendable {
    public var layout: LeafspanWorkspaceLayoutMode
    public var navigation: LeafspanWorkspaceNavigationVisibility
    public var focusedPane: LeafspanWorkspaceFocusedPane
    public var inspector: LeafspanWorkspaceInspectorMode
    public var primaryDocumentID: String?
    public var companionDocumentID: String?
    public var inputPolicy: LeafspanInputPolicy

    public init(
        layout: LeafspanWorkspaceLayoutMode = .browse,
        navigation: LeafspanWorkspaceNavigationVisibility = .shown,
        focusedPane: LeafspanWorkspaceFocusedPane = .primary,
        inspector: LeafspanWorkspaceInspectorMode = .none,
        primaryDocumentID: String? = nil,
        companionDocumentID: String? = nil,
        inputPolicy: LeafspanInputPolicy = .notebookDefault
    ) {
        self.layout = layout
        self.navigation = navigation
        self.focusedPane = focusedPane
        self.inspector = inspector
        self.primaryDocumentID = primaryDocumentID
        self.companionDocumentID = companionDocumentID
        self.inputPolicy = inputPolicy
    }

    public var activeDocumentID: String? {
        switch focusedPane {
        case .primary:
            return primaryDocumentID
        case .companion:
            return companionDocumentID ?? primaryDocumentID
        }
    }

    public mutating func setInspector(_ mode: LeafspanWorkspaceInspectorMode) {
        inspector = mode
    }

    public mutating func toggleInspector(_ mode: LeafspanWorkspaceInspectorMode) {
        inspector = (inspector == mode) ? .none : mode
    }

    public mutating func closeInspector() {
        inspector = .none
    }

    public func isInspectorPresented(
        _ mode: LeafspanWorkspaceInspectorMode,
        for documentID: String?
    ) -> Bool {
        guard mode != .none, inspector == mode else { return false }
        guard let documentID else { return true }
        return activeDocumentID == documentID
    }
}

public extension LeafspanDocumentKind {
    var capabilities: Set<LeafspanDocumentCapability> {
        switch self {
        case .markdown:
            [.read, .edit, .search, .outline, .linkNavigation, .companion, .export]
        case .pdf:
            [.read, .search, .zoom, .linkNavigation, .companion, .annotate, .export]
        case .image:
            [.read, .zoom, .export]
        case .mindMap:
            [.read, .edit, .zoom, .objectSelection, .export]
        case .handwritten:
            [.read, .edit, .ink, .objectSelection, .zoom, .companion, .export]
        case .folder, .other:
            []
        }
    }

    var defaultPresentationMode: LeafspanDocumentPresentationMode {
        switch self {
        case .markdown, .pdf, .image, .mindMap, .folder, .other:
            .read
        case .handwritten:
            .write
        }
    }
}
