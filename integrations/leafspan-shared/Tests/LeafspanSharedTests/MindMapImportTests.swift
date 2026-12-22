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

    func testXMindModernJSONImportsArrayAndStringLabelsAndEscapesHrefBracketsAndBackslash() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload: [[String: Any]] = [[
            "rootTopic": [
                "title": "Study Map",
                "labels": ["exam", "  ", "biology\nv2"],
                "href": #"https://example.com/docs/[v1]\guide"#,
                "children": [
                    "attached": [
                        [
                            "title": "Legacy String Label",
                            "labels": "review, urgent"
                        ]
                    ]
                ]
            ]
        ]]
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let archive = dir.appendingPathComponent("labels.xmind")
        try makeStoredZip(entries: [("content.json", jsonData)]).write(to: archive)

        let markdown = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertEqual(
            markdown,
            """
            # Study Map
            > Labels: exam, biology v2
            > [Open link](https://example.com/docs/%5Bv1%5D%5Cguide)
            - Legacy String Label
              > Labels: review, urgent

            """
        )
    }

    func testXMindLegacyXMLScopesTopicTitlesAndPreservesLabelsHrefAndEmptyTitlePolicy() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" xmlns:xlink="http://www.w3.org/1999/xlink">
          <sheet id="s1">
            <title>Main Sheet</title>
            <topic id="root" xlink:href="https://example.com/root(1)">
              <title>Real Root</title>
              <labels>
                <label>focus</label>
                <label>phase-1</label>
              </labels>
              <boundaries>
                <boundary id="b1">
                  <title>Boundary Should Not Overwrite</title>
                </boundary>
              </boundaries>
              <extensions>
                <extension provider="org.xmind.ui.map">
                  <content><title>Extension Should Not Overwrite</title></content>
                </extension>
              </extensions>
              <children>
                <topics type="attached">
                  <topic id="c1">
                    <title>Child Topic</title>
                    <notes><plain>Note body</plain></notes>
                  </topic>
                </topics>
              </children>
            </topic>
          </sheet>
        </xmap-content>
        """
        let archive = dir.appendingPathComponent("scoped.xmind")
        try makeStoredZip(entries: [("content.xml", Data(xml.utf8))]).write(to: archive)

        let markdown = try LeafspanXMindImport.markdown(from: archive)
        XCTAssertEqual(
            markdown,
            """
            # Real Root
            > Labels: focus, phase\\-1
            > [Open link](https://example.com/root%281%29)
            - Child Topic
              > Note body

            """
        )

        let emptyTitleXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0">
          <sheet><topic><title>   </title></topic></sheet>
        </xmap-content>
        """
        let emptyArchive = dir.appendingPathComponent("empty-title.xmind")
        try makeStoredZip(entries: [("content.xml", Data(emptyTitleXML.utf8))]).write(to: emptyArchive)

        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: emptyArchive)) { error in
            guard case LeafspanXMindImport.Failure.malformed = error else {
                return XCTFail("Expected malformed error, got \(error)")
            }
        }
        XCTAssertEqual(
            try LeafspanXMindImport.markdown(from: emptyArchive, allowEmptyTopicTitle: true),
            "# \n"
        )
    }

    func testXMindUnreadableFileReportsFailedToReadInsteadOfTooLarge() throws {
        guard geteuid() != 0 else {
            throw XCTSkip("Permission check requires non-root execution.")
        }
        let dir = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        let file = dir.appendingPathComponent("locked.xmind")
        let validZip = makeStoredZip(entries: [("content.json", Data(#"[{"rootTopic":{"title":"Locked"}}]"#.utf8))])
        try validZip.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }

        XCTAssertThrowsError(try LeafspanXMindImport.markdown(from: file)) { error in
            guard case LeafspanXMindImport.Failure.failedToRead = error else {
                return XCTFail("Expected failedToRead error, got \(error)")
            }
        }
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

    // MARK: - MindNode Classic & Next

    private func encodeVarint(_ value: UInt64) -> Data {
        var remaining = value
        var data = Data()
        while true {
            var byte = UInt8(remaining & 0x7f)
            remaining >>= 7
            if remaining != 0 {
                byte |= 0x80
                data.append(byte)
            } else {
                data.append(byte)
                break
            }
        }
        return data
    }

    private func encodeBytesField(tag: Int, _ payload: Data) -> Data {
        var data = encodeVarint(UInt64((tag << 3) | 2))
        data.append(encodeVarint(UInt64(payload.count)))
        data.append(payload)
        return data
    }

    private func encodeVarintField(tag: Int, _ value: UInt64) -> Data {
        var data = encodeVarint(UInt64((tag << 3) | 0))
        data.append(encodeVarint(value))
        return data
    }

    private func encodeNextText(_ text: String) -> Data {
        let run = encodeBytesField(tag: 1, Data(text.utf8))
        let span = encodeBytesField(tag: 4, run)
        return encodeBytesField(tag: 1, span)
    }

    private func encodeNextNote(_ note: String) -> Data {
        let run = encodeBytesField(tag: 1, Data(note.utf8))
        let body = encodeBytesField(tag: 4, run)
        return encodeBytesField(tag: 1, body)
    }

    private func makeNextContentsData(
        treeID: Data = Data(repeating: 0x11, count: 16),
        nodes: [(id: Data, parentID: Data, order: UInt64, title: String, note: String?)]
    ) -> Data {
        var recordsData = Data()
        var relationsData = Data()
        for node in nodes {
            var properties = encodeVarintField(tag: 7, node.order)
            properties.append(encodeBytesField(tag: 11, encodeNextText(node.title)))
            if let note = node.note {
                properties.append(encodeBytesField(tag: 12, encodeNextNote(note)))
            }
            var record = encodeBytesField(tag: 1, node.id)
            record.append(encodeBytesField(tag: 2, properties))
            recordsData.append(encodeBytesField(tag: 2, record))

            var relation = encodeBytesField(tag: 1, node.id)
            relation.append(encodeBytesField(tag: 2, node.parentID))
            relationsData.append(encodeBytesField(tag: 2, relation))
        }

        var tree = encodeBytesField(tag: 1, treeID)
        tree.append(relationsData)

        var document = recordsData
        document.append(encodeBytesField(tag: 3, tree))

        let content = encodeBytesField(tag: 1, document)
        var snapshot = encodeBytesField(tag: 1, treeID)
        snapshot.append(encodeBytesField(tag: 2, content))
        return encodeBytesField(tag: 1, snapshot)
    }

    private func makeClassicMindNodePlist(
        version: Int = 9,
        mainNode: [String: Any]
    ) throws -> Data {
        let plist: [String: Any] = [
            "version": version,
            "canvas": [
                "mindMaps": [
                    ["mainNode": mainNode]
                ]
            ]
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .binary,
            options: 0
        )
    }

    func testMindNodeClassicImportsTasksMultilineCRLFNotesAndEscapesOrderedListDelimiters() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let mainNode: [String: Any] = [
            "title": ["text": "<p>Project<br/>Overview</p>"],
            "note": ["text": "<p>First line<br/>continued</p>\r\n<p>Second\r\nThird</p>\r\n<p>1. Ordered &amp; &lt;tag&gt;</p>"],
            "subnodes": [
                [
                    "title": ["text": "<p>1. Release v2.0 (final)</p>"],
                    "task": ["state": 1],
                    "subnodes": []
                ],
                [
                    "title": ["text": "<p>1.5 Verify *italic* &amp;lt;literal&amp;gt;</p>"],
                    "task": ["state": 2],
                    "subnodes": []
                ]
            ]
        ]
        let plistData = try makeClassicMindNodePlist(mainNode: mainNode)

        let archive = dir.appendingPathComponent("Classic.mindnode")
        try makeStoredZip(entries: [("contents.xml", plistData)]).write(to: archive)

        let expected = """
        # Project Overview
        > First line continued
        > Second
        > Third
        > 1\\. Ordered & &lt;tag&gt;
        - [ ] 1\\. Release v2.0 (final)
        - [x] 1.5 Verify \\*italic\\* &amp;lt;literal&amp;gt;

        """
        XCTAssertEqual(try LeafspanMindNodeImport.markdown(from: archive), expected)

        let bundle = dir.appendingPathComponent("ClassicDir.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try plistData.write(to: bundle.appendingPathComponent("contents.xml"))
        XCTAssertEqual(try LeafspanMindNodeImport.markdown(from: bundle), expected)
    }

    func testMindNodeClassicRejectsXMLPlistDTDAndClassifiesSymlinksOrEmptyAsMalformed() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let xmlPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd" [<!ENTITY x "boom">]>
        <plist version="1.0"><dict><key>version</key><integer>9</integer></dict></plist>
        """
        let xmlBundle = dir.appendingPathComponent("XMLPlist.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: xmlBundle, withIntermediateDirectories: true)
        try Data(xmlPlist.utf8).write(to: xmlBundle.appendingPathComponent("contents.xml"))
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: xmlBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported error, got \(error)")
            }
        }

        let target = dir.appendingPathComponent("secret.plist")
        try makeClassicMindNodePlist(mainNode: ["title": ["text": "<p>Leak</p>"], "subnodes": []]).write(to: target)
        let symlinkBundle = dir.appendingPathComponent("Symlink.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkBundle, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkBundle.appendingPathComponent("contents.xml"),
            withDestinationURL: target
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: symlinkBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed error for symlink contents.xml, got \(error)")
            }
        }

        let emptyArchive = dir.appendingPathComponent("Empty.mindnode")
        try Data().write(to: emptyArchive)
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: emptyArchive)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed error for empty archive, got \(error)")
            }
        }

        let missingContentsBundle = dir.appendingPathComponent("Missing.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: missingContentsBundle, withIntermediateDirectories: true)
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: missingContentsBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed error for missing contents.xml, got \(error)")
            }
        }
    }

    func testMindNodeNextPreservesMultilineCRLFNotesFallbackTitleAndDepthLimits() throws {
        let dir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let treeID = Data(repeating: 0x01, count: 16)
        let rootID = Data(repeating: 0x02, count: 16)
        let childID = Data(repeating: 0x03, count: 16)

        let nextBundle = dir.appendingPathComponent("Next.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: nextBundle, withIntermediateDirectories: true)
        let metadata = try JSONSerialization.data(
            withJSONObject: ["fileFormatVersion": 1, "minFileFormatVersionForReading": 1]
        )
        try metadata.write(to: nextBundle.appendingPathComponent("Metadata.json"))
        let contents = makeNextContentsData(
            treeID: treeID,
            nodes: [
                (id: rootID, parentID: treeID, order: 0, title: "Root\r\nTitle", note: "Line 1\r\nLine 2"),
                (id: childID, parentID: rootID, order: 0, title: "1. Child", note: "Alpha\r\n2) Beta\rGamma")
            ]
        )
        try contents.write(to: nextBundle.appendingPathComponent("Contents.data"))

        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: nextBundle),
            """
            # Root Title
            > Line 1
            > Line 2
            - 1\\. Child
              > Alpha
              > 2\\) Beta
              > Gamma

            """
        )

        // Multi-root package whose filename sanitizes to whitespace should fall back to "Mind Maps".
        let root2ID = Data(repeating: 0x04, count: 16)
        let multiRootBundle = dir.appendingPathComponent("---_---.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: multiRootBundle, withIntermediateDirectories: true)
        try metadata.write(to: multiRootBundle.appendingPathComponent("Metadata.json"))
        try makeNextContentsData(
            treeID: treeID,
            nodes: [
                (id: rootID, parentID: treeID, order: 0, title: "First", note: nil),
                (id: root2ID, parentID: treeID, order: 1, title: "Second", note: nil)
            ]
        ).write(to: multiRootBundle.appendingPathComponent("Contents.data"))

        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: multiRootBundle),
            "# Mind Maps\n- First\n- Second\n"
        )

        // Symlinked Contents.data must fail with malformed (not tooLarge).
        let symlinkNext = dir.appendingPathComponent("SymlinkNext.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkNext, withIntermediateDirectories: true)
        try metadata.write(to: symlinkNext.appendingPathComponent("Metadata.json"))
        try FileManager.default.createSymbolicLink(
            at: symlinkNext.appendingPathComponent("Contents.data"),
            withDestinationURL: nextBundle.appendingPathComponent("Contents.data")
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: symlinkNext)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed error for symlinked Contents.data, got \(error)")
            }
        }

        // Depth 65 (indices 0...64) exceeds the documented 64-level maximum.
        var deepNodes: [(id: Data, parentID: Data, order: UInt64, title: String, note: String?)] = []
        for level in 0...64 {
            var nodeID = Data(repeating: 0, count: 16)
            nodeID[0] = UInt8(level + 2)
            let parentID: Data
            if level == 0 {
                parentID = treeID
            } else {
                var prev = Data(repeating: 0, count: 16)
                prev[0] = UInt8(level + 1)
                parentID = prev
            }
            deepNodes.append((id: nodeID, parentID: parentID, order: 0, title: "Level \(level)", note: nil))
        }
        let deepBundle = dir.appendingPathComponent("DeepNext.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: deepBundle, withIntermediateDirectories: true)
        try metadata.write(to: deepBundle.appendingPathComponent("Metadata.json"))
        try makeNextContentsData(treeID: treeID, nodes: deepNodes)
            .write(to: deepBundle.appendingPathComponent("Contents.data"))
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: deepBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.tooDeep = error else {
                return XCTFail("Expected tooDeep error, got \(error)")
            }
        }
    }
}
