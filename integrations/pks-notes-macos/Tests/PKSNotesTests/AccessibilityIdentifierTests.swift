import XCTest
@testable import PKSNotes

final class AccessibilityIdentifierTests: XCTestCase {
    func testSidebarTabAccessibilityIdentifiersAreUniqueAndSlugified() {
        let ids = SidebarTab.allCases.map(\.accessibilityIdentifier)
        XCTAssertEqual(ids.count, Set(ids).count, "SidebarTab accessibility identifiers must be unique")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("pks-sidebar-"), "Unexpected prefix: \(id)")
            XCTAssertFalse(id.contains(" "), "SidebarTab identifier must not contain spaces: \(id)")
            XCTAssertEqual(id, id.lowercased(), "SidebarTab identifier must be lowercase: \(id)")
        }
        XCTAssertEqual(SidebarTab.shortNotes.accessibilityIdentifier, "pks-sidebar-short-notes")
    }

    func testSettingsPaneAccessibilityIdentifiersAreUniqueAndSlugified() {
        let ids = PKSNotesSettingsPane.allCases.map(\.accessibilityIdentifier)
        XCTAssertEqual(ids.count, Set(ids).count, "PKSNotesSettingsPane accessibility identifiers must be unique")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("pks-settings-pane-"), "Unexpected prefix: \(id)")
            XCTAssertFalse(id.contains(" "), "Settings pane identifier must not contain spaces: \(id)")
            XCTAssertNotEqual(id, "pks-settings-other-pane")
        }
        XCTAssertEqual(
            ids,
            [
                "pks-settings-pane-appearance",
                "pks-settings-pane-pro",
                "pks-settings-pane-search",
            ]
        )
    }

    func testContainerAccessibilityIdentifiersUseContainElement() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let contracts: [(file: String, identifier: String)] = [
            ("Sources/PKSNotes/MindMapCanvas.swift", "pks-mind-map-canvas"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-markdown-document-host"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-relationships-scroll"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-auxiliary-list-panel"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-markdown-edit-pane"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-note-row-\\(row.item.name)"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-dual-primary-note-pane"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-pdf-pane"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-markdown-read-pane"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-mind-map-source-pane"),
            ("Sources/PKSNotes/Chrome/StudyNotePaneView.swift", "pks-study-note-pane"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-inspector-dual-pane-source-bar"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-outline-list"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-pdf-annotations-list"),
            ("Sources/PKSNotes/Inspector/InspectorPanelView.swift", "pks-pdf-inspector-outline-list"),
            ("Sources/PKSNotes/PDFReaderFeedbackOverlays.swift", "pks-pdf-cited-regions-list"),
            ("Sources/PKSNotes/Session/SecondaryNotePaneView.swift", "pks-secondary-note-pane"),
            ("Sources/PKSNotes/Session/SecondaryWorkspacePaneView.swift", "pks-secondary-workspace-pane"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "pks-compact-document-header"),
            ("Sources/PKSNotes/NotesAppearanceSettings.swift", "pks-community-theme-preview"),
        ]
        for contract in contracts {
            let source = try String(contentsOf: packageRoot.appendingPathComponent(contract.file), encoding: .utf8)
            let target = ".accessibilityIdentifier(\"\(contract.identifier)\")"
            let lines = source.components(separatedBy: .newlines)
            let index = try XCTUnwrap(
                lines.firstIndex(where: { $0.contains(target) }),
                "Missing \(contract.identifier) in \(contract.file)"
            )
            let window = lines[max(0, index - 3)..<index].joined(separator: "\n")
            XCTAssertTrue(
                window.contains(".accessibilityElement(children: .contain)"),
                "\(contract.identifier) in \(contract.file) must be preceded by .accessibilityElement(children: .contain) so child nodes do not inherit the container identifier"
            )
        }
    }

    func testNavigationTitleToolbarIsWidthBoundedForNarrowWindows() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: packageRoot.appendingPathComponent("Sources/PKSNotes/PKSNotesApp.swift"),
            encoding: .utf8
        )
        let lines = source.components(separatedBy: .newlines)
        let historyIndex = try XCTUnwrap(
            lines.firstIndex(where: { $0.contains("ToolbarItem(id: \"navigation-history\", placement: .navigation)") }),
            "Missing navigation-history ToolbarItem in PKSNotesApp.swift"
        )
        let navIndex = try XCTUnwrap(
            lines.firstIndex(where: { $0.contains("ToolbarItem(id: \"document-title\", placement: .navigation)") }),
            "Missing conditional document-title ToolbarItem in PKSNotesApp.swift"
        )
        XCTAssertTrue(
            lines[max(0, navIndex - 2)..<navIndex].joined(separator: "\n").contains("if !isCompactToolbarTitle"),
            "document-title ToolbarItem must be omitted in narrow detail columns (< 660pt) so core .primaryAction controls stay visible"
        )
        XCTAssertLessThan(historyIndex, navIndex, "navigation-history must precede document-title in .navigation placement")
        let snippet = lines[navIndex..<min(lines.count, navIndex + 10)].joined(separator: "\n")
        XCTAssertTrue(
            snippet.contains("maxWidth: toolbarTitleMaxWidth"),
            "documentTitleToolbar must cap maxWidth inside .navigation ToolbarItem via responsive toolbarTitleMaxWidth so narrow windows keep core .primaryAction controls visible"
        )
        XCTAssertTrue(
            source.contains("@State private var toolbarTitleMaxWidth: CGFloat = 220"),
            "toolbarTitleMaxWidth must default to narrow-safe 220pt before geometry updates"
        )
        XCTAssertFalse(
            snippet.contains("idealWidth:"),
            "documentTitleToolbar must not force an idealWidth that prevents AppKit NSToolbar from shrinking in narrow windows"
        )
        XCTAssertTrue(
            snippet.contains(".clipped()"),
            "documentTitleToolbar must clip overflowing title/path text inside its .navigation ToolbarItem bounds"
        )
        XCTAssertTrue(
            snippet.contains(".layoutPriority(-1)"),
            "documentTitleToolbar must yield layout priority to history controls and .primaryAction toolbar items"
        )
        XCTAssertTrue(
            source.contains("pks-compact-document-header"),
            "Compact inline document header must render documentTitleToolbar when omitted from .navigation"
        )

        let titleBodyStart = try XCTUnwrap(
            lines.firstIndex(where: { $0.contains("private var documentTitleToolbar: some View") }),
            "Missing documentTitleToolbar definition in PKSNotesApp.swift"
        )
        let titleBodyEnd = try XCTUnwrap(
            lines[(titleBodyStart + 1)...].firstIndex(where: { $0.contains("private func copyCurrentFileName()") }),
            "Missing end of documentTitleToolbar definition in PKSNotesApp.swift"
        )
        let titleBody = lines[titleBodyStart..<titleBodyEnd].joined(separator: "\n")
        XCTAssertFalse(
            titleBody.contains(".frame(width: 360"),
            "documentTitleToolbar must not force a fixed width inside .navigation ToolbarItem"
        )
        XCTAssertTrue(
            titleBody.contains("let maxSlotWidth: CGFloat? = isCompactToolbarTitle ? nil : toolbarTitleMaxWidth"),
            "documentTitleToolbar must bind maxSlotWidth to toolbarTitleMaxWidth when inside .navigation and unlock full width when inline"
        )
        XCTAssertTrue(
            titleBody.contains(".frame(minWidth: 0, maxWidth: maxSlotWidth ?? .infinity, alignment: .leading)"),
            "documentTitleToolbar must keep its inner container flexible and bounded by maxSlotWidth so copy buttons stay inside .navigation bounds"
        )
    }

    func testWorkspaceToolbarOmitsConditionalToolbarItemsInsteadOfEmptySlots() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: packageRoot.appendingPathComponent("Sources/PKSNotes/PKSNotesApp.swift"),
            encoding: .utf8
        )
        let lines = source.components(separatedBy: .newlines)
        let start = try XCTUnwrap(
            lines.firstIndex(where: { $0.contains("private var workspaceToolbar: some ToolbarContent") }),
            "Missing workspaceToolbar in PKSNotesApp.swift"
        )
        let end = try XCTUnwrap(
            lines[(start + 1)...].firstIndex(where: { $0.contains("private func toggleOutline()") }),
            "Missing end of workspaceToolbar in PKSNotesApp.swift"
        )
        let body = lines[start..<end]
        for (offset, line) in body.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ToolbarItem(id: \"") || trimmed == "ToolbarItemGroup(placement: .primaryAction) {" {
                let nextLine = offset + 1 < body.count
                    ? body[start + offset + 1].trimmingCharacters(in: .whitespaces)
                    : ""
                if nextLine.hasPrefix("if let pdf = model.previewPDF") ||
                   nextLine.hasPrefix("if !isLivePreviewEngine") ||
                   nextLine.hasPrefix("if model.hasActiveMarkdownDocument") ||
                   nextLine.hasPrefix("if model.root != nil") ||
                   nextLine.hasPrefix("if ((model.hasActiveMarkdownDocument") {
                    XCTFail("Toolbar item at line \(start + offset + 1) wraps an empty conditional view instead of conditionally emitting the ToolbarItem: \(trimmed)")
                }
            }
        }
    }

    func testConditionalClearBackgroundButtonsDeclareContentShape() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let contracts: [(file: String, marker: String, expectedShape: String)] = [
            (
                "Sources/PKSNotes/NotesAppearanceSettings.swift",
                "selected == option ? Color.accentColor.opacity(0.14) : .clear",
                ".contentShape(RoundedRectangle(cornerRadius: 7))"
            ),
            (
                "Sources/PKSNotes/MacPDFHighlightReviewSheet.swift",
                "selectedColorFilter == nil",
                ".contentShape(Capsule())"
            ),
            (
                "Sources/PKSNotes/Editor/MarkdownFormattingToolbarView.swift",
                "isHovered ? LeafspanSemanticTokens.controlHoverFill(for: colorScheme) : .clear",
                ".contentShape("
            ),
        ]
        for contract in contracts {
            let source = try String(
                contentsOf: packageRoot.appendingPathComponent(contract.file),
                encoding: .utf8
            )
            let lines = source.components(separatedBy: .newlines)
            let index = try XCTUnwrap(
                lines.firstIndex(where: { $0.contains(contract.marker) }),
                "Missing \(contract.marker) in \(contract.file)"
            )
            let window = lines[index..<min(lines.count, index + 12)].joined(separator: "\n")
            XCTAssertTrue(
                window.contains(contract.expectedShape),
                "\(contract.file) around \(contract.marker) must declare \(contract.expectedShape) so unselected controls keep full hit-target and AX frames"
            )
        }
    }

    func testFramedIconButtonsDeclareContentShape() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let contracts: [(file: String, marker: String)] = [
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"plus\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"plus.square.on.square\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"pencil\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"ellipsis.circle\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"rectangle.split.2x1\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"minus.magnifyingglass\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"plus.magnifyingglass\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"viewfinder\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"square.and.pencil\")"),
            ("Sources/PKSNotes/MindMapCanvas.swift", "Image(systemName: \"square.and.arrow.up\")"),
            ("Sources/PKSNotes/Editor/LiveMarkdownFindBar.swift", "Image(systemName: \"chevron.up\")"),
            ("Sources/PKSNotes/Editor/LiveMarkdownFindBar.swift", "Image(systemName: \"chevron.down\")"),
            ("Sources/PKSNotes/ImageReaderView.swift", "Image(systemName: \"minus\")"),
            ("Sources/PKSNotes/ImageReaderView.swift", "Image(systemName: \"plus\")"),
            ("Sources/PKSNotes/LeafnoteCanvasView.swift", "Image(systemName: \"rectangle.3.group\")"),
            ("Sources/PKSNotes/PKSNotesApp.swift", "Image(systemName: \"xmark\")"),
            ("Sources/PKSNotes/Sidebar/SidebarShortNotesView.swift", "Image(systemName: \"mic.fill\")"),
            ("Sources/PKSNotes/Settings/ThemeSwatchCard.swift", "Image(systemName: \"ellipsis\")"),
        ]
        for contract in contracts {
            let source = try String(
                contentsOf: packageRoot.appendingPathComponent(contract.file),
                encoding: .utf8
            )
            let lines = source.components(separatedBy: .newlines)
            let index = try XCTUnwrap(
                lines.firstIndex(where: { $0.contains(contract.marker) }),
                "Missing \(contract.marker) in \(contract.file)"
            )
            let window = lines[index..<min(lines.count, index + 6)].joined(separator: "\n")
            XCTAssertTrue(
                window.contains(".contentShape(Rectangle())"),
                "\(contract.file) around \(contract.marker) must declare .contentShape(Rectangle()) so icon-only buttons keep full hit-target and AX frames"
            )
        }
    }

    func testAppearanceSettingsControlsExposeIdentifiersLabelsAndSelectedTraits() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let macSource = try [
            "Sources/PKSNotes/NotesAppearanceSettings.swift",
            "Sources/PKSNotes/Settings/ThemeSwatchCard.swift",
        ].map {
            try String(contentsOf: packageRoot.appendingPathComponent($0), encoding: .utf8)
        }.joined(separator: "\n")
        for required in [
            "idPrefix: \"pks-appearance-choice-\"",
            "idPrefix: \"pks-language-choice-\"",
            ".accessibilityIdentifier(\"pks-theme-card-\\(option.rawValue)\")",
            ".accessibilityIdentifier(\"pks-theme-tint-chrome-toggle\")",
            ".accessibilityIdentifier(\"pks-community-theme-actions-\" + String(id))",
            ".accessibilityIdentifier(\"pks-community-theme-preview-close\")",
            ".accessibilityIdentifier(\"pks-community-theme-preview-apply\")",
            ".accessibilityAddTraits(selected ? .isSelected : [])",
            ".accessibilityAddTraits(isSelected ? .isSelected : [])",
        ] {
            XCTAssertTrue(
                macSource.contains(required),
                "NotesAppearanceSettings.swift missing AX contract: \(required)"
            )
        }

        let ipadFiles = [
            "pks-notes-ipad/Sources/IPadAppearancePopover.swift",
            "pks-notes-ipad/Sources/IPadThemeSwatchCard.swift",
            "pks-notes-ipad/Sources/IPadSettingsView.swift",
        ]
        let ipadContents = try ipadFiles.reduce(into: [String: String]()) { dict, relPath in
            let url = packageRoot.deletingLastPathComponent().appendingPathComponent(relPath)
            dict[relPath] = try String(contentsOf: url, encoding: .utf8)
        }
        let ipadPopoverSource = try XCTUnwrap(ipadContents["pks-notes-ipad/Sources/IPadAppearancePopover.swift"])
        let ipadSwatchSource = try XCTUnwrap(ipadContents["pks-notes-ipad/Sources/IPadThemeSwatchCard.swift"])
        let ipadSettingsSource = try XCTUnwrap(ipadContents["pks-notes-ipad/Sources/IPadSettingsView.swift"])

        for required in [
            "presetIDPrefix: \"leafspan.appearance.themePreset\"",
            "communityIDPrefix: \"leafspan.appearance.communityTheme\"",
            ".accessibilityLabel(scale.displayName)",
            ".accessibilityAddTraits(selected ? .isSelected : [])",
            ".accessibilityRemoveTraits(selected ? [] : .isSelected)",
            ".accessibilityIdentifier(\"leafspan.appearance.readingScale.\\(scale.rawValue)\")",
            ".accessibilityIdentifier(\"leafspan.appearance.openSettings\")",
        ] {
            XCTAssertTrue(
                ipadPopoverSource.contains(required),
                "IPadAppearancePopover.swift missing AX contract: \(required)"
            )
        }

        for required in [
            "title: preset.displayName",
            "title: community.name",
            "accessibilityID: \"\\(presetIDPrefix).\\(preset.rawValue)\"",
            "accessibilityID: \"\\(communityIDPrefix).\\(community.id)\"",
            ".accessibilityLabel(title)",
            ".accessibilityAddTraits(selected ? .isSelected : [])",
            ".accessibilityRemoveTraits(selected ? [] : .isSelected)",
            ".accessibilityIdentifier(accessibilityID)",
        ] {
            XCTAssertTrue(
                ipadSwatchSource.contains(required),
                "IPadThemeSwatchCard.swift missing AX contract: \(required)"
            )
        }

        for required in [
            "presetIDPrefix: \"leafspan.settings.themePreset\"",
            "communityIDPrefix: \"leafspan.settings.communityTheme\"",
            ".accessibilityIdentifier(\"leafspan.settings.readingTheme\")",
        ] {
            XCTAssertTrue(
                ipadSettingsSource.contains(required),
                "IPadSettingsView.swift missing AX contract: \(required)"
            )
        }
    }

    func testAppearanceSettingsAndScrollOutlineExposeReadableAXLabels() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsURL = packageRoot.appendingPathComponent("Sources/PKSNotes/NotesAppearanceSettings.swift")
        let settingsSource = try String(contentsOf: settingsURL, encoding: .utf8)
        for required in [
            ".accessibilityLabel(label)\n                .accessibilityIdentifier(identifier)",
            ".accessibilityLabel(language.text(\"Editor Engine\"))\n                    .accessibilityIdentifier(\"pks-editor-engine-setting\")",
            ".accessibilityLabel(language.text(\"List presentation\"))\n                    .accessibilityIdentifier(\"pks-list-presentation-setting\")",
            ".accessibilityIdentifier(\"pks-theme-classic-disclosure\")",
            ".accessibilityIdentifier(\"pks-theme-tint-chrome-toggle\")",
        ] {
            XCTAssertTrue(
                settingsSource.contains(required),
                "NotesAppearanceSettings.swift missing readable AX label contract: \(required)"
            )
        }

        XCTAssertTrue(settingsSource.contains("en: \"More Classic Themes"))
        XCTAssertTrue(settingsSource.contains("en: \"Tint window chrome with theme\""))

        let outlineURL = packageRoot.appendingPathComponent("Sources/PKSNotes/MarkdownScrollOutline.swift")
        let outlineSource = try String(contentsOf: outlineURL, encoding: .utf8)
        XCTAssertTrue(
            outlineSource.contains(".accessibilityLabel(AppLanguage.current.text(\"Outline\"))\n        .accessibilityIdentifier(\"pks-markdown-scroll-outline\")"),
            "MarkdownScrollOutline.swift missing readable AX label for scroll outline container"
        )
    }

    func testToolbarTitleMaxWidthAndBreadcrumbBudgetPreventSliverCollapse() {
        // Wide Live Preview window (~1220pt window -> ~860pt detail column): gets full 460pt slot
        // and a readable parent-folder breadcrumb budget instead of crushing to 1.5pt.
        let wideLive = WorkspaceTitlebarHelper.toolbarTitleMaxWidth(detailWidth: 860, showsModePicker: false)
        XCTAssertEqual(wideLive, 460)
        XCTAssertEqual(WorkspaceTitlebarHelper.breadcrumbMaxWidth(availableSlotWidth: wideLive), 156)

        // Medium Live Preview window (~720pt detail column): scales smoothly to 320pt.
        let mediumLive = WorkspaceTitlebarHelper.toolbarTitleMaxWidth(detailWidth: 720, showsModePicker: false)
        XCTAssertEqual(mediumLive, 320)
        XCTAssertEqual(WorkspaceTitlebarHelper.breadcrumbMaxWidth(availableSlotWidth: mediumLive), 108)

        // Classic mode with 3-way mode picker on a medium window: reserves extra space for picker
        // and omits the inline breadcrumb cleanly rather than collapsing it to a sliver.
        let mediumClassic = WorkspaceTitlebarHelper.toolbarTitleMaxWidth(detailWidth: 720, showsModePicker: true)
        XCTAssertEqual(mediumClassic, 220)
        XCTAssertNil(WorkspaceTitlebarHelper.breadcrumbMaxWidth(availableSlotWidth: mediumClassic))

        // Invalid / zero widths fall back safely to 220pt.
        XCTAssertEqual(WorkspaceTitlebarHelper.toolbarTitleMaxWidth(detailWidth: 0, showsModePicker: false), 220)
        XCTAssertEqual(WorkspaceTitlebarHelper.toolbarTitleMaxWidth(detailWidth: .nan, showsModePicker: false), 220)
        XCTAssertNil(WorkspaceTitlebarHelper.breadcrumbMaxWidth(availableSlotWidth: .nan))
    }
}
