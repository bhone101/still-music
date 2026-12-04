import AVFoundation

@MainActor enum PlaybackGraph {
    static func connect(
        _ engine: AVAudioEngine, sources: [AVAudioPlayerNode], format: AVAudioFormat,
        equalizer: EqualizerSettings, monoAudio: Bool
    ) {
        let destination: AVAudioMixerNode
        if monoAudio, format.channelCount > 1,
           let monoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1) {
            let downmix = AVAudioMixerNode()
            engine.attach(downmix)
            engine.connect(downmix, to: engine.mainMixerNode, format: monoFormat)
            // The native stereo downmix weights each side by 1/√2.
            // Reduce its gain to average the channels and leave headroom for surround mixes.
            downmix.outputVolume = format.channelCount == 2
                ? Float(0.5).squareRoot() : 1 / Float(format.channelCount)
            destination = downmix
        } else {
            destination = engine.mainMixerNode
        }

        guard equalizer.enabled else {
            for source in sources { engine.connect(source, to: destination, format: format) }
            return
        }
        // Mix both gapless player nodes before filtering so they share one EQ state.
        let input = AVAudioMixerNode()
        let eq = AVAudioUnitEQ(numberOfBands: 10)
        engine.attach(input)
        engine.attach(eq)
        for source in sources { engine.connect(source, to: input, format: format) }
        configure(eq, format: format, settings: equalizer)
        engine.connect(input, to: eq, format: format)
        engine.connect(eq, to: destination, format: format)
    }

    /// Updating an existing EQ leaves the engine, playback position, and queue intact.
    static func updateEqualizer(_ engine: AVAudioEngine, settings: EqualizerSettings) -> Bool {
        guard settings.enabled, let eq = engine.attachedNodes.compactMap({ $0 as? AVAudioUnitEQ }).first else { return false }
        configure(eq, format: eq.inputFormat(forBus: 0), settings: settings)
        return true
    }

    private static func configure(_ eq: AVAudioUnitEQ, format: AVAudioFormat, settings: EqualizerSettings) {
        let normalized = settings.normalized
        // Establish extra headroom before raising any band during a live update.
        if normalized.preamp < eq.globalGain { eq.globalGain = normalized.preamp }
        for (index, band) in eq.bands.enumerated() {
            let frequency = EqualizerSettings.frequencies[index]
            band.filterType = .parametric
            band.frequency = min(frequency, Float(format.sampleRate * 0.45))
            band.bandwidth = 1
            band.gain = normalized.gains[index]
            band.bypass = normalized.gains[index] == 0 || Double(frequency) >= format.sampleRate * 0.45
        }
        eq.globalGain = normalized.preamp
    }
}
