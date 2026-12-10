import Foundation
import PaulincheCore

public struct PlaybackPosition: Equatable, Sendable {
    public var order: Int
    public var row: Int

    public init(order: Int = 0, row: Int = 0) {
        self.order = order
        self.row = row
    }
}

public struct RealtimeStereoSample: Equatable, Sendable {
    public var left: Float
    public var right: Float

    public init(left: Float = 0, right: Float = 0) {
        self.left = left
        self.right = right
    }
}

public struct RealtimePlaybackTone: Equatable, Sendable {
    public var channel: Int
    public var midiNote: Int
    public var instrumentIndex: Int

    public init(channel: Int, midiNote: Int, instrumentIndex: Int) {
        self.channel = max(0, channel)
        self.midiNote = min(127, max(0, midiNote))
        self.instrumentIndex = max(0, instrumentIndex)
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

public final class RealtimeSongRenderer: @unchecked Sendable {
    private var song: PaulincheSong
    private var songModulation: SongBankModulationPlan
    private var songModulationRowTick = 0
    private var songModulationRepetition = 0
    private var lastSongModulationTick = -1
    private let sampleRate: Double
    /// Clicks on every beat row while set; owned by the audio thread.
    public var isMetronomeEnabled = false
    private var metronomeClick: MetronomeClickVoice
    private var startOrderIndex: Int
    private var endOrderIndex: Int
    private var loopMode: LoopMode
    private var stereoSeparation: Double
    private var wavetableHeadroom: Double
    private var mutedChannels: Set<Int>
    private var soloedChannels: Set<Int>
    private var channelIsAudible: [Bool] = []
    private var channelPanLeft: [Float] = []
    private var channelPanRight: [Float] = []
    private var voices: [RealtimeChannelVoice]
    private var instrumentMemory: [Int?]
    private var tempo: Int
    private var speed: Int
    private var orderIndex = 0
    private var rowIndex = 0
    private var rowStreamIndex = 0
    // Lazy per-order repeat counter: it re-syncs to the current order the first
    // time that order ends, so flow jumps, range wraps and live seeks need no
    // explicit reset — they simply land on a new order and the count follows.
    private var orderPlaysRemaining = 0
    private var repeatCounterOrder = -1
    private var effectiveSpeed = 1
    private var framesRemainingInRow = 0
    private var framesElapsedInRow = 0
    private var prepared = false
    private var finished = false
    private var channelLevels: [Double]
    private var delayedTriggers: [RealtimeDelayedVoiceTrigger] = []
    private var nextDelayedTriggerIndex = 0
    private var lastAppliedTick = 0
    private var currentRowTickCount = 1
    private var currentFramesPerEnvelopeTick = 1.0
    /// After this many rows have fired their events, further rows render as if
    /// empty: voices ring out, but nothing new triggers — the row-preview mode.
    private let rowEventLimit: Int?
    private var rowsTriggered = 0
    private var pendingFlow = MODPatternFlow()
    private var patternLoopState = MODPatternLoopState()
    private var randomizer = InstrumentVarianceRandomizer(seed: 0x5265_616c_7469_6d65)
    private var referenceFrames = 0
    public private(set) var referenceOrigin = PlaybackPosition()
    /// Rendered audio time since the current transport loop began. MOD flow
    /// effects remain continuous; transport loops reset to their own origin.
    public var referenceElapsedSeconds: Double { Double(referenceFrames) / sampleRate }

    public init(
        song: PaulincheSong,
        sampleRate: Double = 44_100,
        startOrder: Int = 0,
        startRow: Int = 0,
        endOrderExclusive: Int? = nil,
        loopMode: LoopMode = .off,
        stereoSeparation: Double = 1.0,
        wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = [],
        rowEventLimit: Int? = nil
    ) {
        self.rowEventLimit = rowEventLimit
        self.song = song
        self.songModulation = SongBankModulationPlan(song: song)
        self.sampleRate = sampleRate
        self.metronomeClick = MetronomeClickVoice(sampleRate: sampleRate)
        self.startOrderIndex = min(max(0, startOrder), max(0, song.orders.count - 1))
        self.endOrderIndex = min(max((endOrderExclusive ?? song.orders.count), self.startOrderIndex + 1), song.orders.count)
        self.loopMode = loopMode
        self.stereoSeparation = Self.clampedStereoSeparation(stereoSeparation)
        self.wavetableHeadroom = WavetableInstrument.clampedOscillatorHeadroom(wavetableHeadroom)
        self.mutedChannels = Self.normalizedChannels(mutedChannels, channelCount: song.channelCount)
        self.soloedChannels = Self.normalizedChannels(soloedChannels, channelCount: song.channelCount)
        self.voices = Array(repeating: RealtimeChannelVoice(), count: song.channelCount)
        self.instrumentMemory = Array(repeating: nil, count: song.channelCount)
        self.tempo = song.tempo
        self.speed = song.speed
        self.orderIndex = self.startOrderIndex
        let startPatternID = song.orders.indices.contains(self.startOrderIndex)
            ? song.orders[self.startOrderIndex].patternID
            : Pattern.defaultID
        let startRowCount = song.patterns.first(where: { $0.id == startPatternID })?.rows.count ?? 0
        self.rowIndex = min(max(0, startRow), max(0, startRowCount - 1))
        self.referenceOrigin = PlaybackPosition(order: orderIndex, row: rowIndex)
        self.instrumentMemory = Self.initialInstrumentMemory(
            in: song,
            beforeOrder: self.startOrderIndex,
            beforeRow: self.rowIndex
        )
        // Starting inside a pattern must preserve its groove phase; otherwise
        // an odd/even groove would flip merely because playback began mid-pattern.
        self.rowStreamIndex = self.rowIndex
        self.channelLevels = Array(repeating: 0, count: song.channelCount)
        rebuildChannelMixAndPanTables()
    }

    public var position: PlaybackPosition {
        PlaybackPosition(order: orderIndex, row: rowIndex)
    }

    /// Fraction (0..<1) of the current row that has already been rendered, so
    /// consumers can align to the musical grid with sub-row precision.
    public var rowProgress: Double {
        let totalFrames = framesElapsedInRow + framesRemainingInRow
        guard totalFrames > 0 else { return 0 }
        return min(1, max(0, Double(framesElapsedInRow) / Double(totalFrames)))
    }

    public var levels: [Double] {
        channelLevels
    }

    public var activeTones: [RealtimePlaybackTone] {
        voices.indices.compactMap { channel in
            guard isAudible(channel: channel),
                  let tone = voices[channel].playbackTone(
                      channel: channel,
                      sampleRate: sampleRate,
                      framesPerEnvelopeTick: currentFramesPerEnvelopeTick,
                      wavetableHeadroom: wavetableHeadroom
                  )
            else { return nil }
            return tone
        }
    }

    public var isFinished: Bool {
        finished
    }

    public func render(frames frameCount: Int) -> [Float] {
        beginMeteringInterval()
        var output = Array(repeating: Float(0), count: max(0, frameCount))
        for index in output.indices {
            output[index] = renderOne()
        }
        return output
    }

    public func renderOne() -> Float {
        let sample = renderStereoOne()
        return min(1, max(-1, sample.left + sample.right))
    }

    public func renderStereoOne() -> RealtimeStereoSample {
        guard !finished else { return RealtimeStereoSample() }
        if !prepared {
            prepareCurrentRow()
        }
        if finished { return RealtimeStereoSample() }

        applyDelayedTriggersIfNeeded()
        applyTickEffectsIfNeeded()
        applySongModulationIfNeeded()

        var left: Float = 0
        var right: Float = 0
        let count = voices.count
        var channel = 0
        while channel < count {
            let channelSample = voices[channel].render(sampleRate: sampleRate, framesPerEnvelopeTick: currentFramesPerEnvelopeTick, wavetableHeadroom: wavetableHeadroom)
            let audibleSample = channelIsAudible[channel] ? channelSample : 0
            let absolute = Double(abs(audibleSample))
            if absolute > channelLevels[channel] {
                channelLevels[channel] = min(1, absolute)
            }
            left += audibleSample * channelPanLeft[channel]
            right += audibleSample * channelPanRight[channel]
            channel += 1
        }
        framesRemainingInRow -= 1
        framesElapsedInRow += 1
        referenceFrames += 1
        if framesRemainingInRow <= 0 {
            advanceRow()
            prepareCurrentRow()
        }
        return RealtimeStereoSample(
            left: min(1, max(-1, left)),
            right: min(1, max(-1, right))
        )
    }

    /// Starts a new raw metering window. Samples rendered until the next call
    /// contribute their maximum absolute amplitude; release and peak hold are
    /// deliberately owned by the shared app-level meter ballistics.
    public func beginMeteringInterval() {
        for index in channelLevels.indices {
            channelLevels[index] = 0
        }
    }

    public func setStereoSeparation(_ value: Double) {
        stereoSeparation = Self.clampedStereoSeparation(value)
        rebuildChannelMixAndPanTables()
    }

    public func setWavetableHeadroom(_ value: Double) {
        wavetableHeadroom = WavetableInstrument.clampedOscillatorHeadroom(value)
    }

    public func setChannelMix(mutedChannels: Set<Int>, soloedChannels: Set<Int>) {
        self.mutedChannels = Self.normalizedChannels(mutedChannels, channelCount: song.channelCount)
        self.soloedChannels = Self.normalizedChannels(soloedChannels, channelCount: song.channelCount)
        rebuildChannelMixAndPanTables()
    }

    public func setLoopMode(_ mode: LoopMode) {
        loopMode = mode
    }

    /// Rebounds the order range without touching the play position, so the
    /// range can follow record arm/disarm mid-playback. A position outside the
    /// new range resolves at the next order advance via
    /// `normalizeRangeAfterOrderAdvance`.
    public func setPlaybackRange(startOrder: Int, endOrderExclusive: Int?) {
        startOrderIndex = min(max(0, startOrder), max(0, song.orders.count - 1))
        endOrderIndex = min(max((endOrderExclusive ?? song.orders.count), startOrderIndex + 1), song.orders.count)
    }

    public func updateSong(_ song: PaulincheSong) {
        self.song = song
        songModulation = SongBankModulationPlan(song: song)
        songModulationRowTick = songModulation.tick(order: orderIndex, repetition: songModulationRepetition, row: rowIndex)
        lastSongModulationTick = -1
        tempo = song.tempo
        speed = song.speed
        if voices.count != song.channelCount {
            voices = Array(repeating: RealtimeChannelVoice(), count: song.channelCount)
            instrumentMemory = Self.initialInstrumentMemory(
                in: song,
                beforeOrder: orderIndex,
                beforeRow: rowIndex
            )
        }
        for index in voices.indices {
            voices[index].wavetableBankFrameOverride = nil
            guard let activeInstrument = voices[index].instrument else { continue }
            guard let instrumentIndex = song.instruments.firstIndex(where: { $0.id == activeInstrument.id }) else {
                voices[index].setInstrument(nil, index: nil)
                continue
            }
            voices[index].setInstrument(song.instruments[instrumentIndex].resolvingBeatSyncedRates(ticksPerBeat: beatSyncTicksPerBeat), index: instrumentIndex)
        }
        if channelLevels.count != song.channelCount {
            channelLevels = Array(repeating: 0, count: song.channelCount)
        }
        mutedChannels = Self.normalizedChannels(mutedChannels, channelCount: song.channelCount)
        soloedChannels = Self.normalizedChannels(soloedChannels, channelCount: song.channelCount)
        rebuildChannelMixAndPanTables()
    }

    private func rebuildChannelMixAndPanTables() {
        let count = max(1, song.channelCount)
        channelIsAudible = (0..<count).map { channel in
            guard !mutedChannels.contains(channel) else { return false }
            return soloedChannels.isEmpty || soloedChannels.contains(channel)
        }
        channelPanLeft = (0..<count).map { Float(stereoPan(forChannel: $0).left) }
        channelPanRight = (0..<count).map { Float(stereoPan(forChannel: $0).right) }
    }

    private func isAudible(channel: Int) -> Bool {
        guard channelIsAudible.indices.contains(channel) else { return false }
        return channelIsAudible[channel]
    }

    private func stereoPan(forChannel channel: Int) -> (left: Double, right: Double) {
        let baseGain = 1.0 / Double(max(1, song.channelCount))
        let leftBiased = Self.isClassicAmigaLeftChannel(channel)
        // Stereo width redistributes each channel between both outputs without
        // changing its total pan weight. Hard classic-Amiga stereo uses the full
        // base gain on one side; mono sends half to each side. This mirrors the
        // level-preserving mixed-stereo law used by UAE instead of making the
        // master bus 6 dB louder as separation approaches mono.
        let primary = baseGain * (0.5 + (0.5 * stereoSeparation))
        let crossfeed = baseGain * (0.5 - (0.5 * stereoSeparation))
        return leftBiased
            ? (primary, crossfeed)
            : (crossfeed, primary)
    }

    private static func isClassicAmigaLeftChannel(_ channel: Int) -> Bool {
        switch channel % 4 {
            case 0, 3:
                true
            default:
                false
        }
    }

    private static func clampedStereoSeparation(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    private static func normalizedChannels(_ channels: Set<Int>, channelCount: Int) -> Set<Int> {
        channels.filter { (0..<max(1, channelCount)).contains($0) }
    }

    private func prepareCurrentRow() {
        guard let row = currentRow() else {
            finished = true
            return
        }
        // Beyond the row-event limit every row behaves like an empty one:
        // timing keeps flowing (groove phase included) so held voices ring
        // out naturally, but nothing new fires and row-scoped effects end.
        let suppressesEvents = rowEventLimit.map { rowsTriggered >= $0 } ?? false
        if !suppressesEvents {
            applyTimingEffects(row: row)
        }
        if let absoluteRow = songModulation.rowStreamIndex(order: orderIndex, repetition: songModulationRepetition, row: rowIndex) {
            rowStreamIndex = absoluteRow
        }
        // The groove overrides the fixed speed (and Fxx) per row so the host's
        // row length matches the OCS player frame for frame.
        effectiveSpeed = PlaybackTiming.effectiveTicksPerRow(baseSpeed: speed, groove: song.groove, rowStreamIndex: rowStreamIndex)
        let rowSeconds = PlaybackTiming.playbackRowSeconds(
            tempo: tempo,
            baseSpeed: speed,
            groove: song.groove,
            rowStreamIndex: rowStreamIndex
        )
        rowStreamIndex += 1
        let baseRowFrames = max(1, Int(sampleRate * rowSeconds))
        let delayMultiplier = suppressesEvents ? 1 : patternDelayMultiplier(row: row)
        framesRemainingInRow = baseRowFrames * delayMultiplier
        framesElapsedInRow = 0
        songModulationRowTick = songModulation.tick(order: orderIndex, repetition: songModulationRepetition, row: rowIndex)
        lastSongModulationTick = -1
        lastAppliedTick = 0
        currentRowTickCount = max(1, effectiveSpeed * delayMultiplier)
        currentFramesPerEnvelopeTick = Double(framesRemainingInRow) / Double(currentRowTickCount)
        if suppressesEvents {
            pendingFlow = MODPatternFlow()
            delayedTriggers = []
            for channel in voices.indices {
                voices[channel].apply(effect: nil, targetPeriod: nil)
            }
        } else {
            pendingFlow = patternFlow(row: row)
            delayedTriggers = trigger(row: row, rowFrames: baseRowFrames).sorted { $0.frame < $1.frame }
            rowsTriggered += 1
        }
        nextDelayedTriggerIndex = 0
        if isMetronomeEnabled, rowIndex % MetronomeBeat.rowsPerBeat == 0 {
            metronomeClick.trigger(accent: rowIndex % (MetronomeBeat.rowsPerBeat * MetronomeBeat.beatsPerBar) == 0)
        }
        prepared = true
    }

    /// The metronome click for the frame `renderStereoOne()` just produced.
    /// It sits on the song's own row clock, so it follows speed, Fxx, groove
    /// and pattern delays exactly. Kept out of the music mix on purpose:
    /// meters and the oscilloscope must not see it.
    public func nextMetronomeSample() -> Float {
        metronomeClick.nextSample()
    }

    private func currentRow() -> PatternRow? {
        guard song.orders.indices.contains(orderIndex) else { return nil }
        let patternID = song.orders[orderIndex].patternID
        guard let pattern = song.patterns.first(where: { $0.id == patternID }) else { return nil }
        guard pattern.rows.indices.contains(rowIndex) else { return nil }
        return pattern.rows[rowIndex]
    }

    private func currentPatternRowCount() -> Int {
        guard song.orders.indices.contains(orderIndex) else { return 0 }
        let patternID = song.orders[orderIndex].patternID
        return song.patterns.first(where: { $0.id == patternID })?.rows.count ?? 0
    }

    private func advanceRow() {
        prepared = false
        if let loopRow = patternLoopDestination(row: currentRow(), rowIndex: rowIndex) {
            rowIndex = min(max(0, loopRow), max(0, currentPatternRowCount() - 1))
            return
        }
        if let jumpOrder = pendingFlow.positionJump {
            songModulationRepetition = 0
            orderIndex = min(max(0, jumpOrder), song.orders.count)
            rowIndex = min(max(0, pendingFlow.patternBreakRow ?? 0), max(0, currentPatternRowCount() - 1))
            normalizeRangeAfterOrderAdvance()
            return
        }
        if let breakRow = pendingFlow.patternBreakRow {
            songModulationRepetition = 0
            orderIndex += 1
            rowIndex = min(max(0, breakRow), max(0, currentPatternRowCount() - 1))
            normalizeRangeAfterOrderAdvance()
            return
        }
        rowIndex += 1
        if rowIndex >= currentPatternRowCount() {
            rowIndex = 0
            // Pattern loop stays on whatever order the play head currently sits on,
            // so it follows position jumps (Bxx/Dxx) and live seeks instead of a fixed range.
            if loopMode == .pattern {
                resetReferenceClock()
                return
            }
            if repeatCounterOrder != orderIndex {
                repeatCounterOrder = orderIndex
                orderPlaysRemaining = song.repeatCount(forOrder: orderIndex)
            }
            orderPlaysRemaining -= 1
            if orderPlaysRemaining > 0 {
                songModulationRepetition += 1
                return          // replay this order; play head stays put, still in range
            }
            songModulationRepetition = 0
            orderIndex += 1
        }
        normalizeRangeAfterOrderAdvance()
    }

    private func normalizeRangeAfterOrderAdvance() {
        guard orderIndex >= endOrderIndex || orderIndex >= song.orders.count else { return }
        if loopMode == .arrangement, startOrderIndex < endOrderIndex {
            songModulationRepetition = 0
            orderIndex = startOrderIndex
            rowIndex = 0
            resetReferenceClock()
        } else {
            finished = true
        }
    }

    private func resetReferenceClock() {
        referenceFrames = 0
        referenceOrigin = position
    }

    private func trigger(row: PatternRow, rowFrames: Int) -> [RealtimeDelayedVoiceTrigger] {
        var delayedTriggers: [RealtimeDelayedVoiceTrigger] = []
        for channel in 0..<min(row.cells.count, voices.count) {
            let cell = row.cells[channel]
            if let instrument = cell.instrument {
                instrumentMemory[channel] = instrument
            }
            guard let note = cell.note else {
                let resolution = cell.instrument.flatMap { instrumentResolution(at: $0) }
                if let resolution {
                    voices[channel].volume = Double(
                        volumeValue(for: cell) ?? defaultVolume(for: resolution.instrument)
                    ) / 64.0
                } else if let volume = volumeValue(for: cell) {
                    voices[channel].volume = Double(volume) / 64.0
                }
                voices[channel].apply(effect: cell.effect, targetPeriod: nil)
                continue
            }
            let resolution = (cell.instrument ?? instrumentMemory[channel]).flatMap {
                instrumentResolution(at: $0)
            }
            let resolvedInstrument = resolution?.instrument
            let effectOffset = voices.indices.contains(channel) ? voices[channel].sampleOffsetFrame(for: cell.effect, playbackMode: song.playbackMode) : nil
            let phase = InstrumentPlaybackVariance.startPhase(for: resolvedInstrument, effectOffsetFrames: effectOffset, randomizer: &randomizer)
            let pitchVarianceCents = InstrumentPlaybackVariance.pitchCents(for: resolvedInstrument, randomizer: &randomizer)
            let volumeMultiplier = InstrumentPlaybackVariance.volumeMultiplier(for: resolvedInstrument, randomizer: &randomizer)
            let wavetableMotionVariance = InstrumentPlaybackVariance.wavetableMotion(
                for: resolvedInstrument,
                randomizer: &randomizer
            )
            let sampleOffsetFramesMemory = voices.indices.contains(channel) ? voices[channel].sampleOffsetFramesMemory : 0
            // Pattern bank motion counts groove ticks from the pattern start.
            // Legacy Note-clock sync retains its nominal row/speed loop seed.
            let loopAnchorTick: Int? = resolution.flatMap { resolved in
                guard case let .wavetable(original) = song.instruments[resolved.index],
                      original.hasBeatSyncedRates || original.synthProgram.timbreClock == .pattern else { return nil }
                if original.synthProgram.timbreClock == .pattern {
                    return WavetableTimbreClock.patternTick(row: rowIndex, baseSpeed: song.speed, groove: song.groove)
                }
                return rowIndex * max(1, song.speed)
            }
            var voice = RealtimeChannelVoice(
                note: note,
                instrument: resolvedInstrument,
                instrumentIndex: resolution?.index,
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
                // A tie on an idle channel has nothing to bind to; the OCS
                // player likewise only retargets the period.
                guard voices.indices.contains(channel), voices[channel].isActive else { continue }
                voices[channel].tie(
                    to: note,
                    period: Double(cell.amigaPeriod ?? note.amigaPeriod),
                    instrument: resolution,
                    volume: volumeValue(for: cell).map { Double($0) / 64.0 },
                    effect: cell.effect
                )
                continue
            }
            if isTonePortamentoEffect(cell.effect), voices.indices.contains(channel), voices[channel].isActive {
                voices[channel].note = note
                if let resolution {
                    voices[channel].setInstrument(resolution.instrument, index: resolution.index)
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
            if let delayFrame = noteDelayFrame(for: cell.effect, rowFrames: rowFrames), delayFrame > 0 {
                delayedTriggers.append(RealtimeDelayedVoiceTrigger(channel: channel, frame: delayFrame, voice: voice))
            } else {
                voices[channel] = voice
            }
        }
        return delayedTriggers
    }

    private static func initialInstrumentMemory(
        in song: PaulincheSong,
        beforeOrder targetOrder: Int,
        beforeRow targetRow: Int
    ) -> [Int?] {
        var memory = Array<Int?>(repeating: nil, count: song.channelCount)
        guard !song.orders.isEmpty else { return memory }
        let lastOrder = min(max(0, targetOrder), song.orders.count - 1)
        for order in 0...lastOrder {
            guard let pattern = song.patterns.first(where: { $0.id == song.orders[order].patternID }) else {
                continue
            }
            let rowLimit = order == lastOrder
                ? min(max(0, targetRow), pattern.rows.count)
                : pattern.rows.count
            for row in pattern.rows.prefix(rowLimit) {
                for channel in 0..<min(row.cells.count, memory.count) {
                    if let instrument = row.cells[channel].instrument {
                        memory[channel] = instrument
                    }
                }
            }
        }
        return memory
    }

    private func applyTimingEffects(row: PatternRow) {
        for cell in row.cells {
            guard let effect = cell.effect, effect.code.uppercased() == "F" else { continue }
            let value = Int(effect.argument)
            guard value > 0 else { continue }
            if value <= 31 {
                speed = value
            } else {
                tempo = value
            }
        }
    }

    private func patternFlow(row: PatternRow) -> MODPatternFlow {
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

    private func patternLoopDestination(row: PatternRow?, rowIndex: Int) -> Int? {
        guard let row else { return nil }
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

    private func patternDelayMultiplier(row: PatternRow) -> Int {
        for cell in row.cells {
            guard let effect = cell.effect, effect.code.uppercased() == "E" else { continue }
            let command = effect.argument >> 4
            guard command == 0x0e else { continue }
            return Int(effect.argument & 0x0f) + 1
        }
        return 1
    }

    /// Beat-synced modulator periods resolve against the current speed and
    /// groove at trigger time; the offline renderer derives the identical
    /// grid, so realtime/offline stay sample-identical.
    private var beatSyncTicksPerBeat: Double {
        PlaybackTiming.ticksPerBeat(baseSpeed: speed, groove: song.groove)
    }

    private func instrumentResolution(at reference: Int) -> (index: Int, instrument: Instrument)? {
        if song.instruments.indices.contains(reference) {
            return (reference, song.instruments[reference].resolvingBeatSyncedRates(ticksPerBeat: beatSyncTicksPerBeat))
        }
        let oneBased = reference - 1
        if song.instruments.indices.contains(oneBased) {
            return (oneBased, song.instruments[oneBased].resolvingBeatSyncedRates(ticksPerBeat: beatSyncTicksPerBeat))
        }
        return nil
    }

    private func applyDelayedTriggersIfNeeded() {
        while delayedTriggers.indices.contains(nextDelayedTriggerIndex),
              delayedTriggers[nextDelayedTriggerIndex].frame <= framesElapsedInRow {
            let delayed = delayedTriggers[nextDelayedTriggerIndex]
            if voices.indices.contains(delayed.channel) {
                voices[delayed.channel] = delayed.voice
                lastSongModulationTick = -1
            }
            nextDelayedTriggerIndex += 1
        }
    }

    private func applyTickEffectsIfNeeded() {
        let tick = min(max(0, currentRowTickCount - 1), Int(Double(framesElapsedInRow) / max(1, currentFramesPerEnvelopeTick)))
        guard tick > lastAppliedTick else { return }
        for appliedTick in lastAppliedTick..<tick {
            for channel in voices.indices {
                voices[channel].applyTickEffects(
                    tick: appliedTick + 1,
                    rowTickCount: currentRowTickCount
                )
            }
        }
        lastAppliedTick = tick
    }

    private func applySongModulationIfNeeded() {
        guard !songModulation.isEmpty else { return }
        let tick = songModulationRowTick + min(max(0, currentRowTickCount - 1),
            Int(Double(framesElapsedInRow) / max(1, currentFramesPerEnvelopeTick)))
        guard tick != lastSongModulationTick else { return }
        for channel in voices.indices {
            voices[channel].wavetableBankFrameOverride = songModulation.frameIndex(
                instrument: voices[channel].instrument, atTick: tick)
        }
        lastSongModulationTick = tick
    }

    private func noteDelayFrame(for effect: EffectCommand?, rowFrames: Int) -> Int? {
        guard let effect, effect.code.uppercased() == "E" else { return nil }
        let command = Int(effect.argument >> 4)
        guard command == 0x0d else { return nil }
        let tick = Int(effect.argument & 0x0f)
        guard tick > 0 else { return 0 }
        let safeSpeed = max(1, effectiveSpeed)
        return min(max(0, rowFrames - 1), (rowFrames * tick) / safeSpeed)
    }

    private func isTonePortamentoEffect(_ effect: EffectCommand?) -> Bool {
        guard let effect else { return false }
        let code = effect.code.uppercased()
        return code == "3" || code == "5" || code == EffectCommand.preciseTonePortamentoCode
    }

    private func volumeValue(for cell: PatternCell) -> UInt8? {
        cell.explicitTrackerVolume
    }

    private func defaultVolume(for instrument: Instrument?) -> UInt8 {
        guard case let .sample(sample) = instrument else { return 64 }
        return sample.defaultVolume
    }
}

private struct RealtimeDelayedVoiceTrigger {
    var channel: Int
    var frame: Int
    var voice: RealtimeChannelVoice
}

private struct MODPatternFlow {
    var positionJump: Int?
    var patternBreakRow: Int?
}

private struct MODPatternLoopState {
    var startRow = 0
    var remaining: Int?
}

final class PreparedWavetableVoice: @unchecked Sendable {
    let wavetable: WavetableInstrument
    let projection: WavetableVoiceEnvelopeProjection

    init(_ wavetable: WavetableInstrument) {
        self.wavetable = wavetable
        let macro = WavetableMacroCache.shared.macro(for: wavetable)
        self.projection = WavetableVoiceEnvelopeProjection(instrument: wavetable, macro: macro)
    }
}

final class PreparedSampleVoice: @unchecked Sendable {
    let sample: SampleInstrument

    init(_ sample: SampleInstrument) {
        self.sample = sample
    }
}

private struct RealtimeChannelVoice {
    var note: Note?
    private(set) var instrument: Instrument?
    var instrumentIndex: Int?
    private var preparedSample: PreparedSampleVoice?
    private var preparedWavetable: PreparedWavetableVoice?
    var wavetableEnvelopeProjection: WavetableVoiceEnvelopeProjection? {
        preparedWavetable?.projection
    }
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
    /// per-sample state rebuild; without it every sample would re-latch and
    /// tick-boundary frame swaps would click mid-cycle again.
    var wavetableChipFrameIndex: Int? {
        get { wavetableState.activeChipFrameIndex }
        set { wavetableState.activeChipFrameIndex = newValue }
    }
    var wavetableBankFrameOverride: Int? {
        get { wavetableState.bankFrameOverride }
        set { wavetableState.bankFrameOverride = newValue }
    }
    /// Pattern bank tick or legacy synced-loop seed, captured at trigger.
    /// Nil keeps the classic per-note phase.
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
        instrumentIndex: Int? = nil,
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
        self.instrumentIndex = instrumentIndex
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

    mutating func setInstrument(_ instrument: Instrument?, index: Int?) {
        self.instrument = instrument
        self.instrumentIndex = index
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

    func playbackTone(
        channel: Int,
        sampleRate: Double,
        framesPerEnvelopeTick: Double,
        wavetableHeadroom: Double
    ) -> RealtimePlaybackTone? {
        guard let note, let instrument, let instrumentIndex else { return nil }
        let effectiveVolume = min(1, max(0, volume + tremoloVolumeOffset)) * (rhythmicGateOpen ? 1 : 0)
        guard effectiveVolume > 0.000_001 else { return nil }

        switch instrument {
            case let .sample(sample):
                guard !sample.frames.isEmpty,
                      phase >= 0,
                      phase < Double(sample.effectiveEndFrame),
                      sample.outputLevel > 0.000_001,
                      volumeEnvelopeMultiplier(
                          sample.volumeEnvelope,
                          elapsedFrames: elapsedFrames,
                          framesPerEnvelopeTick: framesPerEnvelopeTick
                      ) > 0.000_001
                else { return nil }
            case let .wavetable(wavetable):
                guard !wavetable.frames.isEmpty,
                      !wavetableIsFinished,
                      wavetable.outputLevel > 0.000_001,
                      WavetableInstrument.clampedOscillatorHeadroom(wavetableHeadroom) > 0.000_001,
                      (wavetableEnvelopeProjection?.heldLevel(
                          at: elapsedFrames / max(1, sampleRate)
                      ) ?? 1) > 0.000_001
                else { return nil }
            case .sid:
                return nil
        }

        let pitch = Double(note.midiNote + arpeggioSemitoneOffset)
            + trackerPeriodSemitoneOffset(for: note)
        return RealtimePlaybackTone(
            channel: channel,
            midiNote: Int(pitch.rounded()),
            instrumentIndex: instrumentIndex
        )
    }

    /// Lands on the tied note at tick 0; nothing that belongs to the
    /// running note restarts.
    mutating func tie(
        to note: Note,
        period: Double,
        instrument resolution: (index: Int, instrument: Instrument)?,
        volume: Double?,
        effect: EffectCommand?
    ) {
        self.note = note
        if let resolution {
            setInstrument(resolution.instrument, index: resolution.index)
        }
        if let volume {
            self.volume = volume
        }
        apply(effect: effect, targetPeriod: period)
        amigaPeriod = period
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

        switch effect.code.uppercased() {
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

    mutating func render(sampleRate: Double, framesPerEnvelopeTick: Double, wavetableHeadroom: Double = WavetableInstrument.defaultOscillatorHeadroom) -> Float {
        guard let note else { return 0 }
        if let preparedWavetable {
            return render(preparedWavetable: preparedWavetable, note: note, sampleRate: sampleRate, headroom: wavetableHeadroom)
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

    private func trackerPeriodSemitoneOffset(for note: Note) -> Double {
        guard let amigaPeriod else { return 0 }
        let effectivePeriod = max(1, amigaPeriod + vibratoPeriodOffset)
        return 12.0 * log2(Double(note.amigaPeriod) / effectivePeriod)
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

    private mutating func render(preparedWavetable: PreparedWavetableVoice, note: Note, sampleRate: Double, headroom: Double) -> Float {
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
            semitoneOffset: semitoneOffset,
            headroom: headroom
        )
        phase = wavetableState.phase
        elapsedFrames = wavetableState.elapsedFrames
        return value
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
