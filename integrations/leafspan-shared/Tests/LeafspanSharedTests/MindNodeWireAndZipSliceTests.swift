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
