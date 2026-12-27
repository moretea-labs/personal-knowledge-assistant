import Foundation
import LeafspanShared
import XCTest

final class InkPackageStoreBoundaryTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ink-boundary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makePage(_ rawID: String) -> LeafspanInkPageDescriptor {
        LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: rawID),
            coordinateSpace: LeafspanInkCoordinateSpace(
                canvasSize: LeafspanInkCanvasSize(width: 800, height: 1000)
            )
        )
    }

    private func makeLayer(_ rawID: String, pageID: String) -> LeafspanInkLayerDescriptor {
        LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: rawID),
            pageID: LeafspanInkPageID(rawValue: pageID)
        )
    }

    private func assertFailure(
        _ expected: LeafspanInkPackageStore.Failure,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected failure \(expected)", file: file, line: line)
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected \(expected), got \(error)", file: file, line: line)
        }
    }

    func testEmptyPackageLoadIntegrityAndDeleteNoOp() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Empty.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let layer = makeLayer("layer-missing", pageID: "page-1")

        let loadedDoc = try await store.loadDocument()
        XCTAssertNil(loadedDoc)
        let loadedPayload = try await store.loadPayload(for: layer)
        XCTAssertNil(loadedPayload)
        let loadedPreview = try await store.loadPreview(pageID: layer.pageID, format: .png)
        XCTAssertNil(loadedPreview)

        try await store.deletePayload(for: layer)

        let report = try await store.verifyPackageIntegrity()
        XCTAssertFalse(report.manifestPresent)
        XCTAssertTrue(report.missingLayerIDs.isEmpty)
        XCTAssertTrue(report.evictedLayerIDs.isEmpty)
        XCTAssertFalse(report.hasUnresolvedConflicts)
        XCTAssertFalse(report.isComplete)
    }

    func testVerifyPackageIntegrityTracksMissingAndCompleteStates() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Integrity.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let page = makePage("page-1")
        let layerA = makeLayer("layer-a", pageID: "page-1")
        let layerB = makeLayer("layer-b", pageID: "page-1")
        let doc = LeafspanInkDocumentDescriptor(pages: [page], layers: [layerA, layerB])

        try await store.saveDocument(doc)
        let initialReport = try await store.verifyPackageIntegrity()
        XCTAssertTrue(initialReport.manifestPresent)
        XCTAssertEqual(initialReport.missingLayerIDs, [layerA.id, layerB.id])
        XCTAssertTrue(initialReport.evictedLayerIDs.isEmpty)
        XCTAssertFalse(initialReport.hasUnresolvedConflicts)
        XCTAssertFalse(initialReport.isComplete)

        try await store.savePayload(Data([0xAA]), for: layerA)
        let partialReport = try await store.verifyPackageIntegrity()
        XCTAssertEqual(partialReport.missingLayerIDs, [layerB.id])
        XCTAssertFalse(partialReport.isComplete)

        try await store.savePayload(Data([0xBB]), for: layerB)
        let completeReport = try await store.verifyPackageIntegrity()
        XCTAssertTrue(completeReport.manifestPresent)
        XCTAssertTrue(completeReport.missingLayerIDs.isEmpty)
        XCTAssertTrue(completeReport.evictedLayerIDs.isEmpty)
        XCTAssertFalse(completeReport.hasUnresolvedConflicts)
        XCTAssertTrue(completeReport.isComplete)

        try await store.deletePayload(for: layerA)
        let afterDeleteReport = try await store.verifyPackageIntegrity()
        XCTAssertEqual(afterDeleteReport.missingLayerIDs, [layerA.id])
        XCTAssertFalse(afterDeleteReport.isComplete)
    }

    func testSaveAndLoadRejectUnsupportedSchemaVersion() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("FutureSchema.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let page = makePage("page-1")
        let futureDoc = LeafspanInkDocumentDescriptor(
            schemaVersion: LeafspanInkDocumentDescriptor.currentSchemaVersion + 1,
            pages: [page],
            layers: []
        )

        await assertFailure(.unsupportedSchema) {
            try await store.saveDocument(futureDoc)
        }

        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(futureDoc)
        try encoded.write(to: packageURL.appendingPathComponent("manifest.json"))

        await assertFailure(.unsupportedSchema) {
            _ = try await store.loadDocument()
        }
    }

    func testValidationRejectsDuplicateAndOrphanIdentifiers() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Invalid.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let pageA = makePage("page-a")
        let pageADup = makePage("page-a")
        let layer1 = makeLayer("layer-1", pageID: "page-a")
        let layer1Dup = makeLayer("layer-1", pageID: "page-a")
        let orphanLayer = makeLayer("layer-orphan", pageID: "page-missing")

        let dupPages = LeafspanInkDocumentDescriptor(pages: [pageA, pageADup], layers: [])
        await assertFailure(.invalidPackage) {
            try await store.saveDocument(dupPages)
        }

        let dupLayers = LeafspanInkDocumentDescriptor(pages: [pageA], layers: [layer1, layer1Dup])
        await assertFailure(.invalidPackage) {
            try await store.saveDocument(dupLayers)
        }

        let orphanDoc = LeafspanInkDocumentDescriptor(pages: [pageA], layers: [orphanLayer])
        await assertFailure(.invalidPackage) {
            try await store.saveDocument(orphanDoc)
        }

        // Direct corrupt manifest on disk must also fail validation on loadDocument.
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(orphanDoc)
        try encoded.write(to: packageURL.appendingPathComponent("manifest.json"))
        await assertFailure(.invalidPackage) {
            _ = try await store.loadDocument()
        }
    }

    func testIdentifierEmptyAndUTF8ByteLengthBoundaries() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Lengths.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)

        let emptyPage = makePage("")
        await assertFailure(.invalidIdentifier) {
            try await store.saveDocument(LeafspanInkDocumentDescriptor(pages: [emptyPage], layers: []))
        }

        let emptyLayer = makeLayer("", pageID: "page-ok")
        await assertFailure(.invalidIdentifier) {
            try await store.savePayload(Data([0x01]), for: emptyLayer)
        }

        // Exact 180-byte UTF-8 ASCII boundary passes.
        let ascii180 = String(repeating: "a", count: 180)
        let ascii181 = String(repeating: "a", count: 181)
        let page180 = makePage(ascii180)
        let layer180 = makeLayer(ascii180, pageID: ascii180)
        let doc180 = LeafspanInkDocumentDescriptor(pages: [page180], layers: [layer180])
        try await store.saveDocument(doc180)
        try await store.savePayload(Data([0x10]), for: layer180)
        let loaded180 = try await store.loadPayload(for: layer180)
        XCTAssertEqual(loaded180, Data([0x10]))

        await assertFailure(.invalidIdentifier) {
            try await store.savePayload(Data([0x11]), for: makeLayer(ascii181, pageID: ascii180))
        }

        // Multi-byte UTF-8: 60 CJK chars = 180 bytes (accepted); 61 chars = 183 bytes (rejected).
        let cjk180 = String(repeating: "笔", count: 60)
        let cjk183 = String(repeating: "笔", count: 61)
        XCTAssertEqual(cjk180.utf8.count, 180)
        XCTAssertEqual(cjk183.utf8.count, 183)

        let cjkLayer = makeLayer(cjk180, pageID: cjk180)
        try await store.savePayload(Data([0x20]), for: cjkLayer)
        let loadedCJK = try await store.loadPayload(for: cjkLayer)
        XCTAssertEqual(loadedCJK, Data([0x20]))

        await assertFailure(.invalidIdentifier) {
            try await store.savePreview(Data([0x21]), pageID: LeafspanInkPageID(rawValue: cjk183), format: .png)
        }
    }

    func testSpecialCharacterAndTraversalIdentifiersStayContained() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Encoded.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let trickyPageID = "../../etc/passwd+a=b/测试"
        let trickyLayerID = "../layer/with+chars==?#"
        let page = makePage(trickyPageID)
        let layer = makeLayer(trickyLayerID, pageID: trickyPageID)
        let doc = LeafspanInkDocumentDescriptor(pages: [page], layers: [layer])

        try await store.saveDocument(doc)
        try await store.savePayload(Data("safe-payload".utf8), for: layer)
        try await store.savePreview(Data("safe-preview".utf8), pageID: page.id, format: .png)

        let loadedPayload = try await store.loadPayload(for: layer)
        XCTAssertEqual(loadedPayload, Data("safe-payload".utf8))
        let loadedPreview = try await store.loadPreview(pageID: page.id, format: .png)
        XCTAssertEqual(loadedPreview, Data("safe-preview".utf8))

        let layerFiles = try FileManager.default.contentsOfDirectory(
            atPath: packageURL.appendingPathComponent("layers", isDirectory: true).path
        )
        XCTAssertEqual(layerFiles.count, 1)
        XCTAssertTrue(layerFiles[0].hasSuffix(".ink"))
        XCTAssertFalse(layerFiles[0].contains("/"))
        XCTAssertFalse(layerFiles[0].contains("+"))
        XCTAssertFalse(layerFiles[0].contains("="))

        let report = try await store.verifyPackageIntegrity()
        XCTAssertTrue(report.isComplete)
    }

    func testRootSlashPackageRejectedAndFailureDescriptionsNonEmpty() async {
        let rootStore = LeafspanInkPackageStore(rootURL: URL(fileURLWithPath: "/"))
        await assertFailure(.invalidPackage) {
            _ = try await rootStore.loadDocument()
        }

        let cases: [LeafspanInkPackageStore.Failure] = [
            .invalidPackage,
            .unsupportedSchema,
            .invalidIdentifier,
            .cloudPlaceholderEvicted
        ]
        for failure in cases {
            XCTAssertFalse((failure.errorDescription ?? "").isEmpty, "Missing errorDescription for \(failure)")
        }
    }

    func testSavePayloadAndPreviewRejectEvictedCloudPlaceholder() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Evicted.leafnote", isDirectory: true)
        let layersDir = packageURL.appendingPathComponent("layers", isDirectory: true)
        let previewsDir = packageURL.appendingPathComponent("previews", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: previewsDir, withIntermediateDirectories: true)

        let page = makePage("page-evicted")
        let layer = makeLayer("layer-evicted", pageID: "page-evicted")
        let layerBase = Data(layer.id.rawValue.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let pageBase = Data(page.id.rawValue.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")

        let layerPlaceholder = layersDir.appendingPathComponent(".\(layerBase).ink.icloud")
        let previewPlaceholder = previewsDir.appendingPathComponent(".\(pageBase).png.icloud")
        try Data().write(to: layerPlaceholder)
        try Data().write(to: previewPlaceholder)

        let store = LeafspanInkPackageStore(rootURL: packageURL)
        await assertFailure(.cloudPlaceholderEvicted) {
            try await store.savePayload(Data([0x01]), for: layer)
        }
        await assertFailure(.cloudPlaceholderEvicted) {
            try await store.savePreview(Data([0x02]), pageID: page.id, format: .png)
        }

        // Neither payload nor preview file should have been created over the evicted placeholder.
        XCTAssertFalse(FileManager.default.fileExists(atPath: layersDir.appendingPathComponent("\(layerBase).ink").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewsDir.appendingPathComponent("\(pageBase).png").path))
    }

    func testSymlinkPackageRootManifestAndPayloadRejected() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let realDir = tempRoot.appendingPathComponent("real.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        let symlinkRoot = tempRoot.appendingPathComponent("link.leafnote", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: realDir)

        let page = makePage("page-1")
        let layer = makeLayer("layer-1", pageID: "page-1")
        let doc = LeafspanInkDocumentDescriptor(pages: [page], layers: [layer])

        let symlinkStore = LeafspanInkPackageStore(rootURL: symlinkRoot)
        do {
            try await symlinkStore.saveDocument(doc)
            XCTFail("Expected symlinked package root to be rejected")
        } catch let error as LeafspanPathSecurityError {
            if case .symlinkDetected = error {
                // expected
            } else {
                XCTFail("Expected symlinkDetected, got \(error)")
            }
        }

        // Symlinked manifest.json and dangling payload symlink inside a valid package root must be rejected.
        let packageURL = tempRoot.appendingPathComponent("Valid.leafnote", isDirectory: true)
        let layersDir = packageURL.appendingPathComponent("layers", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        let externalFile = tempRoot.appendingPathComponent("external.json")
        try Data("{}".utf8).write(to: externalFile)
        try FileManager.default.createSymbolicLink(
            at: packageURL.appendingPathComponent("manifest.json"),
            withDestinationURL: externalFile
        )

        let layerBase = Data(layer.id.rawValue.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let danglingTarget = tempRoot.appendingPathComponent("does-not-exist.ink")
        try FileManager.default.createSymbolicLink(
            at: layersDir.appendingPathComponent("\(layerBase).ink"),
            withDestinationURL: danglingTarget
        )

        let store = LeafspanInkPackageStore(rootURL: packageURL)
        do {
            _ = try await store.loadDocument()
            XCTFail("Expected symlinked manifest.json to be rejected")
        } catch is LeafspanPathSecurityError {}

        do {
            try await store.savePayload(Data([0xAA]), for: layer)
            XCTFail("Expected dangling payload symlink to be rejected")
        } catch is LeafspanPathSecurityError {}

        do {
            try await store.deletePayload(for: layer)
            XCTFail("Expected deletePayload on dangling symlink to be rejected")
        } catch is LeafspanPathSecurityError {}
    }

    func testCreateDocumentSeedsLayerPayloadsForImmediateIntegrity() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageURL = tempRoot.appendingPathComponent("Created.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: packageURL)
        let page = makePage("page-1")
        let layer = makeLayer("layer-1", pageID: "page-1")
        let doc = LeafspanInkDocumentDescriptor(pages: [page], layers: [layer])

        try await store.createDocument(doc)
        let report = try await store.verifyPackageIntegrity()
        XCTAssertTrue(report.manifestPresent)
        XCTAssertTrue(report.missingLayerIDs.isEmpty)
        XCTAssertTrue(report.evictedLayerIDs.isEmpty)
        XCTAssertFalse(report.hasUnresolvedConflicts)
        XCTAssertTrue(report.isComplete)
        let payload = try await store.loadPayload(for: layer)
        XCTAssertEqual(payload, Data())
    }

    func testCoordinatedCreateDirectorySupportsForcedCoordinationAndNestedParents() throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let nested = tempRoot
            .appendingPathComponent("cloud-drive", isDirectory: true)
            .appendingPathComponent("notes.leafnote", isDirectory: true)
            .appendingPathComponent("layers", isDirectory: true)
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: nested,
            withIntermediateDirectories: true,
            forceCoordination: true
        )
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)

        // Idempotent when directory already exists
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: nested,
            withIntermediateDirectories: true,
            forceCoordination: true
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }
}
