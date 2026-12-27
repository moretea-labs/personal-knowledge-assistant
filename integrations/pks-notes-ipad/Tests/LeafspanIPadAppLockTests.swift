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
}
