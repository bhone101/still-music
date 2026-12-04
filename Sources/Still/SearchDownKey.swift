import AppKit
import SwiftUI

// The AppKit field editor receives arrow keys before SwiftUI's key handlers.
// Intercept only plain Down while this search field owns the editor.
struct SearchDownKey: NSViewRepresentable {
    var isFocused: Bool
    var action: () -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.isFocused = isFocused
        view.action = action
    }

    final class KeyView: NSView {
        var isFocused = false
        var action: (() -> Bool)?
        private var monitor: Any?

        override func viewWillMove(toWindow window: NSWindow?) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            super.viewWillMove(toWindow: window)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isFocused, let window = self.window, event.window === window,
                      let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                      !editor.hasMarkedText(), event.specialKey == .downArrow,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      self.action?() == true else { return event }
                return nil
            }
        }
    }
}
