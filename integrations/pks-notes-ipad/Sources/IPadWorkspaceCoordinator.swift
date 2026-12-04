import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var documents: [LeafspanDocument] = []
    @Published var selectedDocument: LeafspanDocument?
    @Published var errorMessage: String?

    private let access = SecurityScopedWorkspaceAccess()
    private var accessingURL: URL?

    func openWorkspace(_ url: URL) {
        releaseAccess()

        let didStart = access.beginAccess(to: url)
        accessingURL = didStart ? url : nil
        root = url
        selectedDocument = nil
        refresh()
    }

    func refresh() {
        guard let root else { return }
        do {
            documents = try LeafspanWorkspaceScanner.scan(root: root)
            errorMessage = nil
        } catch {
            documents = []
            errorMessage = error.localizedDescription
        }
    }

    func releaseAccess() {
        guard let accessingURL else { return }
        access.endAccess(to: accessingURL)
        self.accessingURL = nil
    }
}
