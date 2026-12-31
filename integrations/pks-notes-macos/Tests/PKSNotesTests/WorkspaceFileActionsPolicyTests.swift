import Foundation
import XCTest
@testable import PKSNotes

final class WorkspaceFileActionsPolicyTests: XCTestCase {
    func testCanPresentManageActionsRejectsNilRootRootSelfAndOutsideURL() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-file-actions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        let siblingVault = tempDir.appendingPathComponent("VaultOther", isDirectory: true)
        let nestedNote = vaultRoot.appendingPathComponent("Folder/Note.md")
        try FileManager.default.createDirectory(at: nestedNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingVault, withIntermediateDirectories: true)
        try Data("# Note".utf8).write(to: nestedNote)

        XCTAssertFalse(WorkspaceFileActionsPolicy.canPresentManageActions(for: nestedNote, root: nil))
        XCTAssertFalse(WorkspaceFileActionsPolicy.canPresentManageActions(for: vaultRoot, root: vaultRoot))
        XCTAssertFalse(
            WorkspaceFileActionsPolicy.canPresentManageActions(
                for: siblingVault.appendingPathComponent("Outside.md"),
                root: vaultRoot
            )
        )
        XCTAssertTrue(WorkspaceFileActionsPolicy.canPresentManageActions(for: nestedNote, root: vaultRoot))
    }

    func testCanPresentManageActionsHandlesSymlinkedRootAliasAndRejectsEscapingSymlink() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-file-actions-symlink-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let realVault = tempDir.appendingPathComponent("RealVault", isDirectory: true)
        let aliasVault = tempDir.appendingPathComponent("AliasVault", isDirectory: true)
        let outsideFile = tempDir.appendingPathComponent("Secret.md")
        let insideNote = realVault.appendingPathComponent("Note.md")
        let escapingLink = realVault.appendingPathComponent("Escape.md")

        try FileManager.default.createDirectory(at: realVault, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: aliasVault, withDestinationURL: realVault)
        try Data("# Secret".utf8).write(to: outsideFile)
        try Data("# Note".utf8).write(to: insideNote)
        try FileManager.default.createSymbolicLink(at: escapingLink, withDestinationURL: outsideFile)

        // Canonical path of note inside symlinked root alias must still match.
        XCTAssertTrue(WorkspaceFileActionsPolicy.canPresentManageActions(for: insideNote, root: aliasVault))
        XCTAssertTrue(
            WorkspaceFileActionsPolicy.canPresentManageActions(
                for: aliasVault.appendingPathComponent("Note.md"),
                root: realVault
            )
        )
        // Escaping symlink inside vault must not present destructive/manage actions.
        XCTAssertFalse(WorkspaceFileActionsPolicy.canPresentManageActions(for: escapingLink, root: realVault))
    }

    func testIsSelectedDirtyDocumentMatchesCanonicalAliasAndRequiresDirtyFlag() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dirty-doc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let realVault = tempDir.appendingPathComponent("RealVault", isDirectory: true)
        let aliasVault = tempDir.appendingPathComponent("AliasVault", isDirectory: true)
        let realNote = realVault.appendingPathComponent("Draft.md")
        let aliasNote = aliasVault.appendingPathComponent("Draft.md")
        let otherNote = realVault.appendingPathComponent("Other.md")

        try FileManager.default.createDirectory(at: realVault, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: aliasVault, withDestinationURL: realVault)
        try Data("# Draft".utf8).write(to: realNote)

        XCTAssertTrue(
            WorkspaceFileActionsPolicy.isSelectedDirtyDocument(
                selected: realNote,
                target: aliasNote,
                isDirty: true
            )
        )
        XCTAssertFalse(
            WorkspaceFileActionsPolicy.isSelectedDirtyDocument(
                selected: realNote,
                target: aliasNote,
                isDirty: false
            )
        )
        XCTAssertFalse(
            WorkspaceFileActionsPolicy.isSelectedDirtyDocument(
                selected: realNote,
                target: otherNote,
                isDirty: true
            )
        )
        XCTAssertFalse(
            WorkspaceFileActionsPolicy.isSelectedDirtyDocument(
                selected: nil,
                target: realNote,
                isDirty: true
            )
        )
    }

    func testIsFolderRespectsOpaqueDocumentPackagesAndExplicitOverride() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-folder-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let realFolder = tempDir.appendingPathComponent("NotesFolder", isDirectory: true)
        let leafnotePackage = tempDir.appendingPathComponent("Study.leafnote", isDirectory: true)
        let mindNodePackage = tempDir.appendingPathComponent("Outline.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: realFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: leafnotePackage, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mindNodePackage, withIntermediateDirectories: true)

        XCTAssertTrue(WorkspaceFileActionsPolicy.isFolder(realFolder, knownIsFolder: nil))
        XCTAssertFalse(WorkspaceFileActionsPolicy.isFolder(leafnotePackage, knownIsFolder: nil))
        XCTAssertFalse(WorkspaceFileActionsPolicy.isFolder(mindNodePackage, knownIsFolder: nil))
        XCTAssertFalse(WorkspaceFileActionsPolicy.isFolder(realFolder, knownIsFolder: false))
        XCTAssertTrue(WorkspaceFileActionsPolicy.isFolder(leafnotePackage, knownIsFolder: true))
    }

    func testIsImportableMindMapRecognizesCaseInsensitiveExtensions() {
        XCTAssertTrue(WorkspaceFileActionsPolicy.isImportableMindMap(URL(fileURLWithPath: "/tmp/Map.xmind")))
        XCTAssertTrue(WorkspaceFileActionsPolicy.isImportableMindMap(URL(fileURLWithPath: "/tmp/Map.MINDNODE")))
        XCTAssertFalse(WorkspaceFileActionsPolicy.isImportableMindMap(URL(fileURLWithPath: "/tmp/Map.md")))
        XCTAssertFalse(WorkspaceFileActionsPolicy.isImportableMindMap(URL(fileURLWithPath: "/tmp/Map.leafmap")))
    }
}
