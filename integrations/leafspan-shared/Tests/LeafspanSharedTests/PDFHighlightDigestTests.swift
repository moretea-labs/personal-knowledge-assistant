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

        let en = LeafspanPDFHighlightDigestFormatter.markdown(title: "Thermo", entries: entries, language: .english)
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

        let zh = LeafspanPDFHighlightDigestFormatter.markdown(title: "热力学", entries: entries, language: .simplifiedChinese)
        XCTAssertTrue(zh.contains("# 热力学 — 复习提纲"))
        XCTAssertTrue(zh.contains("## 第 2 页"))
        XCTAssertTrue(zh.contains("> **[下划线]** Entropy increases in isolated systems."))
        XCTAssertTrue(zh.contains("备注：Review derivation"))

        let ja = LeafspanPDFHighlightDigestFormatter.markdown(title: "熱力学", entries: entries, language: .japanese)
        XCTAssertTrue(ja.contains("# 熱力学 — 学習ダイジェスト"))
        XCTAssertTrue(ja.contains("2 件のハイライト・メモ · 2 ページ · メモ 1 件"))
        XCTAssertTrue(ja.contains("## 2 ページ"))
        XCTAssertTrue(ja.contains("> **[下線]** Entropy increases in isolated systems."))
        XCTAssertTrue(ja.contains("メモ：Review derivation"))
    }

    func testFormatterEmptyEntriesAcrossLanguages() {
        XCTAssertTrue(LeafspanPDFHighlightDigestFormatter.markdown(title: "Empty", entries: [], language: .english).contains("No highlights or notes yet."))
        XCTAssertTrue(LeafspanPDFHighlightDigestFormatter.markdown(title: "空", entries: [], language: .simplifiedChinese).contains("暂无高亮或批注。"))
        XCTAssertTrue(LeafspanPDFHighlightDigestFormatter.markdown(title: "空", entries: [], language: .japanese).contains("ハイライトやメモはまだありません。"))
    }

    func testStudyLanguageResolutionSupportsEnglishChineseAndJapanese() {
        XCTAssertEqual(LeafspanStudyLanguage.resolve(preferredLanguages: ["ja-JP", "en-US"]), .japanese)
        XCTAssertEqual(LeafspanStudyLanguage.resolve(preferredLanguages: ["zh-Hans-CN", "en"]), .simplifiedChinese)
        XCTAssertEqual(LeafspanStudyLanguage.resolve(preferredLanguages: ["fr-FR", "ja"]), .japanese)
        XCTAssertEqual(LeafspanStudyLanguage.resolve(preferredLanguages: ["en-US"]), .english)
    }

    func testResolveDigestDestinationGuardsCloudPlaceholdersAndExistingFiles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("leafspan-digest-dest-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let pdf = dir.appendingPathComponent("Lecture.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdf)

        let direct = LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdf, fileManager: fm)
        XCTAssertEqual(direct, .writeDirect(dir.appendingPathComponent("Lecture - Digest.md")))

        let defaultDigest = dir.appendingPathComponent("Lecture - Digest.md")
        try Data("existing".utf8).write(to: defaultDigest)
        let conflict = LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdf, fileManager: fm)
        XCTAssertEqual(
            conflict,
            .existingConflict(
                existingURL: defaultDigest,
                newCopyURL: dir.appendingPathComponent("Lecture - Digest 2.md"),
                isCloudPlaceholder: false
            )
        )

        try fm.removeItem(at: defaultDigest)
        let evictedDigest = dir.appendingPathComponent(".Lecture - Digest.md.icloud")
        try Data().write(to: evictedDigest)
        let cloudConflict = LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdf, fileManager: fm)
        XCTAssertEqual(
            cloudConflict,
            .existingConflict(
                existingURL: defaultDigest,
                newCopyURL: dir.appendingPathComponent("Lecture - Digest 2.md"),
                isCloudPlaceholder: true
            )
        )

        try fm.removeItem(at: pdf)
        let evictedPDF = dir.appendingPathComponent(".Lecture.pdf.icloud")
        try Data().write(to: evictedPDF)
        XCTAssertEqual(
            LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdf, fileManager: fm),
            .cloudUnavailable
        )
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

    func testReviewSessionReconcilePreservesQueueAndCountsAcrossJumpAndEdits() {
        let initial = [
            LeafspanPDFHighlightDigestEntry(id: "1", pageNumber: 1, excerpt: "First"),
            LeafspanPDFHighlightDigestEntry(id: "2", pageNumber: 2, excerpt: "Second", note: "Old note"),
            LeafspanPDFHighlightDigestEntry(id: "3", pageNumber: 3, excerpt: "Third"),
        ]
        var session = LeafspanPDFHighlightReviewSession(entries: initial)
        session.markAgain() // queue: ["2", "3", "1"], requeuedCount = 1
        session.markGotIt() // queue: ["3", "1"], reviewedCount = 1 ("2" completed)
        XCTAssertEqual(session.currentCard?.id, "3")

        // User jumped to PDF, updated note on "1", deleted "2" (wait: let's keep "2" and add "4", then delete "2" in second step)
        let updatedWithAddition = [
            LeafspanPDFHighlightDigestEntry(id: "1", pageNumber: 1, excerpt: "First", note: "Added note"),
            LeafspanPDFHighlightDigestEntry(id: "2", pageNumber: 2, excerpt: "Second", note: "Old note"),
            LeafspanPDFHighlightDigestEntry(id: "3", pageNumber: 3, excerpt: "Third"),
            LeafspanPDFHighlightDigestEntry(id: "4", pageNumber: 5, excerpt: "Fourth"),
        ]
        session.reconciled(with: updatedWithAddition)
        XCTAssertEqual(session.reviewedCount, 1)
        XCTAssertEqual(session.requeuedCount, 1)
        XCTAssertEqual(session.queue.map { session.cards[$0].id }, ["3", "1", "4"])
        XCTAssertEqual(session.cards.first(where: { $0.id == "1" })?.note, "Added note")

        // Now delete completed card "2"
        let afterDeletingCompleted = updatedWithAddition.filter { $0.id != "2" }
        session.reconciled(with: afterDeletingCompleted)
        XCTAssertEqual(session.reviewedCount, 0)
        XCTAssertEqual(session.queue.map { session.cards[$0].id }, ["3", "1", "4"])
    }
}
