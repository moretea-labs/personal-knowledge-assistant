import Foundation
import XCTest
@testable import LeafspanShared

final class PDFHighlightDigestTests: XCTestCase {
    func testFormatterGroupsByPageAndIncludesNotesAndLinks() {
        let entries = [
            LeafspanPDFHighlightDigestEntry(
                id: "b",
                pageNumber: 5,
                kind: .underline,
                excerpt: "Entropy increases in isolated systems.",
                note: "Review derivation",
                citationLink: "[p.5](Thermo.pdf#page=5)"
            ),
            LeafspanPDFHighlightDigestEntry(
                id: "a",
                pageNumber: 2,
                kind: .highlight,
                excerpt: "First law expresses conservation of energy.",
                note: nil,
                citationLink: "[p.2](Thermo.pdf#page=2)"
            ),
            LeafspanPDFHighlightDigestEntry(
                id: "empty",
                pageNumber: 9,
                kind: .highlight,
                excerpt: "   ",
                note: nil,
                citationLink: nil
            ),
        ]

        let en = LeafspanPDFHighlightDigestFormatter.markdown(title: "Thermo", entries: entries, localizedChinese: false)
        XCTAssertTrue(en.contains("# Thermo — Study Digest"))
        XCTAssertTrue(en.contains("2 items across 2 pages · 1 note"))
        XCTAssertTrue(en.contains("## Page 2"))
        XCTAssertTrue(en.contains("## Page 5"))
        XCTAssertFalse(en.contains("## Page 9"))
        XCTAssertTrue(en.contains("> **[Underline]** Entropy increases in isolated systems."))
        XCTAssertTrue(en.contains("Note: Review derivation"))
        XCTAssertTrue(en.contains("[p.5](Thermo.pdf#page=5)"))
        let p2Index = en.range(of: "## Page 2")!.lowerBound
        let p5Index = en.range(of: "## Page 5")!.lowerBound
        XCTAssertLessThan(p2Index, p5Index)

        let zh = LeafspanPDFHighlightDigestFormatter.markdown(title: "热力学", entries: entries, localizedChinese: true)
        XCTAssertTrue(zh.contains("# 热力学 — 复习提纲"))
        XCTAssertTrue(zh.contains("## 第 2 页"))
        XCTAssertTrue(zh.contains("备注：Review derivation"))
    }

    func testFormatterEmptyEntries() {
        let md = LeafspanPDFHighlightDigestFormatter.markdown(title: "Empty", entries: [])
        XCTAssertTrue(md.contains("No highlights or notes yet."))
    }

    func testUniqueDigestURLDisambiguatesCollisions() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("leafspan-digest-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let pdf = dir.appendingPathComponent("Lecture.pdf")
        let first = LeafspanPDFHighlightDigestFormatter.uniqueDigestURL(for: pdf, fileManager: fm)
        XCTAssertEqual(first.lastPathComponent, "Lecture - Digest.md")
        try Data("a".utf8).write(to: first)

        let second = LeafspanPDFHighlightDigestFormatter.uniqueDigestURL(for: pdf, fileManager: fm)
        XCTAssertEqual(second.lastPathComponent, "Lecture - Digest 2.md")
    }

    func testReviewSessionQueueAndRestart() {
        let entries = [
            LeafspanPDFHighlightDigestEntry(id: "1", pageNumber: 1, excerpt: "One"),
            LeafspanPDFHighlightDigestEntry(id: "2", pageNumber: 3, excerpt: "Two", note: "Note two"),
            LeafspanPDFHighlightDigestEntry(id: "blank", pageNumber: 4, excerpt: ""),
        ]
        var session = LeafspanPDFHighlightReviewSession(entries: entries)
        XCTAssertEqual(session.totalCount, 2)
        XCTAssertEqual(session.currentCard?.id, "1")
        XCTAssertFalse(session.isRevealed)

        session.reveal()
        XCTAssertTrue(session.isRevealed)

        session.markAgain()
        XCTAssertEqual(session.requeuedCount, 1)
        XCTAssertEqual(session.reviewedCount, 0)
        XCTAssertEqual(session.currentCard?.id, "2")
        XCTAssertFalse(session.isRevealed)

        session.markGotIt()
        XCTAssertEqual(session.reviewedCount, 1)
        XCTAssertEqual(session.progressFraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(session.currentCard?.id, "1")

        session.markGotIt()
        XCTAssertTrue(session.isComplete)
        XCTAssertNil(session.currentCard)
        XCTAssertEqual(session.progressFraction, 1.0, accuracy: 0.001)

        session.restart()
        XCTAssertFalse(session.isComplete)
        XCTAssertEqual(session.reviewedCount, 0)
        XCTAssertEqual(session.requeuedCount, 0)
        XCTAssertEqual(session.currentCard?.id, "1")
    }
}
