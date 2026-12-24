import Foundation
import XCTest
@testable import LeafspanShared

final class WorkspacePreferenceCleanupTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "leafspan.WorkspacePreferenceCleanupTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    func testPrunesOnlyStaleStudyNoteKeysInsideWorkspaceRoot() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = URL(fileURLWithPath: "/tmp/leafspan-ws-\(UUID().uuidString)", isDirectory: true)
        let rootPath = root.standardizedFileURL.path
        let validDoc = "\(rootPath)/Notes/Keep.md"
        let staleDoc = "\(rootPath)/Notes/Deleted.md"
        let siblingDoc = "\(rootPath)-other/Notes/External.md"
        let sessionKey = "\(LeafspanWorkspacePreferenceCleanup.sessionContextPrefix)\(rootPath)/Notes/Deleted.md"

        let validKey = "\(LeafspanWorkspacePreferenceCleanup.studyNotePrefix)\(validDoc)"
        let staleKey = "\(LeafspanWorkspacePreferenceCleanup.studyNotePrefix)\(staleDoc)"
        let siblingKey = "\(LeafspanWorkspacePreferenceCleanup.studyNotePrefix)\(siblingDoc)"
        let unrelatedKey = "leafspan.unrelated.setting"

        defaults.set("keep", forKey: validKey)
        defaults.set("stale", forKey: staleKey)
        defaults.set("sibling", forKey: siblingKey)
        defaults.set("session", forKey: sessionKey)
        defaults.set("value", forKey: unrelatedKey)

        let removed = LeafspanWorkspacePreferenceCleanup.pruneStaleStudyNoteKeys(
            in: defaults,
            workspaceRoot: root,
            validDocumentPaths: [validDoc]
        )

        XCTAssertEqual(removed, 1)
        XCTAssertEqual(defaults.string(forKey: validKey), "keep")
        XCTAssertNil(defaults.object(forKey: staleKey))
        XCTAssertEqual(defaults.string(forKey: siblingKey), "sibling")
        XCTAssertEqual(defaults.string(forKey: sessionKey), "session")
        XCTAssertEqual(defaults.string(forKey: unrelatedKey), "value")
    }

    func testHandlesWorkspaceRootWithTrailingSlashAndEmptyValidSet() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = URL(fileURLWithPath: "/tmp/leafspan-ws-trailing-\(UUID().uuidString)/", isDirectory: true)
        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let staleA = "\(LeafspanWorkspacePreferenceCleanup.studyNotePrefix)\(prefix)a.md"
        let staleB = "\(LeafspanWorkspacePreferenceCleanup.studyNotePrefix)\(prefix)sub/b.md"

        defaults.set("a", forKey: staleA)
        defaults.set("b", forKey: staleB)

        let removed = LeafspanWorkspacePreferenceCleanup.pruneStaleStudyNoteKeys(
            in: defaults,
            workspaceRoot: root,
            validDocumentPaths: []
        )

        XCTAssertEqual(removed, 2)
        XCTAssertNil(defaults.object(forKey: staleA))
        XCTAssertNil(defaults.object(forKey: staleB))
    }
}
