import Foundation
import PaulincheCore

struct InstrumentVarianceRandomizer {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func centeredCents(maximum: Int) -> Double {
        centeredValue(maximum: maximum)
    }

    mutating func centeredValue(maximum: Int) -> Double {
        guard maximum > 0 else { return 0 }
        return ((nextUnitDouble() * 2) - 1) * Double(maximum)
    }

    mutating func positiveFrames(maximum: Int) -> Int {
        guard maximum > 0 else { return 0 }
        return min(maximum, Int(nextUnitDouble() * Double(maximum + 1)))
    }

    mutating func integer(in range: ClosedRange<Int>) -> Int {
        guard range.lowerBound < range.upperBound else { return range.lowerBound }
        let width = range.upperBound - range.lowerBound + 1
        return range.lowerBound + min(width - 1, Int(nextUnitDouble() * Double(width)))
    }

    mutating func positiveDouble(maximum: Double) -> Double {
        guard maximum > 0 else { return 0 }
        return nextUnitDouble() * maximum
    }

    private mutating func nextUnitDouble() -> Double {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        value = value ^ (value >> 31)
        return Double(value >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}

enum InstrumentPlaybackVariance {
    struct WavetableMotion: Equatable {
        var bankStartOffsetFrames: Double
        var frameScanPhaseOffsetCycles: Double

        static let neutral = WavetableMotion(bankStartOffsetFrames: 0, frameScanPhaseOffsetCycles: 0)
    }

    static func pitchCents(for instrument: Instrument?, randomizer: inout InstrumentVarianceRandomizer) -> Double {
        randomizer.centeredCents(maximum: instrument?.variance.pitchCents ?? 0)
    }

    static func volumeMultiplier(for instrument: Instrument?, randomizer: inout InstrumentVarianceRandomizer) -> Double {
        let percent = randomizer.centeredValue(maximum: instrument?.variance.volumePercent ?? 0)
        return max(0, 1 + (percent / 100.0))
    }

    static func startPhase(
        for instrument: Instrument?,
        effectOffsetFrames: Double? = nil,
        randomizer: inout InstrumentVarianceRandomizer
    ) -> Double {
        guard let instrument else { return max(0, effectOffsetFrames ?? 0) }
        switch instrument {
            case let .sample(sample):
                let maximumAdditionalOffset = max(0, min(sample.variance.startOffsetFrames, sample.frames.count - 1))
                let randomizedOffset = randomizer.positiveFrames(maximum: maximumAdditionalOffset)
                let baseFrame = effectOffsetFrames.map { max(0, $0) } ?? Double(sample.clampedStartOffsetFrame)
                let phase = baseFrame + Double(randomizedOffset)
                let maximumPhase = Double(max(0, sample.effectiveEndFrame - 1))
                return min(max(0, phase), maximumPhase)
            case let .wavetable(wavetable):
                let maximumAdditionalOffset = max(0, min(wavetable.variance.startOffsetFrames, wavetable.frameSize - 1))
                let randomizedOffset = randomizer.positiveFrames(maximum: maximumAdditionalOffset)
                return Double(randomizedOffset) / Double(max(1, wavetable.frameSize))
            case .sid:
                return 0
        }
    }

    static func wavetableMotion(
        for instrument: Instrument?,
        randomizer: inout InstrumentVarianceRandomizer
    ) -> WavetableMotion {
        guard case let .wavetable(wavetable)? = instrument, wavetable.frameCount > 1 else { return .neutral }

        let lastFrame = max(0, wavetable.frameCount - 1)
        let spread = min(lastFrame, max(0, wavetable.variance.bankStartFrames))
        let nominalStart = wavetable.synthProgram.timbreSweep.isEnabled
            ? Int((wavetable.synthProgram.timbreSweep.startPosition * Double(lastFrame)).rounded())
            : 0
        let lowerStart = max(0, nominalStart - spread)
        let upperStart = min(lastFrame, nominalStart + spread)
        let variedStart = randomizer.integer(in: lowerStart...upperStart)
        let scanPhaseMaximum = Double(wavetable.variance.scanPhasePercent) / 100.0

        return WavetableMotion(
            bankStartOffsetFrames: Double(variedStart - nominalStart),
            frameScanPhaseOffsetCycles: randomizer.positiveDouble(maximum: scanPhaseMaximum)
        )
    }
}

extension Instrument {
    var variance: InstrumentVariance {
        switch self {
            case let .sample(sample):
                sample.variance
            case let .wavetable(wavetable):
                wavetable.variance
            case .sid:
                InstrumentVariance()
        }
    }
}
