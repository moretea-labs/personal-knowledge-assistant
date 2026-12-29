import Foundation
import XCTest
@testable import Leafspan

final class LeafspanIPadEditorFindReplaceTests: XCTestCase {
    func testMatchesCaseInsensitiveAndSensitive() {
        let text = "Alpha alpha ALPHA beta"
        let insensitive = IPadEditorFindReplaceEngine.matches(for: "alpha", in: text, caseSensitive: false)
        XCTAssertEqual(insensitive.count, 3)

        let sensitive = IPadEditorFindReplaceEngine.matches(for: "alpha", in: text, caseSensitive: true)
        XCTAssertEqual(sensitive.count, 1)
        XCTAssertEqual((text as NSString).substring(with: sensitive[0]), "alpha")
    }

    func testMatchesEmptyQueryOrTextReturnsEmpty() {
        XCTAssertTrue(IPadEditorFindReplaceEngine.matches(for: "", in: "hello", caseSensitive: false).isEmpty)
        XCTAssertTrue(IPadEditorFindReplaceEngine.matches(for: "a", in: "", caseSensitive: false).isEmpty)
    }

    func testMatchesUTF16RangesWithCJKAndEmoji() {
        let text = "🍃 笔记 Leafspan 笔记"
        let matches = IPadEditorFindReplaceEngine.matches(for: "笔记", in: text, caseSensitive: false)
        XCTAssertEqual(matches.count, 2)
        let ns = text as NSString
        XCTAssertEqual(ns.substring(with: matches[0]), "笔记")
        XCTAssertEqual(ns.substring(with: matches[1]), "笔记")
    }

    func testSteppedIndexWrapsAround() {
        XCTAssertEqual(IPadEditorFindReplaceEngine.steppedIndex(current: 0, delta: -1, count: 3), 2)
        XCTAssertEqual(IPadEditorFindReplaceEngine.steppedIndex(current: 2, delta: 1, count: 3), 0)
        XCTAssertEqual(IPadEditorFindReplaceEngine.steppedIndex(current: 0, delta: 1, count: 0), 0)
    }

    func testReplacingSingleMatchAndAdvancingIndex() {
        let text = "foo bar foo baz foo"
        guard let result = IPadEditorFindReplaceEngine.replacingMatch(
            at: 1,
            in: text,
            query: "foo",
            replacement: "qux",
            caseSensitive: false
        ) else {
            return XCTFail("Expected replacement result")
        }
        XCTAssertEqual(result.updated, "foo bar qux baz foo")
        XCTAssertEqual(result.matches.count, 2)
        XCTAssertEqual(result.nextIndex, 1)
        XCTAssertEqual((result.updated as NSString).substring(with: result.matches[result.nextIndex]), "foo")
    }

    func testReplacingAllMatches() {
        let text = "cat CAT dog Cat"
        guard let result = IPadEditorFindReplaceEngine.replacingAll(
            in: text,
            query: "cat",
            replacement: "fox",
            caseSensitive: false
        ) else {
            return XCTFail("Expected replace all result")
        }
        XCTAssertEqual(result.updated, "fox fox dog fox")
        XCTAssertEqual(result.replacedCount, 3)
    }

    func testReplacingAllWithEmptyStringDeletesMatches() {
        let text = "a-b-c"
        guard let result = IPadEditorFindReplaceEngine.replacingAll(
            in: text,
            query: "-",
            replacement: "",
            caseSensitive: true
        ) else {
            return XCTFail("Expected delete all result")
        }
        XCTAssertEqual(result.updated, "abc")
        XCTAssertEqual(result.replacedCount, 2)
    }

    func testNonOverlappingMatchesAdvancePastMatchEnd() {
        let matches = IPadEditorFindReplaceEngine.matches(for: "aa", in: "aaaa", caseSensitive: true)
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches[0], NSRange(location: 0, length: 2))
        XCTAssertEqual(matches[1], NSRange(location: 2, length: 2))
    }

    func testFindSessionOpenStepReplaceAndDocumentReset() {
        var session = IPadMarkdownFindSession()
        let text = "Leafspan alpha, LEAFSPAN beta, leafspan gamma"
        XCTAssertTrue(session.matches(in: text).isEmpty)

        session.query = "leafspan"
        let firstRange = session.open(in: text)
        XCTAssertTrue(session.isPresented)
        XCTAssertEqual(session.focusSequence, 1)
        XCTAssertEqual(firstRange, NSRange(location: 0, length: 8))
        XCTAssertEqual(session.matches(in: text).count, 3)

        let secondRange = session.step(delta: 1, in: text)
        XCTAssertEqual(session.matchIndex, 1)
        XCTAssertEqual(secondRange, NSRange(location: 16, length: 8))

        let wrappedBack = session.step(delta: -2, in: text)
        XCTAssertEqual(session.matchIndex, 2)
        XCTAssertEqual(wrappedBack, NSRange(location: 31, length: 8))

        session.replacement = "Note"
        guard let replacedOne = session.replaceCurrent(in: text) else {
            return XCTFail("Expected single replacement")
        }
        XCTAssertEqual(replacedOne.updated, "Leafspan alpha, LEAFSPAN beta, Note gamma")
        XCTAssertEqual(session.matchIndex, 0)
        XCTAssertEqual(replacedOne.scrollTo, NSRange(location: 0, length: 8))

        session.caseSensitive = true
        let resetRange = session.resetForQueryOrCaseChange(in: replacedOne.updated)
        XCTAssertEqual(session.matchIndex, 0)
        XCTAssertNil(resetRange)

        session.caseSensitive = false
        _ = session.resetForQueryOrCaseChange(in: replacedOne.updated)
        XCTAssertEqual(session.replaceAll(in: replacedOne.updated), "Note alpha, Note beta, Note gamma")

        session.matchIndex = 2
        session.resetForDocumentChange()
        XCTAssertEqual(session.matchIndex, 0)
        session.dismiss()
        XCTAssertFalse(session.isPresented)
        XCTAssertTrue(session.matches(in: text).isEmpty)
    }

    func testWholeWordMatchingRespectsBoundariesAndAdvancesPastPartialHit() {
        let text = "notes my_note scat cat note. (note)"
        let matches = IPadEditorFindReplaceEngine.matches(
            for: "note",
            in: text,
            caseSensitive: false,
            wholeWord: true
        )
        let ns = text as NSString
        XCTAssertEqual(matches.map { ns.substring(with: $0) }, ["note", "note"])
        XCTAssertEqual(matches.map(\.location), [23, 30])

        let catMatches = IPadEditorFindReplaceEngine.matches(
            for: "cat",
            in: text,
            caseSensitive: true,
            wholeWord: true
        )
        XCTAssertEqual(catMatches.count, 1)
        XCTAssertEqual(catMatches.first?.location, 19)
    }

    func testRegexMatchingValidationCaptureReplaceAndZeroLengthGuard() {
        XCTAssertNil(IPadEditorFindReplaceEngine.validateRegex(#"(\w+):(\d+)"#, useRegex: true))
        XCTAssertNotNil(IPadEditorFindReplaceEngine.validateRegex("[unclosed", useRegex: true))
        XCTAssertNil(IPadEditorFindReplaceEngine.validateRegex("[unclosed", useRegex: false))

        let invalidMatches = IPadEditorFindReplaceEngine.matches(
            for: "[unclosed",
            in: "hello [unclosed world",
            caseSensitive: false,
            useRegex: true
        )
        XCTAssertTrue(invalidMatches.isEmpty)

        // Zero-length regexes must not emit empty matches or corrupt text.
        XCTAssertTrue(IPadEditorFindReplaceEngine.matches(
            for: "a*",
            in: "bbb",
            caseSensitive: false,
            useRegex: true
        ).isEmpty)

        let text = "item:12 and tag:34"
        guard let replacedOne = IPadEditorFindReplaceEngine.replacingMatch(
            at: 0,
            in: text,
            query: #"(\w+):(\d+)"#,
            replacement: "$1=$2",
            caseSensitive: false,
            useRegex: true
        ) else {
            return XCTFail("Expected regex capture replacement")
        }
        XCTAssertEqual(replacedOne.updated, "item=12 and tag:34")
        XCTAssertEqual(replacedOne.matches.count, 1)

        guard let replacedAll = IPadEditorFindReplaceEngine.replacingAll(
            in: text,
            query: #"(\w+):(\d+)"#,
            replacement: "$1=$2",
            caseSensitive: false,
            useRegex: true
        ) else {
            return XCTFail("Expected regex replaceAll")
        }
        XCTAssertEqual(replacedAll.updated, "item=12 and tag=34")
        XCTAssertEqual(replacedAll.replacedCount, 2)
    }

    func testFindSessionWholeWordRegexAndErrorState() {
        var session = IPadMarkdownFindSession()
        let text = "note notes note-2 item:10"
        session.query = "note"
        session.wholeWord = true
        let first = session.open(in: text)
        XCTAssertEqual(first, NSRange(location: 0, length: 4))
        XCTAssertEqual(session.matches(in: text).count, 2)
        XCTAssertNil(session.regexError)

        session.useRegex = true
        session.wholeWord = false
        session.query = "[unclosed"
        XCTAssertNotNil(session.regexError)
        XCTAssertTrue(session.matches(in: text).isEmpty)

        session.query = #"item:(\d+)"#
        XCTAssertNil(session.regexError)
        XCTAssertEqual(session.resetForQueryOrCaseChange(in: text), NSRange(location: 18, length: 7))
        session.replacement = "id=$1"
        XCTAssertEqual(session.replaceAll(in: text), "note notes note-2 id=10")

        session.dismiss()
        XCTAssertNil(session.regexError)
    }

    func testFindBarLayoutPolicyAdaptsForCompactAndNarrowSplitContainers() {
        XCTAssertTrue(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: nil,
                isCompactSizeClass: true
            )
        )
        XCTAssertFalse(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: nil,
                isCompactSizeClass: false
            )
        )
        // iPhone portrait (~375-430pt) and iPad split-editor pane (~400-510pt) use compact layout.
        XCTAssertTrue(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: 393,
                isCompactSizeClass: true
            )
        )
        XCTAssertTrue(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: 440,
                isCompactSizeClass: false
            )
        )
        // iPhone landscape (~667+pt) and full-width iPad (~768+pt) use single-row layout.
        XCTAssertFalse(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: 667,
                isCompactSizeClass: true
            )
        )
        XCTAssertFalse(
            IPadEditorFindBarLayoutPolicy.usesCompactLayout(
                containerWidth: IPadEditorFindBarLayoutPolicy.compactWidthThreshold,
                isCompactSizeClass: false
            )
        )
    }
}
