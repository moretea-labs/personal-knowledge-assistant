import LeafspanShared
import SwiftUI
import UIKit

@MainActor
final class IPadPlatformServices: ObservableObject {
    @Published var isWorkspacePickerPresented = false
    @Published var isQuickOpenPresented = false
    @Published var isNewNoteRequested = false
    @Published var isNewHandwrittenRequested = false
    @Published var closeActiveTabTrigger = 0
    @Published var switchTabRequest: IPadTabSwitchRequest?
    @Published var isDocumentImporterPresented = false
    @Published var isAppearanceRequested = false
    @Published var isSettingsPresented = false
    @Published var shareCurrentDocumentTrigger = 0
    @Published var shareRequest: IPadShareRequest?
    @Published var pendingDeepLinkAction: LeafspanDeepLinkAction?
    @Published var pendingSpotlightDocumentURL: URL?

    func requestWorkspacePicker() {
        isWorkspacePickerPresented = true
    }

    func requestQuickOpen() {
        isQuickOpenPresented = true
    }

    func requestNewNote() {
        isNewNoteRequested = true
    }

    func requestNewHandwritten() {
        isNewHandwrittenRequested = true
    }

    func requestCloseActiveTab() {
        closeActiveTabTrigger &+= 1
    }

    func requestSwitchTab(delta: Int) {
        switchTabRequest = IPadTabSwitchRequest(delta: delta)
    }

    func requestDocumentImporter() {
        isDocumentImporterPresented = true
    }

    func copyText(_ value: String) {
        UIPasteboard.general.string = value
    }

    func copyImage(_ image: UIImage) {
        UIPasteboard.general.image = image
    }

    func requestAppearance() {
        isAppearanceRequested = true
    }

    func requestSettings() {
        isSettingsPresented = true
    }

    func requestShareCurrentDocument() {
        shareCurrentDocumentTrigger &+= 1
    }

    func share(url: URL) {
        shareRequest = IPadShareRequest(items: [url])
    }

    func requestOpenSpotlightDocument(at url: URL) {
        pendingSpotlightDocumentURL = url
    }
}

struct IPadTabSwitchRequest: Identifiable, Equatable {
    let id = UUID()
    let delta: Int
}

struct IPadShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct IPadActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(
        context: Context
    ) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}

final class IPadDocumentCommandTarget: ObservableObject {
    var save: () -> Void = {}
    var toggleEditing: () -> Void = {}
    var toggleSplit: () -> Void = {}
    var toggleMindMap: () -> Void = {}
    var find: () -> Void = {}
    var findNext: () -> Void = {}
    var findPrevious: () -> Void = {}

    func clear() {
        save = {}
        toggleEditing = {}
        toggleSplit = {}
        toggleMindMap = {}
        find = {}
        findNext = {}
        findPrevious = {}
    }
}

struct IPadDocumentCommandActions: Equatable {
    let target: IPadDocumentCommandTarget
    let canSave: Bool
    let isSplitActive: Bool
    let isLivePreview: Bool

    init(
        target: IPadDocumentCommandTarget,
        canSave: Bool,
        isSplitActive: Bool = false,
        isLivePreview: Bool = false
    ) {
        self.target = target
        self.canSave = canSave
        self.isSplitActive = isSplitActive
        self.isLivePreview = isLivePreview
    }

    func save() { target.save() }
    func toggleEditing() { target.toggleEditing() }
    func toggleSplit() { target.toggleSplit() }
    func toggleMindMap() { target.toggleMindMap() }
    func find() { target.find() }
    func findNext() { target.findNext() }
    func findPrevious() { target.findPrevious() }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.target === rhs.target
            && lhs.canSave == rhs.canSave
            && lhs.isSplitActive == rhs.isSplitActive
            && lhs.isLivePreview == rhs.isLivePreview
    }
}

private struct IPadDocumentCommandActionsKey: FocusedValueKey {
    typealias Value = IPadDocumentCommandActions
}

extension FocusedValues {
    var leafspanDocumentCommands: IPadDocumentCommandActions? {
        get { self[IPadDocumentCommandActionsKey.self] }
        set { self[IPadDocumentCommandActionsKey.self] = newValue }
    }
}

struct LeafspanIPadCommands: Commands {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var appearance: IPadAppearanceStore
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.leafspanDocumentCommands)
    private var documentCommands

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(String(localized: "New Note")) {
                platform.requestNewNote()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(String(localized: "New Window")) {
                openWindow(id: "workspace")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button(String(localized: "New Handwritten")) {
                platform.requestNewHandwritten()
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])

            Button(String(localized: "Open Workspace…")) {
                platform.requestWorkspacePicker()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])

            Button(String(localized: "Quick Open")) {
                platform.requestQuickOpen()
            }
            .keyboardShortcut("k", modifiers: .command)

            Button(String(localized: "Voice Capture")) {
                platform.pendingDeepLinkAction = .voiceCapture
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .saveItem) {
            Button(String(localized: "Save")) {
                documentCommands?.save()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(documentCommands?.canSave != true)

            Button(String(localized: "Share…")) {
                platform.requestShareCurrentDocument()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button(String(localized: "Settings…")) {
                platform.requestSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu(String(localized: "Document")) {
            Button(String(localized: "Edit / Read")) {
                documentCommands?.toggleEditing()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Split / Read")) {
                documentCommands?.toggleSplit()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Mind Map / Read")) {
                documentCommands?.toggleMindMap()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(documentCommands == nil)

            Divider()

            Button(String(localized: "Find in Document")) {
                documentCommands?.find()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Find Next")) {
                documentCommands?.findNext()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Find Previous")) {
                documentCommands?.findPrevious()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(documentCommands == nil)

            Divider()

            Button(String(localized: "Zoom In")) {
                stepReadingScale(by: 1)
            }
            .keyboardShortcut("=", modifiers: .command)

            Button(String(localized: "Zoom Out")) {
                stepReadingScale(by: -1)
            }
            .keyboardShortcut("-", modifiers: .command)

            Button(String(localized: "Actual Size")) {
                appearance.readingScale = .comfortable
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button(String(localized: "Previous Tab")) {
                platform.requestSwitchTab(delta: -1)
            }
            .keyboardShortcut("[", modifiers: .command)

            Button(String(localized: "Next Tab")) {
                platform.requestSwitchTab(delta: 1)
            }
            .keyboardShortcut("]", modifiers: .command)

            Button(String(localized: "Close Tab")) {
                platform.requestCloseActiveTab()
            }
            .keyboardShortcut("w", modifiers: .command)
        }
    }

    private func stepReadingScale(by delta: Int) {
        let all = IPadReadingScale.allCases
        guard let currentIndex = all.firstIndex(of: appearance.readingScale) else { return }
        let nextIndex = max(0, min(all.count - 1, currentIndex + delta))
        appearance.readingScale = all[nextIndex]
    }
}

enum IPadWorkspaceURLResolver {
    static func workspaceAlignedURL(for url: URL, in root: URL?) -> URL? {
        guard let root else { return nil }
        guard case .success(let canonicalCandidate) = LeafspanPathSecurity.validateContainedURL(
            url,
            in: root,
            allowSymlinks: false
        ) else {
            return nil
        }
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let canonicalPrefix = canonicalRoot.path == "/"
            ? "/"
            : (canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/")
        guard canonicalCandidate.path.hasPrefix(canonicalPrefix) else { return nil }
        let relativePath = String(canonicalCandidate.path.dropFirst(canonicalPrefix.count))
        guard !relativePath.isEmpty else { return nil }
        return root.standardizedFileURL.appendingPathComponent(relativePath).standardizedFileURL
    }

    static func openableDocumentCandidate(
        at url: URL,
        in root: URL?
    ) -> (url: URL, kind: LeafspanDocumentKind)? {
        guard let alignedURL = workspaceAlignedURL(for: url, in: root) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: alignedURL.path, isDirectory: &isDirectory) else {
            return nil
        }
        let ext = alignedURL.pathExtension.lowercased()
        let isOpaquePackage = isDirectory.boolValue && (ext == "leafnote" || ext == "mindnode")
        let kind = LeafspanDocumentKind(
            url: alignedURL,
            isDirectory: isOpaquePackage ? false : isDirectory.boolValue
        )
        guard kind.opensInsideLeafspan else { return nil }
        return (alignedURL, kind)
    }

    static func resolveDocument(
        at url: URL,
        in root: URL?,
        lookupByID: (String) -> LeafspanDocument?
    ) -> LeafspanDocument? {
        let directPath = url.standardizedFileURL.path
        if let hit = lookupByID(directPath) {
            return hit
        }
        guard let aligned = workspaceAlignedURL(for: url, in: root),
              aligned.path != directPath else {
            return nil
        }
        return lookupByID(aligned.path)
    }
}

enum IPadWorkspaceRecentOrdering {
    static func buildOrderedRecent(
        recentPaths: [String],
        documentsByPath: [String: LeafspanDocument],
        allDocuments: [LeafspanDocument],
        modificationDates: [String: Date],
        limit: Int = 24
    ) -> [LeafspanDocument] {
        var ordered: [LeafspanDocument] = []
        var seen: Set<String> = []
        for path in recentPaths {
            if let doc = documentsByPath[path], doc.kind.opensInsideLeafspan, seen.insert(path).inserted {
                ordered.append(doc)
            }
        }
        let sortedByRecent = allDocuments.sorted { lhs, rhs in
            let lDate = lhs.modifiedAt ?? modificationDates[lhs.id] ?? .distantPast
            let rDate = rhs.modifiedAt ?? modificationDates[rhs.id] ?? .distantPast
            if lDate != rDate { return lDate > rDate }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        for doc in sortedByRecent where ordered.count < limit {
            let path = doc.url.standardizedFileURL.path
            if seen.insert(path).inserted {
                ordered.append(doc)
            }
        }
        return ordered
    }
}

enum IPadWorkspaceBookmarkStore {
    private static let bookmarkKey = "leafspan.ipad.workspace.bookmark"

    static var hasSavedBookmark: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func save(_ url: URL) throws {
        let data = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func restore() -> (url: URL, isStale: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return nil
        }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return (url, isStale)
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            return nil
        }
    }
}

struct IPadKeyboardShortcutBridge: ViewModifier {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var workspace: IPadWorkspaceCoordinator
    @ObservedObject var foundation: IPadWorkspaceFoundationState
    var isAppLocked: Bool = false
    let onCreateHandwritten: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: platform.isNewHandwrittenRequested) { _, requested in
                guard requested else { return }
                platform.isNewHandwrittenRequested = false
                guard !isAppLocked else { return }
                guard workspace.root != nil else {
                    platform.requestWorkspacePicker()
                    return
                }
                onCreateHandwritten()
            }
            .onChange(of: platform.closeActiveTabTrigger) { _, _ in
                guard !isAppLocked else { return }
                if let current = workspace.selectedDocument {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        if foundation.interaction.companionDocumentID == current.id {
                            foundation.activateCompanion(nil)
                        }
                        workspace.closeTab(current)
                    }
                }
            }
            .onChange(of: platform.switchTabRequest) { _, req in
                guard !isAppLocked else { return }
                guard let req, workspace.openTabs.count >= 2,
                      let current = workspace.selectedDocument,
                      let idx = workspace.openTabs.firstIndex(where: { $0.id == current.id }) else { return }
                let count = workspace.openTabs.count
                let nextIdx = (idx + req.delta + count) % count
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    workspace.selectedDocument = workspace.openTabs[nextIdx]
                }
            }
    }
}

enum IPadDeepLinkOpenResolution: Equatable {
    case open(LeafspanDocument)
    case waitForFullScan
    case dropMissing

    @MainActor
    static func evaluate(
        relativePath: String,
        in workspace: IPadWorkspaceCoordinator
    ) -> IPadDeepLinkOpenResolution {
        guard let root = workspace.root else { return .waitForFullScan }
        let target = root.appendingPathComponent(relativePath)
        if let doc = workspace.document(at: target) {
            return .open(doc)
        }
        return (workspace.hasCompletedFullScan && !workspace.isLoadingWorkspace)
            ? .dropMissing
            : .waitForFullScan
    }
}

enum IPadSpotlightOpenResolution: Equatable {
    case open(LeafspanDocument)
    case openCandidate(URL)
    case waitForWorkspace
    case dropMissing

    @MainActor
    static func evaluate(
        url: URL,
        in workspace: IPadWorkspaceCoordinator
    ) -> IPadSpotlightOpenResolution {
        guard let root = workspace.root else { return .waitForWorkspace }
        if let doc = workspace.document(at: url) {
            return .open(doc)
        }
        if let candidate = IPadWorkspaceURLResolver.openableDocumentCandidate(at: url, in: root) {
            return .openCandidate(candidate.url)
        }
        return (workspace.hasCompletedFullScan && !workspace.isLoadingWorkspace)
            ? .dropMissing
            : .waitForWorkspace
    }
}

struct IPadDeepLinkBridgeModifier: ViewModifier {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var workspace: IPadWorkspaceCoordinator

    private func consumePendingDeepLinkIfReady() {
        guard let action = platform.pendingDeepLinkAction, workspace.root != nil else { return }
        switch action {
        case .openDocument(let relativePath):
            switch IPadDeepLinkOpenResolution.evaluate(relativePath: relativePath, in: workspace) {
            case .open(let doc):
                workspace.selectedDocument = doc
                platform.pendingDeepLinkAction = nil
            case .dropMissing:
                platform.pendingDeepLinkAction = nil
            case .waitForFullScan:
                break
            }
        case .quickCapture, .voiceCapture, .shortNotes:
            if workspace.selectedDocument != nil {
                workspace.selectedDocument = nil
            }
        }
    }

    private func consumePendingSpotlightIfReady() {
        guard let url = platform.pendingSpotlightDocumentURL else { return }
        switch IPadSpotlightOpenResolution.evaluate(url: url, in: workspace) {
        case .open(let doc):
            workspace.selectedDocument = doc
            platform.pendingSpotlightDocumentURL = nil
        case .openCandidate(let candidateURL):
            workspace.selectDocument(at: candidateURL)
            platform.pendingSpotlightDocumentURL = nil
        case .dropMissing:
            platform.pendingSpotlightDocumentURL = nil
        case .waitForWorkspace:
            break
        }
    }

    func body(content: Content) -> some View {
        content
            .task {
                consumePendingDeepLinkIfReady()
                consumePendingSpotlightIfReady()
            }
            .onChange(of: platform.pendingDeepLinkAction) { _, _ in
                consumePendingDeepLinkIfReady()
            }
            .onChange(of: platform.pendingSpotlightDocumentURL) { _, _ in
                consumePendingSpotlightIfReady()
            }
            .onChange(of: workspace.root) { _, _ in
                consumePendingDeepLinkIfReady()
                consumePendingSpotlightIfReady()
            }
            .onChange(of: workspace.libraryRevision) { _, _ in
                consumePendingDeepLinkIfReady()
                consumePendingSpotlightIfReady()
            }
            .onChange(of: workspace.hasCompletedFullScan) { _, _ in
                consumePendingDeepLinkIfReady()
                consumePendingSpotlightIfReady()
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanMarkdownDidSave)) { notification in
                if let url = notification.object as? URL {
                    IPadShortNoteService.refreshShortNotesIfNeeded(forSavedMarkdownAt: url, in: workspace)
                }
            }
    }
}

enum IPadWorkspaceRefreshSelectionPolicy {
    struct Request: Sendable {
        let explicitTargetPath: String?
        let baselineRevision: UInt64

        init(targetURL: URL?, baselineRevision: UInt64) {
            self.explicitTargetPath = targetURL?.standardizedFileURL.path
            self.baselineRevision = baselineRevision
        }

        func resolvedTarget(
            currentSelection: LeafspanDocument?,
            currentRevision: UInt64,
            availableByPath: [String: LeafspanDocument]
        ) -> LeafspanDocument? {
            IPadWorkspaceRefreshSelectionPolicy.resolvedTargetSelection(
                explicitTargetPath: explicitTargetPath,
                baselineRevision: baselineRevision,
                currentSelection: currentSelection,
                currentRevision: currentRevision,
                availableByPath: availableByPath
            )
        }
    }

    /// Resolves whether a two-phase workspace scan should apply a requested target selection
    /// without clobbering navigation the user performed while the scan was in flight.
    static func resolvedTargetSelection(
        explicitTargetPath: String?,
        baselineRevision: UInt64,
        currentSelection: LeafspanDocument?,
        currentRevision: UInt64,
        availableByPath: [String: LeafspanDocument]
    ) -> LeafspanDocument? {
        guard let explicitTargetPath,
              let matched = availableByPath[explicitTargetPath] else {
            return nil
        }
        let userDidNotNavigateAway = (currentRevision == baselineRevision)
        let alreadyOnExplicitTarget = (currentSelection?.id == matched.id)
        guard userDidNotNavigateAway || alreadyOnExplicitTarget else {
            return nil
        }
        return currentSelection?.id == matched.id ? nil : matched
    }
}
