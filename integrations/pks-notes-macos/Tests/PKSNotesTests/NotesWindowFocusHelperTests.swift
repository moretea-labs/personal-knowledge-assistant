import AppKit
import XCTest
@testable import PKSNotes

final class NotesWindowFocusHelperTests: XCTestCase {
    @MainActor
    func testResignActiveFieldEditorResignsSearchFieldEditor() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let textField = NSTextField(frame: NSRect(x: 16, y: 40, width: 220, height: 24))
        window.contentView?.addSubview(textField)

        XCTAssertTrue(window.makeFirstResponder(textField))
        let fieldEditor = window.firstResponder as? NSTextView
        XCTAssertNotNil(fieldEditor)
        XCTAssertTrue(fieldEditor?.isFieldEditor == true)

        XCTAssertTrue(NotesWindowFocusHelper.resignActiveFieldEditor(in: window))
        XCTAssertFalse((window.firstResponder as? NSTextView)?.isFieldEditor == true)
    }

    @MainActor
    func testResignActiveFieldEditorPreservesNonFieldEditorTextView() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 160))
        editor.isFieldEditor = false
        window.contentView?.addSubview(editor)

        XCTAssertTrue(window.makeFirstResponder(editor))
        XCTAssertTrue(window.firstResponder === editor)

        XCTAssertFalse(NotesWindowFocusHelper.resignActiveFieldEditor(in: window))
        XCTAssertTrue(window.firstResponder === editor)
    }

    @MainActor
    func testResignActiveFieldEditorReturnsFalseForNilWindowOrNonTextResponder() {
        XCTAssertFalse(NotesWindowFocusHelper.resignActiveFieldEditor(in: nil))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let button = NSButton(title: "Test", target: nil, action: nil)
        window.contentView?.addSubview(button)
        XCTAssertTrue(window.makeFirstResponder(button))

        XCTAssertFalse(NotesWindowFocusHelper.resignActiveFieldEditor(in: window))
        XCTAssertTrue(window.firstResponder === button)
    }
}
