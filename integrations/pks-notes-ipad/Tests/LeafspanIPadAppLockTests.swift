import XCTest
@testable import Leafspan

private final class StubAppLockEvaluator: IPadAppLockAuthEvaluating {
    var biometryKind: IPadBiometryKind = .faceID
    var available = true
    var unavailableMessage: String?
    var nextResult: IPadAppLockAuthResult = .authenticated
    private(set) var evaluateCallCount = 0

    func canAuthenticate() -> (available: Bool, errorMessage: String?) {
        (available, unavailableMessage)
    }

    func evaluate(reason: String) async -> IPadAppLockAuthResult {
        evaluateCallCount += 1
        return nextResult
    }
}

@MainActor
final class LeafspanIPadAppLockTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var now: Date!
    private var evaluator: StubAppLockEvaluator!

    override func setUp() {
        super.setUp()
        suiteName = "leafspan.tests.applock.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        now = Date(timeIntervalSince1970: 1_800_000_000)
        evaluator = StubAppLockEvaluator()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        evaluator = nil
        super.tearDown()
    }

    private func makeController() -> IPadAppLockController {
        IPadAppLockController(
            defaults: defaults,
            evaluator: evaluator,
            nowProvider: { [weak self] in self?.now ?? Date() }
        )
    }

    func testDefaultStateDoesNotLockOrShield() {
        let controller = makeController()
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(controller.privacyBlurEnabled)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)

        controller.handleScenePhase(.inactive)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        controller.handleScenePhase(.background)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isLocked)
    }

    func testPrivacyBlurOnlyShieldsWhenInactiveOrBackgrounded() {
        let controller = makeController()
        controller.setPrivacyBlurEnabled(true)

        controller.handleScenePhase(.inactive)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
        XCTAssertFalse(controller.isLocked)

        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
        XCTAssertFalse(controller.isLocked)
    }

    func testEnabledAppLockStartsLockedOnColdLaunch() {
        defaults.set(true, forKey: IPadAppLockController.enabledKey)
        let controller = makeController()

        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(controller.isLocked)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
    }

    func testAutoLockDelayRespectsElapsedTime() async {
        let controller = makeController()
        let enabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabled)
        controller.setAutoLockDelay(.fiveMinutes)

        controller.handleScenePhase(.background)
        XCTAssertTrue(controller.isPrivacyShieldVisible)

        // 2 minutes later -> should NOT lock
        now = now.addingTimeInterval(120)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)

        // Background again, 6 minutes later -> should lock
        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(360)
        XCTAssertTrue(controller.shouldLockOnForeground(now: now))
        controller.handleScenePhase(.active)
        XCTAssertTrue(controller.isLocked)
        XCTAssertTrue(controller.isPrivacyShieldVisible)
    }

    func testUnlockFailureAndCancelKeepAppLocked() async {
        defaults.set(true, forKey: IPadAppLockController.enabledKey)
        let controller = makeController()

        evaluator.nextResult = .failed("Biometry not recognized")
        let failedResult = await controller.unlock()
        XCTAssertFalse(failedResult)
        XCTAssertTrue(controller.isLocked)
        XCTAssertEqual(controller.lastErrorMessage, "Biometry not recognized")

        evaluator.nextResult = .cancelled
        let cancelledResult = await controller.unlock()
        XCTAssertFalse(cancelledResult)
        XCTAssertTrue(controller.isLocked)
        XCTAssertNil(controller.lastErrorMessage)

        evaluator.nextResult = .authenticated
        let successResult = await controller.unlock()
        XCTAssertTrue(successResult)
        XCTAssertFalse(controller.isLocked)
        XCTAssertFalse(controller.isPrivacyShieldVisible)
    }

    func testDisableAppLockRequiresAuthentication() async {
        let controller = makeController()
        let enabled = await controller.setAppLockEnabled(true)
        XCTAssertTrue(enabled)

        evaluator.nextResult = .cancelled
        let disabledOnCancel = await controller.setAppLockEnabled(false)
        XCTAssertFalse(disabledOnCancel)
        XCTAssertTrue(controller.isEnabled)

        evaluator.nextResult = .authenticated
        let disabledOnAuth = await controller.setAppLockEnabled(false)
        XCTAssertTrue(disabledOnAuth)
        XCTAssertFalse(controller.isEnabled)
    }

    func testEnableAppLockFailsWhenDeviceAuthUnavailable() async {
        evaluator.available = false
        evaluator.unavailableMessage = "No passcode set"
        let controller = makeController()

        let result = await controller.setAppLockEnabled(true)
        XCTAssertFalse(result)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(controller.lastErrorMessage, "No passcode set")
    }

    private func makeTestNoteURL(_ relativePath: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-lock-tests")
            .appendingPathComponent(relativePath)
    }

    func testPerNoteLockPersistsAndProtectsContent() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Secret.md")

        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        let locked = await controller.setNoteLocked(true, for: noteURL, title: "Secret")
        XCTAssertTrue(locked)
        XCTAssertTrue(controller.isNoteLocked(noteURL))
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertFalse(controller.isNoteUnlockedForSession(noteURL))

        let reloaded = makeController()
        XCTAssertTrue(reloaded.isNoteLocked(noteURL))
        XCTAssertTrue(reloaded.isNoteContentProtected(noteURL))
    }

    func testPerNoteUnlockFailureCancelAndSuccess() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Journal.md")
        let locked = await controller.setNoteLocked(true, for: noteURL, title: "Journal")
        XCTAssertTrue(locked)

        evaluator.nextResult = .failed("Try again")
        let failed = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertFalse(failed)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertEqual(controller.lastErrorMessage, "Try again")

        evaluator.nextResult = .cancelled
        let cancelled = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertFalse(cancelled)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
        XCTAssertNil(controller.lastErrorMessage)

        evaluator.nextResult = .authenticated
        let unlocked = await controller.unlockNote(at: noteURL, title: "Journal")
        XCTAssertTrue(unlocked)
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))
        XCTAssertTrue(controller.isNoteUnlockedForSession(noteURL))
    }

    func testPerNoteSessionUnlockRelocksAfterBackgroundDelay() async {
        let controller = makeController()
        controller.setAutoLockDelay(.fiveMinutes)
        let noteURL = makeTestNoteURL("Finance.md")
        _ = await controller.setNoteLocked(true, for: noteURL, title: "Finance")
        _ = await controller.unlockNote(at: noteURL, title: "Finance")
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(120)
        controller.handleScenePhase(.active)
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))

        controller.handleScenePhase(.background)
        now = now.addingTimeInterval(360)
        controller.handleScenePhase(.active)
        XCTAssertTrue(controller.isNoteContentProtected(noteURL))
    }

    func testRemoveNoteLockRequiresAuthentication() async {
        let controller = makeController()
        let noteURL = makeTestNoteURL("Private.md")
        _ = await controller.setNoteLocked(true, for: noteURL, title: "Private")

        evaluator.nextResult = .cancelled
        let denied = await controller.setNoteLocked(false, for: noteURL, title: "Private")
        XCTAssertFalse(denied)
        XCTAssertTrue(controller.isNoteLocked(noteURL))

        evaluator.nextResult = .authenticated
        let removed = await controller.setNoteLocked(false, for: noteURL, title: "Private")
        XCTAssertTrue(removed)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertFalse(controller.isNoteContentProtected(noteURL))
    }

    func testPerNoteLockFailsWhenDeviceAuthUnavailable() async {
        evaluator.available = false
        evaluator.unavailableMessage = "No passcode set"
        let controller = makeController()
        let noteURL = makeTestNoteURL("Blocked.md")

        let result = await controller.setNoteLocked(true, for: noteURL, title: "Blocked")
        XCTAssertFalse(result)
        XCTAssertFalse(controller.isNoteLocked(noteURL))
        XCTAssertEqual(controller.lastErrorMessage, "No passcode set")
    }

    func testReconcileLocationChangeMigratesLockedAndPrunesDeletedNote() async {
        let controller = makeController()
        let oldURL = makeTestNoteURL("FolderA/Secret.md")
        let movedURL = makeTestNoteURL("FolderB/SecretRenamed.md")
        _ = await controller.setNoteLocked(true, for: oldURL, title: "Secret")
        _ = await controller.unlockNote(at: oldURL, title: "Secret")

        controller.reconcileLocationChange(from: oldURL, to: movedURL)
        XCTAssertFalse(controller.isNoteLocked(oldURL))
        XCTAssertTrue(controller.isNoteLocked(movedURL))
        XCTAssertTrue(controller.isNoteUnlockedForSession(movedURL))

        controller.reconcileLocationChange(from: movedURL, to: nil)
        XCTAssertFalse(controller.isNoteLocked(movedURL))
        XCTAssertTrue(controller.lockedNotePaths.isEmpty)
        XCTAssertTrue(controller.unlockedNotePaths.isEmpty)
    }
}
