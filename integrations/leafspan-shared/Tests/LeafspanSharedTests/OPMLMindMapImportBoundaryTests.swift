import Foundation
import XCTest
@testable import LeafspanShared

final class OPMLMindMapImportBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OPMLBoundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testMultipleRootOutlinesUseMindMapHeading() throws {
        let opml = """
        <opml version="2.0">
          <body>
            <outline text="Branch A">
              <outline text="Leaf A1"/>
            </outline>
            <outline text="Branch B"/>
          </body>
        </opml>
        """
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(
            markdown,
            """
            # Mind Map
            - Branch A
              - Leaf A1
            - Branch B

            """
        )
    }

    func testTitleAttributeFallbackAndEmptyTextRejection() throws {
        let titleOnly = """
        <opml version="2.0"><body><outline title="Fallback Title"/></body></opml>
        """
        XCTAssertEqual(
            try LeafspanOPMLMindMapImport.markdown(from: Data(titleOnly.utf8)),
            "# Fallback Title\n"
        )

        let emptyText = """
        <opml version="2.0"><body><outline text="   " title="Ignored"/></body></opml>
        """
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(emptyText.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }
    }

    func testEmptyBodyAndMissingStructureErrors() {
        let emptyBody = "<opml version=\"2.0\"><body></body></opml>"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(emptyBody.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.empty = error else {
                return XCTFail("Expected Failure.empty, got \(error)")
            }
        }

        let missingBody = "<opml version=\"2.0\"><head/></opml>"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(missingBody.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }

        let missingOPML = "<body><outline text=\"Orphan\"/></body>"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(missingOPML.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }
    }

    func testCaseInsensitiveTagsAndOutlinesOutsideBodyIgnored() throws {
        let opml = """
        <OPML version="2.0">
          <HEAD><OUTLINE text="HeaderIgnored"/></HEAD>
          <BODY>
            <OUTLINE text="Root">
              <Outline text="Child"/>
            </OUTLINE>
          </BODY>
        </OPML>
        """
        XCTAssertEqual(
            try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8)),
            "# Root\n- Child\n"
        )
    }

    func testDepthBoundary64Allowed65ThrowsTooDeep() throws {
        func makeNestedOPML(levels: Int) -> Data {
            var xml = "<opml version=\"2.0\"><body>"
            for i in 0..<levels {
                xml += "<outline text=\"L\(i)\">"
            }
            for _ in 0..<levels {
                xml += "</outline>"
            }
            xml += "</body></opml>"
            return Data(xml.utf8)
        }

        let allowed = try LeafspanOPMLMindMapImport.markdown(from: makeNestedOPML(levels: 64))
        XCTAssertTrue(allowed.hasPrefix("# L0\n"))
        XCTAssertTrue(allowed.contains("- L63\n"))

        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: makeNestedOPML(levels: 65))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.tooDeep = error else {
                return XCTFail("Expected Failure.tooDeep, got \(error)")
            }
        }
    }

    func testInlineEscapingCoversMarkdownPunctuationAndAngleBrackets() throws {
        let opml = """
        <opml version="2.0">
          <body>
            <outline text="Root">
              <outline text="a &lt;b&gt; *c* _d_ `e` [f] | g ~ h"/>
            </outline>
          </body>
        </opml>
        """
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(
            markdown,
            "# Root\n- a &lt;b&gt; \\*c\\* \\_d\\_ \\`e\\` \\[f\\] \\| g \\~ h\n"
        )
    }

    func testRejectsUTF32DTDAndOversizedData() {
        let payload = "<!DOCTYPE opml><opml version=\"2.0\"><body><outline text=\"X\"/></body></opml>"
        if let utf32LE = payload.data(using: .utf32LittleEndian) {
            XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf32LE)) { error in
                guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                    return XCTFail("Expected Failure.invalid, got \(error)")
                }
            }
        }
        if let utf32BE = payload.data(using: .utf32BigEndian) {
            XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf32BE)) { error in
                guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                    return XCTFail("Expected Failure.invalid, got \(error)")
                }
            }
        }

        let oversized = Data(count: 5 * 1024 * 1024 + 1)
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: oversized)) { error in
            guard case LeafspanOPMLMindMapImport.Failure.tooLarge = error else {
                return XCTFail("Expected Failure.tooLarge, got \(error)")
            }
        }
    }

    func testUppercaseOPMLExtensionAcceptedFromURL() throws {
        let fileURL = tempDir.appendingPathComponent("Upper.OPML")
        let data = Data("<opml version=\"2.0\"><body><outline text=\"Upper\"/></body></opml>".utf8)
        try data.write(to: fileURL)

        XCTAssertEqual(try LeafspanOPMLMindMapImport.markdown(from: fileURL), "# Upper\n")
    }

    func testFailureErrorDescriptionsAreNonEmpty() {
        let cases: [LeafspanOPMLMindMapImport.Failure] = [.empty, .invalid, .tooLarge, .tooDeep]
        for failure in cases {
            XCTAssertFalse((failure.errorDescription ?? "").isEmpty)
        }
    }

    func testNodeCountCap10000Allowed10001ThrowsInvalid() throws {
        func makeFlatOPML(count: Int) -> Data {
            var xml = "<opml version=\"2.0\"><body>"
            xml.reserveCapacity(count * 28 + 48)
            for i in 0..<count {
                xml += "<outline text=\"N\(i)\"/>"
            }
            xml += "</body></opml>"
            return Data(xml.utf8)
        }

        let allowed = try LeafspanOPMLMindMapImport.markdown(from: makeFlatOPML(count: 10_000))
        XCTAssertTrue(allowed.hasPrefix("# Mind Map\n- N0\n"))
        XCTAssertTrue(allowed.hasSuffix("- N9999\n"))

        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: makeFlatOPML(count: 10_001))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }
    }

    func testRejectsCaseInsensitiveEntityAndDoctypeDeclarations() throws {
        let entityOnlyUTF8 = "<opml version=\"2.0\"><!entity x \"bad\"><body><outline text=\"X\"/></body></opml>"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(entityOnlyUTF8.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }

        let mixedCaseDoctype = "<!DoCtYpE opml><opml version=\"2.0\"><body><outline text=\"X\"/></body></opml>"
        let utf16LE = try XCTUnwrap(mixedCaseDoctype.data(using: .utf16LittleEndian))
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf16LE)) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }
    }

    func testEntityLikeTextAndRemainingMarkdownPunctuationEscaped() throws {
        let opml = """
        <opml version="2.0">
          <body>
            <outline text="Root">
              <outline text="A &amp; B &amp;nbsp; &amp;#123; \\ # + - ! { }"/>
            </outline>
          </body>
        </opml>
        """
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(
            markdown,
            "# Root\n- A & B &amp;nbsp; &amp;\\#123; \\\\ \\# \\+ \\- \\! \\{ \\}\n"
        )
    }

    func testOrderedListDelimiterNineDigitBoundaryAndNoSpace() throws {
        let opml = """
        <opml version="2.0">
          <body>
            <outline text="Root">
              <outline text="999999999. Nine"/>
              <outline text="1234567890. Ten"/>
              <outline text="1.NoSpace"/>
            </outline>
          </body>
        </opml>
        """
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(
            markdown,
            """
            # Root
            - 999999999\\. Nine
            - 1234567890. Ten
            - 1.NoSpace

            """
        )
    }

    func testMultilineAttributeFlattenedAndUTF8BOMAccepted() throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let xml = "<opml version=\"2.0\"><body><outline text=\"Line1&#10;Line2&#13;&#10;Line3\"/></body></opml>"
        var data = bom
        data.append(Data(xml.utf8))
        XCTAssertEqual(try LeafspanOPMLMindMapImport.markdown(from: data), "# Line1 Line2 Line3\n")
    }

    func testMalformedXMLMissingFileAndMissingAttributesThrowInvalid() {
        let unclosed = "<opml version=\"2.0\"><body><outline text=\"X\">"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(unclosed.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }

        let noAttrs = "<opml version=\"2.0\"><body><outline/></body></opml>"
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: Data(noAttrs.utf8))) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }

        let missingURL = tempDir.appendingPathComponent("Missing.opml")
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: missingURL)) { error in
            guard case LeafspanOPMLMindMapImport.Failure.invalid = error else {
                return XCTFail("Expected Failure.invalid, got \(error)")
            }
        }
    }

    func testTextPrecedenceOverTitleAndTrailingOutlinesIgnored() throws {
        let opml = """
        <opml version="2.0">
          <body>
            <outline text="Primary" title="Secondary"/>
          </body>
          <outline text="AfterBody"/>
        </opml>
        """
        XCTAssertEqual(try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8)), "# Primary\n")
    }

    func testFlattenOneLineAndEscapeInlineTextNormalizeCRLFAndUnicodeNewlines() throws {
        XCTAssertEqual(
            LeafspanMindMapImportSupport.flattenOneLine("Line1\r\nLine2\u{2028}Line3\u{2029}Line4\rLine5"),
            "Line1 Line2 Line3 Line4 Line5"
        )
        XCTAssertEqual(
            LeafspanMindMapImportSupport.escapeInlineText("1.\u{2028}First item"),
            "1\\. First item"
        )
        XCTAssertEqual(
            LeafspanMindMapImportSupport.escapeInlineText("1.\r\nFirst item"),
            "1\\. First item"
        )

        let opml = "<opml version=\"2.0\"><body><outline text=\"Root\"><outline text=\"1.\u{2028}Item\u{2029}B\r\nC\"/></outline></body></opml>"
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(markdown, "# Root\n- 1\\. Item B C\n")
        XCTAssertFalse(markdown.contains("\r"))
        XCTAssertFalse(markdown.contains("\u{2028}"))
        XCTAssertFalse(markdown.contains("\u{2029}"))
    }
}
