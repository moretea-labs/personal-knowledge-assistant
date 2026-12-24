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
}
