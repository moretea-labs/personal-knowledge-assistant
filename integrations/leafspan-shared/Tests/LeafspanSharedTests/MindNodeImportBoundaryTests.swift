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

        let failures: [LeafspanMindNodeImport.Failure] = [.unsupported, .malformed, .tooLarge, .tooDeep]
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
}
