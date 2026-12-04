import AppKit
import SwiftUI

/// AppKit hides the title bar in its full-screen Space. Keep native buttons
/// available in the app's content until the normal title bar returns.
struct FullScreenWindowControls: NSViewRepresentable {
    let minimize: (NSWindow) -> Void

    func makeNSView(context: Context) -> Controls { Controls() }

    func updateNSView(_ view: Controls, context: Context) {
        view.minimize = minimize
    }

    final class Controls: NSView {
        var minimize: ((NSWindow) -> Void)?

        init() {
            super.init(frame: .zero)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])

            let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
            let buttons: [(NSWindow.ButtonType, String, Selector)] = [
                (.closeButton, "Close window", #selector(close)),
                (.miniaturizeButton, "Minimize window", #selector(minimizeWindow)),
                (.zoomButton, "Exit full screen", #selector(exitFullScreen)),
            ]
            for (kind, label, action) in buttons {
                guard let button = NSWindow.standardWindowButton(kind, for: style) else { continue }
                button.target = self
                button.action = action
                button.setAccessibilityLabel(label)
                button.toolTip = label
                stack.addArrangedSubview(button)
            }
        }

        required init?(coder: NSCoder) { nil }

        @objc private func close() { window?.performClose(nil) }

        @objc private func minimizeWindow() {
            if let window { minimize?(window) }
        }

        @objc private func exitFullScreen() { window?.toggleFullScreen(nil) }
    }
}
