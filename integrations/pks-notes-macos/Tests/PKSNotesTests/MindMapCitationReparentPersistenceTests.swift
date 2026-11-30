import AppKit
import PDFKit
import XCTest
@testable import PKSNotes

@MainActor
final class MindMapCitationReparentPersistenceTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(5),
        message: String = "The expected note or PDF state did not become active.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    func testReparentedMindMapNodeKeepsMarkdownAndExactPDFCitationAcrossReopen() async throws {
        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Map-Citation-Reparent-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let pdf = sources.appendingPathComponent("Reading (v2).pdf")
        let reference = sources.appendingPathComponent("Reference.md")
        let referenceContents = "# Section\nThe related Markdown source remains intact.\n"
        try referenceContents.write(to: reference, atomically: true, encoding: .utf8)

        let pageBounds = NSRect(x: 0, y: 0, width: 612, height: 792)
        let sourceTextView = NSTextView(frame: pageBounds)
        sourceTextView.string = "Important fact from the reading"
        let sourceDocument = try XCTUnwrap(
            PDFDocument(data: sourceTextView.dataWithPDF(inside: pageBounds))
        )
        XCTAssertTrue(sourceDocument.write(to: pdf))

        let sourcePDFView = PDFView(frame: pageBounds)
        let sourceController = PDFReaderController()
        sourceController.attach(
            view: sourcePDFView,
            document: sourceDocument,
            url: pdf,
            requestedPage: nil,
            requestedAnchor: nil
        )
        defer { sourceController.detach(view: sourcePDFView) }
        sourcePDFView.currentSelection = try XCTUnwrap(
            sourceDocument.findString("Important fact", withOptions: []).first
        )
        let selectedText = try XCTUnwrap(sourceController.selectedText())
        let anchor = try XCTUnwrap(sourceController.selectedSourceAnchor())
        XCTAssertEqual(selectedText, "Important fact")
        XCTAssertTrue(anchor.matches(text: selectedText))

        let markdown = [
            "# Plan",
            "- Source",
            "  - Concept",
            "    Existing text",
            "    [Related note](Sources/Reference.md#section)",
            "- Destination",
            ""
        ].joined(separator: "\n")
        let snippet = try XCTUnwrap(PDFPageReference.noteSnippet(
            for: pdf,
            page: anchor.page,
            root: root,
            selectedText: selectedText,
            anchor: anchor
        ))
        let citation = "\n\n\(snippet)\n\n"
        let insertionOffset = (markdown as NSString).range(of: "Existing text").location
            + ("Existing text" as NSString).length
        let formattedCitation = PDFCitationDropTarget.citationForInsertion(
            citation,
            in: markdown,
            at: insertionOffset
        )
        let inserted = MarkdownEditing.insert(
            formattedCitation,
            into: markdown,
            selection: NSRange(location: insertionOffset, length: 0)
        ).text

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let note = try XCTUnwrap(model.newNote(named: "Study", in: root, initialContent: markdown))
        try await awaitCondition {
            model.selected == note && !model.loadingNote && model.draft == markdown
        }

        model.draft = inserted
        model.save()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), inserted)

        let originalNodes = MindMapOutline.nodes(in: model.draft)
        let concept = try XCTUnwrap(originalNodes.first { $0.title == "Concept" })
        let destination = try XCTUnwrap(originalNodes.first { $0.title == "Destination" })
        let originalPresentation = try XCTUnwrap(
            MindMapOutline.presentations(in: model.draft, nodes: originalNodes)[concept.id]
        )
        XCTAssertEqual(originalPresentation.links.count, 2)
        XCTAssertTrue(originalPresentation.links.contains { $0.target == "Sources/Reference.md#section" })
        XCTAssertTrue(originalPresentation.links.contains { $0.target.contains("Reading%20%28v2%29.pdf#\(anchor.fragment)") })

        let outcome = try XCTUnwrap(MindMapOutline.moveNodeSubtreeWithOutcome(
            in: model.draft,
            nodeID: concept.id,
            asChildOf: destination.id
        ))
        model.draft = outcome.source
        model.save()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), outcome.source)

        let movedNodes = MindMapOutline.nodes(in: model.draft)
        let movedConcept = try XCTUnwrap(movedNodes.first { $0.title == "Concept" })
        let movedDestination = try XCTUnwrap(movedNodes.first { $0.title == "Destination" })
        XCTAssertEqual(movedConcept.depth, movedDestination.depth + 1)
        let movedPresentation = try XCTUnwrap(
            MindMapOutline.presentations(in: model.draft, nodes: movedNodes)[movedConcept.id]
        )
        XCTAssertEqual(
            Set(movedPresentation.links.map(\.target)),
            Set(originalPresentation.links.map(\.target))
        )
        XCTAssertTrue(model.draft.contains("> Important fact"))

        let reopened = NotesModel()
        XCTAssertTrue(reopened.openWorkspace(root))
        reopened.openNote(note)
        try await awaitCondition {
            reopened.selected == note && !reopened.loadingNote && reopened.draft == outcome.source
        }
        let reopenedNodes = MindMapOutline.nodes(in: reopened.draft)
        let reopenedConcept = try XCTUnwrap(reopenedNodes.first { $0.title == "Concept" })
        let reopenedDestination = try XCTUnwrap(reopenedNodes.first { $0.title == "Destination" })
        XCTAssertEqual(reopenedConcept.depth, reopenedDestination.depth + 1)
        let reopenedPresentation = try XCTUnwrap(
            MindMapOutline.presentations(in: reopened.draft, nodes: reopenedNodes)[reopenedConcept.id]
        )
        XCTAssertEqual(
            Set(reopenedPresentation.links.map(\.target)),
            Set(originalPresentation.links.map(\.target))
        )

        let markdownTarget = try XCTUnwrap(reopenedPresentation.links.first {
            $0.target == "Sources/Reference.md#section"
        }?.target)
        XCTAssertTrue(reopened.openInternalLink(try XCTUnwrap(URL(string: markdownTarget))))
        try await awaitCondition(message: "The reparented node's Markdown link did not open its exact source.") {
            reopened.selected == reference.standardizedFileURL && !reopened.loadingNote
        }
        XCTAssertEqual(try String(contentsOf: reference, encoding: .utf8), referenceContents)

        reopened.openNote(note)
        try await awaitCondition {
            reopened.selected == note && !reopened.loadingNote
        }
        let pdfTarget = try XCTUnwrap(reopenedPresentation.links.first {
            $0.target.contains("Reading%20%28v2%29.pdf#\(anchor.fragment)")
        }?.target)
        let pdfLinkURL = try XCTUnwrap(URL(string: pdfTarget))
        let restoredLinkAnchor = try XCTUnwrap(PDFPageReference.anchor(from: pdfLinkURL))
        XCTAssertEqual(restoredLinkAnchor.page, anchor.page)
        XCTAssertEqual(restoredLinkAnchor.fingerprint, anchor.fingerprint)
        XCTAssertEqual(restoredLinkAnchor.normalizedRects.count, anchor.normalizedRects.count)
        for (restoredRect, originalRect) in zip(restoredLinkAnchor.normalizedRects, anchor.normalizedRects) {
            XCTAssertEqual(restoredRect.minX, originalRect.minX, accuracy: 0.000005)
            XCTAssertEqual(restoredRect.minY, originalRect.minY, accuracy: 0.000005)
            XCTAssertEqual(restoredRect.width, originalRect.width, accuracy: 0.000005)
            XCTAssertEqual(restoredRect.height, originalRect.height, accuracy: 0.000005)
        }
        XCTAssertTrue(reopened.openInternalLink(pdfLinkURL))
        try await awaitCondition(message: "The reparented node's PDF citation did not reopen its source.") {
            reopened.previewPDF == pdf.standardizedFileURL
        }
        XCTAssertEqual(reopened.selected, note.standardizedFileURL)
        XCTAssertEqual(reopened.previewPDFAnchor, restoredLinkAnchor)

        let reopenedPDF = try XCTUnwrap(PDFDocument(url: pdf))
        let reopenedPDFView = PDFView(frame: pageBounds)
        let reopenedPDFController = PDFReaderController()
        reopenedPDFController.attach(
            view: reopenedPDFView,
            document: reopenedPDF,
            url: pdf,
            requestedPage: reopened.previewPDFPage,
            requestedAnchor: reopened.previewPDFAnchor,
            navigationSequence: reopened.previewPDFNavigationSequence
        )
        defer { reopenedPDFController.detach(view: reopenedPDFView) }
        XCTAssertFalse(reopenedPDFController.invalidRequestedSelection)
        XCTAssertEqual(reopenedPDFController.selectedText(), selectedText)
        XCTAssertEqual(reopenedPDFController.selectedSourcePage(), anchor.page)
    }
}
