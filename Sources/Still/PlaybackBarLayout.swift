import SwiftUI

/// Balance the two side groups so the transport stays centered in the bar.
struct PlaybackBarLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 680
        let frames = frames(for: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard subviews.count == 3 else { return [] }
        let spacing: CGFloat = 16
        let transportWidth = min(width, min(300, max(224, width * 0.35)))
        let sliderWidth = max(0, transportWidth - PlaybackProgress.enlargedTimeLabelsWidth)
        let extraWidth = min(width - transportWidth, sliderWidth * 0.5)
        let sideWidth = (width - transportWidth) / 2 - spacing
        let accessoriesWidth = subviews[2].sizeThatFits(.unspecified).width

        func height(_ index: Int, width: CGFloat) -> CGFloat {
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }

        if sideWidth >= max(170, accessoriesWidth) {
            let addedWidth = min(extraWidth, 2 * (sideWidth - accessoriesWidth))
            let progressWidth = transportWidth + addedWidth
            let trackWidth = sideWidth - addedWidth / 2
            let trackHeight = height(0, width: trackWidth)
            let transportHeight = height(1, width: progressWidth)
            let accessoriesHeight = height(2, width: sideWidth)
            let rowHeight = max(trackHeight, transportHeight, accessoriesHeight)
            return [
                CGRect(x: 0, y: (rowHeight - trackHeight) / 2, width: trackWidth, height: trackHeight),
                CGRect(x: (width - progressWidth) / 2, y: (rowHeight - transportHeight) / 2,
                       width: progressWidth, height: transportHeight),
                CGRect(x: width - sideWidth, y: (rowHeight - accessoriesHeight) / 2,
                       width: sideWidth, height: accessoriesHeight),
            ]
        }

        let progressWidth = transportWidth + extraWidth
        let transportHeight = height(1, width: progressWidth)
        let trackWidth = max(0, width - accessoriesWidth - spacing)
        let trackHeight = height(0, width: trackWidth)
        let accessoriesHeight = height(2, width: accessoriesWidth)
        let headerHeight = max(trackHeight, accessoriesHeight)
        return [
            CGRect(x: 0, y: (headerHeight - trackHeight) / 2, width: trackWidth, height: trackHeight),
            CGRect(x: (width - progressWidth) / 2, y: headerHeight + 8,
                   width: progressWidth, height: transportHeight),
            CGRect(x: width - accessoriesWidth, y: (headerHeight - accessoriesHeight) / 2,
                   width: accessoriesWidth, height: accessoriesHeight),
        ]
    }
}
