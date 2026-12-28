import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class SearchExclusionRulesTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "leafspan.search.exclusion.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    func testNormalizedExcludedPatternTrimsAndIgnoresCommentsAndBlanks() {
        XCTAssertNil(GlobalSearchPreferences.normalizedExcludedPattern(""))
        XCTAssertNil(GlobalSearchPreferences.normalizedExcludedPattern("   \n\t  "))
        XCTAssertNil(GlobalSearchPreferences.normalizedExcludedPattern("# comment"))
        XCTAssertEqual(GlobalSearchPreferences.normalizedExcludedPattern("  Archive/  "), "Archive/")
        XCTAssertEqual(GlobalSearchPreferences.normalizedExcludedPattern("*.tmp"), "*.tmp")
    }

    func testLoadAndSaveExcludedPatternsDeduplicatesAndPreservesOrder() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        GlobalSearchPreferences.saveExcludedPatterns(
            [" Archive/ ", "", "# skip", "*.tmp", "Archive/", "drafts/2025/"],
            defaults: defaults
        )

        XCTAssertEqual(
            GlobalSearchPreferences.loadExcludedPatterns(defaults: defaults),
            ["Archive/", "*.tmp", "drafts/2025/"]
        )
    }

    func testCombinedIgnoreRulesMergesLeafspanIgnoreAndGlobalPreferences() throws {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-excl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try "local-ignored/\n".write(
            to: tempRoot.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )
        GlobalSearchPreferences.saveExcludedPatterns(["Archive/", "*.bak"], defaults: defaults)

        let combined = GlobalSearchPreferences.combinedIgnoreRules(
            forWorkspaceRoot: tempRoot,
            defaults: defaults
        )

        XCTAssertTrue(combined.isIgnored(relativePath: "local-ignored/note.md", isDirectory: false))
        XCTAssertTrue(combined.isIgnored(relativePath: "Archive", isDirectory: true))
        XCTAssertTrue(combined.isIgnored(relativePath: "Archive/old.md", isDirectory: false))
        XCTAssertTrue(combined.isIgnored(relativePath: "notes/temp.bak", isDirectory: false))
        XCTAssertFalse(combined.isIgnored(relativePath: "notes/active.md", isDirectory: false))
    }

    func testEmbeddedPKSLibraryEnumeratedFilesSkipsIgnoredDirectoriesAndFiles() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-enum-excl-\(UUID().uuidString)", isDirectory: true)
        let archiveDir = tempRoot.appendingPathComponent("Archive", isDirectory: true)
        let notesDir = tempRoot.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let keptNote = notesDir.appendingPathComponent("keep.md")
        let skippedArchiveNote = archiveDir.appendingPathComponent("old.md")
        let skippedTmp = notesDir.appendingPathComponent("scratch.tmp")
        try "keep".write(to: keptNote, atomically: true, encoding: .utf8)
        try "old".write(to: skippedArchiveNote, atomically: true, encoding: .utf8)
        try "tmp".write(to: skippedTmp, atomically: true, encoding: .utf8)

        let rules = LeafspanIgnoreRules.parse("Archive/\n*.tmp\n")
        let enumerated = try EmbeddedPKSLibraryIndexer.enumeratedFiles(
            at: tempRoot,
            keys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            fileManager: .default,
            isDataless: { url in
                // Even if an excluded directory reports dataless, traversal must skip it safely.
                url.lastPathComponent == "Archive"
            },
            ignoreRules: rules
        )

        let filenames = enumerated.map(\.lastPathComponent)
        XCTAssertTrue(filenames.contains("keep.md"))
        XCTAssertFalse(filenames.contains("old.md"))
        XCTAssertFalse(filenames.contains("Archive"))
        XCTAssertFalse(filenames.contains("scratch.tmp"))
    }

    func testWorkspaceIndexRebuildRespectsAdditionalIgnoreRules() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-idx-excl-\(UUID().uuidString)", isDirectory: true)
        let archiveDir = tempRoot.appendingPathComponent("Archive", isDirectory: true)
        let notesDir = tempRoot.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try "# Keep".write(to: notesDir.appendingPathComponent("keep.md"), atomically: true, encoding: .utf8)
        try "# Old".write(to: archiveDir.appendingPathComponent("old.md"), atomically: true, encoding: .utf8)

        let extraRules = LeafspanIgnoreRules.parse("Archive/\n")
        let index = LeafspanWorkspaceIndex.rebuild(
            workspaceRoot: tempRoot,
            additionalIgnoreRules: extraRules
        )

        XCTAssertNotNil(index.document(at: "Notes/keep.md"))
        XCTAssertNil(index.document(at: "Archive/old.md"))
    }
}
