import SwiftUI

struct SidebarLabel: View {
    let title: String
    let icon: String
    let selected: Bool
    let textScale: CGFloat

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(selected ? Palette.playBlue : Palette.muted).frame(width: 22)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13 * textScale, weight: selected ? .semibold : .regular))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).frame(height: 34 * max(1, textScale))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .background(selected ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
            .help(title)
    }
}

struct SidebarFocusIndicator: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .overlay(alignment: .leading) {
                if focused {
                    Capsule().fill(Palette.muted)
                        .frame(width: 3, height: 14)
                        .padding(.leading, 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
