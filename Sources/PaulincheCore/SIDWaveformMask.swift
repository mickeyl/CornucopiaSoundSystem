/// Waveform selection bits of a voice control register (`$D404` and its
/// siblings), without gate, sync, ring and test.
public struct SIDWaveformMask: OptionSet, Codable, Hashable, Sendable {
    private static let validBits: UInt8 = 0xf0

    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue & Self.validBits
    }

    public static let triangle = SIDWaveformMask(rawValue: 0x10)
    public static let sawtooth = SIDWaveformMask(rawValue: 0x20)
    public static let pulse = SIDWaveformMask(rawValue: 0x40)
    public static let noise = SIDWaveformMask(rawValue: 0x80)
    public static let all = SIDWaveformMask(rawValue: validBits)

    /// Selecting noise together with another waveform clears the noise shift
    /// register on a real chip and can leave the voice silent until the test
    /// bit reseeds it.
    public var combinesNoise: Bool {
        contains(.noise) && self != .noise
    }
}
