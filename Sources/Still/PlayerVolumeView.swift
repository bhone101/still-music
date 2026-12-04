import SwiftUI

/// Keep high-frequency slider changes out of the library's observation graph.
@MainActor
final class PlayerVolume: ObservableObject {
    @Published var value: Double = 1 {
        didSet { if value != oldValue { onChange?(value) } }
    }
    var onChange: ((Double) -> Void)?
}

struct PlayerVolumeView: View {
    @ObservedObject var volume: PlayerVolume
    var enlarged = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: volume.value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: enlarged ? 17 : 12)).foregroundStyle(.secondary).frame(width: enlarged ? 22 : 18)
                .accessibilityHidden(true)
            PlaybackSlider(title: "App volume", value: $volume.value, bounds: 0...1,
                           controlSize: enlarged ? .regular : .small)
                .accessibilityValue("\(Int(volume.value * 100)) percent")
                .help("Volume for Still Music")
        }
    }
}

struct PlaybackSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    var controlSize: ControlSize = .small

    var body: some View {
        slider.labelsHidden().controlSize(controlSize)
    }

    @ViewBuilder private var slider: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Slider(value: $value, in: bounds, neutralValue: nil, label: {
                Text(title)
            }, onEditingChanged: onEditingChanged)
        } else {
            standardSlider
        }
        #else
        standardSlider
        #endif
    }

    private var standardSlider: some View {
        Slider(value: $value, in: bounds, onEditingChanged: onEditingChanged) { Text(title) }
    }
}
