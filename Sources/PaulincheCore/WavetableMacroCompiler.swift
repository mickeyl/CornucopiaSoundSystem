import Foundation

/// A wavetable synth program compiled to the 50 Hz tick grid the OCS player
/// runs on. One entry per VBlank tick: which bank frame Paula's pointer shows,
/// how the channel period is scaled (8.8 fixed point), and how the channel
/// volume is scaled (0..64). The host chip renderer replays the same macro,
/// so macOS and Amiga playback stay tick- and value-identical.
public struct WavetableTickMacro: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// 8.8 fixed-point period multiplier; 256 = unchanged pitch.
        public static let unityPeriodScale = 256
        /// 0..64 volume multiplier; 64 = unchanged volume.
        public static let unityVolumeScale = 64

        public var frameIndex: Int
        public var periodScale: Int
        public var volumeScale: Int

        public init(frameIndex: Int, periodScale: Int, volumeScale: Int) {
            self.frameIndex = max(0, frameIndex)
            self.periodScale = min(4096, max(16, periodScale))
            self.volumeScale = min(64, max(0, volumeScale))
        }
    }

    public var entries: [Entry]
    public var loopStart: Int
    public var isNoteLocked = false
    /// Original bank clock retained when a sequence expands a decimated macro.
    public var bankTiming: BankTiming?

    public struct BankTiming: Equatable, Sendable {
        public var count: Int
        public var loopStart: Int
        public var step: Int
    }

    public func bankTick(atEntry index: Int) -> Int {
        guard let timing = bankTiming else { return index * ticksPerEntry }
        let position = index * ticksPerEntry / timing.step
        let entry = position < timing.count ? position
            : timing.loopStart + (position - timing.loopStart) % (timing.count - timing.loopStart)
        return entry * timing.step
    }
    /// How many 50 Hz ticks each entry is held for. 1 is the normal case; a
    /// slow modulation trades tick resolution — which it does not use anyway —
    /// for the wall-clock span the fixed-size table can cover.
    public var ticksPerEntry: Int

    public init(entries: [Entry], loopStart: Int, ticksPerEntry: Int = 1) {
        self.entries = entries.isEmpty
            ? [Entry(frameIndex: 0, periodScale: Entry.unityPeriodScale, volumeScale: Entry.unityVolumeScale)]
            : entries
        self.loopStart = min(max(0, loopStart), self.entries.count - 1)
        self.ticksPerEntry = max(1, ticksPerEntry)
    }

    /// A static macro carries no modulation; the exporter can skip it and the
    /// player treats the instrument as a plain looping wave.
    public var isStatic: Bool {
        entries.count == 1
            && entries[0].frameIndex == 0
            && entries[0].periodScale == Entry.unityPeriodScale
            && entries[0].volumeScale == Entry.unityVolumeScale
    }

    public func entry(atTick tick: Int) -> Entry {
        entry(atTick: tick, anchorTick: nil)
    }

    /// With an anchor, the loop segment locks to the song's tick grid from
    /// the first wrap on: a voice whose trigger sits at grid tick `anchorTick`
    /// then reads the same loop entry any other anchored voice reads at the
    /// same grid time. The one-shot part and the first linear traversal of
    /// the loop segment play exactly as compiled (the attack must run from
    /// its start), so the one phase jump happens at the first wrap.
    public func entry(atTick tick: Int, anchorTick: Int?) -> Entry {
        entries[entryIndex(atTick: tick, anchorTick: anchorTick)]
    }

    /// Only the bank follows the pattern clock. Pitch and volume retain their
    /// per-note attack/decay, including on simultaneous retriggers.
    public func anchoringTimbre(atTick anchor: Int) -> WavetableTickMacro {
        let anchoredEntries = (0..<(entries.count * ticksPerEntry)).map { tick in
            var result = entry(atTick: tick)
            result.frameIndex = entry(atTick: anchor + tick).frameIndex
            return result
        }
        // Expand held entries: an odd groove seed can fall between two
        // decimated entries. Both clocks must still advance on the right tick.
        var result = WavetableTickMacro(entries: anchoredEntries, loopStart: loopStart * ticksPerEntry)
        result.isNoteLocked = isNoteLocked
        return result
    }

    /// Resolves the compiled tick index as well as its entry. The host uses
    /// this to apply per-trigger frame-position variance at the exact same
    /// loop/beat-synced macro phase as the OCS-compatible base program.
    public func entryIndex(atTick tick: Int, anchorTick: Int?) -> Int {
        // Everything below counts in entries, not ticks: with a decimated
        // macro the anchor has to be folded down too, or the beat-locked loop
        // phase would advance `ticksPerEntry` times too fast.
        let step = max(1, ticksPerEntry)
        let position = max(0, tick) / step
        guard position >= entries.count else { return position }
        let loopLength = entries.count - loopStart
        guard loopLength > 0 else { return entries.count - 1 }
        guard let anchorTick, !isNoteLocked else {
            return loopStart + ((position - loopStart) % loopLength)
        }
        let gridNow = (anchorTick / step) + position
        let phase = (((gridNow - loopStart) % loopLength) + loopLength) % loopLength
        return loopStart + phase
    }
}

public enum WavetableMacroCompiler {
    public static let tickRate = 50.0
    /// The 68000 macro entry offset is a signed word (entry * 6).
    public static let maxOCSSequenceEntries = 4096

    public static func sequenceEntryCount(for instrument: WavetableInstrument) -> Int {
        if let table = instrument.synthProgram.tickTable { return table.entries.count }
        guard instrument.synthProgram.stepSequence.isEnabled else { return 0 }
        let layout = sequenceLayout(instrument.synthProgram.stepSequence.normalized(), base: compileBase(instrument))
        return layout.intro + layout.loop
    }

    private static func sequenceLayout(_ sequence: InstrumentStepSequence, base: WavetableTickMacro) -> (intro: Int, loop: Int) {
        let sequenceIntro = (sequence.loopStart ?? (sequence.steps.count - 1)) * sequence.ticksPerStep
        let sequenceLoop = sequence.loopStart.map { (sequence.steps.count - $0) * sequence.ticksPerStep } ?? 1
        let baseLoop = (base.entries.count - base.loopStart) * base.ticksPerEntry
        var a = baseLoop, b = sequenceLoop
        while b != 0 { (a, b) = (b, a % b) }
        return (max(sequenceIntro, base.loopStart * base.ticksPerEntry), baseLoop / max(1, a) * sequenceLoop)
    }

    private static func composingSequence(_ sequence: InstrumentStepSequence, onto base: WavetableTickMacro) -> WavetableTickMacro {
        let layout = sequenceLayout(sequence, base: base)
        let pitchFactors = Dictionary(uniqueKeysWithValues: sequence.steps.map { ($0.id, pow(2, -Double($0.pitch) / 12)) })
        // Preserve complete cycles of both clocks. Decimation must never skip
        // a sequence step. Large combinations remain exact on the host;
        // Target Lab rejects tables beyond the OCS addressing/RAM limit.
        let entries = (0..<(layout.intro + layout.loop)).map { tick in
            let entry = base.entry(atTick: tick)
            let step = sequence.step(atTick: tick)
            return WavetableTickMacro.Entry(
                frameIndex: entry.frameIndex,
                periodScale: Int((Double(entry.periodScale) * (pitchFactors[step.id] ?? 1)).rounded()),
                volumeScale: (entry.volumeScale * step.volume + 32) / 64
            )
        }
        var result = WavetableTickMacro(entries: entries, loopStart: layout.intro)
        result.isNoteLocked = true
        result.bankTiming = .init(count: base.entries.count, loopStart: base.loopStart, step: base.ticksPerEntry)
        return result
    }
    private static let maxOneShotTicks = 160
    // Slow musical modulation needs a complete cycle in the loop segment.
    // The old 64-tick cap cut sub-0.8 Hz PWM in mid-cycle, creating a large
    // frame-index jump at the loop seam even with a dense 32-frame bank.
    private static let maxLoopTicks = 128
    public static let maxEntries = maxOneShotTicks + maxLoopTicks
    /// At 16 ticks per entry a loop segment spans 40 s — far beyond any
    /// musical sweep, and the point where 3.1 Hz update rate starts to be
    /// audible as stepping even on slow modulation.
    public static let maxTicksPerEntry = 16

    public static func compile(_ instrument: WavetableInstrument) -> WavetableTickMacro {
        if let table = instrument.synthProgram.tickTable { return table.macro }
        let base = compileBase(instrument)
        guard instrument.synthProgram.stepSequence.isEnabled else { return base }
        return composingSequence(instrument.synthProgram.stepSequence.normalized(), onto: base)
    }

    private static func compileBase(_ instrument: WavetableInstrument) -> WavetableTickMacro {
        guard hasChipModulation(instrument) else {
            return WavetableTickMacro(entries: [], loopStart: 0)
        }

        let program = instrument.synthProgram

        var oneShotSeconds = 0.0
        if program.amplitudeEnvelope.isEnabled {
            oneShotSeconds = max(oneShotSeconds, program.amplitudeEnvelope.attack + program.amplitudeEnvelope.decay)
        }
        if program.pitchEnvelope.isEnabled {
            oneShotSeconds = max(oneShotSeconds, program.pitchEnvelope.duration)
        }
        for timing in enabledOnsetTimings(instrument) {
            oneShotSeconds = max(
                oneShotSeconds,
                WavetableModulationOnset.endDuration(
                    delayDuration: timing.delayDuration,
                    fadeInDuration: timing.fadeInDuration
                )
            )
        }
        if program.timbreSweep.isEnabled, program.timbreSweep.loopMode == .holdEnd {
            oneShotSeconds = max(oneShotSeconds, program.timbreSweep.duration)
        }
        var loopTicks = 1
        for rate in enabledLFORates(instrument) where rate > 0 {
            loopTicks = max(loopTicks, Int((tickRate / rate).rounded()))
        }

        // Slow modulation needs more wall-clock time than the table holds at
        // 50 Hz. Rather than truncate it — which cut a sweep mid-ride and
        // jumped at the loop seam — hold each entry for several ticks. The
        // smallest divisor that fits wins, so ordinary instruments keep their
        // full tick resolution and compile bit-identically.
        let ticksPerEntry = smallestFittingDivisor(
            oneShotTicks: tickCount(covering: oneShotSeconds),
            loopTicks: loopTicks
        )

        let oneShotEntries = min(maxOneShotTicks, entryCount(coveringTicks: tickCount(covering: oneShotSeconds), step: ticksPerEntry))
        let loopEntries = min(maxLoopTicks, max(1, entryCount(coveringTicks: loopTicks, step: ticksPerEntry)))
        let totalEntries = min(maxEntries, oneShotEntries + loopEntries)
        let entries = (0..<totalEntries).map { index in
            entry(for: instrument, seconds: Double(index * ticksPerEntry) / tickRate)
        }
        return WavetableTickMacro(
            entries: entries,
            loopStart: min(oneShotEntries, totalEntries - 1),
            ticksPerEntry: ticksPerEntry
        )
    }

    /// Entries needed to cover `ticks` when each entry is held `step` ticks.
    /// Zero stays zero: an instrument without a one-shot segment must not
    /// gain a leading entry.
    private static func entryCount(coveringTicks ticks: Int, step: Int) -> Int {
        let step = max(1, step)
        return (max(0, ticks) + step - 1) / step
    }

    /// The smallest hold length that fits both segments into the table. The
    /// loop segment decides in practice: a periodic modulation must carry a
    /// *whole* cycle, or its seam jumps.
    private static func smallestFittingDivisor(oneShotTicks: Int, loopTicks: Int) -> Int {
        var step = 1
        while step < maxTicksPerEntry,
              entryCount(coveringTicks: oneShotTicks, step: step) > maxOneShotTicks
                  || entryCount(coveringTicks: loopTicks, step: step) > maxLoopTicks {
            step += 1
        }
        return step
    }

    /// Whether any modulation exists that the tick macro can express. Every
    /// bank is baked periodic frame data (the last special-cased oscillator,
    /// noise, was removed 2026-07-21), so every synth program is fully
    /// macro-expressible.
    public static func hasChipModulation(_ instrument: WavetableInstrument) -> Bool {
        let program = instrument.synthProgram
        return program.tickTable != nil
            || pwmDrivesBank(instrument)
            || program.vibrato.isEnabled
            || (program.frameScan.isEnabled && instrument.frameCount > 1)
            || (program.timbreSweep.isEnabled && instrument.frameCount > 1)
            || program.tremolo.isEnabled
            || program.amplitudeEnvelope.isEnabled
            || program.pitchEnvelope.isEnabled
            || program.stepSequence.isEnabled
    }

    // MARK: - Per-tick evaluation

    private static func entry(for instrument: WavetableInstrument, seconds: Double) -> WavetableTickMacro.Entry {
        let program = instrument.synthProgram
        let frameIndex = frameIndex(for: instrument, seconds: seconds)

        var semitones = 0.0
        if program.vibrato.isEnabled {
            let depthScale = WavetableModulationOnset.depthScale(
                delayDuration: program.vibrato.delayDuration,
                fadeInDuration: program.vibrato.fadeInDuration,
                seconds: seconds
            )
            semitones += program.vibrato.depthSemitones * depthScale
                * lfoValue(shape: program.vibrato.shape, rate: program.vibrato.rate, seconds: seconds)
        }
        if program.pitchEnvelope.isEnabled {
            let envelope = program.pitchEnvelope
            let progress = min(1, max(0, seconds / envelope.duration))
            semitones += envelope.startSemitones + ((envelope.endSemitones - envelope.startSemitones) * progress)
        }
        let periodScale = Int((pow(2.0, -semitones / 12.0) * 256.0).rounded())

        var amplitude = program.amplitudeEnvelope.heldLevel(at: seconds)
        if program.tremolo.isEnabled {
            let depthScale = WavetableModulationOnset.depthScale(
                delayDuration: program.tremolo.delayDuration,
                fadeInDuration: program.tremolo.fadeInDuration,
                seconds: seconds
            )
            let lfo = (lfoValue(shape: program.tremolo.shape, rate: program.tremolo.rate, seconds: seconds) + 1) * 0.5
            amplitude *= min(1, max(0, 1 - (program.tremolo.depth * depthScale * lfo)))
        }
        let volumeScale = Int((min(1, max(0, amplitude)) * 64.0).rounded())

        return WavetableTickMacro.Entry(frameIndex: frameIndex, periodScale: periodScale, volumeScale: volumeScale)
    }

    /// Resolves the bank frame for one macro tick. Per-trigger variance lives
    /// outside the cached macro so simultaneous voices of one instrument can
    /// begin at different bank/LFO positions without recompiling the table.
    public static func frameIndex(
        for instrument: WavetableInstrument,
        seconds: Double,
        bankStartOffsetFrames: Double = 0,
        frameScanPhaseOffsetCycles: Double = 0
    ) -> Int {
        let program = instrument.synthProgram
        let frameCount = max(1, min(instrument.frameCount, instrument.frames.count / max(1, instrument.frameSize)))
        let lastFrame = Double(frameCount - 1)
        var framePosition = 0.0

        if program.timbreSweep.isEnabled, frameCount > 1 {
            let sweep = program.timbreSweep
            let progress = sweepProgress(sweep, seconds: seconds)
            let nominalStart = sweep.startPosition * lastFrame
            let variedStart = min(lastFrame, max(0, nominalStart + bankStartOffsetFrames))
            let end = sweep.endPosition * lastFrame
            framePosition = variedStart + ((end - variedStart) * progress)
        } else if pwmDrivesBank(instrument) {
            // The shape-position bank spans 0.10..0.90 (pulse duty, or
            // saw/triangle rise/fall asymmetry); the PWM LFO wobbles the
            // target position and the nearest bank frame plays it.
            let lfo = lfoValue(shape: program.pwm.shape, rate: program.pwm.rate, seconds: seconds)
            let depthScale = WavetableModulationOnset.depthScale(
                delayDuration: program.pwm.delayDuration,
                fadeInDuration: program.pwm.fadeInDuration,
                seconds: seconds
            )
            let duty = min(0.95, max(0.05, instrument.duty + (program.pwm.depth * depthScale * lfo)))
            framePosition = ((duty - 0.10) / 0.80) * lastFrame
        }

        if program.frameScan.isEnabled, frameCount > 1 {
            if !program.timbreSweep.isEnabled {
                framePosition += bankStartOffsetFrames
            }
            let lfo = lfoValue(
                shape: program.frameScan.shape,
                rate: program.frameScan.rate,
                seconds: seconds,
                phaseOffsetCycles: frameScanPhaseOffsetCycles
            )
            let depthScale = WavetableModulationOnset.depthScale(
                delayDuration: program.frameScan.delayDuration,
                fadeInDuration: program.frameScan.fadeInDuration,
                seconds: seconds
            )
            let depth = min(lastFrame, program.frameScan.depthFrames) * depthScale
            framePosition += ((lfo + 1) * 0.5) * depth
        }
        return min(frameCount - 1, max(0, Int(framePosition.rounded())))
    }

    /// Where the sweep sits between `startPosition` (0) and `endPosition` (1)
    /// at a given tick, per `loopMode`.
    private static func sweepProgress(_ sweep: WavetableTimbreSweep, seconds: Double) -> Double {
        switch sweep.loopMode {
            case .holdEnd:
                return min(1, seconds / sweep.duration)
            case .pingPong:
                // Fold the sawtooth phase into a triangle: 0->1->0->1...
                let phase = (seconds / sweep.duration).truncatingRemainder(dividingBy: 2)
                return phase <= 1 ? phase : 2 - phase
            case .repeating:
                return (seconds / sweep.duration).truncatingRemainder(dividingBy: 1)
        }
    }

    private static func pwmDrivesBank(_ instrument: WavetableInstrument) -> Bool {
        instrument.waveform.isPWMCapable
            && instrument.synthProgram.pwm.isEnabled
            && instrument.frameCount > 1
            && !instrument.timbre.isActive
    }

    private static func enabledLFORates(_ instrument: WavetableInstrument) -> [Double] {
        let program = instrument.synthProgram
        var rates: [Double] = []
        if pwmDrivesBank(instrument) { rates.append(program.pwm.rate) }
        if program.vibrato.isEnabled { rates.append(program.vibrato.rate) }
        if program.frameScan.isEnabled, instrument.frameCount > 1 { rates.append(program.frameScan.rate) }
        if program.tremolo.isEnabled { rates.append(program.tremolo.rate) }
        if program.timbreSweep.isEnabled, instrument.frameCount > 1, program.timbreSweep.duration > 0 {
            switch program.timbreSweep.loopMode {
                case .holdEnd:
                    break
                case .pingPong:
                    rates.append(1 / (2 * program.timbreSweep.duration))
                case .repeating:
                    rates.append(1 / program.timbreSweep.duration)
            }
        }
        return rates
    }

    private static func enabledOnsetTimings(
        _ instrument: WavetableInstrument
    ) -> [(delayDuration: Double, fadeInDuration: Double)] {
        let program = instrument.synthProgram
        var timings: [(Double, Double)] = []
        if pwmDrivesBank(instrument) {
            timings.append((program.pwm.delayDuration, program.pwm.fadeInDuration))
        }
        if program.vibrato.isEnabled {
            timings.append((program.vibrato.delayDuration, program.vibrato.fadeInDuration))
        }
        if program.frameScan.isEnabled, instrument.frameCount > 1 {
            timings.append((program.frameScan.delayDuration, program.frameScan.fadeInDuration))
        }
        if program.tremolo.isEnabled {
            timings.append((program.tremolo.delayDuration, program.tremolo.fadeInDuration))
        }
        return timings
    }

    private static func lfoValue(
        shape: WavetableLFOShape,
        rate: Double,
        seconds: Double,
        phaseOffsetCycles: Double = 0
    ) -> Double {
        guard rate > 0 else { return 0 }
        let rawPosition = (seconds * rate) + phaseOffsetCycles
        let position = ((rawPosition.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        return switch shape {
            case .sine:
                sin(position * 2 * .pi)
            case .triangle:
                1 - (4 * abs(position - 0.5))
            case .saw:
                (position * 2) - 1
            case .square:
                position < 0.5 ? 1 : -1
        }
    }

    /// Covers the requested duration without allowing binary floating-point
    /// noise (for example 0.1 + 0.2) to add a spurious extra tick.
    private static func tickCount(covering seconds: Double) -> Int {
        Int(ceil(max(0, (seconds * tickRate) - 1e-9)))
    }

}

/// Process-wide macro cache so realtime render paths never recompile per
/// sample. Keyed by instrument identity, validated by value equality.
public final class WavetableMacroCache: @unchecked Sendable {
    public static let shared = WavetableMacroCache()

    private struct CacheKey: Equatable {
        var waveform: ChipWaveform
        var frameCount: Int
        var frameSize: Int
        var frameSamplesCount: Int
        var duty: Double
        var timbreIsActive: Bool
        var synthProgram: WavetableSynthProgram

        init(_ instrument: WavetableInstrument) {
            self.waveform = instrument.waveform
            self.frameCount = instrument.frameCount
            self.frameSize = instrument.frameSize
            self.frameSamplesCount = instrument.frames.count
            self.duty = instrument.duty
            self.timbreIsActive = instrument.timbre.isActive
            self.synthProgram = instrument.synthProgram
        }
    }

    private let lock = NSLock()
    private var storage: [UUID: (key: CacheKey, macro: WavetableTickMacro)] = [:]
    private let capacity = 256

    public func macro(for instrument: WavetableInstrument) -> WavetableTickMacro {
        let key = CacheKey(instrument)
        lock.lock()
        defer { lock.unlock() }
        if let cached = storage[instrument.id], cached.key == key {
            return cached.macro
        }
        let macro = WavetableMacroCompiler.compile(instrument)
        if storage.count >= capacity {
            storage.removeAll(keepingCapacity: true)
        }
        storage[instrument.id] = (key, macro)
        return macro
    }
}
