import AppKit
import PDFKit
import XCTest
@testable import PKSNotes

@MainActor
final class DualPaneCloseGuardAndSwapTests: XCTestCase {
    private func withIsolatedWorkspace(
        _ body: (URL, NotesModel) async throws -> Void
    ) async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "PKSNotesWorkspace",
            "PKSNotesWorkspaceBookmark",
            "PKSNotesLastOpenedMarkdown"
        ]
        let prior = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        for key in keys { defaults.removeObject(forKey: key) }
        defer {
            for (key, value) in prior {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-DualPane-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        for _ in 0..<400 where model.loadingFiles || model.indexingFiles {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await body(root, model)
    }

    private func writeSamplePDF(at url: URL, text: String = "Sample PDF") throws {
        let source = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        source.string = text
        let document = try XCTUnwrap(PDFDocument(data: source.dataWithPDF(inside: source.bounds)))
        XCTAssertTrue(document.write(to: url))
    }

    private func waitForSelectedNote(_ model: NotesModel, _ url: URL) async {
        let target = url.standardizedFileURL
        for _ in 0..<200 {
            if model.selected?.standardizedFileURL == target && !model.loadingNote {
                return
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Timed out waiting for primary note to open: \(target.path)")
    }

    func testWindowDocumentEditedTracksPrimaryOrSecondaryDirtyState() {
        let session = DocumentSession(fileURL: URL(fileURLWithPath: "/tmp/secondary.md"), draft: "# Initial")
        XCTAssertFalse(DualPaneCloseGuard.isWindowDocumentEdited(primaryDirty: false, secondarySession: nil))
        XCTAssertFalse(DualPaneCloseGuard.isWindowDocumentEdited(primaryDirty: false, secondarySession: session))
        XCTAssertTrue(DualPaneCloseGuard.isWindowDocumentEdited(primaryDirty: true, secondarySession: nil))

        session.updateDraft("# Edited in right pane")
        XCTAssertTrue(session.isDirty)
        XCTAssertTrue(DualPaneCloseGuard.isWindowDocumentEdited(primaryDirty: false, secondarySession: session))

        session.markSaved()
        XCTAssertFalse(session.isDirty)
        XCTAssertFalse(DualPaneCloseGuard.isWindowDocumentEdited(primaryDirty: false, secondarySession: session))
    }

    func testWindowCloseGuardAndAppDelegateFlushDirtySecondarySessionAndBlockCancelWhenUnavailable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-CloseGuard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteA = dir.appendingPathComponent("SecondaryA.md")
        let noteB = dir.appendingPathComponent("SecondaryB.md")
        try "# Baseline A".write(to: noteA, atomically: true, encoding: .utf8)
        try "# Baseline B".write(to: noteB, atomically: true, encoding: .utf8)

        let model = NotesModel()
        let sessionA = DocumentSession(fileURL: noteA, draft: "# Baseline A")
        sessionA.updateDraft("# Flushed on window close")

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let coordinator = WindowCloseGuard.Coordinator(
            model: model,
            secondarySession: sessionA,
            chromeColor: .windowBackgroundColor,
            representedURL: noteA,
            isDocumentEdited: DualPaneCloseGuard.isWindowDocumentEdited(
                primaryDirty: model.isDirty,
                secondarySession: sessionA
            ),
            onSwipeBack: nil,
            onSwipeForward: nil
        )
        coordinator.attach(to: window)
        XCTAssertTrue(window.isDocumentEdited)

        // Closing the window must synchronously flush the dirty secondary pane.
        XCTAssertTrue(coordinator.windowShouldClose(window))
        XCTAssertFalse(sessionA.isDirty)
        XCTAssertEqual(try String(contentsOf: noteA, encoding: .utf8), "# Flushed on window close")
        coordinator.detach()

        // App termination must also flush any registered dirty secondary session.
        let sessionB = DocumentSession(fileURL: noteB, draft: "# Baseline B")
        sessionB.updateDraft("# Flushed on quit")
        let appDelegate = PKSNotesAppDelegate()
        appDelegate.notesModel = model
        let ownerToken = NSObject()
        appDelegate.registerSecondarySession(sessionB, for: ObjectIdentifier(ownerToken))
        XCTAssertEqual(appDelegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertFalse(sessionB.isDirty)
        XCTAssertEqual(try String(contentsOf: noteB, encoding: .utf8), "# Flushed on quit")

        // When the backing file disappears outside Leafspan, cancel must block closing/termination.
        sessionB.updateDraft("# Unwritable edit")
        try FileManager.default.removeItem(at: noteB)
        XCTAssertFalse(appDelegate.confirmApplicationTermination(decision: .cancel))
        XCTAssertFalse(appDelegate.confirmApplicationTermination(decision: .save))
        XCTAssertTrue(sessionB.isDirty)
        XCTAssertTrue(appDelegate.confirmApplicationTermination(decision: .discard))
    }

    func testSwapPDFPrimaryWithMarkdownSecondaryPreservesBothPanesAndFlushesEdits() async throws {
        try await withIsolatedWorkspace { root, model in
            let pdfURL = root.appendingPathComponent("Paper.pdf")
            let mdURL = root.appendingPathComponent("Notes.md")
            try writeSamplePDF(at: pdfURL)
            try "# Initial notes".write(to: mdURL, atomically: true, encoding: .utf8)

            model.openFile(pdfURL)
            XCTAssertEqual(model.previewPDF?.standardizedFileURL, pdfURL.standardizedFileURL)

            let secondarySession = DocumentSession(fileURL: mdURL, draft: "# Initial notes", readingMode: .edit)
            secondarySession.updateDraft("# Updated right-pane notes")
            var currentSecondary: SecondaryPaneContent? = .markdown(secondarySession)

            let swapped = await DualPaneTransitionCoordinator.swapPrimaryAndSecondary(
                model: model,
                currentPrimaryURL: pdfURL,
                secondaryPane: currentSecondary,
                primaryReadingMode: .read,
                language: .english
            ) { newSecondary, _ in
                currentSecondary = newSecondary
            }

            XCTAssertTrue(swapped)
            XCTAssertEqual(currentSecondary?.fileURL?.standardizedFileURL, pdfURL.standardizedFileURL)
            if case .pdf(let swappedPDF) = currentSecondary {
                XCTAssertEqual(swappedPDF.standardizedFileURL, pdfURL.standardizedFileURL)
            } else {
                XCTFail("Expected secondary pane to become PDF after swap, got \(String(describing: currentSecondary))")
            }
            XCTAssertEqual(try String(contentsOf: mdURL, encoding: .utf8), "# Updated right-pane notes")

            await waitForSelectedNote(model, mdURL)
            XCTAssertNil(model.previewPDF)
            XCTAssertEqual(model.draft, "# Updated right-pane notes")
        }
    }

    func testSwapMarkdownPrimaryWithPDFSecondaryFlushesPrimaryAndClearsGhostMarkdown() async throws {
        try await withIsolatedWorkspace { root, model in
            let mdURL = root.appendingPathComponent("Primary.md")
            let pdfURL = root.appendingPathComponent("Reference.pdf")
            try "# Original primary".write(to: mdURL, atomically: true, encoding: .utf8)
            try writeSamplePDF(at: pdfURL)

            model.openFile(mdURL)
            await waitForSelectedNote(model, mdURL)
            model.draft = "# Edited primary before swap"
            XCTAssertTrue(model.isDirty)

            var currentSecondary: SecondaryPaneContent? = .pdf(pdfURL)
            let swapped = await DualPaneTransitionCoordinator.swapPrimaryAndSecondary(
                model: model,
                currentPrimaryURL: mdURL,
                secondaryPane: currentSecondary,
                primaryReadingMode: .edit,
                language: .english
            ) { newSecondary, _ in
                currentSecondary = newSecondary
            }

            XCTAssertTrue(swapped)
            XCTAssertFalse(model.isDirty)
            XCTAssertEqual(try String(contentsOf: mdURL, encoding: .utf8), "# Edited primary before swap")
            XCTAssertEqual(model.previewPDF?.standardizedFileURL, pdfURL.standardizedFileURL)
            XCTAssertNil(model.selected)

            guard case .markdown(let swappedSession) = currentSecondary else {
                return XCTFail("Expected secondary pane to become Markdown session")
            }
            XCTAssertEqual(swappedSession.fileURL?.standardizedFileURL, mdURL.standardizedFileURL)
            XCTAssertEqual(swappedSession.draft, "# Edited primary before swap")
            XCTAssertFalse(swappedSession.isDirty)
        }
    }

    func testPromoteSecondaryFlushesDirtySessionBeforeClosingAndAbortsOnSaveFailure() async throws {
        try await withIsolatedWorkspace { root, model in
            let leftURL = root.appendingPathComponent("Left.md")
            let rightURL = root.appendingPathComponent("Right.md")
            try "# Left".write(to: leftURL, atomically: true, encoding: .utf8)
            try "# Right old".write(to: rightURL, atomically: true, encoding: .utf8)

            model.openFile(leftURL)
            await waitForSelectedNote(model, leftURL)

            let rightSession = DocumentSession(fileURL: rightURL, draft: "# Right old", readingMode: .edit)
            rightSession.updateDraft("# Right unsaved edits")
            var secondaryOpen = true

            let promoted = await DualPaneTransitionCoordinator.promoteSecondary(
                model: model,
                currentPrimaryURL: leftURL,
                secondaryPane: .markdown(rightSession),
                language: .english
            ) {
                secondaryOpen = false
            }

            XCTAssertTrue(promoted)
            XCTAssertFalse(secondaryOpen)
            XCTAssertFalse(rightSession.isDirty)
            XCTAssertEqual(try String(contentsOf: rightURL, encoding: .utf8), "# Right unsaved edits")
            await waitForSelectedNote(model, rightURL)
            XCTAssertEqual(model.draft, "# Right unsaved edits")

            // If the secondary note disappeared on disk before promote, abort and preserve the secondary pane.
            let missingURL = root.appendingPathComponent("MissingRight.md")
            try "# Initial".write(to: missingURL, atomically: true, encoding: .utf8)
            let failingSession = DocumentSession(fileURL: missingURL, draft: "# Initial", readingMode: .edit)
            failingSession.updateDraft("# Must not be dropped")
            try FileManager.default.removeItem(at: missingURL)

            var closedOnFailure = false
            let aborted = await DualPaneTransitionCoordinator.promoteSecondary(
                model: model,
                currentPrimaryURL: rightURL,
                secondaryPane: .markdown(failingSession),
                language: .english
            ) {
                closedOnFailure = true
            }

            XCTAssertFalse(aborted)
            XCTAssertFalse(closedOnFailure)
            XCTAssertNotNil(model.message)
        }
    }

    func testUnsavedChangesInformativeTextSupportsENZHAndJA() {
        let en = DualPaneCloseGuard.unsavedChangesInformativeText(title: "Plan", language: .english)
        let zh = DualPaneCloseGuard.unsavedChangesInformativeText(title: "Plan", language: .simplifiedChinese)
        let ja = DualPaneCloseGuard.unsavedChangesInformativeText(title: "Plan", language: .japanese)

        XCTAssertTrue(en.contains("Plan"))
        XCTAssertTrue(zh.contains("Plan"))
        XCTAssertTrue(ja.contains("Plan"))
        XCTAssertNotEqual(en, zh)
        XCTAssertNotEqual(en, ja)
        XCTAssertNotEqual(zh, ja)
    }

    func testRenameTargetSyncsCleanSecondarySessionDraftAndBaseline() async throws {
        try await withIsolatedWorkspace { root, model in
            let target = root.appendingPathComponent("Target.md")
            let linking = root.appendingPathComponent("Linking.md")
            try "# Target".write(to: target, atomically: true, encoding: .utf8)
            try "See [Target](Target.md)".write(to: linking, atomically: true, encoding: .utf8)

            model.openNote(target)
            await waitForSelectedNote(model, target)

            let owner = NSObject()
            let secondarySession = DocumentSession(
                fileURL: linking,
                draft: "See [Target](Target.md)",
                readingMode: .edit
            )
            model.registerSecondarySession(secondarySession, for: ObjectIdentifier(owner))
            defer { model.registerSecondarySession(nil, for: ObjectIdentifier(owner)) }

            let renamed = await model.renameItem(target, to: "TargetV2")
            XCTAssertEqual(renamed?.lastPathComponent, "TargetV2.md")
            XCTAssertEqual(try String(contentsOf: linking, encoding: .utf8), "See [Target](/TargetV2)")
            XCTAssertEqual(secondarySession.draft, "See [Target](/TargetV2)")
            XCTAssertEqual(secondarySession.baseline, "See [Target](/TargetV2)")
            XCTAssertFalse(secondarySession.isDirty)

            // Subsequent edit + flush must preserve the updated link instead of reverting it.
            secondarySession.updateDraft(secondarySession.draft + "\nMore")
            let flushResult = await DocumentSessionPersistence.flush(secondarySession)
            XCTAssertEqual(flushResult, .saved)
            XCTAssertEqual(try String(contentsOf: linking, encoding: .utf8), "See [Target](/TargetV2)\nMore")
        }
    }

    func testRenameTargetFlushesDirtySecondarySessionBeforePreparingLinkRepair() async throws {
        try await withIsolatedWorkspace { root, model in
            let target = root.appendingPathComponent("Target.md")
            let linking = root.appendingPathComponent("Linking.md")
            try "# Target".write(to: target, atomically: true, encoding: .utf8)
            try "# Linking".write(to: linking, atomically: true, encoding: .utf8)

            model.openNote(target)
            await waitForSelectedNote(model, target)

            let owner = NSObject()
            let secondarySession = DocumentSession(
                fileURL: linking,
                draft: "# Linking",
                readingMode: .edit
            )
            secondarySession.updateDraft("# Linking\nDraft link [T](Target.md)")
            model.registerSecondarySession(secondarySession, for: ObjectIdentifier(owner))
            defer { model.registerSecondarySession(nil, for: ObjectIdentifier(owner)) }

            let renamed = await model.renameItem(target, to: "TargetV2")
            XCTAssertEqual(renamed?.lastPathComponent, "TargetV2.md")
            let expected = "# Linking\nDraft link [T](/TargetV2)"
            XCTAssertEqual(try String(contentsOf: linking, encoding: .utf8), expected)
            XCTAssertEqual(secondarySession.draft, expected)
            XCTAssertEqual(secondarySession.baseline, expected)
            XCTAssertFalse(secondarySession.isDirty)
        }
    }

    func testMoveDirtySecondarySessionFlushesUnsavedEditsAndSyncsRepairedLinks() async throws {
        try await withIsolatedWorkspace { root, model in
            let folderA = root.appendingPathComponent("FolderA", isDirectory: true)
            let folderB = root.appendingPathComponent("FolderB", isDirectory: true)
            try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

            let sibling = folderA.appendingPathComponent("Sibling.md")
            let moving = folderA.appendingPathComponent("Sub.md")
            let other = root.appendingPathComponent("Primary.md")
            try "# Sibling".write(to: sibling, atomically: true, encoding: .utf8)
            try "# Sub".write(to: moving, atomically: true, encoding: .utf8)
            try "# Primary".write(to: other, atomically: true, encoding: .utf8)

            model.openNote(other)
            await waitForSelectedNote(model, other)

            let owner = NSObject()
            let secondarySession = DocumentSession(
                fileURL: moving,
                draft: "# Sub",
                readingMode: .edit
            )
            secondarySession.updateDraft("# Sub\nSee [Sibling](Sibling.md)\nUnsaved edit")
            model.registerSecondarySession(secondarySession, for: ObjectIdentifier(owner))
            defer { model.registerSecondarySession(nil, for: ObjectIdentifier(owner)) }

            let moved = await model.moveItem(moving, to: folderB)
            let expectedURL = folderB.appendingPathComponent("Sub.md").standardizedFileURL
            XCTAssertEqual(moved?.standardizedFileURL, expectedURL)
            XCTAssertEqual(secondarySession.fileURL?.standardizedFileURL, expectedURL)
            let expectedText = "# Sub\nSee [Sibling](/FolderA/Sibling)\nUnsaved edit"
            XCTAssertEqual(try String(contentsOf: expectedURL, encoding: .utf8), expectedText)
            XCTAssertEqual(secondarySession.draft, expectedText)
            XCTAssertEqual(secondarySession.baseline, expectedText)
            XCTAssertFalse(secondarySession.isDirty)
        }
    }

    func testCopyFolderFlushesDirtySecondarySessionInsideCopiedSubtree() async throws {
        try await withIsolatedWorkspace { root, model in
            let sourceFolder = root.appendingPathComponent("Course", isDirectory: true)
            let destRoot = root.appendingPathComponent("Archive", isDirectory: true)
            try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destRoot, withIntermediateDirectories: true)

            let external = root.appendingPathComponent("Syllabus.md")
            let note = sourceFolder.appendingPathComponent("Week1.md")
            try "# Syllabus".write(to: external, atomically: true, encoding: .utf8)
            try "# Week 1".write(to: note, atomically: true, encoding: .utf8)

            let owner = NSObject()
            let secondarySession = DocumentSession(
                fileURL: note,
                draft: "# Week 1",
                readingMode: .edit
            )
            secondarySession.updateDraft("# Week 1\nRef [Syllabus](../Syllabus.md)\nFresh note")
            model.registerSecondarySession(secondarySession, for: ObjectIdentifier(owner))
            defer { model.registerSecondarySession(nil, for: ObjectIdentifier(owner)) }

            let copiedFolder = await model.copyItem(sourceFolder, to: destRoot)
            let copiedNote = destRoot.appendingPathComponent("Course/Week1.md")
            XCTAssertEqual(copiedFolder?.standardizedFileURL, destRoot.appendingPathComponent("Course").standardizedFileURL)
            XCTAssertFalse(secondarySession.isDirty)
            XCTAssertEqual(
                try String(contentsOf: copiedNote, encoding: .utf8),
                "# Week 1\nRef [Syllabus](/Syllabus)\nFresh note"
            )
        }
    }
}
