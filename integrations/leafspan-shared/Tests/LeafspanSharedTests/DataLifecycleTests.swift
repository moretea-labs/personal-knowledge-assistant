import XCTest
@testable import LeafspanShared

final class DataLifecycleTests: XCTestCase {
    func testPruneStaleStudyNoteKeysOnlyRemovesDeletedDocsInsideActiveWorkspace() {
        let suite = "Leafspan-Lifecycle-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let base = FileManager.default.temporaryDirectory
        let workspace = base.appendingPathComponent("LeafspanVault", isDirectory: true)
        let alivePDF = workspace.appendingPathComponent("Alive.pdf").path
        let deletedPDF = workspace.appendingPathComponent("Deleted.pdf").path
        let otherVaultPDF = base.appendingPathComponent("OtherVault").appendingPathComponent("External.pdf").path

        defaults.set("AliveNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + alivePDF)
        defaults.set("DeletedNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + deletedPDF)
        defaults.set("OtherNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + otherVaultPDF)

        let removed = LeafspanWorkspacePreferenceCleanup.pruneStaleStudyNoteKeys(
            in: defaults,
            workspaceRoot: workspace,
            validDocumentPaths: [alivePDF]
        )
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + alivePDF), "AliveNote.md")
        XCTAssertNil(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + deletedPDF))
        XCTAssertEqual(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + otherVaultPDF), "OtherNote.md")
    }

    func testAttachmentAuditorDetectsOrphanedAttachmentsWithoutDeletingOriginals() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachAudit-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("sub", isDirectory: true)
        let attachDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: attachDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let usedRel = attachDir.appendingPathComponent("used.png")
        let usedWiki = attachDir.appendingPathComponent("wiki.jpg")
        let orphan = attachDir.appendingPathComponent("orphan.png")
        try Data([1, 2, 3]).write(to: usedRel)
        try Data([4, 5, 6, 7]).write(to: usedWiki)
        try Data([8, 9, 10, 11, 12]).write(to: orphan)

        try "# Note\n![Used](../attachments/used.png)\n![[wiki.jpg]]".write(
            to: sub.appendingPathComponent("Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedNotes, 1)
        XCTAssertEqual(report.scannedAttachments, 3)
        XCTAssertEqual(report.orphanedAttachments.count, 1)
        XCTAssertEqual(report.orphanedAttachments.first?.url.lastPathComponent, "orphan.png")
        XCTAssertEqual(report.reclaimableBytes, 5)
        XCTAssertTrue(fm.fileExists(atPath: orphan.path))
    }

    func testSafeFileWriterPreservesExternalEditAndSavesConflictCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWrite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Note.md")
        let initialOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Initial",
            to: noteURL,
            expectedModifiedAt: nil
        )
        guard case .written(let initialMod) = initialOutcome else {
            return XCTFail("Expected initial write")
        }

        try "# External Edit".write(to: noteURL, atomically: true, encoding: .utf8)
        let newerDate = (initialMod ?? Date()).addingTimeInterval(10)
        try fm.setAttributes([.modificationDate: newerDate], ofItemAtPath: noteURL.path)

        let conflictOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Local Draft",
            to: noteURL,
            expectedModifiedAt: initialMod
        )
        guard case .conflictSaved(let conflictURL, _) = conflictOutcome else {
            return XCTFail("Expected conflict copy when disk mtime advanced")
        }
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# External Edit")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "# Local Draft")
    }

    func testMarkdownFileIODetectsExternalChangeAndSavesConflictCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-MDConflict-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Doc.md")
        try "# V1".write(to: noteURL, atomically: true, encoding: .utf8)
        var state = try LeafspanMarkdownFileIO.load(from: noteURL)
        let originalMod = try XCTUnwrap(state.diskModifiedAt)

        try "# V2 External".write(to: noteURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: originalMod.addingTimeInterval(15)], ofItemAtPath: noteURL.path)

        state.updateDraft("# V2 Local")
        let saved = try LeafspanMarkdownFileIO.save(state)
        let conflict = try XCTUnwrap(saved.lastConflictCopyURL)
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# V2 External")
        XCTAssertEqual(try String(contentsOf: conflict, encoding: .utf8), "# V2 Local")
    }

    func testAdvanceDiskModifiedAtPreservesDirtyDraftWhileUpdatingTimestamp() {
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newerDate = Date(timeIntervalSince1970: 1_700_000_020)
        let url = URL(fileURLWithPath: "/tmp/Note.md")
        var state = LeafspanMarkdownDocumentState(fileURL: url, draft: "Initial", diskModifiedAt: initialDate)
        state.updateDraft("Edited")
        XCTAssertTrue(state.isDirty)

        state.advanceDiskModifiedAt(newerDate)
        XCTAssertEqual(state.diskModifiedAt, newerDate)
        XCTAssertTrue(state.isDirty)

        state.advanceDiskModifiedAt(nil)
        XCTAssertEqual(state.diskModifiedAt, newerDate)
    }


    func testSafeFileWriterPreservesExistingFileOnPermissionDeniedFault() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWriteFault-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? fm.removeItem(at: root)
        }

        let noteURL = root.appendingPathComponent("Protected.md")
        try "# Original Safe Body".write(to: noteURL, atomically: true, encoding: .utf8)
        var state = try LeafspanMarkdownFileIO.load(from: noteURL)

        // Lock parent directory read-only (0o555) to simulate EACCES / unwritable volume during atomic write.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)

        state.updateDraft("# Attempted Edit Under Fault")
        XCTAssertThrowsError(try LeafspanMarkdownFileIO.save(state))
        XCTAssertTrue(state.isDirty, "In-memory dirty state must remain intact after a failed save")
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# Original Safe Body")

        // Ensure no stray temp files were left behind in the directory.
        let entries = try fm.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(entries, ["Protected.md"])
    }

    func testMarkdownFileIOPreservesUTF16AndUTF8BOMAndCRLFAndRejectsBinary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-MDFileIOEncoding-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let cases: [(name: String, encoding: LeafspanTextEncodingKind, ending: LeafspanLineEnding)] = [
            ("utf16le.md", .utf16LittleEndian, .crlf),
            ("utf16be.md", .utf16BigEndian, .lf),
            ("utf8bom.md", .utf8BOM, .crlf)
        ]

        for testCase in cases {
            let noteURL = root.appendingPathComponent(testCase.name)
            let initial = "---\ntags: [alpha]\n---\n\n# 标题\nLine 1"
            let initialData = LeafspanTextEncodingPolicy.encode(
                initial,
                preservingLineEnding: testCase.ending,
                encoding: testCase.encoding
            )
            try initialData.write(to: noteURL, options: .atomic)

            var state = try LeafspanMarkdownFileIO.load(from: noteURL)
            XCTAssertEqual(state.draft, initial, "Loaded draft should strip BOM and normalize LF for \(testCase.name)")
            XCTAssertEqual(state.textEncoding, testCase.encoding)
            XCTAssertEqual(state.lineEnding, testCase.ending)

            state.updateDraft(initial + "\nLine 2")
            let saved = try LeafspanMarkdownFileIO.save(state)
            XCTAssertNil(saved.lastConflictCopyURL)

            let diskData = try Data(contentsOf: noteURL)
            let redecoded = try LeafspanTextEncodingPolicy.decode(diskData).get()
            XCTAssertEqual(redecoded.encoding, testCase.encoding)
            XCTAssertEqual(redecoded.originalLineEnding, testCase.ending)
            XCTAssertEqual(redecoded.textNormalizedLF, initial + "\nLine 2")
        }

        // Binary payload with NUL bytes (non-UTF-16) must fail closed.
        let binaryURL = root.appendingPathComponent("binary.md")
        try Data([0x23, 0x20, 0x00, 0x41, 0x42]).write(to: binaryURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanMarkdownFileIO.load(from: binaryURL))
    }

    func testSafeFileWriterAvoidsFalseConflictOnUTF16AndBOMStampDriftAndDetectsRealConflict() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWriteEncodingConflict-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let leURL = root.appendingPathComponent("NoteLE.md")
        let body = "# Note\nSecond line"
        try LeafspanTextEncodingPolicy.encode(body, preservingLineEnding: .crlf, encoding: .utf16LittleEndian)
            .write(to: leURL, options: .atomic)
        let originalMod = try XCTUnwrap((try fm.attributesOfItem(atPath: leURL.path)[.modificationDate]) as? Date)
        let driftedMod = originalMod.addingTimeInterval(30)
        try fm.setAttributes([.modificationDate: driftedMod], ofItemAtPath: leURL.path)

        // Identical logical text with drifted mtime must not create a false conflict copy.
        let sameOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            body,
            to: leURL,
            expectedModifiedAt: originalMod,
            encoding: .utf16LittleEndian,
            lineEnding: .crlf
        )
        guard case .written = sameOutcome else {
            return XCTFail("Expected .written without false conflict copy on UTF-16LE CRLF mtime drift")
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["NoteLE.md"])

        // Real external modification in UTF-16LE must still be preserved and save a UTF-16LE conflict copy.
        let externalBody = "# Note\nExternal line"
        try LeafspanTextEncodingPolicy.encode(externalBody, preservingLineEnding: .crlf, encoding: .utf16LittleEndian)
            .write(to: leURL, options: .atomic)
        let externalMod = driftedMod.addingTimeInterval(30)
        try fm.setAttributes([.modificationDate: externalMod], ofItemAtPath: leURL.path)

        let conflictOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Note\nLocal line",
            to: leURL,
            expectedModifiedAt: driftedMod,
            encoding: .utf16LittleEndian,
            lineEnding: .crlf
        )
        guard case .conflictSaved(let conflictURL, _) = conflictOutcome else {
            return XCTFail("Expected .conflictSaved when UTF-16LE file was externally modified")
        }
        let diskDecoded = try LeafspanTextEncodingPolicy.decode(try Data(contentsOf: leURL)).get()
        XCTAssertEqual(diskDecoded.textNormalizedLF, externalBody)
        let conflictDecoded = try LeafspanTextEncodingPolicy.decode(try Data(contentsOf: conflictURL)).get()
        XCTAssertEqual(conflictDecoded.encoding, .utf16LittleEndian)
        XCTAssertEqual(conflictDecoded.originalLineEnding, .crlf)
        XCTAssertEqual(conflictDecoded.textNormalizedLF, "# Note\nLocal line")
    }

    func testWorkspaceInteractionInspectorStateMachineScopesToFocusedPane() {
        var state = LeafspanWorkspaceInteractionState(
            layout: .split,
            navigation: .hidden,
            focusedPane: .primary,
            inspector: .none,
            primaryDocumentID: "doc-a.md",
            companionDocumentID: "doc-b.pdf"
        )

        state.toggleInspector(.outline)
        XCTAssertTrue(state.isInspectorPresented(.outline, for: "doc-a.md"))
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-b.pdf"))
        XCTAssertFalse(state.isInspectorPresented(.relationships, for: "doc-a.md"))

        state.focusedPane = .companion
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-a.md"))
        XCTAssertTrue(state.isInspectorPresented(.outline, for: "doc-b.pdf"))

        state.toggleInspector(.outline)
        XCTAssertEqual(state.inspector, .none)
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-b.pdf"))
    }

    func testProAccessFeatureGatingAndBadgeVisibility() {
        XCTAssertEqual(LeafspanProAccess.productID, "com.moretea.pks.notes.pro")
        XCTAssertEqual(Set(LeafspanProAccess.benefits.map(\.feature)), Set(LeafspanProFeature.allCases))
        XCTAssertEqual(LeafspanProAccess.trustHighlights.count, 3)
        XCTAssertGreaterThanOrEqual(LeafspanProAccess.tierComparisonRows.count, 6)
        XCTAssertTrue(LeafspanProAccess.tierComparisonRows.contains { $0.includedInFree })
        XCTAssertTrue(LeafspanProAccess.tierComparisonRows.contains { !$0.includedInFree })
        XCTAssertTrue(LeafspanProAccess.benefits.contains { $0.badge(chinese: true) != nil })

        for feature in LeafspanProFeature.allCases {
            XCTAssertFalse(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: false))
            XCTAssertTrue(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: true, isLocalQA: false))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: true, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: true))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: true))
        }
    }

    @MainActor
    func testProPurchaseStatusMessagesHaveBilingualParity() {
        XCTAssertEqual(LeafspanProPurchaseStatusMessage.allCases.count, 16)
        for status in LeafspanProPurchaseStatusMessage.allCases {
            let en = status.localized(chinese: false)
            let zh = status.localized(chinese: true)
            let ja = status.localized(language: .japanese)
            XCTAssertEqual(en, status.rawValue)
            XCTAssertFalse(en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(ja.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertNotEqual(en, zh)
            XCTAssertNotEqual(en, ja)
        }

        let purchases = LeafspanProPurchases(isLocalQA: true)
        XCTAssertNil(purchases.statusMessage)
        XCTAssertNil(purchases.message)
        XCTAssertNil(purchases.localizedMessage(chinese: false))
        XCTAssertNil(purchases.localizedMessage(chinese: true))
    }

    @MainActor
    func testProPurchasesRetriesProductLoadOnSubsequentStartAndCoalescesConcurrentLoads() async {
        enum MockError: Error { case offline }

        final class Harness: @unchecked Sendable {
            var observeCalls = 0
            var entitlementCalls = 0
            var fetchCalls = 0
            var shouldThrowOnFetch = true
            var suspendFetch = false
            var entitlement = false
        }

        let harness = Harness()
        let backend = LeafspanProPurchases.StoreBackend(
            observeUpdates: { _, _ in
                harness.observeCalls += 1
                return Task {}
            },
            fetchProduct: {
                harness.fetchCalls += 1
                if harness.suspendFetch {
                    try? await Task.sleep(for: .milliseconds(30))
                }
                if harness.shouldThrowOnFetch {
                    throw MockError.offline
                }
                return nil
            },
            checkEntitlement: {
                harness.entitlementCalls += 1
                return harness.entitlement
            },
            purchaseProduct: { _ in .userCancelled },
            syncAppStore: {}
        )

        let purchases = LeafspanProPurchases(isLocalQA: false, backend: backend)
        await purchases.start()
        XCTAssertEqual(harness.observeCalls, 1)
        XCTAssertEqual(harness.entitlementCalls, 1)
        XCTAssertEqual(harness.fetchCalls, 1)
        XCTAssertFalse(purchases.unlocked)
        XCTAssertEqual(purchases.statusMessage, .productLoadFailed)

        // Subsequent start() (e.g. Paywall open later) must NOT duplicate observer,
        // and must retry product fetch when still locked and product == nil.
        harness.shouldThrowOnFetch = false
        await purchases.start()
        XCTAssertEqual(harness.observeCalls, 1)
        XCTAssertEqual(harness.entitlementCalls, 2)
        XCTAssertEqual(harness.fetchCalls, 2)
        XCTAssertEqual(purchases.statusMessage, .productUnavailable)

        // Concurrent loadProduct() calls coalesce onto one in-flight fetch.
        harness.suspendFetch = true
        async let firstLoad: Void = purchases.loadProduct()
        async let secondLoad: Void = purchases.loadProduct()
        _ = await (firstLoad, secondLoad)
        XCTAssertEqual(harness.fetchCalls, 3)
    }

    @MainActor
    func testProPurchasesSkipsProductLoadWhenUnlockedOfflineAndClearsStaleStatusTransitions() async {
        enum MockError: Error { case offline }

        final class Harness: @unchecked Sendable {
            var fetchCalls = 0
            var entitlement = true
            var onVerified: (@MainActor @Sendable () async -> Void)?
            var onUnverified: (@MainActor @Sendable () -> Void)?
        }

        let harness = Harness()
        let backend = LeafspanProPurchases.StoreBackend(
            observeUpdates: { onVerified, onUnverified in
                harness.onVerified = onVerified
                harness.onUnverified = onUnverified
                return Task {}
            },
            fetchProduct: {
                harness.fetchCalls += 1
                throw MockError.offline
            },
            checkEntitlement: { harness.entitlement },
            purchaseProduct: { _ in .userCancelled },
            syncAppStore: {}
        )

        let purchases = LeafspanProPurchases(isLocalQA: false, backend: backend)
        await purchases.start()
        XCTAssertTrue(purchases.unlocked)
        XCTAssertEqual(harness.fetchCalls, 0)
        XCTAssertNil(purchases.statusMessage)

        // Direct loadProduct() failure while unlocked must not surface an error banner.
        await purchases.loadProduct()
        XCTAssertEqual(harness.fetchCalls, 1)
        XCTAssertNil(purchases.statusMessage)

        // Unverified Transaction.updates while already unlocked must not clobber status.
        harness.onUnverified?()
        XCTAssertNil(purchases.statusMessage)

        // Restore sets .purchaseRestored; subsequent verified refund clears stale unlock message.
        await purchases.restore()
        XCTAssertTrue(purchases.unlocked)
        XCTAssertEqual(purchases.statusMessage, .purchaseRestored)

        harness.entitlement = false
        await harness.onVerified?()
        XCTAssertFalse(purchases.unlocked)
        XCTAssertNil(purchases.statusMessage)

        // Unverified Transaction.updates while locked surfaces .transactionUnverified,
        // and later verified unlock clears that stale error.
        harness.onUnverified?()
        XCTAssertEqual(purchases.statusMessage, .transactionUnverified)

        harness.entitlement = true
        await harness.onVerified?()
        XCTAssertTrue(purchases.unlocked)
        XCTAssertNil(purchases.statusMessage)
    }

    @MainActor
    func testProPurchasesRestoreAndFailurePathsAndLocalQABypass() async {
        enum MockError: Error { case network }

        final class Harness: @unchecked Sendable {
            var observeCalls = 0
            var fetchCalls = 0
            var syncCalls = 0
            var shouldThrowOnSync = true
            var shouldThrowOnFetch = true
            var entitlement = false
        }

        let harness = Harness()
        let backend = LeafspanProPurchases.StoreBackend(
            observeUpdates: { _, _ in
                harness.observeCalls += 1
                return Task {}
            },
            fetchProduct: {
                harness.fetchCalls += 1
                if harness.shouldThrowOnFetch { throw MockError.network }
                return nil
            },
            checkEntitlement: { harness.entitlement },
            purchaseProduct: { _ in .userCancelled },
            syncAppStore: {
                harness.syncCalls += 1
                if harness.shouldThrowOnSync { throw MockError.network }
            }
        )

        let qa = LeafspanProPurchases(isLocalQA: true, backend: backend)
        await qa.start()
        await qa.loadProduct()
        await qa.purchase()
        await qa.restore()
        XCTAssertEqual(harness.observeCalls, 0)
        XCTAssertEqual(harness.fetchCalls, 0)
        XCTAssertEqual(harness.syncCalls, 0)
        XCTAssertTrue(qa.allows(.mindMap))

        let purchases = LeafspanProPurchases(isLocalQA: false, backend: backend)
        await purchases.purchase()
        XCTAssertFalse(purchases.busy)
        XCTAssertEqual(purchases.statusMessage, .productLoadFailed)

        await purchases.restore()
        XCTAssertFalse(purchases.busy)
        XCTAssertFalse(purchases.unlocked)
        XCTAssertEqual(purchases.statusMessage, .restoreFailed)

        harness.shouldThrowOnSync = false
        await purchases.restore()
        XCTAssertFalse(purchases.busy)
        XCTAssertFalse(purchases.unlocked)
        XCTAssertEqual(purchases.statusMessage, .noPurchaseFound)

        harness.entitlement = true
        await purchases.restore()
        XCTAssertFalse(purchases.busy)
        XCTAssertTrue(purchases.unlocked)
        XCTAssertEqual(purchases.statusMessage, .purchaseRestored)
    }

    func testCostLRUEvictsByByteBudgetBeforeCountLimit() {
        let lru = LeafspanCostLRU<String, String>(maxCostBytes: 1000, maxCount: 100)
        lru.insert("payload-a", forKey: "a", costBytes: 400)
        lru.insert("payload-b", forKey: "b", costBytes: 400)
        // Touch "a" so "b" becomes least recently used.
        XCTAssertEqual(lru.value(forKey: "a"), "payload-a")
        // Adding 400 bytes exceeds 1000 bytes (total 1200) -> evicts "b" even though count (3) << maxCount (100).
        lru.insert("payload-c", forKey: "c", costBytes: 400)

        XCTAssertNil(lru.value(forKey: "b"))
        XCTAssertEqual(lru.value(forKey: "a"), "payload-a")
        XCTAssertEqual(lru.value(forKey: "c"), "payload-c")

        let metrics = lru.metrics()
        XCTAssertEqual(metrics.count, 2)
        XCTAssertEqual(metrics.currentCostBytes, 800)
        XCTAssertEqual(metrics.evictions, 1)

        lru.trim(toFraction: 0.5) // budget becomes 500 -> evicts another entry
        XCTAssertLessThanOrEqual(lru.metrics().currentCostBytes, 500)
        lru.trim(toFraction: 0.0)
        XCTAssertEqual(lru.metrics().count, 0)
        XCTAssertEqual(lru.metrics().currentCostBytes, 0)
    }

    func testResourceGovernorPressureThermalSleepBackgroundTransitions() {
        let governor = LeafspanResourceGovernor()
        let cache = LeafspanCostLRU<String, Int>(maxCostBytes: 1000, maxCount: 10)
        cache.insert(1, forKey: "k1", costBytes: 300)
        cache.insert(2, forKey: "k2", costBytes: 300)
        cache.insert(3, forKey: "k3", costBytes: 300)

        governor.registerCache(id: "test_cache") { scale in
            cache.trim(toFraction: scale)
        }

        final class CancelledCounter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() {
                lock.lock()
                count += 1
                lock.unlock()
            }
            func get() -> Int {
                lock.lock()
                defer { lock.unlock() }
                return count
            }
        }
        let cancelled = CancelledCounter()
        _ = governor.registerTask(scope: .backgroundPrewarm) {
            cancelled.inc()
        }

        // Low disk disables disk writes without clearing memory cache.
        governor.updateLowDiskSpace(true)
        XCTAssertFalse(governor.currentBudget().allowsDiskCacheWrites)
        XCTAssertTrue(governor.currentBudget().allowsBackgroundPrewarm)
        governor.updateLowDiskSpace(false)

        // Warning memory pressure trims to 50% and cancels background prewarm.
        governor.updateMemoryPressure(.warning)
        XCTAssertEqual(governor.currentBudget().cacheScaleFactor, 0.5)
        XCTAssertFalse(governor.currentBudget().allowsBackgroundPrewarm)
        XCTAssertLessThanOrEqual(cache.metrics().currentCostBytes, 500)
        XCTAssertEqual(cancelled.get(), 1)

        // Critical / background / sleep clears volatile cache and stops background jobs.
        governor.updateMemoryPressure(.normal)
        cache.insert(4, forKey: "k4", costBytes: 300)
        governor.setBackgrounded(true)
        XCTAssertEqual(governor.currentBudget().cacheScaleFactor, 0.0)
        XCTAssertEqual(governor.currentBudget().maxConcurrentBackgroundJobs, 0)
        XCTAssertEqual(cache.metrics().count, 0)

        governor.setBackgrounded(false)
        governor.setAsleep(true)
        XCTAssertEqual(governor.currentBudget().cacheScaleFactor, 0.0)
        governor.setAsleep(false)
        XCTAssertEqual(governor.currentBudget().cacheScaleFactor, 1.0)
    }

    private actor AsyncGate {
        private var signalled = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func signal() {
            guard !signalled else { return }
            signalled = true
            let pending = waiters
            waiters.removeAll()
            for waiter in pending {
                waiter.resume()
            }
        }

        func wait() async {
            if signalled { return }
            await withCheckedContinuation { continuation in
                if signalled {
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                }
            }
        }
    }

    func testInFlightCoalescerDeduplicatesConcurrentWork() async {
        let coalescer = LeafspanInFlightCoalescer<String, Int>()
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var value = 0
            func increment() -> Int {
                lock.lock()
                defer { lock.unlock() }
                value += 1
                return value
            }
        }
        let counter = Counter()
        let firstEntered = AsyncGate()
        let allowFinish = AsyncGate()

        let results = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    await coalescer.run(key: "shared-doc-rev-1") {
                        await firstEntered.signal()
                        await allowFinish.wait()
                        return counter.increment()
                    }
                }
            }
            group.addTask {
                await firstEntered.wait()
                try? await Task.sleep(for: .milliseconds(50))
                await allowFinish.signal()
                return -1
            }
            var collected: [Int] = []
            for await val in group where val != -1 {
                collected.append(val)
            }
            return collected
        }

        XCTAssertEqual(counter.value, 1)
        XCTAssertEqual(results, [1, 1, 1, 1, 1])
    }

    func testCostLRUPreservesWarmEntriesOnOversizedInsertAndZeroBudgetTrim() {
        let lru = LeafspanCostLRU<String, String>(maxCostBytes: 1000, maxCount: 10)
        lru.insert("alpha", forKey: "a", costBytes: 400)
        lru.insert("beta", forKey: "b", costBytes: 400)

        // New oversized entry must not wipe out warm entries.
        lru.insert("too-big", forKey: "huge", costBytes: 1500)
        XCTAssertNil(lru.value(forKey: "huge"))
        XCTAssertEqual(lru.value(forKey: "a"), "alpha")
        XCTAssertEqual(lru.value(forKey: "b"), "beta")
        XCTAssertEqual(lru.metrics().count, 2)
        XCTAssertEqual(lru.metrics().currentCostBytes, 800)

        // Updating an existing key with an oversized payload removes the stale value without wiping other keys.
        lru.insert("oversized-a", forKey: "a", costBytes: 1500)
        XCTAssertNil(lru.value(forKey: "a"))
        XCTAssertEqual(lru.value(forKey: "b"), "beta")
        XCTAssertEqual(lru.metrics().count, 1)
        XCTAssertEqual(lru.metrics().currentCostBytes, 400)

        // Zero-budget cache stays zero even after non-zero fraction trims.
        let zeroCost = LeafspanCostLRU<String, String>(maxCostBytes: 0, maxCount: 10)
        zeroCost.trim(toFraction: 0.5)
        zeroCost.insert("x", forKey: "x", costBytes: 10)
        XCTAssertEqual(zeroCost.metrics().maxCostBytes, 0)
        XCTAssertEqual(zeroCost.metrics().count, 0)

        let zeroCount = LeafspanCostLRU<String, String>(maxCostBytes: 1000, maxCount: 0)
        zeroCount.trim(toFraction: 0.5)
        zeroCount.insert("x", forKey: "x", costBytes: 10)
        XCTAssertEqual(zeroCount.metrics().maxCount, 0)
        XCTAssertEqual(zeroCount.metrics().count, 0)
    }

    func testInFlightCoalescerCancelledTaskDoesNotEvictReplacementRun() async {
        let coalescer = LeafspanInFlightCoalescer<String, Int>()
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            var runs = 0
            var firstFinished = false
            func nextRun() -> Int {
                lock.lock()
                defer { lock.unlock() }
                runs += 1
                return runs
            }
            func markFirstFinished() {
                lock.lock()
                firstFinished = true
                lock.unlock()
            }
        }
        let state = State()
        let firstEntered = AsyncGate()
        let allowFirstFinish = AsyncGate()
        let secondEntered = AsyncGate()
        let allowSecondFinish = AsyncGate()

        let firstTask = Task {
            await coalescer.run(key: "doc-key") {
                _ = state.nextRun()
                await firstEntered.signal()
                // Wait until replacement run is active, ignoring cancellation briefly.
                await allowFirstFinish.wait()
                state.markFirstFinished()
                return 1
            }
        }

        await firstEntered.wait()
        coalescer.cancel(key: "doc-key")

        let secondTask = Task {
            await coalescer.run(key: "doc-key") {
                _ = state.nextRun()
                await secondEntered.signal()
                await allowSecondFinish.wait()
                return 2
            }
        }

        await secondEntered.wait()
        await allowFirstFinish.signal()

        // Wait until the first cancelled task has exited and tried to clean up.
        let firstResult = await firstTask.value
        XCTAssertEqual(firstResult, 1)
        XCTAssertTrue(state.firstFinished)

        // Third caller arriving while secondTask is still running must coalesce onto secondTask, not start a 3rd run.
        let thirdTask = Task(priority: .high) {
            await coalescer.run(key: "doc-key") {
                _ = state.nextRun()
                return 3
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        await allowSecondFinish.signal()

        let thirdResult = await thirdTask.value
        let secondResult = await secondTask.value
        XCTAssertEqual(secondResult, 2)
        XCTAssertEqual(thirdResult, 2)
        XCTAssertEqual(state.runs, 2)
    }

    func testResourceGovernorCancelsNewViewportTasksWhenBackgroundJobsZero() {
        let governor = LeafspanResourceGovernor()
        governor.updateMemoryPressure(.critical)

        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            var cancelled = false
            func mark() {
                lock.lock()
                cancelled = true
                lock.unlock()
            }
            func isCancelled() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return cancelled
            }
        }
        let flag = Flag()
        _ = governor.registerTask(scope: .viewportWork) {
            flag.mark()
        }
        XCTAssertTrue(flag.isCancelled())
    }

    func testAttachmentReferenceGraphTracksRelativeCrossFolderEmbedsAndSidecars() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-RefGraph-\(UUID().uuidString)", isDirectory: true)
        let folderA = root.appendingPathComponent("folderA", isDirectory: true)
        let folderB = root.appendingPathComponent("folderB", isDirectory: true)
        let folderAAtt = folderA.appendingPathComponent("attachments", isDirectory: true)
        let folderBAtt = folderB.appendingPathComponent("attachments", isDirectory: true)
        let rootAtt = root.appendingPathComponent("attachments", isDirectory: true)
        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: folderAAtt, withIntermediateDirectories: true)
        try fm.createDirectory(at: folderBAtt, withIntermediateDirectories: true)
        try fm.createDirectory(at: rootAtt, withIntermediateDirectories: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data([1, 2]).write(to: rootAtt.appendingPathComponent("shared.png"))
        try Data([3, 4]).write(to: rootAtt.appendingPathComponent("ref.png"))
        try Data([5, 6]).write(to: rootAtt.appendingPathComponent("html.png"))
        try Data([7, 8]).write(to: rootAtt.appendingPathComponent("annotated.pdf"))
        try Data([9, 10]).write(to: folderAAtt.appendingPathComponent("scoped.png"))
        try Data([11, 12]).write(to: folderBAtt.appendingPathComponent("scoped.png"))
        // Top-level canonical PDF should not be treated as an orphaned attachment.
        try Data([13, 14]).write(to: root.appendingPathComponent("Book.pdf"))

        let noteAContent = """
        # Note A
        ![Shared](../attachments/shared.png "Shared Title")
        ![[folderA/attachments/scoped.png]]
        """
        try noteAContent.write(to: folderA.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)

        let rootNoteContent = """
        # Root
        <img src="attachments/html.png" />
        ![Ref][diag]
        [diag]: attachments/ref.png
        ![Missing](attachments/missing.png)
        """
        try rootNoteContent.write(to: root.appendingPathComponent("Index.md"), atomically: true, encoding: .utf8)

        let sidecarJSON = """
        {
          "version": 1,
          "annotations": {
            "attachments/annotated.pdf": []
          }
        }
        """
        try sidecarJSON.write(to: sidecarDir.appendingPathComponent("pdf-annotations.json"), atomically: true, encoding: .utf8)

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedNotes, 2)
        XCTAssertEqual(report.scannedSidecars, 1)
        XCTAssertEqual(report.scannedAttachments, 6)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["folderB/attachments/scoped.png"])
        XCTAssertEqual(report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/shared.png"), ["folderA/A.md"])
        XCTAssertEqual(report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/annotated.pdf"), [".leafspan/pdf-annotations.json"])
        XCTAssertTrue(report.referenceGraph.edges.contains { $0.rawTarget.contains("shared.png") && $0.isCrossFolder })
        XCTAssertEqual(report.referenceGraph.brokenReferences.map(\.rawTarget), ["attachments/missing.png"])
    }

    func testAttachmentTrashMovePreviewAndRestorePreservesBytesAndDisambiguatesCollisions() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachTrash-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42])
        let orphanURL = attDir.appendingPathComponent("unused.png")
        try payload.write(to: orphanURL)

        let initialAudit = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(initialAudit.orphanedAttachments.count, 1)
        let orphan = try XCTUnwrap(initialAudit.orphanedAttachments.first)

        let trashed = try LeafspanAttachmentTrashManager.moveToTrash(orphaned: orphan, workspaceRoot: root)
        XCTAssertFalse(fm.fileExists(atPath: orphanURL.path))
        XCTAssertTrue(fm.fileExists(atPath: trashed.trashedFileURL.path))
        XCTAssertEqual(try Data(contentsOf: trashed.trashedFileURL), payload)

        let duringTrashAudit = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(duringTrashAudit.scannedAttachments, 0)
        XCTAssertEqual(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).count, 1)

        let restored1 = try LeafspanAttachmentTrashManager.restore(trashed.id, workspaceRoot: root)
        XCTAssertFalse(restored1.disambiguated)
        XCTAssertEqual(restored1.restoredRelativePath, "attachments/unused.png")
        XCTAssertEqual(try Data(contentsOf: orphanURL), payload)
        XCTAssertTrue(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).isEmpty)

        // Move to trash again, then create a conflicting file at the original path before restoring.
        let orphan2 = try XCTUnwrap(LeafspanAttachmentAuditor.audit(workspaceRoot: root).orphanedAttachments.first)
        let trashed2 = try LeafspanAttachmentTrashManager.moveToTrash(orphaned: orphan2, workspaceRoot: root)
        let conflictingData = Data([0x01, 0x02, 0x03])
        try conflictingData.write(to: orphanURL)

        let restored2 = try LeafspanAttachmentTrashManager.restore(trashed2.id, workspaceRoot: root)
        XCTAssertTrue(restored2.disambiguated)
        XCTAssertEqual(restored2.restoredRelativePath, "attachments/unused-restored-1.png")
        XCTAssertEqual(try Data(contentsOf: restored2.restoredURL), payload)
        XCTAssertEqual(try Data(contentsOf: orphanURL), conflictingData)
    }

    func testAttachmentImporterDeduplicatesSameScopeContentAndDisambiguatesDifferentContent() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachImport-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Note.md")
        try "# Note\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let pngA = Data([0x89, 0x50, 0x4E, 0x47, 0xAA, 0xBB])
        let pngB = Data([0x89, 0x50, 0x4E, 0x47, 0xCC, 0xDD])

        let first = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            pngA, for: noteURL, in: root, stem: "image", fileExtension: "png"
        ))
        XCTAssertFalse(first.deduplicated)
        XCTAssertEqual(first.relativePath, "attachments/image.png")

        let duplicate = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            pngA, for: noteURL, in: root, stem: "pasted-image", fileExtension: "png"
        ))
        XCTAssertTrue(duplicate.deduplicated)
        XCTAssertEqual(duplicate.relativePath, "attachments/image.png")

        let different = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            pngB, for: noteURL, in: root, stem: "image", fileExtension: "png"
        ))
        XCTAssertFalse(different.deduplicated)
        XCTAssertEqual(different.relativePath, "attachments/image-2.png")
    }

    func testAttachmentTrashRejectsTraversalIDsManifestEscapesAndSymlinkTargets() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachTrashSec-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let protectedNote = notesDir.appendingPathComponent("Keep.md")
        try "# Keep".write(to: protectedNote, atomically: true, encoding: .utf8)

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x10, 0x20])
        let orphanURL = attDir.appendingPathComponent("pic.png")
        try payload.write(to: orphanURL)
        let orphan = try XCTUnwrap(LeafspanAttachmentAuditor.audit(workspaceRoot: root).orphanedAttachments.first)
        let trashed = try LeafspanAttachmentTrashManager.moveToTrash(orphaned: orphan, workspaceRoot: root)

        // 1. Empty, dot, and traversal trash IDs must never delete trash root or workspace folders.
        for badID in ["", ".", "..", "../../Notes", "sub/entry"] {
            XCTAssertThrowsError(try LeafspanAttachmentTrashManager.permanentlyDelete(badID, workspaceRoot: root)) { error in
                XCTAssertEqual(error as? LeafspanAttachmentTrashError, .invalidTrashRecord)
            }
            XCTAssertThrowsError(try LeafspanAttachmentTrashManager.restore(badID, workspaceRoot: root)) { error in
                XCTAssertEqual(error as? LeafspanAttachmentTrashError, .invalidTrashRecord)
            }
        }
        XCTAssertTrue(fm.fileExists(atPath: protectedNote.path))
        XCTAssertEqual(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).count, 1)

        // 2. If attachments/ is replaced with a symlink escaping workspace, restore must refuse before moving.
        try fm.removeItem(at: attDir)
        try fm.createSymbolicLink(at: attDir, withDestinationURL: outside)
        XCTAssertThrowsError(try LeafspanAttachmentTrashManager.restore(trashed.id, workspaceRoot: root)) { error in
            XCTAssertEqual(error as? LeafspanAttachmentTrashError, .outsideWorkspace)
        }
        XCTAssertFalse(fm.fileExists(atPath: outside.appendingPathComponent("pic.png").path))
        XCTAssertEqual(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).count, 1)

        // 3. Replace symlink with real directory and test dangling symlink collision disambiguation.
        try fm.removeItem(at: attDir)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: attDir.appendingPathComponent("pic.png"),
            withDestinationURL: outside.appendingPathComponent("missing.png")
        )
        let restored = try LeafspanAttachmentTrashManager.restore(trashed.id, workspaceRoot: root)
        XCTAssertTrue(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "attachments/pic-restored-1.png")
        XCTAssertEqual(try Data(contentsOf: restored.restoredURL), payload)

        // 4. Malformed manifest with traversal fileName must be ignored by listTrashed and rejected by restore.
        let badID = UUID().uuidString
        let badEntryDir = LeafspanAttachmentTrashManager.trashDirectoryURL(for: root).appendingPathComponent(badID, isDirectory: true)
        try fm.createDirectory(at: badEntryDir, withIntermediateDirectories: true)
        let secret = outside.appendingPathComponent("secret.png")
        try payload.write(to: secret)
        let badManifest = """
        {
          "byteSize": 6,
          "fileName": "../../../../outside/secret.png",
          "id": "\(badID)",
          "originalRelativePath": "attachments/hijack.png",
          "sha256": "deadbeef",
          "trashedAt": "2026-12-22T00:00:00Z"
        }
        """
        try badManifest.write(to: badEntryDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        XCTAssertTrue(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).isEmpty)
        XCTAssertThrowsError(try LeafspanAttachmentTrashManager.restore(badID, workspaceRoot: root)) { error in
            XCTAssertEqual(error as? LeafspanAttachmentTrashError, .invalidTrashRecord)
        }
        try LeafspanAttachmentTrashManager.permanentlyDelete(badID, workspaceRoot: root)
        XCTAssertFalse(fm.fileExists(atPath: badEntryDir.path))
    }

    func testAttachmentImporterRejectsSymlinkedAttachmentsDirectory() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachImportSec-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = root.appendingPathComponent("Note.md")
        try "# Note\n".write(to: noteURL, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("attachments"), withDestinationURL: outside)

        let png = Data([0x89, 0x50, 0x4E, 0x47, 0xAA, 0xBB])
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(png, for: noteURL, in: root, stem: "img", fileExtension: "png"))
        XCTAssertFalse(fm.fileExists(atPath: outside.appendingPathComponent("img.png").path))
    }

    func testFileIdentityResolvesAndTracksRenamedFileInsideWorkspaceAndRejectsOutside() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-Identity-\(UUID().uuidString)", isDirectory: true)
        let outsideRoot = fm.temporaryDirectory.appendingPathComponent("Leafspan-Outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outsideRoot)
        }

        let originalURL = root.appendingPathComponent("Draft.md")
        try "Hello identity".write(to: originalURL, atomically: true, encoding: .utf8)

        let identity = try LeafspanFileIdentityResolver.resolve(
            url: originalURL,
            workspaceRoot: root,
            includeContentHash: true
        )
        XCTAssertEqual(identity.relativePath, "Draft.md")
        XCTAssertNotNil(identity.contentSHA256)
        XCTAssertNotNil(identity.fileResourceIdentifierHex)

        let subfolder = root.appendingPathComponent("Archive", isDirectory: true)
        try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let movedURL = subfolder.appendingPathComponent("Renamed.md")
        try fm.moveItem(at: originalURL, to: movedURL)

        let matched = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: root)
        XCTAssertEqual(
            matched?.standardizedFileURL.resolvingSymlinksInPath().path,
            movedURL.standardizedFileURL.resolvingSymlinksInPath().path
        )

        let outsideFile = outsideRoot.appendingPathComponent("Secret.md")
        try "Outside".write(to: outsideFile, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(
            try LeafspanFileIdentityResolver.resolve(url: outsideFile, workspaceRoot: root)
        ) { error in
            guard case LeafspanWorkspaceIsolationError.outsideWorkspace = error else {
                return XCTFail("Expected outsideWorkspace error, got \(error)")
            }
        }
    }

    func testOfflineWriteJournalReplaysSafelyWithoutLastWriterWinsOverwrite() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-Offline-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteA = root.appendingPathComponent("NoteA.md")
        let noteB = root.appendingPathComponent("NoteB.md")
        let initialA = "Initial A"
        let initialB = "Initial B"
        try initialA.write(to: noteA, atomically: true, encoding: .utf8)
        try initialB.write(to: noteB, atomically: true, encoding: .utf8)

        let idA = try LeafspanFileIdentityResolver.resolve(url: noteA, workspaceRoot: root, includeContentHash: true)
        let idB = try LeafspanFileIdentityResolver.resolve(url: noteB, workspaceRoot: root, includeContentHash: true)

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: root)
        XCTAssertFalse(journal.journalURL.path.hasPrefix(root.path))
        try journal.enqueue(
            relativePath: "NoteA.md",
            content: "Offline Edit A",
            expectedModifiedAt: idA.modifiedAt,
            expectedSHA256: idA.contentSHA256,
            reason: "offline"
        )
        try journal.enqueue(
            relativePath: "NoteB.md",
            content: "Offline Edit B",
            expectedModifiedAt: idB.modifiedAt,
            expectedSHA256: idB.contentSHA256,
            reason: "offline"
        )

        // Another device syncs a conflicting edit to NoteA while this device was offline.
        try "Remote Synced A".write(to: noteA, atomically: true, encoding: .utf8)

        let results = try journal.replayAll()
        XCTAssertEqual(results.count, 2)

        // NoteA must NOT be silently overwritten (no last-writer-wins).
        XCTAssertEqual(try String(contentsOf: noteA, encoding: .utf8), "Remote Synced A")
        if case .conflictSaved(let path, let conflictURL) = results[0] {
            XCTAssertEqual(path, "NoteA.md")
            XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "Offline Edit A")
        } else {
            XCTFail("Expected conflictSaved for NoteA.md, got \(results[0])")
        }

        // NoteB had no remote conflict, so offline edit applies cleanly.
        XCTAssertEqual(results[1], .applied(relativePath: "NoteB.md"))
        XCTAssertEqual(try String(contentsOf: noteB, encoding: .utf8), "Offline Edit B")
        XCTAssertTrue(journal.pendingEntries().isEmpty)

        // Conflict copy is visible to workspace conflict scanner.
        let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(conflicts.first?.kind, .conflictCopy)
    }

    func testSafeFileWriterPreservesEvictedICloudPlaceholderAndAvoidsPlaceholderCollision() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-EvictedSafeWrite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = root.appendingPathComponent("CloudNote.md")
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
        try Data("bplist00_evicted".utf8).write(to: placeholder, options: .atomic)

        let fixedNow = Date(timeIntervalSince1970: 1_766_400_000)
        let firstConflictCandidate = LeafspanSafeFileWriter.uniqueConflictURL(for: target, now: fixedNow)
        let evictedConflictPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: firstConflictCandidate)
        try Data("bplist00_conflict_evicted".utf8).write(to: evictedConflictPlaceholder, options: .atomic)

        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Local Offline Draft",
            to: target,
            expectedModifiedAt: nil,
            now: fixedNow
        )

        guard case .conflictSaved(let conflictURL, let modifiedAt) = outcome else {
            return XCTFail("Expected conflictSaved when evicted .icloud placeholder exists, got \(outcome)")
        }
        XCTAssertNil(modifiedAt)
        XCTAssertNotEqual(conflictURL, firstConflictCandidate)
        XCTAssertFalse(fm.fileExists(atPath: target.path), "Evicted note path must not be clobbered while placeholder exists")
        XCTAssertTrue(fm.fileExists(atPath: placeholder.path))
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "# Local Offline Draft")
    }

    func testSafeFileWriterRejectsSymbolicLinkTarget() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWriteSymlink-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside.md")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "# Outside Original".write(to: outside, atomically: true, encoding: .utf8)
        let symlink = root.appendingPathComponent("escape.md")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: outside)

        XCTAssertThrowsError(
            try LeafspanSafeFileWriter.writeTextAtomically("# Overwrite", to: symlink, expectedModifiedAt: nil)
        )
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "# Outside Original")
    }

    func testOfflineWriteJournalDefersEvictedPlaceholderAndRejectsSymlinksAndTraversal() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-JournalSafety-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Workspace", isDirectory: true)
        let journalURL = base.appendingPathComponent("journal.json")
        let outside = base.appendingPathComponent("secret.md")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "# Secret".write(to: outside, atomically: true, encoding: .utf8)
        let internalTarget = root.appendingPathComponent("real.md")
        try "# Real".write(to: internalTarget, atomically: true, encoding: .utf8)
        let internalLink = root.appendingPathComponent("alias.md")
        try fm.createSymbolicLink(at: internalLink, withDestinationURL: internalTarget)

        let evictedNote = root.appendingPathComponent("Evicted.md")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedNote)
        try Data("bplist00_evicted".utf8).write(to: evictedPlaceholder, options: .atomic)

        XCTAssertTrue(LeafspanCloudConflictDetector.isEvictedCloudPlaceholder(at: evictedNote))

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: root, journalURL: journalURL)
        try journal.enqueue(relativePath: "Evicted.md", content: "# Draft", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")
        try journal.enqueue(relativePath: "alias.md", content: "# Clobber", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")
        try journal.enqueue(relativePath: "../secret.md", content: "# Escape", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")
        try journal.enqueue(relativePath: ".", content: "# RootOverwrite", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")

        let statuses = try journal.replayAll()
        XCTAssertEqual(statuses.count, 4)
        for status in statuses {
            guard case .deferred = status else {
                return XCTFail("Expected deferred status, got \(status)")
            }
        }
        XCTAssertFalse(fm.fileExists(atPath: evictedNote.path))
        XCTAssertEqual(try String(contentsOf: internalTarget, encoding: .utf8), "# Real")
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "# Secret")
        // Only Evicted.md stays queued for retry once materialized; invalid paths are dropped safely.
        XCTAssertEqual(journal.pendingEntries().map(\.relativePath), ["Evicted.md"])
    }

    func testCloudConflictResolveArchivesCurrentAndRestoresConflictCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-ResolveConflict-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = root.appendingPathComponent("Shared.md")
        let conflictCopy = root.appendingPathComponent("Shared (Conflict 2026-12-22 10-00-00).md")
        try "# Current Version".write(to: target, atomically: true, encoding: .utf8)
        try "# Conflict Copy Version".write(to: conflictCopy, atomically: true, encoding: .utf8)

        let backupURL = try LeafspanCloudConflictDetector.resolveConflict(
            at: target,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictCopy),
            now: Date(timeIntervalSince1970: 1_766_400_500)
        )
        let unwrappedBackup = try XCTUnwrap(backupURL)
        XCTAssertEqual(try String(contentsOf: unwrappedBackup, encoding: .utf8), "# Current Version")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "# Conflict Copy Version")
    }

    func testOfflineWriteJournalPreservesCorruptBackupWithoutOverwritingExistingBackup() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("Leafspan-JournalCorrupt-\(UUID().uuidString)", isDirectory: true)
        let root = tempDir.appendingPathComponent("Workspace", isDirectory: true)
        let journalURL = tempDir.appendingPathComponent("journal.json", isDirectory: false)
        let backupURL = journalURL.deletingPathExtension().appendingPathExtension("corrupt.bak")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let corruptPayload = Data("{not-valid-json".utf8)
        try corruptPayload.write(to: journalURL, options: .atomic)

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: root, journalURL: journalURL)
        XCTAssertTrue(journal.pendingEntries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: backupURL), corruptPayload)

        let secondCorruptPayload = Data("{second-corrupt".utf8)
        try secondCorruptPayload.write(to: journalURL, options: .atomic)
        XCTAssertTrue(journal.pendingEntries().isEmpty)
        XCTAssertEqual(try Data(contentsOf: backupURL), corruptPayload)
    }

    func testFileIdentityResolverRejectsSymlinksAndSkipsIgnoredAndSymlinkedEntries() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-IdentitySymlink-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "ignored-dir/\n".write(to: root.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)
        let ignoredDir = root.appendingPathComponent("ignored-dir", isDirectory: true)
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)

        let realNote = root.appendingPathComponent("Real.md")
        try "# Real".write(to: realNote, atomically: true, encoding: .utf8)
        let internalSymlink = root.appendingPathComponent("Alias.md")
        try fm.createSymbolicLink(at: internalSymlink, withDestinationURL: realNote)

        XCTAssertThrowsError(try LeafspanFileIdentityResolver.resolve(url: internalSymlink, workspaceRoot: root)) { error in
            guard case LeafspanWorkspaceIsolationError.outsideWorkspace = error else {
                return XCTFail("Expected outsideWorkspace for symlinked file, got \(error)")
            }
        }

        let identity = try LeafspanFileIdentityResolver.resolve(url: realNote, workspaceRoot: root)
        let movedNote = root.appendingPathComponent("Moved.md")
        try fm.moveItem(at: realNote, to: movedNote)
        // Replace old path with a symlink pointing to Moved.md; direct match must ignore symlinks.
        try fm.createSymbolicLink(at: root.appendingPathComponent("Real.md"), withDestinationURL: movedNote)

        let outsideDirSymlink = root.appendingPathComponent("linked-out", isDirectory: true)
        try fm.createSymbolicLink(at: outsideDirSymlink, withDestinationURL: outside)

        let matched = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: root)
        XCTAssertEqual(
            matched?.standardizedFileURL.resolvingSymlinksInPath().path,
            movedNote.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }

    func testCloudConflictScanSkipsSymlinksAndIgnoredDirectories() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-ConflictScan-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "archived-conflicts/\n".write(to: root.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)
        let ignoredDir = root.appendingPathComponent("archived-conflicts", isDirectory: true)
        let nodeModules = root.appendingPathComponent("node_modules", isDirectory: true)
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)

        try "ignored".write(to: ignoredDir.appendingPathComponent("A (Conflict 2026-12-22 10-00-00).md"), atomically: true, encoding: .utf8)
        try "ignored".write(to: nodeModules.appendingPathComponent("B (Conflict 2026-12-22 10-00-00).md"), atomically: true, encoding: .utf8)

        let realConflict = root.appendingPathComponent("Note (Conflict 2026-12-22 10-00-00).md")
        try "real conflict".write(to: realConflict, atomically: true, encoding: .utf8)

        let outsideConflict = outside.appendingPathComponent("Outside (Conflict 2026-12-22 10-00-00).md")
        try "outside conflict".write(to: outsideConflict, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Linked (Conflict 2026-12-22 10-00-00).md"), withDestinationURL: outsideConflict)
        try fm.createSymbolicLink(at: root.appendingPathComponent("LinkedDir"), withDestinationURL: outside)

        let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        XCTAssertEqual(conflicts.map(\.relativePath), ["Note (Conflict 2026-12-22 10-00-00).md"])
    }

    func testOriginalDocumentURLAndLineDiffForCloudConflictResolver() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws", isDirectory: true)
        let std = base.appendingPathComponent("Project Note (Conflict 2026-12-27 12-00-00).md")
        XCTAssertEqual(
            LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: std)?.lastPathComponent,
            "Project Note.md"
        )
        let indexed = base.appendingPathComponent("Project Note (Conflict 2026-12-27 12-00-00-2).md")
        XCTAssertEqual(
            LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: indexed)?.lastPathComponent,
            "Project Note.md"
        )
        let noExt = base.appendingPathComponent("README (Conflict 2026-12-27 12-00-00)")
        XCTAssertEqual(
            LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: noExt)?.lastPathComponent,
            "README"
        )
        let normal = base.appendingPathComponent("Project Note.md")
        XCTAssertNil(LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: normal))

        let diff = LeafspanCloudConflictDetector.computeLineDiff(
            current: "line1\nold\nline3",
            conflict: "line1\nnew\nline3"
        )
        XCTAssertEqual(diff.map(\.kind), [.unchanged, .removed, .added, .unchanged])
        XCTAssertEqual(diff[1].text, "old")
        XCTAssertEqual(diff[2].text, "new")
    }

    func testResolveStandaloneConflictCopyArchivesWithoutSilentNoOpOrDataLoss() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-StandaloneConflict-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let orig = root.appendingPathComponent("Guide.md")
        let copy = root.appendingPathComponent("Guide (Conflict 2026-12-27 12-00-00).md")
        try "Current body".write(to: orig, atomically: true, encoding: .utf8)
        try "Conflict body".write(to: copy, atomically: true, encoding: .utf8)

        let bothRes = try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
            at: copy,
            strategy: .keepBoth,
            workspaceRoot: root
        )
        let keptURL = try XCTUnwrap(bothRes)
        XCTAssertFalse(fm.fileExists(atPath: copy.path))
        XCTAssertTrue(fm.fileExists(atPath: keptURL.path))
        XCTAssertEqual(try String(contentsOf: keptURL, encoding: .utf8), "Conflict body")
        XCTAssertEqual(try String(contentsOf: orig, encoding: .utf8), "Current body")
        XCTAssertFalse(LeafspanCloudConflictDetector.isConflictCopyFilename(keptURL.lastPathComponent))
        XCTAssertTrue(LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root).isEmpty)

        // Recreate conflict copy to verify archive-safe replacement and keep-current flows.
        try "Conflict body".write(to: copy, atomically: true, encoding: .utf8)

        let archived = try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
            at: copy,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: copy),
            workspaceRoot: root,
            now: Date(timeIntervalSince1970: 1_766_800_000)
        )
        XCTAssertNotNil(archived)
        XCTAssertEqual(try String(contentsOf: orig, encoding: .utf8), "Conflict body")
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(archived), encoding: .utf8), "Current body")
        XCTAssertFalse(fm.fileExists(atPath: copy.path))
        XCTAssertTrue(LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root).isEmpty)

        let copy2 = root.appendingPathComponent("Guide (Conflict 2026-12-27 12-05-00).md")
        try "Second conflict".write(to: copy2, atomically: true, encoding: .utf8)
        let archived2 = try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
            at: copy2,
            strategy: .keepCurrentAndPreserveConflictCopies,
            workspaceRoot: root
        )
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(archived2), encoding: .utf8), "Second conflict")
        XCTAssertEqual(try String(contentsOf: orig, encoding: .utf8), "Conflict body")
        XCTAssertFalse(fm.fileExists(atPath: copy2.path))
        XCTAssertTrue(LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root).isEmpty)
    }

    func testCloudConflictScanTreatsLeafnotePackageAtomicallyAndSkipsInternalFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-LeafnoteConflict-\(UUID().uuidString)", isDirectory: true)
        let notebook = root.appendingPathComponent("Study.leafnote", isDirectory: true)
        let pagesDir = notebook.appendingPathComponent("pages", isDirectory: true)
        try fm.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data("{}".utf8).write(to: notebook.appendingPathComponent("manifest.json"))
        // Internal conflict-named file must never be surfaced as a standalone conflict copy.
        try Data("conflict".utf8).write(to: pagesDir.appendingPathComponent("page1 (Conflict 2026-12-29 09-00-00).data"))
        let onlyConflictCopy = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        XCTAssertTrue(onlyConflictCopy.isEmpty, "Internal .leafnote conflict-named files must not be surfaced as standalone conflicts")

        // Internal evicted placeholder must report the .leafnote package itself, not the inner file.
        try Data("bplist00".utf8).write(to: pagesDir.appendingPathComponent(".page2.data.icloud"))
        let evictedItems = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        XCTAssertEqual(evictedItems.count, 1)
        XCTAssertEqual(evictedItems.first?.relativePath, "Study.leafnote")
        XCTAssertEqual(evictedItems.first?.kind, .evictedPlaceholder)
    }

    func testCloudConflictResolveGuardsSymlinksPlaceholdersAndMissingCopyWithoutOrphanBackup() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-ResolveGuards-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside.md")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "# Outside".write(to: outside, atomically: true, encoding: .utf8)
        let target = root.appendingPathComponent("Shared.md")
        try "# Current".write(to: target, atomically: true, encoding: .utf8)

        let missingCopy = root.appendingPathComponent("Shared (Conflict 2026-12-22 10-00-00).md")
        XCTAssertThrowsError(
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: missingCopy)
            )
        )
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["Shared.md"], "Failed resolution must not leave orphan backup")

        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: missingCopy)
        try Data("bplist00_evicted".utf8).write(to: evictedPlaceholder)
        XCTAssertThrowsError(
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: missingCopy)
            )
        )
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "# Current")

        let symlinkCopy = root.appendingPathComponent("SymlinkCopy (Conflict 2026-12-22 10-00-00).md")
        try fm.createSymbolicLink(at: symlinkCopy, withDestinationURL: outside)
        XCTAssertThrowsError(
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: symlinkCopy)
            )
        )

        let symlinkTarget = root.appendingPathComponent("SymlinkTarget.md")
        try fm.createSymbolicLink(at: symlinkTarget, withDestinationURL: outside)
        XCTAssertThrowsError(
            try LeafspanCloudConflictDetector.resolveConflict(
                at: symlinkTarget,
                strategy: .keepCurrentAndPreserveConflictCopies
            )
        )
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "# Outside")

        XCTAssertNil(
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: target)
            )
        )
    }

    func testOfflineWriteJournalHandlesUTF8BOMAndRejectsSymlinkJournal() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("Leafspan-JournalBOM-\(UUID().uuidString)", isDirectory: true)
        let root = tempDir.appendingPathComponent("Workspace", isDirectory: true)
        let journalURL = tempDir.appendingPathComponent("journal.json")
        let outsideTarget = tempDir.appendingPathComponent("outside.json")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: root, journalURL: journalURL)
        try journal.enqueue(relativePath: "Note.md", content: "# Hello", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")
        let raw = try Data(contentsOf: journalURL)
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(raw)
        try bomData.write(to: journalURL, options: .atomic)

        let decoded = journal.pendingEntries()
        XCTAssertEqual(decoded.map(\.relativePath), ["Note.md"])
        let backupURL = journalURL.deletingPathExtension().appendingPathExtension("corrupt.bak")
        XCTAssertFalse(fm.fileExists(atPath: backupURL.path))

        try "[]".write(to: outsideTarget, atomically: true, encoding: .utf8)
        let symlinkJournalURL = tempDir.appendingPathComponent("symlink-journal.json")
        try fm.createSymbolicLink(at: symlinkJournalURL, withDestinationURL: outsideTarget)
        let symlinkJournal = LeafspanOfflineWriteJournal(workspaceRoot: root, journalURL: symlinkJournalURL)
        XCTAssertTrue(symlinkJournal.pendingEntries().isEmpty)
        XCTAssertThrowsError(
            try symlinkJournal.enqueue(relativePath: "Note.md", content: "# Clobber", expectedModifiedAt: nil, expectedSHA256: nil, reason: "offline")
        )
        XCTAssertEqual(try String(contentsOf: outsideTarget, encoding: .utf8), "[]")
    }

    func testWorkspaceIsolationAndAccessEvaluatorAndParityContract() throws {
        let fm = FileManager.default
        let ws1 = fm.temporaryDirectory.appendingPathComponent("Leafspan-WS1-\(UUID().uuidString)", isDirectory: true)
        let ws2 = fm.temporaryDirectory.appendingPathComponent("Leafspan-WS2-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: ws1, withIntermediateDirectories: true)
        try fm.createDirectory(at: ws2, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: ws1)
            try? fm.removeItem(at: ws2)
        }

        let id1 = LeafspanWorkspaceIdentity.computeID(for: ws1)
        let id2 = LeafspanWorkspaceIdentity.computeID(for: ws2)
        XCTAssertNotEqual(id1, id2)

        let key1 = LeafspanWorkspaceIsolationGuard.scopedPreferenceKey(
            prefix: "leafspan.study.",
            workspaceRoot: ws1,
            itemKey: "notes/todo.md"
        )
        let key2 = LeafspanWorkspaceIsolationGuard.scopedPreferenceKey(
            prefix: "leafspan.study.",
            workspaceRoot: ws2,
            itemKey: "notes/todo.md"
        )
        XCTAssertNotEqual(key1, key2)
        XCTAssertFalse(LeafspanWorkspaceIsolationGuard.contains(ws2.appendingPathComponent("notes/todo.md"), in: ws1))

        XCTAssertEqual(
            LeafspanWorkspaceAccessEvaluator.evaluate(
                resolvedURL: ws1,
                bookmarkIsStale: true,
                securityScopeGranted: true,
                lastKnownPath: ws1.path
            ),
            .accessible(resolvedURL: LeafspanWorkspaceIdentity.canonicalRoot(ws1), needsBookmarkRefresh: true)
        )
        XCTAssertEqual(
            LeafspanWorkspaceAccessEvaluator.evaluate(
                resolvedURL: nil,
                bookmarkIsStale: true,
                securityScopeGranted: false,
                lastKnownPath: ws1.path
            ),
            .permissionRevokedNeedsReauthorization(
                lastKnownPath: ws1.path,
                reason: "Security-scoped bookmark could not be resolved."
            )
        )
        let missing = fm.temporaryDirectory.appendingPathComponent("Leafspan-Missing-\(UUID().uuidString)", isDirectory: true)
        XCTAssertEqual(
            LeafspanWorkspaceAccessEvaluator.evaluate(
                resolvedURL: missing,
                bookmarkIsStale: false,
                securityScopeGranted: true,
                lastKnownPath: missing.path
            ),
            .missingDirectory(lastKnownPath: LeafspanWorkspaceIdentity.canonicalRoot(missing).path)
        )

        let parity = LeafspanPlatformParityContract.current()
        XCTAssertFalse(parity.allowsUnauthorizedCloudAccounts)
        XCTAssertTrue(parity.sharedCapabilities.contains("offline_write_journal_and_non_lww_replay"))
        XCTAssertTrue(parity.macOSOnlyCapabilities.contains("embedded_pks_rust_fts_semantic_index"))
        XCTAssertTrue(parity.iPadOSOnlyCapabilities.contains("apple_pencil_kit_handwritten_studio"))
        XCTAssertTrue(parity.iPhoneOnlyCapabilities.contains("hold_to_talk_voice_capture_fab"))
    }

    func testStorageInventoryDiagnosticsAndPrivacySafeRedaction() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-DL12-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }

        let ws = base.appendingPathComponent("Workspace", isDirectory: true)
        let cacheDir = base.appendingPathComponent("Caches/Leafspan", isDirectory: true)
        let trashDir = ws.appendingPathComponent(".leafspan/attachment-trash/item1", isDirectory: true)
        let wsTmpDir = ws.appendingPathComponent(".leafspan/tmp", isDirectory: true)
        let dbDir = base.appendingPathComponent("PKS", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: wsTmpDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dbDir, withIntermediateDirectories: true)

        let noteURL = ws.appendingPathComponent("SecretNote.md")
        try Data(repeating: 0x41, count: 1200).write(to: noteURL)
        try Data(repeating: 0x42, count: 300).write(to: trashDir.appendingPathComponent("trashed.png"))
        try Data(repeating: 0x43, count: 400).write(to: cacheDir.appendingPathComponent("thumb.png"))
        try Data(repeating: 0x44, count: 250).write(to: wsTmpDir.appendingPathComponent("partial.tmp"))
        let dbURL = dbDir.appendingPathComponent("knowledge.db")
        try Data(repeating: 0x45, count: 800).write(to: dbURL)
        try Data(repeating: 0x46, count: 150).write(to: dbDir.appendingPathComponent("knowledge.db.corrupt-123"))

        let snapshot = LeafspanStorageInventoryScanner.scan(
            workspaceRoots: [ws],
            indexDatabaseURL: dbURL,
            cacheDirectories: [cacheDir],
            indexReclaimableBytes: 100
        )

        XCTAssertEqual(snapshot.canonicalDocumentCount, 1)
        XCTAssertEqual(snapshot.canonicalDocumentsBytes, 1200)
        XCTAssertEqual(snapshot.indexBytes, 800)
        XCTAssertEqual(snapshot.cacheBytes, 400)
        XCTAssertEqual(snapshot.historyBytes, 300)
        XCTAssertEqual(snapshot.tempFilesBytes, 400)
        // Reclaimable = cache (400) + temp (400) + indexReclaimable (100) = 900; excludes canonical (1200) & history (300)
        XCTAssertEqual(snapshot.reclaimableBytes, 900)

        let status = LeafspanMaintenanceStatus(
            autoMaintenanceEnabled: true,
            lastSuccessAt: Date(),
            lastErrorSummary: LeafspanPrivacySafeDiagnostics.sanitizeText("Failed opening /Users/alice/Notes/SecretNote.md"),
            deferredCount: 2,
            lastIntegrityCheckAt: Date(),
            lastIntegrityStatus: .healthy
        )
        XCTAssertTrue(status.autoMaintenanceEnabled)
        XCTAssertFalse(status.lastErrorSummary?.contains("/Users/alice") ?? true)
        XCTAssertTrue(status.lastErrorSummary?.contains("<redacted-path>") ?? false)

        let report = LeafspanLocalDiagnosticsReport(
            platform: "macOS",
            workspaceRoots: [ws],
            inventory: snapshot,
            status: status
        )
        XCTAssertFalse(report.uploadsContent)
        XCTAssertFalse(report.includesDocumentBodies)
        XCTAssertEqual(report.workspaceCount, 1)
        let summary = report.formattedSummary(chinese: false)
        XCTAssertFalse(summary.contains("SecretNote"))
        XCTAssertFalse(summary.contains(ws.path))

        let reclaimed = LeafspanTempAndCacheCleaner.clearRebuildableCaches(
            cacheDirectories: [cacheDir],
            workspaceRoots: [ws],
            indexDatabaseURL: dbURL
        )
        XCTAssertEqual(reclaimed, 800)
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: trashDir.appendingPathComponent("trashed.png").path))
        XCTAssertFalse(fm.fileExists(atPath: cacheDir.appendingPathComponent("thumb.png").path))
        XCTAssertFalse(fm.fileExists(atPath: wsTmpDir.appendingPathComponent("partial.tmp").path))
    }

    func testMaintenanceDiagnosticsHardensSpacePathRedactionAndSymlinkSafety() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-MaintHardening-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }

        let ws = base.appendingPathComponent("Workspace", isDirectory: true)
        let wsAlias = base.appendingPathComponent("WorkspaceAlias", isDirectory: true)
        let externalVault = base.appendingPathComponent("ExternalVault", isDirectory: true)
        let cacheDir = base.appendingPathComponent("Caches/Leafspan", isDirectory: true)
        let symlinkCacheDir = base.appendingPathComponent("Caches/SymlinkCache", isDirectory: true)
        let wsDotLeafspan = ws.appendingPathComponent(".leafspan", isDirectory: true)
        let wsTmpDir = wsDotLeafspan.appendingPathComponent("tmp", isDirectory: true)
        let dbDir = base.appendingPathComponent("PKS", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: externalVault, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: wsTmpDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dbDir, withIntermediateDirectories: true)

        try fm.createSymbolicLink(at: wsAlias, withDestinationURL: ws)
        try fm.createSymbolicLink(at: symlinkCacheDir, withDestinationURL: externalVault)

        let externalSecret = externalVault.appendingPathComponent("DoNotDelete.md")
        try Data(repeating: 0x55, count: 5000).write(to: externalSecret)
        try fm.createSymbolicLink(at: cacheDir.appendingPathComponent("external-link"), withDestinationURL: externalVault)

        // Canonical files (including user .bak) must stay protected; only .tmp/.part/.partial & .leafspan/tmp are reclaimable.
        let noteURL = ws.appendingPathComponent("MainNote.md")
        let userBakURL = ws.appendingPathComponent("manual-backup.bak")
        try Data(repeating: 0x41, count: 1000).write(to: noteURL)
        try Data(repeating: 0x42, count: 250).write(to: userBakURL)
        try Data(repeating: 0x43, count: 300).write(to: wsTmpDir.appendingPathComponent("staged.bak"))
        try Data(repeating: 0x44, count: 200).write(to: cacheDir.appendingPathComponent("thumb.png"))
        try fm.createSymbolicLink(at: ws.appendingPathComponent("linked.tmp"), withDestinationURL: externalSecret)

        let dbURL = dbDir.appendingPathComponent("knowledge.db")
        try Data(repeating: 0x45, count: 600).write(to: dbURL)
        let corruptDir = dbDir.appendingPathComponent("knowledge.db.corrupt-dir", isDirectory: true)
        try fm.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try Data(repeating: 0x46, count: 150).write(to: corruptDir.appendingPathComponent("shard.bin"))

        // Passing both ws and wsAlias must deduplicate to 1 root, and symlink targets must not inflate sizes.
        let before = LeafspanStorageInventoryScanner.scan(
            workspaceRoots: [ws, wsAlias],
            indexDatabaseURL: dbURL,
            cacheDirectories: [cacheDir, symlinkCacheDir]
        )
        XCTAssertEqual(before.canonicalDocumentCount, 2)
        XCTAssertEqual(before.canonicalDocumentsBytes, 1250)
        XCTAssertEqual(before.cacheBytes, 200)
        XCTAssertEqual(before.tempFilesBytes, 450)
        XCTAssertEqual(before.reclaimableBytes, 650)

        // Cleanup must reclaim exactly the 650B of safe cache/temp artifacts and leave externalVault untouched.
        let reclaimed = LeafspanTempAndCacheCleaner.clearRebuildableCaches(
            cacheDirectories: [cacheDir, symlinkCacheDir],
            workspaceRoots: [ws, wsAlias],
            indexDatabaseURL: dbURL
        )
        XCTAssertEqual(reclaimed, 650)
        XCTAssertTrue(fm.fileExists(atPath: externalSecret.path))
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))
        XCTAssertTrue(fm.fileExists(atPath: userBakURL.path))
        XCTAssertFalse(fm.fileExists(atPath: corruptDir.path))

        let after = LeafspanStorageInventoryScanner.scan(
            workspaceRoots: [ws],
            indexDatabaseURL: dbURL,
            cacheDirectories: [cacheDir, symlinkCacheDir]
        )
        XCTAssertEqual(after.reclaimableBytes, 0)
        XCTAssertEqual(after.canonicalDocumentsBytes, 1250)

        // Also guard symlinked .leafspan/tmp inside workspace.
        try fm.removeItem(at: wsTmpDir)
        try fm.createSymbolicLink(at: wsTmpDir, withDestinationURL: externalVault)
        let reclaimedWithSymlinkTmp = LeafspanTempAndCacheCleaner.clearRebuildableCaches(
            cacheDirectories: [],
            workspaceRoots: [ws]
        )
        XCTAssertEqual(reclaimedWithSymlinkTmp, 0)
        XCTAssertTrue(fm.fileExists(atPath: externalSecret.path))

        // Privacy redaction: paths with spaces, curly quotes, home-relative paths, and trailing prose.
        let icloudErr = LeafspanPrivacySafeDiagnostics.sanitizeText(
            "Failed opening /Users/alice/Library/Mobile Documents/com~apple~CloudDocs/My Vault/Secret Note.md because permission denied"
        )
        XCTAssertEqual(icloudErr, "Failed opening <redacted-path> because permission denied")

        let curlyQuoted = LeafspanPrivacySafeDiagnostics.sanitizeText(
            "The file “/Volumes/Work Drive/Private Notes/Budget 2026.md” couldn’t be opened."
        )
        XCTAssertEqual(curlyQuoted, "The file “<redacted-path>” couldn’t be opened.")

        let homeAndMulti = LeafspanPrivacySafeDiagnostics.sanitizeText(
            "Missing ~/Documents/My Vault/Note.md and /tmp/a and /tmp/b"
        )
        XCTAssertEqual(homeAndMulti, "Missing <redacted-path> and <redacted-path> and <redacted-path>")

        let fileURLMsg = LeafspanPrivacySafeDiagnostics.sanitizeText(
            "Could not read file:///Users/alice/My Vault/Secret Note.md (error 2)"
        )
        XCTAssertEqual(fileURLMsg, "Could not read <redacted-path> (error 2)")
    }

    func testDL13BookmarkStaleRefreshAndRevokedHandling() {
        let workspace = URL(fileURLWithPath: "/tmp/leafspan-bookmark-ws", isDirectory: true)
        let fakeBookmark = Data([0x01, 0x02, 0x03])
        let refreshedBookmark = Data([0x04, 0x05, 0x06])

        // 1. Stale bookmark with active security scope refreshes cleanly
        let staleRefreshed = LeafspanBookmarkCoordinator.resolve(
            bookmarkData: fakeBookmark,
            securityScoped: true,
            lastKnownPath: workspace.path,
            resolveURL: { _ in (workspace, true) },
            startAccessing: { _ in true },
            stopAccessing: { _ in },
            refreshBookmark: { _ in refreshedBookmark }
        )
        XCTAssertEqual(
            staleRefreshed,
            .resolved(
                url: workspace.standardizedFileURL.resolvingSymlinksInPath(),
                refreshedBookmarkData: refreshedBookmark
            )
        )

        // 2. Stale bookmark where refresh fails stops security access and requests reauthorization
        var stopped = false
        let staleFailed = LeafspanBookmarkCoordinator.resolve(
            bookmarkData: fakeBookmark,
            securityScoped: true,
            lastKnownPath: workspace.path,
            resolveURL: { _ in (workspace, true) },
            startAccessing: { _ in true },
            stopAccessing: { _ in stopped = true },
            refreshBookmark: { _ in throw NSError(domain: "test", code: 1) }
        )
        XCTAssertTrue(stopped)
        if case .staleNeedsReauthorization = staleFailed {
            // expected
        } else {
            XCTFail("Expected staleNeedsReauthorization, got \(staleFailed)")
        }

        // 3. Denied security-scoped access returns revokedOrInvalid
        let revoked = LeafspanBookmarkCoordinator.resolve(
            bookmarkData: fakeBookmark,
            securityScoped: true,
            lastKnownPath: workspace.path,
            resolveURL: { _ in (workspace, false) },
            startAccessing: { _ in false },
            stopAccessing: { _ in },
            refreshBookmark: { _ in refreshedBookmark }
        )
        if case .revokedOrInvalid = revoked {
            // expected
        } else {
            XCTFail("Expected revokedOrInvalid, got \(revoked)")
        }
    }

    func testDL13SymlinkAndPathTraversalBlocked() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-sec-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let sibling = base.appendingPathComponent("ws-secret", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let safeNote = ws.appendingPathComponent("note.md")
        try "# Safe".write(to: safeNote, atomically: true, encoding: .utf8)

        let secretFile = outside.appendingPathComponent("secret.md")
        try "# Secret".write(to: secretFile, atomically: true, encoding: .utf8)

        let symlinkInWS = ws.appendingPathComponent("escape.md")
        try fm.createSymbolicLink(at: symlinkInWS, withDestinationURL: secretFile)

        // Symlink inside workspace pointing outside must be rejected
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isContained(symlinkInWS, in: ws))
        if case .failure = LeafspanPathSecurity.validateContainedURL(symlinkInWS, in: ws, allowSymlinks: false) {
            // expected
        } else {
            XCTFail("Expected symlink escape to fail validation")
        }

        // Sibling prefix directory must be rejected
        let siblingFile = sibling.appendingPathComponent("note.md")
        XCTAssertFalse(LeafspanWorkspacePathUtilities.isContained(siblingFile, in: ws))

        // Relative path traversal & absolute path must be rejected
        XCTAssertEqual(
            LeafspanPathSecurity.validateRelativePath("../outside/secret.md", in: ws),
            .failure(.escapesWorkspaceRoot(candidate: "../outside/secret.md", root: ws.path))
        )
        XCTAssertEqual(
            LeafspanPathSecurity.validateRelativePath("/etc/passwd", in: ws),
            .failure(.absolutePathNotAllowed("/etc/passwd"))
        )

        // Workspace scanner skips symlinked escape file
        let scanned = try LeafspanWorkspaceScanner.scan(root: ws)
        XCTAssertEqual(scanned.map(\.name), ["note"])
    }

    func testDL13SymlinkAliasMismatchDotDotTraversalAndDotRelativePaths() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-sec-edge-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let sub = ws.appendingPathComponent("sub", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let note = ws.appendingPathComponent("note.md")
        try "# Note".write(to: note, atomically: true, encoding: .utf8)
        let subNote = sub.appendingPathComponent("child.md")
        try "# Child".write(to: subNote, atomically: true, encoding: .utf8)

        let internalLink = ws.appendingPathComponent("internal-link.md")
        try fm.createSymbolicLink(at: internalLink, withDestinationURL: note)

        let canonicalWS = ws.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalInternalLink = canonicalWS.appendingPathComponent("internal-link.md")
        let canonicalNote = canonicalWS.appendingPathComponent("note.md")

        // Mismatched root/candidate OS symlink aliases (/var vs /private/var) must still reject internal symlinks
        if case .failure(.symlinkDetected) = LeafspanPathSecurity.validateContainedURL(internalLink, in: canonicalWS, allowSymlinks: false) {
            // expected
        } else {
            XCTFail("Expected internal symlink via non-canonical path to be rejected against canonical root")
        }

        if case .failure(.symlinkDetected) = LeafspanPathSecurity.validateContainedURL(canonicalInternalLink, in: ws, allowSymlinks: false) {
            // expected
        } else {
            XCTFail("Expected internal symlink via canonical path to be rejected against non-canonical root")
        }

        // Genuine non-symlink files succeed across alias differences
        XCTAssertEqual(
            try LeafspanPathSecurity.validateContainedURL(canonicalNote, in: ws, allowSymlinks: false).get(),
            canonicalNote
        )

        // Symlinked directory followed by '..' must be caught before '..' collapses it away
        let linkedDir = ws.appendingPathComponent("linked-dir")
        try fm.createSymbolicLink(at: linkedDir, withDestinationURL: sub)
        let dotDotViaSymlink = URL(fileURLWithPath: ws.path + "/linked-dir/../note.md")
        if case .failure(.symlinkDetected) = LeafspanPathSecurity.validateContainedURL(dotDotViaSymlink, in: ws, allowSymlinks: false) {
            // expected
        } else {
            XCTFail("Expected '..' traversal through symlinked directory to be rejected")
        }

        // Real directory followed by '..' inside workspace remains valid
        let dotDotViaRealDir = URL(fileURLWithPath: ws.path + "/sub/../note.md")
        XCTAssertEqual(
            try LeafspanPathSecurity.validateContainedURL(dotDotViaRealDir, in: ws, allowSymlinks: false).get(),
            canonicalNote
        )

        // External symlink pointing directly into a workspace subdirectory must be rejected
        let externalShortcut = outside.appendingPathComponent("shortcut")
        try fm.createSymbolicLink(at: externalShortcut, withDestinationURL: sub)
        let viaShortcut = externalShortcut.appendingPathComponent("child.md")
        if case .failure = LeafspanPathSecurity.validateContainedURL(viaShortcut, in: ws, allowSymlinks: false) {
            // expected
        } else {
            XCTFail("Expected external symlink into workspace subdirectory to be rejected")
        }

        // '.' relative paths targeting workspace/directory root must be rejected
        XCTAssertEqual(
            LeafspanPathSecurity.validateRelativePath(".", in: ws),
            .failure(.escapesWorkspaceRoot(candidate: ".", root: ws.path))
        )
        XCTAssertEqual(
            LeafspanPathSecurity.validateRelativePath("./.", in: ws),
            .failure(.escapesWorkspaceRoot(candidate: "./.", root: ws.path))
        )
        XCTAssertEqual(
            LeafspanPathSecurity.validateRelativePath("sub/.", in: ws),
            .failure(.escapesWorkspaceRoot(candidate: "sub/.", root: ws.path))
        )
    }

    func testDL13WorkspaceUnlinkCleanupPreservesCanonicalDocuments() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-unlink-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let cacheDir = base.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = ws.appendingPathComponent("KeepMe.md")
        try "# Canonical".write(to: noteURL, atomically: true, encoding: .utf8)
        try Data(repeating: 0xAA, count: 512).write(to: cacheDir.appendingPathComponent("thumb.bin"))

        let suiteName = "leafspan.dl13.unlink.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let canonicalWS = ws.standardizedFileURL.resolvingSymlinksInPath()
        let wsID = LeafspanWorkspaceIdentity.computeID(for: canonicalWS)
        let studyKey = LeafspanWorkspacePreferenceCleanup.studyNotePrefix + canonicalWS.path + "/KeepMe.md"
        let sessionKey = LeafspanWorkspacePreferenceCleanup.sessionContextPrefix + wsID
        defaults.set("study-state", forKey: studyKey)
        defaults.set("session-state", forKey: sessionKey)

        var bookmarkRemoved = false
        var securityStopped = false
        var purgedIndex = false

        let receipt = LeafspanWorkspaceUnlinkCleaner.unlink(
            workspaceRoot: ws,
            defaults: defaults,
            cacheDirectories: [cacheDir],
            stopSecurityScope: { _ in securityStopped = true },
            removeBookmarkEntry: { _ in bookmarkRemoved = true },
            purgeDerivedIndex: { _ in
                purgedIndex = true
                return true
            }
        )

        XCTAssertTrue(receipt.canonicalFilesUntouched)
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))
        XCTAssertEqual(receipt.removedPreferenceKeysCount, 2)
        XCTAssertNil(defaults.object(forKey: studyKey))
        XCTAssertNil(defaults.object(forKey: sessionKey))
        XCTAssertEqual(receipt.reclaimedCacheBytes, 512)
        XCTAssertTrue(receipt.purgedDerivedIndex)
        XCTAssertTrue(receipt.stoppedSecurityScope)
        XCTAssertTrue(bookmarkRemoved)
        XCTAssertTrue(securityStopped)
        XCTAssertTrue(purgedIndex)
    }

    func testDL13UserDataBackupRestoreAndCompatibilityRollback() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-backup-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let backupDir = base.appendingPathComponent("backup", isDirectory: true)
        let restoreWS = base.appendingPathComponent("restored", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = ws.appendingPathComponent("Alpha.md")
        try "# Alpha\nBody".write(to: noteURL, atomically: true, encoding: .utf8)
        let derivedDB = ws.appendingPathComponent("knowledge.db")
        try Data(repeating: 0x11, count: 64).write(to: derivedDB)
        try "*.ignored\n".write(to: ws.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)
        try "skip".write(to: ws.appendingPathComponent("secret.ignored"), atomically: true, encoding: .utf8)

        let exportResult = try LeafspanPortableExportManager.exportBackup(
            from: ws,
            to: backupDir,
            appVersion: "1.0.0",
            coreSchemaVersion: 4,
            extraUserMetadata: ["favorites.json": Data("[]".utf8)]
        )
        let exportedPaths = Set(exportResult.manifest.entries.map(\.relativePath))
        XCTAssertTrue(exportedPaths.contains("Alpha.md"))
        XCTAssertTrue(exportedPaths.contains(".leafspan/favorites.json"))
        XCTAssertFalse(exportedPaths.contains("knowledge.db"))
        XCTAssertFalse(exportedPaths.contains("secret.ignored"))

        let restoreResult = try LeafspanPortableExportManager.restoreBackup(
            from: backupDir,
            to: restoreWS
        )
        XCTAssertEqual(restoreResult.conflictCount, 0)
        XCTAssertEqual(
            try String(contentsOf: restoreWS.appendingPathComponent("Alpha.md"), encoding: .utf8),
            "# Alpha\nBody"
        )

        // Modifying target file and restoring with .createConflictCopy preserves both
        try "# Alpha Modified".write(to: restoreWS.appendingPathComponent("Alpha.md"), atomically: true, encoding: .utf8)
        let conflictRestore = try LeafspanPortableExportManager.restoreBackup(
            from: backupDir,
            to: restoreWS,
            conflictPolicy: .createConflictCopy
        )
        XCTAssertEqual(conflictRestore.conflictCount, 1)
        XCTAssertEqual(conflictRestore.conflictURLs.count, 1)

        // Tampered payload fails SHA-256 verification
        let payloadNote = backupDir.appendingPathComponent("payload/Alpha.md")
        try "tampered".write(to: payloadNote, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: backupDir, to: restoreWS))

        // Version compatibility checks
        XCTAssertEqual(LeafspanCompatibilityMatrix.evaluate(dataVersion: 1), .compatible)
        XCTAssertEqual(
            LeafspanCompatibilityMatrix.evaluate(dataVersion: 1, minSupportedVersion: 1, currentVersion: 2),
            .requiresMigration(fromVersion: 1, toVersion: 2)
        )
        XCTAssertEqual(
            LeafspanCompatibilityMatrix.evaluate(dataVersion: 99, minSupportedVersion: 1, currentVersion: 1),
            .incompatibleTooNew(dataVersion: 99, maxSupportedVersion: 1)
        )

        // Unsafe '.' metadata key is rejected during backup export
        XCTAssertThrowsError(
            try LeafspanPortableExportManager.exportBackup(
                from: ws,
                to: base.appendingPathComponent("bad-export", isDirectory: true),
                appVersion: "1.0.0",
                coreSchemaVersion: 4,
                extraUserMetadata: [".": Data("bad".utf8)]
            )
        )
    }

    func testDL13BackupRestoreRejectsDuplicateEntriesByteCountMismatchAndDirectoryEntries() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-backup-guard-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let backupDir = base.appendingPathComponent("backup", isDirectory: true)
        let restoreWS = base.appendingPathComponent("restored", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = ws.appendingPathComponent("Alpha.md")
        try "# Alpha".write(to: noteURL, atomically: true, encoding: .utf8)

        let exportResult = try LeafspanPortableExportManager.exportBackup(
            from: ws,
            to: backupDir,
            appVersion: "1.0.0",
            coreSchemaVersion: 4
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        // 1. Duplicate relativePath in manifest must fail with invalidManifest
        let firstEntry = try XCTUnwrap(exportResult.manifest.entries.first)
        let dupManifest = LeafspanUserDataBackupManifest(
            formatVersion: exportResult.manifest.formatVersion,
            appVersion: exportResult.manifest.appVersion,
            coreSchemaVersion: exportResult.manifest.coreSchemaVersion,
            createdAt: exportResult.manifest.createdAt,
            workspaceFingerprint: exportResult.manifest.workspaceFingerprint,
            entries: [firstEntry, firstEntry]
        )
        try encoder.encode(dupManifest).write(to: exportResult.manifestURL, options: [.atomic])
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: backupDir, to: restoreWS)) { error in
            XCTAssertEqual(error as? LeafspanBackupError, .invalidManifest)
        }

        // 2. Mismatched byteCount (even if sha256 matches) must fail with checksumMismatch
        let badCountEntry = LeafspanBackupManifestEntry(
            relativePath: firstEntry.relativePath,
            sha256: firstEntry.sha256,
            byteCount: firstEntry.byteCount + 1,
            category: firstEntry.category
        )
        let badCountManifest = LeafspanUserDataBackupManifest(
            formatVersion: exportResult.manifest.formatVersion,
            appVersion: exportResult.manifest.appVersion,
            coreSchemaVersion: exportResult.manifest.coreSchemaVersion,
            createdAt: exportResult.manifest.createdAt,
            workspaceFingerprint: exportResult.manifest.workspaceFingerprint,
            entries: [badCountEntry]
        )
        try encoder.encode(badCountManifest).write(to: exportResult.manifestURL, options: [.atomic])
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: backupDir, to: restoreWS)) { error in
            XCTAssertEqual(error as? LeafspanBackupError, .checksumMismatch(relativePath: firstEntry.relativePath))
        }

        // 3. Manifest entry targeting a directory in payload must fail with missingPayloadFile
        try fm.createDirectory(at: backupDir.appendingPathComponent("payload/dir-entry", isDirectory: true), withIntermediateDirectories: true)
        let dirEntry = LeafspanBackupManifestEntry(
            relativePath: "dir-entry",
            sha256: firstEntry.sha256,
            byteCount: 0,
            category: .attachment
        )
        let dirManifest = LeafspanUserDataBackupManifest(
            formatVersion: exportResult.manifest.formatVersion,
            appVersion: exportResult.manifest.appVersion,
            coreSchemaVersion: exportResult.manifest.coreSchemaVersion,
            createdAt: exportResult.manifest.createdAt,
            workspaceFingerprint: exportResult.manifest.workspaceFingerprint,
            entries: [dirEntry]
        )
        try encoder.encode(dirManifest).write(to: exportResult.manifestURL, options: [.atomic])
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: backupDir, to: restoreWS)) { error in
            XCTAssertEqual(error as? LeafspanBackupError, .missingPayloadFile(relativePath: "dir-entry"))
        }
    }

    func testDL13BackupExportSkipsCloudPlaceholdersAndSelfDestinationAndRestoreProtectsEvictedAndSymlinkTargets() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-backup-cloud-\(UUID().uuidString)", isDirectory: true)
        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let nestedBackupDir = ws.appendingPathComponent("backups/export", isDirectory: true)
        let restoreWS = base.appendingPathComponent("restored", isDirectory: true)
        let outsideDir = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        try fm.createDirectory(at: restoreWS, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteURL = ws.appendingPathComponent("Alpha.md")
        try "# Alpha\nMaterialized".write(to: noteURL, atomically: true, encoding: .utf8)
        let evictedStub = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: ws.appendingPathComponent("Evicted.md"))
        try Data("bplist00_evicted_stub".utf8).write(to: evictedStub, options: .atomic)

        // Exporting into a directory inside the workspace must not recurse into itself or include .icloud stubs.
        let exportResult = try LeafspanPortableExportManager.exportBackup(
            from: ws,
            to: nestedBackupDir,
            appVersion: "1.0.0",
            coreSchemaVersion: 4
        )
        let exportedPaths = Set(exportResult.manifest.entries.map(\.relativePath))
        XCTAssertEqual(exportedPaths, ["Alpha.md"])

        // Restoring into a workspace where Alpha.md is evicted in iCloud must respect .skipExisting and .createConflictCopy.
        let destAlpha = restoreWS.appendingPathComponent("Alpha.md")
        let destPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: destAlpha)
        try Data("bplist00_dest_evicted".utf8).write(to: destPlaceholder, options: .atomic)

        let skipped = try LeafspanPortableExportManager.restoreBackup(
            from: nestedBackupDir,
            to: restoreWS,
            conflictPolicy: .skipExisting
        )
        XCTAssertEqual(skipped.skippedCount, 1)
        XCTAssertEqual(skipped.restoredCount, 0)
        XCTAssertFalse(fm.fileExists(atPath: destAlpha.path))

        let conflicted = try LeafspanPortableExportManager.restoreBackup(
            from: nestedBackupDir,
            to: restoreWS,
            conflictPolicy: .createConflictCopy,
            now: Date(timeIntervalSince1970: 1_766_401_000)
        )
        XCTAssertEqual(conflicted.conflictCount, 1)
        XCTAssertEqual(conflicted.conflictURLs.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: destAlpha.path))
        XCTAssertEqual(try String(contentsOf: conflicted.conflictURLs[0], encoding: .utf8), "# Alpha\nMaterialized")

        // UTF-8 BOM manifest.json should still decode cleanly.
        let originalManifestData = try Data(contentsOf: exportResult.manifestURL)
        let bomManifestData = Data([0xEF, 0xBB, 0xBF]) + originalManifestData
        try bomManifestData.write(to: exportResult.manifestURL, options: .atomic)
        let bomTarget = base.appendingPathComponent("restored-bom", isDirectory: true)
        let bomRestore = try LeafspanPortableExportManager.restoreBackup(from: nestedBackupDir, to: bomTarget)
        XCTAssertEqual(bomRestore.restoredCount, 1)
        XCTAssertEqual(try String(contentsOf: bomTarget.appendingPathComponent("Alpha.md"), encoding: .utf8), "# Alpha\nMaterialized")

        // Untrimmed whitespace relativePath in manifest must be rejected as unsafePath.
        let entry = try XCTUnwrap(exportResult.manifest.entries.first)
        let whitespaceEntry = LeafspanBackupManifestEntry(
            relativePath: " \(entry.relativePath) ",
            sha256: entry.sha256,
            byteCount: entry.byteCount,
            category: entry.category
        )
        let whitespaceManifest = LeafspanUserDataBackupManifest(
            formatVersion: exportResult.manifest.formatVersion,
            appVersion: exportResult.manifest.appVersion,
            coreSchemaVersion: exportResult.manifest.coreSchemaVersion,
            createdAt: exportResult.manifest.createdAt,
            workspaceFingerprint: exportResult.manifest.workspaceFingerprint,
            entries: [whitespaceEntry]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(whitespaceManifest).write(to: exportResult.manifestURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: nestedBackupDir, to: bomTarget)) { error in
            XCTAssertEqual(error as? LeafspanBackupError, .unsafePath(" \(entry.relativePath) "))
        }

        // Symlinked payload/ or manifest.json inside backup directory must be rejected.
        let symlinkBackup = base.appendingPathComponent("symlink-backup", isDirectory: true)
        try fm.createDirectory(at: symlinkBackup, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: symlinkBackup.appendingPathComponent("manifest.json"), withDestinationURL: exportResult.manifestURL)
        try fm.createSymbolicLink(at: symlinkBackup.appendingPathComponent("payload"), withDestinationURL: outsideDir)
        XCTAssertThrowsError(try LeafspanPortableExportManager.restoreBackup(from: symlinkBackup, to: bomTarget)) { error in
            XCTAssertEqual(error as? LeafspanBackupError, .unsafePath("manifest.json"))
        }
    }

    func testDL13EncodingLineEndingsAndIgnoreRules() throws {
        // UTF-8 BOM + CRLF round-trip
        let crlfBytes = Data([0xEF, 0xBB, 0xBF]) + Data("line1\r\nline2\r\n".utf8)
        let decoded = try LeafspanTextEncodingPolicy.decode(crlfBytes).get()
        XCTAssertEqual(decoded.encoding, .utf8BOM)
        XCTAssertEqual(decoded.originalLineEnding, .crlf)
        XCTAssertEqual(decoded.textNormalizedLF, "line1\nline2\n")

        let reencoded = LeafspanTextEncodingPolicy.encode(
            decoded.textNormalizedLF,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        XCTAssertEqual(reencoded, crlfBytes)

        // Binary data with null byte rejected
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0x41, 0x00, 0x42])),
            .failure(.binaryDataDetected)
        )

        // Ignore rules with negation and directory match
        let rules = LeafspanIgnoreRules.parse("""
        # comment
        *.tmp
        !keep.tmp
        drafts/
        """)
        XCTAssertTrue(rules.isIgnored(relativePath: "scratch.tmp", isDirectory: false))
        XCTAssertFalse(rules.isIgnored(relativePath: "keep.tmp", isDirectory: false))
        XCTAssertTrue(rules.isIgnored(relativePath: "drafts", isDirectory: true))
        XCTAssertFalse(rules.isIgnored(relativePath: "drafts", isDirectory: false))
        XCTAssertTrue(rules.isIgnored(relativePath: "drafts/note.md", isDirectory: false))
        XCTAssertTrue(rules.isIgnored(relativePath: "./drafts//sub/note.md", isDirectory: false))
    }

    func testDL13IgnoreRulesLoadGuardsSymlinksPlaceholdersAndUTF16DecodeRejectsOddOrNulData() throws {
        // Odd-byte UTF-16 payloads and UTF-32/NUL-containing UTF-16 payloads are rejected safely
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFF, 0xFE, 0x41])),
            .failure(.unsupportedEncoding)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFE, 0xFF, 0x00, 0x41, 0x00])),
            .failure(.unsupportedEncoding)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00])),
            .failure(.binaryDataDetected)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decode(Data([0xFE, 0xFF, 0x00, 0x00])),
            .failure(.binaryDataDetected)
        )

        // Valid UTF-16LE with CJK/emoji still round-trips cleanly
        let utf16Encoded = LeafspanTextEncodingPolicy.encode("中文 🌱\nline2", preservingLineEnding: .crlf, encoding: .utf16LittleEndian)
        let utf16Decoded = try LeafspanTextEncodingPolicy.decode(utf16Encoded).get()
        XCTAssertEqual(utf16Decoded.encoding, .utf16LittleEndian)
        XCTAssertEqual(utf16Decoded.originalLineEnding, .crlf)
        XCTAssertEqual(utf16Decoded.textNormalizedLF, "中文 🌱\nline2")

        // Prefix decoding survives truncated UTF-8 CJK, UTF-8 BOM, odd UTF-16LE/BE, and split surrogate pairs
        let utf8Prefix = try LeafspanTextEncodingPolicy.decodePrefix(Data("第一行笔记正文".utf8).dropLast(1)).get()
        XCTAssertEqual(utf8Prefix.textNormalizedLF, "第一行笔记正")

        let bomPrefixData = LeafspanTextEncodingPolicy.encode("标题\r\n正文", preservingLineEnding: .crlf, encoding: .utf8BOM).dropLast(2)
        let bomPrefix = try LeafspanTextEncodingPolicy.decodePrefix(Data(bomPrefixData)).get()
        XCTAssertEqual(bomPrefix.encoding, .utf8BOM)
        XCTAssertEqual(bomPrefix.textNormalizedLF, "标题\n正")

        let leWithEmoji = LeafspanTextEncodingPolicy.encode("笔记🌱", preservingLineEnding: .crlf, encoding: .utf16LittleEndian)
        // Cut 1 byte (splits low surrogate) and 3 bytes (cuts into high surrogate)
        XCTAssertEqual(try LeafspanTextEncodingPolicy.decodePrefix(Data(leWithEmoji.dropLast(1))).get().textNormalizedLF, "笔记")
        XCTAssertEqual(try LeafspanTextEncodingPolicy.decodePrefix(Data(leWithEmoji.dropLast(3))).get().textNormalizedLF, "笔记")

        let beText = LeafspanTextEncodingPolicy.encode("Hello 世界\r\nLine2", preservingLineEnding: .crlf, encoding: .utf16BigEndian)
        XCTAssertEqual(try LeafspanTextEncodingPolicy.decodePrefix(Data(beText.dropLast(1))).get().textNormalizedLF, "Hello 世界\nLine")

        // Binary / UTF-32 NUL data is still rejected by decodePrefix
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00])),
            .failure(.binaryDataDetected)
        )
        XCTAssertEqual(
            LeafspanTextEncodingPolicy.decodePrefix(Data([0x41, 0x00, 0x42])),
            .failure(.binaryDataDetected)
        )

        let fm = FileManager.default
        let tempBase = fm.temporaryDirectory.appendingPathComponent("leafspan-dl13-ignore-\(UUID().uuidString)", isDirectory: true)
        let workspace = tempBase.appendingPathComponent("workspace", isDirectory: true)
        let externalSecret = tempBase.appendingPathComponent("external-ignore.txt")
        let symlinkWorkspace = tempBase.appendingPathComponent("workspace-link", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempBase) }

        try Data("*.secret\n".utf8).write(to: externalSecret)

        // 1. Symlinked .leafspanignore escaping workspace is ignored safely
        let ignoreURL = workspace.appendingPathComponent(".leafspanignore")
        try fm.createSymbolicLink(at: ignoreURL, withDestinationURL: externalSecret)
        let symlinkRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: workspace, fileManager: fm)
        XCTAssertTrue(symlinkRules.rules.isEmpty)
        XCTAssertFalse(symlinkRules.isIgnored(relativePath: "note.secret", isDirectory: false))
        try fm.removeItem(at: ignoreURL)

        // 2. Evicted hidden iCloud placeholder for .leafspanignore returns .default without downloading
        let placeholderURL = workspace.appendingPathComponent("..leafspanignore.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL)
        let evictedRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: workspace, fileManager: fm)
        XCTAssertTrue(evictedRules.rules.isEmpty)
        try fm.removeItem(at: placeholderURL)

        // 3. UTF-16LE CRLF .leafspanignore loaded via symlinked workspace root propagates directory rules
        try fm.createSymbolicLink(at: symlinkWorkspace, withDestinationURL: workspace)
        let ignoreContent = "drafts/\n/private_root\n!/keep.tmp\n"
        let ignoreData = LeafspanTextEncodingPolicy.encode(
            ignoreContent,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try ignoreData.write(to: ignoreURL)

        let loaded = LeafspanIgnoreRules.load(fromWorkspaceRoot: symlinkWorkspace, fileManager: fm)
        XCTAssertTrue(loaded.isIgnored(relativePath: "drafts/sub/note.md", isDirectory: false))
        XCTAssertTrue(loaded.isIgnored(relativePath: "private_root/secret.md", isDirectory: false))
        XCTAssertFalse(loaded.isIgnored(relativePath: "nested/private_root/ok.md", isDirectory: false))
        XCTAssertFalse(loaded.isIgnored(relativePath: "drafts", isDirectory: false))
    }

    func testDL14PDFContentAndOCRIndependentScope() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl14-pdf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("scan.pdf")
        try Data("%PDF-1.4 mock".utf8).write(to: pdfURL)

        // Disabled scope keeps metadata-only and does not extract PDF text
        let disabled = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: root,
            policy: .disabled,
            nativePageProvider: { _, _ in (2, ["Native page 1", ""]) }
        )
        XCTAssertEqual(disabled.indexStatus, .disabledMetadataOnly)
        XCTAssertNil(disabled.text)

        // Dataless cloud placeholder must be skipped safely
        let dataless = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: root,
            policy: .nativeAndOCR,
            isDataless: true
        )
        XCTAssertEqual(dataless.indexStatus, .skippedDataless)
        XCTAssertNil(dataless.text)

        // Native + OCR independent scope extracts native pages and OCRs only sparse pages
        let ocrResult = LeafspanPDFContentExtractor.extract(
            from: pdfURL,
            workspaceRoot: root,
            policy: LeafspanPDFContentScopePolicy(
                enabled: true,
                indexNativeText: true,
                ocrEnabled: true,
                maxPagesPerDocument: 5,
                ocrMaxPagesPerDocument: 2,
                ocrMinimumNativeCharsPerPage: 10
            ),
            nativePageProvider: { _, _ in (2, ["足够长的原生PDF第一页正文内容", "短"]) },
            ocrPageHandler: { _, pageIndex, _ in
                pageIndex == 1 ? "第二页扫描件OCR识别文本" : nil
            }
        )
        XCTAssertEqual(ocrResult.indexStatus, .indexedOCR)
        XCTAssertEqual(ocrResult.nativePagesExtracted, 1)
        XCTAssertEqual(ocrResult.ocrPagesProcessed, 1)
        XCTAssertTrue(ocrResult.text?.contains("足够长的原生PDF第一页正文内容") == true)
        XCTAssertTrue(ocrResult.text?.contains("第二页扫描件OCR识别文本") == true)
    }

    func testDL14PDFContentExtractorRejectsSymlinksEvictedPlaceholdersAndEmptyPDFs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl14-pdf-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let outsideRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl14-pdf-outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideRoot) }

        let realPDF = outsideRoot.appendingPathComponent("real.pdf")
        try Data("%PDF-1.4 real content".utf8).write(to: realPDF)

        // 1. Symlink rejected both with workspaceRoot == nil and with workspaceRoot != nil.
        final class CallFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func mark() { lock.lock(); value = true; lock.unlock() }
            var called: Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let providerFlag = CallFlag()

        let symlinkInside = root.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkInside, withDestinationURL: realPDF)
        let symlinkNoRoot = LeafspanPDFContentExtractor.extract(
            from: symlinkInside,
            workspaceRoot: nil,
            policy: .nativeAndOCR,
            nativePageProvider: { _, _ in
                providerFlag.mark()
                return (1, ["Should not be read"])
            }
        )
        XCTAssertEqual(symlinkNoRoot.indexStatus, .skippedUnsafePath)
        XCTAssertNil(symlinkNoRoot.text)
        XCTAssertFalse(providerFlag.called)

        let symlinkWithRoot = LeafspanPDFContentExtractor.extract(
            from: symlinkInside,
            workspaceRoot: root,
            policy: .nativeAndOCR,
            nativePageProvider: { _, _ in
                providerFlag.mark()
                return (1, ["Should not be read"])
            }
        )
        XCTAssertEqual(symlinkWithRoot.indexStatus, .skippedUnsafePath)
        XCTAssertNil(symlinkWithRoot.text)
        XCTAssertFalse(providerFlag.called)

        // 2. Evicted .icloud placeholder detected even when caller passes default isDataless: false.
        let evictedTarget = root.appendingPathComponent("cloud-only.pdf")
        let evictedPlaceholder = root.appendingPathComponent(".cloud-only.pdf.icloud")
        try Data("bplist00".utf8).write(to: evictedPlaceholder)
        let evictedResult = LeafspanPDFContentExtractor.extract(
            from: evictedTarget,
            workspaceRoot: root,
            policy: .nativeAndOCR,
            isDataless: false,
            nativePageProvider: { _, _ in
                providerFlag.mark()
                return (1, ["Should not be read"])
            }
        )
        XCTAssertEqual(evictedResult.indexStatus, .skippedDataless)
        XCTAssertNil(evictedResult.text)
        XCTAssertFalse(providerFlag.called)

        // 3. 0-byte empty PDF and directory masquerading as .pdf are skipped safely.
        let emptyPDF = root.appendingPathComponent("empty.pdf")
        try Data().write(to: emptyPDF)
        let emptyResult = LeafspanPDFContentExtractor.extract(
            from: emptyPDF,
            workspaceRoot: root,
            policy: .nativeAndOCR,
            nativePageProvider: { _, _ in
                providerFlag.mark()
                return (1, ["Should not be read"])
            }
        )
        XCTAssertEqual(emptyResult.indexStatus, .noExtractableTextMetadataOnly)
        XCTAssertNil(emptyResult.text)
        XCTAssertEqual(emptyResult.pageCount, 0)
        XCTAssertFalse(providerFlag.called)

        let dirPDF = root.appendingPathComponent("folder.pdf")
        try FileManager.default.createDirectory(at: dirPDF, withIntermediateDirectories: true)
        let dirResult = LeafspanPDFContentExtractor.extract(
            from: dirPDF,
            workspaceRoot: root,
            policy: .nativeAndOCR,
            nativePageProvider: { _, _ in
                providerFlag.mark()
                return (1, ["Should not be read"])
            }
        )
        XCTAssertEqual(dirResult.indexStatus, .noExtractableTextMetadataOnly)
        XCTAssertNil(dirResult.text)
        XCTAssertFalse(providerFlag.called)

        // 4. Valid standalone regular PDF without workspaceRoot still extracts cleanly.
        let standaloneResult = LeafspanPDFContentExtractor.extract(
            from: realPDF,
            workspaceRoot: nil,
            policy: .nativeOnly,
            nativePageProvider: { _, _ in (1, ["Standalone PDF body"]) }
        )
        XCTAssertEqual(standaloneResult.indexStatus, .indexedNative)
        XCTAssertEqual(standaloneResult.nativePagesExtracted, 1)
        XCTAssertTrue(standaloneResult.text?.contains("Standalone PDF body") == true)
    }

    func testDL14ChineseWordSegmentationAndWorkspaceSearch() throws {
        let tokens = LeafspanChineseTokenizer.tokenize("数据库索引优化", includeBigramsForCompoundHan: false)
        XCTAssertTrue(tokens.contains("数据库"))
        XCTAssertTrue(tokens.contains("索引") || tokens.contains("优化"))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl14-zh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("tuning.md")
        try "今天整理了数据库的索引需要全面优化的方案。".write(to: noteURL, atomically: true, encoding: .utf8)

        let entries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: noteURL, kind: .markdown)
        ])
        let result = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "数据库索引优化"
        )
        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.hits.first?.uri, noteURL.path)

        let studyNoteURL = root.appendingPathComponent("学习笔记.md")
        let studyPlanURL = root.appendingPathComponent("学习计划.md")
        let chapter1URL = root.appendingPathComponent("第1章.md")
        let chapter2URL = root.appendingPathComponent("第2章.md")
        let planAURL = root.appendingPathComponent("方案A.md")
        let planBURL = root.appendingPathComponent("方案B.md")
        let cppURL = root.appendingPathComponent("CppGuide.md")
        let pythonURL = root.appendingPathComponent("PythonGuide.md")
        try "今天整理了学习笔记。".write(to: studyNoteURL, atomically: true, encoding: .utf8)
        try "今天制定了学习计划。".write(to: studyPlanURL, atomically: true, encoding: .utf8)
        try "第 1 章 导论".write(to: chapter1URL, atomically: true, encoding: .utf8)
        try "第 2 章 进阶".write(to: chapter2URL, atomically: true, encoding: .utf8)
        try "架构方案 A 细节".write(to: planAURL, atomically: true, encoding: .utf8)
        try "架构方案 B 细节".write(to: planBURL, atomically: true, encoding: .utf8)
        try "C++ 教程：内存模型".write(to: cppURL, atomically: true, encoding: .utf8)
        try "Python 教程：装饰器".write(to: pythonURL, atomically: true, encoding: .utf8)

        let mixedEntries = LeafspanSearchEntry.entries(from: [
            LeafspanDocument(url: studyNoteURL, kind: .markdown),
            LeafspanDocument(url: studyPlanURL, kind: .markdown),
            LeafspanDocument(url: chapter1URL, kind: .markdown),
            LeafspanDocument(url: chapter2URL, kind: .markdown),
            LeafspanDocument(url: planAURL, kind: .markdown),
            LeafspanDocument(url: planBURL, kind: .markdown),
            LeafspanDocument(url: cppURL, kind: .markdown),
            LeafspanDocument(url: pythonURL, kind: .markdown),
        ])

        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "学习笔记").hits.map(\.uri),
            [studyNoteURL.path]
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "学习 笔记").hits.map(\.uri),
            [studyNoteURL.path]
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "第 1 章").hits.map(\.uri),
            [chapter1URL.path]
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "第1章").hits.map(\.uri),
            [chapter1URL.path]
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "方案 A").hits.map(\.uri),
            [planAURL.path]
        )
        XCTAssertEqual(
            LeafspanWorkspaceSearch.search(entries: mixedEntries, root: root, query: "C++ 教程").hits.map(\.uri),
            [cppURL.path]
        )
    }

    func testDL14IncrementalBacklinks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-dl14-backlinks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let targetURL = root.appendingPathComponent("Target.md")
        let noteA = root.appendingPathComponent("NoteA.md")
        let noteB = root.appendingPathComponent("NoteB.md")
        try "# Target".write(to: targetURL, atomically: true, encoding: .utf8)
        try "See [[Target]] for details.".write(to: noteA, atomically: true, encoding: .utf8)
        try "Unrelated note.".write(to: noteB, atomically: true, encoding: .utf8)

        let stampA1 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 25)
        let stampB1 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 15)
        let stampT1 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 8)

        let index = LeafspanIncrementalBacklinkIndex()
        let r1 = index.reconcile(files: [(targetURL, stampT1), (noteA, stampA1), (noteB, stampB1)])
        XCTAssertEqual(r1.parsedCount, 3)
        XCTAssertEqual(r1.skippedUnchangedCount, 0)

        let targetDoc = LeafspanDocument(url: targetURL, kind: .markdown)
        XCTAssertEqual(index.candidateSources(forTarget: targetDoc.url), [noteA.standardizedFileURL.path])

        // Reconcile again with identical stamps -> 0 re-parses
        let r2 = index.reconcile(files: [(targetURL, stampT1), (noteA, stampA1), (noteB, stampB1)])
        XCTAssertEqual(r2.parsedCount, 0)
        XCTAssertEqual(r2.skippedUnchangedCount, 3)

        // Incrementally update NoteB to link Target.md
        try "Now links [target](Target.md).".write(to: noteB, atomically: true, encoding: .utf8)
        let stampB2 = LeafspanFileStamp(modifiedTimeInterval: 200, fileSize: 30)
        index.updateFile(source: noteB, stamp: stampB2, content: "Now links [target](Target.md).")
        XCTAssertEqual(
            index.candidateSources(forTarget: targetDoc.url),
            [noteA.standardizedFileURL.path, noteB.standardizedFileURL.path]
        )

        // Incrementally remove NoteA
        index.removeFile(source: noteA)
        XCTAssertEqual(index.candidateSources(forTarget: targetDoc.url), [noteB.standardizedFileURL.path])
    }

    func testIncrementalBacklinkIndexHandlesParensAnglesTitlesAndIsolatesCodeFrontmatter() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-backlink-edge-\(UUID().uuidString)", isDirectory: true)
        let subDir = root.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let targetURL = subDir.appendingPathComponent("Spec (v2).md")
        let angleLinkNote = root.appendingPathComponent("AngleLink.md")
        let parenTitleNote = root.appendingPathComponent("ParenTitle.md")
        let codeAndFrontmatterOnly = root.appendingPathComponent("CodeAndFrontmatterOnly.md")

        try "# Spec (v2)".write(to: targetURL, atomically: true, encoding: .utf8)

        let angleBody = "See [Spec](<Notes/Spec (v2).md#overview> \"Overview\") for details."
        let parenWithRealName = "Read [V2](Notes/Spec%20(v2).md#sec \"Title\")."
        let isolatedBody = [
            "\u{FEFF}---",
            "related: \"[[Spec (v2)]]\"",
            "---",
            "````markdown",
            "```md",
            "[[Spec (v2)]]",
            "[Fake](Notes/Spec%20(v2).md)",
            "```",
            "````",
            "Inline ``[[Spec (v2)]]`` and `[Fake](<Notes/Spec (v2).md>)` and \\[[Spec (v2)]] and [Mail](mailto:Spec%20(v2).md) and [Anchor](#Spec)."
        ].joined(separator: "\r\n")

        try angleBody.write(to: angleLinkNote, atomically: true, encoding: .utf8)
        try parenWithRealName.write(to: parenTitleNote, atomically: true, encoding: .utf8)
        try isolatedBody.write(to: codeAndFrontmatterOnly, atomically: true, encoding: .utf8)

        let stamp1 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: Int64(angleBody.utf8.count))
        let stamp2 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: Int64(parenWithRealName.utf8.count))
        let stamp3 = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: Int64(isolatedBody.utf8.count))
        let stampT = LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 11)

        let index = LeafspanIncrementalBacklinkIndex()
        _ = index.reconcile(files: [
            (targetURL, stampT),
            (angleLinkNote, stamp1),
            (parenTitleNote, stamp2),
            (codeAndFrontmatterOnly, stamp3)
        ])

        XCTAssertEqual(
            index.candidateSources(forTarget: targetURL),
            [angleLinkNote.standardizedFileURL.path, parenTitleNote.standardizedFileURL.path]
        )

        // Balanced parentheses without spaces (e.g. Spec_(v2).md) must also not truncate at `)`.
        let underscoreParenTarget = subDir.appendingPathComponent("Spec_(v2).md")
        let underscoreKeys = LeafspanIncrementalBacklinkIndex.extractTargetKeys(
            from: "Check [Spec](Notes/Spec_(v2).md#part-1)."
        )
        XCTAssertTrue(underscoreKeys.contains("spec_(v2).md"))
        XCTAssertTrue(underscoreKeys.contains("spec_(v2)"))
        let underscoreIndex = LeafspanIncrementalBacklinkIndex()
        underscoreIndex.updateFile(
            source: parenTitleNote,
            stamp: stamp2,
            content: "Check [Spec](Notes/Spec_(v2).md#part-1)."
        )
        XCTAssertEqual(
            underscoreIndex.candidateSources(forTarget: underscoreParenTarget),
            [parenTitleNote.standardizedFileURL.path]
        )
    }

    func testIncrementalBacklinkIndexReconcileSupportsUTF16AndSkipsSymlinksSafely() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("leafspan-backlink-utf16-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory
            .appendingPathComponent("leafspan-backlink-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let targetURL = root.appendingPathComponent("Target.md")
        let utf16LENote = root.appendingPathComponent("UTF16LE.md")
        let utf16BENote = root.appendingPathComponent("UTF16BE.md")
        let outsideNote = outside.appendingPathComponent("Outside.md")
        let symlinkNote = root.appendingPathComponent("Escape.md")

        try "# Target".write(to: targetURL, atomically: true, encoding: .utf8)
        let leData = LeafspanTextEncodingPolicy.encode("See [[Target]] in UTF-16LE", encoding: .utf16LittleEndian)
        let beData = LeafspanTextEncodingPolicy.encode("See [[Target]] in UTF-16BE", encoding: .utf16BigEndian)
        try leData.write(to: utf16LENote)
        try beData.write(to: utf16BENote)
        try "See [[Target]] outside".write(to: outsideNote, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideNote)

        let index = LeafspanIncrementalBacklinkIndex()
        let stats = index.reconcile(files: [
            (targetURL, LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 8)),
            (utf16LENote, LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: Int64(leData.count))),
            (utf16BENote, LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: Int64(beData.count))),
            (symlinkNote, LeafspanFileStamp(modifiedTimeInterval: 100, fileSize: 22))
        ])

        XCTAssertEqual(stats.parsedCount, 3)
        XCTAssertEqual(
            index.candidateSources(forTarget: targetURL),
            [utf16LENote.standardizedFileURL.path, utf16BENote.standardizedFileURL.path]
        )
    }

    func testAttachmentAuditorHandlesBalancedParensCodeIsolationBOMCRLFAndWorkspaceBoundary() throws {
        let fm = FileManager.default
        let tempBase = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachEdge-\(UUID().uuidString)", isDirectory: true)
        let root = tempBase.appendingPathComponent("Vault", isDirectory: true)
        let outside = tempBase.appendingPathComponent("Outside", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempBase) }

        let parenImg = attDir.appendingPathComponent("diagram(v2).png")
        let spaceParenImg = attDir.appendingPathComponent("Screenshot (1).png")
        let nestedBadgeImg = attDir.appendingPathComponent("thumb(small).png")
        let fullSpecPDF = attDir.appendingPathComponent("spec(2026).pdf")
        let heroImg = attDir.appendingPathComponent("hero (1).png")
        let realOrphan = attDir.appendingPathComponent("code-only-orphan.png")
        let outsideSecret = outside.appendingPathComponent("secret.png")

        for url in [parenImg, spaceParenImg, nestedBadgeImg, fullSpecPDF, heroImg, realOrphan, outsideSecret] {
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
        }

        let noteLines = [
            "\u{FEFF}# Edge Cases",
            "![Diagram](attachments/diagram(v2).png \"V2\")",
            "![Shot](<attachments/Screenshot (1).png>)",
            "[![Alt [v2]](attachments/thumb(small).png)](attachments/spec(2026).pdf)",
            "![Hero][hero-ref]",
            "[hero-ref]: <attachments/hero (1).png> \"Hero\"",
            "````markdown",
            "```md",
            "![Fake](attachments/code-only-orphan.png)",
            "![[code-only-orphan.png]]",
            "<img src=\"attachments/code-only-orphan.png\" />",
            "[fake]: attachments/missing-in-code.png",
            "```",
            "````",
            "Inline ``![fake](attachments/code-only-orphan.png)`` and `![[code-only-orphan.png]]` and `<img src=\"attachments/code-only-orphan.png\">`.",
            "Escaped \\[not-a-link\\](attachments/code-only-orphan.png), \\[[code-only-orphan.png]], and !\\[\\[code-only-orphan.png]].",
            "![Outside](../Outside/secret.png)",
            "![[../Outside/secret.png]]"
        ]
        let crlfContent = noteLines.joined(separator: "\r\n")
        try crlfContent.write(to: root.appendingPathComponent("Edges.md"), atomically: true, encoding: .utf8)

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedAttachments, 6)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["attachments/code-only-orphan.png"])
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/diagram(v2).png"),
            ["Edges.md"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/Screenshot (1).png"),
            ["Edges.md"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/thumb(small).png"),
            ["Edges.md"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/spec(2026).pdf"),
            ["Edges.md"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/hero (1).png"),
            ["Edges.md"]
        )
        let brokenTargets = Set(report.referenceGraph.brokenReferences.map(\.rawTarget))
        XCTAssertEqual(brokenTargets, Set(["../Outside/secret.png"]))
        XCTAssertTrue(report.referenceGraph.brokenReferences.allSatisfy { $0.targetRelativePath == nil })
    }

    func testAttachmentAuditorDecodesUTF16AndBOMNotesWithoutFalseOrphans() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachUTF16-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let leImg = attDir.appendingPathComponent("le-diagram.png")
        let bePdf = attDir.appendingPathComponent("be-guide.pdf")
        let realOrphan = attDir.appendingPathComponent("real-orphan.png")
        for url in [leImg, bePdf, realOrphan] {
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
        }

        let leData = LeafspanTextEncodingPolicy.encode(
            "# UTF16 LE\n![Diagram](attachments/le-diagram.png)\n",
            preservingLineEnding: .cr,
            encoding: .utf16LittleEndian
        )
        try leData.write(to: root.appendingPathComponent("NoteLE.md"))

        let beData = LeafspanTextEncodingPolicy.encode(
            "# UTF16 BE\n[[attachments/be-guide.pdf]]\n",
            preservingLineEnding: .crlf,
            encoding: .utf16BigEndian
        )
        try beData.write(to: root.appendingPathComponent("NoteBE.md"))

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedNotes, 2)
        XCTAssertEqual(report.scannedAttachments, 3)
        XCTAssertFalse(report.isCloudAuditIncomplete)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["attachments/real-orphan.png"])
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/le-diagram.png"),
            ["NoteLE.md"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/be-guide.pdf"),
            ["NoteBE.md"]
        )
    }

    func testAttachmentAuditorSuppressesOrphansWhenEvictedCloudPlaceholderExists() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachCloud-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        let bundleDir = root.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("referenced-by-evicted.png"))
        try Data("icloud-placeholder".utf8).write(to: root.appendingPathComponent(".Evicted.md.icloud"))
        try Data("icloud-sidecar".utf8).write(to: sidecarDir.appendingPathComponent(".pdf-annotations.json.icloud"))
        try Data("icloud-bundle".utf8).write(to: bundleDir.appendingPathComponent(".document.json.icloud"))

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedAttachments, 1)
        XCTAssertEqual(report.skippedCloudPlaceholderCount, 3)
        XCTAssertTrue(report.isCloudAuditIncomplete)
        XCTAssertTrue(report.orphanedAttachments.isEmpty)
    }

    func testAttachmentAuditorRespectsLeafspanIgnoreAndDefaultIgnoredDirectories() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachIgnore-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let nodeModules = root.appendingPathComponent("node_modules/pkg", isDirectory: true)
        let drafts = root.appendingPathComponent("drafts", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try fm.createDirectory(at: drafts, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try "drafts/\n".write(to: root.appendingPathComponent(".leafspanignore"), atomically: true, encoding: .utf8)
        try Data([1, 2]).write(to: nodeModules.appendingPathComponent("icon.png"))
        try Data([3, 4]).write(to: drafts.appendingPathComponent("ignored.png"))
        try "# Ignored".write(to: drafts.appendingPathComponent("Draft.md"), atomically: true, encoding: .utf8)
        try Data([5, 6]).write(to: attDir.appendingPathComponent("real-orphan.png"))

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedNotes, 0)
        XCTAssertEqual(report.scannedAttachments, 1)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["attachments/real-orphan.png"])
    }

    func testAttachmentAuditorRejectsSymlinkedFoldersAndEscapingBundleSidecars() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachSym-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let bundleDir = root.appendingPathComponent("Board.leafnote", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try Data([1, 2, 3]).write(to: attDir.appendingPathComponent("target.png"))
        let outsideJSON = outside.appendingPathComponent("external.json")
        try #"{"assets":["attachments/target.png"]}"#.write(to: outsideJSON, atomically: true, encoding: .utf8)
        try Data([4, 5, 6]).write(to: outside.appendingPathComponent("leak.png"))

        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-outside"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: bundleDir.appendingPathComponent("document.json"), withDestinationURL: outsideJSON)

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedSidecars, 0)
        XCTAssertEqual(report.scannedAttachments, 1)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["attachments/target.png"])
    }

    func testAttachmentTrashProtectsEvictedCloudPlaceholdersAndDecodesUTF16AndBOMManifests() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachTrashCloud-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Evicted cloud placeholder cannot be moved to trash.
        let evictedURL = attDir.appendingPathComponent("evicted.png")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data("bplist00_evicted".utf8).write(to: evictedPlaceholder, options: .atomic)
        let evictedOrphan = LeafspanOrphanedAttachment(url: evictedURL, relativePath: "attachments/evicted.png", byteSize: 16)
        XCTAssertThrowsError(try LeafspanAttachmentTrashManager.moveToTrash(orphaned: evictedOrphan, workspaceRoot: root)) { error in
            XCTAssertEqual(error as? LeafspanAttachmentTrashError, .cloudPlaceholderNotDownloaded)
        }
        XCTAssertTrue(fm.fileExists(atPath: evictedPlaceholder.path))

        // 2. UTF-16LE and UTF-8 BOM trash manifests decode cleanly, and restore disambiguates against evicted destination placeholders.
        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x42])
        let localURL = attDir.appendingPathComponent("cloud-collision.png")
        try payload.write(to: localURL)
        let orphan = LeafspanOrphanedAttachment(url: localURL, relativePath: "attachments/cloud-collision.png", byteSize: UInt64(payload.count))
        let trashed = try LeafspanAttachmentTrashManager.moveToTrash(orphaned: orphan, workspaceRoot: root)

        let entryDir = LeafspanAttachmentTrashManager.trashDirectoryURL(for: root).appendingPathComponent(trashed.id, isDirectory: true)
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
        let originalManifestUTF8 = try String(contentsOf: manifestURL, encoding: .utf8)
        let utf16Data = LeafspanTextEncodingPolicy.encode(originalManifestUTF8, preservingLineEnding: .crlf, encoding: .utf16LittleEndian)
        try utf16Data.write(to: manifestURL, options: .atomic)
        XCTAssertEqual(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).map(\.id), [trashed.id])

        let bomData = LeafspanTextEncodingPolicy.encode(originalManifestUTF8, preservingLineEnding: .lf, encoding: .utf8BOM)
        try bomData.write(to: manifestURL, options: .atomic)
        XCTAssertEqual(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).map(\.id), [trashed.id])

        let destPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: localURL)
        try Data("bplist00_dest".utf8).write(to: destPlaceholder, options: .atomic)
        let restored = try LeafspanAttachmentTrashManager.restore(trashed.id, workspaceRoot: root)
        XCTAssertTrue(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "attachments/cloud-collision-restored-1.png")
        XCTAssertFalse(fm.fileExists(atPath: localURL.path))
        XCTAssertTrue(fm.fileExists(atPath: destPlaceholder.path))
        XCTAssertEqual(try Data(contentsOf: restored.restoredURL), payload)

        // 3. Evicted payload inside trash is skipped by listTrashed and rejected by restore.
        let evictedEntryID = UUID().uuidString
        let evictedEntryDir = LeafspanAttachmentTrashManager.trashDirectoryURL(for: root).appendingPathComponent(evictedEntryID, isDirectory: true)
        try fm.createDirectory(at: evictedEntryDir, withIntermediateDirectories: true)
        let evictedManifest = """
        {
          "byteSize": 5,
          "fileName": "pending.png",
          "id": "\(evictedEntryID)",
          "originalRelativePath": "attachments/pending.png",
          "sha256": "deadbeef",
          "trashedAt": "2026-12-23T00:00:00Z"
        }
        """
        try evictedManifest.write(to: evictedEntryDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try Data("bplist00_payload".utf8).write(to: evictedEntryDir.appendingPathComponent(".pending.png.icloud"))
        XCTAssertTrue(LeafspanAttachmentTrashManager.listTrashed(workspaceRoot: root).isEmpty)
        XCTAssertThrowsError(try LeafspanAttachmentTrashManager.restore(evictedEntryID, workspaceRoot: root)) { error in
            XCTAssertEqual(error as? LeafspanAttachmentTrashError, .cloudPlaceholderNotDownloaded)
        }
    }

    func testAttachmentImporterCleansPartialWriteAndAvoidsEvictedCloudPlaceholderCollision() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachImportHard-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Note.md")
        try "# Note\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])

        // 1. Partial write failure must not leave behind a corrupt partial file.
        struct SimulatedWriteError: Error {}
        let failed = LeafspanAttachmentImporter.storeAttachment(
            png,
            for: noteURL,
            in: root,
            stem: "broken",
            fileExtension: "png",
            deduplicateSameScopeContent: false,
            fileManager: fm
        ) { handle, _ in
            try handle.write(contentsOf: Data([0x89, 0x50]))
            throw SimulatedWriteError()
        }
        XCTAssertNil(failed)
        XCTAssertFalse(fm.fileExists(atPath: attDir.appendingPathComponent("broken.png").path))

        // 2. Evicted placeholder at attachments/.image.png.icloud must force disambiguation to image-2.png
        //    and must be skipped during deduplication.
        let evictedPlaceholder = attDir.appendingPathComponent(".image.png.icloud")
        try Data("bplist00_evicted".utf8).write(to: evictedPlaceholder, options: .atomic)
        let stored = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            png,
            for: noteURL,
            in: root,
            stem: "image",
            fileExtension: "png",
            deduplicateSameScopeContent: true
        ))
        XCTAssertFalse(stored.deduplicated)
        XCTAssertEqual(stored.relativePath, "attachments/image-2.png")
        XCTAssertTrue(fm.fileExists(atPath: evictedPlaceholder.path))
        XCTAssertFalse(fm.fileExists(atPath: attDir.appendingPathComponent("image.png").path))
    }

    func testAttachmentAuditorScansLeafnoteManifestEmbeddedRefsAndBOMUTF16Sidecars() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachLeafnoteManifest-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        let packageDir = notesDir.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: packageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("diagram.png"))
        try Data([0x25, 0x50, 0x44, 0x46]).write(to: attDir.appendingPathComponent("spec.pdf"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("bom-annotated.png"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("utf16-sidecar.png"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("real-orphan.png"))

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 840, height: 1188)))],
            layers: [],
            nodes: [
                LeafspanCanvasNode(
                    pageID: pageID,
                    title: "See ![Flow](../attachments/diagram.png)",
                    x: 40,
                    y: 40
                ),
                LeafspanCanvasNode(
                    pageID: pageID,
                    title: "Reference [[spec.pdf|Spec]]",
                    x: 40,
                    y: 160
                )
            ]
        )
        let store = LeafspanInkPackageStore(rootURL: packageDir)
        try await store.saveDocument(descriptor)

        let bomSidecar = LeafspanTextEncodingPolicy.encode(
            #"{"annotations":{"attachments/bom-annotated.png":[]}}"#,
            preservingLineEnding: .lf,
            encoding: .utf8BOM
        )
        try bomSidecar.write(to: sidecarDir.appendingPathComponent("bom.json"))

        let utf16Sidecar = LeafspanTextEncodingPolicy.encode(
            #"{"refs":["attachments/utf16-sidecar.png"]}"#,
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try utf16Sidecar.write(to: sidecarDir.appendingPathComponent("utf16.json"))

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedSidecars, 3)
        XCTAssertEqual(report.scannedAttachments, 5)
        XCTAssertFalse(report.isCloudAuditIncomplete)
        XCTAssertEqual(report.orphanedAttachments.map(\.relativePath), ["attachments/real-orphan.png"])
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/diagram.png"),
            ["Notes/Sketch.leafnote/manifest.json"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/spec.pdf"),
            ["Notes/Sketch.leafnote/manifest.json"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/bom-annotated.png"),
            [".leafspan/bom.json"]
        )
        XCTAssertEqual(
            report.referenceGraph.referencingSources(forAttachmentRelativePath: "attachments/utf16-sidecar.png"),
            [".leafspan/utf16.json"]
        )
    }

    func testAttachmentAuditorSuppressesOrphansOnEvictedLeafnoteManifestAndWholeBundlePlaceholder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachEvictedBundle-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let bundleDir = root.appendingPathComponent("Canvas.leafnote", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attDir.appendingPathComponent("kept.png"))
        try Data("icloud-manifest".utf8).write(to: bundleDir.appendingPathComponent(".manifest.json.icloud"))
        try Data("icloud-bundle".utf8).write(to: root.appendingPathComponent(".Board.leafnote.icloud"))

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedAttachments, 1)
        XCTAssertEqual(report.skippedCloudPlaceholderCount, 2)
        XCTAssertTrue(report.isCloudAuditIncomplete)
        XCTAssertTrue(report.orphanedAttachments.isEmpty)
    }

    func testAttachmentAuditorRejectsSymlinkedManifestAndSuppressesOrphansOnCorruptManifest() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachManifestSec-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("vault", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        let symlinkBundle = root.appendingPathComponent("Symlink.leafnote", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: symlinkBundle, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try Data([1, 2, 3]).write(to: attDir.appendingPathComponent("target.png"))
        let outsideManifest = outside.appendingPathComponent("manifest.json")
        try #"{"assets":["attachments/target.png"]}"#.write(to: outsideManifest, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: symlinkBundle.appendingPathComponent("manifest.json"), withDestinationURL: outsideManifest)

        let symlinkReport = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(symlinkReport.scannedSidecars, 0)
        XCTAssertEqual(symlinkReport.orphanedAttachments.map(\.relativePath), ["attachments/target.png"])

        let corruptBundle = root.appendingPathComponent("Corrupt.leafnote", isDirectory: true)
        try fm.createDirectory(at: corruptBundle, withIntermediateDirectories: true)
        try Data("{not-valid-json".utf8).write(to: corruptBundle.appendingPathComponent("manifest.json"))

        let corruptReport = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(corruptReport.scannedSidecars, 1)
        XCTAssertEqual(corruptReport.unreadableSourceCount, 1)
        XCTAssertFalse(corruptReport.isCloudAuditIncomplete)
        XCTAssertTrue(corruptReport.hasUnreadableSources)
        XCTAssertTrue(corruptReport.isAuditIncomplete)
        XCTAssertEqual(corruptReport.auditIncompleteReason, .unreadableSources)
        XCTAssertTrue(corruptReport.orphanedAttachments.isEmpty)

        // Combined cloud placeholder + unreadable source reports both counts and combined reason.
        try Data("icloud-placeholder".utf8).write(to: root.appendingPathComponent(".Pending.md.icloud"))
        let combinedReport = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(combinedReport.skippedCloudPlaceholderCount, 1)
        XCTAssertEqual(combinedReport.unreadableSourceCount, 1)
        XCTAssertTrue(combinedReport.isAuditIncomplete)
        XCTAssertEqual(combinedReport.auditIncompleteReason, .cloudPlaceholdersAndUnreadableSources)
        XCTAssertTrue(combinedReport.orphanedAttachments.isEmpty)
    }

    func testAttachmentTrashStreamsMultiChunkSHA256AndRestoresExactly() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachStreamHash-\(UUID().uuidString)", isDirectory: true)
        let attDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 200 KiB payload spans multiple 64 KiB streaming read chunks.
        let payload = Data((0..<(200 * 1024)).map { UInt8($0 & 0xFF) })
        let expectedDigest = LeafspanAttachmentTrashManager.sha256Hex(of: payload)
        let streamedFile = attDir.appendingPathComponent("large-diagram.png")
        try payload.write(to: streamedFile)

        let orphan = LeafspanOrphanedAttachment(
            url: streamedFile,
            relativePath: "attachments/large-diagram.png",
            byteSize: UInt64(payload.count)
        )
        let trashed = try LeafspanAttachmentTrashManager.moveToTrash(orphaned: orphan, workspaceRoot: root)
        XCTAssertEqual(trashed.record.byteSize, UInt64(payload.count))
        XCTAssertEqual(trashed.record.sha256, expectedDigest)
        XCTAssertFalse(fm.fileExists(atPath: streamedFile.path))

        let restored = try LeafspanAttachmentTrashManager.restore(trashed.id, workspaceRoot: root)
        XCTAssertEqual(restored.restoredRelativePath, "attachments/large-diagram.png")
        XCTAssertEqual(try Data(contentsOf: restored.restoredURL), payload)
    }
}
