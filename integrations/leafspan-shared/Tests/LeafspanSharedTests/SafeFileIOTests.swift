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

    func testWriteTextAtomicallyDetectsSHA256DriftWhenExpectedModifiedAtIsNil() throws {
        let target = tempRoot.appendingPathComponent("hash-only.md")
        try "remote".write(to: target, atomically: true, encoding: .utf8)
        let staleHash = LeafspanSafeFileWriter.sha256Hex(Data("base".utf8))

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "local",
            to: target,
            expectedModifiedAt: nil,
            expectedSHA256: staleHash
        )

        guard case .conflictSaved(let conflictURL, _) = outcome else {
            return XCTFail("Expected .conflictSaved when SHA-256 differs and expectedModifiedAt is nil, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "remote")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "local")
    }

    func testWriteTextAtomicallyPreservesUTF16LittleEndianAndStripsLeadingBOM() throws {
        let target = tempRoot.appendingPathComponent("utf16le.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}hi\nbye",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf16LittleEndian,
            lineEnding: .lf
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(2)), [0xFF, 0xFE])
        let decoded = try XCTUnwrap(String(data: raw.dropFirst(2), encoding: .utf16LittleEndian))
        XCTAssertEqual(decoded, "hi\nbye")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"))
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

    func testWriteTextAtomicallyRejectsDanglingSymlinkWithoutCreatingDestination() throws {
        let missingDestination = tempRoot.appendingPathComponent("missing-target.md")
        let danglingLink = tempRoot.appendingPathComponent("dangling.md")
        try fm.createSymbolicLink(at: danglingLink, withDestinationURL: missingDestination)

        XCTAssertThrowsError(
            try LeafspanSafeFileWriter.writeTextAtomically(
                "should not write",
                to: danglingLink,
                expectedModifiedAt: nil
            )
        ) { error in
            let cocoa = error as? CocoaError
            XCTAssertEqual(cocoa?.code, .fileWriteNoPermission)
        }
        XCTAssertFalse(fm.fileExists(atPath: missingDestination.path))
    }

    func testWriteTextAtomicallyAllowsOverwriteWithinOneSecondToleranceWhenSHA256Matches() throws {
        let target = tempRoot.appendingPathComponent("within-tolerance.md")
        let initialData = Data("initial body".utf8)
        try initialData.write(to: target)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let slightlyDifferent = diskModified.addingTimeInterval(-0.5)
        let matchingHash = LeafspanSafeFileWriter.sha256Hex(initialData)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "updated body",
            to: target,
            expectedModifiedAt: slightlyDifferent,
            expectedSHA256: matchingHash
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when modification drift <= 1.0s and SHA256 matches, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "updated body")
    }

    func testWriteTextAtomicallyOverwritesExistingFileWhenNoExpectationsProvided() throws {
        let target = tempRoot.appendingPathComponent("unconditional.md")
        try "v1".write(to: target, atomically: true, encoding: .utf8)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "v2",
            to: target,
            expectedModifiedAt: nil,
            expectedSHA256: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "v2")
    }

    func testWriteTextAtomicallySavesConflictCopyWhenDiskHasInvalidEncodingAndStaleMetadata() throws {
        let target = tempRoot.appendingPathComponent("binary-corrupt.md")
        // Invalid UTF-8 byte sequence that fails LeafspanTextEncodingPolicy.decode
        let invalidBytes = Data([0xFF, 0xFE, 0x00, 0xD8, 0x00, 0xDC])
        try invalidBytes.write(to: target)
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_300)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "clean local text",
            to: target,
            expectedModifiedAt: Date(timeIntervalSince1970: 0),
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, _) = outcome else {
            return XCTFail("Expected .conflictSaved for undecodable disk content with stale timestamp, got \(outcome)")
        }
        XCTAssertEqual(try Data(contentsOf: target), invalidBytes)
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "clean local text")
    }

    func testWriteTextAtomicallyDefaultsEncodingToUTF8WhenOnlyLineEndingIsSpecified() throws {
        let target = tempRoot.appendingPathComponent("crlf-only.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "one\ntwo\n",
            to: target,
            expectedModifiedAt: nil,
            encoding: nil,
            lineEnding: .crlf
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertNotEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(data: raw, encoding: .utf8), "one\r\ntwo\r\n")
    }

    func testUniqueConflictURLInsertsCollisionIndexBeforeFileExtension() throws {
        let target = tempRoot.appendingPathComponent("notes.md")
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_400)

        let first = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertEqual(first.pathExtension, "md")
        try "occupied".write(to: first, atomically: true, encoding: .utf8)

        let second = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertEqual(second.pathExtension, "md")
        XCTAssertTrue(second.deletingPathExtension().lastPathComponent.hasSuffix("-1)"))
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
    }
    func testWriteTextAtomicallyPreservesLeadingBOMWhenEncodingIsExplicitUTF8() throws {
        let target = tempRoot.appendingPathComponent("explicit-utf8-bom.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}alpha\nbeta",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf8,
            lineEnding: .lf
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(data: raw.dropFirst(3), encoding: .utf8), "alpha\nbeta")
    }

    func testWriteTextAtomicallyDetectsFutureExpectedModifiedDateDrift() throws {
        let target = tempRoot.appendingPathComponent("future-drift.md")
        try "disk version".write(to: target, atomically: true, encoding: .utf8)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let futureExpected = diskModified.addingTimeInterval(10.0)
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_500)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "local version",
            to: target,
            expectedModifiedAt: futureExpected,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, _) = outcome else {
            return XCTFail("Expected .conflictSaved when expectedModifiedAt is >1.0s ahead, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "disk version")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "local version")
    }

    func testUniqueConflictURLAvoidsDanglingSymlinkCandidate() throws {
        let target = tempRoot.appendingPathComponent("report.md")
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_600)

        let first = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        let missing = tempRoot.appendingPathComponent("does-not-exist.md")
        try fm.createSymbolicLink(at: first, withDestinationURL: missing)
        XCTAssertFalse(fm.fileExists(atPath: first.path))

        let second = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertEqual(second.pathExtension, "md")
        XCTAssertTrue(second.deletingPathExtension().lastPathComponent.hasSuffix("-1)"))
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
    }

    func testWriteTextAtomicallyAllowsOverwriteWhenExpectedModifiedAtIsNilAndSHA256Matches() throws {
        let target = tempRoot.appendingPathComponent("hash-match.md")
        let initialData = Data("baseline".utf8)
        try initialData.write(to: target)
        let matchingHash = LeafspanSafeFileWriter.sha256Hex(initialData)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "updated",
            to: target,
            expectedModifiedAt: nil,
            expectedSHA256: matchingHash
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when SHA-256 matches and expectedModifiedAt is nil, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "updated")
    }

    func testWriteTextAtomicallyCreatesEmptyFileWhenTextIsEmpty() throws {
        let target = tempRoot.appendingPathComponent("empty.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "",
            to: target,
            expectedModifiedAt: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        XCTAssertEqual(try Data(contentsOf: target), Data())
    }

    func testWriteTextAtomicallyPreservesEncodingAndLineEndingInConflictCopyAndReturnsDiskModifiedDate() throws {
        let target = tempRoot.appendingPathComponent("conflict-encoded.md")
        try "remote body".write(to: target, atomically: true, encoding: .utf8)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let staleExpected = diskModified.addingTimeInterval(-10.0)
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_700)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}line1\nline2",
            to: target,
            expectedModifiedAt: staleExpected,
            encoding: .utf8BOM,
            lineEnding: .crlf,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let returnedModified) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertEqual(returnedModified, diskModified)
        let raw = try Data(contentsOf: conflictURL)
        XCTAssertEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(data: raw.dropFirst(3), encoding: .utf8), "line1\r\nline2")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "remote body")
    }

    func testWriteTextAtomicallySkipsConflictCopyWhenDiskUTF16LEMatchesNormalizedIncoming() throws {
        let target = tempRoot.appendingPathComponent("utf16-same.md")
        let diskData = LeafspanTextEncodingPolicy.encode(
            "hello\nworld",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try diskData.write(to: target)
        let wrongHash = LeafspanSafeFileWriter.sha256Hex(Data("stale".utf8))

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "hello\nworld",
            to: target,
            expectedModifiedAt: Date(timeIntervalSince1970: 0),
            expectedSHA256: wrongHash
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when decoded UTF-16LE LF-normalized text matches, got \(outcome)")
        }
    }

    func testWriteTextAtomicallyPreservesUTF16BigEndianAndStripsLeadingBOM() throws {
        let target = tempRoot.appendingPathComponent("utf16be.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}top\nbottom",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf16BigEndian,
            lineEnding: .lf
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(2)), [0xFE, 0xFF])
        let decoded = try XCTUnwrap(String(data: raw.dropFirst(2), encoding: .utf16BigEndian))
        XCTAssertEqual(decoded, "top\nbottom")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"))
    }

    func testWriteTextAtomicallySkipsOccupiedConflictSlotForHiddenICloudPlaceholder() throws {
        let target = tempRoot.appendingPathComponent("synced.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
        try Data("placeholder".utf8).write(to: placeholder)

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_800)
        let firstSlot = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        try "existing conflict".write(to: firstSlot, atomically: true, encoding: .utf8)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "new local draft",
            to: target,
            expectedModifiedAt: nil,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let modifiedAt) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertNil(modifiedAt)
        XCTAssertNotEqual(conflictURL.lastPathComponent, firstSlot.lastPathComponent)
        XCTAssertTrue(conflictURL.deletingPathExtension().lastPathComponent.hasSuffix("-1)"))
        XCTAssertEqual(try String(contentsOf: firstSlot, encoding: .utf8), "existing conflict")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "new local draft")
    }

    func testWriteTextAtomicallyDefaultsLineEndingToLFWhenOnlyEncodingIsSpecified() throws {
        let target = tempRoot.appendingPathComponent("utf8bom-default-lf.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}first\r\nsecond\r\n",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf8BOM,
            lineEnding: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(data: raw.dropFirst(3), encoding: .utf8), "first\nsecond\n")
    }

    func testWriteTextAtomicallySkipsConflictCopyWhenDiskUTF16BEMatchesNormalizedIncomingWithBOM() throws {
        let target = tempRoot.appendingPathComponent("utf16be-same.md")
        let diskData = LeafspanTextEncodingPolicy.encode(
            "alpha\nbeta",
            preservingLineEnding: .crlf,
            encoding: .utf16BigEndian
        )
        try diskData.write(to: target)
        let wrongHash = LeafspanSafeFileWriter.sha256Hex(Data("stale-base".utf8))

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}alpha\nbeta",
            to: target,
            expectedModifiedAt: Date(timeIntervalSince1970: 0),
            expectedSHA256: wrongHash
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when decoded UTF-16BE LF-normalized text matches incoming BOM text, got \(outcome)")
        }
    }

    func testWriteTextAtomicallyPreservesLeadingBOMWhenEncodingAndLineEndingAreNil() throws {
        let target = tempRoot.appendingPathComponent("raw-bom.md")
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}keep-bom\nline2",
            to: target,
            expectedModifiedAt: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written outcome, got \(outcome)")
        }
        let raw = try Data(contentsOf: target)
        XCTAssertEqual(Array(raw.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(data: raw.dropFirst(3), encoding: .utf8), "keep-bom\nline2")
    }

    func testWriteTextAtomicallySavesConflictCopyWithUTF16LEAndCRLFForHiddenICloudPlaceholder() throws {
        let target = tempRoot.appendingPathComponent("cloud-utf16le.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
        try Data("placeholder".utf8).write(to: placeholder)

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_900)
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "\u{FEFF}draft\nline2",
            to: target,
            expectedModifiedAt: nil,
            encoding: .utf16LittleEndian,
            lineEnding: .crlf,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let modifiedAt) = outcome else {
            return XCTFail("Expected .conflictSaved outcome, got \(outcome)")
        }
        XCTAssertNil(modifiedAt)
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        let raw = try Data(contentsOf: conflictURL)
        XCTAssertEqual(Array(raw.prefix(2)), [0xFF, 0xFE])
        let decoded = try XCTUnwrap(String(data: raw.dropFirst(2), encoding: .utf16LittleEndian))
        XCTAssertEqual(decoded, "draft\r\nline2")
        XCTAssertFalse(decoded.hasPrefix("\u{FEFF}"))
    }

    func testWriteTextAtomicallyAllowsOverwriteAtExactOneSecondToleranceBoundary() throws {
        let target = tempRoot.appendingPathComponent("exact-one-second.md")
        try "initial".write(to: target, atomically: true, encoding: .utf8)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let exactBoundary = diskModified.addingTimeInterval(-1.0)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "updated",
            to: target,
            expectedModifiedAt: exactBoundary,
            expectedSHA256: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when modification drift equals 1.0s boundary, got \(outcome)")
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "updated")
    }

    func testWriteTextAtomicallySkipsConflictCopyWhenOnlyModifiedDateDriftsAndContentMatches() throws {
        let target = tempRoot.appendingPathComponent("mtime-only-same.md")
        try Data("line1\r\nline2".utf8).write(to: target)
        let attrs = try fm.attributesOfItem(atPath: target.path)
        let diskModified = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let staleExpected = diskModified.addingTimeInterval(-10.0)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "line1\nline2",
            to: target,
            expectedModifiedAt: staleExpected,
            expectedSHA256: nil
        )

        guard case .written = outcome else {
            return XCTFail("Expected .written when only modifiedAt drifts and normalized content matches, got \(outcome)")
        }
    }

    func testUniqueConflictURLAvoidsExistingDirectoryAtCandidateSlot() throws {
        let target = tempRoot.appendingPathComponent("dir-slot.md")
        let fixedNow = Date(timeIntervalSince1970: 1_700_001_000)

        let first = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        try fm.createDirectory(at: first, withIntermediateDirectories: true)

        let second = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        XCTAssertEqual(second.pathExtension, "md")
        XCTAssertTrue(second.deletingPathExtension().lastPathComponent.hasSuffix("-1)"))
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
    }

    func testCopyItemSafelyRejectsSymlinksEvictedPlaceholdersAndEscapingDestinations() throws {
        let workspace = tempRoot.appendingPathComponent("Workspace", isDirectory: true)
        let external = tempRoot.appendingPathComponent("External", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)

        let secret = external.appendingPathComponent("secret.md")
        try Data("secret".utf8).write(to: secret)

        // 1. Symlink source file is rejected.
        let symlinkSource = external.appendingPathComponent("linked.md")
        try fm.createSymbolicLink(at: symlinkSource, withDestinationURL: secret)
        let dest1 = workspace.appendingPathComponent("linked.md")
        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(from: symlinkSource, to: dest1, workspaceRoot: workspace, fileManager: fm)
        ) { error in
            XCTAssertEqual(error as? LeafspanSafeCopyError, .symlinkNotAllowed("linked.md"))
        }
        XCTAssertFalse(fm.fileExists(atPath: dest1.path))

        // 2. Package containing a nested symlink is rejected without partial copy.
        let pkgWithSymlink = external.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try fm.createDirectory(at: pkgWithSymlink, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: pkgWithSymlink.appendingPathComponent("manifest.json"))
        try fm.createSymbolicLink(at: pkgWithSymlink.appendingPathComponent("escape.txt"), withDestinationURL: secret)
        let destPkg = workspace.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(from: pkgWithSymlink, to: destPkg, workspaceRoot: workspace, fileManager: fm)
        ) { error in
            XCTAssertEqual(error as? LeafspanSafeCopyError, .symlinkNotAllowed("escape.txt"))
        }
        XCTAssertFalse(fm.fileExists(atPath: destPkg.path))

        // 3. Evicted hidden `.icloud` placeholder source is rejected.
        let evictedSource = external.appendingPathComponent("CloudNote.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedSource)
        try Data("stub".utf8).write(to: placeholder)
        let destCloud = workspace.appendingPathComponent("CloudNote.md")
        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(from: evictedSource, to: destCloud, workspaceRoot: workspace, fileManager: fm)
        ) { error in
            XCTAssertEqual(error as? LeafspanSafeCopyError, .cloudPlaceholderNotDownloaded("CloudNote.md"))
        }
        XCTAssertFalse(fm.fileExists(atPath: destCloud.path))

        // 4. Destination escaping workspace root or traversing a symlinked folder is rejected.
        let validSource = external.appendingPathComponent("Good.md")
        try Data("# Good\n".utf8).write(to: validSource)
        let escapingDest = external.appendingPathComponent("Outside.md")
        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(from: validSource, to: escapingDest, workspaceRoot: workspace, fileManager: fm)
        ) { error in
            guard case .escapesWorkspaceRoot = error as? LeafspanPathSecurityError else {
                return XCTFail("Expected escapesWorkspaceRoot, got \(error)")
            }
        }
        let realSubdir = workspace.appendingPathComponent("RealSubdir", isDirectory: true)
        try fm.createDirectory(at: realSubdir, withIntermediateDirectories: true)
        let symlinkSubdir = workspace.appendingPathComponent("LinkedDir", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkSubdir, withDestinationURL: realSubdir)
        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(
                from: validSource,
                to: symlinkSubdir.appendingPathComponent("Good.md"),
                workspaceRoot: workspace,
                fileManager: fm
            )
        ) { error in
            guard case .symlinkDetected = error as? LeafspanPathSecurityError else {
                return XCTFail("Expected symlinkDetected, got \(error)")
            }
        }

        // 5. Valid file copies cleanly inside workspace.
        let validDest = workspace.appendingPathComponent("Good.md")
        try LeafspanSafeFileCopier.copyItemSafely(from: validSource, to: validDest, workspaceRoot: workspace, fileManager: fm)
        XCTAssertEqual(try String(contentsOf: validDest, encoding: .utf8), "# Good\n")
    }

    func testCopyItemSafelyRequestsPlaceholderDownloadAndPreservesCloudErrorWhenDownloadFails() throws {
        final class RecordingDownloadFileManager: FileManager {
            var requestedDownloadURLs: [URL] = []
            var downloadError: Error?

            override func startDownloadingUbiquitousItem(at url: URL) throws {
                requestedDownloadURLs.append(url)
                if let downloadError {
                    throw downloadError
                }
            }
        }

        let workspace = tempRoot.appendingPathComponent("Workspace", isDirectory: true)
        let external = tempRoot.appendingPathComponent("External", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)

        let evictedSource = external.appendingPathComponent("CloudNote.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedSource)
        try Data("stub".utf8).write(to: placeholder)

        let recordingFM = RecordingDownloadFileManager()
        recordingFM.downloadError = CocoaError(.fileReadUnknown)
        let dest = workspace.appendingPathComponent("CloudNote.md")

        XCTAssertThrowsError(
            try LeafspanSafeFileCopier.copyItemSafely(
                from: evictedSource,
                to: dest,
                workspaceRoot: workspace,
                fileManager: recordingFM
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanSafeCopyError, .cloudPlaceholderNotDownloaded("CloudNote.md"))
        }

        XCTAssertEqual(recordingFM.requestedDownloadURLs.map(\.standardizedFileURL), [placeholder.standardizedFileURL])
        XCTAssertFalse(fm.fileExists(atPath: dest.path))
    }

}
