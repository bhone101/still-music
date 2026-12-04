import StillCore
import SwiftUI

private typealias TimerState<Value> = SwiftUI.State<Value>

struct SleepTimerButton: View {
    @ObservedObject var timer: PlaybackSleepTimer
    let start: (Duration) -> Void
    @TimerState private var showingTimer = false

    private static let minutes = [5, 15, 30, 45, 60, 90]

    var body: some View {
        Button { togglePlayerPopover { showingTimer.toggle() } } label: {
            Image(systemName: "clock")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(timer.deadline == nil ? Palette.muted : Palette.playBlue)
                .frame(width: 40, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sleep Timer")
        .accessibilityValue(timer.deadline == nil ? "Off" : "On")
        .help("Sleep Timer")
        .playerPopover(isPresented: $showingTimer) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sleep Timer").font(.headline)
                    if let deadline = timer.deadline {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let remaining = ContinuousClock.now.duration(to: deadline).components
                            let seconds = remaining.seconds + (remaining.attoseconds > 0 ? 1 : 0)
                            Text("Pauses in \(timeLabel(Double(seconds)))").monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Pause playback after").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.top, 4)

                VStack(spacing: 2) {
                    ForEach(Self.minutes, id: \.self) { minutes in
                        Button("\(minutes) minutes") {
                            start(.seconds(minutes * 60))
                            showingTimer = false
                        }
                    }
                    if timer.deadline != nil {
                        Divider().padding(.vertical, 4)
                        Button("Cancel Timer") {
                            timer.cancel()
                            showingTimer = false
                        }
                    }
                }
                .buttonStyle(PlayerPopoverActionStyle())
            }
            .padding(10)
            .frame(width: 200, alignment: .leading)
        }
    }
}
