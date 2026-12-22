import Foundation
import XCTest
@testable import LeafspanShared

final class MindMapImportTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanMindMapImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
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

    func testOPMLRejectsUTF16DTDAndEntityExpansionAcrossEncodings() throws {
        let dtdXML = """
        <?xml version="1.0" encoding="UTF-16"?>
        <!DOCTYPE opml [<!ENTITY bomb "boom">]>
        <opml version="2.0"><body><outline text="&bomb;"/></body></opml>
        """
        let utf16LENoBOM = try XCTUnwrap(dtdXML.data(using: .utf16LittleEndian))
        let utf16BENoBOM = try XCTUnwrap(dtdXML.data(using: .utf16BigEndian))
        let utf16LEWithBOM = Data([0xFF, 0xFE]) + utf16LENoBOM
        let utf16BEWithBOM = Data([0xFE, 0xFF]) + utf16BENoBOM

        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf16LEWithBOM))
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf16BEWithBOM))
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: utf16LENoBOM))

        let validXML = """
        <?xml version="1.0" encoding="UTF-16"?>
        <opml version="2.0"><body><outline text="Root"><outline text="Child"/></outline></body></opml>
        """
        let validUTF16Body = try XCTUnwrap(validXML.data(using: .utf16LittleEndian))
        let validUTF16 = Data([0xFF, 0xFE]) + validUTF16Body
        XCTAssertEqual(try LeafspanOPMLMindMapImport.markdown(from: validUTF16), "# Root\n- Child\n")
    }

    func testXMindLegacyXMLRejectsUTF16DTDAndNormalizesCRLFNotes() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dtdXML = """
        <?xml version="1.0" encoding="UTF-16"?>
        <!DOCTYPE xmap-content [<!ENTITY x "bad">]>
        <xmap-content><sheet><topic><title>&x;</title></topic></sheet></xmap-content>
        """
        let dtdBody = try XCTUnwrap(dtdXML.data(using: .utf16LittleEndian))
        let dtdBytes = Data([0xFF, 0xFE]) + dtdBody
        let badArchive = dir.appendingPathComponent("dtd.xmind")
        try makeStoredZip(entries: [("content.xml", dtdBytes)]).write(to: badArchive)
        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: badArchive))

        let validLegacyXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0"><sheet>
          <topic>
            <title>Line A\r\nLine B</title>
            <notes><plain>Note 1\r\nNote 2</plain></notes>
          </topic>
        </sheet></xmap-content>
        """
        let goodArchive = dir.appendingPathComponent("crlf-legacy.xmind")
        try makeStoredZip(entries: [("content.xml", Data(validLegacyXML.utf8))]).write(to: goodArchive)
        XCTAssertEqual(
            try LeafspanXMindImport.markdown(from: goodArchive),
            "# Line A Line B\n> Note 1\n> Note 2\n"
        )
    }

    func testXMindModernJSONNormalizesCRLFNotesAndEscapesUnsafeHrefCharacters() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload: [[String: Any]] = [[
            "rootTopic": [
                "title": "Top\r\nTitle",
                "href": "https://example.com/Swift_(lang",
                "notes": ["plain": ["content": "First line\r\nSecond line\rThird line"]],
                "children": [
                    "attached": [
                        ["title": "1. Release v2.0 (final)"]
                    ]
                ]
            ]
        ]]
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let archive = dir.appendingPathComponent("modern.xmind")
        try makeStoredZip(entries: [("content.json", jsonData)]).write(to: archive)

        let markdown = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertEqual(
            markdown,
            """
            # Top Title
            > First line
            > Second line
            > Third line
            > [Open link](https://example.com/Swift_%28lang)
            - 1\\. Release v2.0 (final)

            """
        )
    }

    func testOrderedListEscapingOnlyEscapesLeadingDelimiterInOPML() throws {
        let opml = """
        <opml version="2.0"><body>
          <outline text="Root">
            <outline text="1. Release v2.0 (final)"/>
            <outline text="2) Check https://example.com/doc.pdf (draft)"/>
            <outline text="1.5 Release"/>
          </outline>
        </body></opml>
        """
        let markdown = try LeafspanOPMLMindMapImport.markdown(from: Data(opml.utf8))
        XCTAssertEqual(
            markdown,
            """
            # Root
            - 1\\. Release v2.0 (final)
            - 2\\) Check https://example.com/doc.pdf (draft)
            - 1.5 Release

            """
        )
    }

    func testOPMLFromURLRejectsSymlinksDirectoriesWrongExtensionsAndOversizedFiles() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let validFile = dir.appendingPathComponent("Map.opml")
        let validData = Data("<opml version=\"2.0\"><body><outline text=\"Alpha\r\nBeta\"/></body></opml>".utf8)
        try validData.write(to: validFile)
        XCTAssertEqual(try LeafspanOPMLMindMapImport.markdown(from: validFile), "# Alpha Beta\n")
        XCTAssertEqual(try Data(contentsOf: validFile), validData)

        let symlink = dir.appendingPathComponent("Alias.opml")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: validFile)
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: symlink))

        let folder = dir.appendingPathComponent("Folder.opml", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: folder))

        let wrongExt = dir.appendingPathComponent("Map.xml")
        try validData.write(to: wrongExt)
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: wrongExt))

        let oversized = dir.appendingPathComponent("Huge.opml")
        try Data(repeating: 0x20, count: 5 * 1024 * 1024 + 1).write(to: oversized)
        XCTAssertThrowsError(try LeafspanOPMLMindMapImport.markdown(from: oversized)) { error in
            guard case LeafspanOPMLMindMapImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge error, got \(error)")
            }
        }
    }
}
