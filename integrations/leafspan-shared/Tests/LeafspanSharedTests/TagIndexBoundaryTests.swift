import XCTest
@testable import LeafspanShared

final class TagIndexBoundaryTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanTagIndexBoundaryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeUTF8(_ content: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: url)
    }

    func testMaxFilesZeroAndOneStopIndexingDeterministically() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let aURL = root.appendingPathComponent("a.md")
        let subDir = root.appendingPathComponent("sub", isDirectory: true)
        let bURL = subDir.appendingPathComponent("b.md")
        try writeUTF8("#alpha\n", to: aURL)
        try writeUTF8("#beta\n", to: bURL)

        let docs = [
            LeafspanDocument(url: aURL, kind: .markdown),
            LeafspanDocument(
                url: subDir,
                kind: .folder,
                children: [LeafspanDocument(url: bURL, kind: .markdown)]
            )
        ]

        let zeroFromDocs = LeafspanTagIndex.build(from: docs, root: root, maxFiles: 0)
        XCTAssertTrue(zeroFromDocs.documentsByPath.isEmpty)
        XCTAssertTrue(zeroFromDocs.tags.isEmpty)

        let oneFromDocs = LeafspanTagIndex.build(from: docs, root: root, maxFiles: 1)
        XCTAssertEqual(oneFromDocs.documentsByPath.count, 1)
        XCTAssertEqual(oneFromDocs.tags.map(\.id), ["alpha"])

        let zeroFromRoot = LeafspanTagIndex.build(root: root, maxFiles: 0)
        XCTAssertTrue(zeroFromRoot.documentsByPath.isEmpty)

        let oneFromRoot = LeafspanTagIndex.build(root: root, maxFiles: 1)
        XCTAssertEqual(oneFromRoot.documentsByPath.count, 1)
    }

    func testMaxBytesPerFileExactBoundaryAndZeroByteFile() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let emptyURL = root.appendingPathComponent("empty.md")
        let exactURL = root.appendingPathComponent("exact.md")
        let overURL = root.appendingPathComponent("over.md")

        let exactText = "#exact\n" // 7 bytes
        let overText = "#over1\nX" // 8 bytes
        try writeUTF8("", to: emptyURL)
        try writeUTF8(exactText, to: exactURL)
        try writeUTF8(overText, to: overURL)

        let index = LeafspanTagIndex.build(root: root, maxBytesPerFile: 7)
        XCTAssertEqual(Set(index.documentsByPath.keys), [exactURL.standardizedFileURL.path])
        XCTAssertNil(index.metadata(forPath: emptyURL.standardizedFileURL.path))
        XCTAssertNil(index.metadata(forPath: overURL.standardizedFileURL.path))
        XCTAssertEqual(index.tags.map(\.id), ["exact"])
    }

    func testHierarchicalTagDirectVsDocumentCountAndSorting() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/doc1.md": "Intro #Study #Study/Math #zeta",
            "/ws/doc2.md": "Notes #study/physics #alpha",
            "/ws/doc3.md": "Ref #beta"
        ])

        let byID = Dictionary(uniqueKeysWithValues: index.tags.map { ($0.id, $0) })
        let study = byID["study"]
        XCTAssertNotNil(study)
        XCTAssertEqual(study?.directCount, 1)
        XCTAssertEqual(study?.documentCount, 2)
        XCTAssertEqual(study?.name, "Study")

        let math = byID["study/math"]
        XCTAssertEqual(math?.directCount, 1)
        XCTAssertEqual(math?.documentCount, 1)

        // Highest documentCount comes first, ties sorted alphabetically by id.
        XCTAssertEqual(index.tags.first?.id, "study")
        let singleDocIDs = index.tags.dropFirst().map(\.id)
        XCTAssertEqual(singleDocIDs, singleDocIDs.sorted())
    }

    func testPathsMatchingTagIncludeChildrenToggleAndInvalidTags() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/parent.md": "Body #study",
            "/ws/child.md": "Body #study/algebra",
            "/ws/other.md": "Body #work"
        ])

        XCTAssertEqual(
            index.paths(matchingTag: "study", includeChildren: false),
            ["/ws/parent.md"]
        )
        XCTAssertEqual(
            index.paths(matchingTag: "STUDY", includeChildren: true),
            ["/ws/parent.md", "/ws/child.md"]
        )
        XCTAssertEqual(index.paths(matchingTag: "", includeChildren: true), [])
        XCTAssertEqual(index.paths(matchingTag: "   ", includeChildren: true), [])
        XCTAssertEqual(index.paths(matchingTag: "###", includeChildren: true), [])
    }

    func testPathsMatchingFrontmatterTagAliasesAndWildcard() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/a.md": """
            ---
            status: In Progress
            owner: Alice
            tags: [study/calculus]
            ---
            Note
            """,
            "/ws/b.md": """
            ---
            status: Done
            ---
            #work
            """,
            "/ws/c.md": "Plain body without frontmatter or tags"
        ])

        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "tag", value: nil)),
            ["/ws/a.md", "/ws/b.md"]
        )
        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "tags", value: "study")),
            ["/ws/a.md"]
        )
        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "status", value: "progress")),
            ["/ws/a.md"]
        )
        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "status", value: nil)),
            ["/ws/a.md", "/ws/b.md"]
        )
        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "owner", value: "alice")),
            ["/ws/a.md"]
        )
        XCTAssertEqual(
            index.paths(matchingFrontmatter: LeafspanFrontmatterFilter(key: "nonexistent", value: nil)),
            []
        )
    }

    func testSearchHitsBoundaryQueriesTagTruncationAndOrdering() throws {
        let p2URL = URL(fileURLWithPath: "/ws/Note 10.md")
        let p1URL = URL(fileURLWithPath: "/ws/Note 2.md")
        let missingURL = URL(fileURLWithPath: "/ws/Missing.md")

        let index = LeafspanTagIndex.build(fromContentsByPath: [
            p2URL.path: """
            ---
            status: review
            ---
            #t1 #t2 #t3 #t4 #t5
            """,
            p1URL.path: "#t1",
            missingURL.path: "#t1"
        ])

        let docs: [String: LeafspanDocument] = [
            p2URL.path: LeafspanDocument(url: p2URL, kind: .markdown),
            p1URL.path: LeafspanDocument(url: p1URL, kind: .markdown)
        ]

        XCTAssertTrue(index.searchHits(forQuery: "", documentsByPath: docs).isEmpty)
        XCTAssertTrue(index.searchHits(forQuery: "   \n", documentsByPath: docs).isEmpty)
        XCTAssertTrue(index.searchHits(forQuery: "#", documentsByPath: docs).isEmpty)
        XCTAssertTrue(index.searchHits(forQuery: "###", documentsByPath: docs).isEmpty)
        XCTAssertTrue(index.searchHits(forQuery: "plain search", documentsByPath: docs).isEmpty)

        let tagHits = index.searchHits(forQuery: " #t1 ", documentsByPath: docs)
        XCTAssertEqual(tagHits.map(\.title), ["Note 2", "Note 10"])
        XCTAssertEqual(tagHits[1].headingPath, "review")
        let snippet = try XCTUnwrap(tagHits[1].snippet)
        XCTAssertTrue(snippet.hasPrefix("#t1 · "))
        XCTAssertTrue(snippet.contains("#t4"))
        XCTAssertFalse(snippet.contains("#t5"))

        let fmHits = index.searchHits(forQuery: "status: review", documentsByPath: docs)
        XCTAssertEqual(fmHits.map(\.title), ["Note 10"])
        XCTAssertEqual(fmHits[0].snippet, "status: review · #t1 #t2 #t3 #t4")
    }

    func testBuildFromRootSkipsSymlinkedEntriesAndAllBundleExtensions() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let realURL = root.appendingPathComponent("real.md")
        try writeUTF8("#real\n", to: realURL)

        let linkFileURL = root.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: linkFileURL, withDestinationURL: realURL)

        let targetDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: targetDir) }
        try writeUTF8("#linkeddir\n", to: targetDir.appendingPathComponent("inside.md"))
        let linkDirURL = root.appendingPathComponent("linked-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkDirURL, withDestinationURL: targetDir)

        for ext in ["leafnote", "mindnode", "app", "xcworkspace", "xcodeproj"] {
            let inside = root
                .appendingPathComponent("bundle.\(ext)", isDirectory: true)
                .appendingPathComponent("hidden.md")
            try writeUTF8("#\(ext)\n", to: inside)
        }

        let index = LeafspanTagIndex.build(root: root)
        XCTAssertEqual(Set(index.documentsByPath.keys), [realURL.standardizedFileURL.path])
        XCTAssertEqual(index.tags.map(\.id), ["real"])
    }

    func testBuildFromDocumentsHonorsFolderAndFileIgnoreRules() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try writeUTF8("ignored-dir/\nsecret.md\n", to: root.appendingPathComponent(".leafspanignore"))

        let keepURL = root.appendingPathComponent("keep.md")
        let secretURL = root.appendingPathComponent("secret.md")
        let ignoredDir = root.appendingPathComponent("ignored-dir", isDirectory: true)
        let ignoredChildURL = ignoredDir.appendingPathComponent("note.md")
        try writeUTF8("#keep\n", to: keepURL)
        try writeUTF8("#secret\n", to: secretURL)
        try writeUTF8("#ignored\n", to: ignoredChildURL)

        let docs = [
            LeafspanDocument(url: keepURL, kind: .markdown),
            LeafspanDocument(url: secretURL, kind: .markdown),
            LeafspanDocument(
                url: ignoredDir,
                kind: .folder,
                children: [LeafspanDocument(url: ignoredChildURL, kind: .markdown)]
            )
        ]

        let index = LeafspanTagIndex.build(from: docs, root: root)
        XCTAssertEqual(Set(index.documentsByPath.keys), [keepURL.standardizedFileURL.path])
        XCTAssertEqual(index.tags.map(\.id), ["keep"])
    }

    func testMultiLevelHierarchyDirectZeroCountsDisplayNamePrecedenceAndFrontmatterKeys() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/a.md": """
            ---
            topic: Systems
            status: draft
            ---
            #Alpha/Beta/Gamma
            """,
            "/ws/b.md": """
            ---
            owner: Greyson
            status: done
            ---
            #alpha/beta/delta
            """
        ])

        let byID = Dictionary(uniqueKeysWithValues: index.tags.map { ($0.id, $0) })
        XCTAssertEqual(byID["alpha"]?.directCount, 0)
        XCTAssertEqual(byID["alpha"]?.documentCount, 2)
        XCTAssertEqual(byID["alpha"]?.name, "Alpha")

        XCTAssertEqual(byID["alpha/beta"]?.directCount, 0)
        XCTAssertEqual(byID["alpha/beta"]?.documentCount, 2)
        XCTAssertEqual(byID["alpha/beta"]?.name, "Alpha/Beta")

        XCTAssertEqual(byID["alpha/beta/gamma"]?.directCount, 1)
        XCTAssertEqual(byID["alpha/beta/delta"]?.directCount, 1)
        XCTAssertEqual(index.frontmatterKeys, ["owner", "status", "topic"])
    }

    func testMatchingTagDoesNotMatchSiblingPrefix() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/parent.md": "#study",
            "/ws/child.md": "#study/math",
            "/ws/sibling-word.md": "#studying",
            "/ws/sibling-num.md": "#study2"
        ])

        XCTAssertEqual(
            index.paths(matchingTag: "study", includeChildren: true),
            ["/ws/parent.md", "/ws/child.md"]
        )
        XCTAssertEqual(
            index.paths(matchingTag: "study", includeChildren: false),
            ["/ws/parent.md"]
        )
    }

    func testBuildFromRootSupportsMarkdownExtensionSkipsHiddenAndHonorsIgnoreRules() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try writeUTF8("ignored-dir/\nignored.md\n", to: root.appendingPathComponent(".leafspanignore"))
        let mdURL = root.appendingPathComponent("note.md")
        let markdownURL = root.appendingPathComponent("long.markdown")
        try writeUTF8("#short\n", to: mdURL)
        try writeUTF8("#long\n", to: markdownURL)
        try writeUTF8("#plain\n", to: root.appendingPathComponent("plain.txt"))
        try writeUTF8("#hidden\n", to: root.appendingPathComponent(".hidden.md"))
        try writeUTF8("#hiddendir\n", to: root.appendingPathComponent(".hidden-dir/inside.md"))
        try writeUTF8("#ignoredfile\n", to: root.appendingPathComponent("ignored.md"))
        try writeUTF8("#ignoreddir\n", to: root.appendingPathComponent("ignored-dir/inside.md"))

        let index = LeafspanTagIndex.build(root: root)
        XCTAssertEqual(
            Set(index.documentsByPath.keys),
            [mdURL.standardizedFileURL.path, markdownURL.standardizedFileURL.path]
        )
        XCTAssertEqual(Set(index.tags.map(\.id)), ["long", "short"])
    }

    func testBuildFromRootWorksWhenRootIsSymlink() throws {
        let realRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: realRoot) }

        let parent = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }

        let noteURL = realRoot.appendingPathComponent("linked.md")
        try writeUTF8("#via-symlink\n", to: noteURL)

        let symlinkRoot = parent.appendingPathComponent("ws-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: realRoot)

        let index = LeafspanTagIndex.build(root: symlinkRoot)
        XCTAssertEqual(index.documentsByPath.count, 1)
        XCTAssertEqual(index.tags.map(\.id), ["via-symlink"])
        XCTAssertEqual(
            Set(index.documentsByPath.keys),
            [noteURL.resolvingSymlinksInPath().standardizedFileURL.path]
        )
    }

    func testBuildFromDocumentsSkipsNonMarkdownKindsAndOutsideRootFiles() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let outside = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: outside) }

        let insideURL = root.appendingPathComponent("inside.md")
        let pdfURL = root.appendingPathComponent("doc.pdf")
        let outsideURL = outside.appendingPathComponent("outside.md")
        try writeUTF8("#inside\n", to: insideURL)
        try writeUTF8("#pdf\n", to: pdfURL)
        try writeUTF8("#outside\n", to: outsideURL)

        let docs = [
            LeafspanDocument(url: insideURL, kind: .markdown),
            LeafspanDocument(url: pdfURL, kind: .pdf),
            LeafspanDocument(url: outsideURL, kind: .markdown)
        ]

        let index = LeafspanTagIndex.build(from: docs, root: root)
        XCTAssertEqual(Set(index.documentsByPath.keys), [insideURL.standardizedFileURL.path])
        XCTAssertEqual(index.tags.map(\.id), ["inside"])
    }

    func testSearchHitsFrontmatterWildcardWithoutTagsOmitsSeparator() throws {
        let docURL = URL(fileURLWithPath: "/ws/Plain.md")
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            docURL.path: """
            ---
            status: draft
            ---
            Body without tags
            """
        ])
        let doc = LeafspanDocument(url: docURL, kind: .markdown)
        let hits = index.searchHits(forQuery: "status:*", documentsByPath: [docURL.path: doc])
        XCTAssertEqual(hits.count, 1)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.documentId, doc.id)
        XCTAssertEqual(hit.chunkId, "meta:\(doc.id)")
        XCTAssertEqual(hit.sourceType, "local")
        XCTAssertEqual(hit.score, 1.2)
        XCTAssertEqual(hit.snippet, "status: *")
        XCTAssertEqual(hit.headingPath, "draft")
    }

    func testShouldIncludeFilterSkipsExcludedFilesInBothBuildVariants() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let publicURL = root.appendingPathComponent("public.md").standardizedFileURL
        let secretURL = root.appendingPathComponent("secret.md").standardizedFileURL
        try writeUTF8("---\nclassification: open\n---\n#public #shared\n", to: publicURL)
        try writeUTF8("---\nclearance: top-secret\n---\n#private #shared\n", to: secretURL)

        let docs = [
            LeafspanDocument(url: publicURL, kind: .markdown),
            LeafspanDocument(url: secretURL, kind: .markdown)
        ]

        let fromDocs = LeafspanTagIndex.build(from: docs, root: root) { url in
            url.standardizedFileURL.path != secretURL.path
        }
        XCTAssertEqual(Set(fromDocs.documentsByPath.keys), [publicURL.path])
        XCTAssertEqual(fromDocs.tags.map(\.id), ["public", "shared"])
        XCTAssertEqual(fromDocs.tags.first(where: { $0.id == "shared" })?.documentCount, 1)
        XCTAssertEqual(fromDocs.frontmatterKeys, ["classification"])

        let fromRoot = LeafspanTagIndex.build(root: root) { url in
            url.standardizedFileURL.path != secretURL.path
        }
        XCTAssertEqual(fromRoot, fromDocs)
    }

    func testFilteringRecomputesHierarchicalCountsAndPreservesIdentityWhenUnchanged() {
        let index = LeafspanTagIndex.build(fromContentsByPath: [
            "/ws/public.md": "---\ntopic: math\n---\n#study #study/algebra #public",
            "/ws/secret.md": "---\nsecretKey: hidden\n---\n#study/calculus #secret"
        ])

        let unchanged = index.filtering { _ in true }
        XCTAssertEqual(unchanged, index)

        let filtered = index.filtering { $0 != "/ws/secret.md" }
        XCTAssertEqual(Set(filtered.documentsByPath.keys), ["/ws/public.md"])
        XCTAssertEqual(filtered.frontmatterKeys, ["topic"])
        let byID = Dictionary(uniqueKeysWithValues: filtered.tags.map { ($0.id, $0) })
        XCTAssertNil(byID["secret"])
        XCTAssertNil(byID["study/calculus"])
        XCTAssertEqual(byID["study"]?.directCount, 1)
        XCTAssertEqual(byID["study"]?.documentCount, 1)
        XCTAssertEqual(byID["study/algebra"]?.documentCount, 1)
    }
}
