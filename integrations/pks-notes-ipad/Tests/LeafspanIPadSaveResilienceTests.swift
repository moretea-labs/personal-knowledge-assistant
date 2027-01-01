import Foundation
import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

final class LeafspanIPadSaveResilienceTests: XCTestCase {
    @MainActor
    func testBackgroundTaskTokenEndsExactlyOnceOnExpirationAndManualEnd() {
        var endedIDs: [UIBackgroundTaskIdentifier] = []
        var expirationFired = false
        var storedExpiration: (@Sendable () -> Void)?

        let provider = IPadBackgroundTaskGuard.Provider(
            begin: { _, handler in
                storedExpiration = handler
                return UIBackgroundTaskIdentifier(rawValue: 42)
            },
            end: { id in
                endedIDs.append(id)
            }
        )

        let token = IPadBackgroundTaskGuard.begin(
            named: "test.save",
            provider: provider,
            onExpire: { expirationFired = true }
        )

        storedExpiration?()
        token.end()
        token.end()

        XCTAssertTrue(expirationFired)
        XCTAssertEqual(endedIDs, [UIBackgroundTaskIdentifier(rawValue: 42)])
    }

    func testTransientErrorClassificationDistinguishesRetryableAndPermanentErrors() {
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))))
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(NSError(domain: NSPOSIXErrorDomain, code: Int(EAGAIN))))
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT))))
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(CocoaError(.fileLocking)))
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(CocoaError(.xpcConnectionInterrupted)))
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(URLError(.timedOut)))

        let wrapped = NSError(
            domain: "TestDomain",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))]
        )
        XCTAssertTrue(IPadTransientSaveRetryPolicy.isTransient(wrapped))

        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(CancellationError()))
        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(LeafspanPathSecurityError.symlinkDetected("/tmp/link.pdf")))
        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(LeafspanFrontmatterTagError.evictedPlaceholder))
        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(CocoaError(.fileWriteNoPermission)))
        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertFalse(IPadTransientSaveRetryPolicy.isTransient(CocoaError(.ubiquitousFileNotUploadedDueToQuota)))
    }

    func testRetryPolicyDelayProgressionAndCap() {
        let policy = IPadTransientSaveRetryPolicy(
            maxAttempts: 4,
            baseDelayNanoseconds: 150_000_000,
            maxDelayNanoseconds: 1_000_000_000
        )
        XCTAssertEqual(policy.delayNanoseconds(forFailedAttempt: 1), 150_000_000)
        XCTAssertEqual(policy.delayNanoseconds(forFailedAttempt: 2), 450_000_000)
        XCTAssertEqual(policy.delayNanoseconds(forFailedAttempt: 3), 1_000_000_000)
    }

    func testRetryPolicyRecoversAfterTransientFailures() async throws {
        let policy = IPadTransientSaveRetryPolicy(
            maxAttempts: 3,
            baseDelayNanoseconds: 100,
            maxDelayNanoseconds: 500
        )
        var attempts = 0
        var recordedDelays: [UInt64] = []

        let value = try await policy.execute(
            sleep: { delay in recordedDelays.append(delay) }
        ) {
            attempts += 1
            if attempts < 3 {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))
            }
            return "saved"
        }

        XCTAssertEqual(value, "saved")
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(recordedDelays, [100, 300])
    }

    func testRetryPolicyFailsFastOnPermanentError() async {
        let policy = IPadTransientSaveRetryPolicy(
            maxAttempts: 3,
            baseDelayNanoseconds: 100,
            maxDelayNanoseconds: 500
        )
        var attempts = 0

        do {
            _ = try await policy.execute(sleep: { _ in }) {
                attempts += 1
                throw CocoaError(.fileWriteNoPermission)
            }
            XCTFail("Expected permanent error to be thrown")
        } catch {
            XCTAssertEqual(attempts, 1)
        }
    }

    func testRetryPolicyStopsWhenShouldContinueBecomesFalse() async {
        let policy = IPadTransientSaveRetryPolicy(
            maxAttempts: 3,
            baseDelayNanoseconds: 100,
            maxDelayNanoseconds: 500
        )
        var attempts = 0
        var allowed = true

        do {
            _ = try await policy.execute(
                shouldContinue: { allowed },
                sleep: { _ in }
            ) {
                attempts += 1
                allowed = false
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EAGAIN))
            }
            XCTFail("Expected cancellation when shouldContinue turns false")
        } catch is CancellationError {
            XCTAssertEqual(attempts, 1)
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testPDFWriteCoordinatorRejectsSymlinkTarget() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-resilience-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let target = tempDir.appendingPathComponent("real.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: target)
        let symlink = tempDir.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)

        do {
            try await IPadPDFWriteCoordinator.shared.writeDataThrowing(Data("%PDF-1.4\nupdated".utf8), to: symlink)
            XCTFail("Expected symlinkDetected error")
        } catch let error as LeafspanPathSecurityError {
            guard case .symlinkDetected(let path) = error else {
                return XCTFail("Expected symlinkDetected error, got \(error)")
            }
            XCTAssertEqual(path, symlink.standardizedFileURL.path)
        }
    }

    func testRecoveryCopyHelperHandlesCollisionsAndPreservesContent() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-recovery-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("Draft.md")
        let first = try IPadSaveRecoveryHelper.saveMarkdownCopy(text: "First snapshot", for: source)
        let second = try IPadSaveRecoveryHelper.saveMarkdownCopy(text: "Second snapshot", for: source)

        XCTAssertEqual(first.lastPathComponent, "Draft (Recovery Copy).md")
        XCTAssertEqual(second.lastPathComponent, "Draft (Recovery Copy 2).md")
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "First snapshot")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "Second snapshot")
    }

    func testMarkdownRecoveryCopyPreservesEncodingAndLineEndings() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-recovery-encoding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("Legacy.md")
        let copyURL = try IPadSaveRecoveryHelper.saveMarkdownCopy(
            text: "Line 1\nLine 2\n",
            for: source,
            encoding: .utf16LittleEndian,
            lineEnding: .crlf
        )

        let rawData = try Data(contentsOf: copyURL)
        let decoded = try LeafspanTextEncodingPolicy.decode(rawData).get()
        XCTAssertEqual(decoded.encoding, LeafspanTextEncodingKind.utf16LittleEndian)
        XCTAssertEqual(decoded.originalLineEnding, LeafspanLineEnding.crlf)
        XCTAssertEqual(decoded.textNormalizedLF, "Line 1\nLine 2\n")
    }

    func testPDFRecoveryCopyWritesUniqueFileWithoutOverwritingOriginal() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("Paper.pdf")
        let originalData = Data("%PDF-1.4\noriginal".utf8)
        try originalData.write(to: source)

        let updatedData = Data("%PDF-1.4\nannotated".utf8)
        let copyURL = try IPadSaveRecoveryHelper.savePDFCopy(data: updatedData, for: source)

        XCTAssertEqual(copyURL.lastPathComponent, "Paper (Recovery Copy).pdf")
        XCTAssertEqual(try Data(contentsOf: source), originalData)
        XCTAssertEqual(try Data(contentsOf: copyURL), updatedData)
    }

    func testInkPackageRecoveryCopyClonesPackageAndPersistsDescriptor() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ink-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let markerFile = source.appendingPathComponent("asset.txt")
        try Data("ink-asset".utf8).write(to: markerFile)

        let descriptor = LeafspanInkDocumentDescriptor(
            customPaperTemplateName: "Recovered Template",
            pages: [],
            layers: []
        )
        let copyURL = try await IPadSaveRecoveryHelper.saveInkPackageCopy(
            from: source,
            descriptor: descriptor
        )

        XCTAssertEqual(copyURL.lastPathComponent, "Sketch (Recovery Copy).leafnote")
        XCTAssertEqual(try String(contentsOf: copyURL.appendingPathComponent("asset.txt"), encoding: .utf8), "ink-asset")
        let reloaded = try await LeafspanInkPackageStore(rootURL: copyURL).loadDocument()
        XCTAssertEqual(reloaded?.customPaperTemplateName, "Recovered Template")
    }

    func testInkPackageRecoveryCopyPersistsUnsavedLayerPayloadsAndActiveOverridesCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ink-payloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let coord = LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 794, height: 1123))
        let page1 = LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "page-1"), coordinateSpace: coord)
        let page2 = LeafspanInkPageDescriptor(id: LeafspanInkPageID(rawValue: "page-2"), coordinateSpace: coord)
        let layer1 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: page1.id)
        let layer2 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-2"), pageID: page2.id)
        let descriptor = LeafspanInkDocumentDescriptor(pages: [page1, page2], layers: [layer1, layer2])

        let source = tempDir.appendingPathComponent("LiveInk.leafnote", isDirectory: true)
        let sourceStore = LeafspanInkPackageStore(rootURL: source)
        try await sourceStore.createDocument(descriptor)
        try await sourceStore.savePayload(Data("old-disk-p2".utf8), for: layer2)

        let cached: [LeafspanInkLayerID: Data] = [
            layer1.id: Data("cached-p1".utf8),
            layer2.id: Data("stale-cache-p2".utf8)
        ]
        let collected = IPadSaveRecoveryHelper.collectInkLayerPayloads(
            descriptor: descriptor,
            cachedPayloads: cached,
            activeLayer: layer2,
            activePayload: Data("live-unsaved-p2".utf8)
        )
        XCTAssertEqual(collected.map(\.layer.id), [layer1.id, layer2.id])

        let copyURL = try await IPadSaveRecoveryHelper.saveInkPackageCopy(
            from: source,
            descriptor: descriptor,
            layerPayloads: collected
        )

        let copyStore = LeafspanInkPackageStore(rootURL: copyURL)
        let recoveredP1 = try await copyStore.loadPayload(for: layer1)
        let recoveredP2 = try await copyStore.loadPayload(for: layer2)
        XCTAssertEqual(recoveredP1, Data("cached-p1".utf8))
        XCTAssertEqual(recoveredP2, Data("live-unsaved-p2".utf8))
        let originalP2 = try await sourceStore.loadPayload(for: layer2)
        XCTAssertEqual(originalP2, Data("old-disk-p2".utf8))
    }

    func testInkPackageRecoveryCopyCleansUpPartialDirectoryOnWriteFailure() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ink-cleanup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let source = tempDir.appendingPathComponent("Broken.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("marker".utf8).write(to: source.appendingPathComponent("marker.txt"))

        let invalidDescriptor = LeafspanInkDocumentDescriptor(
            schemaVersion: 999,
            pages: [],
            layers: []
        )

        do {
            _ = try await IPadSaveRecoveryHelper.saveInkPackageCopy(
                from: source,
                descriptor: invalidDescriptor
            )
            XCTFail("Expected unsupportedSchema error")
        } catch {
            let contents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            XCTAssertEqual(contents, ["Broken.leafnote"])
        }
    }

    @MainActor
    func testMarkdownAndPDFRecoveryCopyRespectIsStillCurrentGuard() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-recovery-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mdSource = tempDir.appendingPathComponent("Note.md")
        var mdMessages: [String] = []
        let mdCurrentExp = expectation(description: "markdown current callback")
        IPadSaveRecoveryHelper.performMarkdownRecoveryCopy(
            text: "# Unsaved",
            targetURL: mdSource,
            encoding: .utf8,
            lineEnding: .lf,
            isStillCurrent: { true },
            onSuccess: { msg in
                mdMessages.append(msg)
                mdCurrentExp.fulfill()
            },
            onError: { err in XCTFail("Unexpected error: \(err)") }
        )
        await fulfillment(of: [mdCurrentExp], timeout: 5.0)
        XCTAssertEqual(mdMessages.count, 1)
        XCTAssertTrue(mdMessages[0].contains("Note (Recovery Copy).md"))

        var staleCalled = false
        IPadSaveRecoveryHelper.performMarkdownRecoveryCopy(
            text: "# Stale",
            targetURL: mdSource,
            encoding: .utf8,
            lineEnding: .lf,
            isStillCurrent: { false },
            onSuccess: { _ in staleCalled = true },
            onError: { _ in staleCalled = true }
        )
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(staleCalled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Note (Recovery Copy 2).md").path))

        let pdfDoc = PDFDocument()
        pdfDoc.insert(PDFPage(), at: 0)
        let pdfSource = tempDir.appendingPathComponent("Paper.pdf")
        var pdfMessages: [String] = []
        let pdfExp = expectation(description: "pdf current callback")
        IPadSaveRecoveryHelper.performPDFRecoveryCopy(
            document: pdfDoc,
            targetURL: pdfSource,
            isStillCurrent: { true },
            onSuccess: { msg in
                pdfMessages.append(msg)
                pdfExp.fulfill()
            },
            onError: { err in XCTFail("Unexpected PDF error: \(err)") }
        )
        await fulfillment(of: [pdfExp], timeout: 5.0)
        XCTAssertEqual(pdfMessages.count, 1)
        XCTAssertTrue(pdfMessages[0].contains("Paper (Recovery Copy).pdf"))

        var pdfStaleCalled = false
        IPadSaveRecoveryHelper.performPDFRecoveryCopy(
            document: pdfDoc,
            targetURL: pdfSource,
            isStillCurrent: { false },
            onSuccess: { _ in pdfStaleCalled = true },
            onError: { _ in pdfStaleCalled = true }
        )
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(pdfStaleCalled)
    }
}
