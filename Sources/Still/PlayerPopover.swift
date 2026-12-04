import AppKit
import SwiftUI

private typealias PopoverState<Value> = SwiftUI.State<Value>

func togglePlayerPopover(_ action: () -> Void) {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction, action)
}

extension View {
    func playerPopover<Content: View>(
        isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        popover(isPresented: isPresented) {
            let background = Color(nsColor: .windowBackgroundColor)
            content()
                .background(background)
                .presentationBackground(background)
                .background(PlayerPopoverOpeningFade())
        }
    }
}

private struct PlayerPopoverOpeningFade: NSViewRepresentable {
    func makeNSView(context: Context) -> OpeningFadeView { OpeningFadeView() }
    func updateNSView(_ view: OpeningFadeView, context: Context) {}

    final class OpeningFadeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

            // Fade the native popover window, including its arrow and shadow.
            window.alphaValue = 0
            DispatchQueue.main.async { [weak self, weak window] in
                guard let window else { return }
                guard self?.window === window else {
                    window.alphaValue = 1
                    return
                }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    window.animator().alphaValue = 1
                }
            }
        }
    }
}

struct PlayerPopoverActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ActionRow(configuration: configuration)
    }

    private struct ActionRow: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @PopoverState private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(isEnabled ? Palette.ink : Palette.muted)
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(
                    isEnabled && (hovering || configuration.isPressed) ? Palette.selected : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}
