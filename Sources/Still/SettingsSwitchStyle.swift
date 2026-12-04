import SwiftUI

/// The native Mac switch can use the system accent in place of the requested tint.
struct SettingsSwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                Capsule()
                    .fill(configuration.isOn ? Palette.playBlue : Palette.line)
                    .frame(width: 64, height: 28)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(.white)
                            .strokeBorder(.black.opacity(0.12), lineWidth: 1)
                            .frame(width: 38, height: 24)
                            .padding(.horizontal, 2)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}
