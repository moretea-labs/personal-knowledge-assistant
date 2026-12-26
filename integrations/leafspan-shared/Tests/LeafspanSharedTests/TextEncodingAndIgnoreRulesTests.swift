import Foundation
import XCTest
@testable import LeafspanShared

final class TextEncodingAndIgnoreRulesTests: XCTestCase {
    func testLineEndingDetectionAndTieBreaking() {
        XCTAssertEqual(LeafspanLineEnding.detect(in: ""), .lf)
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\nb\nc"), .lf)
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\r\nb\r\nc"), .crlf)
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\rb\rc"), .cr)
        // Tie: CRLF == CR (> LF) prefers CRLF.
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\r\nb\rc"), .crlf)
        // Tie: CRLF == LF prefers LF.
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\r\nb\nc"), .lf)
        // Strict majority CR wins.
        XCTAssertEqual(LeafspanLineEnding.detect(in: "a\rb\rc\r\nd"), .cr)
    }

    func testLineEndingNormalizeAndApply() {
        let mixed = "one\r\ntwo\rthree\nfour"
        XCTAssertEqual(LeafspanLineEnding.normalizeToLF(mixed), "one\ntwo\nthree\nfour")
        XCTAssertEqual(LeafspanLineEnding.apply(.lf, to: mixed), "one\ntwo\nthree\nfour")
        XCTAssertEqual(LeafspanLineEnding.apply(.crlf, to: mixed), "one\r\ntwo\r\nthree\r\nfour")
        XCTAssertEqual(LeafspanLineEnding.apply(.cr, to: mixed), "one\rtwo\rthree\rfour")
    }

    func testEncodeAndDecodeAllEncodingsRoundTrip() {
        let source = "Leafspan 笔记\nLine 2\n🚀"
        let kinds: [LeafspanTextEncodingKind] = [.utf8, .utf8BOM, .utf16LittleEndian, .utf16BigEndian]
        let endings: [LeafspanLineEnding] = [.lf, .crlf, .cr]

        for kind in kinds {
            for ending in endings {
                let encoded = LeafspanTextEncodingPolicy.encode(
                    source,
                    preservingLineEnding: ending,
                    encoding: kind
                )
                guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(encoded) else {
                    XCTFail("Expected decode success for \(kind) / \(ending)")
                    continue
                }
                XCTAssertEqual(decoded.encoding, kind)
                XCTAssertEqual(decoded.originalLineEnding, ending)
                XCTAssertEqual(decoded.textNormalizedLF, source)
            }
        }
    }

    func testDecodeEmptyBOMAndBinaryAndInvalidEncodings() {
        let emptyBOM = Data([0xEF, 0xBB, 0xBF])
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(emptyBOM),
            .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf8BOM, originalLineEnding: .lf))
        )

        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0x61, 0x00, 0x62])),
            .failure(.binaryDataDetected)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xEF, 0xBB, 0xBF, 0x00])),
            .failure(.binaryDataDetected)
        )
        // UTF-16LE containing NUL scalar.
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFF, 0xFE, 0x61, 0x00, 0x00, 0x00])),
            .failure(.binaryDataDetected)
        )
        // UTF-16BE containing NUL scalar.
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFE, 0xFF, 0x00, 0x61, 0x00, 0x00])),
            .failure(.binaryDataDetected)
        )
        // Invalid UTF-8 bytes.
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFF, 0x01])),
            .failure(.unsupportedEncoding)
        )
        // Odd-byte UTF-16 is rejected by full decode.
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFF, 0xFE, 0x41])),
            .failure(.unsupportedEncoding)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFE, 0xFF, 0x00])),
            .failure(.unsupportedEncoding)
        )
    }

    func testDecodePrefixHandlesSplitUTF8AndUTF16Sequences() {
        // UTF-8 CJK (3 bytes) truncated by 1 byte.
        let utf8CJK = Data("A记".utf8)
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(utf8CJK.dropLast(1)),
            .success(LeafspanDecodedText(textNormalizedLF: "A", encoding: .utf8, originalLineEnding: .lf))
        )

        // UTF-8 BOM + emoji (4 bytes) truncated by 2 bytes.
        var bomEmoji = Data([0xEF, 0xBB, 0xBF])
        bomEmoji.append(contentsOf: "Hi🚀".utf8)
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(bomEmoji.dropLast(2)),
            .success(LeafspanDecodedText(textNormalizedLF: "Hi", encoding: .utf8BOM, originalLineEnding: .lf))
        )

        // UTF-16LE with split surrogate pair (emoji = 2 code units = 4 bytes) and odd trailing byte.
        let utf16LE = LeafspanTextEncodingPolicy.encode("A🚀", encoding: .utf16LittleEndian)
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(utf16LE.dropLast(1)),
            .success(LeafspanDecodedText(textNormalizedLF: "A", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(utf16LE.dropLast(2)),
            .success(LeafspanDecodedText(textNormalizedLF: "A", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )

        // UTF-16BE with BOM + lone high surrogate yields empty string cleanly.
        let loneHighBE = Data([0xFE, 0xFF, 0xD8, 0x3D])
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(loneHighBE),
            .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16BigEndian, originalLineEnding: .lf))
        )

        // Non-zero-based Data slices must not crash or read bytes before startIndex.
        let paddedLE = Data([0x99, 0x99, 0x99, 0x99]) + utf16LE.dropLast(2)
        let sliceLE = paddedLE[4...]
        XCTAssertEqual(sliceLE.startIndex, 4)
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(sliceLE),
            .success(LeafspanDecodedText(textNormalizedLF: "A", encoding: .utf16LittleEndian, originalLineEnding: .lf))
        )

        let paddedBE = Data([0x00, 0x00, 0x00, 0x00, 0xFE, 0xFF, 0xD8, 0x3D])
        let sliceBE = paddedBE[4...]
        XCTAssertEqual(sliceBE.startIndex, 4)
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(sliceBE),
            .success(LeafspanDecodedText(textNormalizedLF: "", encoding: .utf16BigEndian, originalLineEnding: .lf))
        )
    }

    func testIgnoreRulesParseAndMatching() {
        let content = """
        # Comment line

          !
          /
          !/
        *.tmp
        !keep.tmp
        /root-only.md
        cache/
        docs/**/draft?.md
        notes[1]+(v2).md
        """
        let rules = LeafspanIgnoreRules.parse(content)
        XCTAssertEqual(rules.rules.count, 6)

        // Default ignored directories and descendants.
        XCTAssertTrue(rules.isIgnored(relativePath: "node_modules", isDirectory: true))
        XCTAssertTrue(rules.isIgnored(relativePath: "pkg/node_modules/index.js", isDirectory: false))
        XCTAssertTrue(rules.isIgnored(relativePath: ".git/HEAD", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "notes/readme.md", isDirectory: false))

        // Wildcard + negation.
        XCTAssertTrue(rules.isIgnored(relativePath: "a/b/foo.tmp", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "keep.tmp", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "sub/keep.tmp", isDirectory: false))

        // Anchored rule applies only at workspace root.
        XCTAssertTrue(rules.isIgnored(relativePath: "root-only.md", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "sub/root-only.md", isDirectory: false))

        // Directory-only rule matches directory and descendants, not a plain file of the same name.
        XCTAssertTrue(rules.isIgnored(relativePath: "cache", isDirectory: true))
        XCTAssertTrue(rules.isIgnored(relativePath: "cache/nested/item.bin", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "cache", isDirectory: false))

        // Recursive glob + single-character wildcard.
        XCTAssertTrue(rules.isIgnored(relativePath: "docs/draft1.md", isDirectory: false))
        XCTAssertTrue(rules.isIgnored(relativePath: "docs/a/b/draftA.md", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "docs/draft10.md", isDirectory: false))

        // Regex metacharacters are matched literally.
        XCTAssertTrue(rules.isIgnored(relativePath: "notes[1]+(v2).md", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "notes1+(v2).md", isDirectory: false))
    }

    func testIgnoreRulesLoadFromWorkspaceRootAndRejectSymlink() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-ignore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Missing .leafspanignore returns .default.
        XCTAssertEqual(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm), .default)

        // Valid regular .leafspanignore loads rules.
        let ignoreURL = tempRoot.appendingPathComponent(".leafspanignore", isDirectory: false)
        try "*.bak\n".write(to: ignoreURL, atomically: true, encoding: .utf8)
        let loaded = LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm)
        XCTAssertTrue(loaded.isIgnored(relativePath: "foo.bak", isDirectory: false))
        XCTAssertFalse(loaded.isIgnored(relativePath: "foo.md", isDirectory: false))

        // Symlink .leafspanignore is rejected and falls back to .default.
        let outsideTarget = tempRoot.appendingPathComponent("outside.txt", isDirectory: false)
        try "*.secret\n".write(to: outsideTarget, atomically: true, encoding: .utf8)
        try fm.removeItem(at: ignoreURL)
        try fm.createSymbolicLink(at: ignoreURL, withDestinationURL: outsideTarget)
        XCTAssertEqual(LeafspanIgnoreRules.load(fromWorkspaceRoot: tempRoot, fileManager: fm), .default)
    }
}
