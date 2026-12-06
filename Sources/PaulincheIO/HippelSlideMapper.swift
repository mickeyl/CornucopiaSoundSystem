import Foundation
import PaulincheCore

/// Maps COSO sample slides (`E5`, `E6`) onto wavetables. A slide loops a
/// window of a sample and moves it through the sample tick by tick. Here each
/// window becomes one frame of a `WavetableWindowBank`, a timbre sweep steps
/// through the frames on the 50 Hz tick grid, and the step sequence carries
/// the volume sequence. Sample hits before the slide become the PCM attack.
/// Pitch stays on the pattern cells, as for sample instruments: the tuning
/// makes a frame sound at the window loop's pitch for the cell's period.
enum HippelSlideMapper {
    struct Window: Equatable {
        var sample: Int
        var start: Int
        var length: Int
    }

    struct Slide {
        var sample: Int
        var windowLength: Int
        /// Ticks of PCM before the slide, played as the attack.
        var attackTicks: Int
        /// The window offset on each audible tick after the attack. A silent
        /// tick shows the window that follows.
        var offsets: [Int]
        /// The Hippel volume on each traced tick after the attack, zero while
        /// the voice is silent.
        var volumes: [Int]
    }

    enum Analysis {
        case slide(Slide)
        /// A window that never moves, with nothing before it: a sample loop
        /// plays it exactly.
        case staticWindow
        case unsupported(String)
    }

    /// The transposition a frame needs: octaves and cents on the instrument,
    /// plus whole semitones on the step sequence's pitch lane for window
    /// lengths far from a power of two.
    struct Tuning: Equatable {
        var octaves: Int
        var cents: Int
        var semitones: Int

        /// The tuning moved by `cents`, whole semitones carried into the
        /// sequence pitch so that the fine tune stays within 100 cents.
        func detuned(by cents: Int) -> Tuning {
            var result = self
            result.cents += cents
            while result.cents > 100 {
                result.cents -= 100
                result.semitones += 1
            }
            while result.cents < -100 {
                result.cents += 100
                result.semitones -= 1
            }
            return result
        }
    }

    /// A slide instrument whose identifiers, name and colour are still to be
    /// set, and what decides how it sounds.
    struct Design {
        struct Key: Hashable {
            var sample: Int
            var windowLength: Int
            var frameOffsets: [Int]
            var ticksPerFrame: Int
            var sequence: [Int]
            var attackFrames: [Float]
            var attackRate: Double
            var cents: Int
        }

        var instrument: WavetableInstrument
        var key: Key
        var summary: String
    }

    /// Frames a holding sweep can step through one per tick: the one-shot
    /// part of `WavetableMacroCompiler`'s tick macro has 160 entries.
    private static let sweepEntryLimit = 160
    private static let placeholderID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    // MARK: - Analysis

    private enum Sound: Equatable {
        case silent
        case pcm
        case window(Window)
    }

    /// What the voice plays on each tick, following `HippelPaulaVoice`: a
    /// region queued on a muted or idle voice starts in the same tick (the
    /// replay switches DMA back on before the frame ends), and a window
    /// queued on a playing voice takes over at the running loop's next wrap,
    /// a few milliseconds into the tick.
    private static func tickSounds(_ trace: HippelProgramTrace, module: HippelModule) -> [Sound] {
        var current = Sound.silent
        var result: [Sound] = []
        for tick in trace.ticks {
            for event in tick.paula {
                switch event {
                    case .mute:
                        current = .silent
                    case .play:
                        current = .pcm
                    case let .queue(sample, start, length):
                        let whole = start == 0 && module.samples.indices.contains(sample)
                            && length == module.samples[sample].data.count
                        current = whole ? .pcm : .window(Window(sample: sample, start: start, length: length))
                    case .loop:
                        break
                }
            }
            result.append(current)
        }
        return result
    }

    static func analyse(_ trace: HippelProgramTrace, module: HippelModule, audibleTicks: Int) -> Analysis {
        let sounds = tickSounds(trace, module: module)
        let audible = min(audibleTicks, sounds.count)
        let attackTicks = min(audible, sounds.prefix { $0 == .pcm }.count)
        let body = Array(sounds[attackTicks..<audible])
        if body.contains(.pcm) { return .unsupported("a sample starts during the slide") }
        let windows = body.compactMap { sound -> Window? in
            if case let .window(window) = sound { window } else { nil }
        }
        guard let first = windows.first, let last = windows.last else {
            return .unsupported("the slide starts after the sound has died away")
        }
        if windows.contains(where: { $0.sample != first.sample }) { return .unsupported("its windows come from several samples") }
        if windows.contains(where: { $0.length != first.length }) { return .unsupported("its window length changes") }
        guard first.length >= 16, module.samples.indices.contains(first.sample) else {
            return .unsupported("its \(first.length)-byte window is shorter than a wavetable frame")
        }
        guard frameTuning(windowLength: first.length) != nil else {
            return .unsupported("its \(first.length)-byte window is too long to tune")
        }

        // A silent tick shows the window that plays next: the bank changes
        // frames at the loop wrap too, so the first loop of the following
        // tick still plays it, as on Paula.
        var offsets = [Int](repeating: last.start, count: body.count)
        var upcoming = last.start
        for index in body.indices.reversed() {
            if case let .window(window) = body[index] { upcoming = window.start }
            offsets[index] = upcoming
        }
        guard attackTicks > 0 || Set(offsets).count > 1 else { return .staticWindow }
        let volumes = trace.ticks.indices.dropFirst(attackTicks).map { tick -> Int in
            guard case .window = sounds[tick] else { return 0 }
            return min(64, max(0, trace.ticks[tick].volume))
        }
        return .slide(Slide(sample: first.sample, windowLength: first.length, attackTicks: attackTicks,
                            offsets: offsets, volumes: volumes))
    }

    /// A window of `windowLength` bytes looped at period P sounds at
    /// clock / (P * windowLength). Cells carry P relative to C-4 = 214 and a
    /// wavetable plays one frame per cycle of its note, so a frame sounds right
    /// transposed by 12 * log2(clock / (214 * C-4 * windowLength)) semitones:
    /// -18 cents for 64 bytes.
    static func frameTuning(windowLength: Int) -> Tuning? {
        let middleC = 440 * pow(2, -9.0 / 12)
        let semitones = 12 * log2(HippelModule.paulaClock / (214 * middleC * Double(windowLength)))
        let octaves = min(2, max(-2, Int((semitones / 12).rounded())))
        let rest = semitones - Double(12 * octaves)
        if abs(rest) <= 1 { return Tuning(octaves: octaves, cents: Int((rest * 100).rounded()), semitones: 0) }
        let whole = Int(rest.rounded())
        guard abs(whole) <= 24 else { return nil }
        return Tuning(octaves: octaves, cents: Int(((rest - Double(whole)) * 100).rounded()), semitones: whole)
    }

    // MARK: - Instrument

    /// `typicalNote` is the program's most common trigger note (note plus
    /// track transpose): a fixed-pitch attack can only follow the cell's
    /// pitch, so it is tuned to be exact for that note.
    /// `detuneCents` moves the bank off the period table, as a vibrato that
    /// holds still does (`HippelInstrumentMapper.vibratoDetune`).
    static func design(for slide: Slide, trace: HippelProgramTrace, module: HippelModule,
                       pitch: HippelProgramPlan.Pitch, typicalNote: Int? = nil, detuneCents: Int = 0) -> Design {
        let tuning = (frameTuning(windowLength: slide.windowLength) ?? Tuning(octaves: 0, cents: 0, semitones: 0))
            .detuned(by: detuneCents)

        // One frame per tick up to the last move, then the sweep holds. A
        // longer slide steps through one frame every few ticks, as many as
        // the tick macro would hold each entry for anyway.
        let lastMove = slide.offsets.indices.last { $0 > 0 && slide.offsets[$0] != slide.offsets[$0 - 1] } ?? 0
        let ticksPerFrame = min(WavetableMacroCompiler.maxTicksPerEntry,
                                max(1, (lastMove + sweepEntryLimit - 1) / sweepEntryLimit))
        let steps = min(sweepEntryLimit, (lastMove + ticksPerFrame - 1) / ticksPerFrame)
        let frameOffsets = (0...steps).map { slide.offsets[min($0 * ticksPerFrame, lastMove)] }

        // A note-relative attack follows the cell exactly. One at a fixed
        // pitch is right for one cell period only: the typical note's.
        var exactNote: Int?
        let referencePeriod: Int
        switch pitch {
            case let .fixed(index):
                referencePeriod = period(index, module: module)
            case let .relative(offset):
                if trace.ticks.first.map({ $0.transpose >= 0x80 }) == true, let typicalNote {
                    exactNote = offset + typicalNote
                    referencePeriod = period(offset + typicalNote, module: module)
                } else {
                    referencePeriod = period(offset + HippelInstrumentMapper.traceNote, module: module)
                }
        }
        let attack = slide.attackTicks > 0
            ? renderAttack(trace, ticks: slide.attackTicks, module: module, referencePeriod: referencePeriod, tuning: tuning)
            : nil
        var fit = volumeSequence(slide.volumes, pitch: tuning.semitones, loops: true)
        var instrument = makeInstrument(slide, module: module, frameOffsets: frameOffsets, ticksPerFrame: ticksPerFrame,
                                    tuning: tuning, sequence: fit.sequence, attack: attack)
        // Looping both the sequence and the bank multiplies their periods;
        // keep the composed macro within what the OCS player addresses.
        if WavetableMacroCompiler.sequenceEntryCount(for: instrument) > WavetableMacroCompiler.maxOCSSequenceEntries {
            fit = volumeSequence(slide.volumes, pitch: tuning.semitones, loops: false)
            instrument = makeInstrument(slide, module: module, frameOffsets: frameOffsets, ticksPerFrame: ticksPerFrame,
                                         tuning: tuning, sequence: fit.sequence, attack: attack)
        }

        let sequence = instrument.synthProgram.stepSequence
        let key = Design.Key(
            sample: slide.sample, windowLength: slide.windowLength, frameOffsets: frameOffsets, ticksPerFrame: ticksPerFrame,
            sequence: [sequence.isEnabled ? 1 : 0, sequence.ticksPerStep, sequence.loopStart ?? -1]
                + sequence.steps.flatMap { [$0.pitch, $0.volume] },
            attackFrames: attack?.frames ?? [], attackRate: attack?.metadata.sampleRate ?? 0, cents: tuning.cents)

        var parts = ["\(frameOffsets.count) frame\(frameOffsets.count == 1 ? "" : "s") of \(slide.windowLength) bytes"
            + (frameOffsets.count == 1 ? "" : ticksPerFrame == 1 ? ", one per tick" : ", one per \(ticksPerFrame) ticks")]
        if let attack {
            parts.append("\(slide.attackTicks)-tick attack from \(attack.name)"
                + (exactNote.map { " at a fixed pitch, exact for \(HippelInstrumentMapper.noteName(module, $0 & 0x7f))" } ?? ""))
        }
        parts.append(fit.summary)
        if tuning.semitones != 0 {
            parts.append("sequence pitch \(tuning.semitones > 0 ? "+" : "")\(tuning.semitones)")
        }
        return Design(instrument: instrument, key: key, summary: parts.joined(separator: ", "))
    }

    private static func makeInstrument(_ slide: Slide, module: HippelModule, frameOffsets: [Int], ticksPerFrame: Int,
                                   tuning: Tuning, sequence: InstrumentStepSequence,
                                   attack: WavetableAttack?) -> WavetableInstrument {
        var program = WavetableSynthProgram(stepSequence: sequence)
        if frameOffsets.count > 1 {
            program.timbreSweep = WavetableTimbreSweep(
                isEnabled: true, startPosition: 0, endPosition: 1,
                duration: Double((frameOffsets.count - 1) * ticksPerFrame) / WavetableMacroCompiler.tickRate,
                loopMode: .holdEnd)
        }
        let bank = WavetableWindowBank(
            sourceName: HippelInstrumentMapper.sampleName(module, slide.sample),
            source: module.samples[slide.sample].data.map { Float($0) / 128 },
            frameOffsets: frameOffsets, windowLength: slide.windowLength)
        return WavetableInstrument(
            id: placeholderID, name: "", waveform: .custom, frameCount: frameOffsets.count, frameSize: slide.windowLength,
            synthProgram: program, attack: attack, octaveOffset: tuning.octaves, fineTuneCents: tuning.cents,
            windowBank: bank)
    }

    /// The ticks before the slide rendered as PCM at the first tick's period,
    /// so the frames are the sample data, with the volume sequence baked in.
    private static func renderAttack(_ trace: HippelProgramTrace, ticks: Int, module: HippelModule,
                                     referencePeriod: Int, tuning: Tuning) -> WavetableAttack {
        let period = max(1, trace.ticks[0].period)
        let rate = HippelModule.paulaClock / Double(period)
        var paula = HippelPaulaVoice()
        var frames: [Float] = []
        var carry = 0.0
        var samples: [Int] = []
        for tick in trace.ticks.prefix(ticks) {
            for event in tick.paula {
                switch event {
                    case let .play(sample, _, _), let .queue(sample, _, _):
                        if !samples.contains(sample) { samples.append(sample) }
                    case .loop, .mute:
                        break
                }
            }
            paula.apply(tick.paula)
            carry += rate / module.tickRate
            let count = Int(carry)
            carry -= Double(count)
            paula.render(frameCount: count, period: period, volume: tick.volume, rate: rate,
                         samples: module.samples, into: &frames)
        }
        // A cell with the reference period must play the attack at the rate
        // it played at in the trace; the rate scales as 214 / period. Root and
        // fine tune cancel the instrument tuning, which the attack shares
        // with the bank.
        let sampleRate = rate * Double(referencePeriod) / 214
        let name = samples.map { HippelInstrumentMapper.sampleName(module, $0) }.joined(separator: "+")
        return WavetableAttack(
            id: placeholderID, name: name.isEmpty ? "Attack" : name,
            metadata: SampleMetadata(frameCount: frames.count, sampleRate: sampleRate, channelCount: 1),
            frames: frames,
            source: SampleSource(kind: .importedModule, sourceID: samples.first.map { "\($0)" },
                                 detail: "Hippel samples \(samples.map { "\($0)" }.joined(separator: ", ")), \(ticks) ticks"),
            rootNote: Note(midiNote: 60 + 12 * tuning.octaves) ?? Note(.c, octave: 4),
            fineTuneCents: -tuning.cents, level: 1, crossfadeCycles: 0)
    }

    /// The period the song writes for a period-table index.
    private static func period(_ index: Int, module: HippelModule) -> Int {
        let periods = module.variant.periods
        return periods[min(max(0, index & 0x7f), periods.count - 1)]
    }

    // MARK: - Volume sequence

    private struct Fit {
        var values: [Int]
        var ticksPerStep: Int
        var loopStart: Int?

        func value(atTick tick: Int) -> Int {
            var index = tick / ticksPerStep
            if index >= values.count {
                index = loopStart.map { $0 + (index - $0) % (values.count - $0) } ?? values.count - 1
            }
            return values[index]
        }

        func error(_ lane: [Int]) -> Int {
            lane.indices.reduce(0) { $0 + abs(value(atTick: $1) - lane[$1]) }
        }
    }

    /// The volume lane as a step sequence of at most 32 steps sharing one
    /// step length: the shortest exact fit, which holds its last step or
    /// loops, or failing that the step length with the smallest error, each
    /// step the median of its ticks.
    static func volumeSequence(_ volumes: [Int], pitch: Int, loops: Bool) -> (sequence: InstrumentStepSequence, summary: String) {
        let lane = volumes.isEmpty ? [64] : volumes.map { min(64, max(0, $0)) }
        let limit = InstrumentStepSequence.maxSteps
        var best: Fit?
        for ticksPerStep in 1...16 {
            let blocks = stride(from: 0, to: lane.count, by: ticksPerStep).map { lane[$0] }
            guard lane.indices.allSatisfy({ lane[$0] == blocks[$0 / ticksPerStep] }) else { continue }
            var held = blocks.count
            while held > 1, blocks[held - 2] == blocks[held - 1] { held -= 1 }
            var candidates = [Fit(values: Array(blocks.prefix(held)), ticksPerStep: ticksPerStep, loopStart: nil)]
            if loops {
                for loopStart in 0..<min(blocks.count, limit) {
                    let longest = max(1, min(limit - loopStart, blocks.count - loopStart))
                    let period = (1...longest).first { period in
                        (loopStart..<blocks.count).allSatisfy { blocks[$0] == blocks[loopStart + ($0 - loopStart) % period] }
                    }
                    if let period {
                        candidates.append(Fit(values: Array(blocks[..<(loopStart + period)]), ticksPerStep: ticksPerStep,
                                              loopStart: loopStart))
                    }
                }
            }
            for candidate in candidates where candidate.values.count <= limit {
                if best == nil || candidate.values.count < best!.values.count { best = candidate }
            }
        }

        var error = 0
        if best == nil {
            for ticksPerStep in 1...16 {
                let blockCount = min(limit, (lane.count + ticksPerStep - 1) / ticksPerStep)
                var values = (0..<blockCount).map { block -> Int in
                    let start = block * ticksPerStep
                    let end = block == blockCount - 1 ? lane.count : start + ticksPerStep
                    let sorted = lane[start..<end].sorted()
                    return sorted[(sorted.count - 1) / 2]
                }
                while values.count > 1, values[values.count - 2] == values[values.count - 1] { values.removeLast() }
                let candidate = Fit(values: values, ticksPerStep: ticksPerStep, loopStart: nil)
                let candidateError = candidate.error(lane)
                if best == nil || candidateError < error {
                    best = candidate
                    error = candidateError
                }
            }
        }

        let fit = best!
        if fit.values == [64], pitch == 0 {
            return (InstrumentStepSequence(), "steady volume")
        }
        let sequence = InstrumentStepSequence(
            isEnabled: true, ticksPerStep: fit.ticksPerStep, loopStart: fit.loopStart,
            steps: fit.values.enumerated().map { .init(id: $0.offset, pitch: pitch, volume: $0.element) })
        var summary = "volume sequence in \(fit.values.count) step\(fit.values.count == 1 ? "" : "s")"
            + " of \(fit.ticksPerStep) tick\(fit.ticksPerStep == 1 ? "" : "s")"
        if let loopStart = fit.loopStart { summary += ", looping from step \(loopStart + 1)" }
        if error > 0 { summary += String(format: ", approximated (mean error %.1f of 64)", Double(error) / Double(lane.count)) }
        return (sequence, summary)
    }
}
