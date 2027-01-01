import Foundation
import XCTest
@testable import LeafspanShared

final class MindNodeImportBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanMindNodeBoundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeClassicPlist(
        version: Int = 9,
        mindMaps: [[String: Any]]
    ) throws -> Data {
        let plist: [String: Any] = [
            "version": version,
            "canvas": ["mindMaps": mindMaps]
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .binary,
            options: 0
        )
    }

    private func writeClassicBundle(
        _ name: String,
        version: Int = 9,
        mindMaps: [[String: Any]]
    ) throws -> URL {
        let bundle = tempDir.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let data = try makeClassicPlist(version: version, mindMaps: mindMaps)
        try data.write(to: bundle.appendingPathComponent("contents.xml"))
        return bundle
    }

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

    private func writeNextBundle(
        _ name: String,
        metadataObject: [String: Any] = ["fileFormatVersion": 1, "minFileFormatVersionForReading": 1],
        treeID: Data = Data(repeating: 0x01, count: 16),
        contentTreeID: Data? = nil,
        records: [(id: Data, order: UInt64, title: String?, note: String?)] = [],
        relations: [(nodeID: Data, parentID: Data)] = []
    ) throws -> URL {
        let bundle = tempDir.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let metadata = try JSONSerialization.data(withJSONObject: metadataObject)
        try metadata.write(to: bundle.appendingPathComponent("Metadata.json"))

        var recordsData = Data()
        for node in records {
            var properties = encodeVarintField(tag: 7, node.order)
            if let title = node.title {
                properties.append(encodeBytesField(tag: 11, encodeNextText(title)))
            }
            if let note = node.note {
                properties.append(encodeBytesField(tag: 12, encodeNextNote(note)))
            }
            var record = encodeBytesField(tag: 1, node.id)
            record.append(encodeBytesField(tag: 2, properties))
            recordsData.append(encodeBytesField(tag: 2, record))
        }

        var relationsData = Data()
        for rel in relations {
            var relation = encodeBytesField(tag: 1, rel.nodeID)
            relation.append(encodeBytesField(tag: 2, rel.parentID))
            relationsData.append(encodeBytesField(tag: 2, relation))
        }

        var tree = encodeBytesField(tag: 1, contentTreeID ?? treeID)
        tree.append(relationsData)

        var document = recordsData
        document.append(encodeBytesField(tag: 3, tree))

        let content = encodeBytesField(tag: 1, document)
        var snapshot = encodeBytesField(tag: 1, treeID)
        snapshot.append(encodeBytesField(tag: 2, content))
        let archive = encodeBytesField(tag: 1, snapshot)
        try archive.write(to: bundle.appendingPathComponent("Contents.data"))
        return bundle
    }

    // MARK: - Top-level & Failure Descriptions

    func testRejectsWrongExtensionSymlinkPackageAndNonEmptyFailureDescriptions() throws {
        let valid = try writeClassicBundle(
            "Valid.mindnode",
            version: 7,
            mindMaps: [["mainNode": ["title": ["text": "<p>Root</p>"]]]]
        )
        XCTAssertEqual(try LeafspanMindNodeImport.markdown(from: valid), "# Root\n")

        let wrongExt = tempDir.appendingPathComponent("Valid.txt")
        try FileManager.default.copyItem(at: valid, to: wrongExt)
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: wrongExt)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported, got \(error)")
            }
        }

        let symlink = tempDir.appendingPathComponent("Alias.mindnode")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: valid)
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: symlink)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for symlink package, got \(error)")
            }
        }

        let failures: [LeafspanMindNodeImport.Failure] = [.unsupported, .malformed, .tooLarge, .tooDeep, .unsupportedAttachment]
        for failure in failures {
            XCTAssertFalse((failure.errorDescription ?? "").isEmpty)
        }
    }

    // MARK: - Classic MindNode Boundaries

    func testClassicVersionSupportAndRootTaskFormatting() throws {
        let unsupportedVersion = try writeClassicBundle(
            "V8.mindnode",
            version: 8,
            mindMaps: [["mainNode": ["title": ["text": "<p>Root</p>"]]]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: unsupportedVersion)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported for version 8, got \(error)")
            }
        }

        let rootTask = try writeClassicBundle(
            "RootTask.mindnode",
            version: 9,
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Ship v1.5</p>"],
                    "task": ["state": 1],
                    "note": ["text": "<p>Checklist</p>"],
                    "subnodes": [[
                        "title": ["text": "<p>Sub</p>"],
                        "task": ["state": 0]
                    ]]
                ]
            ]]
        )
        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: rootTask),
            "- [ ] Ship v1.5\n  > Checklist\n  - Sub\n"
        )

        let badTaskState = try writeClassicBundle(
            "BadTask.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Bad</p>"],
                    "task": ["state": 3]
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: badTaskState)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for invalid task state, got \(error)")
            }
        }
    }

    func testClassicMultipleMapsEmptyTitleFlatteningAndLimits() throws {
        let multi = try writeClassicBundle(
            "Multi.mindnode",
            mindMaps: [
                ["mainNode": ["title": ["text": "<p>Map One</p>"]]],
                ["mainNode": ["title": ["text": "<p>Map Two</p>"]]]
            ]
        )
        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: multi),
            "# Mind Maps\n- Map One\n- Map Two\n"
        )

        let flattenedEmptyParent = try writeClassicBundle(
            "FlattenEmpty.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>   </p>"],
                    "subnodes": [
                        ["title": ["text": "<p>Promoted Child</p>"]]
                    ]
                ]
            ]]
        )
        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: flattenedEmptyParent),
            "# Promoted Child\n"
        )

        let emptyWithNote = try writeClassicBundle(
            "EmptyWithNote.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>   </p>"],
                    "note": ["text": "<p>Orphan note</p>"]
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: emptyWithNote)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for empty title with note, got \(error)")
            }
        }

        let longTitle = try writeClassicBundle(
            "LongTitle.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>\(String(repeating: "a", count: 10_001))</p>"]
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: longTitle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for title > 10000 chars, got \(error)")
            }
        }
    }

    func testClassicDepthCap64AllowedAnd65Rejected() throws {
        func buildNode(depthRemaining: Int) -> [String: Any] {
            var node: [String: Any] = ["title": ["text": "<p>D\(depthRemaining)</p>"]]
            if depthRemaining > 0 {
                node["subnodes"] = [buildNode(depthRemaining: depthRemaining - 1)]
            }
            return node
        }

        let allowed = try writeClassicBundle(
            "ClassicDepth64.mindnode",
            mindMaps: [["mainNode": buildNode(depthRemaining: 63)]]
        )
        let markdown = try LeafspanMindNodeImport.markdown(from: allowed)
        XCTAssertTrue(markdown.hasPrefix("# D63\n"))
        XCTAssertTrue(markdown.contains("- D0\n"))

        let rejected = try writeClassicBundle(
            "ClassicDepth65.mindnode",
            mindMaps: [["mainNode": buildNode(depthRemaining: 64)]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: rejected)) { error in
            guard case LeafspanMindNodeImport.Failure.tooDeep = error else {
                return XCTFail("Expected tooDeep for 65 classic levels, got \(error)")
            }
        }
    }

    // MARK: - Next MindNode Boundaries

    func testNextMetadataMismatchTreeIDMismatchDuplicateNodeAndOrdering() throws {
        let treeID = Data(repeating: 0x01, count: 16)
        let otherTreeID = Data(repeating: 0x99, count: 16)
        let rootA = Data(repeating: 0x02, count: 16)
        let rootB = Data(repeating: 0x03, count: 16)
        let child1 = Data(repeating: 0x04, count: 16)
        let child2 = Data(repeating: 0x05, count: 16)

        let badVersion = try writeNextBundle(
            "NextBadVersion.mindnode",
            metadataObject: ["fileFormatVersion": 2, "minFileFormatVersionForReading": 1],
            treeID: treeID,
            records: [(id: rootA, order: 0, title: "Root", note: nil)],
            relations: [(nodeID: rootA, parentID: treeID)]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: badVersion)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported for format version 2, got \(error)")
            }
        }

        let treeMismatch = try writeNextBundle(
            "NextTreeMismatch.mindnode",
            treeID: treeID,
            contentTreeID: otherTreeID,
            records: [(id: rootA, order: 0, title: "Root", note: nil)],
            relations: [(nodeID: rootA, parentID: treeID)]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: treeMismatch)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for treeID mismatch, got \(error)")
            }
        }

        let duplicateNode = try writeNextBundle(
            "NextDupNode.mindnode",
            treeID: treeID,
            records: [
                (id: rootA, order: 0, title: "First", note: nil),
                (id: rootA, order: 1, title: "Duplicate", note: nil)
            ],
            relations: [(nodeID: rootA, parentID: treeID)]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: duplicateNode)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for duplicate nodeID, got \(error)")
            }
        }

        // Ordering: higher order comes after lower order; ties preserve original insertion order.
        let ordered = try writeNextBundle(
            "My-Project_Outline.mindnode",
            treeID: treeID,
            records: [
                (id: rootB, order: 2, title: "Second Root", note: nil),
                (id: rootA, order: 1, title: "First Root", note: "Line A\n\nLine B"),
                (id: child1, order: 5, title: "Tie First", note: nil),
                (id: child2, order: 5, title: "Tie Second", note: nil)
            ],
            relations: [
                (nodeID: rootB, parentID: treeID),
                (nodeID: rootA, parentID: treeID),
                (nodeID: child1, parentID: rootA),
                (nodeID: child2, parentID: rootA)
            ]
        )
        XCTAssertEqual(
            try LeafspanMindNodeImport.markdown(from: ordered),
            """
            # My Project Outline
            - First Root
              > Line A
              >
              > Line B
              - Tie First
              - Tie Second
            - Second Root

            """
        )
    }

    func testNextEmptyTitleNoteRejectedAndCycleRejected() throws {
        let treeID = Data(repeating: 0x01, count: 16)
        let rootID = Data(repeating: 0x02, count: 16)
        let nodeA = Data(repeating: 0x03, count: 16)
        let nodeB = Data(repeating: 0x04, count: 16)

        let emptyWithNote = try writeNextBundle(
            "NextEmptyNote.mindnode",
            treeID: treeID,
            records: [(id: rootID, order: 0, title: "   ", note: "Orphan")],
            relations: [(nodeID: rootID, parentID: treeID)]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: emptyWithNote)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for empty title with note, got \(error)")
            }
        }

        let cycle = try writeNextBundle(
            "NextCycle.mindnode",
            treeID: treeID,
            records: [
                (id: rootID, order: 0, title: "Root", note: nil),
                (id: nodeA, order: 0, title: "A", note: nil),
                (id: nodeB, order: 0, title: "B", note: nil)
            ],
            relations: [
                (nodeID: rootID, parentID: treeID),
                (nodeID: nodeA, parentID: nodeB),
                (nodeID: nodeB, parentID: nodeA)
            ]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: cycle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for disconnected cycle, got \(error)")
            }
        }
    }

    // MARK: - WireMessage Malformed Input Boundaries

    func testWireMessageRejectsMalformedKeysWireTypesAndTruncatedFields() {
        let cases: [Data] = [
            Data([0x07]),                                           // key < 8
            Data([0x0B]),                                           // unsupported wire type 3
            Data([0x0C]),                                           // unsupported wire type 4
            Data([0x08]),                                           // truncated varint value
            Data([0x08] + Array(repeating: 0x80, count: 9) + [0x02]), // varint overflow (shift 63, byte > 1)
            Data([0x09, 0x01, 0x02]),                               // truncated fixed64
            Data([0x0D, 0x01, 0x02]),                               // truncated fixed32
            Data([0x12, 0x05, 0x41, 0x42])                          // length-delimited exceeds remaining bytes
        ]
        for (index, payload) in cases.enumerated() {
            var budget = 100
            XCTAssertThrowsError(try LeafspanMindNodeImport.WireMessage(payload, budget: &budget), "Case \(index)") { error in
                guard case LeafspanMindNodeImport.Failure.malformed = error else {
                    return XCTFail("Case \(index): expected malformed, got \(error)")
                }
            }
        }
    }

    func testWireMessageBudgetExhaustionAndFixedWidthSkipping() throws {
        // Valid message containing fixed64 (tag 1, wire 1), fixed32 (tag 2, wire 5), and varint (tag 3, wire 0).
        var payload = Data([0x09]) + Data(repeating: 0x11, count: 8)
        payload.append(Data([0x15]) + Data(repeating: 0x22, count: 4))
        payload.append(encodeVarintField(tag: 3, 42))

        var budget = 3
        let message = try LeafspanMindNodeImport.WireMessage(payload, budget: &budget)
        XCTAssertEqual(message.number(3), 42)
        XCTAssertEqual(budget, 0)

        var tinyBudget = 2
        XCTAssertThrowsError(try LeafspanMindNodeImport.WireMessage(payload, budget: &tinyBudget)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge when wire budget is exhausted, got \(error)")
            }
        }
    }

    // MARK: - Expanded Classic Safety & Formatting Boundaries

    func testClassicRejectsXMLPlistWithDTDAndSymlinkContents() throws {
        let xmlBundle = tempDir.appendingPathComponent("XMLDTD.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: xmlBundle, withIntermediateDirectories: true)
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>version</key><integer>9</integer></dict></plist>
        """
        try Data(xml.utf8).write(to: xmlBundle.appendingPathComponent("contents.xml"))
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: xmlBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupported = error else {
                return XCTFail("Expected unsupported for XML plist with DTD, got \(error)")
            }
        }

        let target = tempDir.appendingPathComponent("target.xml")
        try makeClassicPlist(mindMaps: [["mainNode": ["title": ["text": "<p>Target</p>"]]]]).write(to: target)
        let symlinkBundle = tempDir.appendingPathComponent("SymlinkContents.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkBundle, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkBundle.appendingPathComponent("contents.xml"),
            withDestinationURL: target
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: symlinkBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for symlink contents.xml, got \(error)")
            }
        }
    }

    func testClassicCompletedTaskMalformedTaskTypesAndHTMLDecoding() throws {
        let completed = try writeClassicBundle(
            "CompletedAndHTML.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Plan &amp; Review &lt;1.5&gt;</p>"],
                    "task": ["state": 2],
                    "note": ["text": "<p>First line<br/>with &quot;quotes&quot; &amp; &apos;ticks&apos;&#39;!</p><p>Second&nbsp;para</p><p>   </p>"],
                    "subnodes": [[
                        "title": ["text": "<p>Done child</p>"],
                        "task": ["state": 2]
                    ]]
                ]
            ]]
        )
        let markdown = try LeafspanMindNodeImport.markdown(from: completed)
        XCTAssertEqual(
            markdown,
            "- [x] Plan & Review &lt;1.5&gt;\n  > First line with \"quotes\" & 'ticks''\\!\n  > Second para\n  >\n  - [x] Done child\n"
        )

        let badTaskType = try writeClassicBundle(
            "BadTaskType.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Bad</p>"],
                    "task": "invalid"
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: badTaskType)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for non-dictionary task, got \(error)")
            }
        }

        let badTaskStateType = try writeClassicBundle(
            "BadTaskStateType.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Bad</p>"],
                    "task": ["state": "1"]
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: badTaskStateType)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for non-int task state, got \(error)")
            }
        }
    }

    func testClassicNodeCountCap10001Rejected() throws {
        let children: [[String: Any]] = (0..<10_000).map { index in
            ["title": ["text": "<p>N\(index)</p>"]]
        }
        let oversized = try writeClassicBundle(
            "ClassicTooManyNodes.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Root</p>"],
                    "subnodes": children
                ]
            ]]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: oversized)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge for 10001 classic nodes, got \(error)")
            }
        }
    }

    // MARK: - Expanded Next Security & Limit Boundaries

    func testNextRejectsInvalidUTF8OversizedLabelMultipleNotesAndSymlinkEntry() throws {
        func makeID(_ byte: UInt8) -> Data { Data(repeating: byte, count: 16) }

        func writeRawNext(
            _ name: String,
            recordsData: Data,
            relations: [(nodeID: Data, parentID: Data)],
            treeID: Data = makeID(0x01)
        ) throws -> URL {
            let bundle = tempDir.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let metadata = try JSONSerialization.data(
                withJSONObject: ["fileFormatVersion": 1, "minFileFormatVersionForReading": 1]
            )
            try metadata.write(to: bundle.appendingPathComponent("Metadata.json"))
            var relationsData = Data()
            for rel in relations {
                var relation = encodeBytesField(tag: 1, rel.nodeID)
                relation.append(encodeBytesField(tag: 2, rel.parentID))
                relationsData.append(encodeBytesField(tag: 2, relation))
            }
            var tree = encodeBytesField(tag: 1, treeID)
            tree.append(relationsData)
            var document = recordsData
            document.append(encodeBytesField(tag: 3, tree))
            var snapshot = encodeBytesField(tag: 1, treeID)
            snapshot.append(encodeBytesField(tag: 2, encodeBytesField(tag: 1, document)))
            try encodeBytesField(tag: 1, snapshot).write(to: bundle.appendingPathComponent("Contents.data"))
            return bundle
        }

        let treeID = makeID(0x01)
        let rootID = makeID(0x02)

        // 1. Invalid UTF-8 byte sequence in title run
        let badRun = encodeBytesField(tag: 1, Data([0xFF, 0xFE]))
        let badTitle = encodeBytesField(tag: 1, encodeBytesField(tag: 4, badRun))
        var badRecord = encodeBytesField(tag: 1, rootID)
        badRecord.append(encodeBytesField(tag: 2, encodeBytesField(tag: 11, badTitle)))
        let invalidUTF8Bundle = try writeRawNext(
            "NextInvalidUTF8.mindnode",
            recordsData: encodeBytesField(tag: 2, badRecord),
            relations: [(nodeID: rootID, parentID: treeID)],
            treeID: treeID
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: invalidUTF8Bundle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for invalid UTF-8 title, got \(error)")
            }
        }

        // 2. Oversized label (> 10_000 chars)
        let longLabelBundle = try writeNextBundle(
            "NextLongLabel.mindnode",
            treeID: treeID,
            records: [(id: rootID, order: 0, title: String(repeating: "x", count: 10_001), note: nil)],
            relations: [(nodeID: rootID, parentID: treeID)]
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: longLabelBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge for label > 10000 chars, got \(error)")
            }
        }

        // 3. Multiple non-empty notes on a single Next node
        var multiNoteProps = encodeBytesField(tag: 11, encodeNextText("Root"))
        multiNoteProps.append(encodeBytesField(tag: 12, encodeNextNote("Note 1")))
        multiNoteProps.append(encodeBytesField(tag: 12, encodeNextNote("Note 2")))
        var multiNoteRecord = encodeBytesField(tag: 1, rootID)
        multiNoteRecord.append(encodeBytesField(tag: 2, multiNoteProps))
        let multiNoteBundle = try writeRawNext(
            "NextMultiNote.mindnode",
            recordsData: encodeBytesField(tag: 2, multiNoteRecord),
            relations: [(nodeID: rootID, parentID: treeID)],
            treeID: treeID
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: multiNoteBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for multiple notes on Next node, got \(error)")
            }
        }

        // 4. Empty records array
        let emptyRecordsBundle = try writeNextBundle(
            "NextEmptyRecords.mindnode",
            treeID: treeID,
            records: [],
            relations: []
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: emptyRecordsBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge for empty Next records, got \(error)")
            }
        }

        // 5. Symlinked Metadata.json
        let validNext = try writeNextBundle(
            "NextValidTarget.mindnode",
            treeID: treeID,
            records: [(id: rootID, order: 0, title: "Root", note: nil)],
            relations: [(nodeID: rootID, parentID: treeID)]
        )
        let symlinkNext = tempDir.appendingPathComponent("NextSymlinkMeta.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkNext, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: validNext.appendingPathComponent("Contents.data"),
            to: symlinkNext.appendingPathComponent("Contents.data")
        )
        try FileManager.default.createSymbolicLink(
            at: symlinkNext.appendingPathComponent("Metadata.json"),
            withDestinationURL: validNext.appendingPathComponent("Metadata.json")
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: symlinkNext)) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed for symlink Metadata.json, got \(error)")
            }
        }
    }

    func testNextDepthCap64AllowedAnd65Rejected() throws {
        func makeChain(count: Int) -> ([(id: Data, order: UInt64, title: String?, note: String?)], [(nodeID: Data, parentID: Data)], Data) {
            let treeID = Data(repeating: 0x10, count: 16)
            var records: [(id: Data, order: UInt64, title: String?, note: String?)] = []
            var relations: [(nodeID: Data, parentID: Data)] = []
            var parent = treeID
            for index in 0..<count {
                var id = Data(repeating: 0, count: 16)
                id[14] = UInt8((index >> 8) & 0xFF)
                id[15] = UInt8(index & 0xFF)
                records.append((id: id, order: 0, title: "N\(index)", note: nil))
                relations.append((nodeID: id, parentID: parent))
                parent = id
            }
            return (records, relations, treeID)
        }

        let chain64 = makeChain(count: 64)
        let allowed = try writeNextBundle(
            "NextDepth64.mindnode",
            treeID: chain64.2,
            records: chain64.0,
            relations: chain64.1
        )
        let markdown = try LeafspanMindNodeImport.markdown(from: allowed)
        XCTAssertTrue(markdown.hasPrefix("# N0\n"))
        XCTAssertTrue(markdown.contains("- N63\n"))

        let chain65 = makeChain(count: 65)
        let rejected = try writeNextBundle(
            "NextDepth65.mindnode",
            treeID: chain65.2,
            records: chain65.0,
            relations: chain65.1
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.markdown(from: rejected)) { error in
            guard case LeafspanMindNodeImport.Failure.tooDeep = error else {
                return XCTFail("Expected tooDeep for 65 Next levels, got \(error)")
            }
        }
    }

    // MARK: - Embedded Attachments (Classic PNG & Next PDF)

    func testImportDocumentExtractsClassicDirectoryPNGAndSkipsBuiltInStickers() throws {
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
        let stickerUUID = "11111111-2222-3333-4444-555555555555"
        let bundle = try writeClassicBundle(
            "ClassicWithImage.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Architecture</p>"],
                    "attachment": ["fileName": "diagram_01.png"],
                    "subnodes": [[
                        "title": ["text": "<p>Sticker Node</p>"],
                        "attachment": [
                            "type": 3,
                            "fileName": "\(stickerUUID).pdf",
                            "clipArtName": "star_badge.pdf"
                        ]
                    ]]
                ]
            ]]
        )
        let resources = bundle.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try png.write(to: resources.appendingPathComponent("diagram_01.png"))

        let imported = try LeafspanMindNodeImport.importDocument(from: bundle)
        XCTAssertEqual(imported.images.count, 1)
        XCTAssertTrue(imported.pdfs.isEmpty)
        let image = try XCTUnwrap(imported.images.first)
        XCTAssertEqual(image.stem, "mindnode-diagram_01")
        XCTAssertEqual(image.pngData, png)
        XCTAssertTrue(imported.markdown.contains("# Architecture\n![MindNode image](\(image.marker))\n- Sticker Node\n"))

        // Text-only markdown(from:) remains backward-compatible and omits markers.
        let outlineOnly = try LeafspanMindNodeImport.markdown(from: bundle)
        XCTAssertEqual(outlineOnly, "# Architecture\n- Sticker Node\n")
    }

    func testImportDocumentRejectsSymlinkResourcesAndInvalidPNG() throws {
        let outsideDir = tempDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        let validPNG = Data([137, 80, 78, 71, 13, 10, 26, 10])
        try validPNG.write(to: outsideDir.appendingPathComponent("pic.png"))

        let symlinkBundle = try writeClassicBundle(
            "ClassicSymlinkRes.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Root</p>"],
                    "attachment": ["fileName": "pic.png"]
                ]
            ]]
        )
        try FileManager.default.createSymbolicLink(
            at: symlinkBundle.appendingPathComponent("resources"),
            withDestinationURL: outsideDir
        )
        XCTAssertThrowsError(try LeafspanMindNodeImport.importDocument(from: symlinkBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupportedAttachment = error else {
                return XCTFail("Expected unsupportedAttachment for symlink resources, got \(error)")
            }
        }

        let badPNGBundle = try writeClassicBundle(
            "ClassicBadPNG.mindnode",
            mindMaps: [[
                "mainNode": [
                    "title": ["text": "<p>Root</p>"],
                    "attachment": ["fileName": "fake.png"]
                ]
            ]]
        )
        let resources = badPNGBundle.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data("not-a-png".utf8).write(to: resources.appendingPathComponent("fake.png"))
        XCTAssertThrowsError(try LeafspanMindNodeImport.importDocument(from: badPNGBundle)) { error in
            guard case LeafspanMindNodeImport.Failure.unsupportedAttachment = error else {
                return XCTFail("Expected unsupportedAttachment for non-PNG bytes, got \(error)")
            }
        }
    }

    func testImportDocumentExtractsNextPDFAttachment() throws {
        let treeID = Data(repeating: 0x20, count: 16)
        let rootID = Data(repeating: 0x21, count: 16)
        let attachmentID = Data(repeating: 0x22, count: 16)
        let pdfFileName = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE_image.pdf"
        let pdfBytes = Data("%PDF-1.4\n%%EOF\n".utf8)

        let payload = encodeBytesField(tag: 1, Data(pdfFileName.utf8))
        var attachment = encodeBytesField(tag: 1, attachmentID)
        attachment.append(encodeBytesField(tag: 2, payload))

        var properties = encodeVarintField(tag: 7, 0)
        properties.append(encodeBytesField(tag: 11, encodeNextText("Research Map")))
        properties.append(encodeBytesField(tag: 8, attachment))

        var record = encodeBytesField(tag: 1, rootID)
        record.append(encodeBytesField(tag: 2, properties))

        var relation = encodeBytesField(tag: 1, rootID)
        relation.append(encodeBytesField(tag: 2, treeID))

        var tree = encodeBytesField(tag: 1, treeID)
        tree.append(encodeBytesField(tag: 2, relation))

        var document = encodeBytesField(tag: 2, record)
        document.append(encodeBytesField(tag: 3, tree))

        let content = encodeBytesField(tag: 1, document)
        var snapshot = encodeBytesField(tag: 1, treeID)
        snapshot.append(encodeBytesField(tag: 2, content))
        let archive = encodeBytesField(tag: 1, snapshot)

        let bundle = tempDir.appendingPathComponent("NextWithPDF.mindnode", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let metadata = try JSONSerialization.data(
            withJSONObject: ["fileFormatVersion": 1, "minFileFormatVersionForReading": 1]
        )
        try metadata.write(to: bundle.appendingPathComponent("Metadata.json"))
        try archive.write(to: bundle.appendingPathComponent("Contents.data"))
        let assets = bundle.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try pdfBytes.write(to: assets.appendingPathComponent(pdfFileName))

        let imported = try LeafspanMindNodeImport.importDocument(from: bundle)
        XCTAssertTrue(imported.images.isEmpty)
        XCTAssertEqual(imported.pdfs.count, 1)
        let pdf = try XCTUnwrap(imported.pdfs.first)
        XCTAssertEqual(pdf.stem, "mindnode-AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")
        XCTAssertEqual(pdf.pdfData, pdfBytes)
        XCTAssertTrue(imported.markdown.contains("# Research Map\n[PDF attachment](\(pdf.marker))\n"))
    }
}
