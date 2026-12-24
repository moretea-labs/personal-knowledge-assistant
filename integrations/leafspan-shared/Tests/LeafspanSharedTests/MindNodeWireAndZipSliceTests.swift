import Foundation
import XCTest
@testable import LeafspanShared

final class MindNodeWireAndZipSliceTests: XCTestCase {
    func testWireMessageParsesNonZeroStartIndexDataSlice() throws {
        // Prefix bytes force a non-zero startIndex on the slice.
        let payload: [UInt8] = [
            0x08, 0x2A,                                     // field 1, varint = 42
            0x12, 0x05, 0x68, 0x65, 0x6C, 0x6C, 0x6F,       // field 2, bytes = "hello"
            0x1D, 0x01, 0x02, 0x03, 0x04,                   // field 3, fixed32 (skipped)
            0x21, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08 // field 4, fixed64 (skipped)
        ]
        let padded = Data([0xDE, 0xAD, 0xBE, 0xEF] + payload + [0xCA, 0xFE])
        let slice = padded[4..<(4 + payload.count)]
        XCTAssertNotEqual(slice.startIndex, 0)

        var budget = 10
        let message = try LeafspanMindNodeImport.WireMessage(slice, budget: &budget)
        XCTAssertEqual(message.number(1), 42)
        XCTAssertEqual(message.data(2), Data("hello".utf8))
        XCTAssertEqual(budget, 6)
    }

    func testWireMessageRejectsZeroAndIntMinBudgetWithoutTrap() {
        let payload = Data([0x08, 0x01])

        var zeroBudget = 0
        XCTAssertThrowsError(try LeafspanMindNodeImport.WireMessage(payload, budget: &zeroBudget)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge, got \(error)")
            }
        }
        XCTAssertEqual(zeroBudget, 0)

        var minBudget = Int.min
        XCTAssertThrowsError(try LeafspanMindNodeImport.WireMessage(payload, budget: &minBudget)) { error in
            guard case LeafspanMindNodeImport.Failure.tooLarge = error else {
                return XCTFail("Expected tooLarge, got \(error)")
            }
        }
        XCTAssertEqual(minBudget, Int.min)
    }

    func testWireMessageEmptySliceAndRepeatedFieldOrder() throws {
        let padded = Data([0xFF, 0xEE])
        let emptySlice = padded[1..<1]
        XCTAssertNotEqual(emptySlice.startIndex, 0)

        var emptyBudget = 5
        let emptyMessage = try LeafspanMindNodeImport.WireMessage(emptySlice, budget: &emptyBudget)
        XCTAssertNil(emptyMessage.number(1))
        XCTAssertNil(emptyMessage.data(1))
        XCTAssertEqual(emptyMessage.allData(1), [])
        XCTAssertEqual(emptyBudget, 5)

        let repeatedPayload: [UInt8] = [
            0x12, 0x01, 0x41, // field 2, "A"
            0x12, 0x00,       // field 2, empty
            0x12, 0x02, 0x42, 0x43 // field 2, "BC"
        ]
        var budget = 3
        let message = try LeafspanMindNodeImport.WireMessage(Data(repeatedPayload), budget: &budget)
        XCTAssertEqual(message.data(2), Data("A".utf8))
        XCTAssertEqual(
            message.allData(2),
            [Data("A".utf8), Data(), Data("BC".utf8)]
        )
        XCTAssertEqual(budget, 0)
    }

    func testWireMessageVarintBoundsAndOverflow() throws {
        // Maximum UInt64 varint: 9 bytes of 0xFF followed by 0x01.
        let maxVarint: [UInt8] = [0x08] + Array(repeating: 0xFF, count: 9) + [0x01]
        var budget = 1
        let message = try LeafspanMindNodeImport.WireMessage(Data(maxVarint), budget: &budget)
        XCTAssertEqual(message.number(1), UInt64.max)
        XCTAssertEqual(budget, 0)

        // Shift 63 with byte = 0x02 overflows UInt64.
        let overflowVarint: [UInt8] = [0x08] + Array(repeating: 0xFF, count: 9) + [0x02]
        assertMalformed(Data(overflowVarint), "Expected malformed for overflowing 64-bit varint")

        // 10th byte with continuation bit set exceeds 64-bit varint.
        let overlongVarint: [UInt8] = [0x08] + Array(repeating: 0x80, count: 10) + [0x01]
        assertMalformed(Data(overlongVarint), "Expected malformed for overlong 11-byte varint")

        // Truncated varint value with continuation bit set.
        assertMalformed(Data([0x08, 0x80]), "Expected malformed for truncated varint")
    }

    func testWireMessageRejectsInvalidKeysUnknownWireTypesAndTruncation() {
        // Tag 0 (key < 8)
        assertMalformed(Data([0x00, 0x01]), "Expected malformed for tag 0")
        assertMalformed(Data([0x07, 0x01]), "Expected malformed for key 7")

        // Key > UInt32.max (0x1_0000_0000 encoded as varint)
        assertMalformed(
            Data([0x80, 0x80, 0x80, 0x80, 0x10]),
            "Expected malformed for key exceeding UInt32.max"
        )

        // Unknown / deprecated wire types: 3, 4, 6, 7 (all with tag 1)
        for wireType in [3, 4, 6, 7] {
            let key = UInt8((1 << 3) | wireType)
            assertMalformed(Data([key, 0x00]), "Expected malformed for wire type \(wireType)")
        }

        // Truncated fixed32 (wire type 5)
        assertMalformed(Data([0x0D, 0x01, 0x02, 0x03]), "Expected malformed for truncated fixed32")
        // Truncated fixed64 (wire type 1)
        assertMalformed(Data([0x09, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07]), "Expected malformed for truncated fixed64")
        // Truncated length-delimited payload (wire type 2)
        assertMalformed(Data([0x12, 0x04, 0x41, 0x42]), "Expected malformed for truncated bytes field")
    }

    func testBoundedZipArchiveReadsStoredEntryFromNonZeroStartIndexSlice() throws {
        let entryName = "content.json"
        let entryBody = Data(#"{"ok":true}"#.utf8)
        let archive = makeStoredZip(entries: [(entryName, entryBody)])

        let padded = Data([0xAA, 0xBB, 0xCC]) + archive + Data([0xDD])
        let slice = padded[3..<(3 + archive.count)]
        XCTAssertNotEqual(slice.startIndex, 0)

        let extracted = try LeafspanBoundedZipArchive.readEntry(entryName, from: slice)
        XCTAssertEqual(extracted, entryBody)
    }

    func testBoundedZipArchiveMissingEntryAndCorruptCRCDoNotTrapOnSlice() {
        let archive = makeStoredZip(entries: [("content.json", Data(#"{"ok":true}"#.utf8))])
        let padded = Data([0x11, 0x22]) + archive + Data([0x33])
        let slice = padded[2..<(2 + archive.count)]
        XCTAssertNotEqual(slice.startIndex, 0)

        XCTAssertThrowsError(try LeafspanBoundedZipArchive.readEntry("missing.json", from: slice))

        // Flip a byte inside the stored entry payload while keeping the slice non-zero-based.
        var corrupted = padded
        corrupted[2 + 30 + "content.json".utf8.count] ^= 0xFF
        let corruptSlice = corrupted[2..<(2 + archive.count)]
        XCTAssertThrowsError(try LeafspanBoundedZipArchive.readEntry("content.json", from: corruptSlice))
    }

    private func assertMalformed(
        _ data: Data,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var budget = 16
        XCTAssertThrowsError(
            try LeafspanMindNodeImport.WireMessage(data, budget: &budget),
            message,
            file: file,
            line: line
        ) { error in
            guard case LeafspanMindNodeImport.Failure.malformed = error else {
                return XCTFail("Expected malformed, got \(error)", file: file, line: line)
            }
        }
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
}
