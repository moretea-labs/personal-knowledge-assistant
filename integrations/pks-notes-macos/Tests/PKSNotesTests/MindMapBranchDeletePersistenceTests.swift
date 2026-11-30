import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class MindMapBranchDeletePersistenceTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The Markdown note did not finish opening.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    private func openModel(at root: URL, note: URL) async throws -> NotesModel {
        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        try await awaitCondition {
            model.selected == note && !model.loadingNote && model.draft.isEmpty == false
        }
        return model
    }

    func testBranchDeletionRequiresCurrentConfirmationAndPersistsOnlySelectedSubtrees() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Map-Branch-Delete-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = root.appendingPathComponent("Study.md")
        let pdf = sources.appendingPathComponent("Guide.pdf")
        let glossary = sources.appendingPathComponent("Glossary.md")
        let pdfBytes = Data("%PDF-1.4\nbranch-delete-sentinel\n".utf8)
        let glossaryText = "# Glossary\nKeep this source unchanged.\n"
        try pdfBytes.write(to: pdf)
        try glossaryText.write(to: glossary, atomically: true, encoding: .utf8)

        let keepCitation = "Sources/Guide.pdf#page=2&rects=0.1,0.2,0.3,0.04&fp=0123456789abcdef"
        let removedCitation = "Sources/Guide.pdf#page=4&rects=0.2,0.3,0.4,0.05&fp=abcdef0123456789"
        let removedChildCitation = "Sources/Glossary.md#removed-term"
        let parentCitation = "Sources/Guide.pdf#page=6&rects=0.3,0.4,0.5,0.06&fp=1234567890abcdef"
        let deepCitation = "Sources/Glossary.md#deep-term"
        let anotherCitation = "Sources/Guide.pdf#page=9&rects=0.4,0.5,0.6,0.07&fp=234567890abcdef1"
        let original = [
            "# Plan",
            "Introduction remains.",
            "## Keep",
            "Keep notes.",
            "[Keep source](\(keepCitation))",
            "## Remove child",
            "Remove child notes.",
            "[Removed source](\(removedCitation))",
            "### Remove grandchild",
            "Grandchild notes.",
            "[Removed child source](\(removedChildCitation))",
            "## Parent branch",
            "Parent notes.",
            "[Parent source](\(parentCitation))",
            "### Parent child",
            "Child notes.",
            "#### Deep descendant",
            "Deep notes.",
            "[Deep source](\(deepCitation))",
            "## Another",
            "Another notes.",
            "[Another source](\(anotherCitation))",
            ""
        ].joined(separator: "\n")
        try original.write(to: note, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let workspaceKeys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previousWorkspaceValues = workspaceKeys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(workspaceKeys, previousWorkspaceValues) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        // The first explicit confirmation targets one child branch with its own descendant.
        let firstModel = try await openModel(at: root, note: note)
        let firstNodes = MindMapOutline.nodes(in: firstModel.draft)
        let firstTarget = try XCTUnwrap(firstNodes.first { $0.title == "Remove child" })
        let firstRevision = firstModel.draftRevision
        let firstCandidate = MindMapBranchDeleteCandidate(
            nodeID: firstTarget.id,
            source: firstModel.draft,
            revision: firstRevision
        )
        XCTAssertTrue(firstCandidate.matches(
            source: firstModel.draft,
            revision: firstRevision,
            nodeExists: firstNodes.contains { $0.id == firstTarget.id }
        ))

        // Cancelling the confirmation performs no Markdown or disk mutation.
        XCTAssertEqual(firstModel.draft, original)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), original)

        let afterChildDelete = try XCTUnwrap(
            MindMapOutline.deleteNodeSubtree(in: firstModel.draft, nodeID: firstCandidate.nodeID)
        )
        XCTAssertFalse(firstCandidate.matches(
            source: afterChildDelete,
            revision: firstRevision + 1,
            nodeExists: MindMapOutline.nodes(in: afterChildDelete).contains { $0.id == firstTarget.id }
        ))
        firstModel.draft = afterChildDelete
        firstModel.save()
        XCTAssertFalse(firstModel.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), afterChildDelete)

        let reopenedAfterChildDelete = try await openModel(at: root, note: note)
        XCTAssertEqual(reopenedAfterChildDelete.draft, afterChildDelete)
        let childDeletedNodes = MindMapOutline.nodes(in: reopenedAfterChildDelete.draft)
        XCTAssertNil(childDeletedNodes.first { $0.title == "Remove child" })
        XCTAssertNil(childDeletedNodes.first { $0.title == "Remove grandchild" })
        XCTAssertNotNil(childDeletedNodes.first { $0.title == "Parent branch" })
        XCTAssertNotNil(childDeletedNodes.first { $0.title == "Keep" })
        XCTAssertNotNil(childDeletedNodes.first { $0.title == "Another" })
        XCTAssertFalse(reopenedAfterChildDelete.draft.contains(removedCitation))
        XCTAssertFalse(reopenedAfterChildDelete.draft.contains(removedChildCitation))
        let childDeletePresentations = MindMapOutline.presentations(
            in: reopenedAfterChildDelete.draft,
            nodes: childDeletedNodes
        )
        let keptNode = try XCTUnwrap(childDeletedNodes.first { $0.title == "Keep" })
        let anotherNode = try XCTUnwrap(childDeletedNodes.first { $0.title == "Another" })
        XCTAssertEqual(childDeletePresentations[keptNode.id]?.links.map(\.target), [keepCitation])
        XCTAssertEqual(childDeletePresentations[anotherNode.id]?.links.map(\.target), [anotherCitation])

        // A second explicit confirmation removes a parent with multiple descendant levels.
        let parent = try XCTUnwrap(childDeletedNodes.first { $0.title == "Parent branch" })
        let parentCandidate = MindMapBranchDeleteCandidate(
            nodeID: parent.id,
            source: reopenedAfterChildDelete.draft,
            revision: reopenedAfterChildDelete.draftRevision
        )
        XCTAssertTrue(parentCandidate.matches(
            source: reopenedAfterChildDelete.draft,
            revision: reopenedAfterChildDelete.draftRevision,
            nodeExists: true
        ))
        let afterParentDelete = try XCTUnwrap(
            MindMapOutline.deleteNodeSubtree(
                in: reopenedAfterChildDelete.draft,
                nodeID: parentCandidate.nodeID
            )
        )
        reopenedAfterChildDelete.draft = afterParentDelete
        reopenedAfterChildDelete.save()
        XCTAssertFalse(reopenedAfterChildDelete.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), afterParentDelete)

        let finalModel = try await openModel(at: root, note: note)
        XCTAssertEqual(finalModel.draft, afterParentDelete)
        let finalNodes = MindMapOutline.nodes(in: finalModel.draft)
        XCTAssertEqual(finalNodes.map(\.title), ["Plan", "Keep", "Another"])
        XCTAssertFalse(finalModel.draft.contains(parentCitation))
        XCTAssertFalse(finalModel.draft.contains(deepCitation))
        XCTAssertFalse(finalModel.draft.contains(removedCitation))
        XCTAssertFalse(finalModel.draft.contains(removedChildCitation))
        let finalPresentations = MindMapOutline.presentations(in: finalModel.draft, nodes: finalNodes)
        let finalKeep = try XCTUnwrap(finalNodes.first { $0.title == "Keep" })
        let finalAnother = try XCTUnwrap(finalNodes.first { $0.title == "Another" })
        XCTAssertEqual(finalPresentations[finalKeep.id]?.links.map(\.target), [keepCitation])
        XCTAssertEqual(finalPresentations[finalAnother.id]?.links.map(\.target), [anotherCitation])
        XCTAssertEqual(try Data(contentsOf: pdf), pdfBytes)
        XCTAssertEqual(try String(contentsOf: glossary, encoding: .utf8), glossaryText)
    }
}
