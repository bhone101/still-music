import AppKit
import SwiftUI

/// Shared action descriptions keep the contextual menu and row button identical.
indirect enum SongAction {
    case command(String, enabled: Bool = true, destructive: Bool = false, () -> Void)
    case submenu(String, [SongAction])
    case separator

    @MainActor static func menu(_ actions: [SongAction]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in actions {
            switch action {
            case let .command(title, enabled, destructive, perform):
                let item = CommandItem(title: title, perform: perform)
                item.isEnabled = enabled
                if destructive {
                    item.attributedTitle = NSAttributedString(string: title, attributes: [
                        .foregroundColor: enabled ? NSColor.systemRed : NSColor.disabledControlTextColor
                    ])
                }
                menu.addItem(item)
            case let .submenu(title, children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = Self.menu(children)
                menu.addItem(item)
            case .separator: menu.addItem(.separator())
            }
        }
        return menu
    }

    @MainActor private final class CommandItem: NSMenuItem {
        let perform: () -> Void
        init(title: String, perform: @escaping () -> Void) {
            self.perform = perform
            super.init(title: title, action: #selector(invoke), keyEquivalent: "")
            target = self
        }
        required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        @objc private func invoke() { if isEnabled { perform() } }
    }
}

/// Unlike SwiftUI Menu, this stores no menu tree while a row is scrolling.
/// Read selection and enabled states at the moment the user opens it.
struct SongActionButton: NSViewRepresentable {
    let title: String
    let actions: () -> [SongAction]

    func makeNSView(context: Context) -> MenuButton { MenuButton() }
    func updateNSView(_ button: MenuButton, context: Context) {
        button.actions = actions
        button.setAccessibilityLabel(title)
    }

    final class MenuButton: NSButton {
        var actions: () -> [SongAction] = { [] }
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            isBordered = false
            image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
            imagePosition = .imageOnly
            contentTintColor = .secondaryLabelColor
            toolTip = "Song actions"
            setAccessibilityRole(.popUpButton)
            target = self
            action = #selector(openMenu)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        @objc private func openMenu() {
            let menu = SongAction.menu(actions())
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY), in: self)
        }
    }
}
