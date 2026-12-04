import SwiftUI

/// Native controls draw their labels at the system size. Reserve space for the
/// scaled control so it keeps its layout, focus, and accessibility behavior.
struct SettingsControlScale: ViewModifier {
    let scale: CGFloat

    func body(content: Content) -> some View {
        ScaledLayout(scale: scale) {
            content.font(.system(size: 13)).scaleEffect(scale)
        }
    }

    private struct ScaledLayout: Layout {
        let scale: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
            return CGSize(width: size.width * scale, height: size.height * scale)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}
