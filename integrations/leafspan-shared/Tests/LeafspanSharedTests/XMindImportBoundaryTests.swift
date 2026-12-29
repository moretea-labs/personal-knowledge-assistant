import Foundation
import XCTest
@testable import LeafspanShared

final class XMindImportBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanXMindBoundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func makeStoredZip(entries: [(name: String, data: Data)]) -> Data {
        func appendU16(_ value: UInt16, to data: inout Data) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 2))
        }
        func appendU32(_ value: UInt32, to data: inout Data) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 4))
        }
        func crc32(_ bytes: Data) -> UInt32 {
            var table = [UInt32](repeating: 0, count: 256)
            for i in 0..<256 {
                var c = UInt32(i)
                for _ in 0..<8 {
                    c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
                }
                table[i] = c
            }
            var crc: UInt32 = 0xFFFFFFFF
            for b in bytes {
                crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
            }
            return crc ^ 0xFFFFFFFF
        }

        var archive = Data()
        var central = Data()
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let checksum = crc32(entry.data)
            let localOffset = UInt32(archive.count)

            appendU32(0x04034b50, to: &archive)
            appendU16(20, to: &archive)
            appendU16(0x0800, to: &archive)
            appendU16(0, to: &archive)
            appendU16(0, to: &archive)
            appendU16(0, to: &archive)
            appendU32(checksum, to: &archive)
            appendU32(UInt32(entry.data.count), to: &archive)
            appendU32(UInt32(entry.data.count), to: &archive)
            appendU16(UInt16(nameData.count), to: &archive)
            appendU16(0, to: &archive)
            archive.append(nameData)
            archive.append(entry.data)

            appendU32(0x02014b50, to: &central)
            appendU16(20, to: &central)
            appendU16(20, to: &central)
            appendU16(0x0800, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU32(checksum, to: &central)
            appendU32(UInt32(entry.data.count), to: &central)
            appendU32(UInt32(entry.data.count), to: &central)
            appendU16(UInt16(nameData.count), to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU32(0, to: &central)
            appendU32(localOffset, to: &central)
            central.append(nameData)
        }

        let centralOffset = UInt32(archive.count)
        let centralSize = UInt32(central.count)
        archive.append(central)

        appendU32(0x06054b50, to: &archive)
        appendU16(0, to: &archive)
        appendU16(0, to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU32(centralSize, to: &archive)
        appendU32(centralOffset, to: &archive)
        appendU16(0, to: &archive)
        return archive
    }

    private func writeJSONArchive(_ name: String, payload: Any) throws -> URL {
        let data = try JSONSerialization.data(withJSONObject: payload)
        let file = tempDir.appendingPathComponent(name)
        try makeStoredZip(entries: [("content.json", data)]).write(to: file)
        return file
    }

    private func writeXMLArchive(_ name: String, xml: String) throws -> URL {
        let file = tempDir.appendingPathComponent(name)
        try makeStoredZip(entries: [("content.xml", Data(xml.utf8))]).write(to: file)
        return file
    }

    func testRejectsWrongExtensionSymlinkDirectoryMissingAndUnsupportedArchive() throws {
        let valid = try writeJSONArchive("valid.xmind", payload: [["rootTopic": ["title": "Root"]]])

        let wrongExt = tempDir.appendingPathComponent("valid.zip")
        try FileManager.default.copyItem(at: valid, to: wrongExt)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: wrongExt)) { error in
            guard case LeafspanXMindImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported, got \(error)")
            }
        }

        let symlink = tempDir.appendingPathComponent("alias.xmind")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: valid)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: symlink)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for symlink, got \(error)")
            }
        }

        let dirURL = tempDir.appendingPathComponent("folder.xmind", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: dirURL)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for directory, got \(error)")
            }
        }

        let missing = tempDir.appendingPathComponent("missing.xmind")
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: missing)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for missing file, got \(error)")
            }
        }

        let noContent = tempDir.appendingPathComponent("empty-archive.xmind")
        try makeStoredZip(entries: [("metadata.json", Data("{}".utf8))]).write(to: noContent)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: noContent)) { error in
            guard case LeafspanXMindImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported for archive missing content.json/xml, got \(error)")
            }
        }
    }

    func testModernJSONMultiSheetSheetTitleRelationshipsMarkersAndChildKinds() throws {
        let payload: [[String: Any]] = [
            [
                "title": "Overview Sheet",
                "rootTopic": [
                    "id": "r1",
                    "title": "Root One",
                    "markers": [["markerId": "priority-1"], ["markerId": "   "], ["markerId": "task-done"]],
                    "children": [
                        "attached": [["id": "a1", "title": "Attached Node"]],
                        "detached": [["id": "d1", "title": "Floating Node"]],
                        "summary": [["id": "s1", "title": "Summary Node"]],
                        "callout": [["id": "c1", "title": "Callout Node"]]
                    ]
                ],
                "relationships": [
                    ["end1Id": "a1", "end2Id": "d1", "title": "links to"],
                    ["end1Id": "s1", "end2Id": "unknown-id"],
                    ["end1Id": "missing-end2"]
                ]
            ],
            [
                "rootTopic": [
                    "title": "Root Two"
                ]
            ]
        ]

        let archive = try writeJSONArchive("multi.xmind", payload: payload)
        let markdown = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertEqual(
            markdown,
            """
            # Mind Maps
            - Root One
              > Sheet: Overview Sheet
              > Markers: priority\\-1, task\\-done
              > Relationship: Attached Node ↔ Floating Node — links to
              > Relationship: Summary Node ↔ unknown\\-id
              - Attached Node
              - Floating Node
              - \\[Summary\\] Summary Node
              - \\[Callout\\] Callout Node
            - Root Two

            """
        )
    }

    func testModernJSONHrefSchemesAndEmbeddedImageFallbackVsResolver() throws {
        let payload: [[String: Any]] = [[
            "rootTopic": [
                "title": "Links & Images",
                "href": "xmind:#topic-42",
                "image": ["src": "xap:resources/diagram.png"],
                "children": [
                    "attached": [
                        ["title": "Attachment", "href": "xap:resources/spec.pdf"],
                        ["title": "NonHTTP", "href": "javascript:alert(1)"],
                        ["title": "InvalidURL", "href": "not a valid :: url"],
                        ["title": "FragmentlessXMind", "href": "xmind:"]
                    ]
                ]
            ]
        ]]
        let archive = try writeJSONArchive("schemes.xmind", payload: payload)

        let fallback = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertTrue(fallback.contains("> XMind topic reference: topic\\-42"))
        XCTAssertTrue(fallback.contains("> Image reference: xap:resources/diagram.png"))
        XCTAssertTrue(fallback.contains("> Attachment reference: xap:resources/spec.pdf"))
        XCTAssertTrue(fallback.contains("> Link reference: javascript:alert(1)"))
        XCTAssertTrue(fallback.contains("> Link reference: not a valid :: url"))
        XCTAssertTrue(fallback.contains("> XMind topic reference: xmind:"))

        var seenSource: String?
        var seenArchiveSize = 0
        let resolved = try LeafspanXMindImport.markdown(from: archive) { source, data in
            seenSource = source
            seenArchiveSize = data.count
            return "attachments/diagram.png"
        }
        XCTAssertEqual(seenSource, "xap:resources/diagram.png")
        XCTAssertGreaterThan(seenArchiveSize, 0)
        XCTAssertTrue(resolved.contains("![XMind image](attachments/diagram.png)"))
        XCTAssertFalse(resolved.contains("Image reference:"))
    }

    func testModernJSONResolverErrorPropagatesAndDepthCap64() throws {
        struct ResolverBoom: Error {}

        let withImage = try writeJSONArchive("img-error.xmind", payload: [[
            "rootTopic": ["title": "Root", "image": ["src": "xap:resources/a.png"]]
        ]])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: withImage) { _, _ in
            throw ResolverBoom()
        }) { error in
            XCTAssertTrue(error is ResolverBoom, "Expected ResolverBoom, got \(error)")
        }

        func buildNested(depth: Int) -> [String: Any] {
            var node: [String: Any] = ["title": "D\(depth)"]
            if depth > 0 {
                node["children"] = ["attached": [buildNested(depth: depth - 1)]]
            }
            return node
        }

        let maxAllowed = try writeJSONArchive("depth-63.xmind", payload: [["rootTopic": buildNested(depth: 63)]])
        let markdown = try LeafspanXMindImport.markdown(from: maxAllowed)
        XCTAssertTrue(markdown.hasPrefix("# D63\n"))
        XCTAssertTrue(markdown.contains("- D0\n"))

        let tooDeep = try writeJSONArchive("depth-64.xmind", payload: [["rootTopic": buildNested(depth: 64)]])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: tooDeep)) { error in
            guard case LeafspanXMindImport.Failure.tooDeep = error else {
                return XCTFail("Expected tooDeep, got \(error)")
            }
        }
    }

    func testModernJSONEmptyTitleAndRelationshipCap() throws {
        let emptyTitle = try writeJSONArchive("empty-title.xmind", payload: [["rootTopic": ["title": "   "]]])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: emptyTitle)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed, got \(error)")
            }
        }
        XCTAssertEqual(try LeafspanXMindImport.markdown(from: emptyTitle, allowEmptyTopicTitle: true), "# \n")

        let tooManyRelationships = (0...10_000).map { ["end1Id": "a\($0)", "end2Id": "b\($0)"] }
        let relArchive = try writeJSONArchive("too-many-rels.xmind", payload: [[
            "rootTopic": ["title": "Root"],
            "relationships": tooManyRelationships
        ]])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: relArchive)) { error in
            guard case LeafspanXMindImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge, got \(error)")
            }
        }
    }

    func testLegacyXMLImageFilteringResolverAndDepthCap() throws {
        struct LegacyImageError: Error {}

        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" xmlns:xhtml="http://www.w3.org/1999/xhtml">
          <sheet>
            <topic>
              <title>Legacy Root</title>
              <xhtml:img xhtml:src="xap:attachments/pic.png"/>
              <boundaries><boundary><xhtml:img xhtml:src="xap:ignored-boundary.png"/></boundary></boundaries>
              <extensions><extension><content><xhtml:img xhtml:src="xap:ignored-ext.png"/></content></extension></extensions>
            </topic>
          </sheet>
        </xmap-content>
        """
        let archive = try writeXMLArchive("legacy-img.xmind", xml: xml)

        let fallback = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertEqual(fallback, "# Legacy Root\n> Image reference: xap:attachments/pic.png\n")

        var sources: [String] = []
        let resolved = try LeafspanXMindImport.markdown(from: archive) { source, _ in
            sources.append(source)
            return "attachments/pic.png"
        }
        XCTAssertEqual(sources, ["xap:attachments/pic.png"])
        XCTAssertEqual(resolved, "# Legacy Root\n![XMind image](attachments/pic.png)\n")

        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: archive) { _, _ in
            throw LegacyImageError()
        }) { error in
            XCTAssertTrue(error is LegacyImageError, "Expected LegacyImageError, got \(error)")
        }

        func makeDeepXML(levels: Int) -> String {
            var body = "<xmap-content><sheet>"
            for i in 0..<levels {
                body += "<topic><title>L\(i)</title><children><topics type=\"attached\">"
            }
            for _ in 0..<levels {
                body += "</topics></children></topic>"
            }
            body += "</sheet></xmap-content>"
            return body
        }

        let allowedDeep = try writeXMLArchive("legacy-64.xmind", xml: makeDeepXML(levels: 64))
        XCTAssertTrue(try LeafspanXMindImport.markdown(from: allowedDeep).hasPrefix("# L0\n"))

        let rejectedDeep = try writeXMLArchive("legacy-65.xmind", xml: makeDeepXML(levels: 65))
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: rejectedDeep)) { error in
            guard case LeafspanXMindImport.Failure.tooDeep = error else {
                return XCTFail("Expected tooDeep, got \(error)")
            }
        }
    }

    func testModernJSONLabelsStringAndArrayFilteringAndHrefPercentEncoding() throws {
        let payload: [[String: Any]] = [[
            "rootTopic": [
                "title": "Labels Root",
                "labels": "  solo label  ",
                "children": [
                    "attached": [
                        [
                            "title": "Array Labels",
                            "labels": ["alpha", "   ", "beta"]
                        ],
                        [
                            "title": "Encoded Href",
                            "href": "https://example.com/doc(1)"
                        ]
                    ]
                ]
            ]
        ]]
        let archive = try writeJSONArchive("labels-href.xmind", payload: payload)
        let markdown = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertTrue(markdown.contains("> Labels: solo label\n"))
        XCTAssertTrue(markdown.contains("> Labels: alpha, beta\n"))
        XCTAssertTrue(markdown.contains("> [Open link](https://example.com/doc%281%29)\n"))
    }

    func testModernJSONEmptySheetsMalformedAndMissingRootTopic() throws {
        let emptySheets = try writeJSONArchive("empty-sheets.xmind", payload: [])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: emptySheets)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for empty sheets, got \(error)")
            }
        }

        let missingRoot = try writeJSONArchive("missing-root.xmind", payload: [["title": "No Root"]])
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: missingRoot)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for missing rootTopic, got \(error)")
            }
        }

        let brokenJSON = tempDir.appendingPathComponent("broken-json.xmind")
        try makeStoredZip(entries: [("content.json", Data("{not json".utf8))]).write(to: brokenJSON)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: brokenJSON)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for broken JSON, got \(error)")
            }
        }
    }

    func testModernJSONNodeCap10000AllowedAnd10001Rejected() throws {
        func makeWideJSON(childCount: Int) -> [[String: Any]] {
            let children: [[String: Any]] = (0..<childCount).map { ["title": "N\($0)"] }
            return [[
                "rootTopic": [
                    "title": "Root",
                    "children": ["attached": children]
                ]
            ]]
        }

        let allowed = try writeJSONArchive("nodes-10000.xmind", payload: makeWideJSON(childCount: 9_999))
        let markdown = try LeafspanXMindImport.markdown(from: allowed)
        XCTAssertTrue(markdown.hasPrefix("# Root\n"))
        XCTAssertTrue(markdown.contains("- N9998\n"))

        let rejected = try writeJSONArchive("nodes-10001.xmind", payload: makeWideJSON(childCount: 10_000))
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: rejected)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for 10001 JSON nodes, got \(error)")
            }
        }
    }

    func testLegacyXMLNotesLabelsHrefAndEmptyTitleHandling() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" xmlns:xlink="http://www.w3.org/1999/xlink">
          <sheet>
            <topic xlink:href="https://example.com/legacy(2)">
              <title>Legacy Rich</title>
              <notes><plain>Note line 1\nNote line 2</plain></notes>
              <labels><label>tag1</label><label>   </label><label>tag2</label></labels>
            </topic>
          </sheet>
        </xmap-content>
        """
        let richArchive = try writeXMLArchive("legacy-rich.xmind", xml: xml)
        let markdown = try LeafspanXMindImport.markdown(from: richArchive)
        XCTAssertTrue(markdown.contains("# Legacy Rich\n"))
        XCTAssertTrue(markdown.contains("> Note line 1\n"))
        XCTAssertTrue(markdown.contains("> Note line 2\n"))
        XCTAssertTrue(markdown.contains("> Labels: tag1, tag2\n"))
        XCTAssertTrue(markdown.contains("> [Open link](https://example.com/legacy%282%29)\n"))

        let emptyTitleXML = "<xmap-content><sheet><topic><title>   </title></topic></sheet></xmap-content>"
        let emptyArchive = try writeXMLArchive("legacy-empty-title.xmind", xml: emptyTitleXML)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: emptyArchive)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for empty legacy topic title, got \(error)")
            }
        }
        XCTAssertEqual(try LeafspanXMindImport.markdown(from: emptyArchive, allowEmptyTopicTitle: true), "# \n")
    }

    func testLegacyXMLRejectsForbiddenDeclarationAndNodeCap10001() throws {
        let dtdXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmap-content [<!ENTITY boom "x">]>
        <xmap-content><sheet><topic><title>&boom;</title></topic></sheet></xmap-content>
        """
        let dtdArchive = try writeXMLArchive("legacy-dtd.xmind", xml: dtdXML)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: dtdArchive)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for DTD/ENTITY XML, got \(error)")
            }
        }

        func makeWideXML(childCount: Int) -> String {
            var xml = "<xmap-content><sheet><topic><title>Root</title><children><topics type=\"attached\">"
            for i in 0..<childCount {
                xml += "<topic><title>C\(i)</title></topic>"
            }
            xml += "</topics></children></topic></sheet></xmap-content>"
            return xml
        }

        let allowed = try writeXMLArchive("legacy-nodes-10000.xmind", xml: makeWideXML(childCount: 9_999))
        let markdown = try LeafspanXMindImport.markdown(from: allowed)
        XCTAssertTrue(markdown.hasPrefix("# Root\n"))
        XCTAssertTrue(markdown.contains("- C9998\n"))

        let rejected = try writeXMLArchive("legacy-nodes-10001.xmind", xml: makeWideXML(childCount: 10_000))
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: rejected)) { error in
            guard case LeafspanXMindImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge for 10001 legacy XML nodes, got \(error)")
            }
        }
    }

    func testFailureDescriptionsAreNonEmpty() {
        let failures: [LeafspanXMindImport.Failure] = [
            .unsupported,
            .malformed,
            .missingEntry,
            .tooLarge,
            .tooDeep,
            .failedToRead
        ]
        for failure in failures {
            XCTAssertFalse((failure.errorDescription ?? "").isEmpty)
        }
        XCTAssertFalse((LeafspanXMindAttachmentFailure.unsupportedAttachment.errorDescription ?? "").isEmpty)
    }

    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    func testImportDocumentExtractsAndDeduplicatesEmbeddedPNGImagesAndRejectsUnsafePaths() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR4nGNgYAAAAAMAASsJTYQAAAAASUVORK5CYII="
        ))
        let content = #"""
        [{
          "rootTopic":{
            "id":"root",
            "title":"Study",
            "image":{"src":"xap:resources/diagram.png"},
            "children":{"attached":[{
              "id":"child",
              "title":"Cell",
              "image":{"src":"xap:resources/diagram.png"}
            }]}
          }
        }]
        """#
        let archiveURL = tempDir.appendingPathComponent("embedded.xmind")
        try makeStoredZip(entries: [
            ("content.json", Data(content.utf8)),
            ("resources/diagram.png", png)
        ]).write(to: archiveURL)

        let imported = try LeafspanXMindImport.importDocument(from: archiveURL)
        XCTAssertEqual(imported.images.count, 1)
        let image = try XCTUnwrap(imported.images.first)
        XCTAssertEqual(image.pngData, png)
        XCTAssertEqual(image.stem, "xmind-image-1")
        XCTAssertEqual(
            imported.markdown.components(separatedBy: image.marker).count - 1,
            2
        )

        let unsafeURL = tempDir.appendingPathComponent("unsafe.xmind")
        try makeStoredZip(entries: [
            ("content.json", Data(#"[{"rootTopic":{"title":"Study","image":{"src":"xap:resources/../outside.png"}}}]"#.utf8))
        ]).write(to: unsafeURL)
        XCTAssertThrowsError(try LeafspanXMindImport.importDocument(from: unsafeURL)) { error in
            XCTAssertEqual(error as? LeafspanXMindAttachmentFailure, .unsupportedAttachment)
        }
    }
    #endif
}
