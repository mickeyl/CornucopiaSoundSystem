import Foundation
import PaulincheCore

public struct OfflineRenderOptions: Equatable, Sendable {
    public var sampleRate: Double
    public var maxSeconds: Double

    public init(sampleRate: Double = 44_100, maxSeconds: Double = 30) {
        self.sampleRate = sampleRate
        self.maxSeconds = max(0.1, maxSeconds)
    }
}

public enum OfflineRenderer {
    /// Renders an OCS song through the Paula voice model. A song for another
    /// sound target yields no audio here; it has its own renderer.
    public static func render(song: PaulincheSong, options: OfflineRenderOptions = OfflineRenderOptions()) -> [Float] {
        guard song.soundTarget == .amigaOCS else { return [] }
        var voices = Array(repeating: ChannelVoice(), count: song.channelCount)
        var instrumentMemory = Array<Int?>(repeating: nil, count: song.channelCount)
        var output: [Float] = []
        let maxFrames = Int(options.sampleRate * options.maxSeconds)
        var tempo = song.tempo
        var speed = song.speed
        var randomizer = InstrumentVarianceRandomizer(seed: 0x5061_756c_696e_6368)

        var orderIndex = 0
        var rowIndex = 0
        var rowStreamIndex = 0
        var patternLoopState = MODPatternLoopState()
        // Lazy per-order repeat counter: it re-syncs to the current order the
        // first time that order ends, so any order change (flow jump, empty-slot
        // skip) is handled without scattered resets.
        var orderPlaysRemaining = 0
        var repeatCounterOrder = -1
        let songModulation = SongBankModulationPlan(song: song)
        var songModulationRepetition = 0

        while song.orders.indices.contains(orderIndex), output.count < maxFrames {
            guard let pattern = pattern(at: orderIndex, in: song) else {
                orderIndex += 1
                rowIndex = 0
                continue
            }
            guard pattern.rows.indices.contains(rowIndex) else {
                orderIndex += 1
                rowIndex = 0
                continue
            }

            let row = pattern.rows[rowIndex]
            applyTimingEffects(row: row, tempo: &tempo, speed: &speed)
            // The groove replaces the fixed speed per row (and thereby the
            // Fxx set-speed) so host and OCS row lengths match frame for frame.
            let effectiveSpeed = PlaybackTiming.effectiveTicksPerRow(baseSpeed: speed, groove: song.groove, rowStreamIndex: rowStreamIndex)
            let rowSeconds = PlaybackTiming.playbackRowSeconds(
                tempo: tempo,
                baseSpeed: speed,
                groove: song.groove,
                rowStreamIndex: rowStreamIndex
            )
            rowStreamIndex += 1
            let baseRowFrames = max(1, Int(options.sampleRate * rowSeconds))
            let delayMultiplier = patternDelayMultiplier(row: row)
            let delayedTriggers = trigger(
                row: row,
                song: song,
                voices: &voices,
                instrumentMemory: &instrumentMemory,
                rowFrames: baseRowFrames,
                speed: effectiveSpeed,
                ticksPerBeat: PlaybackTiming.ticksPerBeat(baseSpeed: speed, groove: song.groove),
                anchorRowIndex: rowIndex,
                randomizer: &randomizer
            )
            renderRow(
                voices: &voices,
                output: &output,
                rowFrames: baseRowFrames * delayMultiplier,
                tickCount: max(1, effectiveSpeed * delayMultiplier),
                sampleRate: options.sampleRate,
                maxFrames: maxFrames,
                delayedTriggers: delayedTriggers,
                songModulation: songModulation,
                songTick: songModulation.tick(order: orderIndex, repetition: songModulationRepetition, row: rowIndex)
            )

            let next = nextPosition(
                row: row,
                orderIndex: orderIndex,
                rowIndex: rowIndex,
                rowCount: pattern.rows.count,
                orderCount: song.orders.count,
                patternLoopState: &patternLoopState
            )
            if next.naturalAdvance {
                if repeatCounterOrder != orderIndex {
                    repeatCounterOrder = orderIndex
                    orderPlaysRemaining = song.repeatCount(forOrder: orderIndex)
                }
                orderPlaysRemaining -= 1
                if orderPlaysRemaining > 0 {
                    songModulationRepetition += 1
                    rowIndex = 0        // replay this order; play head stays put
                } else {
                    songModulationRepetition = 0
                    orderIndex = next.order
                    rowIndex = next.row
                }
            } else {
                if next.order != orderIndex || next.row != rowIndex + 1 { songModulationRepetition = 0 }
                orderIndex = next.order
                rowIndex = next.row
            }
        }

        return output
    }

    private static func pattern(at orderIndex: Int, in song: PaulincheSong) -> Pattern? {
        guard song.orders.indices.contains(orderIndex) else { return nil }
        let patternID = song.orders[orderIndex].patternID
        return song.patterns.first(where: { $0.id == patternID })
    }

    private static func nextPosition(
        row: PatternRow,
        orderIndex: Int,
        rowIndex: Int,
        rowCount: Int,
        orderCount: Int,
        patternLoopState: inout MODPatternLoopState
    ) -> (order: Int, row: Int, naturalAdvance: Bool) {
        if let loopRow = patternLoopDestination(row: row, rowIndex: rowIndex, patternLoopState: &patternLoopState) {
            return (orderIndex, min(max(0, loopRow), max(0, rowCount - 1)), false)
        }

        let flow = patternFlow(row: row)
        if let jumpOrder = flow.positionJump {
            return (min(max(0, jumpOrder), orderCount), min(max(0, flow.patternBreakRow ?? 0), max(0, rowCount - 1)), false)
        }
        if let breakRow = flow.patternBreakRow {
            return (orderIndex + 1, min(max(0, breakRow), max(0, rowCount - 1)), false)
        }

        let nextRow = rowIndex + 1
        if nextRow >= rowCount {
            // The pattern ended on its own — the only advance the arrangement's
            // per-order repeat count extends.
            return (orderIndex + 1, 0, true)
        }
        return (orderIndex, nextRow, false)
    }

    public static func rowFrameCount(tempo: Int, speed: Int, sampleRate: Double) -> Int {
        max(1, Int(sampleRate * rowDuration(tempo: tempo, speed: speed)))
    }

    private static func rowDuration(tempo: Int, speed: Int) -> Double {
        let safeTempo = max(32, tempo)
        let safeSpeed = max(1, speed)
        return Double(safeSpeed) * 2.5 / Double(safeTempo)
    }

    private static func patternFlow(row: PatternRow) -> MODPatternFlow {
        var flow = MODPatternFlow()
        for cell in row.cells {
            guard let effect = cell.effect else { continue }
            switch effect.code.uppercased() {
                case "B":
                    flow.positionJump = Int(effect.argument)
                case "D":
                    let tens = Int(effect.argument >> 4)
                    let ones = Int(effect.argument & 0x0f)
                    flow.patternBreakRow = min(63, tens * 10 + ones)
                default:
                    continue
            }
        }
        return flow
    }

    private static func patternLoopDestination(row: PatternRow, rowIndex: Int, patternLoopState: inout MODPatternLoopState) -> Int? {
        for cell in row.cells {
            guard let effect = cell.effect, effect.code.uppercased() == "E" else { continue }
            let command = effect.argument >> 4
            let value = Int(effect.argument & 0x0f)
            guard command == 0x06 else { continue }
            if value == 0 {
                patternLoopState.startRow = rowIndex
                continue
            }
            if patternLoopState.remaining == nil {
                patternLoopState.remaining = value
            }
            guard let remaining = patternLoopState.remaining, remaining > 0 else {
                patternLoopState.remaining = nil
                continue
            }
            patternLoopState.remaining = remaining - 1
            return patternLoopState.startRow
        }
        return nil
    }

    private static func patternDelayMultiplier(row: PatternRow) -> Int {
        for cell in row.cells {
            guard let effect = cell.effect, effect.code.uppercased() == "E" else { continue }
            let command = effect.argument >> 4
            guard command == 0x0e else { continue }
            return Int(effect.argument & 0x0f) + 1
        }
        return 1
    }

    private static func trigger(
        row: PatternRow,
        song: PaulincheSong,
        voices: inout [ChannelVoice],
        instrumentMemory: inout [Int?],
        rowFrames: Int,
        speed: Int,
        ticksPerBeat: Double,
        anchorRowIndex: Int,
        randomizer: inout InstrumentVarianceRandomizer
    ) -> [DelayedVoiceTrigger] {
        var delayedTriggers: [DelayedVoiceTrigger] = []
        for channel in 0..<min(row.cells.count, voices.count) {
            let cell = row.cells[channel]
            if let instrument = cell.instrument {
                instrumentMemory[channel] = instrument
            }
            guard let note = cell.note else {
                // Named `resolvedInstrument`, not `instrument`, so this local
                // doesn't shadow the `instrument(at:in:)` helper it calls —
                // Swift resolves the shadowed case correctly, but at least
                // one toolchain's type checker chokes on it (a recurring,
                // long-documented class of "failed to produce diagnostic for
                // expression" compiler bugs triggered by exactly this pattern).
                let resolvedInstrument = cell.instrument.flatMap { instrument(at: $0, in: song, ticksPerBeat: ticksPerBeat) }
                if let resolvedInstrument {
                    voices[channel].volume = Double(volumeValue(for: cell) ?? defaultVolume(for: resolvedInstrument)) / 64.0
                } else if let volume = volumeValue(for: cell) {
                    voices[channel].volume = Double(volume) / 64.0
                }
                voices[channel].apply(effect: cell.effect, targetPeriod: nil)
                continue
            }
            let resolvedInstrument = (cell.instrument ?? instrumentMemory[channel]).flatMap {
                instrument(at: $0, in: song, ticksPerBeat: ticksPerBeat)
            }
            let effectOffset = voices.indices.contains(channel) ? voices[channel].sampleOffsetFrame(for: cell.effect, playbackMode: song.playbackMode) : nil
            let phase = InstrumentPlaybackVariance.startPhase(for: resolvedInstrument, effectOffsetFrames: effectOffset, randomizer: &randomizer)
            let pitchVarianceCents = InstrumentPlaybackVariance.pitchCents(for: resolvedInstrument, randomizer: &randomizer)
            let volumeMultiplier = InstrumentPlaybackVariance.volumeMultiplier(for: resolvedInstrument, randomizer: &randomizer)
            let wavetableMotionVariance = InstrumentPlaybackVariance.wavetableMotion(
                for: resolvedInstrument,
                randomizer: &randomizer
            )
            let sampleOffsetFramesMemory = voices.indices.contains(channel) ? voices[channel].sampleOffsetFramesMemory : 0
            // Must mirror RealtimeSongRenderer's bank/loop clock seed exactly.
            let loopAnchorTick: Int? = (cell.instrument ?? instrumentMemory[channel]).flatMap { reference in
                let index = song.instruments.indices.contains(reference) ? reference : reference - 1
                guard song.instruments.indices.contains(index),
                      case let .wavetable(original) = song.instruments[index],
                      original.hasBeatSyncedRates || original.synthProgram.timbreClock == .pattern else { return nil }
                if original.synthProgram.timbreClock == .pattern {
                    return WavetableTimbreClock.patternTick(row: anchorRowIndex, baseSpeed: song.speed, groove: song.groove)
                }
                return anchorRowIndex * max(1, song.speed)
            }
            var voice = ChannelVoice(
                note: note,
                instrument: resolvedInstrument,
                volume: min(1, max(0, (Double(volumeValue(for: cell) ?? defaultVolume(for: resolvedInstrument)) / 64.0) * volumeMultiplier)),
                amigaPeriod: Double(cell.amigaPeriod ?? note.amigaPeriod),
                sampleOffsetFramesMemory: sampleOffsetFramesMemory,
                phase: phase,
                pitchVarianceCents: pitchVarianceCents,
                wavetableBankStartOffsetFrames: wavetableMotionVariance.bankStartOffsetFrames,
                wavetableFrameScanPhaseOffsetCycles: wavetableMotionVariance.frameScanPhaseOffsetCycles
            )
            voice.wavetableChipLoopAnchorTick = loopAnchorTick
            if cell.effect?.isLegato == true {
                guard voices.indices.contains(channel), voices[channel].isActive else { continue }
                let period = Double(cell.amigaPeriod ?? note.amigaPeriod)
                voices[channel].note = note
                if let resolvedInstrument {
                    voices[channel].instrument = resolvedInstrument
                }
                if let volume = volumeValue(for: cell) {
                    voices[channel].volume = Double(volume) / 64.0
                }
                voices[channel].apply(effect: cell.effect, targetPeriod: period)
                voices[channel].amigaPeriod = period
                continue
            }
            if isTonePortamentoEffect(cell.effect), voices.indices.contains(channel), voices[channel].isActive {
                voices[channel].note = note
                if let resolvedInstrument {
                    voices[channel].instrument = resolvedInstrument
                }
                if let volume = volumeValue(for: cell) {
                    voices[channel].volume = Double(volume) / 64.0
                }
                voices[channel].apply(
                    effect: cell.effect,
                    targetPeriod: Double(cell.amigaPeriod ?? note.amigaPeriod)
                )
                continue
            }
            voice.apply(effect: cell.effect, targetPeriod: nil)
            if let delayFrame = noteDelayFrame(for: cell.effect, rowFrames: rowFrames, speed: speed), delayFrame > 0 {
                delayedTriggers.append(DelayedVoiceTrigger(channel: channel, frame: delayFrame, voice: voice))
            } else {
                voices[channel] = voice
            }
        }
        return delayedTriggers
    }

    private static func applyTimingEffects(row: PatternRow, tempo: inout Int, speed: inout Int) {
        for cell in row.cells {
            guard let effect = cell.effect else { continue }
            guard effect.code.uppercased() == "F" else { continue }
            let value = Int(effect.argument)
            guard value > 0 else { continue }
            if value <= 31 {
                speed = value
            } else {
                tempo = value
            }
        }
    }

    private static func renderRow(
        voices: inout [ChannelVoice],
        output: inout [Float],
        rowFrames: Int,
        tickCount: Int,
        sampleRate: Double,
        maxFrames: Int,
        delayedTriggers: [DelayedVoiceTrigger],
        songModulation: SongBankModulationPlan,
        songTick: Int
    ) {
        let delayedTriggers = delayedTriggers.sorted { $0.frame < $1.frame }
        var nextDelayedTriggerIndex = 0
        let framesPerEnvelopeTick = Double(rowFrames) / Double(max(1, tickCount))
        var previousTick = 0
        var lastModulationTick = -1
        for frame in 0..<rowFrames {
            let tick = min(max(0, tickCount - 1), Int(Double(frame) / max(1, framesPerEnvelopeTick)))
            if tick > previousTick {
                for appliedTick in previousTick..<tick {
                    for channel in voices.indices {
                        voices[channel].applyTickEffects(
                            tick: appliedTick + 1,
                            rowTickCount: tickCount
                        )
                    }
                }
                previousTick = tick
            }

            while delayedTriggers.indices.contains(nextDelayedTriggerIndex),
                  delayedTriggers[nextDelayedTriggerIndex].frame <= frame {
                let delayed = delayedTriggers[nextDelayedTriggerIndex]
                if voices.indices.contains(delayed.channel) {
                    voices[delayed.channel] = delayed.voice
                    lastModulationTick = -1
                }
                nextDelayedTriggerIndex += 1
            }

            if !songModulation.isEmpty, tick != lastModulationTick {
                for channel in voices.indices {
                    voices[channel].wavetableBankFrameOverride = songModulation.frameIndex(
                        instrument: voices[channel].instrument, atTick: songTick + tick)
                }
                lastModulationTick = tick
            }
            var sample: Float = 0
            for channel in voices.indices {
                sample += voices[channel].render(sampleRate: sampleRate, framesPerEnvelopeTick: framesPerEnvelopeTick) * 0.25
            }
            output.append(min(1, max(-1, sample)))
            if output.count >= maxFrames {
                return
            }
        }
    }

    private static func noteDelayFrame(for effect: EffectCommand?, rowFrames: Int, speed: Int) -> Int? {
        guard let effect, effect.code.uppercased() == "E" else { return nil }
        let command = Int(effect.argument >> 4)
        guard command == 0x0d else { return nil }
        let tick = Int(effect.argument & 0x0f)
        guard tick > 0 else { return 0 }
        let safeSpeed = max(1, speed)
        return min(max(0, rowFrames - 1), (rowFrames * tick) / safeSpeed)
    }

    private static func isTonePortamentoEffect(_ effect: EffectCommand?) -> Bool {
        guard let effect else { return false }
        let code = effect.code.uppercased()
        return code == "3" || code == "5" || code == EffectCommand.preciseTonePortamentoCode
    }

    private static func volumeValue(for cell: PatternCell) -> UInt8? {
        cell.explicitTrackerVolume
    }

    private static func defaultVolume(for instrument: Instrument?) -> UInt8 {
        guard case let .sample(sample) = instrument else { return 64 }
        return sample.defaultVolume
    }

    private static func instrument(at reference: Int, in song: PaulincheSong, ticksPerBeat: Double) -> Instrument? {
        if song.instruments.indices.contains(reference) {
            return song.instruments[reference].resolvingBeatSyncedRates(ticksPerBeat: ticksPerBeat)
        }
        let oneBased = reference - 1
        if song.instruments.indices.contains(oneBased) {
            return song.instruments[oneBased].resolvingBeatSyncedRates(ticksPerBeat: ticksPerBeat)
        }
        return nil
    }
}

private struct DelayedVoiceTrigger {
    var channel: Int
    var frame: Int
    var voice: ChannelVoice
}

private struct MODPatternFlow {
    var positionJump: Int?
    var patternBreakRow: Int?
}

private struct MODPatternLoopState {
    var startRow = 0
    var remaining: Int?
}

private struct ChannelVoice {
    var note: Note?
    var instrument: Instrument? {
        didSet {
            switch instrument {
                case let .sample(sample):
                    preparedSample = PreparedSampleVoice(sample)
                    preparedWavetable = nil
                case let .wavetable(wavetable):
                    preparedSample = nil
                    preparedWavetable = PreparedWavetableVoice(wavetable)
                case .sid, nil:
                    preparedSample = nil
                    preparedWavetable = nil
            }
            wavetableState.cachedBodyTick = Int.min
            wavetableState.cachedTargetNote = .nan
        }
    }
    private var preparedSample: PreparedSampleVoice?
    private var preparedWavetable: PreparedWavetableVoice?
    var volume: Double
    var amigaPeriod: Double?
    var portamentoTargetPeriod: Double?
    var portamentoSpeed: Double
    var glissandoEnabled: Bool
    var arpeggioX: Int
    var arpeggioY: Int
    var arpeggioSemitoneOffset: Int
    var vibratoSpeed: Int
    var vibratoDepth: Int
    var vibratoPhase: Int
    var vibratoPeriodOffset: Double
    var vibratoWaveform: Int
    var tremoloSpeed: Int
    var tremoloDepth: Int
    var tremoloPhase: Int
    var tremoloVolumeOffset: Double
    var tremoloWaveform: Int
    var rhythmicGateMultiplier = 1
    var rhythmicGateMask = UInt8(1)
    var rhythmicGateOpen = true
    var volumeSlideParameter: UInt8
    var noteCutTick: Int?
    var noteCutRampStep: Double?
    var retriggerTick: Int?
    var sampleOffsetFramesMemory: Int
    var rowEffect: MODRowEffect
    var phase: Double {
        didSet { wavetableState.phase = phase }
    }
    var triggerPhase: Double
    var elapsedFrames: Double {
        didSet { wavetableState.elapsedFrames = elapsedFrames }
    }
    var pitchVarianceCents: Double
    var wavetableBankStartOffsetFrames: Double {
        didSet { wavetableState.bankStartOffsetFrames = wavetableBankStartOffsetFrames }
    }
    var wavetableFrameScanPhaseOffsetCycles: Double {
        didSet { wavetableState.frameScanPhaseOffsetCycles = wavetableFrameScanPhaseOffsetCycles }
    }
    /// Persists WavetableSynthRenderState's loop-wrap frame latch across the
    /// per-sample state rebuild — must mirror RealtimeChannelVoice exactly or
    /// the realtime/offline identity breaks.
    var wavetableChipFrameIndex: Int? {
        get { wavetableState.activeChipFrameIndex }
        set { wavetableState.activeChipFrameIndex = newValue }
    }
    var wavetableBankFrameOverride: Int? {
        get { wavetableState.bankFrameOverride }
        set { wavetableState.bankFrameOverride = newValue }
    }
    /// Pattern bank tick or legacy synced-loop seed; must mirror
    /// RealtimeChannelVoice exactly.
    var wavetableChipLoopAnchorTick: Int? {
        get { wavetableState.chipLoopAnchorTick }
        set { wavetableState.chipLoopAnchorTick = newValue }
    }
    var wavetableReleaseRequested = false
    var wavetableReleaseElapsedFrames: Double? {
        get { wavetableState.releaseElapsedFrames }
        set { wavetableState.releaseElapsedFrames = newValue }
    }
    var wavetableReleaseStartEnvelopeLevel: Double {
        get { wavetableState.releaseStartEnvelopeLevel }
        set { wavetableState.releaseStartEnvelopeLevel = newValue }
    }
    var wavetableIsFinished: Bool {
        get { wavetableState.isFinished }
        set { wavetableState.isFinished = newValue }
    }
    private var wavetableState: WavetableSynthRenderState
    private var phaseIncrementCacheKey: SamplePhaseIncrementCacheKey?
    private var phaseIncrementCacheValue: Double
    private var cachedTrackerPeriodNote: UInt16 = 0
    private var cachedTrackerAmigaPeriod: Double = .nan
    private var cachedTrackerVibratoOffset: Double = .nan
    private var cachedTrackerSemitoneOffset: Double = 0

    /// EC0/ECy used to slam volume straight to 0, which is an instantaneous amplitude
    /// jump — audible as a click/pop, worst on a wavetable voice sustaining near full
    /// volume. Fading over a few ticks removes the click while staying tick-quantized,
    /// matching what the exported Amiga player can actually do (one AUDxVOL write per
    /// tick) — see Paulinche_ApplyTickEffects in OCSTestProjectExporter.swift.
    static let noteCutRampTicks = 4

    init(
        note: Note? = nil,
        instrument: Instrument? = nil,
        volume: Double = 1,
        amigaPeriod: Double? = nil,
        portamentoTargetPeriod: Double? = nil,
        portamentoSpeed: Double = 0,
        glissandoEnabled: Bool = false,
        arpeggioX: Int = 0,
        arpeggioY: Int = 0,
        arpeggioSemitoneOffset: Int = 0,
        vibratoSpeed: Int = 0,
        vibratoDepth: Int = 0,
        vibratoPhase: Int = 0,
        vibratoPeriodOffset: Double = 0,
        vibratoWaveform: Int = 0,
        tremoloSpeed: Int = 0,
        tremoloDepth: Int = 0,
        tremoloPhase: Int = 0,
        tremoloVolumeOffset: Double = 0,
        tremoloWaveform: Int = 0,
        volumeSlideParameter: UInt8 = 0,
        noteCutTick: Int? = nil,
        noteCutRampStep: Double? = nil,
        retriggerTick: Int? = nil,
        sampleOffsetFramesMemory: Int = 0,
        rowEffect: MODRowEffect = .none,
        phase: Double = 0,
        triggerPhase: Double? = nil,
        elapsedFrames: Double = 0,
        pitchVarianceCents: Double = 0,
        wavetableBankStartOffsetFrames: Double = 0,
        wavetableFrameScanPhaseOffsetCycles: Double = 0
    ) {
        self.note = note
        self.instrument = instrument
        switch instrument {
            case let .sample(sample):
                self.preparedSample = PreparedSampleVoice(sample)
                self.preparedWavetable = nil
            case let .wavetable(wavetable):
                self.preparedSample = nil
                self.preparedWavetable = PreparedWavetableVoice(wavetable)
            case .sid, nil:
                self.preparedSample = nil
                self.preparedWavetable = nil
        }
        self.volume = volume
        self.amigaPeriod = amigaPeriod
        self.portamentoTargetPeriod = portamentoTargetPeriod
        self.portamentoSpeed = portamentoSpeed
        self.glissandoEnabled = glissandoEnabled
        self.arpeggioX = arpeggioX
        self.arpeggioY = arpeggioY
        self.arpeggioSemitoneOffset = arpeggioSemitoneOffset
        self.vibratoSpeed = vibratoSpeed
        self.vibratoDepth = vibratoDepth
        self.vibratoPhase = vibratoPhase
        self.vibratoPeriodOffset = vibratoPeriodOffset
        self.vibratoWaveform = vibratoWaveform
        self.tremoloSpeed = tremoloSpeed
        self.tremoloDepth = tremoloDepth
        self.tremoloPhase = tremoloPhase
        self.tremoloVolumeOffset = tremoloVolumeOffset
        self.tremoloWaveform = tremoloWaveform
        self.volumeSlideParameter = volumeSlideParameter
        self.noteCutTick = noteCutTick
        self.noteCutRampStep = noteCutRampStep
        self.retriggerTick = retriggerTick
        self.sampleOffsetFramesMemory = sampleOffsetFramesMemory
        self.rowEffect = rowEffect
        self.phase = phase
        self.triggerPhase = triggerPhase ?? phase
        self.elapsedFrames = elapsedFrames
        self.pitchVarianceCents = pitchVarianceCents
        self.wavetableBankStartOffsetFrames = wavetableBankStartOffsetFrames
        self.wavetableFrameScanPhaseOffsetCycles = wavetableFrameScanPhaseOffsetCycles
        self.wavetableState = WavetableSynthRenderState(
            phase: phase,
            elapsedFrames: elapsedFrames,
            bankStartOffsetFrames: wavetableBankStartOffsetFrames,
            frameScanPhaseOffsetCycles: wavetableFrameScanPhaseOffsetCycles
        )
        self.phaseIncrementCacheKey = nil
        self.phaseIncrementCacheValue = 0
    }

    var isActive: Bool {
        note != nil && instrument != nil
    }

    mutating func sampleOffsetFrame(for effect: EffectCommand?, playbackMode: SongPlaybackMode) -> Double? {
        guard let effect, effect.code.uppercased() == EffectCommand.sampleOffsetCode else { return nil }
        if let sampleOffsetFrame = effect.sampleOffsetFrame(playbackMode: playbackMode) {
            sampleOffsetFramesMemory = sampleOffsetFrame
        }
        return Double(sampleOffsetFramesMemory)
    }

    mutating func apply(effect: EffectCommand?, targetPeriod: Double?) {
        arpeggioSemitoneOffset = 0
        vibratoPeriodOffset = 0
        tremoloVolumeOffset = 0
        noteCutTick = nil
        retriggerTick = nil
        rhythmicGateMultiplier = 1
        rhythmicGateMask = 1
        rhythmicGateOpen = true
        guard let effect else {
            rowEffect = .none
            return
        }

        let code = effect.code.uppercased()
        switch code {
            case "0":
                if effect.argument > 0 {
                    arpeggioX = Int(effect.argument >> 4)
                    arpeggioY = Int(effect.argument & 0x0f)
                    rowEffect = .arpeggio
                } else {
                    rowEffect = .none
                }
            case "1":
                if effect.argument > 0 {
                    portamentoSpeed = Double(effect.argument)
                }
                rowEffect = .slideUp
            case "2":
                if effect.argument > 0 {
                    portamentoSpeed = Double(effect.argument)
                }
                rowEffect = .slideDown
            case "3":
                if effect.argument > 0 {
                    portamentoSpeed = Double(effect.argument)
                }
                if let targetPeriod {
                    portamentoTargetPeriod = targetPeriod
                }
                rowEffect = .tonePortamento
            case "G":
                if let rate = effect.tonePortamentoRate {
                    portamentoSpeed = rate
                }
                if let targetPeriod {
                    portamentoTargetPeriod = targetPeriod
                }
                rowEffect = .tonePortamento
            case "H":
                if let multiplier = effect.rhythmicGateMultiplier,
                   let mask = effect.rhythmicGateMask
                {
                    rhythmicGateMultiplier = multiplier
                    rhythmicGateMask = mask
                    rhythmicGateOpen = mask & 1 != 0
                    rowEffect = .rhythmicGate
                } else {
                    rowEffect = .none
                }
            case EffectCommand.nativeNoteOffCode:
                if case .wavetable = instrument {
                    wavetableReleaseRequested = true
                } else {
                    noteCutRampStep = volume / Double(Self.noteCutRampTicks)
                }
                rowEffect = .none
            case "4":
                applyVibratoParameter(effect.argument)
                rowEffect = .vibrato
            case "5":
                if let targetPeriod {
                    portamentoTargetPeriod = targetPeriod
                }
                applyVolumeSlideParameter(effect.argument)
                rowEffect = .tonePortamentoVolumeSlide
            case "6":
                applyVolumeSlideParameter(effect.argument)
                rowEffect = .vibratoVolumeSlide
            case "7":
                applyTremoloParameter(effect.argument)
                rowEffect = .tremolo
            case "A":
                applyVolumeSlideParameter(effect.argument)
                rowEffect = .volumeSlide
            case "E":
                applyExtendedEffect(effect.argument)
            case EffectCommand.legatoCode:
                if let targetPeriod {
                    portamentoTargetPeriod = targetPeriod
                }
                rowEffect = .none
            default:
                rowEffect = .none
        }
    }

    mutating func applyTickEffects(tick: Int, rowTickCount: Int) {
        switch rowEffect {
            case .none:
                arpeggioSemitoneOffset = 0
                vibratoPeriodOffset = 0
                tremoloVolumeOffset = 0
            case .arpeggio:
                switch tick % 3 {
                    case 1:
                        arpeggioSemitoneOffset = arpeggioX
                    case 2:
                        arpeggioSemitoneOffset = arpeggioY
                    default:
                        arpeggioSemitoneOffset = 0
                }
            case .slideUp:
                amigaPeriod = max(1, (amigaPeriod ?? 1) - max(1, portamentoSpeed))
            case .slideDown:
                amigaPeriod = min(8_192, (amigaPeriod ?? 1) + max(1, portamentoSpeed))
            case .tonePortamento:
                applyTonePortamento()
            case .tonePortamentoVolumeSlide:
                applyTonePortamento()
                applyVolumeSlideTick()
            case .vibrato:
                applyVibratoTick()
            case .vibratoVolumeSlide:
                applyVibratoTick()
                applyVolumeSlideTick()
            case .tremolo:
                applyTremoloTick()
            case .volumeSlide:
                applyVolumeSlideTick()
            case .rhythmicGate:
                let ticks = max(1, rowTickCount)
                let clampedTick = min(ticks - 1, max(0, tick))
                let substep = min(
                    rhythmicGateMultiplier - 1,
                    (clampedTick * rhythmicGateMultiplier) / ticks
                )
                rhythmicGateOpen = rhythmicGateMask & UInt8(1 << substep) != 0
        }
        applyScheduledTickEffects(tick: tick)
    }

    private mutating func applyTonePortamento() {
        vibratoPeriodOffset = 0
        guard let target = portamentoTargetPeriod else { return }
        let current = amigaPeriod ?? target
        let speed = max(0, portamentoSpeed)
        guard speed > 0 else { return }
        if current > target {
            amigaPeriod = max(target, current - speed)
        } else if current < target {
            amigaPeriod = min(target, current + speed)
        }
        if glissandoEnabled, let period = amigaPeriod {
            amigaPeriod = AmigaMODPlayback.quantizedPeriod(period)
        }
    }

    private mutating func applyVibratoParameter(_ parameter: UInt8) {
        let speed = Int(parameter >> 4)
        let depth = Int(parameter & 0x0f)
        if speed > 0 {
            vibratoSpeed = speed
        }
        if depth > 0 {
            vibratoDepth = depth
        }
    }

    private mutating func applyVibratoTick() {
        vibratoPeriodOffset = waveformValue(phase: vibratoPhase, waveform: vibratoWaveform) * Double(vibratoDepth) * 2.0
        vibratoPhase = (vibratoPhase + vibratoSpeed) & 0x3f
    }

    private mutating func applyTremoloParameter(_ parameter: UInt8) {
        let speed = Int(parameter >> 4)
        let depth = Int(parameter & 0x0f)
        if speed > 0 {
            tremoloSpeed = speed
        }
        if depth > 0 {
            tremoloDepth = depth
        }
    }

    private mutating func applyTremoloTick() {
        tremoloVolumeOffset = waveformValue(phase: tremoloPhase, waveform: tremoloWaveform) * Double(tremoloDepth) / 64.0
        tremoloPhase = (tremoloPhase + tremoloSpeed) & 0x3f
    }

    private func waveformValue(phase: Int, waveform: Int) -> Double {
        switch waveform & 0x03 {
            case 1:
                return 1.0 - (Double(phase & 0x3f) / 32.0)
            case 2:
                return (phase & 0x20) == 0 ? 1.0 : -1.0
            case 3:
                let value = (phase & 0x3f) ^ ((phase & 0x0f) << 2)
                return (Double(value & 0x3f) / 31.5) - 1.0
            default:
                let angle = (Double(phase & 0x3f) / 64.0) * Double.pi * 2.0
                return sin(angle)
        }
    }

    private mutating func applyVolumeSlideParameter(_ parameter: UInt8) {
        if parameter > 0 {
            volumeSlideParameter = parameter
        }
    }

    private mutating func applyVolumeSlideTick() {
        let up = Double(volumeSlideParameter >> 4) / 64.0
        let down = Double(volumeSlideParameter & 0x0f) / 64.0
        if up > 0 {
            volume = min(1, volume + up)
        } else if down > 0 {
            volume = max(0, volume - down)
        }
    }

    private mutating func applyExtendedEffect(_ parameter: UInt8) {
        let command = parameter >> 4
        let value = parameter & 0x0f
        switch command {
            case 0x01:
                amigaPeriod = max(1, (amigaPeriod ?? 1) - Double(value))
                rowEffect = .none
            case 0x02:
                amigaPeriod = min(8_192, (amigaPeriod ?? 1) + Double(value))
                rowEffect = .none
            case 0x03:
                glissandoEnabled = value > 0
                rowEffect = .none
            case 0x04:
                vibratoWaveform = Int(value)
                rowEffect = .none
            case 0x07:
                tremoloWaveform = Int(value)
                rowEffect = .none
            case 0x09:
                if value > 0 {
                    retriggerTick = Int(value)
                }
                rowEffect = .none
            case 0x0a:
                volume = min(1, volume + Double(value) / 64.0)
                rowEffect = .none
            case 0x0b:
                volume = max(0, volume - Double(value) / 64.0)
                rowEffect = .none
            case 0x0c:
                noteCutTick = Int(value)
                rowEffect = .none
            default:
                rowEffect = .none
        }
    }

    private mutating func applyScheduledTickEffects(tick: Int) {
        if let noteCutTick, tick >= noteCutTick {
            self.noteCutTick = nil
            noteCutRampStep = volume / Double(Self.noteCutRampTicks)
        }
        if let step = noteCutRampStep {
            volume = max(0, volume - step)
            if volume <= 0 {
                noteCutRampStep = nil
            }
        }
        if let retriggerTick, retriggerTick > 0, tick % retriggerTick == 0 {
            phase = triggerPhase
            elapsedFrames = 0
            wavetableChipFrameIndex = nil
            wavetableState.cachedBodyTick = Int.min
        }
    }

    mutating func render(sampleRate: Double, framesPerEnvelopeTick: Double) -> Float {
        guard let note else { return 0 }
        if let preparedWavetable {
            return render(preparedWavetable: preparedWavetable, note: note, sampleRate: sampleRate)
        }
        if let preparedSample {
            return render(sample: preparedSample.sample, note: note, sampleRate: sampleRate, framesPerEnvelopeTick: framesPerEnvelopeTick)
        }
        return 0
    }

    private mutating func render(sample: borrowing SampleInstrument, note: Note, sampleRate: Double, framesPerEnvelopeTick: Double) -> Float {
        guard !sample.frames.isEmpty else { return 0 }
        wrapSamplePhaseIfNeeded(sample)
        guard phase >= 0, phase < Double(sample.effectiveEndFrame) else { return 0 }
        let envelopeMultiplier = volumeEnvelopeMultiplier(sample.volumeEnvelope, elapsedFrames: elapsedFrames, framesPerEnvelopeTick: framesPerEnvelopeTick)
        let effectiveVolume = min(1, max(0, volume + tremoloVolumeOffset)) * (rhythmicGateOpen ? 1 : 0)
        let value = interpolatedFrame(in: sample) * Float(effectiveVolume * envelopeMultiplier * sample.outputLevel)
        phase += phaseIncrement(for: sample, note: note, outputSampleRate: sampleRate)
        elapsedFrames += 1
        wrapSamplePhaseIfNeeded(sample)
        return value
    }

    private func interpolatedFrame(in sample: borrowing SampleInstrument) -> Float {
        let lowerIndex = Int(phase)
        guard sample.frames.indices.contains(lowerIndex) else { return 0 }
        let fraction = Float(phase - Double(lowerIndex))
        let upperIndex = sample.playbackInterpolationUpperFrame(after: lowerIndex)
        let lower = sample.frames[lowerIndex]
        let upper = sample.frames[upperIndex]
        return lower + ((upper - lower) * fraction)
    }

    private mutating func phaseIncrement(for sample: borrowing SampleInstrument, note: Note, outputSampleRate: Double) -> Double {
        let key = SamplePhaseIncrementCacheKey(
            sourceKind: SamplePhaseIncrementCacheKey.sourceKindValue(sample.source),
            sourceSampleRate: sample.metadata.sampleRate,
            rootMIDINote: sample.rootNote.midiNote,
            finetune: sample.finetune,
            fineTuneCents: sample.fineTuneCents,
            noteMIDINote: note.midiNote,
            outputSampleRate: outputSampleRate,
            amigaPeriod: amigaPeriod,
            arpeggioSemitoneOffset: arpeggioSemitoneOffset,
            vibratoPeriodOffset: vibratoPeriodOffset,
            pitchVarianceCents: pitchVarianceCents
        )
        if phaseIncrementCacheKey == key {
            return phaseIncrementCacheValue
        }
        let value = uncachedPhaseIncrement(for: sample, note: note, outputSampleRate: outputSampleRate)
        phaseIncrementCacheKey = key
        phaseIncrementCacheValue = value
        return value
    }

    private mutating func uncachedPhaseIncrement(for sample: borrowing SampleInstrument, note: Note, outputSampleRate: Double) -> Double {
        if sample.source?.kind == .importedMOD, let amigaPeriod, amigaPeriod > 0 {
            let arpeggioRatio = pow(2.0, Double(arpeggioSemitoneOffset) / 12.0)
            let arpeggioPeriod = amigaPeriod / arpeggioRatio
            let effectivePeriod = max(1, arpeggioPeriod + vibratoPeriodOffset)
            let varianceRatio = pow(2.0, pitchVarianceCents / 1_200.0)
            return (AmigaMODPlayback.sampleRate(period: effectivePeriod) * varianceRatio) / outputSampleRate
        }

        let sourceRate = sample.source?.kind == .importedXM ? 8_363.0 : sample.metadata.sampleRate
        let tunedSemitones = Double(note.midiNote - sample.rootNote.midiNote + arpeggioSemitoneOffset)
            + (Double(sample.finetune) / 128.0)
            + (Double(sample.fineTuneCents) / 100.0)
            + (pitchVarianceCents / 100.0)
            + cachedTrackerPeriodSemitoneOffset(for: note)
        let pitchRatio = pow(2.0, tunedSemitones / 12.0)
        return pitchRatio * sourceRate / outputSampleRate
    }

    private mutating func cachedTrackerPeriodSemitoneOffset(for note: Note) -> Double {
        guard let amigaPeriod else { return 0 }
        if note.amigaPeriod == cachedTrackerPeriodNote,
           amigaPeriod == cachedTrackerAmigaPeriod,
           vibratoPeriodOffset == cachedTrackerVibratoOffset {
            return cachedTrackerSemitoneOffset
        }
        let effectivePeriod = max(1, amigaPeriod + vibratoPeriodOffset)
        let offset = 12.0 * log2(Double(note.amigaPeriod) / effectivePeriod)
        cachedTrackerPeriodNote = note.amigaPeriod
        cachedTrackerAmigaPeriod = amigaPeriod
        cachedTrackerVibratoOffset = vibratoPeriodOffset
        cachedTrackerSemitoneOffset = offset
        return offset
    }

    private func volumeEnvelopeMultiplier(_ envelope: SampleVolumeEnvelope?, elapsedFrames: Double, framesPerEnvelopeTick: Double) -> Double {
        guard let envelope, !envelope.points.isEmpty else { return 1 }
        let tick = effectiveEnvelopeTick(envelope, tick: elapsedFrames / max(1, framesPerEnvelopeTick))
        return envelopeValue(envelope.points, at: tick) / 64.0
    }

    private func effectiveEnvelopeTick(_ envelope: SampleVolumeEnvelope, tick: Double) -> Double {
        if let sustainPoint = envelope.sustainPoint, envelope.points.indices.contains(sustainPoint) {
            return min(tick, Double(envelope.points[sustainPoint].tick))
        }
        guard let loop = envelope.loop,
              envelope.points.indices.contains(loop.startPoint),
              envelope.points.indices.contains(loop.endPoint)
        else { return tick }

        let start = Double(envelope.points[loop.startPoint].tick)
        let end = Double(envelope.points[loop.endPoint].tick)
        guard tick > end, end > start else { return tick }
        return start + (tick - start).truncatingRemainder(dividingBy: end - start)
    }

    private func envelopeValue(_ points: [SampleVolumeEnvelopePoint], at tick: Double) -> Double {
        guard !points.isEmpty else { return 64 }
        let first = points[0]
        if tick <= Double(first.tick) { return Double(first.value) }

        var index = 1
        while index < points.count {
            let previous = points[index - 1]
            let next = points[index]
            if tick <= Double(next.tick) {
                let span = max(1, Double(next.tick - previous.tick))
                let fraction = (tick - Double(previous.tick)) / span
                return Double(previous.value) + ((Double(next.value) - Double(previous.value)) * fraction)
            }
            index += 1
        }

        return Double(points.last?.value ?? 64)
    }

    private mutating func wrapSamplePhaseIfNeeded(_ sample: borrowing SampleInstrument) {
        guard let loop = sample.loop else { return }
        let start = Double(min(max(0, loop.startFrame), max(0, sample.frames.count - 1)))
        let end = Double(min(max(loop.endFrame, loop.startFrame), sample.effectiveEndFrame))
        guard end > start else { return }
        guard phase >= end else { return }

        let loopLength = end - start
        if loopLength > 0 {
            phase = start + (phase - start).truncatingRemainder(dividingBy: loopLength)
        } else {
            phase = start
        }
    }

    private mutating func render(preparedWavetable: PreparedWavetableVoice, note: Note, sampleRate: Double) -> Float {
        guard !preparedWavetable.wavetable.frames.isEmpty, preparedWavetable.wavetable.frameSize > 0 else { return 0 }
        let effectiveVolume = min(1, max(0, volume + tremoloVolumeOffset)) * (rhythmicGateOpen ? 1 : 0)
        if wavetableReleaseRequested {
            WavetableSynthRuntime.beginRelease(
                wavetable: preparedWavetable.wavetable,
                state: &wavetableState,
                sampleRate: sampleRate
            )
            wavetableReleaseRequested = false
        }
        let semitoneOffset = Double(arpeggioSemitoneOffset)
            + (pitchVarianceCents / 100.0)
            + cachedTrackerPeriodSemitoneOffset(for: note)
        let value = WavetableSynthRuntime.render(
            wavetable: preparedWavetable.wavetable,
            macro: preparedWavetable.projection.chipMacro,
            midiNote: note.midiNote,
            state: &wavetableState,
            sampleRate: sampleRate,
            volume: effectiveVolume,
            semitoneOffset: semitoneOffset
        )
        phase = wavetableState.phase
        elapsedFrames = wavetableState.elapsedFrames
        return value
    }
}

private enum AmigaMODPlayback {
    private static let palClock = 7_093_789.2
    private static let periodTable: [Double] = [
        1712, 1616, 1524, 1440, 1356, 1280, 1208, 1140, 1076, 1016, 960, 906,
        856, 808, 762, 720, 678, 640, 604, 570, 538, 508, 480, 453,
        428, 404, 381, 360, 339, 320, 302, 285, 269, 254, 240, 226,
        214, 202, 190, 180, 170, 160, 151, 143, 135, 127, 120, 113
    ]

    static func sampleRate(period: Double) -> Double {
        guard period > 0 else { return 0 }
        return palClock / (2.0 * period)
    }

    static func quantizedPeriod(_ period: Double) -> Double {
        periodTable.min { abs($0 - period) < abs($1 - period) } ?? period
    }
}

private enum MODRowEffect {
    case none
    case arpeggio
    case slideUp
    case slideDown
    case tonePortamento
    case tonePortamentoVolumeSlide
    case vibrato
    case vibratoVolumeSlide
    case tremolo
    case volumeSlide
    case rhythmicGate
}
