import CoreGraphics
import Foundation
import Testing
@testable import LeafspanShared

@Suite("Image Annotation Save Policy")
struct ImageAnnotationSavePolicyTests {
    @Test("Blocks load, copy, and annotate while image is content-protected")
    func blocksProtectedActions() {
        #expect(LeafspanImageAnnotationSavePolicy.canLoad(isContentProtected: false))
        #expect(!LeafspanImageAnnotationSavePolicy.canLoad(isContentProtected: true))

        #expect(LeafspanImageAnnotationSavePolicy.canCopyImage(hasImage: true, isContentProtected: false))
        #expect(!LeafspanImageAnnotationSavePolicy.canCopyImage(hasImage: false, isContentProtected: false))
        #expect(!LeafspanImageAnnotationSavePolicy.canCopyImage(hasImage: true, isContentProtected: true))

        #expect(LeafspanImageAnnotationSavePolicy.canBeginAnnotation(hasImage: true, isContentProtected: false))
        #expect(!LeafspanImageAnnotationSavePolicy.canBeginAnnotation(hasImage: false, isContentProtected: false))
        #expect(!LeafspanImageAnnotationSavePolicy.canBeginAnnotation(hasImage: true, isContentProtected: true))
    }

    @Test("Enforces save preconditions on protection, strokes, busy state, and finite bounds")
    func enforcesStartSavePreconditions() {
        let validSize = CGSize(width: 400, height: 300)
        #expect(LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: false,
            isContentProtected: false,
            strokeCount: 1,
            overlaySize: validSize
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: true,
            isContentProtected: false,
            strokeCount: 1,
            overlaySize: validSize
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: false,
            isContentProtected: true,
            strokeCount: 1,
            overlaySize: validSize
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: false,
            isContentProtected: false,
            strokeCount: 0,
            overlaySize: validSize
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: false,
            isContentProtected: false,
            strokeCount: 1,
            overlaySize: CGSize(width: 1, height: 300)
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: false,
            isContentProtected: false,
            strokeCount: 1,
            overlaySize: CGSize(width: CGFloat.nan, height: 300)
        ))
    }

    @Test("Rejects disk commit on cancellation, stale session, AppLock, or workspace switch")
    func rejectsUnsafeSaveCommit() {
        let rootA = URL(fileURLWithPath: "/tmp/vault-a")
        let rootB = URL(fileURLWithPath: "/tmp/vault-b")
        let rootASlash = URL(fileURLWithPath: "/tmp/vault-a/")

        #expect(LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: false,
            isSessionCurrent: true,
            isContentProtected: false,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: rootASlash
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: true,
            isSessionCurrent: true,
            isContentProtected: false,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: rootA
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: false,
            isSessionCurrent: false,
            isContentProtected: false,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: rootA
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: false,
            isSessionCurrent: true,
            isContentProtected: true,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: rootA
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: false,
            isSessionCurrent: true,
            isContentProtected: false,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: rootB
        ))
        #expect(!LeafspanImageAnnotationSavePolicy.canCommitSave(
            isCancelled: false,
            isSessionCurrent: true,
            isContentProtected: false,
            expectedWorkspaceRoot: rootA,
            currentWorkspaceRoot: nil
        ))
    }
}
