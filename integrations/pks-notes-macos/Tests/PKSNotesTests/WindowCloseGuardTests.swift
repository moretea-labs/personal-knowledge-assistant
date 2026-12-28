import AppKit
import XCTest
@testable import PKSNotes

private final class StubWindowDelegate: NSObject, NSWindowDelegate {
    var shouldCloseResult = true
    var shouldCloseCallCount = 0
    var fullScreenOptionsToReturn: NSApplication.PresentationOptions?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shouldCloseCallCount += 1
        return shouldCloseResult
    }

    func window(
        _ window: NSWindow,
        willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
    ) -> NSApplication.PresentationOptions {
        fullScreenOptionsToReturn ?? proposedOptions
    }
}

final class WindowCloseGuardTests: XCTestCase {
    func testTitlebarDoubleClickActionResolvesSystemDefaultsValues() {
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: nil), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: ""), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "Fill"), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "Maximize"), .zoom)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "Minimize"), .minimize)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: " Minimize \n"), .minimize)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: "None"), .none)
        XCTAssertEqual(WindowTitlebarDoubleClickAction.resolve(defaultsValue: " None "), .none)
    }

    func testTitlebarDoubleClickPolicyGuardsAgainstDragAndDuplicateZoom() {
        let baseFrame = NSRect(x: 100, y: 100, width: 1000, height: 700)
        let zoomedFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let downPoint = NSPoint(x: 400, y: 690)

        XCTAssertTrue(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 2,
            isFullScreen: false,
            inTitlebarBand: true,
            isInteractiveControl: false,
            mouseDownLocation: downPoint,
            mouseUpLocation: NSPoint(x: 402, y: 691),
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: baseFrame
        ))

        // Reject if pointer dragged away between mouseDown and mouseUp.
        XCTAssertFalse(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 2,
            isFullScreen: false,
            inTitlebarBand: true,
            isInteractiveControl: false,
            mouseDownLocation: downPoint,
            mouseUpLocation: NSPoint(x: 420, y: 690),
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: baseFrame
        ))

        // Reject if macOS already changed the window frame on mouseDown (prevents zoom->revert).
        XCTAssertFalse(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 2,
            isFullScreen: false,
            inTitlebarBand: true,
            isInteractiveControl: false,
            mouseDownLocation: downPoint,
            mouseUpLocation: downPoint,
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: zoomedFrame
        ))

        // Reject interactive controls, non-titlebar clicks, and full-screen mode.
        XCTAssertFalse(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 2,
            isFullScreen: false,
            inTitlebarBand: true,
            isInteractiveControl: true,
            mouseDownLocation: downPoint,
            mouseUpLocation: downPoint,
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: baseFrame
        ))
        XCTAssertFalse(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 2,
            isFullScreen: true,
            inTitlebarBand: true,
            isInteractiveControl: false,
            mouseDownLocation: downPoint,
            mouseUpLocation: downPoint,
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: baseFrame
        ))
        XCTAssertFalse(WindowTitlebarDoubleClickPolicy.shouldTrigger(
            clickCount: 1,
            isFullScreen: false,
            inTitlebarBand: true,
            isInteractiveControl: false,
            mouseDownLocation: downPoint,
            mouseUpLocation: downPoint,
            mouseDownWindowFrame: baseFrame,
            currentWindowFrame: baseFrame
        ))
    }

    @MainActor
    func testAttachClearsStaleDownstreamDelegateWhenSwitchingWindows() {
        let model = NotesModel()
        let firstDelegate = StubWindowDelegate()
        firstDelegate.shouldCloseResult = false

        let firstWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        firstWindow.delegate = firstDelegate

        let secondWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        XCTAssertNil(secondWindow.delegate)

        let coordinator = WindowCloseGuard.Coordinator(
            model: model,
            chromeColor: .windowBackgroundColor,
            representedURL: nil,
            isDocumentEdited: false,
            onSwipeBack: nil,
            onSwipeForward: nil
        )

        coordinator.attach(to: firstWindow)
        XCTAssertTrue(firstWindow.delegate === coordinator)
        XCTAssertFalse(coordinator.windowShouldClose(firstWindow))
        XCTAssertEqual(firstDelegate.shouldCloseCallCount, 1)

        // Switching to a second window with no delegate must restore firstWindow.delegate
        // and clear the stale downstreamDelegate so secondWindow does not query firstDelegate.
        coordinator.attach(to: secondWindow)
        XCTAssertTrue(firstWindow.delegate === firstDelegate)
        XCTAssertTrue(secondWindow.delegate === coordinator)
        XCTAssertTrue(coordinator.windowShouldClose(secondWindow))
        XCTAssertEqual(firstDelegate.shouldCloseCallCount, 1)

        coordinator.detach()
        XCTAssertNil(secondWindow.delegate)
    }

    @MainActor
    func testAttachSetsRepresentedURLDocumentEditedAndStripsAutoHideToolbarInFullScreen() {
        let model = NotesModel()
        let downstream = StubWindowDelegate()
        downstream.fullScreenOptionsToReturn = [.fullScreen, .autoHideToolbar, .autoHideMenuBar]

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.delegate = downstream

        let sampleURL = URL(fileURLWithPath: "/tmp/leafspan-window-guard-test.md")
        let coordinator = WindowCloseGuard.Coordinator(
            model: model,
            chromeColor: .windowBackgroundColor,
            representedURL: sampleURL,
            isDocumentEdited: true,
            onSwipeBack: nil,
            onSwipeForward: nil
        )

        coordinator.attach(to: window)
        XCTAssertEqual(window.representedURL, sampleURL)
        XCTAssertTrue(window.isDocumentEdited)

        let options = coordinator.window(
            window,
            willUseFullScreenPresentationOptions: [.fullScreen, .autoHideToolbar]
        )
        XCTAssertTrue(options.contains(.fullScreen))
        XCTAssertTrue(options.contains(.autoHideMenuBar))
        XCTAssertFalse(options.contains(.autoHideToolbar))

        coordinator.detach()
        XCTAssertTrue(window.delegate === downstream)
    }

    func testMainWindowReopenPolicyOpensWindowOnlyWhenNoActiveMainWindowExists() {
        XCTAssertTrue(LeafspanMainWindowReopenPolicy.shouldOpenNewWindow(hasActiveMainWindow: false))
        XCTAssertFalse(LeafspanMainWindowReopenPolicy.shouldOpenNewWindow(hasActiveMainWindow: true))
    }

    @MainActor
    func testAppDelegateReopenInvokesRegisteredMainWindowOpenerWhenNoWindowsExist() {
        let delegate = PKSNotesAppDelegate()
        var openedCount = 0
        delegate.openMainWindowAction = {
            openedCount += 1
        }
        let handledByAppKit = delegate.applicationShouldHandleReopen(
            NSApplication.shared,
            hasVisibleWindows: false
        )
        XCTAssertFalse(handledByAppKit)
        XCTAssertEqual(openedCount, 1)
    }
}
