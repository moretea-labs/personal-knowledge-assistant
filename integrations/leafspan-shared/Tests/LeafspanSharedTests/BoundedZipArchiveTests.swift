import Foundation
import XCTest
import zlib
@testable import LeafspanShared

final class BoundedZipArchiveTests: XCTestCase {
    private struct TestEntrySpec {
        let name: String
        let payload: Data
        var method: UInt16 = 0
        var flags: UInt16 = 0
        var centralFlagsOverride: UInt16?
        var centralExtra: Data = Data()
        var localExtra: Data = Data()
        var localNameOverride: String?
        var localCRCOverride: UInt32?
        var localCompressedSizeOverride: UInt32?
        var localInflatedSizeOverride: UInt32?
        var centralCRCOverride: UInt32?
        var centralInflatedSizeOverride: UInt32?
        var compressedPayloadOverride: Data?
    }

    private func appendU16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private func appendU32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private func computeCRC32(_ data: Data) -> UInt32 {
        let result = data.withUnsafeBytes { buffer -> uLong in
            guard let base = buffer.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            return crc32(0, base, uInt(buffer.count))
        }
        return UInt32(truncatingIfNeeded: result)
    }

    private func rawDeflate(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        ) == Z_OK else {
            throw NSError(domain: "BoundedZipArchiveTests", code: 1)
        }
        defer { deflateEnd(&stream) }

        var output = Data(count: max(64, data.count + 64))
        let produced: Int = data.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { out in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(out.count)
                let status = deflate(&stream, Z_FINISH)
                return status == Z_STREAM_END ? Int(stream.total_out) : -1
            }
        }
        XCTAssertGreaterThan(produced, 0)
        output.count = produced
        return output
    }

    private func buildZip(entries: [TestEntrySpec], comment: Data = Data()) throws -> Data {
        var archive = Data()
        var centralDir = Data()

        for spec in entries {
            let localOffset = UInt32(archive.count)
            let nameData = Data(spec.name.utf8)
            let localNameData = Data((spec.localNameOverride ?? spec.name).utf8)
            let compressed: Data
            if let override = spec.compressedPayloadOverride {
                compressed = override
            } else if spec.method == 8 {
                compressed = try rawDeflate(spec.payload)
            } else {
                compressed = spec.payload
            }

            let crc = computeCRC32(spec.payload)
            let localCRC = spec.localCRCOverride ?? crc
            let localCompressed = spec.localCompressedSizeOverride ?? UInt32(compressed.count)
            let localInflated = spec.localInflatedSizeOverride ?? UInt32(spec.payload.count)
            let centralCRC = spec.centralCRCOverride ?? crc
            let centralInflated = spec.centralInflatedSizeOverride ?? UInt32(spec.payload.count)
            let centralFlags = spec.centralFlagsOverride ?? spec.flags

            // Local file header
            appendU32(0x04034b50, to: &archive)
            appendU16(20, to: &archive)
            appendU16(spec.flags, to: &archive)
            appendU16(spec.method, to: &archive)
            appendU16(0, to: &archive)
            appendU16(0, to: &archive)
            appendU32(localCRC, to: &archive)
            appendU32(localCompressed, to: &archive)
            appendU32(localInflated, to: &archive)
            appendU16(UInt16(localNameData.count), to: &archive)
            appendU16(UInt16(spec.localExtra.count), to: &archive)
            archive.append(localNameData)
            archive.append(spec.localExtra)
            archive.append(compressed)

            // Central directory header
            appendU32(0x02014b50, to: &centralDir)
            appendU16(20, to: &centralDir)
            appendU16(20, to: &centralDir)
            appendU16(centralFlags, to: &centralDir)
            appendU16(spec.method, to: &centralDir)
            appendU16(0, to: &centralDir)
            appendU16(0, to: &centralDir)
            appendU32(centralCRC, to: &centralDir)
            appendU32(UInt32(compressed.count), to: &centralDir)
            appendU32(centralInflated, to: &centralDir)
            appendU16(UInt16(nameData.count), to: &centralDir)
            appendU16(UInt16(spec.centralExtra.count), to: &centralDir)
            appendU16(0, to: &centralDir)
            appendU16(0, to: &centralDir)
            appendU16(0, to: &centralDir)
            appendU32(0, to: &centralDir)
            appendU32(localOffset, to: &centralDir)
            centralDir.append(nameData)
            centralDir.append(spec.centralExtra)
        }

        let centralOffset = UInt32(archive.count)
        archive.append(centralDir)

        // End of central directory record
        appendU32(0x06054b50, to: &archive)
        appendU16(0, to: &archive)
        appendU16(0, to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU16(UInt16(entries.count), to: &archive)
        appendU32(UInt32(centralDir.count), to: &archive)
        appendU32(centralOffset, to: &archive)
        appendU16(UInt16(comment.count), to: &archive)
        archive.append(comment)

        return archive
    }

    private func assertThrowsFailure(
        _ expected: LeafspanBoundedZipArchive.Failure,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () throws -> Data
    ) {
        do {
            _ = try block()
            XCTFail("Expected Failure.\(expected) to be thrown", file: file, line: line)
        } catch let failure as LeafspanBoundedZipArchive.Failure {
            XCTAssertEqual(String(describing: failure), String(describing: expected), file: file, line: line)
        } catch {
            XCTFail("Expected Failure.\(expected), got \(error)", file: file, line: line)
        }
    }

    func testReadStoredEntryAndEmptyStoredEntry() throws {
        let zip = try buildZip(entries: [
            TestEntrySpec(name: "notes/hello.md", payload: Data("# Hello Leafspan\n".utf8), method: 0),
            TestEntrySpec(name: "notes/empty.md", payload: Data(), method: 0),
        ])

        XCTAssertEqual(
            try LeafspanBoundedZipArchive.readEntry("notes/hello.md", from: zip),
            Data("# Hello Leafspan\n".utf8)
        )
        XCTAssertEqual(
            try LeafspanBoundedZipArchive.readEntry("notes/empty.md", from: zip),
            Data()
        )
    }

    func testReadDeflatedEntryWithEOCDComment() throws {
        let text = String(repeating: "Leafspan bounded zip archive test payload.\n", count: 40)
        let payload = Data(text.utf8)
        let zip = try buildZip(
            entries: [
                TestEntrySpec(name: "content.xml", payload: payload, method: 8, flags: 0x0800),
            ],
            comment: Data("archive-comment".utf8)
        )

        XCTAssertEqual(try LeafspanBoundedZipArchive.readEntry("content.xml", from: zip), payload)
    }

    func testReadEntryWithDataDescriptorBit3ZeroLocalSizes() throws {
        let payload = Data("streamed with data descriptor".utf8)
        let zip = try buildZip(entries: [
            TestEntrySpec(
                name: "stream.txt",
                payload: payload,
                method: 8,
                flags: 0x0008,
                localCRCOverride: 0,
                localCompressedSizeOverride: 0,
                localInflatedSizeOverride: 0
            ),
        ])

        XCTAssertEqual(try LeafspanBoundedZipArchive.readEntry("stream.txt", from: zip), payload)
    }

    func testRejectsNotFoundDuplicateAndUnsupportedMethodOrFlags() throws {
        let baseZip = try buildZip(entries: [
            TestEntrySpec(name: "a.txt", payload: Data("a".utf8)),
        ])
        assertThrowsFailure(.notFound) {
            try LeafspanBoundedZipArchive.readEntry("missing.txt", from: baseZip)
        }

        let dupZip = try buildZip(entries: [
            TestEntrySpec(name: "dup.txt", payload: Data("1".utf8)),
            TestEntrySpec(name: "dup.txt", payload: Data("2".utf8)),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("dup.txt", from: dupZip)
        }

        let badMethodZip = try buildZip(entries: [
            TestEntrySpec(name: "bzip.txt", payload: Data("x".utf8), method: 12),
        ])
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("bzip.txt", from: badMethodZip)
        }

        let storedWithDeflateFlagZip = try buildZip(entries: [
            TestEntrySpec(name: "badflag.txt", payload: Data("x".utf8), method: 0, flags: 0x0002),
        ])
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("badflag.txt", from: storedWithDeflateFlagZip)
        }

        let encryptedFlagZip = try buildZip(entries: [
            TestEntrySpec(name: "enc.txt", payload: Data("x".utf8), method: 0, flags: 0x0001),
        ])
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("enc.txt", from: encryptedFlagZip)
        }
    }

    func testRejectsCRCMismatchAndHeaderMismatches() throws {
        let payload = Data("verify-me".utf8)
        let crc = computeCRC32(payload)

        let badCRCZip = try buildZip(entries: [
            TestEntrySpec(
                name: "crc.txt",
                payload: payload,
                localCRCOverride: crc ^ 0xFF,
                centralCRCOverride: crc ^ 0xFF
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("crc.txt", from: badCRCZip)
        }

        let badLocalNameZip = try buildZip(entries: [
            TestEntrySpec(name: "central.txt", payload: payload, localNameOverride: "local.txt"),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("central.txt", from: badLocalNameZip)
        }

        let badLocalFlagsZip = try buildZip(entries: [
            TestEntrySpec(name: "flags.txt", payload: payload, flags: 0x0800, centralFlagsOverride: 0),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("flags.txt", from: badLocalFlagsZip)
        }

        let badBit3SizeZip = try buildZip(entries: [
            TestEntrySpec(
                name: "bit3.txt",
                payload: payload,
                flags: 0x0008,
                localCRCOverride: 0,
                localCompressedSizeOverride: 0,
                localInflatedSizeOverride: 999
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("bit3.txt", from: badBit3SizeZip)
        }
    }

    func testRejectsZip64AndMalformedExtraFields() throws {
        // Extra field header: id=0x0001 (ZIP64), length=0
        let zip64Extra = Data([0x01, 0x00, 0x00, 0x00])
        let centralZip64 = try buildZip(entries: [
            TestEntrySpec(name: "z64.txt", payload: Data("ok".utf8), centralExtra: zip64Extra),
        ])
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("z64.txt", from: centralZip64)
        }

        let localZip64 = try buildZip(entries: [
            TestEntrySpec(name: "z64local.txt", payload: Data("ok".utf8), localExtra: zip64Extra),
        ])
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("z64local.txt", from: localZip64)
        }

        // Extra field claiming length=10 with 0 trailing bytes
        let truncatedExtra = Data([0x55, 0x54, 0x0A, 0x00])
        let malformedExtraZip = try buildZip(entries: [
            TestEntrySpec(name: "badextra.txt", payload: Data("ok".utf8), centralExtra: truncatedExtra),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("badextra.txt", from: malformedExtraZip)
        }
    }

    func testRejectsOversizedInflatedSizeAndDeflateTrailingGarbage() throws {
        let tooBig = UInt32(12 * 1024 * 1024 + 1)
        let tooLargeZip = try buildZip(entries: [
            TestEntrySpec(
                name: "huge.txt",
                payload: Data("tiny".utf8),
                method: 8,
                localInflatedSizeOverride: tooBig,
                centralInflatedSizeOverride: tooBig
            ),
        ])
        assertThrowsFailure(.tooLarge) {
            try LeafspanBoundedZipArchive.readEntry("huge.txt", from: tooLargeZip)
        }

        let payload = Data("deflated-payload".utf8)
        var pollutedDeflate = try rawDeflate(payload)
        pollutedDeflate.append(0xAA)
        let trailingGarbageZip = try buildZip(entries: [
            TestEntrySpec(
                name: "garbage.txt",
                payload: payload,
                method: 8,
                compressedPayloadOverride: pollutedDeflate
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("garbage.txt", from: trailingGarbageZip)
        }
    }

    func testRejectsShortArchive() {
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("any.txt", from: Data([0x50, 0x4B, 0x05, 0x06]))
        }
    }

    func testRejectsStoredSizeMismatchAndEmptyDeflate() throws {
        let storedMismatch = try buildZip(entries: [
            TestEntrySpec(
                name: "mismatch.txt",
                payload: Data("hello".utf8),
                method: 0,
                localInflatedSizeOverride: 6,
                centralInflatedSizeOverride: 6
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("mismatch.txt", from: storedMismatch)
        }

        let emptyDeflate = try buildZip(entries: [
            TestEntrySpec(
                name: "empty.deflate",
                payload: Data(),
                method: 8,
                compressedPayloadOverride: Data([0x03, 0x00])
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("empty.deflate", from: emptyDeflate)
        }
    }

    func testRejectsLocalMethodMismatchShortExtraAndNonBit3LocalSizeMismatch() throws {
        let payload = Data("payload".utf8)
        let crc = computeCRC32(payload)

        var badLocalMethod = try buildZip(entries: [
            TestEntrySpec(name: "method.txt", payload: payload, method: 0),
        ])
        // Local header compression method field is at offset 8 (UInt16).
        badLocalMethod[8] = 8
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("method.txt", from: badLocalMethod)
        }

        let shortExtraZip = try buildZip(entries: [
            TestEntrySpec(name: "shortextra.txt", payload: payload, centralExtra: Data([0x55, 0x54])),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("shortextra.txt", from: shortExtraZip)
        }

        let badLocalCRC = try buildZip(entries: [
            TestEntrySpec(
                name: "localcrc.txt",
                payload: payload,
                localCRCOverride: crc ^ 0x01,
                centralCRCOverride: crc
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("localcrc.txt", from: badLocalCRC)
        }

        let badLocalSize = try buildZip(entries: [
            TestEntrySpec(
                name: "localsize.txt",
                payload: payload,
                localInflatedSizeOverride: UInt32(payload.count + 1)
            ),
        ])
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("localsize.txt", from: badLocalSize)
        }
    }

    func testRejectsMultiDiskTrailingGarbageAndBadSignatures() throws {
        let payload = Data("sig".utf8)
        let validZip = try buildZip(entries: [
            TestEntrySpec(name: "sig.txt", payload: payload),
        ])
        // EOCD is the last 22 bytes (comment is empty).
        let eocdOffset = validZip.count - 22

        var multiDisk = validZip
        multiDisk[eocdOffset + 4] = 1
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("sig.txt", from: multiDisk)
        }

        var trailingGarbage = validZip
        trailingGarbage.append(0x00)
        assertThrowsFailure(.unsupported) {
            try LeafspanBoundedZipArchive.readEntry("sig.txt", from: trailingGarbage)
        }

        var badLocalSig = validZip
        badLocalSig[0] = 0x00
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("sig.txt", from: badLocalSig)
        }

        var badCentralSig = validZip
        let centralOffset = Int(validZip[eocdOffset + 16])
            | (Int(validZip[eocdOffset + 17]) << 8)
            | (Int(validZip[eocdOffset + 18]) << 16)
            | (Int(validZip[eocdOffset + 19]) << 24)
        badCentralSig[centralOffset] = 0x00
        assertThrowsFailure(.malformed) {
            try LeafspanBoundedZipArchive.readEntry("sig.txt", from: badCentralSig)
        }
    }
}
