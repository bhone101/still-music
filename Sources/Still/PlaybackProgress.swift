import AppKit
import StillCore
import SwiftUI

private typealias ComponentState<Value> = SwiftUI.State<Value>

struct PlaybackProgress: View {
    private static let spacing: CGFloat = 8
    private static let enlargedElapsedWidth: CGFloat = 40
    private static let enlargedRemainingWidth: CGFloat = 47
    static let enlargedTimeLabelsWidth = enlargedElapsedWidth + enlargedRemainingWidth + 2 * spacing

    @ObservedObject var model: PlayerModel
    @ObservedObject var clock: PlaybackClock
    var enlarged = false
    @ComponentState private var scrubbing = false
    @ComponentState private var scrubPosition: Double = 0
    var body: some View {
        HStack(spacing: Self.spacing) {
            Text(timeLabel(scrubbing ? scrubPosition : clock.position))
                .frame(width: enlarged ? Self.enlargedElapsedWidth : 36, alignment: .leading)
            PlaybackSlider(
                title: "Playback position",
                value: Binding(
                    get: { scrubbing ? scrubPosition : clock.position },
                    set: {
                        scrubPosition = $0
                        if !scrubbing { model.seek(to: $0) }
                    }),
                bounds: 0...max(model.current?.duration ?? 1, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubPosition = clock.position
                        scrubbing = true
                    } else {
                        model.seek(to: scrubPosition)
                        scrubbing = false
                    }
                },
                controlSize: enlarged ? .regular : .small
            )
            .disabled(model.current == nil)
            Text(
                model.current == nil
                    ? "0:00"
                    : "−"
                        + timeLabel(
                            max(0, (model.current?.duration ?? 0) - (scrubbing ? scrubPosition : clock.position)))
            )
            .frame(width: enlarged ? Self.enlargedRemainingWidth : 42, alignment: .trailing)
            .accessibilityLabel("Time remaining")
        }.font(.system(size: enlarged ? 11 : 10, design: .monospaced)).foregroundStyle(Palette.muted)
    }
}
