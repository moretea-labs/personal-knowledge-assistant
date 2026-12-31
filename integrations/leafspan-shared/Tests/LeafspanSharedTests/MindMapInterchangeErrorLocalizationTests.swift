import Foundation
import Testing
@testable import LeafspanShared

@Suite("Mind Map Interchange & Shared Error Trilingual Localization")
struct MindMapInterchangeErrorLocalizationTests {
    private func assertDistinctTrilingual(_ describe: (LeafspanStudyLanguage) -> String) {
        let en = describe(.english)
        let zh = describe(.simplifiedChinese)
        let ja = describe(.japanese)
        #expect(!en.isEmpty)
        #expect(!zh.isEmpty)
        #expect(!ja.isEmpty)
        #expect(en != zh)
        #expect(en != ja)
        #expect(zh != ja)
    }

    @Test("LeafspanStudyLanguage.localized selects EN/ZH/JA")
    func studyLanguageLocalizedHelper() {
        #expect(LeafspanStudyLanguage.english.localized(en: "EN", zh: "ZH", ja: "JA") == "EN")
        #expect(LeafspanStudyLanguage.simplifiedChinese.localized(en: "EN", zh: "ZH", ja: "JA") == "ZH")
        #expect(LeafspanStudyLanguage.japanese.localized(en: "EN", zh: "ZH", ja: "JA") == "JA")
    }

    @Test("OPML import and export failures localize to EN/ZH/JA")
    func opmlFailuresTrilingual() {
        let importCases: [LeafspanOPMLMindMapImport.Failure] = [.empty, .invalid, .tooLarge, .tooDeep]
        for failure in importCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let exportCases: [LeafspanOPMLMindMapExport.Failure] = [.empty, .tooDeep]
        for failure in exportCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
    }

    @Test("MindNode and XMind failures localize to EN/ZH/JA")
    func mindNodeAndXMindFailuresTrilingual() {
        let mindNodeCases: [LeafspanMindNodeImport.Failure] = [.unsupported, .malformed, .tooLarge, .tooDeep]
        for failure in mindNodeCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let xmindCases: [LeafspanXMindImport.Failure] = [
            .unsupported, .malformed, .missingEntry, .tooLarge, .tooDeep, .failedToRead
        ]
        for failure in xmindCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let attachmentFailure = LeafspanXMindAttachmentFailure.unsupportedAttachment
        assertDistinctTrilingual { attachmentFailure.localizedDescription(for: $0) }
        #expect(attachmentFailure.errorDescription?.isEmpty == false)
    }

    @Test("Frontmatter tag and broken-link creator failures localize to EN/ZH/JA and preserve target")
    func tagAndBrokenLinkFailuresTrilingual() {
        let tagCases: [LeafspanFrontmatterTagError] = [.evictedPlaceholder, .symbolicLinkNotAllowed]
        for failure in tagCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let invalid = LeafspanBrokenLinkNoteCreator.Failure.invalidTarget("bad:target")
        let outside = LeafspanBrokenLinkNoteCreator.Failure.outsideWorkspace("../escape.md")
        for failure in [invalid, outside] {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(invalid.localizedDescription(for: lang).contains("bad:target"))
            #expect(outside.localizedDescription(for: lang).contains("../escape.md"))
        }
    }

    @Test("ShortNote, Trash, VersionHistory, and AudioTimeline failures localize to EN/ZH/JA")
    func workspaceLifecycleFailuresTrilingual() {
        assertDistinctTrilingual { LeafspanShortNoteStoreError.noReadableNotes.localizedDescription(for: $0) }
        #expect(LeafspanShortNoteStoreError.noReadableNotes.errorDescription?.isEmpty == false)

        let trashCases: [LeafspanDocumentTrashError] = [
            .outsideWorkspace, .symbolicLinkNotAllowed, .missingSourceItem,
            .protectedPath, .invalidTrashRecord, .missingTrashedItem,
            .cloudPlaceholderNotDownloaded
        ]
        for failure in trashCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let historyCases: [LeafspanDocumentVersionHistoryError] = [
            .outsideWorkspace, .symbolicLinkNotAllowed, .missingSourceFile,
            .cloudPlaceholderNotDownloaded, .snapshotNotFound,
            .deleteNotAllowedForSource, .unreadableVersion
        ]
        for failure in historyCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let audioCases: [LeafspanAudioTimelineStore.Failure] = [
            .invalidFileName, .pathEscapesPackage, .manifestInCloud, .manifestUnreadable
        ]
        for failure in audioCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
    }

    @Test("Attachment trash, safe copy, workspace isolation, and template failures localize to EN/ZH/JA")
    func fileAndTemplateFailuresTrilingual() {
        let attachmentTrashCases: [LeafspanAttachmentTrashError] = [
            .outsideWorkspace, .symbolicLinkNotAllowed, .missingSourceFile,
            .invalidTrashRecord, .missingTrashedFile, .cloudPlaceholderNotDownloaded
        ]
        for failure in attachmentTrashCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        let safeCopyCases: [LeafspanSafeCopyError] = [
            .symlinkNotAllowed("link.md"),
            .cloudPlaceholderNotDownloaded("cloud.md"),
            .destinationAlreadyExists("note.md")
        ]
        for failure in safeCopyCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(LeafspanSafeCopyError.symlinkNotAllowed("link.md").localizedDescription(for: lang).contains("link.md"))
            #expect(LeafspanSafeCopyError.destinationAlreadyExists("note.md").localizedDescription(for: lang).contains("note.md"))
        }

        let isolationOutside = LeafspanWorkspaceIsolationError.outsideWorkspace(path: "/tmp/a.md", workspaceRoot: "/vault")
        let isolationMissing = LeafspanWorkspaceIsolationError.missingSourceFile(path: "/vault/missing.md")
        for failure in [isolationOutside, isolationMissing] {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(isolationOutside.localizedDescription(for: lang).contains("/tmp/a.md"))
            #expect(isolationOutside.localizedDescription(for: lang).contains("/vault"))
            #expect(isolationMissing.localizedDescription(for: lang).contains("/vault/missing.md"))
        }

        let templateCases: [LeafspanTemplateError] = [.outsideWorkspace, .unreadableTemplate, .invalidDestination]
        for failure in templateCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
    }

    @Test("Community theme, path security, backup, ink package, starter guide, and text encoding failures localize to EN/ZH/JA")
    func securityBackupThemeAndInkFailuresTrilingual() {
        let themeCases: [LeafspanCommunityThemeError] = [
            .invalidFile,
            .invalidCSSFile,
            .invalidIdentifier,
            .fileTooLarge,
            .cssFileTooLarge,
            .invalidJSON,
        ]
        for failure in themeCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
        for lang in LeafspanStudyLanguage.allCases {
            let invalidCSS = LeafspanCommunityThemeError.invalidCSSFile.localizedDescription(for: lang)
            let tooLargeCSS = LeafspanCommunityThemeError.cssFileTooLarge.localizedDescription(for: lang)
            #expect(invalidCSS.contains("128 KB"))
            #expect(invalidCSS.contains(".css"))
            #expect(!invalidCSS.contains("64 KB"))
            #expect(tooLargeCSS.contains("128 KB"))
            #expect(!tooLargeCSS.contains("64 KB"))
            #expect(LeafspanCommunityThemeStore.localizedErrorMessage(for: LeafspanCommunityThemeError.cssFileTooLarge, language: lang) == tooLargeCSS)
        }
        #expect(LeafspanCommunityThemeError.validationFailed("custom detail").localizedDescription(for: .japanese) == "custom detail")

        let typoraCases: [TyporaThemeConversionError] = [.emptyInput, .inputTooLarge, .invalidThemeName]
        for failure in typoraCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
            for lang in LeafspanStudyLanguage.allCases {
                #expect(LeafspanCommunityThemeStore.localizedErrorMessage(for: failure, language: lang) == failure.localizedDescription(for: lang))
            }
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(TyporaThemeConversionError.inputTooLarge.localizedDescription(for: lang).contains("128 KB"))
        }

        let pathSecurityCases: [LeafspanPathSecurityError] = [
            .emptyPath,
            .nullByteDetected,
            .absolutePathNotAllowed("/etc/passwd"),
            .symlinkDetected("alias.md"),
            .escapesWorkspaceRoot(candidate: "/outside", root: "/vault")
        ]
        for failure in pathSecurityCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(LeafspanPathSecurityError.absolutePathNotAllowed("/etc/passwd").localizedDescription(for: lang).contains("/etc/passwd"))
            #expect(LeafspanPathSecurityError.symlinkDetected("alias.md").localizedDescription(for: lang).contains("alias.md"))
            #expect(LeafspanPathSecurityError.escapesWorkspaceRoot(candidate: "/outside", root: "/vault").localizedDescription(for: lang).contains("/outside"))
        }

        let backupCases: [LeafspanBackupError] = [
            .invalidManifest,
            .incompatibleVersion(dataVersion: 9, maxSupportedVersion: 2),
            .checksumMismatch(relativePath: "notes/a.md"),
            .missingPayloadFile(relativePath: "notes/b.md"),
            .unsafePath("../evil")
        ]
        for failure in backupCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
        for lang in LeafspanStudyLanguage.allCases {
            #expect(LeafspanBackupError.incompatibleVersion(dataVersion: 9, maxSupportedVersion: 2).localizedDescription(for: lang).contains("9"))
            #expect(LeafspanBackupError.checksumMismatch(relativePath: "notes/a.md").localizedDescription(for: lang).contains("notes/a.md"))
            #expect(LeafspanBackupError.missingPayloadFile(relativePath: "notes/b.md").localizedDescription(for: lang).contains("notes/b.md"))
            #expect(LeafspanBackupError.unsafePath("../evil").localizedDescription(for: lang).contains("../evil"))
        }

        let inkCases: [LeafspanInkPackageStore.Failure] = [
            .invalidPackage, .unsupportedSchema, .invalidIdentifier,
            .cloudPlaceholderEvicted, .invalidTemplatePDF, .templateTooLarge
        ]
        for failure in inkCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }

        assertDistinctTrilingual { LeafspanStarterGuideKit.Error.pdfGenerationFailed.localizedDescription(for: $0) }
        #expect(LeafspanStarterGuideKit.Error.pdfGenerationFailed.errorDescription?.isEmpty == false)

        let encodingCases: [LeafspanTextEncodingError] = [.binaryDataDetected, .unsupportedEncoding]
        for failure in encodingCases {
            assertDistinctTrilingual { failure.localizedDescription(for: $0) }
            #expect(failure.errorDescription?.isEmpty == false)
        }
    }
}
