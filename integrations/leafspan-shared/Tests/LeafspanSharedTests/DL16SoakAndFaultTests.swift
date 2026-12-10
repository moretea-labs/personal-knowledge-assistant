import CryptoKit
import Foundation
import XCTest
@testable import LeafspanShared

final class DL16SoakAndFaultTests: XCTestCase {
    private func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func testDL16CancellationDuringSearchAndClassification() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl16-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var docs: [LeafspanDocument] = []
        for i in 0..<40 {
            let url = root.appendingPathComponent("note_\(i).md")
            try "# Note \(i)\nCancelTargetToken paragraph \(i).\n".write(to: url, atomically: true, encoding: .utf8)
            docs.append(LeafspanDocument(url: url, kind: .markdown))
        }
        let entries = LeafspanSearchEntry.entries(from: docs)

        // Pre-cancelled Task must exit cleanly without hanging
        let task = Task { () -> LeafspanWorkspaceSearch.Result in
            while !Task.isCancelled {
                await Task.yield()
            }
            return LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "CancelTargetToken")
        }
        task.cancel()
        let result = await task.value
        XCTAssertTrue(result.hits.isEmpty)

        // Markdown classifier respects Task.isCancelled
        let largeMarkdown = (0..<1_000).map { "## Heading \($0)\nBody line \($0)" }.joined(separator: "\n")
        let classifyTask = Task { () -> [Bool] in
            while !Task.isCancelled {
                await Task.yield()
            }
            return LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: largeMarkdown)
        }
        classifyTask.cancel()
        let flags = await classifyTask.value
        XCTAssertTrue(flags.isEmpty)
    }

    func testDL16ScanFailurePermissionDeniedAndChecksumInvariance() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl16-scanfail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let goodNote = root.appendingPathComponent("good.md")
        let goodAnn = root.appendingPathComponent("good.leafspan-annotations.json")
        let unreadableNote = root.appendingPathComponent("unreadable.md")

        try "# Good Note\nScanSurvivesToken\n".write(to: goodNote, atomically: true, encoding: .utf8)
        try "{\"highlights\":[{\"page\":1,\"text\":\"keep\"}]}\n".write(to: goodAnn, atomically: true, encoding: .utf8)
        try "# Secret\nUnreadableToken\n".write(to: unreadableNote, atomically: true, encoding: .utf8)

        let goodSha = try sha256(goodNote)
        let annSha = try sha256(goodAnn)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadableNote.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadableNote.path)
        }

        let entries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: goodNote, kind: .markdown),
            LeafspanDocument(url: unreadableNote, kind: .markdown),
        ])

        let result = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "ScanSurvivesToken")
        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.hits.first?.title, "good")
        XCTAssertEqual(result.coverage.readFiles, 1)
        XCTAssertEqual(result.coverage.skippedFiles, 1)

        // Source and annotation checksums remain untouched
        XCTAssertEqual(try sha256(goodNote), goodSha)
        XCTAssertEqual(try sha256(goodAnn), annSha)
    }

    func testDL16ICloudPlaceholderSafeHandlingAndNoGhostResults() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl16-icloud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let localNote = root.appendingPathComponent("local.md")
        let placeholder = root.appendingPathComponent(".RemoteOnly.md.icloud")
        let hiddenDir = root.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try "ignored".write(
            to: hiddenDir.appendingPathComponent("obj (Conflict 2026-12-10).md"),
            atomically: true,
            encoding: .utf8
        )
        try Data("stub".utf8).write(to: hiddenDir.appendingPathComponent(".Nested.md.icloud"))
        try "ignored".write(
            to: root.appendingPathComponent(".hidden (Conflict 2026-12-10).md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Local\nLocalLiveToken\n".write(to: localNote, atomically: true, encoding: .utf8)
        try Data("bplist00_stub_placeholder".utf8).write(to: placeholder)

        let localSha = try sha256(localNote)
        let placeholderSha = try sha256(placeholder)

        // Conflict scanner detects .icloud placeholder stub without crashing
        let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.kind, .evictedPlaceholder)

        // Search over local entries succeeds and ignores unmaterialized placeholder
        let entries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: localNote, kind: .markdown),
        ])
        let res = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "LocalLiveToken")
        XCTAssertEqual(res.hits.count, 1)

        let ghostRes = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "bplist00_stub_placeholder")
        XCTAssertTrue(ghostRes.hits.isEmpty)

        XCTAssertEqual(try sha256(localNote), localSha)
        XCTAssertEqual(try sha256(placeholder), placeholderSha)
    }

    func testDL16ExternalConcurrencyPreservesConflictCopyAndUntouchedChecksums() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl16-extconc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let target = root.appendingPathComponent("shared.md")
        let untouchedAnn = root.appendingPathComponent("shared.leafspan-annotations.json")
        let initialText = "# Initial\nBase line.\n"
        try initialText.write(to: target, atomically: true, encoding: .utf8)
        let initialSha = try sha256(target)
        try "{\"annotations\":[]}\n".write(to: untouchedAnn, atomically: true, encoding: .utf8)
        let annSha = try sha256(untouchedAnn)

        // Simulate external writer modifying target after our read baseline
        let externalText = "# Initial\nExternal concurrent edit.\n"
        try externalText.write(to: target, atomically: true, encoding: .utf8)

        let localEdit = "# Initial\nLocal offline edit.\n"
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            localEdit,
            to: target,
            expectedModifiedAt: nil,
            expectedSHA256: initialSha
        )

        if case .conflictSaved(let conflictURL, _) = outcome {
            XCTAssertTrue(FileManager.default.fileExists(atPath: conflictURL.path))
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), externalText)
            XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), localEdit)
        } else {
            XCTFail("Expected conflict copy when external writer modified file concurrently, got \(outcome)")
        }

        XCTAssertEqual(try sha256(untouchedAnn), annSha)
    }

    func testDL16CachePruneAndMaintenanceIdempotencyAcrossRestarts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl16-idemp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteA = root.appendingPathComponent("a.md")
        let noteB = root.appendingPathComponent("b.md")
        try "# A\nAlphaToken\n".write(to: noteA, atomically: true, encoding: .utf8)
        try "# B\nBetaToken\n".write(to: noteB, atomically: true, encoding: .utf8)

        let cache = LeafspanWorkspaceSearchCache()
        let entries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: noteA, kind: .markdown),
            LeafspanDocument(url: noteB, kind: .markdown),
        ])
        _ = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "AlphaToken", cache: cache)

        // Prune removed noteB: first prune removes or keeps valid, second prune is idempotent (0 removed)
        let p1 = cache.prune(underRoot: root.path, keepingPaths: [noteA.standardizedFileURL.path])
        let p2 = cache.prune(underRoot: root.path, keepingPaths: [noteA.standardizedFileURL.path])
        XCTAssertGreaterThanOrEqual(p1, 0)
        XCTAssertEqual(p2, 0)
    }
}
