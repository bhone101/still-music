/// Stored independently of the library. Disabled means no EQ node in the graph.
public struct EqualizerSettings: Codable, Equatable, Sendable {
    public static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public var enabled: Bool
    public var gains: [Float]
    public var automaticPreamp: Bool
    public var manualPreamp: Float
    public init(enabled: Bool = false, gains: [Float] = Array(repeating: 0, count: 10), automaticPreamp: Bool = true, manualPreamp: Float = 0) {
        self.automaticPreamp = automaticPreamp
        self.manualPreamp = manualPreamp.isFinite ? min(12, max(-12, manualPreamp)) : 0
        self.enabled = enabled
        self.gains = (0..<10).map { index in
            let value = gains.indices.contains(index) ? gains[index] : 0
            return value.isFinite ? min(12, max(-12, value)) : 0
        }
    }
    private enum CodingKeys: String, CodingKey { case enabled, gains, automaticPreamp, manualPreamp }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enabled: try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false,
                  gains: try values.decodeIfPresent([Float].self, forKey: .gains) ?? [],
                  automaticPreamp: try values.decodeIfPresent(Bool.self, forKey: .automaticPreamp) ?? true,
                  manualPreamp: try values.decodeIfPresent(Float.self, forKey: .manualPreamp) ?? 0)
    }
    public var normalized: Self { Self(enabled: enabled, gains: gains, automaticPreamp: automaticPreamp, manualPreamp: manualPreamp) }
    /// Leave headroom for boosted bands; this is not a peak limiter.
    public var preamp: Float { automaticPreamp ? -max(0, normalized.gains.max() ?? 0) : normalized.manualPreamp }
}

public enum EqualizerPreset: String, CaseIterable, Identifiable {
    case flat = "Flat", bass = "Bass Boost", vocals = "Vocal", treble = "Treble Boost", shaped = "V-shaped", soft = "Softer highs"
    public var id: String { rawValue }
    public var gains: [Float] {
        switch self {
        case .flat: return Array(repeating: 0, count: 10)
        case .bass: return [4, 4, 3, 1, 0, 0, 0, 0, 0, 0]
        case .vocals: return [-2, -2, -1, 0, 1, 3, 3, 2, 0, 0]
        case .treble: return [0, 0, 0, 0, 0, 0, 1, 2, 3, 3]
        case .shaped: return [4, 3, 2, 0, -2, -2, 0, 2, 3, 4]
        case .soft: return [0, 0, 0, 0, 0, 0, -1, -2, -3, -4]
        }
    }
}
