import Foundation

public struct SIDADSR: Codable, Equatable, Sendable {
    public static let range = 0...15

    public var attack: Int
    public var decay: Int
    public var sustain: Int
    public var release: Int

    public init(attack: Int = 0, decay: Int = 9, sustain: Int = 10, release: Int = 8) {
        self.attack = attack.clamped(to: Self.range)
        self.decay = decay.clamped(to: Self.range)
        self.sustain = sustain.clamped(to: Self.range)
        self.release = release.clamped(to: Self.range)
    }

    public var isInRange: Bool {
        [attack, decay, sustain, release].allSatisfy(Self.range.contains)
    }

    public var attackDecayByte: UInt8 { UInt8((attack << 4) | decay) }
    public var sustainReleaseByte: UInt8 { UInt8((sustain << 4) | release) }

    /// Nominal attack times of the sixteen rate values as the chip's data
    /// sheet lists them. Real chips deviate by a few percent.
    private static let nominalAttackSeconds: [Double] = [
        0.002, 0.008, 0.016, 0.024, 0.038, 0.056, 0.068, 0.080,
        0.100, 0.250, 0.500, 0.800, 1.0, 3.0, 5.0, 8.0,
    ]
    /// Decay and release run the same rate counter three times as long.
    private static var decayReleaseFactor: Double { 3 }

    public static func nominalAttackSeconds(rate: Int) -> Double {
        nominalAttackSeconds[rate.clamped(to: range)]
    }

    public static func nominalDecayReleaseSeconds(rate: Int) -> Double {
        nominalAttackSeconds(rate: rate) * decayReleaseFactor
    }
}

/// An instrument for one of the three chip voices of a SID song. It carries
/// only what a real chip voice can express: there is no output level and no
/// chip model here, both belong to the song.
public struct SIDInstrument: Codable, Equatable, Identifiable, Sendable {
    public static let pulseWidthRange = 0...4095

    public var id: UUID
    public var name: String
    public var color: InstrumentColor?
    public var adsr: SIDADSR
    /// Waveform of every sequence step that names none.
    public var baseWaveform: SIDWaveformMask
    public var pulseWidth: Int
    public var pulseWidthProgram: SIDPulseWidthProgram?
    public var vibrato: SIDVibrato?
    /// Routes the voice through the chip's filter (`$D417`).
    public var filterRouted: Bool
    /// Makes a triggered note claim the shared filter and run this program.
    public var filterProgram: SIDFilterProgram?
    public var sequence: SIDStepSequence

    public init(
        id: UUID = UUID(),
        name: String,
        color: InstrumentColor? = nil,
        adsr: SIDADSR = SIDADSR(),
        baseWaveform: SIDWaveformMask = .pulse,
        pulseWidth: Int = 2048,
        pulseWidthProgram: SIDPulseWidthProgram? = nil,
        vibrato: SIDVibrato? = nil,
        filterRouted: Bool = false,
        filterProgram: SIDFilterProgram? = nil,
        sequence: SIDStepSequence = SIDStepSequence()
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.adsr = adsr
        self.baseWaveform = baseWaveform
        self.pulseWidth = pulseWidth.clamped(to: Self.pulseWidthRange)
        self.pulseWidthProgram = pulseWidthProgram
        self.vibrato = vibrato
        self.filterRouted = filterRouted
        self.filterProgram = filterProgram
        self.sequence = sequence
    }
}
