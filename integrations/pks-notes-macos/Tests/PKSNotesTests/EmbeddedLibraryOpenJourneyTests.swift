import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class EmbeddedLibraryOpenJourneyTests: XCTestCase {
    private var base: URL!
    private var workspace: URL!
    private var library: URL!
    private var model: NotesModel!
    private var libraryRegistry: EmbeddedPKSLibrarySourceRegistry!
    private var workspaceDefaults: UserDefaults!
    private var workspaceSuite: String!
    private var librarySuite: String!
    private var savedDefaults: [String: Any] = [:]

    private let preferenceKeys = [
        "PKSNotesWorkspace",
        "PKSNotesWorkspaceBookmark",
        "PKSNotesLastOpenedMarkdown",
        "LeafspanActiveAnonymousDraftID",
        "LeafspanAnonymousDraftFolders",
        "LeafspanAnonymousDraftWorkspaces"
    ]

    override func setUp() async throws {
        for key in preferenceKeys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }

        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Library-Open-" + UUID().uuidString, isDirectory: true)
        workspace = base.appendingPathComponent("Workspace", isDirectory: true)
        library = base.appendingPathComponent("Study Library", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

        workspaceSuite = "Leafspan-Library-Workspace-" + UUID().uuidString
        librarySuite = "Leafspan-Library-Source-" + UUID().uuidString
        workspaceDefaults = try XCTUnwrap(UserDefaults(suiteName: workspaceSuite))
        libraryRegistry = EmbeddedPKSLibrarySourceRegistry(suiteName: librarySuite)

        let draftStore = AnonymousDraftStore(directory: base.appendingPathComponent("DraftStore"))
        model = NotesModel(
            librarySourceRegistry: libraryRegistry,
            anonymousDraftStore: draftStore,
            vaultRegistry: VaultRegistry(defaults: workspaceDefaults)
        )
        XCTAssertTrue(model.openWorkspace(workspace))
    }

    override func tearDown() async throws {
        _ = model?.confirmLeavingNote()
        model = nil
        try? FileManager.default.removeItem(at: base)
        workspaceDefaults?.removePersistentDomain(forName: workspaceSuite)
        UserDefaults(suiteName: librarySuite)?.removePersistentDomain(forName: librarySuite)

        for key in preferenceKeys {
            if let value = savedDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    func testLibraryMarkdownResultOpensOriginalAsWorkspaceAndSavesCurrentDraft() async throws {
        let current = workspace.appendingPathComponent("Current.md")
        let nested = library.appendingPathComponent("Spring", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let target = nested.appendingPathComponent("Batch Metadata.md")
        let original = """
        # Batch Metadata
        Original library content.
        """
        try """
        # Current
        Original workspace content.
        """.write(
            to: current, atomically: true, encoding: .utf8
        )
        try original.write(to: target, atomically: true, encoding: .utf8)

        let source = try await libraryRegistry.add(folder: library, excludingWorkspace: workspace)
        let resolvedSource = await libraryRegistry.source(containing: target)
        XCTAssertEqual(resolvedSource?.source.id, source.id)
        XCTAssertEqual(resolvedSource?.root.path, library.standardizedFileURL.resolvingSymlinksInPath().path)

        model.openFile(current)
        try await waitForMarkdown(current, in: workspace)
        model.draft = """
        # Current
        Saved before switching to the library.
        """

        let hit = SearchHit(
            documentId: "library-batch-note",
            chunkId: "batch-metadata-heading",
            title: "Batch Metadata",
            uri: target.path,
            sourceType: "local",
            snippet: "Original library content.",
            score: 0.98,
            headingPath: "Batch Metadata"
        )
        model.openResult(hit)
        try await waitForMarkdown(target, in: library)

        XCTAssertFalse(model.isTransientExternalDocument)
        XCTAssertTrue(model.registeredVaults.contains { $0.path == library.standardizedFileURL.resolvingSymlinksInPath().path })
        XCTAssertEqual(model.activeMatch?.documentId, hit.documentId)
        XCTAssertEqual(
            try String(contentsOf: current, encoding: .utf8),
            """
            # Current
            Saved before switching to the library.
            """
        )
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), original)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent(target.lastPathComponent).path
        ))
    }

    func testLibraryPDFResultOpensInsideLeafspanWorkspace() async throws {
        let pdf = library.appendingPathComponent("Spring Batch.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        _ = try await libraryRegistry.add(folder: library, excludingWorkspace: workspace)

        let hit = SearchHit(
            documentId: "library-pdf",
            chunkId: nil,
            title: "Spring Batch",
            uri: pdf.path,
            sourceType: "local",
            snippet: nil,
            score: 0.9,
            headingPath: nil
        )
        model.openResult(hit)

        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while (model.root != canonical(library) || model.previewPDF != pdf)
            && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.root, canonical(library))
        XCTAssertEqual(model.previewPDF, pdf)
        XCTAssertFalse(model.isTransientExternalDocument)
        XCTAssertTrue(model.registeredVaults.contains { $0.path == canonical(library).path })
    }

    func testEscapingSymlinkResultCannotPromoteOrOpenOutsideLibrarySource() async throws {
        let outside = base.appendingPathComponent("Private.md")
        let link = library.appendingPathComponent("Escape.md")
        try "# Private".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        _ = try await libraryRegistry.add(folder: library, excludingWorkspace: workspace)

        let hit = SearchHit(
            documentId: "escaped-library-document",
            chunkId: nil,
            title: "Escape",
            uri: link.path,
            sourceType: "local",
            snippet: "Private",
            score: 0.8,
            headingPath: nil
        )
        model.message = nil
        model.openResult(hit)

        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while model.message == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.root, canonical(workspace))
        XCTAssertNil(model.transientExternalURL)
        XCTAssertFalse(model.isTransientExternalDocument)
        XCTAssertNotNil(model.message)
    }

    func testLocalResultOutsideRegisteredLibrariesKeepsTransientPreviewBehavior() async throws {
        let external = base.appendingPathComponent("Outside.md")
        let content = """
        # Outside
        Remain a temporary preview.
        """
        try content.write(to: external, atomically: true, encoding: .utf8)

        let hit = SearchHit(
            documentId: "outside-document",
            chunkId: nil,
            title: "Outside",
            uri: external.path,
            sourceType: "local",
            snippet: "temporary preview",
            score: 0.7,
            headingPath: nil
        )
        model.openResult(hit)

        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while model.transientExternalURL != external && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.root, canonical(workspace))
        XCTAssertEqual(model.transientExternalURL, external)
        XCTAssertTrue(model.isTransientExternalDocument)
        XCTAssertEqual(model.externalBody, content)
    }

    private func waitForMarkdown(_ file: URL, in expectedRoot: URL) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while (model.root != canonical(expectedRoot) || model.selected != file || model.loadingNote)
            && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.root, canonical(expectedRoot))
        XCTAssertEqual(model.selected, file)
        XCTAssertFalse(model.loadingNote)
    }

    private func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}
