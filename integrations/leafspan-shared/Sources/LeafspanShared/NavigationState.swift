import Foundation

public enum LeafspanPrimarySection: String, CaseIterable, Codable, Hashable, Sendable {
    case files
    case search
}

public struct LeafspanNavigationState: Equatable, Sendable {
    public var section: LeafspanPrimarySection
    public var selectedDocumentURL: URL?
    public var inspectorPresented: Bool

    public init(
        section: LeafspanPrimarySection = .files,
        selectedDocumentURL: URL? = nil,
        inspectorPresented: Bool = false
    ) {
        self.section = section
        self.selectedDocumentURL = selectedDocumentURL
        self.inspectorPresented = inspectorPresented
    }
}
