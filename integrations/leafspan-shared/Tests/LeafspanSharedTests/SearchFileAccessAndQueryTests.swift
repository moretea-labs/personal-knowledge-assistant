import Foundation
import XCTest
@testable import LeafspanShared

final class SearchFileAccessAndQueryTests: XCTestCase {
    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testFileStampIfContainedMatchesRegularFileAndHandlesTrailingSlash() throws {
        let root = try makeTempDirectory(prefix: "leafspan-stamp-root")
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("notes/nested", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let note = sub.appendingPathComponent("alpha.md", isDirectory: false)
        let content = "# Alpha\nHello world\n"
        try content.write(to: note, atomically: true, encoding: .utf8)

        let rootPath = root.standardizedFileURL.path
        let canonicalRootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let stamp = try XCTUnwrap(
            LeafspanSearchFileAccess.fileStampIfContained(
                note,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath + "/"
            )
        )
        XCTAssertEqual(stamp.size, Int64(content.utf8.count))
        XCTAssertFalse(stamp.isDataless)
        XCTAssertGreaterThan(stamp.inode, 0)

        let loaded = try XCTUnwrap(LeafspanSearchFileAccess.readLocalMarkdown(note, maxBytes: 1024))
        XCTAssertEqual(loaded.text, content)
        XCTAssertEqual(loaded.bytes, content.utf8.count)
        XCTAssertNil(LeafspanSearchFileAccess.readLocalMarkdown(note, maxBytes: 4))
    }

    func testFileStampIfContainedRejectsSymlinksAndSharedPrefixSiblings() throws {
        let parent = try makeTempDirectory(prefix: "leafspan-stamp-sec")
        defer { try? FileManager.default.removeItem(at: parent) }

        let root = parent.appendingPathComponent("vault", isDirectory: true)
        let sibling = parent.appendingPathComponent("vault-other", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)

        let outsideFile = sibling.appendingPathComponent("secret.md", isDirectory: false)
        try "secret".write(to: outsideFile, atomically: true, encoding: .utf8)

        let leafSymlink = root.appendingPathComponent("link.md", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: leafSymlink, withDestinationURL: outsideFile)

        let dirSymlink = root.appendingPathComponent("linked-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: dirSymlink, withDestinationURL: sibling)
        let throughDirSymlink = dirSymlink.appendingPathComponent("secret.md", isDirectory: false)

        let rootPath = root.standardizedFileURL.path
        let canonicalRootPath = root.standardizedFileURL.resolvingSymlinksInPath().path

        XCTAssertNil(LeafspanSearchFileAccess.fileStampIfContained(outsideFile, inRootPath: rootPath, canonicalRootPath: canonicalRootPath))
        XCTAssertNil(LeafspanSearchFileAccess.fileStampIfContained(leafSymlink, inRootPath: rootPath, canonicalRootPath: canonicalRootPath))
        XCTAssertNil(LeafspanSearchFileAccess.fileStampIfContained(throughDirSymlink, inRootPath: rootPath, canonicalRootPath: canonicalRootPath))
        XCTAssertNil(LeafspanSearchFileAccess.readLocalMarkdown(leafSymlink, maxBytes: 1024))
    }

    func testFileStampIfContainedAcceptsCanonicalRootFallbackViaSymlinkedRoot() throws {
        let parent = try makeTempDirectory(prefix: "leafspan-stamp-canon")
        defer { try? FileManager.default.removeItem(at: parent) }

        let realRoot = parent.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
        let symlinkRoot = parent.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: realRoot)

        let note = realRoot.appendingPathComponent("guide.md", isDirectory: false)
        try "hello".write(to: note, atomically: true, encoding: .utf8)

        let stamp = LeafspanSearchFileAccess.fileStampIfContained(
            note,
            inRootPath: symlinkRoot.standardizedFileURL.path,
            canonicalRootPath: realRoot.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertNotNil(stamp)
        XCTAssertEqual(stamp?.size, 5)
    }

    func testWorkspaceSearchHanQuerySkipsPinyinFalsePositivesButMatchesExactHan() throws {
        let root = try makeTempDirectory(prefix: "leafspan-search-han")
        defer { try? FileManager.default.removeItem(at: root) }

        let exactURL = root.appendingPathComponent("note-exact.md", isDirectory: false)
        let homophoneURL = root.appendingPathComponent("note-homo.md", isDirectory: false)
        let homophoneNameURL = root.appendingPathComponent("发不计画.md", isDirectory: false)
        try "我们正在规划发布计划".write(to: exactURL, atomically: true, encoding: .utf8)
        try "我们正在查看发不计画".write(to: homophoneURL, atomically: true, encoding: .utf8)
        try "无关正文".write(to: homophoneNameURL, atomically: true, encoding: .utf8)

        let entries = [
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: exactURL, name: "note-exact.md", isMarkdown: true), insertionOrder: 0),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: homophoneURL, name: "note-homo.md", isMarkdown: true), insertionOrder: 1),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: homophoneNameURL, name: "发不计画.md", isMarkdown: true), insertionOrder: 2),
        ]

        let result = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "发布计划")
        XCTAssertEqual(result.hits.map(\.title), ["note-exact.md"])
    }

    func testWorkspaceSearchHanQueryFindsRomanizedFilenamesWithoutReadingBinary() throws {
        let root = try makeTempDirectory(prefix: "leafspan-search-han-romanized")
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("吉他谱", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let chinese = folder.appendingPathComponent("夜的钢琴曲五.pdf", isDirectory: false)
        let romanizedRoot = root.appendingPathComponent("ye-de-gang-qin-qu-five.pdf", isDirectory: false)
        let romanizedNested = folder.appendingPathComponent("ye-de-gang-qin-qu-nested.pdf", isDirectory: false)
        let unrelated = root.appendingPathComponent("readme.md", isDirectory: false)
        try Data([0, 255, 0]).write(to: chinese)
        try Data([1, 254, 1]).write(to: romanizedRoot)
        try Data([2, 253, 2]).write(to: romanizedNested)
        try "Other content".write(to: unrelated, atomically: true, encoding: .utf8)

        let entries = [
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: chinese, name: "夜的钢琴曲五.pdf", isMarkdown: false), insertionOrder: 0),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: romanizedRoot, name: "ye-de-gang-qin-qu-five.pdf", isMarkdown: false), insertionOrder: 1),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: romanizedNested, name: "ye-de-gang-qin-qu-nested.pdf", isMarkdown: false), insertionOrder: 2),
            LeafspanSearchEntry(item: LeafspanSearchDocument(url: unrelated, name: "readme.md", isMarkdown: true), insertionOrder: 3),
        ]

        let hanResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "夜的钢琴曲")
        XCTAssertEqual(
            Set(hanResult.hits.map(\.uri)),
            Set([chinese.path, romanizedRoot.path, romanizedNested.path])
        )
        XCTAssertEqual(hanResult.coverage.readFiles, 1)

        let pinyinResult = LeafspanWorkspaceSearch.search(entries: entries, root: root, query: "ye de gang qin qu")
        XCTAssertEqual(
            Set(pinyinResult.hits.map(\.uri)),
            Set([chinese.path, romanizedRoot.path, romanizedNested.path])
        )
    }

    func testWorkspaceSearchRespectsResultLimitAndZeroLimitWithoutReadingFiles() throws {
        let root = try makeTempDirectory(prefix: "leafspan-search-limit")
        defer { try? FileManager.default.removeItem(at: root) }

        var entries: [LeafspanSearchEntry] = []
        for idx in 0..<4 {
            let url = root.appendingPathComponent("item-\(idx).md", isDirectory: false)
            try "keyword beta \(idx)".write(to: url, atomically: true, encoding: .utf8)
            entries.append(
                LeafspanSearchEntry(
                    item: LeafspanSearchDocument(url: url, name: "item-\(idx).md", isMarkdown: true),
                    insertionOrder: idx
                )
            )
        }

        let zeroResult = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "beta",
            limits: .init(results: 0)
        )
        XCTAssertTrue(zeroResult.hits.isEmpty)
        XCTAssertEqual(zeroResult.coverage.readFiles, 0)

        let limited = LeafspanWorkspaceSearch.search(
            entries: entries,
            root: root,
            query: "beta",
            limits: .init(results: 2)
        )
        XCTAssertEqual(limited.hits.count, 2)
        XCTAssertTrue(limited.coverage.limited)
        XCTAssertEqual(limited.hits.map(\.title), ["item-0.md", "item-1.md"])
    }

    func testWorkspaceSearchSkipsLeafnoteWithSymlinkedDescriptor() throws {
        let parent = try makeTempDirectory(prefix: "leafspan-search-leafnote")
        defer { try? FileManager.default.removeItem(at: parent) }

        let root = parent.appendingPathComponent("vault", isDirectory: true)
        let pkg = root.appendingPathComponent("sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)

        let externalJSON = parent.appendingPathComponent("outside.json", isDirectory: false)
        try #"{"title":"needle-token"}"#.write(to: externalJSON, atomically: true, encoding: .utf8)
        let descriptor = pkg.appendingPathComponent("document.json", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: descriptor, withDestinationURL: externalJSON)

        let entry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: pkg, name: "sketch.leafnote", isMarkdown: false),
            insertionOrder: 0
        )
        let result = LeafspanWorkspaceSearch.search(entries: [entry], root: root, query: "needle-token")
        XCTAssertTrue(result.hits.isEmpty)
        XCTAssertEqual(result.coverage.skippedFiles, 1)
    }

    func testHandwrittenSearchReaderExtractsOCRAndSkipsSymlinksAndEvictedPlaceholders() throws {
        let parent = try makeTempDirectory(prefix: "leafspan-ocr-reader")
        defer { try? FileManager.default.removeItem(at: parent) }

        let pkg = parent.appendingPathComponent("Lecture.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)

        var descriptor = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: LeafspanInkPageID(rawValue: "page-1"),
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 1000, height: 1400))
                ),
                LeafspanInkPageDescriptor(
                    id: LeafspanInkPageID(rawValue: "page-2"),
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 1000, height: 1400))
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-1"),
                    pageID: LeafspanInkPageID(rawValue: "page-1")
                ),
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-2"),
                    pageID: LeafspanInkPageID(rawValue: "page-2")
                )
            ]
        )
        let page1 = descriptor.pages[0].id
        let page2 = descriptor.pages[1].id
        descriptor.recognizedTextByPage[page1.rawValue] = "Quantum mechanics"
        descriptor.recognizedTextByPage[page2.rawValue] = "Eigenvalue theorem"
        descriptor.nodes.append(
            LeafspanCanvasNode(pageID: page1, title: "Wavefunction", x: 0, y: 0, width: 100, height: 40)
        )

        let manifestURL = pkg.appendingPathComponent("manifest.json", isDirectory: false)
        try JSONEncoder().encode(descriptor).write(to: manifestURL, options: [.atomic])

        let extracted = LeafspanHandwrittenSearchReader.searchableText(atPackageURL: pkg)
        XCTAssertEqual(extracted, "Wavefunction Quantum mechanics Eigenvalue theorem")

        // Symlinked package must be rejected
        let symlinkPkg = parent.appendingPathComponent("Alias.leafnote", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkPkg, withDestinationURL: pkg)
        XCTAssertNil(LeafspanHandwrittenSearchReader.searchableText(atPackageURL: symlinkPkg))

        // Evicted .manifest.json.icloud must not fall back to legacy document.json
        try FileManager.default.removeItem(at: manifestURL)
        try Data("placeholder".utf8).write(to: pkg.appendingPathComponent(".manifest.json.icloud"))
        let legacyURL = pkg.appendingPathComponent("document.json", isDirectory: false)
        try JSONEncoder().encode(descriptor).write(to: legacyURL, options: [.atomic])
        XCTAssertNil(LeafspanHandwrittenSearchReader.searchableText(atPackageURL: pkg))
    }
}
