import CoreGraphics
import Foundation

/// Lifecycle, AppLock, and workspace-switch guards for local image annotation viewing and saving.
public enum LeafspanImageAnnotationSavePolicy: Sendable {
    public static func canLoad(isContentProtected: Bool) -> Bool {
        !isContentProtected
    }

    public static func canCopyImage(hasImage: Bool, isContentProtected: Bool) -> Bool {
        hasImage && !isContentProtected
    }

    public static func canBeginAnnotation(hasImage: Bool, isContentProtected: Bool) -> Bool {
        hasImage && !isContentProtected
    }

    public static func canStartSave(
        isSaving: Bool,
        isContentProtected: Bool,
        strokeCount: Int,
        overlaySize: CGSize
    ) -> Bool {
        guard !isSaving, !isContentProtected, strokeCount > 0 else {
            return false
        }
        return overlaySize.width.isFinite
            && overlaySize.height.isFinite
            && overlaySize.width > 1
            && overlaySize.height > 1
    }

    public static func canCommitSave(
        isCancelled: Bool,
        isSessionCurrent: Bool,
        isContentProtected: Bool,
        expectedWorkspaceRoot: URL?,
        currentWorkspaceRoot: URL?
    ) -> Bool {
        guard !isCancelled, isSessionCurrent, !isContentProtected else {
            return false
        }
        return expectedWorkspaceRoot?.standardizedFileURL.path == currentWorkspaceRoot?.standardizedFileURL.path
    }
}
