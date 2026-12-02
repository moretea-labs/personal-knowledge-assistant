import AppKit
import SwiftUI

/// Installs a close-decision hook without replacing SwiftUI's existing window delegate behavior.
struct WindowCloseGuard: NSViewRepresentable {
    @ObservedObject var model: NotesModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            context.coordinator.attach(to: view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.model = model
        context.coordinator.attach(to: view.window)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        weak var model: NotesModel?
        weak var window: NSWindow?
        private var downstreamDelegate: NSWindowDelegate?

        init(model: NotesModel) {
            self.model = model
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            // The document name is rendered once in the custom navigation toolbar.
            // Hide the native title/proxy so it cannot duplicate or drift from it.
            window.titleVisibility = .hidden
            if self.window === window, window.delegate === self { return }

            if let previousWindow = self.window, previousWindow.delegate === self {
                previousWindow.delegate = downstreamDelegate
            }

            self.window = window
            if let currentDelegate = window.delegate, currentDelegate !== self {
                downstreamDelegate = currentDelegate
            }
            window.delegate = self
        }

        func detach() {
            if let window, window.delegate === self {
                window.delegate = downstreamDelegate
            }
            window = nil
            downstreamDelegate = nil
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if downstreamDelegate?.windowShouldClose?(sender) == false {
                return false
            }
            return model?.confirmClosingNote() ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || downstreamDelegate?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if let downstreamDelegate, downstreamDelegate.responds(to: selector) {
                return downstreamDelegate
            }
            return super.forwardingTarget(for: selector)
        }
    }
}
