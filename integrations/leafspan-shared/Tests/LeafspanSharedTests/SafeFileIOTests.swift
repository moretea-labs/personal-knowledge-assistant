import Foundation
import XCTest
@testable import LeafspanShared

final class SafeFileIOTests: XCTestCase {
    private var tempRoot: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanSafeFileIOTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, fm.fileExists(atPath: tempRoot.path) {
            try? fm.removeItem(at: tempRoot)
        }
    }

    func testWriteTextAtomicallyCreatesMissingParentDirectoriesAndReturnsModifiedDate() throws {
        let target = tempRoot
            .appendingPathComponent("nested/deep", isDirectory: true)
            .appendingPathComponent("note.md", isDirectory: false)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Hello\nBody",
            to: target,
            expectedModifiedAt: nil
        )

        guard case .written(let modifiedAt) = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        XCTAssertNotNil(modifiedAt)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "# Hello\nBody")
    }

    func testWriteTextAtomicallyRejectsSymlinkTargetWithNoPermissionError() throws {
        let realFile = tempRoot.appendingPathComponent("real.md")
        try "original".write(to: realFile, atomically: true, encoding: .utf8)
        let symlink = tempRoot.appendingPathComponent("link.md")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: realFile)

        XCTAssertThrowsError(
            try LeafspanSafeFileWriter.writeTextAtomically(
                "overwrite",
                to: symlink,
                expectedModifiedAt: nil
            )
        ) { error in
            let cocoa = error as? CocoaError
            XCTAssertEqual(cocoa?.code, .fileWriteNoPermission)
        }
        XCTAssertEqual(try String(contentsOf: realFile, encoding: .utf8), "original")
    }

    func testWriteTextAtomicallySavesConflictCopyWhenHiddenICloudPlaceholderExists() throws {
        let target = tempRoot.appendingPathComponent("cloud.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
        try Data("placeholder".utf8).write(to: placeholder)

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "local draft",
            to: target,
            expectedModifiedAt: nil,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let modifiedAt) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertNil(modifiedAt)
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "local draft")
        XCTAssertTrue(conflictURL.lastPathComponent.hasPrefix("cloud (Conflict "))
        XCTAssertEqual(conflictURL.pathExtension, "md")
    }

    func testWriteTextAtomicallyDetectsModifiedDateDriftAndSavesConflictCopy() throws {
        let target = tempRoot.appendingPathComponent("drift.md")
        try "disk version".write(to: target, atomically: true, encoding: .utf8)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let staleExpected = diskModified.addingTimeInterval(-10.0)
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_100)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "local version",
            to: target,
            expectedModifiedAt: staleExpected,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let modifiedAt) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertNotNil(modifiedAt)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "disk version")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "local version")
    }

    func testWriteTextAtomicallyDetectsSHA256DriftAndSavesConflictCopy() throws {
        let target = tempRoot.appendingPathComponent("hash.md")
        try "server edit".write(to: target, atomically: true, encoding: .utf8)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let wrongHash = LeafspanSafeFileWriter.sha256Hex(Data("old base".utf8))

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "my edit",
            to: target,
            expectedModifiedAt: diskModified,
            expectedSHA256: wrongHash
        )

        guard case .conflictSaved(let conflictURL, _) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "server edit")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "my edit")
    }

    func testWriteTextAtomicallySkipsConflictCopyWhenExternalMutationMatchesNormalizedContentAndBOM() throws {
        let target = tempRoot.appendingPathComponent("same.md")
        let crlfData = Data("line1\r\nline2\r\n".utf8)
        try crlfData.write(to: target)
        let wrongHash = LeafspanSafeFileWriter.sha256Hex(Data("stale".utf8))

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}line1\nline2\n",
            to: target,
            expectedModifiedAt: Date(timeIntervalSince1970: 0),
            expectedSHA256: wrongHash
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when decoded LF-normalized text matches, got \(outcome)")
        }
    }

    func testWriteTextAtomicallyPreservesEncodingAndLineEndingAndStripsLeadingBOMForNonUTF8() throws {
        let target = tempRoot.appendingPathComponent("bom-crlf.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}alpha\nbeta",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf8BOM,
            lineEnding: .crlf
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        let decoded = try XCTUnwrap(String(data: raw.dropFirst(3), encoding: .utf8))
        XCTAssertEqual(decoded, "alpha\r\nbeta")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"))
    }

    func testUniqueConflictURLAvoidsExistingFilesPlaceholdersAndSymlinksAndHandlesExtensionlessNames() throws {
        let target = tempRoot.appendingPathComponent("README")
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_200)

        let first = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertTrue(first.pathExtension.isEmpty)
        try "occupied".write(to: first, atomically: true, encoding: .utf8)

        let second = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertTrue(second.lastPathComponent.hasSuffix("-1)"))
        let secondPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: second)
        try Data("ph".utf8).write(to: secondPlaceholder)

        let third = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertTrue(third.lastPathComponent.hasSuffix("-2)"))
        let dummy = tempRoot.appendingPathComponent("dummy")
        try "d".write(to: dummy, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: third, withDestinationURL: dummy)

        let fourth = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertTrue(fourth.lastPathComponent.hasSuffix("-3)"))
    }

    func testSHA256HexMatchesKnownEmptyAndSampleDigests() {
        XCTAssertEqual(
            LeafspanSafeFileWriter.sha256Hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            LeafspanSafeFileWriter.sha256Hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}
